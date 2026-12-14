# Tests of the VizieR client, which replay recorded answers and so need no network.

using Test, Aqua, Tables
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# Only the mirror at the CfA answers, as when the answers were recorded. Others give a page.
struct Down <: AstroQuery.AbstractTransport
    hosts::Vector{String}
    status::Int
end

function AstroQuery.send(transport::Down, request::AstroQuery.Request)
    push!(transport.hosts, request.url.host)
    request.url.host == "vizier.cfa.harvard.edu" && return AstroQuery.send(REPLAY, request)
    return AstroQuery.Response(request.url, transport.status, Pair{String,String}[],
                               Vector{UInt8}("<html>Page unavailable</html>"))
end

# A service that gives the same answer to everything.
struct Says <: AstroQuery.AbstractTransport
    body::String
end

AstroQuery.send(transport::Says, request::AstroQuery.Request) =
    AstroQuery.Response(request.url, 200, Pair{String,String}[], Vector{UInt8}(transport.body))

votable(infos) = "<VOTABLE version=\"1.4\">$infos<RESOURCE></RESOURCE></VOTABLE>"

# On Julia 1.10 the settings are lost under `@test_logs`, so it goes around this.
replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false)

# What a call throws, to read its message.
function thrown(call)
    try
        replaying(call)
    catch err
        return err
    end
    return nothing
end

