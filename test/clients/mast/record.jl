# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV test/clients/mast/record.jl [call ...]
#
# where ENV is an environment that holds this AstroQuery, SkyCoords and Unitful. With names of
# calls, only these are recorded and added to the others. MAST takes some minutes over them.
# Read the files before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

chosen = Symbol.(ARGS)
isempty(chosen) && rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false) do
    for (label, call) in pairs(CALLS)
        isempty(chosen) || label in chosen || continue
        try
            println(label, ": ", call(Mast()))
        catch err
            err isa InvalidQuery || rethrow()
            println(label, ": rejected: ", err.message)
        end
    end
end
