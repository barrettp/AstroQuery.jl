# Some services send a web page, with a status of success, while they are down.

const WEBPAGE = r"\A(?:\s|﻿|<\?xml.*?\?>|<!--.*?-->)*<(?:!doctype\s+html|html)(?![\w:-])"is
const PAGETITLE = r"<title\b[^>]*>(.*?)</title>"is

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

iswebpage(text::AbstractString) = occursin(WEBPAGE, text)

# What to say of a web page that came in place of something else. Its title often says why.
function pagemessage(text::AbstractString, request::Request, wanted)
    found = match(PAGETITLE, text)
    title = found === nothing ? "" :
            strip(replace(unescapexml(found[1]), r"[\s\p{Cc}]+" => " "))
    title = scrub(title, request)
    message = "the service sent a web page, not $wanted"
    isempty(title) || (message *= ": " * first(title, 200))
    return message
end
