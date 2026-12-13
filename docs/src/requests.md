# Making requests

This is for writing a service client. A client builds an [`AstroQuery.Request`](@ref),
gets a [`AstroQuery.Response`](@ref) from [`AstroQuery.perform`](@ref) and reads it.

```jldoctest
julia> using AstroQuery

julia> AstroQuery.Request("GET", "https://example.org/tap"; query = (token = "abcd1234",))
Request(GET https://example.org/tap?token=REDACTED, 0 bytes)
```

```@docs
AstroQuery.Request
AstroQuery.FilePart
AstroQuery.perform
AstroQuery.Response
AstroQuery.header
```

## Redirects

The method and the body are chosen as browsers choose them:

| Status | After a POST | Other methods |
|:--|:--|:--|
| 301, 302 | GET, without the body | unchanged |
| 303 | GET, without the body | GET, but HEAD stays HEAD |
| 307, 308 | unchanged | unchanged |

On the way to another server, meaning another host, port or scheme, credential headers are
dropped and are not restored later. HTTP to HTTPS on the default ports counts as the same
server. A redirect is refused if it goes from HTTPS to HTTP, if it leaves HTTP, or if it
would take a body with a secret form field to another server. At most 20 are followed.

Some servers behind a proxy redirect to the HTTP form of their own HTTPS address. The
clients of the Virtual Observatory ask `perform` to make such a redirect over HTTPS, with
`upgrade = true`; nothing is sent over HTTP. With `redirect = false` a redirect is returned
as it is, e.g., to learn the address of a new job.

Cookies set on the way are sent back to the server that set them, and are forgotten when
the request is done.

## What is not recognized as secret

Only headers, URL parameters and the fields of `form` and `multipart` bodies are searched
for credentials. A password in a body that you build yourself, such as JSON, is not
hidden, and is sent on by a 307 or a 308. Give other secret names with `secret`.
