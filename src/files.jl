# Downloads to files, in blocks, so that one that is stopped can be taken up again.

const BLOCK = 16 * 1024^2

# How much of a file is read to tell whether it is a web page.
const PAGEHEAD = 64 * 1024

"""
    receive(transport, request, io; progress) -> (response, failure)

As [`AstroQuery.send`](@ref), but write the body to `io`. An error that cut the response
short is returned, not thrown, so that what came before it can be kept. `progress(bytes)`
is called as the body arrives. A transport need not define this: by default the response
of `send` is written to `io`.
"""
function receive(transport::AbstractTransport, request::Request, io::IO; progress = nothing)
    # A file is saved as the server holds it, so it is not to be compressed on the way.
    response = send(transport, asis(request))
    write(io, response.body)
    return Response(response.url, response.status, response.headers, UInt8[]), nothing
end

# The value that says which version of a file a server has. A weak ETag cannot be used.
function validatorof(response::Response)
    etag = header(response.headers, "etag")
    !isempty(etag) && !startswith(etag, "W/") && return etag
    modified = header(response.headers, "last-modified")
    return isempty(modified) ? nothing : modified
end

# "bytes 0-99/1234" -> (0, 99, 1234); "bytes */1234" -> (nothing, nothing, 1234)
function contentrange(response::Response)
    m = match(r"^bytes (?:(\d+)-(\d+)|\*)/(\d+|\*)$", header(response.headers, "content-range"))
    m === nothing && return (nothing, nothing, nothing)
    number(s) = s === nothing || s == "*" ? nothing : parse(Int, s)
    return number.(m.captures)
end

function blockrequest(request::Request, offset, block, validator)
    headers = copy(request.headers)
    push!(headers, "Range" => "bytes=$offset-$(offset + block - 1)")
    offset > 0 && validator !== nothing && push!(headers, "If-Range" => validator)
    return withheaders(request, headers)
end

# Where to take up a download: how many bytes are there, and of which version.
function resumepoint(request::Request, part, note)
    if isfile(part) && isfile(note)
        saved = try
            TOML.parsefile(note)
        catch err
            err isa InterruptException && rethrow()
            Dict{String,Any}()
        end
        get(saved, "url", "") == redacturl(request) && haskey(saved, "validator") &&
            return filesize(part), String(saved["validator"])
    end
    rm(part; force = true)
    rm(note; force = true)
    return 0, nothing
end

function savepoint(request::Request, note, validator)
    validator === nothing && return
    open(io -> TOML.print(io, Dict("url" => redacturl(request), "validator" => validator)), note, "w")
end

function appendfile(part, segment)
    open(part, "a") do io
        open(source -> write(io, source), segment)
    end
end

# What to go by before asking again: what a busy server said in Retry-After, or "" for a
# connection that failed, or `nothing` if asking again would not help.
function again(response, failure)
    response !== nothing && response.status in BUSY &&
        return header(response.headers, "retry-after")
    return unreachable(failure) ? "" : nothing
end

function errortext(path, request)
    bytes = open(io -> read(io, 2000), path)
    return excerpt(Response(request.url, 0, Pair{String,String}[], bytes), request)
end

"""
    download(request, path; overwrite, size, webpage, progress, block, transport) -> path

Download the response to a GET `request` into the file `path`.

- A file that is there is kept, unless `overwrite` is true or `size` is given and differs.
- The bytes go to `path * ".part"` first. If the download stops, calling this again takes
  it up where it was, provided that the server says which version of the file it has
  (`ETag` or `Last-Modified`) and can send a part of it.
- `size`: the number of bytes that the file must have.
- After a failed connection or a busy server the download goes on by itself, as
  [`perform`](@ref AstroQuery.perform) repeats a request. The `retries` are counted anew
  whenever more of the file has arrived.
- A web page in place of the file, as some services send while they are down, throws a
  [`RemoteServiceError`](@ref AstroQuery.RemoteServiceError) and is not saved. Set
  `webpage = true` to download a web page on purpose.
- `progress(bytes, total)` is called as the download goes on; `total` is `nothing` until it
  is known.
- `block`: the number of bytes asked for at a time, 16 MiB by default.
- The `timeout` of the request is the time allowed without receiving anything, not the
  time for the whole file.
- Do not download to the same `path` from two tasks at once.
"""
function Base.download(request::Request, path::AbstractString; overwrite = false, size = nothing,
                       webpage = false, progress = nothing, block = BLOCK,
                       transport::AbstractTransport = currenttransport())
    request.method == "GET" || throw(ArgumentError("only a GET can be downloaded to a file"))
    block > 0 || throw(ArgumentError("block must be positive"))
    path = String(path)
    !overwrite && isfile(path) && (size === nothing || filesize(path) == size) && return path

    mkpath(dirname(abspath(path)))
    part = path * ".part"
    saved() = isfile(part) ? filesize(part) : 0
    retries = request.repeatable ? currentretries() : 0
    attempts, reached = 0, saved()
    while true
        hint = Ref{Union{Nothing,String}}(nothing)
        try
            takeup(request, part, hint; size, webpage, progress, block, transport)
            break
        catch err
            err isa RemoteServiceError && hint[] !== nothing || rethrow()
            saved() > reached && ((attempts, reached) = (0, saved()))
            attempts += 1
            seconds = attempts <= retries ? pause(hint[], attempts) : nothing
            seconds === nothing && rethrow()
            @debug "AstroQuery retry" url = redacturl(request) bytes = saved() seconds
            sleep(seconds)
        end
    end
    mv(part, path; force = true)
    rm(part * ".toml"; force = true)
    return path
