# Tests of the SIMBAD client, which replay recorded answers and so need no network.

using Test, Aqua
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# The mirror at CDS is down: it answers with a page, as it did when the answers of the other
# one were recorded.
struct Down <: AstroQuery.AbstractTransport
    hosts::Vector{String}
    status::Int
end

function AstroQuery.send(transport::Down, request::AstroQuery.Request)
    push!(transport.hosts, request.url.host)
    request.url.host == "simbad.cfa.harvard.edu" && return AstroQuery.send(REPLAY, request)
    return AstroQuery.Response(request.url, transport.status, Pair{String,String}[],
                               Vector{UInt8}("<html>Page unavailable</html>"))
end

# On Julia 1.10 the settings are lost under `@test_logs`, so it goes around this.
replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false)

@testset "AstroQuerySimbad" begin
    simbad = Simbad(mirrors = CFA)

    @testset "objects" begin
        replaying() do
            r = CALLS.name(simbad)
            @test propertynames(r) == (:main_id, :ra, :dec, :coo_err_maj, :coo_err_min,
                :coo_err_angle, :coo_wavelength, :coo_bibcode)
            @test r.main_id == ["M  31"]
            @test r.ra ≈ [10.6847] atol = 1e-3
            @test r.dec ≈ [41.2688] atol = 1e-3
            @test !istruncated(r)
            @test CALLS.apostrophe(simbad).main_id == ["NAME Barnard's star"]
            @test isempty(CALLS.unknown(simbad).main_id)
        end
    end

    @testset "columns" begin
        replaying() do
            r = CALLS.columns(simbad)
            @test propertynames(r)[end-1:end] == (:otype, :sp_type)
            @test count(==(:ra), propertynames(r)) == 1
            err = try
                CALLS.nocolumn(simbad)
            catch err
                err
            end
            @test err isa InvalidQuery && occursin("nosuch", err.message)
        end
    end

    @testset "regions" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.cone(simbad)
        end
        @test length(r.main_id) == 3 && istruncated(r)
        replaying() do
            r = CALLS.box(simbad)
            @test length(r.main_id) == 3 && !istruncated(r)
            @test all(x -> abs(x - 83.6324) < 0.01, r.ra)
        end
    end

    @testset "mirrors" begin
        for status in (404, 503)
            down = Down(String[], status)
            both = Simbad()
            @test both.mirrors == ["https://simbad.cds.unistra.fr/simbad/sim-tap", CFA,
                                   "https://simbad.idia.ac.za/simbad/sim-tap"]
            @test_logs (:warn, r"mirror failed") match_mode = :any replaying(transport = down) do
                CALLS.name(both)
                CALLS.apostrophe(both)
            end
            # The one that answered is asked first from then on.
            @test down.hosts ==
                  ["simbad.cds.unistra.fr", "simbad.cfa.harvard.edu", "simbad.cfa.harvard.edu"]
            @test repr(both) == "Simbad($(repr(CFA)))"
        end
        # A query that is rejected is not tried elsewhere.
        down = Down(String[], 503)
        replaying(transport = down) do
            @test_throws InvalidQuery CALLS.nocolumn(Simbad(mirrors = [CFA, "https://x.example.org"]))
        end
        @test down.hosts == ["simbad.cfa.harvard.edu"]
        @test_throws ArgumentError Simbad(mirrors = String[])
    end

    @testset "arguments" begin
        replaying() do
            @test_throws InvalidQuery query(simbad, "  ")
            @test_throws InvalidQuery query(simbad, CRAB)
            @test_throws InvalidQuery query(simbad, CRAB; radius = 0.1)
            @test_throws ReplayError query(simbad, "an object that was not recorded")
        end
    end

    # The client uses no name of AstroQuery that AstroQuery does not offer.
    if isdefined(Base, :ispublic)
        @testset "public names" begin
            source = read(joinpath(@__DIR__, "..", "src", "AstroQuerySimbad.jl"), String)
            used = Tuple{Module,Symbol}[]
            modules = Dict(:AstroQuery => AstroQuery, :VO => AstroQuery.VO)
            function visit(e::Expr)
                if e.head === :. && length(e.args) == 2 && haskey(modules, e.args[1]) &&
                        e.args[2] isa QuoteNode
                    push!(used, (modules[e.args[1]], e.args[2].value))
                elseif e.head === :using && e.args[1] isa Expr && e.args[1].head === :(:)
                    from, names... = e.args[1].args
                    from.args == [:AstroQuery] &&
                        append!(used, [(AstroQuery, only(n.args)) for n in names])
                end
                foreach(visit, e.args)
            end
            visit(_) = nothing
            visit(Meta.parseall(source))
            @test length(used) > 10
            @test [name for (m, name) in used if !Base.ispublic(m, name)] == []
        end
    end

    @testset "quality" begin
        Aqua.test_all(AstroQuerySimbad)
    end
end
