# Making a request: redirects, cookies, User-Agent, logging and errors.

const MAX_REDIRECTS = 20

# The headers that describe a body, which go when the body goes.
const BODY_HEADERS = ("content-encoding", "content-language", "content-length",
    "content-location", "content-type")
const USER_AGENT = "AstroQuery.jl/$(pkgversion(@__MODULE__))"

port_number(url::URI) =
    !isempty(url.port) ? parse(Int, url.port) : lowercase(url.scheme) == "https" ? 443 : 80

# Credentials may follow a redirect from `a` to `b`: the same server, or its HTTPS form.
function same_origin(a::URI, b::URI)
    lowercase(a.host) == lowercase(b.host) || return false
    from, to = lowercase(a.scheme), lowercase(b.scheme)
    from == to && return port_number(a) == port_number(b)
    return from == "http" && to == "https" && port_number(a) == 80 && port_number(b) == 443
end

refuse(request, why) = throw(RemoteServiceError(redact_url(request), 0, why))

"""
The request to make after `response` to `request`, or `nothing` if `response` is not a
redirect.

Methods are chosen as browsers choose them: a 303 is followed with GET, and so are a 301
and a 302 to a POST. A 307 and a 308 keep the method and the body.
"""
function redirected(request::Request, response::Response)
    response.status in (301, 302, 303, 307, 308) || return nothing
    location = header(response.headers, "location")
    isempty(location) && return nothing
    url = try
        parse_url(string(URIs.resolvereference(request.url, URI(replace(location, ' ' => "%20")))))
    catch err
        err isa InterruptException && rethrow()
        refuse(request, "redirect to an unusable URL: $(redact_url(location, request.secret))")
    end
    lowercase(request.url.scheme) == "https" && lowercase(url.scheme) == "http" &&
        refuse(request, "redirect from HTTPS to HTTP refused: $(redact_url(string(url), request.secret))")

    method, headers = request.method, copy(request.headers)
    body, hidden, fields = request.body, request.redacted_body, request.secret_fields
    status = response.status
    if (status == 303 && !(method in ("GET", "HEAD"))) || (status in (301, 302) && method == "POST")
        method, body, hidden, fields = "GET", nothing, nothing, String[]
        filter!(h -> !(lowercase(first(h)) in BODY_HEADERS), headers)
    end
    if !same_origin(request.url, url)
        filter!(h -> !issecret_header(first(h), request.secret), headers)
        body == hidden || refuse(request,
            "redirect to another server refused, as the request body holds credentials")
    end
    return Request(method, url, headers, body, hidden, request.timeout, request.secret, fields)
end

# Cookies are kept only while the redirects of one request are followed.
const Jar = Dict{Tuple{String,Int},Vector{Pair{String,String}}}

origin(url::URI) = (lowercase(url.host), port_number(url))

function keep_cookies!(jar::Jar, response::Response)
    for (name, value) in response.headers
        lowercase(name) == "set-cookie" || continue
        pair = split(first(split(value, ';')), '='; limit = 2)
        length(pair) == 2 || continue
        cookies = get!(() -> Pair{String,String}[], jar, origin(response.url))
        key = String(strip(pair[1]))
        filter!(c -> first(c) != key, cookies)
        push!(cookies, key => String(strip(pair[2])))
    end
end

"`request` as it is sent: with a User-Agent and the cookies for its server."
function outgoing(request::Request, jar::Jar)
    headers = copy(request.headers)
    isempty(header(headers, "user-agent")) && push!(headers, "User-Agent" => USER_AGENT)
    cookies = get(jar, origin(request.url), nothing)
    if cookies !== nothing
        given = header(headers, "cookie")
        filter!(h -> lowercase(first(h)) != "cookie", headers)
        kept = join(("$k=$v" for (k, v) in cookies), "; ")
        push!(headers, "Cookie" => isempty(given) ? kept : "$given; $kept")
    end
    return Request(request.method, request.url, headers, request.body, request.redacted_body,
                   request.timeout, request.secret, request.secret_fields)
end

"The start of what a service said, for an error message."
function excerpt(response::Response, request::Request)
    body = response.body
    isempty(body) && return ""
    istext(body) || return "($(length(body)) bytes that are not text)"
    text = scrub(String(copy(body)), request)
    return length(text) > 500 ? first(text, 500) * " ..." : text
end

"""
    perform(request; transport, check = true) -> Response

Make `request` and follow its redirects.

- Credentials are not sent on to another server, and a redirect from HTTPS to HTTP is
  refused.
- An error status, 400 or more, throws [`RemoteServiceError`](@ref). With `check = false`
  the response is returned, e.g., to read the message in its body.
- `transport` is the configured one by default, see [`with_config`](@ref).

Set the environment variable `JULIA_DEBUG=AstroQuery` to log each exchange. Credentials are
hidden and bodies are not logged.
"""
function perform(request::Request; transport::AbstractTransport = current_transport(), check = true)
    jar = Jar()
    for _ in 0:MAX_REDIRECTS
        sent = outgoing(request, jar)
        @debug "AstroQuery request" method = sent.method url = redact_url(sent) headers =
            redact_headers(sent.headers, sent.secret) bytes = sent.body === nothing ? 0 : length(sent.body)
        start = time()
        response = send(transport, sent)
        @debug "AstroQuery response" status = response.status bytes = length(response.body) seconds =
            round(time() - start; digits = 3)
        keep_cookies!(jar, response)
        following = redirected(request, response)
        if following === nothing
            check && response.status >= 400 &&
                throw(RemoteServiceError(redact_url(sent), response.status, excerpt(response, sent)))
            return response
        end
        request = following
    end
    refuse(request, "more than $MAX_REDIRECTS redirects")
end
