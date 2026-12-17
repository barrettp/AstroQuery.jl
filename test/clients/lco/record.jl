# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV test/clients/lco/record.jl
#
# where ENV is an environment that holds this AstroQuery and Unitful. The archive grows, so
# the frames may change. Read the files before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

# The frames that an answer is cut to: a page holds a hundred, and each is large.
const KEPT = 5

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 300) do
    for (label, call) in pairs(CALLS)
        println(label, ": ", summary(call()))
    end
end

# The `{...}` objects at the top level of the list that starts at `start`, as ranges.
function objects(text, start)
    found = UnitRange{Int}[]
    depth, quoted, escaped, from = 0, false, false, 0
    for i in start:lastindex(text)
        c = text[i]
        if quoted
            escaped ? (escaped = false) : c == '\\' ? (escaped = true) : c == '"' && (quoted = false)
        elseif c == '"'
            quoted = true
        elseif c == '{'
            depth += 1
            depth == 1 && (from = i)
        elseif c == '}'
            depth -= 1
            depth == 0 && push!(found, from:i)
        elseif c == ']' && depth == 0
            break
        end
    end
    return found
end

# What the addresses of files hold besides the file is a signature that runs out and names
# the key of the archive; it is not kept.
unsigned(text) = replace(text, r"(\.fits\.fz|\.jpg|\.fits)\?[^\"]*" => s"\1?versionId=SIGNED")

for file in filter(endswith(".body"), readdir(FIXTURES; join = true))
    text = read(file, String)
    start = findfirst("\"results\":[", text)
    if start !== nothing
        list = objects(text, last(start) + 1)
        if length(list) > KEPT
            text = text[1:first(list[1])-1] * join((text[r] for r in list[1:KEPT]), ",") *
                   text[last(list[end])+1:end]
        end
    end
    write(file, unsigned(text))
end
