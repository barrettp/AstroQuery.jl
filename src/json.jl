# Reading JSON, for the services that have no better way to answer.

"""
    AstroQuery.readjson(text)

The value that a JSON text holds: a `Dict`, a `Vector`, a `String`, a number, a `Bool`, or
`missing` for `null`. Text that is not JSON throws an `ArgumentError`. It is here for the
service clients, not as a library for JSON.
"""
function readjson(text::AbstractString)
    value, i = jsonvalue(text, blank(text, firstindex(text)))
    blank(text, i) > lastindex(text) || throw(ArgumentError("text after the JSON value"))
    return value
end

function blank(text, i)
    while i <= lastindex(text) && text[i] in (' ', '\t', '\r', '\n')
        i += 1
    end
    return i
end

function expect(text, i, c)
    i <= lastindex(text) && text[i] == c || throw(ArgumentError("expected $c in JSON"))
    return nextind(text, i)
end

const WORDS = ("true" => true, "false" => false, "null" => missing, "NaN" => NaN)

function jsonvalue(text, i)
    i <= lastindex(text) || throw(ArgumentError("JSON ends early"))
    c = text[i]
    c == '"' && return jsonstring(text, i)
    c == '[' && return jsonlist(text, i)
    c == '{' && return jsonobject(text, i)
    for (word, value) in WORDS
        startswith(SubString(text, i), word) && return value, i + ncodeunits(word)
    end
    found = match(r"-?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?", text, i)
    found === nothing || found.offset != i && throw(ArgumentError("not a JSON value"))
    found === nothing && throw(ArgumentError("not a JSON value"))
    whole = tryparse(Int, found.match)
    return something(whole, parse(Float64, found.match)), i + ncodeunits(found.match)
end

const ESCAPES = Dict('"' => '"', '\\' => '\\', '/' => '/', 'b' => '\b', 'f' => '\f',
                     'n' => '\n', 'r' => '\r', 't' => '\t')

function hexadecimal(text, i)
    i + 3 <= ncodeunits(text) || throw(ArgumentError("a \\u of JSON ends early"))
    return parse(UInt16, SubString(text, i, i + 3); base = 16), i + 4
end

function jsonstring(text, i)
    i = expect(text, i, '"')
    out = IOBuffer()
    while i <= lastindex(text)
        c = text[i]
        c == '"' && return String(take!(out)), i + 1
        if c != '\\'
            write(out, c)
            i = nextind(text, i)
            continue
        end
        i < lastindex(text) || break
        code = text[i+1]
        i += 2
        if code == 'u'
            unit, i = hexadecimal(text, i)
            # A character beyond the first 65536 is written as two halves.
            if 0xd800 <= unit < 0xdc00 && startswith(SubString(text, i), "\\u")
                low, i = hexadecimal(text, i + 2)
                write(out, Char(0x10000 + (UInt32(unit - 0xd800) << 10) + (low - 0xdc00)))
            else
                write(out, Char(unit))
            end
        else
            haskey(ESCAPES, code) || throw(ArgumentError("a \\$code in JSON"))
            write(out, ESCAPES[code])
        end
    end
    throw(ArgumentError("a string of JSON does not end"))
end

function jsonlist(text, i)
    list = Any[]
    i = blank(text, expect(text, i, '['))
    i <= lastindex(text) && text[i] == ']' && return list, i + 1
    while true
        value, i = jsonvalue(text, i)
        push!(list, value)
        i = blank(text, i)
        i <= lastindex(text) && text[i] == ',' || return list, expect(text, i, ']')
        i = blank(text, i + 1)
    end
end

function jsonobject(text, i)
    object = Dict{String,Any}()
    i = blank(text, expect(text, i, '{'))
    i <= lastindex(text) && text[i] == '}' && return object, i + 1
    while true
        name, i = jsonstring(text, i)
        i = blank(text, expect(text, blank(text, i), ':'))
        object[name], i = jsonvalue(text, i)
        i = blank(text, i)
        i <= lastindex(text) && text[i] == ',' || return object, expect(text, i, '}')
        i = blank(text, i + 1)
    end
end
