# Transport

Requests are made with the `Downloads` standard library. Its behavior on the points below
was measured with a local server on Julia 1.10, 1.12, 1.13 and 1.14 on macOS, and is
checked by `test/transport/downloads.jl`.

```@docs
AstroQuery.downloader
```

## What the transport still has to do

- Always pass a `timeout`. `Downloads` has none by default.
- Follow redirects itself. After a 303 use GET; after 307 and 308 keep the method and the
  body. Resolve a relative `Location`, drop every secret header when the host changes, and
  refuse to go from `https` to `http`.
- Keep the cookies a service needs. They are not kept between requests.
- Keep a request body as bytes, so that it can be sent again, and pass `method` explicitly.
- Set `Content-Length` for a streamed upload; without it the upload is chunked.
- Send `"Expect" => nothing` with an upload, which otherwise waits one second for a server
  that ignores it.
- After a cancellation, check its own event: the error code is 0.

## Not yet tested

HTTPS, certificate checks, HTTP/2 and proxies.
