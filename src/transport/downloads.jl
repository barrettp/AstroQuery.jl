"""
    downloader(; stall = 0, compressed = false) -> Downloads.Downloader

Return the `Downloader` that AstroQuery makes its requests with. Unlike the default one, it

- returns a redirect instead of following it,
- waits for a silent server, so every request needs a `timeout`, or, with `stall`, gives
  up after that many seconds without data,
- does not send the credentials in `~/.netrc`,
- with `compressed`, tells the server that it takes a compressed answer and unpacks it.

A hook in `Downloads.EASY_HOOK`, e.g., for a proxy or a certificate, is applied first.
"""
function downloader(; stall = 0, compressed = false)
    d = Downloads.Downloader()
    userhook = d.easy_hook   # taken from Downloads.EASY_HOOK
    d.easy_hook = function (easy, info)
        userhook === nothing || userhook(easy, info)
        Curl.setopt(easy, Curl.CURLOPT_FOLLOWLOCATION, false)
        Curl.setopt(easy, Curl.CURLOPT_LOW_SPEED_TIME, stall)   # 0 for never
        Curl.setopt(easy, Curl.CURLOPT_NETRC, Curl.CURL_NETRC_IGNORED)
        # "" for every encoding that libcurl knows.
        compressed && Curl.setopt(easy, Curl.CURLOPT_ACCEPT_ENCODING, "")
    end
    return d
end

"""
    DownloadsTransport()

The transport that uses the network, through the `Downloads` standard library.

A server may compress its answer to a query, which is unpacked as it arrives, so that the
body of the response is as it was before. A file that is downloaded, a part of a file, and
the answer to a request with an `Accept-Encoding` header of its own are kept as the server
sends them.
"""
struct DownloadsTransport <: AbstractTransport
    downloader::Downloads.Downloader
    # For answers that may come compressed.
    unpacking::Downloads.Downloader
    # For downloads to files, by the seconds allowed without data.
    patient::Dict{Int,Downloads.Downloader}
    lock::ReentrantLock
end

DownloadsTransport() = DownloadsTransport(downloader(), downloader(; compressed = true),
                                          Dict{Int,Downloads.Downloader}(), ReentrantLock())

# One exchange with `Downloads`, writing the body to `output`.
function exchange(downloader, request::Request, output::IO; timeout, progress = nothing)
    headers = Pair{String,Union{String,Nothing}}[h for h in request.headers]
    input = nothing
    if request.body !== nothing || request.method in ("POST", "PUT", "PATCH")
        input = IOBuffer(something(request.body, UInt8[]))
        # Without this, libcurl waits a second for a server that ignores "Expect".
        push!(headers, "Expect" => nothing)
    end
    return Downloads.request(string(request.url); method = request.method, headers, input,
        output, timeout, progress, throw = false, downloader)
end

# How libcurl starts to say that time ran out before there was a connection to send on.
const UNCONNECTED = r"^(Resolving timed out|Connection time|SSL connection timeout|Failed to connect)"

# The error for a request that failed after `waited` seconds.
function failureof(error::Downloads.RequestError, request::Request, waited)
    url = redacturl(request)
    if error.code == Int(Curl.CURLE_OPERATION_TIMEDOUT)
        occursin(UNCONNECTED, error.message) || return QueryTimeout(url, request.timeout)
        return QueryTimeout(url, round(waited; digits = 1); connected = false)
    end
    message = replace(error.message, string(request.url) => url)
    return RemoteServiceError(url, 0, scrub(message, request))
end

# Whether the server may compress its answer: not for a part of a file, whose bytes are
# counted, nor for HEAD, which asks for the size of what is there, nor for a request that
# says itself what it accepts.
compressible(request::Request) = request.method != "HEAD" &&
    isempty(header(request.headers, "range")) &&
    isempty(header(request.headers, "accept-encoding"))

# `request` with the server told to send the body as it holds it.
function asis(request::Request)
    isempty(header(request.headers, "accept-encoding")) || return request
    return withheaders(request, [request.headers; "Accept-Encoding" => "identity"])
end

# The headers of a body that was unpacked, without those that describe it packed.
function unpacked(headers)
    any(h -> lowercase(first(h)) == "content-encoding", headers) || return headers
    return filter(h -> !(lowercase(first(h)) in ("content-encoding", "content-length")), headers)
end

function send(transport::DownloadsTransport, request::Request)
    space(request.url.host)
    output = IOBuffer()
    compressed = compressible(request)
    started = time()
    result = exchange(compressed ? transport.unpacking : transport.downloader, request, output;
                      timeout = request.timeout)
    # Some servers name an encoding that there is none of. Ask again, to take what they send.
    if compressed && request.repeatable && result isa Downloads.RequestError &&
            result.code == Int(Curl.CURLE_BAD_CONTENT_ENCODING)
        compressed = false
        space(request.url.host)
        output = IOBuffer()
        started = time()
        result = exchange(transport.downloader, request, output; timeout = request.timeout)
    end
    result isa Downloads.RequestError && throw(failureof(result, request, time() - started))
    headers = compressed ? unpacked(result.headers) : result.headers
    return Response(request.url, result.status, headers, take!(output))
end

function receive(transport::DownloadsTransport, request::Request, io::IO; progress = nothing)
    # A large file takes longer than any one timeout, so only silence ends the request.
    stall = max(1, ceil(Int, request.timeout))
    patient = lock(transport.lock) do
        get!(() -> downloader(; stall), transport.patient, stall)
    end
    report = progress === nothing ? nothing : (total, now, _, _) -> progress(now)
    continues(request) || space(request.url.host)
    started = time()
    result = exchange(patient, request, io; timeout = Inf, progress = report)
    failure = result isa Downloads.RequestError ?
        failureof(result, request, time() - started) : nothing
    response = result isa Downloads.RequestError ? result.response : result
    response.status == 0 && return nothing, failure
    return Response(request.url, response.status, response.headers, UInt8[]), failure
end
