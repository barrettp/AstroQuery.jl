# Tests of the Data Lab client, which replay recorded answers and so need no network.

module DatalabTests
using Test, Tables
using AstroQuery: DataAPI, DatalabClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, and keeps what it was asked.
struct Server <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Server(answers...) = Server(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    answer = get(transport.answers, first(split(string(request.url), '?')), nothing)
    answer === nothing && return AstroQuery.Response(request.url, 404, Pair{String,String}[],
                                                     Vector{UInt8}("not found"))
    body = answer isa Function ? answer(request) : answer
    return AstroQuery.Response(request.url, 200, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
end

# The text that a request carried.
sent(request) = request.body === nothing ? "" : String(copy(request.body))

# On Julia 1.10 the settings are lost under `@test_logs`, so it goes around this.
replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false)

# What a call throws, to read its message.
function thrown(call; transport = REPLAY)
    try
        replaying(call; transport)
    catch err
        return err
    end
    return nothing
end

const SERVICE = "https://datalab.noirlab.edu/tap"

# The query that was sent to the service.
function adqlof(request)
    query = match(r"(?:^|&)QUERY=([^&]*)", sent(request))
    return AstroQuery.URIs.unescapeuri(replace(query[1], '+' => ' '))
end

votable(fields, rows...) = """<?xml version="1.0" encoding="utf-8"?>
<VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
""" * join(["""<FIELD name="$f" datatype="char" arraysize="*"/>""" for f in fields]) *
    "<DATA><TABLEDATA>" *
    join(["<TR>" * join(["<TD>$v</TD>" for v in row]) * "</TR>" for row in rows]) *
    "</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"

fake(answer = votable(["x"], ["1"]); kw...) = Server("$SERVICE/sync" => answer; kw...)

# The query that was sent, for a call to the service above.
function adql(call; transport = fake())
    replaying(call; transport)
    return adqlof(last(transport.asked))
end

# The angle between two places of the sky, in degrees.
function separation(ra1, dec1, ra2, dec2)
    a = sind((dec2 - dec1) / 2)^2 + cosd(dec1) * cosd(dec2) * sind((ra2 - ra1) / 2)^2
    return 2 * asind(sqrt(a))
end

@testset "Data Lab" begin
    datalab = Datalab()

    @testset "settings" begin
        @test sprint(show, datalab) == "Datalab(\"https://datalab.noirlab.edu/tap\")"
        @test VO.TAPService(datalab).url == SERVICE
        @test Datalab(mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
    end

    @testset "catalogs" begin
        r = replaying(() -> CALLS.catalogs(datalab))
        @test propertynames(r) == (:catalog, :schema, :title) && r.catalog == ["ls_dr10.photo_z"]
        @test r.schema == ["ls_dr10"] && Tables.istable(r)
        r = replaying(() -> CALLS.survey(datalab))
        @test r.catalog == ["hipparcos2.main"] && occursin("Main table", only(r.title))
    end

    @testset "columns" begin
        r = replaying(() -> CALLS.columns(datalab))
        @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
        @test length(r.column) == 63 && "ra" in r.column && "dec" in r.column
        i = findfirst(==("ra"), r.column)
        @test occursin("pos.eq.ra", r.ucd[i])
    end

    @testset "a circle" begin
        r = replaying(() -> CALLS.cone(datalab))
        @test propertynames(r) == (:source_id, :ra, :dec, :phot_g_mean_mag) && length(r.ra) == 59
        @test eltype(r.source_id) == Int64 && eltype(r.ra) == Float64 && !istruncated(r)
        @test all(separation.(r.ra, r.dec, 10.68479, 41.269065) .<= 0.005 + 1e-9)
        @test VOTable.fields(r)[2].unit == "deg"
    end

    @testset "a box" begin
        r = replaying(() -> CALLS.box(datalab))
        @test length(r.ra) == 20 && !istruncated(r)
        # 0.01° wide on the sky is more in right ascension, by the cosine of the declination.
        wide = 0.005 / cosd(41.269065)
        @test all(abs.(r.ra .- 10.68479) .<= wide * 1.001) && maximum(r.ra) - minimum(r.ra) > 0.009
        @test all(abs.(r.dec .- 41.269065) .<= 0.002 * 1.001) && maximum(r.dec) - minimum(r.dec) > 0.003
    end

    @testset "limits and filters" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(datalab)
        end
        @test istruncated(r) && length(r.source_id) == 2 && length(propertynames(r)) > 100
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.cut(datalab)
        end
        @test istruncated(r) && length(r.source_id) == 5
        r = replaying(() -> CALLS.filtered(datalab))
        @test !isempty(r.source_id) && all(<(15), r.phot_g_mean_mag) && !istruncated(r)
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.sky(datalab)
        end
        @test istruncated(r) && length(r.hip) == 3 && all(<(0.5), r.hpmag)
    end

    @testset "columns of the position" begin
        r = replaying(() -> CALLS.position(datalab))
        @test !isempty(r.hip) && all(separation.(r.radeg, r.dedeg, 10.68479, 41.269065) .<= 5 + 1e-9)
        err = thrown(() -> CALLS.noposition(datalab))
        @test err isa InvalidQuery && occursin("position = (", err.message) &&
              !occursin("Exception", err.message)
    end

    @testset "what the service rejects" begin
        err = thrown(() -> CALLS.nocatalog(datalab))
        @test err isa InvalidQuery && occursin("gaia_dr3.nosuch", err.message)
        err = thrown(() -> CALLS.nocolumn(datalab))
        @test err isa InvalidQuery && occursin("nosuch", err.message)
        err = thrown(() -> columns(datalab, "gaia_dr3.nosuch"); transport = fake(votable(["column"])))
        @test err isa InvalidQuery && occursin("no catalogue", err.message)
    end

    @testset "the queries" begin
        # A circle goes with the function of the index of the database, which is compared with 't'.
        q = adql(() -> query(datalab, CENTER; catalog = GAIA, radius = 0.005u"°",
                             columns = ["source_id", "ra"]))
        @test startswith(q, "SELECT source_id, ra FROM gaia_dr3.gaia_source WHERE ")
        @test occursin("'t' = q3c_radial_query(ra, dec, 10.68479, 41.269065, 0.005)", q)
        @test !occursin("CONTAINS", q) && !occursin("TOP", q)

        q = adql(() -> query(datalab, CENTER; catalog = GAIA, radius = 0.005u"°", maxrec = 7))
        @test startswith(q, "SELECT TOP 8 * FROM gaia_dr3.gaia_source")
        q = adql(() -> query(datalab, CENTER; catalog = GAIA, radius = 0.005u"°", maxrec = 0))
        @test startswith(q, "SELECT TOP 1 *")

        q = adql(() -> query(datalab, CENTER; catalog = GAIA, width = 0.01u"°", height = 0.004u"°"))
        @test count("q3c_radial_query", q) == 1 && count(" AND ", q) == 2 && occursin("ABS(", q)

        q = adql(() -> query(datalab, CENTER; catalog = "hipparcos2.main", radius = 1u"°",
                             position = ["RADEG", "dedeg"]))
        @test occursin("q3c_radial_query(radeg, dedeg,", q)

        q = adql(() -> query(datalab, CENTER; catalog = GAIA, radius = 0.1u"°", columns = :all,
                             filters = ["phot_g_mean_mag" => <(15), "ruwe" => (0.5, 1.4),
                                        "source_id" => [1, 2]]))
        @test occursin(" AND phot_g_mean_mag < 15 AND ruwe BETWEEN 0.5 AND 1.4 AND source_id IN (1, 2)", q)

        q = adql(() -> query(datalab; catalog = GAIA, columns = [:source_id, "ra", "RA"], maxrec = 2))
        @test q == "SELECT TOP 3 source_id, ra FROM gaia_dr3.gaia_source"
        q = adql(() -> query(datalab; catalog = GAIA, filters = "phot_g_mean_mag" => <(1)))
        @test q == "SELECT * FROM gaia_dr3.gaia_source WHERE phot_g_mean_mag < 1"

        q = adql(() -> catalogs(datalab; words = "Photometric O'Neil", schema = "ls_dr10"))
        @test occursin("LOWER(table_name) LIKE '%photometric%'", q) && occursin("'%o''neil%'", q) &&
              occursin("schema_name = 'ls_dr10'", q)
        q = adql(() -> catalogs(datalab))
        @test !occursin("WHERE", q) && occursin("ORDER BY schema_name, table_name", q)
        q = adql(() -> columns(datalab, " gaia_dr3.gaia_source "); transport = fake(votable(["column"], ["ra"])))
        @test occursin("table_name = 'gaia_dr3.gaia_source'", q)
    end

    @testset "more than one mirror" begin
        d = Datalab(mirrors = ["https://one.example.org/tap", "https://two.example.org/tap"])
        transport = Server("https://two.example.org/tap/sync" => votable(["x"], ["1"]))
        r = replaying(() -> query(d; catalog = GAIA, maxrec = 1); transport)
        @test r.x == ["1"] && length(transport.asked) >= 2
    end

    @testset "a busy service" begin
        busy = """<VOTABLE version="1.2"><RESOURCE type="results"><INFO name="QUERY_STATUS" value="ERROR">""" *
               "CannotGetJdbcConnectionException: Could not get JDBC Connection; nested exception is " *
               "org.postgresql.util.PSQLException: FATAL: sorry, too many clients already</INFO>" *
               "</RESOURCE></VOTABLE>"
        err = thrown(() -> query(datalab; catalog = GAIA, maxrec = 1); transport = fake(busy))
        @test err isa AstroQuery.RemoteServiceError && occursin("busy", err.message) &&
              occursin("too many clients", err.message)
    end

    @testset "answers that cannot be read" begin
        err = thrown(() -> query(datalab; catalog = GAIA, maxrec = 1); transport = fake("<html></html>"))
        @test err isa AstroQuery.RemoteServiceError || err isa AstroQuery.TableParseError
    end

    @testset "wrong queries" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = fake())
        offline(() -> query(datalab, CENTER; radius = 0.1u"°"))                    # no catalogue
        offline(() -> query(datalab, "M 31"))                                      # no catalogue, no name to resolve
        offline(() -> query(datalab, " "; catalog = GAIA))
        offline(() -> query(datalab; catalog = 5, maxrec = 1))
        offline(() -> query(datalab; catalog = "gaia_source", maxrec = 1))        # no schema
        offline(() -> query(datalab; catalog = "a.b; DROP TABLE x", maxrec = 1))
        offline(() -> query(datalab; catalog = "a.b.c", maxrec = 1))
        offline(() -> query(datalab; catalog = GAIA))                             # all of it
        offline(() -> query(datalab; catalog = GAIA, maxrec = -1))
        offline(() -> query(datalab; catalog = GAIA, maxrec = "5"))
        offline(() -> query(datalab; catalog = GAIA, columns = "ra FROM x", maxrec = 1))
        offline(() -> query(datalab; catalog = GAIA, columns = String[], maxrec = 1))
        offline(() -> query(datalab; catalog = GAIA, filters = "1=1 OR mag" => 1, maxrec = 1))
        offline(() -> query(datalab, CENTER; catalog = GAIA, radius = 1u"°", position = "ra"))
        offline(() -> query(datalab, CENTER; catalog = GAIA, radius = 1u"°", position = ("ra",)))
        offline(() -> query(datalab, CENTER; catalog = GAIA, radius = 1u"°", position = ("ra", "d ec")))
        offline(() -> query(datalab, CENTER; catalog = GAIA, width = 190u"°", height = 1u"°"))
        offline(() -> catalogs(datalab; words = "100%"))
        offline(() -> columns(datalab, "gaia_source"))
        offline(() -> columns(datalab, "a.b' OR 'x"))
    end
end

end
