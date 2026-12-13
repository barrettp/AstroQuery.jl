# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV lib/AstroQuerySimbad/test/record.jl
#
# where ENV is an environment that holds this AstroQuerySimbad and AstroQuery, SkyCoords and
# Unitful. Read the files before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 60) do
    for (label, call) in pairs(CALLS)
        try
            println(label, ": ", length(call(Simbad(mirrors = CFA)).main_id), " rows")
        catch err
            err isa InvalidQuery || rethrow()
            println(label, ": rejected, as expected")
        end
    end
end
