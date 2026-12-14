# What a VOTable says of its query. A service reports it in INFO elements, before the data
# and, if the answer is cut short or fails partway, again after it.

const ATTRIBUTES = raw"""((?:\s+[\w.:-]+\s*=\s*(?:"[^"]*"|'[^']*'))*)"""
const INFOELEMENT = Regex("<(?:[\\w.-]+:)?INFO(?=[\\s/>])" * ATTRIBUTES *
                          "\\s*(?:/>|>(.*?)</(?:[\\w.-]+:)?INFO\\s*>)", "s")
const ATTRIBUTE = r"""([\w.:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"""

const ENTITIES = Dict("amp" => "&", "lt" => "<", "gt" => ">", "quot" => "\"", "apos" => "'")

function entity(found)
    name = SubString(found, 2, prevind(found, lastindex(found)))
    startswith(name, '#') || return get(ENTITIES, name, String(found))
    code = startswith(name, "#x") ? tryparse(Int, SubString(name, 3); base = 16) :
           tryparse(Int, SubString(name, 2))
    return code !== nothing && isvalid(Char, code) ? string(Char(code)) : String(found)
end

function unescapexml(text::AbstractString)
    text = replace(text, "<![CDATA[" => "", "]]>" => "")
    return replace(text, r"&(?:#x[0-9a-fA-F]+|#\d+|\w+);" => entity)
end

# The document may be in another encoding than UTF-8, which a Regex does not take.
function utf8(body)
    text = String(copy(body))
    return isvalid(text) ? text : String(map(Char, body))
end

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
    AstroQuery.VO.querystatus(body) -> QueryStatus

Read the status of a query from a VOTable, without reading its data.
"""
function querystatus(body::AbstractVector{UInt8})
    found = istext(body) ? readinfos(utf8(body)) : Info[]
    states = [(uppercase(i.value), i) for i in found if uppercase(i.name) == "QUERY_STATUS"]
    errors = [i.text for (value, i) in states if value == "ERROR"]
    isempty(errors) || return QueryStatus(:error, join(filter(!isempty, errors), "\n"), found)
    any(==("OVERFLOW") ∘ first, states) && return QueryStatus(:overflow, "", found)
    any(==("OK") ∘ first, states) && return QueryStatus(:ok, "", found)
    return QueryStatus(:none, "", found)
end

# Some services send a web page, with a status of success, while they are down.
const WEBPAGE = r"\A(?:\s|\ufeff|<\?xml.*?\?>|<!--.*?-->)*<(?:!doctype\s+html|html)(?![\w:-])"is
const PAGETITLE = r"<title\b[^>]*>(.*?)</title>"is

# The error for a response that cannot be read as a table. A web page in place of one is a
# failure of the service, and its title often says why.
function readfailure(request::Request, response::Response, why)
    url = redacturl(request)
    text = utf8(response.body)
    occursin(WEBPAGE, text) || return TableParseError("the answer of $url $why")
    found = match(PAGETITLE, text)
    title = found === nothing ? "" :
            strip(replace(unescapexml(found[1]), r"[\s\p{Cc}]+" => " "))
    title = scrub(title, request)
    message = "the service sent a web page, not a table"
    isempty(title) || (message *= ": " * first(title, 200))
    return RemoteServiceError(url, response.status, message)
end

# Raise what a response reports as wrong, and otherwise return its status. A request that
# the service turns down is a bad query; other failures are the service's.
function checkresponse(request::Request, response::Response)
    status = querystatus(response.body)
    failed = status.state === :error
    failed || response.status >= 400 || return status
    message = failed ? scrub(status.message, request) : excerpt(response, request)
    failed && response.status in (200, 400) && throw(InvalidQuery(message))
    throw(RemoteServiceError(redacturl(request), response.status, message))
end
