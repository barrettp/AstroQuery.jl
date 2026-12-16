# Tests of the CADC client, which replay recorded answers and so need no network.

module CadcTests
using Test, Tables
using AstroQuery: DataAPI, CadcClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, and keeps what it was asked. An
# answer is a text, or `nothing` for no answer.
struct Server <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Server(answers...) = Server(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = string(request.url)
    body = get(transport.answers, url, get(transport.answers, first(split(url, '?')), nothing))
    body === nothing && return AstroQuery.Response(request.url, 404, Pair{String,String}[],
                                                   Vector{UInt8}("not found"))
    return AstroQuery.Response(request.url, 200, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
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

# The ADQL that a call sends to an CADC that answers nothing.
function adql(call)
    transport = Server()
    thrown(call; transport) isa AstroQuery.RemoteServiceError || error("CADC was not asked")
    body = String(copy(last(transport.asked).body))
    query = match(r"(?:^|&)QUERY=([^&]*)", body)[1]
    return AstroQuery.URIs.unescapeuri(replace(query, '+' => ' '))
end

const CENTRE = "CIRCLE('ICRS', 210.80227, 54.34895, 0.01)"

const USUAL = "obs_collection, instrument_name, obs_id, target_name, s_ra, s_dec, " *
              "dataproduct_type, calib_level, t_min, t_exptime, em_min, em_max, " *
              "obs_release_date, obs_publisher_did"

# The answer of the DataLink service of CADC, with the rows given.
datalink(rows...) = """<?xml version="1.0"?>
<VOTABLE version="1.4" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
<FIELD name="ID" datatype="char" arraysize="*"/><FIELD name="access_url" datatype="char" arraysize="*"/>
<FIELD name="error_message" datatype="char" arraysize="*"/><FIELD name="semantics" datatype="char" arraysize="*"/>
<FIELD name="description" datatype="char" arraysize="*"/><FIELD name="content_type" datatype="char" arraysize="*"/>
<FIELD name="content_length" datatype="long"/><FIELD name="link_authorized" datatype="boolean"/>
<DATA><TABLEDATA>
$(join(("<TR>" * join(("<TD>$cell</TD>" for cell in row)) * "</TR>" for row in rows), "\n"))
</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""

const LINKS = "https://ws.cadc-ccda.hia-iha.nrc-cnrc.gc.ca/caom2ops/datalink"
const FILES = "https://ws.cadc-ccda.hia-iha.nrc-cnrc.gc.ca/raven/files/"

file(id, name, semantics = "#this"; allowed = "true") =
    [id, FILES * name, "", semantics, "a file", "application/fits", 5, allowed]

@testset "CADC" begin
    cadc = Cadc()

    @testset "settings" begin
        url = "https://ws.cadc-ccda.hia-iha.nrc-cnrc.gc.ca/argus"
        @test sprint(show, cadc) == "Cadc(\"$url\")"
        @test VO.TAPService(cadc).url == url
        @test Cadc(mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
        @test Cadc(links = "https://example.org/links").links[1] == "https://example.org/links"
    end

    @testset "observations" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.cone(cadc)
        end
        @test propertynames(r) == (:obs_collection, :obs_id, :obs_publisher_did) && Tables.istable(r)
        @test all(==("CFHT"), r.obs_collection) && length(r.obs_id) == 5 && istruncated(r)
        @test all(startswith("ivo://cadc.nrc.ca/CFHT?"), r.obs_publisher_did)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(cadc)
        end
        @test join(propertynames(r), ", ") == USUAL && length(r.s_ra) == 2

        r = replaying(() -> CALLS.all(cadc))
        @test length(propertynames(r)) == 33 && :s_region in propertynames(r)

        for call in (CALLS.box, CALLS.name)
            r = replaying(() -> call(cadc))
            @test propertynames(r) == (:obs_collection, :obs_id) && !isempty(r.obs_id)
        end
    end

    @testset "everywhere" begin
        r = replaying(() -> CALLS.sky(cadc))
        @test length(r.obs_id) == 3 && all(==("M101"), r.target_name)

        r = replaying(() -> CALLS.job(cadc))
        @test length(r.obs_id) == 3 && !istruncated(r)

        r = replaying(() -> CALLS.collections(cadc))
        @test propertynames(r) == (:collection, :rows) && length(r.collection) == 43
        @test issorted(r.collection) && all(in(r.collection), ("CFHT", "JCMT", "GEMINI"))
        @test all(>(0), r.rows)

        r = replaying(() -> CALLS.columns(cadc))
        @test [f.name for f in VOTable.fields(r)] == ["column", "unit", "ucd", "datatype", "description"]
        @test length(r.column) == 33 && "obs_publisher_did" in r.column

        @test_throws InvalidQuery query(cadc)    # all of the archive
        @test_throws InvalidQuery query(cadc; columns = String[], maxrec = 3)
    end

    @testset "queries" begin
        @test adql(() -> CALLS.every(cadc)) ==
              "SELECT $USUAL FROM ivoa.ObsCore WHERE 1 = INTERSECTS(s_region, $CENTRE)"
        @test adql(() -> CALLS.all(cadc)) ==
              "SELECT * FROM ivoa.ObsCore WHERE 1 = INTERSECTS(s_region, $CENTRE)"
        @test adql(() -> CALLS.cone(cadc)) ==
              "SELECT obs_collection, obs_id, obs_publisher_did FROM ivoa.ObsCore WHERE " *
              "1 = INTERSECTS(s_region, $CENTRE) AND obs_collection = 'CFHT'"
        @test startswith(adql(() -> CALLS.box(cadc)),
                         "SELECT obs_collection, obs_id FROM ivoa.ObsCore WHERE " *
                         "1 = INTERSECTS(s_region, POLYGON('ICRS', ")
        @test adql(() -> query(cadc; distinct = true, columns = :target_name, maxrec = 3,
                               filters = ["obs_collection" => ["CFHT", "JCMT"],
                                          "t_exptime" => >(600), "em_min" => (1e-7, 1e-6)])) ==
              "SELECT DISTINCT target_name FROM ivoa.ObsCore WHERE obs_collection IN " *
              "('CFHT', 'JCMT') AND t_exptime > 600 AND em_min BETWEEN 1.0e-7 AND 1.0e-6"
        @test_throws InvalidQuery query(cadc; columns = "x; DROP TABLE y", maxrec = 1)
        @test_throws InvalidQuery query(cadc, ""; radius = 1u"°")
    end

    @testset "wrong queries" begin
        for label in (:nocolumn, :nofilter)
            err = thrown(() -> CALLS[label](cadc))
            @test err isa InvalidQuery && occursin("nosuch", err.message)
        end
    end

    @testset "files" begin
        r = replaying(() -> CALLS.products(cadc))
        @test propertynames(r) == (:obs_publisher_did, :access_url, :content_type,
                                   :content_length, :semantics, :description)
        @test all(==(CFHT), r.obs_publisher_did) && all(startswith("https://"), r.access_url)
        @test sort(r.semantics) == ["#preview", "#preview", "#this", "#thumbnail"]

        r = @test_logs (:warn, r"proprietary") match_mode = :any replaying() do
            CALLS.closed(cadc)
        end
        @test length(r.access_url) == 2 && all(!isempty, r.access_url)

        r = @test_logs (:warn, r"could not list the files") match_mode = :any replaying() do
            CALLS.unlisted(cadc)
        end
        @test isempty(r.access_url)

        # What has no file of its own is left out.
        a, b = "ivo://cadc.nrc.ca/CFHT?1/1p", "ivo://cadc.nrc.ca/CFHT?2/2p"
        server = Server(LINKS => datalink(
            file(a, "a.fits"), [a, "", "", "#cutout", "cut", "", "", "true"],
            file(a, "pkg?ID=x", "#package"), file(b, "b.fits"; allowed = "false")))
        r = @test_logs (:warn, r"proprietary") replaying(transport = server) do
            products(cadc, [a, b, a, missing])
        end
        @test r.access_url == [FILES * "a.fits"]
        @test count("ID=ivo", AstroQuery.URIs.unescapeuri(
            string(only(server.asked).url) * String(copy(something(only(server.asked).body,
                                                                   UInt8[]))))) == 2

        # The files of many observations are asked for in several requests.
        server = Server(LINKS => datalink(file(a, "a.fits")))
        r = replaying(() -> products(cadc, ["ivo://cadc.nrc.ca/CFHT?$i" for i in 1:120]);
                      transport = server)
        @test length(server.asked) == 3 && length(r.access_url) == 3

        for id in ("CFHT?1/1p", "ivo://cadc.nrc.ca/a b", "", 3)
            @test_throws InvalidQuery products(cadc, id)
        end
        @test_throws InvalidQuery products(cadc, String[])
        @test_throws InvalidQuery products(cadc, replaying(() -> CALLS.columns(cadc)))
        @test_throws InvalidQuery products(cadc, 1.0)
    end

    @testset "downloads" begin
        files = Server(FILES * "a.fits" => "one", FILES * "cadc:CFHT/b%20c.fits" => "two",
                       FILES * "page.html" => "<html><title>Down</title></html>")
        mktempdir() do top
            path = replaying(() -> download(cadc, FILES * "a.fits", joinpath(top, "r.fits"));
                             transport = files)
            @test path == joinpath(top, "r.fits") && read(path, String) == "one"

            paths = replaying(() -> download(cadc, [FILES * "a.fits",
                    FILES * "cadc:CFHT/b%20c.fits", FILES * "a.fits"], joinpath(top, "d"));
                              transport = files)
            @test basename.(paths) == ["a.fits", "b c.fits"] && read(paths[2], String) == "two"

            empty!(files.asked)
            for urls in ([FILES * "x/a.fits", FILES * "y/a.fits"], ["file:///etc/hosts"],
                         [FILES * "%2E%2E"], [FILES * "a%2Fb"], ["vos:user/a"])
                @test_throws InvalidQuery replaying(
                    () -> download(cadc, urls, joinpath(top, "e")); transport = files)
            end
            @test isempty(files.asked) && !ispath(joinpath(top, "e"))
            @test_throws InvalidQuery download(cadc, replaying(() -> CALLS.columns(cadc)), top)

            @test_throws AstroQuery.RemoteServiceError replaying(
                () -> download(cadc, FILES * "page.html", joinpath(top, "p.fits")); transport = files)
            @test !isfile(joinpath(top, "p.fits"))
        end
    end
end
end