@testset "AstroQueryVizier" begin
    vizier = Vizier(mirrors = CFA)

    @testset "objects" begin
        replaying() do
            r = CALLS.name(vizier)
            @test r isa TableList && collect(keys(r)) == [HIP]
            @test r[HIP].HIP == [91262]                      # Vega
            @test !istruncated(r[1])
        end
    end

    @testset "regions" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.cone(vizier)
        end
        @test collect(keys(r)) == ["II/246/out"]
        @test length(r[1].RAJ2000) == 3 && istruncated(r[1])
        @test Tables.istable(r[1])

        replaying() do
            # The width runs from east to west, and the height from south to north.
            offsets(t) = (maximum(abs, (t[Symbol("_RA.icrs")] .- 279.2347) .*
                                       cosd.(t[Symbol("_DE.icrs")])),
                          maximum(abs, t[Symbol("_DE.icrs")] .- 38.7837))
            east, north = offsets(CALLS.wide(vizier)[HIP])
            @test 0.5 < east <= 2.01 && north <= 0.51
            east, north = offsets(CALLS.tall(vizier)[HIP])
            @test east <= 0.51 && 0.5 < north <= 2.01

            @test all(t -> isempty(t.HIP), values(CALLS.empty(vizier)))
        end
    end

    @testset "columns, filters and order" begin
        r = replaying(() -> CALLS.columns(vizier))[1]
        @test :_r in propertynames(r) && :Jcmsig in propertynames(r) && :Qflg in propertynames(r)
        @test issorted(r._r)
        @test all(<(16), skipmissing(r.Jmag))

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(vizier)
        end
        @test length(propertynames(r[1])) > 50

        replaying() do
            t = CALLS.bright(vizier)[HIP]
            @test length(t.Vmag) == 15 && all(<(1), t.Vmag)
            @test !istruncated(t)
        end
    end

    @testset "several tables" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.two(vizier)
        end
        @test collect(keys(r)) == ["II/246/out", "I/355/gaiadr3"]
        @test all(istruncated, values(r))
    end

    @testset "what VizieR does not know" begin
        for (call, part) in (CALLS.nocatalog => "not found: XYZ/999",
                             CALLS.halfknown => "XYZ/999",
                             CALLS.nofilter => "nosuch",
                             CALLS.nocolumn => "'nosuch' unknown",
                             CALLS.nosort => "'nosuch' unknown",
                             CALLS.badvalue => "<abc",
                             CALLS.columnsofnone => "XYZ/999")
            err = thrown(() -> call(vizier))
            @test err isa InvalidQuery && occursin(part, err.message)
        end
    end

    @testset "catalogues and columns" begin
        replaying() do
            found = CALLS.search(vizier)
            @test propertynames(found) == (:catalog, :title)
            @test "I/239" in found.catalog
            columns = CALLS.columnsof(vizier)
            @test propertynames(columns) ==
                  (:table, :column, :unit, :ucd, :datatype, :description)
            @test all(==("II/246/out"), columns.table)
            i = findfirst(==("Jmag"), columns.column)
            @test columns.unit[i] == "mag" && columns.ucd[i] == "phot.mag;em.IR.J"
            @test ismissing(columns.unit[findfirst(==("Qflg"), columns.column)])
        end
    end

    @testset "status" begin
        one = Says(votable("<INFO name=\"QUERY_STATUS\" value=\"ERROR\">no room</INFO>"))
        err = thrown(() -> withconfig(() -> CALLS.bright(vizier); transport = one))
        @test err isa InvalidQuery && occursin("no room", err.message)
        # An interrupted answer that is not a cut table is the fault of the service.
        stopped = Says(votable("<INFO name=\"Error\" value=\"(pipe) Request has been interrupted\"/>"))
        @test_throws RemoteServiceError replaying(() -> CALLS.bright(vizier); transport = stopped)
        @test_throws TableParseError replaying(() -> CALLS.bright(vizier);
                                               transport = Says("Sorry"))
        page = Says("<html><title>Down for maintenance</title></html>")
        err = thrown(() -> replaying(() -> CALLS.bright(vizier); transport = page))
        @test err isa RemoteServiceError && endswith(err.message, "Down for maintenance")
    end

    @testset "mirrors" begin
        for status in (404, 503)
            down = Down(String[], status)
            every = Vizier()
            @test every.mirrors[1:3] == ["https://vizier.cds.unistra.fr/viz-bin",
                                       "https://vizier.idia.ac.za/viz-bin", CFA]
            @test_logs (:warn, r"mirror failed") match_mode = :any replaying(transport = down) do
                CALLS.bright(every)
                CALLS.bright(every)
            end
            # The one that answered is asked first from then on.
            @test down.hosts == ["vizier.cds.unistra.fr", "vizier.idia.ac.za",
                                 "vizier.cfa.harvard.edu", "vizier.cfa.harvard.edu"]
            @test repr(every) == "Vizier($(repr(CFA)))"
        end
        # A query that is rejected is not tried elsewhere.
        down = Down(String[], 503)
        replaying(transport = down) do
            @test_throws InvalidQuery CALLS.nocatalog(Vizier(mirrors = [CFA, "https://x.example.org"]))
        end
        @test down.hosts == ["vizier.cfa.harvard.edu"]
        @test_throws ArgumentError Vizier(mirrors = String[])
    end

    @testset "arguments" begin
        replaying() do
            @test_throws InvalidQuery query(vizier, "  "; catalog = HIP)
            @test_throws InvalidQuery query(vizier, VEGA; radius = 1u"°")          # no catalogue
            @test_throws InvalidQuery query(vizier)
            @test_throws InvalidQuery query(vizier; catalog = "a,b")
            @test_throws InvalidQuery query(vizier; catalog = String[])
            @test_throws InvalidQuery query(vizier, VEGA; catalog = HIP)           # no size
            @test_throws InvalidQuery query(vizier; catalog = HIP, maxrec = 0)
            @test_throws InvalidQuery query(vizier; catalog = HIP, maxrec = 1.5)
            # A column name must not pass for an option of VizieR.
            @test_throws InvalidQuery query(vizier; catalog = HIP, columns = "-out.all")
            @test_throws InvalidQuery query(vizier; catalog = HIP, filters = "-c" => "M31")
            @test_throws InvalidQuery query(vizier; catalog = HIP, sort = "--Vmag")
            @test_throws InvalidQuery listcatalogs(vizier)
            @test_throws InvalidQuery listcatalogs(vizier; words = "  ")
            @test_throws ReplayError query(vizier; catalog = "no/such/recording")
        end
    end

    # The client uses no name of AstroQuery that AstroQuery does not offer.
    if isdefined(Base, :ispublic)
        @testset "public names" begin
            source = read(joinpath(@__DIR__, "..", "src", "AstroQueryVizier.jl"), String)
            used = Tuple{Module,Symbol}[]
            modules = Dict(:AstroQuery => AstroQuery, :VO => AstroQuery.VO,
                           :VOTable => AstroQuery.VOTable)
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
            @test length(used) > 15
            @test [name for (m, name) in used if !Base.ispublic(m, name)] == []
        end
    end

    @testset "quality" begin
        Aqua.test_all(AstroQueryVizier)
    end
end
