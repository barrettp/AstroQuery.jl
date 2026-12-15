# Tests of the ALMA client, which replay recorded answers and so need no network.

module AlmaTests
using Test, Tables
using AstroQuery: DataAPI, AlmaClient, VO, VOTable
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

# The ADQL that a call sends to an ALMA that answers nothing.
function adql(call)
    transport = Server()
    thrown(call; transport) isa AstroQuery.RemoteServiceError || error("ALMA was not asked")
    body = String(copy(last(transport.asked).body))
    query = match(r"(?:^|&)QUERY=([^&]*)", body)[1]
    return AstroQuery.URIs.unescapeuri(replace(query, '+' => ' '))
end

const CENTRE = "CIRCLE('ICRS', 83.63308, 22.01447, 0.01)"

# The answer of the DataLink service of ALMA, with the rows given.
datalink(rows...) = """<?xml version="1.0"?>
<VOTABLE version="1.4" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
<FIELD name="ID" datatype="char" arraysize="*"/><FIELD name="access_url" datatype="char" arraysize="*"/>
<FIELD name="error_message" datatype="char" arraysize="*"/><FIELD name="semantics" datatype="char" arraysize="*"/>
<FIELD name="description" datatype="char" arraysize="*"/><FIELD name="content_type" datatype="char" arraysize="*"/>
<FIELD name="content_length" datatype="long"/>
<DATA><TABLEDATA>
$(join(("<TR>" * join(("<TD>$cell</TD>" for cell in row)) * "</TR>" for row in rows), "\n"))
</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""

const LINKS = "https://almascience.eso.org/datalink/sync"
const FILES = "https://almascience.eso.org/dataPortal/"

@testset "ALMA" begin
    alma = Alma()

    @testset "settings" begin
        @test sprint(show, alma) == "Alma(\"https://almascience.eso.org/tap\")"
        @test VO.TAPService(alma).url == "https://almascience.eso.org/tap"
        @test Alma(mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
        @test Alma(links = "https://example.org/links").links[1] == "https://example.org/links"
    end

    @testset "observations" begin
        r = replaying(() -> CALLS.cone(alma))
        @test propertynames(r) == (:member_ous_uid, :target_name, :frequency)
        @test length(r.member_ous_uid) == 20 && Tables.istable(r) && !istruncated(r)
        @test all(startswith("Crab"), r.target_name) && "Crab_Pulsar" in r.target_name

        r = replaying(() -> CALLS.box(alma))
        @test length(r.member_ous_uid) == 4 && allunique(zip(r.member_ous_uid, r.target_name))
        @test "Crab_Pulsar" in r.target_name

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.filtered(alma)
        end
        @test istruncated(r) && length(r.frequency) == 10 && all(f -> 330 <= f <= 350, r.frequency)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(alma)
        end
        @test propertynames(r) == (:proposal_id, :member_ous_uid, :target_name, :s_ra, :s_dec,
                                   :band_list, :frequency, :spatial_resolution, :t_exptime,
                                   :dataproduct_type, :data_rights, :obs_release_date)
        @test all(==("Public"), r.data_rights) && length(r.s_ra) == 2

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.all(alma)
        end
        @test length(propertynames(r)) == 73 && :access_url in propertynames(r)

        # An object is looked for within ten arcseconds, which is of the footprints.
        r = replaying(() -> CALLS.name(alma))
        @test length(r.member_ous_uid) == 4 && "Crab_Pulsar" in r.target_name
    end

    @testset "everywhere" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.sky(alma)
        end
        @test istruncated(r) && length(r.member_ous_uid) == 5
        @test all(in(("uid://A001/X879/X417", "uid://A001/X879/X41b")), r.member_ous_uid)

        r = replaying(() -> CALLS.job(alma))
        @test length(r.member_ous_uid) == 3 && !istruncated(r)

        r = replaying(() -> CALLS.columns(alma))
        @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
        @test length(r.column) == 73 && "member_ous_uid" in r.column && "s_region" in r.column
        @test [f.name for f in VOTable.fields(r)] == ["column", "unit", "ucd", "datatype", "description"]

        @test_throws InvalidQuery query(alma)    # all of the archive
        @test_throws InvalidQuery query(alma; columns = String[], maxrec = 3)
    end

    @testset "queries" begin
        @test adql(() -> CALLS.cone(alma)) ==
              "SELECT member_ous_uid, target_name, frequency FROM ivoa.obscore WHERE " *
              "1 = INTERSECTS($CENTRE, s_region)"
        @test adql(() -> CALLS.every(alma)) ==
              "SELECT proposal_id, member_ous_uid, target_name, s_ra, s_dec, band_list, frequency, " *
              "spatial_resolution, t_exptime, dataproduct_type, data_rights, obs_release_date " *
              "FROM ivoa.obscore WHERE 1 = INTERSECTS($CENTRE, s_region)"
        @test adql(() -> CALLS.all(alma)) ==
              "SELECT * FROM ivoa.obscore WHERE 1 = INTERSECTS($CENTRE, s_region)"

        # The polygon of a box is closed, as the database of ALMA wants.
        box = adql(() -> CALLS.box(alma))
        @test startswith(box, "SELECT DISTINCT member_ous_uid, target_name FROM ivoa.obscore " *
                              "WHERE 1 = INTERSECTS(POLYGON('ICRS', ")
        corners = split(match(r"POLYGON\('ICRS', ([^)]*)\)", box)[1], ", ")
        @test length(corners) == 10 && corners[1:2] == corners[9:10]

        @test adql(() -> CALLS.filtered(alma)) ==
              "SELECT member_ous_uid, frequency FROM ivoa.obscore WHERE " *
              "1 = INTERSECTS(CIRCLE('ICRS', 83.63308, 22.01447, 0.05), s_region) AND " *
              "data_rights = 'Public' AND frequency BETWEEN 330 AND 350"
        @test adql(() -> CALLS.sky(alma)) ==
              "SELECT DISTINCT member_ous_uid, target_name FROM ivoa.obscore WHERE " *
              "proposal_id = '2016.1.00123.S'"
        @test adql(() -> query(alma; filters = ["band_list" => ["3", "6"], "t_exptime" => >(600)],
                               columns = :usual, maxrec = 3)) ==
              "SELECT proposal_id, member_ous_uid, target_name, s_ra, s_dec, band_list, frequency, " *
              "spatial_resolution, t_exptime, dataproduct_type, data_rights, obs_release_date " *
              "FROM ivoa.obscore WHERE band_list IN ('3', '6') AND t_exptime > 600"
        @test adql(() -> query(alma, ICRSCoords(0.0, 0.0); width = 1u"°", height = 1u"°",
                               columns = :usual, maxrec = 3)) isa String

        # A column is named, and a name that is not one is refused.
        @test adql(() -> query(alma; columns = [:target_name, "target_name", :s_ra], maxrec = 1)) ==
              "SELECT target_name, s_ra FROM ivoa.obscore"
        @test_throws InvalidQuery query(alma; columns = "x; DROP TABLE y", maxrec = 1)
        @test_throws InvalidQuery query(alma, ""; radius = 1u"°")
    end

    @testset "wrong queries" begin
        for label in (:nocolumn, :nofilter)
            err = thrown(() -> CALLS[label](alma))
            @test err isa InvalidQuery && occursin("nosuch", err.message)
        end
    end

    @testset "files" begin
        r = replaying(() -> CALLS.products(alma))
        @test propertynames(r) ==
              (:member_ous_uid, :access_url, :content_type, :content_length, :semantics, :description)
        @test all(==(MEMBER), r.member_ous_uid) && length(r.access_url) == 4
        @test r.semantics == ["#documentation", "#this", "#auxiliary", "#progenitor"]
        @test all(startswith(FILES), r.access_url) && all(>(0), r.content_length)
        @test r.content_type[1] == "text/plain" && r.content_type[2] == "application/x-tar"

        # Several members, or the rows of a query.
        found = replaying(() -> CALLS.name(alma))
        server = Server(LINKS => datalink(
            ["uid://A001/X879/X41b", FILES * "a.tar", "", "#this", "data", "application/x-tar", 5]))
        r = replaying(() -> products(alma, found); transport = server)
        @test length(r.access_url) == 1
        request = only(server.asked)
        asked = AstroQuery.URIs.unescapeuri(
            replace(string(request.url) * String(copy(request.body)), '+' => ' '))
        @test count("ID=uid://", asked) == length(unique(found.member_ous_uid))

        # What ALMA cannot list is left out, with its reason.
        server = Server(LINKS => datalink(
            ["uid://A001/X879/X41b", FILES * "a.tar", "", "#this", "data", "application/x-tar", 5],
            ["uid://A001/X0/X0", "", "no such observation", "", "", "", ""]))
        r = @test_logs (:warn, r"could not list the files") match_mode = :any replaying(transport = server) do
            products(alma, ["uid://A001/X879/X41b", "uid://A001/X0/X0"])
        end
        @test r.member_ous_uid == ["uid://A001/X879/X41b"]

        r = @test_logs (:warn, r"could not list the files") match_mode = :any replaying() do
            CALLS.unknown(alma)
        end
        @test length(r.access_url) == 0

        # Only the identifier of a member is put into an address.
        for id in ("A001/X879/X41b", "uid://A001/X879/X41b&x=1", "uid://A001/X879", "", 3)
            @test_throws InvalidQuery products(alma, id)
        end
        @test_throws InvalidQuery products(alma, String[])
        @test_throws InvalidQuery products(alma, replaying(() -> CALLS.columns(alma)))
        @test_throws InvalidQuery products(alma, 1.0)
    end

    @testset "downloads" begin
        files = Server(FILES * "README.txt" => "read me", FILES * "a%20b.tar" => "tar",
                       FILES * "page.html" => "<html><title>Down</title></html>")
        mktempdir() do top
            path = replaying(() -> download(alma, FILES * "README.txt", joinpath(top, "r.txt"));
                             transport = files)
            @test path == joinpath(top, "r.txt") && read(path, String) == "read me"

            paths = replaying(() -> download(alma, [FILES * "README.txt", FILES * "a%20b.tar",
                                                    FILES * "README.txt"], joinpath(top, "d"));
                              transport = files)
            @test basename.(paths) == ["README.txt", "a b.tar"]
            @test read(paths[2], String) == "tar"

            empty!(files.asked)
            for urls in ([FILES * "x/a.tar", FILES * "y/a.tar"], ["file:///etc/hosts"],
                         [FILES * "%2E%2E"], [FILES * "a%2Fb"], ["s3://alma/x"])
                @test_throws InvalidQuery replaying(
                    () -> download(alma, urls, joinpath(top, "e")); transport = files)
            end
            @test isempty(files.asked) && !ispath(joinpath(top, "e"))
            @test_throws InvalidQuery download(alma, replaying(() -> CALLS.cone(alma)), top)

            @test_throws AstroQuery.RemoteServiceError replaying(
                () -> download(alma, FILES * "page.html", joinpath(top, "p.tar")); transport = files)
            @test !isfile(joinpath(top, "p.tar"))
        end
    end
end
end
