using Downloads: Downloads, Curl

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
