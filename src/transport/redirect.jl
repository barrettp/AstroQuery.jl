# Making a request: redirects, cookies, User-Agent, logging and errors.

const MAXREDIRECTS = 20

# The headers that describe a body, which go when the body goes.
const BODYHEADERS = ("content-encoding", "content-language", "content-length",
    "content-location", "content-type")
const USERAGENT = "AstroQuery.jl/$(pkgversion(@__MODULE__))"

portnumber(url::URI) =
    !isempty(url.port) ? parse(Int, url.port) : lowercase(url.scheme) == "https" ? 443 : 80

# Credentials may follow a redirect from `a` to `b`: the same server, or its HTTPS form.
function sameorigin(a::URI, b::URI)
    lowercase(a.host) == lowercase(b.host) || return false
    from, to = lowercase(a.scheme), lowercase(b.scheme)
    from == to && return portnumber(a) == portnumber(b)
    return from == "http" && to == "https" && portnumber(a) == 80 && portnumber(b) == 443
end

refuse(request, why) = throw(RemoteServiceError(redacturl(request), 0, why))

# Some servers behind a proxy redirect to the HTTP form of their own HTTPS address. The
# HTTPS form of that URL, or else `to` itself.
function upgraded(from::URI, to::URI)
    lowercase(from.scheme) == "https" && lowercase(to.scheme) == "http" &&
        lowercase(from.host) == lowercase(to.host) || return to
    standard = portnumber(to) == 80 && portnumber(from) == 443
    standard || portnumber(to) == portnumber(from) || return to
    text = string(to)
    standard && (text = replace(text, r"^([^/]*//[^/?#]*?):80(?=[/?#]|$)" => s"\1"))
    return URI(replace(text, r"^http:"i => "https:"))
end

"""
The request to make after `response` to `request`, or `nothing` if `response` is not a
redirect.

Methods are chosen as browsers choose them: a 303 is followed with GET, and so are a 301
and a 302 to a POST. A 307 and a 308 keep the method and the body. With `upgrade`, a
redirect to HTTP on the same server is made over HTTPS.
"""
function redirected(request::Request, response::Response; upgrade = false)
    response.status in (301, 302, 303, 307, 308) || return nothing
    location = header(response.headers, "location")
    isempty(location) && return nothing
    url = try
        parseurl(string(URIs.resolvereference(request.url, URI(replace(location, ' ' => "%20")))))
    catch err
        err isa InterruptException && rethrow()
        refuse(request, "redirect to an unusable URL: $(redacturl(location, request.secret))")
    end
    upgrade && (url = upgraded(request.url, url))
    lowercase(request.url.scheme) == "https" && lowercase(url.scheme) == "http" &&
        refuse(request, "redirect from HTTPS to HTTP refused: $(redacturl(string(url), request.secret))")

    method, headers = request.method, copy(request.headers)
    body, hidden, fields = request.body, request.redactedbody, request.secretfields
    status = response.status
    if (status == 303 && !(method in ("GET", "HEAD"))) || (status in (301, 302) && method == "POST")
        method, body, hidden, fields = "GET", nothing, nothing, String[]
        filter!(h -> !(lowercase(first(h)) in BODYHEADERS), headers)
    end
    if !sameorigin(request.url, url)
        filter!(h -> !secretheader(first(h), request.secret), headers)
        body == hidden || refuse(request,
            "redirect to another server refused, as the request body holds credentials")
    end
    return Request(method, url, headers, body, hidden, request.timeout, request.secret, fields,
                   request.cache, request.repeatable || method in REPEATABLE)
end

# Cookies are kept only while the redirects of one request are followed.
const Jar = Dict{Tuple{String,Int},Vector{Pair{String,String}}}

origin(url::URI) = (lowercase(url.host), portnumber(url))

function keepcookies!(jar::Jar, response::Response)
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
    isempty(header(headers, "user-agent")) && push!(headers, "User-Agent" => USERAGENT)
    cookies = get(jar, origin(request.url), nothing)
    if cookies !== nothing
        given = header(headers, "cookie")
        filter!(h -> lowercase(first(h)) != "cookie", headers)
        kept = join(("$k=$v" for (k, v) in cookies), "; ")
        push!(headers, "Cookie" => isempty(given) ? kept : "$given; $kept")
    end
    return withheaders(request, headers)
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
Exchange `request` and follow its redirects. `exchange(request)` makes one exchange and
returns the response and the error that cut it short, if one did. Returns the last request
as sent, its response and that error. With `redirect = false` one exchange is made.
"""
function follow(exchange, request::Request; redirect = true, upgrade = false)
    jar = Jar()
    for _ in 0:MAXREDIRECTS
        sent = outgoing(request, jar)
        @debug "AstroQuery request" method = sent.method url = redacturl(sent) headers =
            redactheaders(sent.headers, sent.secret) bytes = sent.body === nothing ? 0 : length(sent.body)
        start = time()
        response, failure = exchange(sent)
        response === nothing && return sent, response, failure
        @debug "AstroQuery response" status = response.status bytes = length(response.body) seconds =
            round(time() - start; digits = 3)
        keepcookies!(jar, response)
        following = redirect && failure === nothing ?
            redirected(request, response; upgrade) : nothing
        following === nothing && return sent, response, failure
        request = following
    end
    refuse(request, "more than $MAXREDIRECTS redirects")
end

"""
    perform(request; transport, check = true, cacheif, redirect = true, upgrade = false)

Make `request` and follow its redirects.

- Credentials are not sent on to another server, and a redirect from HTTPS to HTTP is
  refused. With `upgrade`, a redirect to HTTP on the same server is followed over HTTPS
  instead. With `redirect = false`, a redirect is returned as it is.
- A request that may be repeated, see [`AstroQuery.Request`](@ref), is made again after a
  failed connection or a busy server (status 429, 502, 503 or 504), up to the configured
  `retries`. The wait is what the server asks for in `Retry-After`, or else 1 s, then twice
  as long each time. A server that asks for more than a minute is not waited for, and a
  timeout is not tried again.
- An error status, 400 or more, throws [`RemoteServiceError`](@ref). With `check = false`
  the response is returned, e.g., to read the message in its body.
- `transport` is the configured one by default, see [`withconfig`](@ref).
- A request made with `cache` is answered from the cache while its entry is fresh. A
  response is kept if its status says success, it is not a VOTable that reports an error
  and `cacheif(response)` is true.

Set the environment variable `JULIA_DEBUG=AstroQuery` to log each exchange. Credentials are
hidden and bodies are not logged.
"""
function perform(request::Request; transport::AbstractTransport = currenttransport(), check = true,
                 cacheif = response -> true, redirect = true, upgrade = false)
    entry = cacheentry(request, transport)
    if entry !== nothing
        cached = readcache(entry)
        if cached !== nothing
            @debug "AstroQuery cache hit" url = redacturl(request)
            return cached
        end
    end
    sent, response, _ = follow(sent -> (persist(transport, sent), nothing), request; redirect,
                               upgrade)
    check && response.status >= 400 &&
        throw(RemoteServiceError(redacturl(sent), response.status, excerpt(response, sent)))
    entry !== nothing && 200 <= response.status < 300 && !haserror(response) &&
        cacheif(response) && writecache(entry, response)
    return response
end
