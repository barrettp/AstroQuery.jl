"""
    downloader() -> Downloads.Downloader

Return the `Downloader` that AstroQuery makes its requests with. Unlike the default one, it

- returns a redirect instead of following it,
- waits for a silent server, so every request needs a `timeout`,
- does not send the credentials in `~/.netrc`.

A hook in `Downloads.EASY_HOOK`, e.g., for a proxy or a certificate, is applied first.
"""
function downloader()
    d = Downloads.Downloader()
    user_hook = d.easy_hook   # taken from Downloads.EASY_HOOK
    d.easy_hook = function (easy, info)
        user_hook === nothing || user_hook(easy, info)
        Curl.setopt(easy, Curl.CURLOPT_FOLLOWLOCATION, false)
        Curl.setopt(easy, Curl.CURLOPT_LOW_SPEED_TIME, 0)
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
end

DownloadsTransport() = DownloadsTransport(downloader())

function send(transport::DownloadsTransport, request::Request)
    headers = Pair{String,Union{String,Nothing}}[h for h in request.headers]
    input = nothing
    if request.body !== nothing || request.method in ("POST", "PUT", "PATCH")
        input = IOBuffer(something(request.body, UInt8[]))
        # Without this, libcurl waits a second for a server that ignores "Expect".
        push!(headers, "Expect" => nothing)
    end
    output = IOBuffer()
    result = Downloads.request(string(request.url); method = request.method, headers, input,
        output, timeout = request.timeout, throw = false, downloader = transport.downloader)
    if result isa Downloads.RequestError
        url = redact_url(request)
        result.code == Int(Curl.CURLE_OPERATION_TIMEDOUT) && throw(QueryTimeout(url, request.timeout))
        message = replace(result.message, string(request.url) => url)
        throw(RemoteServiceError(url, 0, scrub(message, request)))
    end
    return Response(request.url, result.status, result.headers, take!(output))
end
