# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV test/clients/keck/record.jl
#
# where ENV is an environment that holds this AstroQuery and Unitful. The archive grows, so
# the rows may change. Read the files before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 300) do
    for (label, call) in pairs(CALLS)
        println(label, ": ", summary(call()))
    end
end
