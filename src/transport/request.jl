"""
    AbstractTransport

A way to exchange a request for a response. A transport defines
[`AstroQuery.send`](@ref).
"""
abstract type AbstractTransport end

"""
    Request(method, url; headers, query, form, multipart, body, timeout, secret, cache,
            repeatable)

An HTTP or HTTPS request. Making one sends nothing.

- `headers`: pairs of header name and value.
- `query`: names and values added to the URL.
- `form`: names and values sent as `application/x-www-form-urlencoded`.
- `multipart`: names and values sent as `multipart/form-data`. A value may be an
  [`AstroQuery.FilePart`](@ref).
- `body`: a string or bytes, sent as they are. Give its `Content-Type` in `headers`.
- `timeout`: seconds allowed for each exchange. The default is the configured one, see
  [`withconfig`](@ref).
- `secret`: further names of headers and parameters that hold credentials. The usual ones,
  such as `Authorization` and `token`, need not be given.
- `cache`: the folder to cache the response in, usually the name of the service. Without
  it, the response is not cached. A request that carries credentials is never cached.
- `repeatable`: whether the request may be made again after a failure. By default it may be
  if its method is `GET`, `HEAD`, `OPTIONS`, `PUT` or `DELETE`. Say so for a `POST` that
  only asks something.

At most one of `form`, `multipart` and `body` can be given.
"""
struct Request
    method::String
    url::URI
    headers::Vector{Pair{String,String}}
    body::Union{Nothing,Vector{UInt8}}
    redactedbody::Union{Nothing,Vector{UInt8}}   # the body with secret values hidden
    timeout::Float64
    secret::Vector{String}                        # further secret names, in lower case
    secretfields::Vector{String}                 # secret values that the body holds
    cache::Union{Nothing,String}                  # the cache folder
    repeatable::Bool
end

"""
    Response

What came back for a [`AstroQuery.Request`](@ref): `url`, `status`, `headers` (pairs, with
names in lower case) and `body` (bytes).
"""
struct Response
    url::URI
    status::Int
    headers::Vector{Pair{String,String}}
    body::Vector{UInt8}
end

"""
    header(headers, name)

The value of the header `name`, without regard to case, or `""` if there is none. Several
values are joined with commas.
"""
header(headers, name) = join((v for (k, v) in headers if lowercase(k) == lowercase(name)), ", ")

function parseurl(url::AbstractString)
    any(c -> isspace(c) || iscntrl(c), url) &&
        throw(ArgumentError("a URL cannot hold spaces or control characters"))
    uri = URI(String(url))
    lowercase(uri.scheme) in ("http", "https") && !isempty(uri.host) ||
        throw(ArgumentError("not an HTTP or HTTPS URL: $(redacturl(url))"))
    return uri
end

aspairs(x::NamedTuple) = pairs(x)
aspairs(x) = x

encodequery(parameters) = join(
    (URIs.escapeuri(string(k)) * "=" * URIs.escapeuri(string(v)) for (k, v) in aspairs(parameters)), "&")

function addquery(url::AbstractString, query)
    encoded = encodequery(query)
    isempty(encoded) && return String(url)
    base = String(first(split(url, '#'; limit = 2)))
    separator = !occursin('?', base) ? "?" : endswith(base, '?') || endswith(base, '&') ? "" : "&"
    return base * separator * encoded
end

function checkheader(name, value)
    isempty(name) && throw(ArgumentError("empty header name"))
    (hasbreak(name) || hasbreak(value) || occursin(':', name)) &&
        throw(ArgumentError("invalid header: $(repr(name))"))
    return String(name) => String(value)
end

const FORMTYPE = "application/x-www-form-urlencoded"

function Request(method::AbstractString, url::AbstractString; headers = Pair{String,String}[],
                 query = nothing, form = nothing, multipart = nothing, body = nothing,
                 timeout = nothing, secret = String[], cache = nothing, repeatable = nothing)
    count(!isnothing, (form, multipart, body)) <= 1 ||
        throw(ArgumentError("give only one of form, multipart and body"))
    secret = String[lowercase(s) for s in secret]
    url = query === nothing ? String(url) : addquery(url, query)
    headers = Pair{String,String}[checkheader(string(k), string(v)) for (k, v) in headers]
    bytes = hidden = nothing
    fields = String[]
    if multipart !== nothing
        contenttype, bytes, hidden, fields = encodemultipart(aspairs(multipart), secret)
        push!(headers, "Content-Type" => contenttype)
    elseif form !== nothing
        bytes = Vector{UInt8}(encodequery(form))
        hidden = Vector{UInt8}(redactparameters(String(copy(bytes)), secret))
        fields = String[string(v) for (k, v) in aspairs(form) if secretparameter(string(k), secret)]
        push!(headers, "Content-Type" => FORMTYPE)
    elseif body !== nothing
        bytes = Vector{UInt8}(body)
        hidden = startswith(lowercase(header(headers, "content-type")), FORMTYPE) && istext(bytes) ?
            Vector{UInt8}(redactparameters(String(copy(bytes)), secret)) : bytes
    end
    timeout = checktimeout(timeout === nothing ? currenttimeout() : timeout)
    cache = cache === nothing ? nothing : checkfolder(string(cache))
    method = uppercase(method)
    repeatable = something(repeatable, method in REPEATABLE)
    return Request(method, parseurl(url), headers, bytes, hidden, timeout, secret, fields,
                   cache, repeatable)
end

redacturl(request::Request) = redacturl(string(request.url), request.secret)

secretvalues(r::Request) = secretvalues(r.headers, string(r.url), r.secretfields, r.secret)

"`text` with the secret strings of `request` hidden."
scrub(text::AbstractString, request::Request) =
    foldl((t, v) -> replace(t, v => HIDDEN), secretvalues(request); init = String(text))

withheaders(r::Request, headers) = Request(r.method, r.url, headers, r.body, r.redactedbody,
    r.timeout, r.secret, r.secretfields, r.cache, r.repeatable)

# Printing a request or a response must not show what is secret in it.
Base.show(io::IO, r::Request) = print(io, "Request(", r.method, " ", redacturl(r), ", ",
    r.body === nothing ? 0 : length(r.body), " bytes)")
Base.show(io::IO, r::Response) = print(io, "Response(", r.status, " ",
    redacturl(string(r.url)), ", ", length(r.body), " bytes)")

"""
    send(transport, request) -> Response

Exchange `request` for one response. Redirects are not followed and every status is
returned. Throws [`QueryTimeout`](@ref) or [`RemoteServiceError`](@ref) if there is no
response. To make a request, use [`AstroQuery.perform`](@ref).
"""
function send end
