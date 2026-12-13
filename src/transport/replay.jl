# Responses kept on disk, so that code that uses a service can be tested without it.

# The response headers that are recorded. Anything else may name the person who recorded.
const RECORDED_HEADERS = ("accept-ranges", "content-disposition", "content-range",
    "content-type", "etag", "last-modified", "location", "retry-after")

"""
The name of the files that hold the response to `request`. Credentials do not enter it, so
a recording can be replayed without them.
"""
function recording_name(request::Request)
    io = IOBuffer()
    for part in (request.method, redact_url(request), header(request.headers, "accept"))
        write(io, part, 0x00)
    end
    request.redacted_body === nothing || write(io, request.redacted_body)
    return bytes2hex(sha256(take!(io)))[1:32]
end

"""
    RecordTransport(directory; inner = DownloadsTransport())

Send through `inner` and keep each response in `directory`, for a
[`AstroQuery.ReplayTransport`](@ref). Credentials and IP addresses are removed, and only a
few response headers are kept. Read the files before publishing them: a service can put
other things about you in a response.
"""
struct RecordTransport{T<:AbstractTransport} <: AbstractTransport
    inner::T
    directory::String
end

RecordTransport(directory::AbstractString; inner = DownloadsTransport()) =
    RecordTransport(inner, String(directory))

"""
    ReplayTransport(directory)

Answer each request with the response recorded in `directory`, without using the network.
A request without a recording throws [`ReplayError`](@ref). There is one response for each
request.
"""
struct ReplayTransport <: AbstractTransport
    directory::String
end

function send(transport::RecordTransport, request::Request)
    response = send(transport.inner, request)
    headers = [[name, name == "location" ? redact_url(value, request.secret) : scrub(value, request)]
               for (name, value) in response.headers if name in RECORDED_HEADERS]
    body = response.body
    if istext(body)
        body = Vector{UInt8}(scrub_addresses(scrub(String(copy(body)), request)))
    end
    name = recording_name(request)
    mkpath(transport.directory)
    write(joinpath(transport.directory, name * ".body"), body)
    open(joinpath(transport.directory, name * ".toml"), "w") do io
        TOML.print(io, Dict("method" => request.method, "url" => redact_url(request),
                            "status" => response.status, "headers" => headers); sorted = true)
    end
    return response
end

function send(transport::ReplayTransport, request::Request)
    path = joinpath(transport.directory, recording_name(request))
    isfile(path * ".toml") || throw(ReplayError(request.method, redact_url(request)))
    recording = TOML.parsefile(path * ".toml")
    headers = Pair{String,String}[String(h[1]) => String(h[2]) for h in recording["headers"]]
    return Response(request.url, recording["status"], headers, read(path * ".body"))
end
