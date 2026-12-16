# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV test/clients/lines/record.jl
#
# where ENV is an environment that holds this AstroQuery and Unitful. CDMS names the table of
# a search anew each time, so all calls are recorded together. Read the files before
# committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

# The table of species of CDMS is large, so only a part of it is kept: the species of the
# lines that were recorded, and these.
const KEPT = [3501, 4501, 28503, 28505, 28512, 29503, 30502, 32504]

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 120) do
    for (label, call) in pairs(CALLS)
        println(label, ": ", summary(call()))
    end
end

bodies = filter(endswith(".body"), readdir(FIXTURES; join = true))
tables = [read(file, String) for file in bodies]
# The tag of a line stands in the columns 51 to 57.
found = [parse(Int, strip(line[51:57], [' ', '-']))
         for page in tables if occursin("<pre>", page)
         for line in split(page, '\n') if startswith(line, r"\s+\d+\.\d")]
kept = union(KEPT, found)
for (file, page) in zip(bodies, tables)
    occursin("Partition Functions", page) || continue
    rows = filter(split(page, '\n')) do row
        m = match(r"^\s*(\d{3,6})\s", row)
        return m === nothing || parse(Int, m[1]) in kept
    end
    write(file, join(rows, '\n'))
end
