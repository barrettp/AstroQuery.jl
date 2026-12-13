"""
    AbstractTransport

A way to exchange a request for a response. A transport defines
[`AstroQuery.send`](@ref).
"""
abstract type AbstractTransport end

"""
    Request(method, url; headers, query, form, multipart, body, timeout, secret)

An HTTP or HTTPS request. Making one sends nothing.

- `headers`: pairs of header name and value.
- `query`: names and values added to the URL.
- `form`: names and values sent as `application/x-www-form-urlencoded`.
- `multipart`: names and values sent as `multipart/form-data`. A value may be an
  [`AstroQuery.FilePart`](@ref).
- `body`: a string or bytes, sent as they are. Give its `Content-Type` in `headers`.
- `timeout`: seconds allowed for each exchange. The default is the configured one, see
  [`with_config`](@ref).
- `secret`: further names of headers and parameters that hold credentials. The usual ones,
  such as `Authorization` and `token`, need not be given.

At most one of `form`, `multipart` and `body` can be given.
"""
struct Request
    method::String
    url::URI
    headers::Vector{Pair{String,String}}
    body::Union{Nothing,Vector{UInt8}}
    redacted_body::Union{Nothing,Vector{UInt8}}   # the body with secret values hidden
    timeout::Float64
    secret::Vector{String}                        # further secret names, in lower case
    secret_fields::Vector{String}                 # secret values that the body holds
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

function parse_url(url::AbstractString)
    any(c -> isspace(c) || iscntrl(c), url) &&
        throw(ArgumentError("a URL cannot hold spaces or control characters"))
    uri = URI(String(url))
    lowercase(uri.scheme) in ("http", "https") && !isempty(uri.host) ||
        throw(ArgumentError("not an HTTP or HTTPS URL: $(redact_url(url))"))
    return uri
end

as_pairs(x::NamedTuple) = pairs(x)
as_pairs(x) = x

encode_parameters(parameters) = join(
    (URIs.escapeuri(string(k)) * "=" * URIs.escapeuri(string(v)) for (k, v) in as_pairs(parameters)), "&")

function add_query(url::AbstractString, query)
    encoded = encode_parameters(query)
    isempty(encoded) && return String(url)
    base = String(first(split(url, '#'; limit = 2)))
    separator = !occursin('?', base) ? "?" : endswith(base, '?') || endswith(base, '&') ? "" : "&"
    return base * separator * encoded
end

function check_header(name, value)
    isempty(name) && throw(ArgumentError("empty header name"))
    (has_line_break(name) || has_line_break(value) || occursin(':', name)) &&
        throw(ArgumentError("invalid header: $(repr(name))"))
    return String(name) => String(value)
end

const FORM_TYPE = "application/x-www-form-urlencoded"

function Request(method::AbstractString, url::AbstractString; headers = Pair{String,String}[],
                 query = nothing, form = nothing, multipart = nothing, body = nothing,
                 timeout = nothing, secret = String[])
    count(!isnothing, (form, multipart, body)) <= 1 ||
        throw(ArgumentError("give only one of form, multipart and body"))
    secret = String[lowercase(s) for s in secret]
    url = query === nothing ? String(url) : add_query(url, query)
    headers = Pair{String,String}[check_header(string(k), string(v)) for (k, v) in headers]
    bytes = hidden = nothing
    fields = String[]
    if multipart !== nothing
        content_type, bytes, hidden, fields = encode_multipart(as_pairs(multipart), secret)
        push!(headers, "Content-Type" => content_type)
    elseif form !== nothing
        bytes = Vector{UInt8}(encode_parameters(form))
        hidden = Vector{UInt8}(redact_parameters(String(copy(bytes)), secret))
        fields = String[string(v) for (k, v) in as_pairs(form) if issecret_parameter(string(k), secret)]
        push!(headers, "Content-Type" => FORM_TYPE)
    elseif body !== nothing
        bytes = Vector{UInt8}(body)
        hidden = startswith(lowercase(header(headers, "content-type")), FORM_TYPE) && istext(bytes) ?
            Vector{UInt8}(redact_parameters(String(copy(bytes)), secret)) : bytes
    end
    timeout = check_timeout(timeout === nothing ? current_timeout() : timeout)
    return Request(uppercase(method), parse_url(url), headers, bytes, hidden, timeout, secret, fields)
end

redact_url(request::Request) = redact_url(string(request.url), request.secret)

secret_values(r::Request) = secret_values(r.headers, string(r.url), r.secret_fields, r.secret)

"`text` with the secret strings of `request` hidden."
scrub(text::AbstractString, request::Request) =
    foldl((t, v) -> replace(t, v => HIDDEN), secret_values(request); init = String(text))

# Printing a request or a response must not show what is secret in it.
Base.show(io::IO, r::Request) = print(io, "Request(", r.method, " ", redact_url(r), ", ",
    r.body === nothing ? 0 : length(r.body), " bytes)")
Base.show(io::IO, r::Response) = print(io, "Response(", r.status, " ",
    redact_url(string(r.url)), ", ", length(r.body), " bytes)")

"""
    send(transport, request) -> Response

Exchange `request` for one response. Redirects are not followed and every status is
returned. Throws [`QueryTimeout`](@ref) or [`RemoteServiceError`](@ref) if there is no
response. To make a request, use [`AstroQuery.perform`](@ref).
"""
function send end
