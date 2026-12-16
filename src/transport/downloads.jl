"""
    downloader(; stall = 0) -> Downloads.Downloader

Return the `Downloader` that AstroQuery makes its requests with. Unlike the default one, it

- returns a redirect instead of following it,
- waits for a silent server, so every request needs a `timeout`, or, with `stall`, gives
  up after that many seconds without data,
- does not send the credentials in `~/.netrc`.

A hook in `Downloads.EASY_HOOK`, e.g., for a proxy or a certificate, is applied first.
"""
function downloader(; stall = 0)
    d = Downloads.Downloader()
    userhook = d.easy_hook   # taken from Downloads.EASY_HOOK
    d.easy_hook = function (easy, info)
        userhook === nothing || userhook(easy, info)
        Curl.setopt(easy, Curl.CURLOPT_FOLLOWLOCATION, false)
        Curl.setopt(easy, Curl.CURLOPT_LOW_SPEED_TIME, stall)   # 0 for never
        Curl.setopt(easy, Curl.CURLOPT_NETRC, Curl.CURL_NETRC_IGNORED)
    end
    return d
end

"""
    DownloadsTransport()

The transport that uses the network, through the `Downloads` standard library.
"""
struct DownloadsTransport <: AbstractTransport
    downloader::Downloads.Downloader
    # For downloads to files, by the seconds allowed without data.
    patient::Dict{Int,Downloads.Downloader}
    lock::ReentrantLock
end

DownloadsTransport() = DownloadsTransport(downloader(), Dict{Int,Downloads.Downloader}(), ReentrantLock())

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

function send(transport::DownloadsTransport, request::Request)
    space(request.url.host)
    output = IOBuffer()
    started = time()
    result = exchange(transport.downloader, request, output; timeout = request.timeout)
    result isa Downloads.RequestError && throw(failureof(result, request, time() - started))
    return Response(request.url, result.status, result.headers, take!(output))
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
