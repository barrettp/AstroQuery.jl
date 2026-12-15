# Tests of the ESO client, which replay recorded answers and so need no network.

module EsoTests
using Test, Tables
using AstroQuery: DataAPI, EsoClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, and keeps what it was asked. An
# answer is a text, or a function of the request that gives a text, or `nothing` for no
# answer.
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
replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false, retries = 0)

# What a call throws, to read its message.
function thrown(call; transport = REPLAY)
    try
        replaying(call; transport)
    catch err
        return err
    end
    return nothing
end

const OBSERVATIONS = "https://archive.eso.org/tap_obs/sync"
const CATALOGUES = "https://archive.eso.org/tap_cat/sync"
const LINKS = "https://archive.eso.org/datalink/links"
const FILES = "https://dataportal.eso.org/dataPortal/file/"

# What ESO says of the columns of a catalogue that mark its position.
position(ra, dec) = """<?xml version="1.0"?>
<VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
<FIELD name="column_name" datatype="char" arraysize="*"/><FIELD name="ucd" datatype="char" arraysize="*"/>
<DATA><TABLEDATA>
<TR><TD>$ra</TD><TD>pos.eq.ra;meta.main</TD></TR>
<TR><TD>$dec</TD><TD>pos.eq.dec;meta.main</TD></TR>
</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""

# An ESO that tells the position columns of a catalogue and answers nothing else. The
# requests are kept.
lookups(answer = position("ALPHA_J2000", "DELTA_J2000")) =
    Server(CATALOGUES => request -> occursin("TAP_SCHEMA.columns", adqlof(request)) ? answer : nothing)

# The query that ESO was sent, and its request, for a call that it cannot answer.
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

# The answer of the DataLink service of ESO, with the rows given.
datalink(rows...) = """<?xml version="1.0"?>
<VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
<FIELD name="ID" datatype="char" arraysize="*"/><FIELD name="access_url" datatype="char" arraysize="*"/>
<FIELD name="error_message" datatype="char" arraysize="*"/><FIELD name="semantics" datatype="char" arraysize="*"/>
<FIELD name="description" datatype="char" arraysize="*"/><FIELD name="content_type" datatype="char" arraysize="*"/>
<FIELD name="content_length" datatype="long"/>
<DATA><TABLEDATA>
$(join(("<TR>" * join(("<TD>$cell</TD>" for cell in row)) * "</TR>" for row in rows), "\n"))
</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""

const CENTRE = "83.63308, 22.01447"
const FIRST = "ivo://eso.org/ID?ADP.2017-05-12T10:03:31.057"

