# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV test/clients/mpc/record.jl
#
# where ENV is an environment that holds this AstroQuery. The orbits and observations change as
# the MPC works, so the numbers may. Read the files before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

# The list of all observatories is large, so only a part of it is kept.
const KEPT = ["000", "500", "566", "608", "F51", "G96", "250"]

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 300) do
    for (label, call) in pairs(CALLS)
        println(label, ": ", summary(call()))
    end
end

for file in filter(endswith(".body"), readdir(FIXTURES; join = true))
    page = read(file, String)
    occursin("\"obscode\"", page) && startswith(page, "{") || continue
    entries = [m.match for m in eachmatch(r"\n  \"([A-Z0-9]{3})\": \{.*?\n  \}"s, page)
               if m[1] in KEPT]
    write(file, "{" * join(entries, ",") * "\n}\n")
end
