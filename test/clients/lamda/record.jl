# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV test/clients/lamda/record.jl
#
# where ENV is an environment that holds this AstroQuery. The database changes now and then,
# so the numbers may. Read the files before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 300) do
    for (label, call) in pairs(CALLS)
        println(label, ": ", summary(call()))
    end
end
