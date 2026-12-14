# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV lib/AstroQueryVizier/test/record.jl
#
# where ENV is an environment that holds this AstroQueryVizier and AstroQuery, SkyCoords and
# Unitful. Read the files before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 60) do
    for (label, call) in pairs(CALLS)
        try
            println(label, ": ", call(Vizier(mirrors = CFA)))
        catch err
            err isa InvalidQuery || rethrow()
            println(label, ": rejected: ", err.message)
        end
    end
end
