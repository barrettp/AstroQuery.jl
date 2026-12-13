# Responses kept for a while, so that a query made again does not reach the service again.
# A request is cached only if it names a folder with `cache`.

const DEFAULTEXPIRY = 7 * 24 * 3600.0

# The files of an entry, and the temporary ones left by a run that was stopped. Nothing
# else is removed, as the cache folder may be one that holds other things.
const CACHEFILE = r"^[0-9a-f]{32}\.(?:body|toml)(?:\.[0-9a-f]{8}\.tmp)?$"

"True if `request` sends something that identifies the user."
hascredentials(request::Request) =
    any(h -> secretheader(first(h), request.secret), request.headers) ||
    redacturl(request) != string(request.url) ||
    request.body != request.redactedbody

function cachename(request::Request)
    io = IOBuffer()
    write(io, request.method, 0x00, string(request.url), 0x00)
    for (name, value) in sort!([lowercase(k) => v for (k, v) in request.headers])
        write(io, name, 0x00, value, 0x00)
    end
    request.body === nothing || write(io, request.body)
    return bytes2hex(sha256(take!(io)))[1:32]
end

"The path, without extension, of the entry for `request`, or `nothing` if it has none."
function cacheentry(request::Request, transport::AbstractTransport)
    request.cache === nothing && return nothing
    usescache(transport) && currentcache() || return nothing
    hascredentials(request) && return nothing
    return joinpath(cachedir(), request.cache, cachename(request))
end

# A recording must come from the service, and a replay must not depend on what is cached.
usescache(::AbstractTransport) = true
usescache(::Union{RecordTransport,ReplayTransport}) = false

# A VOTable that says the query failed, in a response that says it did not.
function haserror(response::Response)
    istext(response.body) || return false
    for element in eachmatch(r"<INFO\b[^>]*>", String(copy(response.body)))
        occursin(r"\bname\s*=\s*[\"']QUERY_STATUS[\"']", element.match) &&
            occursin(r"\bvalue\s*=\s*[\"']ERROR[\"']", element.match) && return true
    end
    return false
end

function readcache(entry::AbstractString)
    isfile(entry * ".toml") || return nothing
    try
        note = TOML.parsefile(entry * ".toml")
        time() - note["time"] <= currentexpiry() || return nothing
        body = read(entry * ".body")
        length(body) == note["bytes"] || return nothing   # written by two at once
        headers = Pair{String,String}[String(h[1]) => String(h[2]) for h in note["headers"]]
        return Response(URI(note["url"]), note["status"], headers, body)
    catch err
        err isa InterruptException && rethrow()
        return nothing   # a damaged entry is as good as none
    end
end

function writewhole(path::AbstractString, data)
    temporary = string(path, ".", bytes2hex(rand(UInt8, 4)), ".tmp")
    write(temporary, data)
    mv(temporary, path; force = true)
end

function writecache(entry::AbstractString, response::Response)
    note = Dict("time" => time(), "url" => redacturl(string(response.url)),
                "status" => response.status, "bytes" => length(response.body),
                "headers" => [[k, v] for (k, v) in response.headers if lowercase(k) != "set-cookie"])
    try
        mkpath(dirname(entry))
        writewhole(entry * ".body", response.body)
        writewhole(entry * ".toml", sprint(io -> TOML.print(io, note; sorted = true)))
    catch err
        err isa InterruptException && rethrow()
        @warn "AstroQuery could not write to its cache" directory = dirname(entry) exception = err
    end
end

checkfolder(name) =
    occursin(r"^[A-Za-z0-9][A-Za-z0-9._-]*$", name) ? String(name) :
    throw(ArgumentError("not a name for a cache folder: $(repr(name))"))

"""
    clearcache()
    clearcache(service)

Remove the cached responses of all services, or of one. Only files that the cache made are
removed.
"""
function clearcache(service = nothing)
    root = cachedir()
    isdir(root) || return nothing
    folders = service === nothing ? filter(isdir, readdir(root; join = true)) :
              [joinpath(root, checkfolder(service))]
    for folder in filter(isdir, folders)
        ours = filter(f -> occursin(CACHEFILE, f), readdir(folder))
        foreach(f -> rm(joinpath(folder, f); force = true), ours)
        !isempty(ours) && isempty(readdir(folder)) && rm(folder)
    end
    return nothing
end
