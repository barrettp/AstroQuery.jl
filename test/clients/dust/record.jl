# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV test/clients/dust/record.jl
#
# where ENV is an environment that holds this AstroQuery, SkyCoords and Unitful. The service
# names its files anew for each answer, so all calls are recorded together. Read the files
# before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 120) do
    for (label, call) in pairs(CALLS)
        println(label, ": ", summary(call()))
    end
end