@testset "ESO" begin
    eso = Eso()

    @testset "settings" begin
        @test sprint(show, eso) == "Eso(\"https://archive.eso.org/tap_obs\")"
        @test VO.TAPService(eso).url == "https://archive.eso.org/tap_obs"
        @test Eso(mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
        @test Eso(catalogues = "https://example.org/cat").catalogues[1] == "https://example.org/cat"
        @test Eso(links = "https://example.org/links").links[1] == "https://example.org/links"
    end

    @testset "observations" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.cone(eso)
        end
        @test istruncated(r) && length(r.dp_id) == 20 && Tables.istable(r)
        @test propertynames(r) == (:dist, :obs_id, :dp_id, :target_name, :instrument_name)
        @test issorted(r.dist) && "XSHOOTER" in r.instrument_name

        r = replaying(() -> CALLS.box(eso))
        @test length(r.obs_id) == 20 && issorted(r.dist) && propertynames(r)[1] == :dist

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.filtered(eso)
        end
        @test length(r.dp_id) == 10 && all(in(("XSHOOTER", "UVES")), r.instrument_name)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(eso)
        end
        @test propertynames(r) == (:dist, :obs_id, :dp_id, :target_name, :s_ra, :s_dec,
                                   :instrument_name, :dataproduct_type, :obs_collection,
                                   :em_min, :em_max, :t_exptime, :proposal_id, :obs_release_date)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.all(eso)
        end
        @test length(propertynames(r)) == 56 && :access_url in propertynames(r)

        # An object is looked for within ten arcseconds, which is of the footprints.
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.name(eso)
        end
        @test length(r.obs_id) == 5 && issorted(r.dist)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.raw(eso)
        end
        @test propertynames(r)[1:3] == (:dist, :dp_id, :object) && issorted(r.dist)
        @test all(startswith("20"), r.release_date)
    end

    @testset "catalogues" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.catalogue(eso)
        end
        @test propertynames(r) == (:source_id, :alpha_j2000, :delta_j2000)
        @test length(r.source_id) == 10 && all(startswith("UVISTADR3 J1000"), r.source_id)

        r = replaying(() -> CALLS.catalogs(eso))
        @test propertynames(r) == (:catalog, :schema, :title) && length(r.catalog) == 128
        @test all(==("safcat"), r.schema) && "safcat.VHS_CAT_V3" in r.catalog

        # The case of the words does not matter, though the service does not know it.
        r = replaying(() -> CALLS.words(eso))
        @test r.catalog == ["safcat.VHS_CAT_V2", "safcat.VHS_CAT_V3", "safcat.VEXAS_AllWISE_V1"]
        r = replaying(() -> CALLS.schema(eso))
        @test r.catalog == ["ivoa.ObsCore"] && r.schema == ["ivoa"]

        r = replaying(() -> CALLS.columns(eso))
        @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
        @test length(r.column) == 55 && "s_region" in r.column && "dp_id" in r.column
        r = replaying(() -> CALLS.catalogcolumns(eso))
        @test length(r.column) == 48 && "SOURCE_ID" in r.column

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.sky(eso)
        end
        @test istruncated(r) && length(r.dp_id) == 5 && all(startswith("ADP."), r.dp_id)

        r = replaying(() -> CALLS.job(eso))
        @test length(r.dp_id) == 3 && !istruncated(r)

        @test_throws InvalidQuery query(eso)    # all of the archive
        @test_throws InvalidQuery query(eso; columns = String[], maxrec = 3)
    end

    @testset "queries" begin
        distance(ra = "s_ra", dec = "s_dec") =
            "DISTANCE(POINT('ICRS', $ra, $dec), POINT('ICRS', $CENTRE)) AS dist"
        @test adql(() -> CALLS.cone(eso)) ==
              "SELECT $(distance()), obs_id, dp_id, target_name, instrument_name FROM ivoa.ObsCore " *
              "WHERE 1 = INTERSECTS(CIRCLE('ICRS', $CENTRE, 0.05), s_region) ORDER BY dist"
        @test adql(() -> CALLS.every(eso)) ==
              "SELECT $(distance()), obs_id, dp_id, target_name, s_ra, s_dec, instrument_name, " *
              "dataproduct_type, obs_collection, em_min, em_max, t_exptime, proposal_id, " *
              "obs_release_date FROM ivoa.ObsCore WHERE " *
              "1 = INTERSECTS(CIRCLE('ICRS', $CENTRE, 0.05), s_region) ORDER BY dist"
        @test adql(() -> CALLS.all(eso)) ==
              "SELECT $(distance()), * FROM ivoa.ObsCore WHERE " *
              "1 = INTERSECTS(CIRCLE('ICRS', $CENTRE, 0.05), s_region) ORDER BY dist"
        @test adql(() -> CALLS.filtered(eso)) ==
              "SELECT $(distance()), dp_id, instrument_name FROM ivoa.ObsCore WHERE " *
              "1 = INTERSECTS(CIRCLE('ICRS', $CENTRE, 0.1), s_region) AND " *
              "dataproduct_type = 'spectrum' AND instrument_name IN ('XSHOOTER', 'UVES') ORDER BY dist"
        @test adql(() -> CALLS.raw(eso)) ==
              "SELECT $(distance("ra", "dec")), dp_id, object, ra, dec, instrument, dp_cat, " *
              "dp_type, exposure, date_obs, prog_id, release_date FROM dbo.raw WHERE " *
              "1 = INTERSECTS(CIRCLE('ICRS', $CENTRE, 0.01), s_region) ORDER BY dist"
        @test adql(() -> CALLS.sky(eso)) ==
              "SELECT dp_id, target_name FROM ivoa.ObsCore WHERE instrument_name = 'MUSE' AND " *
              "dataproduct_type = 'cube'"
        @test adql(() -> CALLS.box(eso)) |> startswith(
              "SELECT DISTINCT $(distance()), obs_id, target_name, instrument_name FROM " *
              "ivoa.ObsCore WHERE 1 = INTERSECTS(POLYGON('ICRS', ")

        # The names of the two tables are mended, and any other table is asked as it is.
        @test adql(() -> query(eso, CRAB; catalog = "IVOA.OBSCORE", radius = 0.05u"°",
                               columns = "obs_id")) |> contains(" FROM ivoa.ObsCore WHERE ")
        @test adql(() -> query(eso; catalog = "ist.muse", columns = "dp_id", maxrec = 1)) ==
              "SELECT dp_id FROM ist.muse"

        # A catalogue is asked at its own service, with the columns of its position.
        transport = lookups()
        text, request = asked(() -> CALLS.catalogue(eso); transport)
        @test string(request.url) == CATALOGUES
        @test text == "SELECT source_id, alpha_j2000, delta_j2000 FROM safcat.UltraVISTA_V3 " *
                      "WHERE 1 = CONTAINS(POINT('ICRS', alpha_j2000, delta_j2000), " *
                      "CIRCLE('ICRS', 150.1, 2.2, 0.01))"
        @test all(r -> string(r.url) == CATALOGUES, transport.asked) && length(transport.asked) == 2
        text, request = asked(() -> CALLS.cone(eso))
        @test string(request.url) == OBSERVATIONS

        # A column is named, and a name that is not one is refused.
        @test adql(() -> query(eso; columns = [:target_name, "target_name", :s_ra], maxrec = 1)) ==
              "SELECT target_name, s_ra FROM ivoa.ObsCore"
        @test_throws InvalidQuery query(eso; columns = "x; DROP TABLE y", maxrec = 1)
        @test_throws InvalidQuery query(eso; catalog = "x; DROP TABLE y", maxrec = 1)
        @test_throws InvalidQuery query(eso; catalog = "nosuchschema", maxrec = 1)
        @test_throws InvalidQuery query(eso; catalog = 3, maxrec = 1)
        @test_throws InvalidQuery query(eso, ""; radius = 1u"°")
        @test_throws InvalidQuery catalogs(eso; schema = "x y")
    end

    @testset "wrong queries" begin
        for label in (:nocolumn, :nofilter)
            err = thrown(() -> CALLS[label](eso))
            @test err isa InvalidQuery && occursin("nosuch", err.message)
        end

        err = thrown(() -> CALLS.notable(eso))
        @test err isa InvalidQuery && occursin("ESO has no table \"ivoa.nosuch\"", err.message)

        # A catalogue that marks no position, or two.
        err = thrown(() -> CALLS.noposition(eso))
        @test err isa InvalidQuery && occursin("with a position to search by", err.message)
        two = replace(position("a", "b"),
                      "<TR><TD>b</TD>" => "<TR><TD>a2</TD><TD>pos.eq.ra;meta.main</TD></TR>\n<TR><TD>b</TD>")
        err = thrown(() -> CALLS.catalogue(eso); transport = lookups(two))
        @test err isa InvalidQuery && occursin("with a position to search by", err.message)

        # A circle only is taken by the catalogues, and a place by three kinds of table.
        err = thrown(() -> query(eso, COSMOS; catalog = ULTRAVISTA, width = 1u"°", height = 1u"°");
                     transport = lookups())
        @test err isa InvalidQuery && occursin("circle only", err.message)
        err = thrown(() -> query(eso, CRAB; catalog = "ist.muse", radius = 1u"°"))
        @test err isa InvalidQuery && occursin("dbo.raw", err.message)
    end

    @testset "files" begin
        r = replaying(() -> CALLS.products(eso))
        @test propertynames(r) ==
              (:dp_id, :access_url, :content_type, :content_length, :semantics, :description)
        @test all(==(DATASET), r.dp_id) && length(r.access_url) == 9
        @test r.semantics[1:2] == ["#this", "#auxiliary"] && count(==("#progenitor"), r.semantics) == 4
        @test all(startswith("https://"), r.access_url) && all(>(0), r.content_length)
        @test r.content_type[1] == "application/x-fits-bintable"

        # Several datasets, or the rows of a query.
        found = replaying(() -> CALLS.sky(eso))
        server = Server(LINKS => datalink(
            [FIRST, FILES * "a", "", "#this", "data", "application/fits", 5]))
        r = replaying(() -> products(eso, found); transport = server)
        @test length(r.access_url) == 1 && r.dp_id == [DATASET]
        asked = AstroQuery.URIs.unescapeuri(
            replace(string(only(server.asked).url) * sent(only(server.asked)), '+' => ' '))
        @test count("ID=ivo://eso.org/ID?ADP.", asked) == length(unique(found.dp_id))

        # What ESO cannot list is left out, with its reason; links of services are not files.
        server = Server(LINKS => datalink(
            [FIRST, FILES * "a", "", "#this", "data", "application/fits", 5],
            [FIRST, "", "", "#cutout", "a cutout", "application/fits", ""],
            ["ivo://eso.org/ID?ADP.2000-01-01T00:00:00.000", "", "no such dataset", "", "", "", ""]))
        r = @test_logs (:warn, r"could not list the files") match_mode = :any replaying(
            transport = server) do
            products(eso, [DATASET, "ADP.2000-01-01T00:00:00.000"])
        end
        @test r.dp_id == [DATASET] && r.semantics == ["#this"]

        r = replaying(() -> CALLS.unknown(eso))
        @test length(r.access_url) == 0

        # Only the identifier of a file is put into an address.
        for id in ("ADP", "ADP.2017-05-12T10:03:31.057&x=1", "ADP 2017", "", 3)
            @test_throws InvalidQuery products(eso, id)
        end
        @test_throws InvalidQuery products(eso, String[])
        @test_throws InvalidQuery products(eso, replaying(() -> CALLS.columns(eso)))
        @test_throws InvalidQuery products(eso, 1.0)
    end

    @testset "downloads" begin
        files = Server(FILES * "ADP.2017-05-12T10:03:31.059" => "text", FILES * "XSHOO.2015-12-13T03:12:38.867" => "fits",
                       FILES * "page" => "<html><title>Down</title></html>")
        mktempdir() do top
            path = replaying(() -> download(eso, FILES * "ADP.2017-05-12T10:03:31.059",
                                            joinpath(top, "a.txt")); transport = files)
            @test path == joinpath(top, "a.txt") && read(path, String) == "text"

            # The colons of the time are not kept in the names of the files.
            paths = replaying(() -> download(eso, [FILES * "ADP.2017-05-12T10:03:31.059",
                                                   FILES * "XSHOO.2015-12-13T03:12:38.867",
                                                   FILES * "ADP.2017-05-12T10:03:31.059"],
                                             joinpath(top, "d")); transport = files)
            @test basename.(paths) == ["ADP.2017-05-12T10_03_31.059", "XSHOO.2015-12-13T03_12_38.867"]
            @test read(paths[2], String) == "fits"

            @test EsoClient.savedname(
                "https://archive.eso.org/datalink/links?ID=ivo://eso.org/ID?ADP.2017-05-12T10:03:31.057&eso_download=data_documentation") ==
                  "data_documentation"

            empty!(files.asked)
            for urls in ([FILES * "x/a", FILES * "y/a"], ["file:///etc/hosts"],
                         [FILES * "%2E%2E"], [FILES * "a%2Fb"], ["s3://eso/x"])
                @test_throws InvalidQuery replaying(
                    () -> download(eso, urls, joinpath(top, "e")); transport = files)
            end
            @test isempty(files.asked) && !ispath(joinpath(top, "e"))
            @test_throws InvalidQuery download(eso, replaying(() -> CALLS.cone(eso)), top)

            @test_throws AstroQuery.RemoteServiceError replaying(
                () -> download(eso, FILES * "page", joinpath(top, "p.fits")); transport = files)
            @test !isfile(joinpath(top, "p.fits"))
        end
    end
end
end
