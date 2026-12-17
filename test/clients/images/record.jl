# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV test/clients/images/record.jl
#
# where ENV is an environment that holds this AstroQuery, SkyCoords and Unitful. The archive
# changes now and then, so the files may. Read them before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 600) do
    for (label, call) in pairs(CALLS)
        # A collection that does not exist is rejected, after its name is looked up.
        try
            println(label, ": ", summary(call()))
        catch err
            err isa InvalidQuery || rethrow()
            println(label, ": rejected: ", err.message)
        end
    end
end
