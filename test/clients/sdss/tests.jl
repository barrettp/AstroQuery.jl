# Tests of the SDSS client, which replay recorded answers and so need no network.

module SdssTests
using Test, Tables
using AstroQuery: DataAPI, SdssClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, and keeps what it was asked. An
# answer is a text, or a pair of a status and a text.
struct Server <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Server(answers...) = Server(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = string(request.url)
    answer = get(transport.answers, url, get(transport.answers, first(split(url, '?')), nothing))
    status, body = answer === nothing ? (404, "not found") :
                   answer isa Pair ? (first(answer), last(answer)) : (200, answer)
    return AstroQuery.Response(request.url, status, ["content-length" => string(sizeof(body))],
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

const SEARCH = "https://skyserver.sdss.org/dr19/SkyServerWS/SearchTools/SqlSearch"
const FILES = "https://data.sdss.org/sas/dr17/sdss/spectro/redux/26/spectra/lite/1323/"

# The parameters in the address of a request.
parameters(request) = Dict(AstroQuery.URIs.queryparampairs(AstroQuery.URIs.URI(string(request.url))))

# The SQL that a call sends to a SkyServer that answers the table given.
function sql(call; answer = "#Table1\nx\n1\n")
    transport = Server(SEARCH => answer)
    replaying(call; transport)
    request = last(transport.asked)
    return parameters(request)["cmd"]
end

@testset "SDSS" begin
    sdss = Sdss()

    @testset "settings" begin
        @test sprint(show, sdss) == "Sdss(\"dr19\")"
        @test Sdss(release = "dr18").release == "dr18"
        @test Sdss(mirrors = "https://example.org").mirrors[1] == "https://example.org"
        for release in ("19", "dr", "dr19/x", "", "dr19?x=1")
            @test_throws InvalidQuery Sdss(; release)
        end
    end

    @testset "reading a table" begin
        read = SdssClient.readtable
        table = read("#Table1\na,b,c,d,e\n1,2.5,\"x,y\",,12345678901234567890\n" *
                     "2,3,\"say \"\"hi\"\"\r\nthere\",,7\n")
        @test [f.datatype for f in VOTable.fields(table)] ==
              ["long", "double", "char", "long", "char"]
        @test table[:a] == [1, 2] && table[:b] == [2.5, 3.0]
        @test table[:c] == ["x,y", "say \"hi\"\r\nthere"]
        @test all(ismissing, table[:d])
        # A whole number too large for an integer keeps its digits.
        @test table[:e] == ["12345678901234567890", "7"]
        @test DataAPI.nrow(read("#Table1\na\n")) == 0
        @test read("#Table1\na,b\n1\n") === nothing
        @test read("") === nothing
    end

    @testset "queries of a place" begin
        r = replaying(() -> CALLS.cone(sdss))
        @test propertynames(r) == (:dist, :objid, :ra, :dec, :type, :r)
        @test length(r.objid) == 9 && Tables.istable(r) && !istruncated(r)
        @test r.dist == sort(r.dist) && all(<(0.01), r.dist)
        @test r.objid isa AbstractVector{<:Union{Missing,Int64}}
        @test r.type[1:3] == [6, 6, 3]
        @test all(x -> 179.99 < x < 180.01, r.ra)

        r = replaying(() -> CALLS.box(sdss))
        @test length(r.dist) == 6 && r.dist == sort(r.dist)
        @test :u in propertynames(r) && :objid in propertynames(r)

        r = @test_logs (:warn, r"may have more rows") match_mode = :any replaying(
            () -> CALLS.every(sdss))
        @test length(r.objid) == 3 && istruncated(r)

        r = @test_logs (:warn, r"may have more rows") match_mode = :any replaying(
            () -> CALLS.all(sdss))
        @test length(propertynames(r)) == 510 && :skyVersion in propertynames(r)

        r = @test_logs (:warn, r"may have more rows") match_mode = :any replaying(
            () -> CALLS.filtered(sdss))
        @test all(==(3), r.type) && all(x -> 14 < x < 22, r.r)

        r = @test_logs (:warn, r"may have more rows") match_mode = :any replaying(
            () -> CALLS.spectra(sdss))
        @test :specobjid in propertynames(r) && :class in propertynames(r)
        @test r.class == ["QSO", "QSO", "STAR", "GALAXY", "GALAXY"]
        @test r.dist == sort(r.dist)

        r = @test_logs (:warn, r"may have more rows") match_mode = :any replaying(
            () -> CALLS.specbox(sdss))
        @test propertynames(r) == (:dist, :specobjid, :class, :z)

        r = replaying(() -> CALLS.name(sdss))
        @test length(r.objid) == 1 && r.dist[1] < 10 / 3600

        r = replaying(() -> CALLS.specname(sdss))
        @test r.class == ["GALAXY"] && r.specobjid == [1489568922213574656]
    end

    @testset "the query that is sent" begin
        field = FIELD
        text = sql(() -> query(sdss, field; radius = 0.5u"°", maxrec = 7))
        @test startswith(text, "SELECT TOP 7 n.distance / 60.0 AS dist, objid, ra, dec, type, u, g, r, i, z, run, camcol, field FROM PhotoObj AS t JOIN ")
        @test occursin("dbo.fGetNearbyObjEq(180.0, 0.0, 30.0)", text)
        @test endswith(text, " ORDER BY dist")

        text = sql(() -> query(sdss, field; radius = 0.5u"°", catalog = "specobj", maxrec = 7))
        @test occursin("FROM SpecObj AS t JOIN", text)
        @test occursin("dbo.fGetNearbySpecObjEq(180.0, 0.0, 30.0)", text)
        @test occursin("n.nearid = t.specObjID", text)

        text = sql(() -> query(sdss, field; width = 0.2u"°", height = 0.1u"°", maxrec = 7))
        @test occursin("dbo.fGetObjFromRectEq(179.9, -0.05, 180.1, 0.05)", text)

        text = sql(() -> query(sdss, field; width = 0.2u"°", height = 0.1u"°", catalog = "SpecObj",
                               maxrec = 7))
        @test occursin("WHERE t.ra BETWEEN 179.9 AND 180.1 AND t.dec BETWEEN -0.05 AND 0.05", text)

        text = sql(() -> query(sdss, field; radius = 0.5u"°", columns = [:objid, "R"],
                               filters = ["type" => 3, "r" => (14, 18), "g" => <(20)],
                               maxrec = 7))
        @test occursin("AS dist, objid, r FROM", text)
        @test occursin("WHERE type = 3 AND r BETWEEN 14 AND 18 AND g < 20 ORDER BY dist", text)

        text = sql(() -> query(sdss, field; radius = 0.5u"°", columns = :all, maxrec = 7))
        @test occursin("AS dist, t.* FROM", text)

        # The whole sky, with filters or a limit, or a query of its own.
        text = sql(() -> query(sdss; catalog = "SpecObj", columns = "specobjid",
                               filters = ["class" => "QSO"]))
        @test text == "SELECT specobjid FROM SpecObj WHERE class = 'QSO'"
        text = sql(() -> query(sdss; catalog = "galSpecInfo", columns = :all, maxrec = 4))
        @test text == "SELECT TOP 4 * FROM galSpecInfo"
        text = sql(() -> query(sdss; sql = "SELECT 1 AS x"))
        @test text == "SELECT 1 AS x"

        # It goes to the data release that was chosen.
        transport = Server("https://skyserver.sdss.org/dr18/SkyServerWS/SearchTools/SqlSearch" =>
                           "#Table1\nx\n1\n")
        r = replaying(() -> query(Sdss(release = "dr18"); sql = "SELECT 1"); transport)
        @test r.x == [1]
        request = only(transport.asked)
        @test parameters(request)["format"] == "csv"
    end

    @testset "queries of a table" begin
        r = replaying(() -> CALLS.sky(sdss))
        @test propertynames(r) == (:specobjid, :class, :z)
        @test all(==("QSO"), r.class) && all(z -> 2.0 <= z <= 2.01, r.z)

        r = replaying(() -> CALLS.sql(sdss))
        @test propertynames(r) == (:objID, :ra, :dec) && length(r.objID) == 3

        @test_throws InvalidQuery query(sdss)
        @test_throws InvalidQuery query(sdss; catalog = "Photo Obj", maxrec = 1)
        @test_throws InvalidQuery query(sdss; catalog = "PhotoObj; DROP TABLE x", maxrec = 1)
        @test_throws InvalidQuery query(sdss; catalog = 3, maxrec = 1)
        @test_throws InvalidQuery query(sdss; maxrec = 0)
        @test_throws InvalidQuery query(sdss; sql = "")
        @test_throws InvalidQuery query(sdss; sql = 3)
        @test_throws InvalidQuery query(sdss, FIELD; radius = 0.5u"°", columns = "x; y")
        @test_throws InvalidQuery query(sdss, FIELD; radius = 0.5u"°", columns = String[])
        @test_throws InvalidQuery query(sdss, FIELD; radius = 0.5u"°", catalog = "Galaxy")
        @test_throws InvalidQuery query(sdss, FIELD; radius = 0.5u"°", maxrec = 1.5)
        # A box across 0° of right ascension, or at a pole, is not searched.
        west = AstroQuery.ICRSCoords(deg2rad(0.0), deg2rad(0.0))
        @test_throws InvalidQuery query(sdss, west; width = 1u"°", height = 1u"°")
        pole = AstroQuery.ICRSCoords(deg2rad(10.0), deg2rad(89.9))
        @test_throws InvalidQuery query(sdss, pole; width = 1u"°", height = 1u"°")
    end

    @testset "errors" begin
        for (label, text) in ((:nocolumn, "Invalid column name 'nosuch'."),
                              (:nofilter, "Invalid column name 'nosuch'."),
                              (:notsql, "must be a select statement"))
            err = thrown(() -> getfield(CALLS, label)(sdss))
            @test err isa InvalidQuery && occursin(text, err.message)
        end

        # An error of the database, with the whole story that it tells, is cut to its cause.
        error = "{\"ErrorCode\":500,\"ErrorType\":\"InternalServerError\"," *
                "\"ErrorMessage\":\"Invalid column name 'x'.\\r\\nArithmetic overflow.\"}"
        err = thrown(() -> query(sdss; sql = "SELECT x"); transport = Server(SEARCH => (500 => error)))
        @test err isa InvalidQuery && err.message == "Invalid column name 'x'."

        # A server that fails, or answers with a page.
        err = thrown(() -> query(sdss; sql = "SELECT 1"); transport = Server(SEARCH => (503 => "busy")))
        @test err isa AstroQuery.RemoteServiceError
        err = thrown(() -> query(sdss; sql = "SELECT 1");
                     transport = Server(SEARCH => "<html><body>Maintenance</body></html>"))
        @test err isa AstroQuery.RemoteServiceError && occursin("web page", err.message)
        err = thrown(() -> query(sdss; sql = "SELECT 1");
                     transport = Server(SEARCH => "#Table1\na,b\n1\n"))
        @test err isa AstroQuery.RemoteServiceError && occursin("cannot be read", err.message)
    end

    @testset "tables and columns" begin
        r = replaying(() -> CALLS.catalogs(sdss))
        @test propertynames(r) == (:catalog, :kind, :title)
        @test "SpecObj" in r.catalog && Set(r.kind) == Set(["U", "V"])

        r = replaying(() -> CALLS.columns(sdss))
        @test propertynames(r) == (:column, :unit, :ucd, :description)
        @test length(r.column) == 509 && "objID" in r.column

        r = replaying(() -> CALLS.speccolumns(sdss))
        @test length(r.column) == 195 && "specObjID" in r.column

        err = thrown(() -> CALLS.notable(sdss))
        @test err isa InvalidQuery && occursin("NoSuchTable", err.message)

        text = sql(() -> catalogs(sdss; words = "spectra photometry"))
        @test occursin("(name LIKE '%spectra%' OR description LIKE '%spectra%') AND " *
                       "(name LIKE '%photometry%' OR description LIKE '%photometry%')", text)
        @test sql(() -> catalogs(sdss)) ==
              "SELECT name AS catalog, type AS kind, description AS title FROM DBObjects " *
              "WHERE type IN ('U', 'V') ORDER BY name"
        for words in ("a'b", "50%", ["x;y"], "a_b")
            @test_throws InvalidQuery catalogs(sdss; words)
        end
    end

    @testset "products" begin
        r = replaying(() -> CALLS.products(sdss))
        @test propertynames(r) == (:specobjid, :plate, :mjd, :fiberid, :access_url)
        @test r.specobjid == [1489568922213574656] && r.plate == [1323]
        @test startswith(r.access_url[1], "https://data.sdss.org/sas/") &&
              endswith(r.access_url[1], "spec-1323-52797-0012.fits")

        @test length(replaying(() -> CALLS.unknown(sdss)).access_url) == 0

        text = sql(() -> products(sdss, ["1489568922213574656", 1489568372457760768, "1489568922213574656"]))
        @test occursin("WHERE specObjID IN (1489568922213574656, 1489568372457760768)", text)

        # Only digits are put into a query.
        for id in ("1; DROP TABLE x", "1 OR 1 = 1", "", "-3", 0, -5, 1.5)
            @test_throws InvalidQuery products(sdss, id)
        end
        @test_throws InvalidQuery products(sdss, Int[])
        @test_throws InvalidQuery products(sdss, 1:SdssClient.MOST+1)
        @test_throws InvalidQuery products(sdss, replaying(() -> CALLS.columns(sdss)))
    end

    @testset "downloads" begin
        files = Server(FILES * "spec-1323.fits" => "fits", FILES * "a%20b.fits" => "fits b",
                       FILES * "page.html" => "<html><title>Down</title></html>")
        mktempdir() do top
            path = replaying(() -> download(sdss, FILES * "spec-1323.fits", joinpath(top, "s.fits"));
                             transport = files)
            @test path == joinpath(top, "s.fits") && read(path, String) == "fits"

            paths = replaying(() -> download(sdss, [FILES * "spec-1323.fits", FILES * "a%20b.fits",
                                                    FILES * "spec-1323.fits"], joinpath(top, "d"));
                              transport = files)
            @test basename.(paths) == ["spec-1323.fits", "a b.fits"]
            @test read(paths[2], String) == "fits b"

            empty!(files.asked)
            for urls in ([FILES * "x/a.fits", FILES * "y/a.fits"], ["file:///etc/hosts"],
                         [FILES * "%2E%2E"], [FILES * "a%2Fb"], ["s3://sdss/x"])
                @test_throws InvalidQuery replaying(
                    () -> download(sdss, urls, joinpath(top, "e")); transport = files)
            end
            @test isempty(files.asked) && !ispath(joinpath(top, "e"))
            @test_throws InvalidQuery download(sdss, replaying(() -> CALLS.cone(sdss)), top)

            @test_throws AstroQuery.RemoteServiceError replaying(
                () -> download(sdss, FILES * "page.html", joinpath(top, "p.fits")); transport = files)
            @test !isfile(joinpath(top, "p.fits"))
        end
    end
end
end
