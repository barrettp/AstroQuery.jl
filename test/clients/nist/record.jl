# Record the answers that the tests replay. Run it, with the network, after a change to a
# query:
#
#     julia --project=ENV test/clients/nist/record.jl
#
# where ENV is an environment that holds this AstroQuery. The database changes now and then,
# so the numbers may. Read the files before committing them.

include("calls.jl")

const FIXTURES = joinpath(@__DIR__, "fixtures")

rm(FIXTURES; force = true, recursive = true)
recording = AstroQuery.RecordTransport(FIXTURES)
withconfig(transport = recording, cache = false, timeout = 300) do
    for (label, call) in pairs(CALLS)
        # The query of an unknown spectrum is refused, and the refusal is what is recorded.
        try
            println(label, ": ", summary(call()))
        catch err
            err isa AstroQuery.InvalidQuery || rethrow()
            println(label, ": ", sprint(showerror, err))
        end
    end
end