end

# Take the download into `part` as far as it goes, from where it was left. `hint` is told
# what `again` says of the last exchange.
function takeup(request::Request, part, hint; size, webpage, progress, block, transport)
    segment, note = part * ".new", part * ".toml"
    offset, validator = resumepoint(request, part, note)
    inblocks = true
    total = nothing
    fail(sent, status, why) = throw(RemoteServiceError(redacturl(sent), status, why))
    forget() = (rm(part; force = true); rm(note; force = true); offset = 0; validator = nothing)
    # To be asked of the start of a file, before it joins what has been saved.
    function refusepage(sent, status)
        webpage && return
        text = utf8(open(io -> read(io, PAGEHEAD), segment))
        iswebpage(text) && fail(sent, status, pagemessage(text, sent, "a file"))
    end

    try
        while true
            asked = inblocks ? blockrequest(request, offset, block, validator) : request
            sent, response, failure = open(segment, "w") do io
                follow(asked) do sent
                    truncate(io, 0)   # drop the body of a redirect
                    seekstart(io)
                    report = progress === nothing ? nothing : n -> progress(offset + n, total)
                    hint[] = nothing
                    try
                        received = receive(transport, sent, io; progress = report)
                        hint[] = again(received...)
                        received
                    catch err
                        unreachable(err) && (hint[] = "")
                        rethrow()
                    end
                end
            end
            response === nothing && throw(failure)
            status = response.status
            version = validatorof(response)

            if status == 206
                from, _, sizethere = contentrange(response)
                if from != offset
                    failure === nothing || throw(failure)
                    fail(sent, status, "the server sent another part of the file than was asked for")
                end
                if validator !== nothing && version !== nothing && version != validator
                    # The file changed and the server did not heed If-Range, or servers behind
                    # one address differ. Ask for the whole file, so that this ends.
                    forget()
                    inblocks = false
                    failure === nothing || throw(failure)
                    continue
                end
                if sizethere === nothing || (version === nothing && validator === nothing &&
                                              filesize(segment) < sizethere)
                    forget()   # the parts could not be shown to belong together
                    inblocks = false
                    failure === nothing || throw(failure)
                    continue
                end
                total = sizethere
                offset == 0 && (refusepage(sent, status); rm(part; force = true))
                appendfile(part, segment)
                validator = something(validator, Some(version))
                savepoint(request, note, validator)
                got = filesize(part) - offset
                offset = filesize(part)
                progress === nothing || progress(offset, total)
                failure === nothing || throw(failure)
                offset >= total && break
                got > 0 || fail(sent, status, "the server sent no more of the file")
            elseif status == 200
                # The whole file: the server takes no ranges, or the file has changed.
                lengththere = header(response.headers, "content-length")
                total = tryparse(Int, lengththere)
                refusepage(sent, status)
                mv(segment, part; force = true)
                validator = version
                validator === nothing ? rm(note; force = true) : savepoint(request, note, validator)
                offset = filesize(part)
                progress === nothing || progress(offset, total)
                failure === nothing || throw(failure)
                total === nothing || offset == total ||
                    fail(sent, status, "the file has $offset bytes instead of $total")
                break
            elseif status == 416 && inblocks
                _, _, sizethere = contentrange(response)
                if offset > 0
                    sizethere == offset && break   # it was all there
                    forget()
                else
                    inblocks = false   # e.g., an empty file
                end
            else
                failure === nothing || throw(failure)
                fail(sent, status, errortext(segment, sent))
            end
        end

        if size !== nothing && filesize(part) != size
            got = filesize(part)
            forget()
            fail(request, 0, "the file has $got bytes, and $size were expected")
        end
    finally
        rm(segment; force = true)
    end
    return nothing
end
