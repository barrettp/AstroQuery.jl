# Tests of the ESASky client, which replay recorded answers and so need no network.

module EsaskyTests
using Test, Tables
using AstroQuery: DataAPI, EsaskyClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, or else the address without its
# query, and keeps what it was asked. An answer is a text, or a function of the request.
struct Server <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Server(answers...) = Server(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = string(request.url)
    answer = get(transport.answers, url, get(transport.answers, first(split(url, '?')), nothing))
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

const SERVICE = "https://sky.esa.int/esasky-tap"

# The query that was sent to the service.
function adqlof(request)
    query = match(r"(?:^|&)QUERY=([^&]*)", sent(request))
    return AstroQuery.URIs.unescapeuri(replace(query[1], '+' => ' '))
end

# Descriptors of three missions and a table that lacks a column that they name, as the service
# has them for its own portal.
descriptor(mission, table; ra = "ra", dec = "dec", polygon = false, shown = ["name"]) =
    """{"mission":"$mission","guiLongName":"The $mission","tapTable":"$table","tapRaColumn":"$ra",""" *
    """"tapDecColumn":"$dec","useIntersectPolygonInsteadOfContainsPoint":$polygon,"metadata":[""" *
    join(["""{"tapName":"$c","visible":true}""" for c in shown], ",") *
    """,{"tapName":"hidden","visible":false}]}"""

descriptors(items...) = """{"descriptors":[$(join(items, ","))],"total":$(length(items))}"""

const CATALOGS = descriptors(
    descriptor("Cat-A", "catalogues.cat_a"; shown = ["name", "gone", "mag"]),
    descriptor("Cat-B", "catalogues.cat_b"),            # the table names its position otherwise
    descriptor("Cat-C", "catalogues.cat_c"),            # the table is not there
    descriptor("Cat-D", "catalogues.cat_d"),            # no position can be found
)
const OBSERVATIONS = descriptors(
    descriptor("Obs-A", "observations.obs_a"; ra = "ra_deg", dec = "dec_deg", polygon = true),
    descriptor("Both", "observations.both_o"; polygon = true),
)
const SPECTRA = descriptors(descriptor("Both", "observations.both_s"; polygon = true))

const TABLES = Dict(
    "catalogues.cat_a" => ["name" => "meta.id", "ra" => "pos.eq.ra;meta.main",
                           "dec" => "pos.eq.dec;meta.main", "mag" => "", "hidden" => ""],
    "catalogues.cat_b" => ["name" => "", "right_ascension" => "pos.eq.ra;meta.main",
                           "declination" => "pos.eq.dec;meta.main"],
    "catalogues.cat_d" => ["name" => "", "x" => "", "y" => ""],
    "observations.obs_a" => ["name" => "", "ra_deg" => "", "dec_deg" => "", "fov" => ""],
    "observations.both_o" => ["name" => "", "ra" => "", "dec" => "", "fov" => ""],
    "observations.both_s" => ["name" => "", "ra" => "", "dec" => "", "fov" => ""],
)

votable(fields, rows...) = """<?xml version="1.0" encoding="utf-8"?>
<VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
""" * join(["""<FIELD name="$f" datatype="char" arraysize="*"/>""" for f in fields]) *
    "<DATA><TABLEDATA>" *
    join(["<TR>" * join(["<TD>$v</TD>" for v in row]) * "</TR>" for row in rows]) *
    "</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"

# What the service answers to the questions about the tables and to any other query.
function sync(request)
    adql = adqlof(request)
    found = match(r"FROM TAP_SCHEMA.columns WHERE table_name = '([^']*)'", adql)
    found === nothing && return votable(["x"])
    columns = get(TABLES, found[1], Pair{String,String}[])
    return occursin("SELECT column_name, ucd", adql) ?
           votable(["column_name", "ucd"], [[c, u] for (c, u) in columns]...) :
           votable(["column", "unit", "ucd", "datatype", "description"],
                   [[c, "", u, "char", ""] for (c, u) in columns]...)
end

fake(; kw...) = Server("$SERVICE/catalogs" => CATALOGS, "$SERVICE/observations" => OBSERVATIONS,
                       "$SERVICE/spectra" => SPECTRA, "$SERVICE/tap/sync" => sync; kw...)

# The query that was sent, for a call to the service above.
function adql(call; transport = fake())
    replaying(call; transport)
    return adqlof(last(transport.asked))
end

@testset "ESASky" begin
    esasky = Esasky()

    @testset "settings" begin
        @test sprint(show, esasky) == "Esasky(\"https://sky.esa.int/esasky-tap/tap\")"
        @test VO.TAPService(esasky).url == "https://sky.esa.int/esasky-tap/tap"
        @test Esasky(mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
    end

    @testset "missions" begin
        replaying() do
            r = CALLS.missions(esasky)
            @test propertynames(r) == (:mission, :name, :kind, :table, :ra, :dec, :footprint)
            @test length(r.mission) == 72 && Tables.istable(r)
            @test Set(r.kind) == Set(["catalogs", "observations", "spectra"])
            @test "Gaia-DR3" in r.mission && "JWST-NEAR-IR" in r.mission
            i = findfirst(==("Gaia-DR3"), r.mission)
            @test r.table[i] == "catalogues.t_gaia_source_dr3_fdw" && r.kind[i] == "catalogs"
            @test r.ra[i] == "ra" && r.dec[i] == "dec" && !r.footprint[i]
            # A mission can have more than one kind of data.
            @test count(==("Herschel"), r.mission) == 2
            # A footprint is for the observations and spectra, not for the catalogues.
            @test all(r.footprint[r.kind .== "catalogs"] .== false)
            @test count(r.footprint) == 29

            r = CALLS.catalogs(esasky)
            @test length(r.mission) == 40 && all(==("catalogs"), r.kind)
        end
        @test thrown(() -> missions(esasky; kind = "images"), transport = Server()) isa InvalidQuery
    end

    @testset "around a place" begin
        replaying() do
            r = CALLS.cone(esasky)
            @test length(r.name) == 80 && Tables.istable(r) && !istruncated(r)
            @test propertynames(r)[1:3] == (:name, :ra, :dec) && :plx in propertynames(r)
            @test all(x -> abs(x - 10.68) < 4.1, r.ra) && all(x -> abs(x - 41.27) < 3.01, r.dec)

            # The name of the mission is read in any case.
            r = CALLS.box(esasky)
            @test propertynames(r) == (:designation, :ra, :dec, :phot_g_mean_mag)
            @test length(r.ra) == 203 && all(x -> abs(x - 10.68479) < 0.02, r.ra)

            r = CALLS.filtered(esasky)
            @test propertynames(r) == (:name, :hp_mag) && length(r.name) == 363
            @test all(<(8), r.hp_mag)

            # The table of Euclid names its position other than the descriptor does.
            r = CALLS.renamed(esasky)
            @test length(r.object_id) == 2
            @test :right_ascension in propertynames(r) && all(x -> abs(x - 53.1) < 0.02, r.right_ascension)
        end

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(esasky)
        end
        @test istruncated(r) && length(r.name) == 2 && length(propertynames(r)) == 45
    end

    @testset "observations and spectra" begin
        replaying() do
            r = CALLS.footprint(esasky)
            @test length(r.obs_id) == 1 && r.targname == ["HD88111"] && :ra_deg in propertynames(r)
            @test !(:fov in propertynames(r))             # a footprint is of no use in a table
        end
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.footprints(esasky)
        end
        @test istruncated(r) && length(r.obs_id) == 1 && :fov in propertynames(r)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.spectra(esasky)
        end
        @test length(r.observation_id) == 2 && :band in propertynames(r)
    end

    @testset "anywhere in the sky" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.sky(esasky)
        end
        @test istruncated(r) && length(r.name) == 3 && all(<(1), r.hp_mag)
        @test propertynames(r) == (:name, :hp_mag)
    end

    @testset "columns" begin
        r = replaying(() -> CALLS.columns(esasky))
        @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
        @test length(r.column) == 153 && "phot_g_mean_mag" in r.column
    end

    @testset "what ESASky is asked" begin
        @test adql(() -> query(esasky, CENTER; mission = "cat-a", radius = 0.01u"°")) ==
              "SELECT name, mag, ra, dec FROM catalogues.cat_a WHERE 1 = CONTAINS(" *
              "POINT('ICRS', ra, dec), CIRCLE('ICRS', 10.68479, 41.269065, 0.01))"

        # The usual columns that the table does not have are left out; those it has stay.
        usual = adql(() -> query(esasky, CENTER; mission = "Cat-A", radius = 0.01u"°"))
        @test startswith(usual, "SELECT name, mag, ra, dec FROM catalogues.cat_a WHERE ")
        @test !occursin("gone", usual) && !occursin("hidden", usual)

        every = adql(() -> query(esasky, CENTER; mission = "Cat-A", radius = 0.01u"°", columns = :all))
        @test startswith(every, "SELECT * FROM catalogues.cat_a WHERE 1 = CONTAINS(")
        some = adql(() -> query(esasky, CENTER; mission = "Cat-A", radius = 0.01u"°",
                                columns = ["Name", :mag]))
        @test startswith(some, "SELECT name, mag FROM catalogues.cat_a WHERE ")

        box = adql(() -> query(esasky, CENTER; mission = "Cat-A", width = 0.01u"°", height = 0.004u"°"))
        @test occursin("CONTAINS(POINT('ICRS', ra, dec), POLYGON('ICRS', ", box)

        also = adql(() -> query(esasky, CENTER; mission = "Cat-A", radius = 0.01u"°",
                                filters = ["mag" => <(2), "name" => "a'b"]))
        @test endswith(also, ") AND mag < 2 AND name = 'a''b'")

        # The position is found by the UCDs of the table when the descriptor is wrong.
        found = adql(() -> query(esasky, CENTER; mission = "Cat-B", radius = 0.01u"°"))
        @test startswith(found, "SELECT name, right_ascension, declination FROM catalogues.cat_b WHERE ")
        @test occursin("POINT('ICRS', right_ascension, declination)", found)

        # The rows of observations are those whose field meets the place.
        field = adql(() -> query(esasky, CENTER; mission = "Obs-A", radius = 0.01u"°"))
        @test startswith(field, "SELECT name, ra_deg, dec_deg FROM observations.obs_a WHERE " *
                                "1 = INTERSECTS(CIRCLE('ICRS', 10.68479, 41.269065, 0.01), fov)")
        poly = adql(() -> query(esasky, CENTER; mission = "Obs-A", width = 0.01u"°", height = 0.01u"°"))
        @test occursin("INTERSECTS(POLYGON('ICRS', ", poly) && endswith(poly, ", fov)")

        # A mission with more than one kind of data is told by it.
        @test occursin("FROM observations.both_s WHERE",
                       adql(() -> query(esasky, CENTER; mission = "both", kind = "spectra",
                                        radius = 0.01u"°")))
        @test occursin("FROM observations.both_o WHERE",
                       adql(() -> query(esasky, CENTER; mission = "BOTH", kind = "Observations",
                                        radius = 0.01u"°")))

        sky = adql(() -> query(esasky; mission = "Cat-A", filters = "mag" => <(2)))
        @test sky == "SELECT name, mag, ra, dec FROM catalogues.cat_a WHERE mag < 2"
        @test adql(() -> query(esasky; mission = "Cat-A", columns = :all, maxrec = 5)) ==
              "SELECT * FROM catalogues.cat_a"

        transport = fake()
        replaying(() -> query(esasky; mission = "Cat-A", maxrec = 7); transport)
        request = last(transport.asked)
        @test string(request.url) == "$SERVICE/tap/sync" && occursin("MAXREC=7", sent(request))

        listed = adql(() -> columns(esasky, "Cat-A"))
        @test startswith(listed, "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS")
        @test endswith(listed, "WHERE table_name = 'catalogues.cat_a'")
    end

    @testset "descriptors" begin
        # Where a mission is in no catalogue, it is in the others.
        r = replaying(() -> missions(esasky); transport = fake())
        @test r.mission == ["Cat-A", "Cat-B", "Cat-C", "Cat-D", "Obs-A", "Both", "Both"]
        @test r.kind == ["catalogs", "catalogs", "catalogs", "catalogs", "observations",
                         "observations", "spectra"]
        @test r.footprint == [false, false, false, false, true, true, true]
        @test r.name[1] == "The Cat-A"

        # An address that is not found, an answer that is not JSON, and a descriptor that holds
        # something that could harm a query are failures of the service, not of the query.
        err = thrown(() -> missions(esasky); transport = Server())
        @test err isa AstroQuery.RemoteServiceError && err.status == 404
        err = thrown(() -> missions(esasky);
                     transport = Server("$SERVICE/catalogs" => "<html>", "$SERVICE/observations" => OBSERVATIONS,
                                        "$SERVICE/spectra" => SPECTRA))
        @test err isa AstroQuery.RemoteServiceError && occursin("cannot be read", err.message)
        err = thrown(() -> missions(esasky);
                     transport = Server("$SERVICE/catalogs" => """{"other":1}""",
                                        "$SERVICE/observations" => OBSERVATIONS, "$SERVICE/spectra" => SPECTRA))
        @test err isa AstroQuery.RemoteServiceError && occursin("does not hold descriptors", err.message)
        evil = descriptors(descriptor("Evil", "x; DROP TABLE y"))
        err = thrown(() -> missions(esasky);
                     transport = Server("$SERVICE/catalogs" => evil, "$SERVICE/observations" => OBSERVATIONS,
                                        "$SERVICE/spectra" => SPECTRA))
        @test err isa AstroQuery.RemoteServiceError && occursin("cannot be read", err.message)
    end

    @testset "wrong queries" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = fake())

        err = thrown(() -> CALLS.nomission(esasky))
        @test err isa InvalidQuery && occursin("nosuch", err.message)
        err = thrown(() -> CALLS.both(esasky))
        @test err isa InvalidQuery && occursin("kind", err.message) &&
              occursin("observations", err.message) && occursin("spectra", err.message)
        err = thrown(() -> CALLS.nocolumn(esasky))
        @test err isa InvalidQuery && occursin("nosuch", err.message)
        err = thrown(() -> CALLS.oldtable(esasky))
        @test err isa InvalidQuery && occursin("out of date", err.message)

        # No position can be found in the table.
        err = thrown(() -> query(esasky, CENTER; mission = "Cat-D", radius = 0.01u"°"); transport = fake())
        @test err isa InvalidQuery && occursin("by place", err.message)

        offline(() -> query(esasky; maxrec = 1))                                 # no mission
        offline(() -> query(esasky; mission = "Cat-A"))                          # all of it
        offline(() -> query(esasky; mission = 5, maxrec = 1))
        offline(() -> query(esasky; mission = "Cat-A", kind = "images", maxrec = 1))
        offline(() -> query(esasky; mission = "Both", maxrec = 1))               # which kind
        offline(() -> query(esasky; mission = "Cat-A", columns = "ra FROM x", maxrec = 1))
        offline(() -> query(esasky; mission = "Cat-A", columns = String[], maxrec = 1))
        offline(() -> query(esasky; mission = "Cat-A", filters = "1=1 OR mag" => 1, maxrec = 1))
        offline(() -> query(esasky, ""; mission = "Cat-A"))
        offline(() -> query(esasky, CENTER; mission = "Cat-A"))                   # no size
        offline(() -> query(esasky, CENTER; radius = 0.01u"°"))                   # no mission
        offline(() -> columns(esasky, "Nosuch"))
        offline(() -> columns(esasky, "Cat-C"))
    end
end

end
