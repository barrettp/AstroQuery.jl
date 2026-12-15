# Tests of the CASDA client, which replay recorded answers and so need no network.

module CasdaTests
using Test, Tables
using AstroQuery: DataAPI, CasdaClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, or else the address without its
# query, and keeps what it was asked. An answer is a text, or a function of the request that
# gives a text, or `nothing` for no answer.
struct Server <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Server(answers...) = Server(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = string(request.url)
    answer = get(transport.answers, url, get(transport.answers, first(split(url, '?')), nothing))
    body = answer isa Function ? answer(request) : answer
    body === nothing && return AstroQuery.Response(request.url, 404, Pair{String,String}[],
                                                   Vector{UInt8}("not found"))
    return AstroQuery.Response(request.url, 200, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
end

# The text that a request carried.
sent(request) = request.body === nothing ? "" : String(copy(request.body))

# What a request asked.
function adqlof(request)
    query = match(r"(?:^|&)QUERY=([^&]*)", sent(request))
    return AstroQuery.URIs.unescapeuri(replace(query[1], '+' => ' '))
end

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

const TAP = "https://casda.csiro.au/casda_vo_tools/tap/sync"

# What CASDA says of the columns of a catalogue that mark its position.
position(ra, dec) = """<?xml version="1.0"?>
<VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
<FIELD name="column_name" datatype="char" arraysize="*"/><FIELD name="ucd" datatype="char" arraysize="*"/>
<DATA><TABLEDATA>
<TR><TD>$ra</TD><TD>pos.eq.ra;meta.main</TD></TR>
<TR><TD>$dec</TD><TD>pos.eq.dec;meta.main</TD></TR>
</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""

# A CASDA that tells the position columns of a catalogue and answers nothing else. The
# requests are kept.
lookups(answer = position("ra_deg_cont", "dec_deg_cont")) =
    Server(TAP => request -> occursin("TAP_SCHEMA.columns", adqlof(request)) ? answer : nothing)

# The query that CASDA was sent, and its request, for a call that it cannot answer.
function asked(call; transport = lookups())
    try
        replaying(call; transport)
    catch err
        err isa AstroQuery.RemoteServiceError || rethrow()
    end
    request = last(transport.asked)
    return adqlof(request), request
end

adql(call; kw...) = first(asked(call; kw...))

@testset "CASDA" begin
    casda = Casda()

    @testset "settings" begin
        @test sprint(show, casda) == "Casda(\"https://casda.csiro.au/casda_vo_tools/tap\")"
        @test VO.TAPService(casda).url == "https://casda.csiro.au/casda_vo_tools/tap"
        @test Casda(mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
    end

    @testset "observations" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.cone(casda)
        end
        @test istruncated(r) && length(r.obs_id) == 20 && Tables.istable(r)
        @test propertynames(r) == (:dist, :obs_id, :dataproduct_type, :obs_collection)
        @test issorted(r.dist) && all(==("visibility"), r.dataproduct_type)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.box(casda)
        end
        @test length(r.obs_id) == 20 && issorted(r.dist)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.filtered(casda)
        end
        @test length(r.obs_id) == 10 && all(endswith(".fits"), r.filename)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(casda)
        end
        @test length(propertynames(r)) == 43 && length(r.obs_id) == 2
        @test startswith(r.access_url[1], "https://data.csiro.au/casda_vo_proxy/vo/datalink/")

        # An object is looked for within ten arcseconds, which is of the footprints.
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.name(casda)
        end
        @test length(r.obs_id) == 5 && issorted(r.dist) && "cube" in r.dataproduct_type
    end

    @testset "catalogues" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.catalogue(casda)
        end
        @test propertynames(r) == (:dist, :gaussian_id, :ra, :dec, :total_flux)
        @test length(r.dist) == 20 && issorted(r.dist) && all(<(0.5), r.dist)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.sky(casda)
        end
        @test istruncated(r) && length(r.total_flux) == 3 && all(>(5000), r.total_flux)

        r = replaying(() -> CALLS.job(casda))
        @test length(r.obs_id) == 3 && !istruncated(r)

        replaying() do
            r = CALLS.words(casda)
            @test propertynames(r) == (:catalog, :schema, :title)
            @test all(startswith("AS110.racs_low2"), r.catalog) && all(==("AS110"), r.schema)
            @test "AS110.racs_low2_v02" in r.catalog

            r = CALLS.schema(casda)
            @test r.catalog == ["ivoa.obscore", "ivoa.spectrum_dm"]

            r = CALLS.columns(casda)
            @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
            @test length(r.column) == 42 && "s_region" in r.column && "access_url" in r.column

            r = CALLS.racs(casda)
            @test length(r.column) == 38 && r.column[1:3] == ["id", "catalogue_id", "gaussian_id"]
        end
    end

    @testset "what CASDA is asked" begin
        every(; kw...) = adql(() -> query(casda; kw...))
        @test every(maxrec = 5) == "SELECT * FROM ivoa.obscore"
        @test every(catalog = "IVOA.OBSCORE", maxrec = 5) == "SELECT * FROM ivoa.obscore"
        @test every(catalog = "AS110.racs_low2_v02", columns = ["Gaussian_ID", :ra], maxrec = 5) ==
              "SELECT gaussian_id, ra FROM AS110.racs_low2_v02"
        @test every(filters = ["dataproduct_type" => "cube", "access_estsize" => >(100)]) ==
              "SELECT * FROM ivoa.obscore WHERE dataproduct_type = 'cube' AND access_estsize > 100"
        @test every(filters = (obs_id = ["a", "b"], calib_level = (1, 2))) ==
              "SELECT * FROM ivoa.obscore WHERE obs_id IN ('a', 'b') AND calib_level BETWEEN 1 AND 2"

        # An observation is found by its footprint, not by its middle.
        around = adql(() -> query(casda, FIELD; radius = 0.01u"°", columns = "obs_id"))
        # The declination, -30°, is -29.999999999999996 after a trip through radians.
        around = replace(around, r"-29\.9+[0-9]*" => "-30.0")
        @test startswith(around, "SELECT DISTANCE(POINT('ICRS', s_ra, s_dec), POINT('ICRS', 20.0, -30.0)) " *
                                 "AS dist, obs_id FROM ivoa.obscore WHERE 1 = INTERSECTS(CIRCLE('ICRS', 20.0, -30.0, ")
        @test endswith(around, ", 0.01), s_region) ORDER BY dist")
        inside = adql(() -> query(casda, FIELD; width = 0.02u"°", height = 0.01u"°"))
        @test occursin("1 = INTERSECTS(POLYGON('ICRS', ", inside) && endswith(inside, "s_region) ORDER BY dist")

        # The position of a catalogue is in the columns that it marks, which are asked first.
        transport = lookups()
        text, _ = asked(() -> query(casda, FIELD; catalog = RACS, radius = 0.5u"°",
                                    columns = "gaussian_id", filters = "total_flux" => >(1));
                        transport)
        @test occursin("TAP_SCHEMA.columns WHERE table_name = 'AS110.racs_low2_v02'",
                       adqlof(first(transport.asked)))
        text = replace(text, r"-29\.9+[0-9]*" => "-30.0")
        @test startswith(text, "SELECT DISTANCE(POINT('ICRS', ra_deg_cont, dec_deg_cont), POINT('ICRS', 20.0, -30.0)) " *
                               "AS dist, gaussian_id FROM AS110.racs_low2_v02 WHERE 1 = CONTAINS(" *
                               "POINT('ICRS', ra_deg_cont, dec_deg_cont), CIRCLE('ICRS', 20.0, -30.0, ")
        @test endswith(text, ", 0.5)) AND total_flux > 1 ORDER BY dist")
        other = adql(() -> query(casda, FIELD; catalog = "X.y", radius = 0.5u"°");
                     transport = lookups(position("RA", "DEC")))
        @test occursin("POINT('ICRS', ra, dec)", other)

        @test adql(() -> catalogs(casda)) ==
              "SELECT table_name AS \"catalog\", schema_name AS \"schema\", description AS " *
              "\"title\" FROM TAP_SCHEMA.tables ORDER BY schema_name, table_name"
        found = adql(() -> catalogs(casda; words = "RACS it's", schema = "AS110"))
        @test occursin("WHERE (LOWER(table_name) LIKE '%racs%' OR LOWER(description) " *
                       "LIKE '%racs%') AND (LOWER(table_name) LIKE '%it''s%' OR ", found)
        @test occursin("AND schema_name = 'AS110' ORDER BY schema_name, table_name", found)

        listed = adql(() -> columns(casda); transport = Server())
        @test startswith(listed, "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS")
        @test endswith(listed, "WHERE table_name = 'ivoa.obscore'")
        @test endswith(adql(() -> columns(casda, "AS110.racs_low2_v02"); transport = Server()),
                       "WHERE table_name = 'AS110.racs_low2_v02'")

        _, request = asked(() -> query(casda; maxrec = 7))
        @test string(request.url) == TAP && occursin("MAXREC=7", sent(request))
        _, request = asked(() -> submit(casda, "SELECT TOP 5 obs_id FROM ivoa.obscore"))
        @test endswith(string(request.url), "/async")
    end

    @testset "wrong queries" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = Server())
        for call in (:notable, :nocolumn, :nocatalog, :noposition)
            @test thrown(() -> CALLS[call](casda)) isa InvalidQuery
        end
        @test occursin("nosuch", thrown(() -> CALLS.notable(casda)).message)
        @test occursin("casda.project", thrown(() -> CALLS.noposition(casda)).message)

        # A catalogue that marks two right ascensions has no one position.
        twice = """<?xml version="1.0"?>
        <VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
        <FIELD name="column_name" datatype="char" arraysize="*"/><FIELD name="ucd" datatype="char" arraysize="*"/>
        <DATA><TABLEDATA><TR><TD>a</TD><TD>pos.eq.ra;meta.main</TD></TR><TR><TD>b</TD><TD>pos.eq.ra;meta.main</TD></TR>
        <TR><TD>c</TD><TD>pos.eq.dec;meta.main</TD></TR></TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""
        @test thrown(() -> query(casda, FIELD; catalog = "X.y", radius = 0.1u"°");
                     transport = lookups(twice)) isa InvalidQuery

        offline(() -> query(casda))                                             # all of it
        offline(() -> query(casda; columns = "obs_id FROM x", maxrec = 1))
        offline(() -> query(casda; columns = String[], maxrec = 1))
        offline(() -> query(casda; filters = "1=1 OR calib_level" => 1, maxrec = 1))
        offline(() -> query(casda; filters = "calib_level" => Inf, maxrec = 1))
        offline(() -> query(casda; filters = "calib_level" => Int[], maxrec = 1))
        offline(() -> query(casda; catalog = "x; DROP", maxrec = 1))
        offline(() -> query(casda; catalog = "a.b.c", maxrec = 1))
        offline(() -> query(casda; catalog = 5, maxrec = 1))
        offline(() -> query(casda, ""))
        offline(() -> query(casda, FIELD))                                      # no size
        offline(() -> query(casda, FIELD; radius = 0.01u"°", columns = "a b"))
        offline(() -> columns(casda, "a b"))
        offline(() -> catalogs(casda; words = "100%"))
    end
end

end
