# What a VOTable says of its query. A service reports it in INFO elements, before the data
# and, if the answer is cut short or fails partway, again after it.

const ATTRIBUTES = raw"""((?:\s+[\w.:-]+\s*=\s*(?:"[^"]*"|'[^']*'))*)"""
const INFOELEMENT = Regex("<(?:[\\w.-]+:)?INFO(?=[\\s/>])" * ATTRIBUTES *
                          "\\s*(?:/>|>(.*?)</(?:[\\w.-]+:)?INFO\\s*>)", "s")
const ATTRIBUTE = r"""([\w.:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"""

function readinfos(document::AbstractString)
    occursin("<!--", document) && (document = replace(document, r"<!--.*?-->"s => ""))
    return map(eachmatch(INFOELEMENT, document)) do found
        attributes = Dict(String(a[1]) => unescapexml(something(a[2], a[3]))
                          for a in eachmatch(ATTRIBUTE, found[1]))
        text = found[2] === nothing ? "" : String(strip(unescapexml(found[2])))
        Info(get(attributes, "name", ""), get(attributes, "value", ""), text)
    end
end

"""
    AstroQuery.VO.QueryStatus

What a response says of its query. `state` is `:ok`, `:overflow` if the result was cut
short, `:error`, or `:none` if it does not say. `message` is what an error says, and `infos`
are all the INFO elements, as [`AstroQuery.VOTable.Info`](@ref).
"""
struct QueryStatus
    state::Symbol
    message::String
    infos::Vector{Info}
end

"""
    AstroQuery.VO.status(response) -> AstroQuery.VO.QueryStatus

Read the status of a query from the VOTable of a response, without reading its data.
"""
function status(response::Response)
    body = response.body
    found = istext(body) ? readinfos(utf8(body)) : Info[]
    states = [(uppercase(i.value), i) for i in found if uppercase(i.name) == "QUERY_STATUS"]
    errors = [i.text for (value, i) in states if value == "ERROR"]
    isempty(errors) || return QueryStatus(:error, join(filter(!isempty, errors), "\n"), found)
    any(==("OVERFLOW") ∘ first, states) && return QueryStatus(:overflow, "", found)
    any(==("OK") ∘ first, states) && return QueryStatus(:ok, "", found)
    return QueryStatus(:none, "", found)
end

"""
    AstroQuery.VO.failure(request, response, why) -> Exception
    AstroQuery.VO.failure(job) -> Exception

The error for what went wrong, returned for the caller to throw.

For a response that cannot be read as a table, of which `why` says how, it is a
[`TableParseError`](@ref AstroQuery.TableParseError), or a
[`RemoteServiceError`](@ref AstroQuery.RemoteServiceError) if the response is a web page,
which is a failure of the service. For a job that failed, it is what the same query would
have raised at once.
"""
function failure(request::Request, response::Response, why)
    url = redacturl(request)
    text = utf8(response.body)
    iswebpage(text) || return TableParseError("the answer of $url $why")
    return RemoteServiceError(url, response.status, pagemessage(text, request, "a table"))
end

# Raise what a response reports as wrong, and otherwise return its status. A request that
# the service turns down is a bad query; other failures are the service's.
function checkresponse(request::Request, response::Response)
    said = status(response)
    failed = said.state === :error
    failed || response.status >= 400 || return said
    message = failed ? scrub(said.message, request) : excerpt(response, request)
    failed && response.status in (200, 400) && throw(InvalidQuery(message))
    throw(RemoteServiceError(redacturl(request), response.status, message))
end
