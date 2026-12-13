# Shared by the transport tests.

using AstroQuery: AstroQuery, Request, Response

"Run `f` with no proxy and with an empty home folder, so that no real `.netrc` is read."
function isolated(f)
    proxies = ("http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY")
    mktempdir() do home
        withenv("HOME" => home, (name => nothing for name in proxies)...) do
            f(home)
        end
    end
end

"A transport that answers from a list and records what it is given."
struct Scripted <: AstroQuery.AbstractTransport
    responses::Vector{Tuple{Int,Vector{Pair{String,String}},Vector{UInt8}}}
    sent::Vector{Request}
end
scripted(responses...) = Scripted([answer(r...) for r in responses], Request[])

answer(status::Int, headers = Pair{String,String}[], body = "") =
    (status, Vector{Pair{String,String}}(headers), Vector{UInt8}(body))

"A redirect to `location`, as arguments of `scripted`."
to(status, location) = (status, ["location" => location])

function AstroQuery.send(t::Scripted, request::Request)
    push!(t.sent, request)
    status, headers, body = t.responses[min(length(t.sent), end)]
    return Response(request.url, status, headers, copy(body))
end

"The error that `f` throws."
function thrown(f)
    try
        f()
    catch err
        return err
    end
    return nothing
end
