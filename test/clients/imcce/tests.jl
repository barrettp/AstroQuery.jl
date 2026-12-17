# Tests of the clients of IMCCE, which replay recorded answers and so need no network.

module ImcceTests
using Test, Tables, Dates, Unitful
using AstroQuery: ImcceClient, VO, VOTable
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

const MIRIADE = "https://ssp.imcce.fr/webservices/miriade/api/ephemcc.php"
const SKYBOT = "https://ssp.imcce.fr/webservices/skybot/api/conesearch.php"

# What a query carried, as a dictionary.
function parameters(request)
    return Dict(AstroQuery.URIs.queryparams(AstroQuery.URIs.URI(string(request.url))))
end

votable(status, fields, rows...) = """<?xml version="1.0" encoding="UTF-8"?>
<vot:VOTABLE version="1.3" xmlns:vot="http://www.ivoa.net/xml/VOTable/v1.3"><vot:RESOURCE>
<vot:INFO name="QUERY_STATUS" value="$(status[1])">$(status[2])</vot:INFO>
""" * (isempty(fields) ? "" : "<vot:TABLE>" * join([
    "<vot:FIELD name=\"$n\" datatype=\"$t\"" * (t == "char" ? " arraysize=\"*\"" : "") * "/>"
    for (n, t) in fields]) * "<vot:DATA><vot:TABLEDATA>" *
    join(["<vot:TR>" * join(["<vot:TD>$v</vot:TD>" for v in row]) * "</vot:TR>" for row in rows]) *
    "</vot:TABLEDATA></vot:DATA></vot:TABLE>") * "</vot:RESOURCE></vot:VOTABLE>"

const OK = ("OK", "")

# Miriade with a position, and a column that the client leaves as it is.
const EPHEMERIS = [("Date", "char"), ("RA", "char"), ("DEC", "char"), ("Elong.", "double")]
miriade(rows...) = votable(OK, EPHEMERIS, rows...)

# SkyBoT with the columns of the least output, and as many bodies as asked.
const BODIES = [("Num", "char"), ("Name", "char"), ("RA", "char"), ("DEC", "char"),
                ("Class", "char"), ("Mv", "float"), ("ErrPos", "float"), ("d", "float"),
                ("_RAJ2000", "double"), ("_DECJ2000", "double"), ("ExternalLink", "char")]
body(i) = (i == 1 ? "-" : string(i), "Body $i", "00 42 44.7", "+41 44 12.7", "MB>Outer",
           "22.1", "0.03", "1680.8", string(10 + i / 10), string(41 + i / 10), "https://example.org/$i")
skybot(n) = votable(OK, BODIES, [body(i) for i in 1:n]...)

# The query that a client sent to a server that holds the answer.
function sentto(call, address, answer)
    transport = Server(address => answer)
    replaying(call; transport)
    return parameters(last(transport.asked))
end

@testset "IMCCE" begin
    @testset "settings" begin
        @test sprint(show, Miriade()) == "Miriade(\"$MIRIADE\")"
        @test sprint(show, Skybot()) == "Skybot(\"$SKYBOT\")"
        @test Miriade(mirrors = "https://example.org/m").mirrors[1] == "https://example.org/m"
        @test Skybot(mirrors = "https://example.org/s").mirrors[1] == "https://example.org/s"
    end

    @testset "Miriade" begin
        replaying() do
            r = CALLS.ceres()
            @test propertynames(r) == (:time, :jd, :RA, :DEC, :Dobs, :VMag, :Phase, :Elong,
                                       :dRAcosDEC, :dDEC, :RV)
            @test Tables.istable(r) && length(r.RA) == 3 && !istruncated(r)
            @test r.time[1] == "2025-11-20T12:00:00.000" && r.jd == [2.461e6, 2.461001e6, 2.461002e6]
            # +00:27:20.49921 hours and -10:14:48.2605 degrees
            @test isapprox(r.RA[1], 15 * (27 / 60 + 20.49921 / 3600); atol = 1e-9)
            @test isapprox(r.DEC[1], -(10 + 14 / 60 + 48.2605 / 3600); atol = 1e-9)
            @test r.RA isa Vector{Float64} && r.DEC isa Vector{Float64}
            units = Dict(f.name => f.unit for f in VOTable.fields(r))
            @test units["RA"] == "deg" && units["DEC"] == "deg" && units["jd"] == "d"
            @test units["Dobs"] == "au" && units["dRAcosDEC"] == "arcsec/min"
            @test all(2 .< r.Dobs .< 2.5) && all(8 .< r.VMag .< 8.5)

            r = CALLS.mars()
            @test r.time == ["2027-01-01T00:00:00.000", "2027-01-01T03:00:00.000",
                             "2027-01-01T06:00:00.000"]
            @test r.jd[2] - r.jd[1] ≈ 0.125

            r = CALLS.comet()
            @test length(r.RA) == 1 && r.VMag[1] > 20      # 1P/Halley is far and faint
            r = CALLS.satellite()
            @test length(r.RA) == 1 && r.RA[1] > 100        # Io was in Cancer
        end

        err = thrown(CALLS.unknown)
        @test err isa AstroQuery.ResolveError && occursin("nosuchthing", err.message)
        err = thrown(CALLS.badobserver)
        @test err isa InvalidQuery && err.message == "Unknown observer location zzzz"
    end

    @testset "what Miriade is asked" begin
        asked(; kw...) = sentto(() -> ephemeris(Miriade(), "Ceres"; kw...), MIRIADE,
                                miriade(("2027-01-01T00:00:00.000", "+01 00 00", "-02 30 00", "9.5")))
        p = asked(start = DateTime(2027, 1, 1))
        @test p["-name"] == "Ceres" && p["-ep"] == "2027-01-01T00:00:00" && p["-nbd"] == "1"
        @test p["-observer"] == "500" && p["-mime"] == "votable" && p["-from"] == "AstroQuery.jl"
        @test !haskey(p, "-step") && !haskey(p, "-type")
        @test asked(start = Date(2027, 1, 1))["-ep"] == "2027-01-01"
        @test asked(start = 2461000)["-ep"] == "2461000.000000"
        @test asked(start = "2027-01-01 03:00")["-ep"] == "2027-01-01 03:00"
        # The time is now without a start.
        now = Dates.now(Dates.UTC)
        @test abs(DateTime(asked()["-ep"]) - now) < Second(30)

        # The dates that a span has, and the step between them.
        p = asked(start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 11))
        @test p["-nbd"] == "11" && p["-step"] == "1d"
        p = asked(start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 1, 6), step = Hour(3))
        @test p["-nbd"] == "3" && p["-step"] == "3h"
        p = asked(start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 1, 6), step = 90u"minute")
        @test p["-nbd"] == "5" && p["-step"] == "90m"
        p = asked(start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 1, 0, 1), step = 30u"s")
        @test p["-nbd"] == "3" && p["-step"] == "30s"
        p = asked(start = 2461000, stop = 2461014, step = Week(1))
        @test p["-nbd"] == "3" && p["-step"] == "7d"
        p = asked(start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 2), step = 6)
        @test p["-nbd"] == "1" && p["-step"] == "6d"
        p = asked(start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 1, 11), step = Hour(3))
        @test p["-nbd"] == "4"                               # 0, 3, 6, 9; not 12
        p = asked(start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 1))
        @test p["-nbd"] == "1"

        p = sentto(() -> ephemeris(Miriade(), " p:Mars "; type = " Dwarf-Planet ", observer = 568),
                   MIRIADE, miriade(("2027-01-01T00:00:00.000", "+01 00 00", "-02 30 00", "9.5")))
        @test p["-name"] == "p:Mars" && p["-type"] == "Dwarf Planet" && p["-observer"] == "568"
        p = sentto(() -> ephemeris(Miriade(), "Ceres"; type = :satellite, observer = :ROSETTA),
                   MIRIADE, miriade(("2027-01-01T00:00:00.000", "+01 00 00", "-02 30 00", "9.5")))
        @test p["-type"] == "Satellite" && p["-observer"] == "ROSETTA"
        for (text, kind) in ((:asteroid, "Asteroid"), ("Comet", "Comet"), (:planet, "Planet"))
            p = sentto(() -> ephemeris(Miriade(), "x"; type = text), MIRIADE,
                       miriade(("2027-01-01T00:00:00.000", "+01 00 00", "-02 30 00", "9.5")))
            @test p["-type"] == kind
        end
        @test sentto(() -> ephemeris(Miriade(), "x"; observer = "@sun"), MIRIADE,
                     miriade(("2027-01-01T00:00:00.000", "+01 00 00", "-02 30 00", "9.5")))["-observer"] == "@sun"
    end

    @testset "what Miriade answers" begin
        # Sexagesimal text has a sign for the whole of it, and any separator.
        answer = miriade(("2027-01-01T00:00:00.000", "+12 00 00", "-00 30 00", "9.5"),
                         ("2027-01-02T00:00:00.000", "23:59:59.9", "+89:59:59.9", "9.6"))
        r = replaying(() -> ephemeris(Miriade(), "x"; start = Date(2027, 1, 1)); transport = Server(MIRIADE => answer))
        @test r.RA[1] == 180 && r.DEC[1] == -0.5
        @test isapprox(r.RA[2], 15 * (23 + 59 / 60 + 59.9 / 3600); atol = 1e-9)
        @test isapprox(r.DEC[2], 89 + 59 / 60 + 59.9 / 3600; atol = 1e-9)
        @test :Elong in propertynames(r)                       # the dot of `Elong.` is dropped
        @test r.jd[1] == Dates.datetime2julian(DateTime(2027, 1, 1))

        # A missing value stays one.
        gap = miriade(("2027-01-01T00:00:00.000", "", "-00 30 00", "9.5"))
        r = replaying(() -> ephemeris(Miriade(), "x"; start = Date(2027, 1, 1)); transport = Server(MIRIADE => gap))
        @test ismissing(r.RA[1]) && r.DEC[1] == -0.5

        for bad in (miriade(("2027-01-01T00:00:00.000", "noon", "-00 30 00", "9.5")),
                    miriade(("yesterday", "+01 00 00", "-00 30 00", "9.5")))
            err = thrown(() -> ephemeris(Miriade(), "x"; start = Date(2027, 1, 1));
                         transport = Server(MIRIADE => bad))
            @test err isa AstroQuery.TableParseError && occursin("cannot be read", err.message)
        end
        err = thrown(() -> ephemeris(Miriade(), "x"; start = Date(2027, 1, 1));
                     transport = Server(MIRIADE => votable(OK, [("RA", "char"), ("DEC", "char")], ("1", "2"))))
        @test err isa AstroQuery.TableParseError && occursin("no column Date", err.message)

        # A service that is out of order, and one that answers with a page.
        err = thrown(() -> ephemeris(Miriade(), "x"; start = Date(2027, 1, 1)); transport = Server())
        @test err isa AstroQuery.RemoteServiceError && err.status == 404
        err = thrown(() -> ephemeris(Miriade(), "x"; start = Date(2027, 1, 1));
                     transport = Server(MIRIADE => "<html><body>Maintenance</body></html>"))
        @test err isa AstroQuery.RemoteServiceError
        refused = votable(("ERROR", "Miriade.ephemcc -> Bad request: epoch badly formatted, empty or null"), [])
        err = thrown(() -> ephemeris(Miriade(), "x"; start = "yesterday"); transport = Server(MIRIADE => refused))
        @test err isa InvalidQuery && err.message == "epoch badly formatted, empty or null"
    end

    @testset "wrong queries to Miriade" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = Server())
        offline(() -> ephemeris(Miriade(), "Ce;res"))
        offline(() -> ephemeris(Miriade(), ""))
        offline(() -> ephemeris(Miriade(), 5))
        offline(() -> ephemeris(Miriade(), "Ceres"; type = :star))
        offline(() -> ephemeris(Miriade(), "Ceres"; type = 3))
        offline(() -> ephemeris(Miriade(), "Ceres"; observer = "a b"))
        offline(() -> ephemeris(Miriade(), "Ceres"; observer = 2.5))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = Date(2027, 1, 1), step = Day(1)))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = Date(2027, 1, 2), stop = Date(2027, 1, 1)))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = Date(2027, 1, 1), stop = Date(2027, 1, 2), step = Day(101)))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = Date(2027, 1, 1), stop = Date(2027, 1, 2), step = Day(0)))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = Date(2027, 1, 1), stop = Date(2027, 1, 2), step = 3u"m"^2))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = Date(2027, 1, 1), stop = Date(2027, 1, 2), step = "1d"))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = Date(2027, 1, 1), stop = "2027-01-02"))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = Date(2027, 1, 1), stop = Date(2037, 1, 1), step = Minute(1)))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = NaN))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = ""))
        offline(() -> ephemeris(Miriade(), "Ceres"; start = :today))
    end

    @testset "SkyBoT" begin
        replaying() do
            r = CALLS.cone()
            @test propertynames(r) == (:Num, :Name, :RA, :DEC, :Class, :Mv, :ErrPos, :d,
                                       :dRAcosDec, :dDEC, :Dgeo, :Dhelio, :ExternalLink)
            @test Tables.istable(r) && length(r.Name) == 2 && !istruncated(r)
            @test r.Name == ["2017 QZ109", "2003 SW341"] && all(ismissing, r.Num)
            @test r.RA isa Vector{Float64} && isapprox(r.RA[1], 10.38890326698; atol = 1e-9)
            @test isapprox(r.DEC[2], 41.7368792; atol = 1e-6)
            @test all(<(0.5 * 3600), r.d)                    # arcseconds from the middle
            units = Dict(f.name => f.unit for f in VOTable.fields(r))
            @test units["RA"] == "deg" && units["d"] == "arcsec" && units["Dgeo"] == "AU"
            @test all(startswith("https://ssp.imcce.fr/webservices/ssodnet/"), r.ExternalLink)

            r = CALLS.object()
            @test propertynames(r) == (:Num, :Name, :RA, :DEC, :Class, :Mv, :ErrPos, :d, :ExternalLink)

            r = CALLS.box()
            @test length(r.Name) == 3 && :Px in propertynames(r) && :JDRef in propertynames(r)
            @test all(==(2.461e6), r.JDRef) && length(propertynames(r)) == 22

            r = CALLS.all()
            @test :Phase in propertynames(r) && :SolElong in propertynames(r) && !(:Px in propertynames(r))

            # The planets include their satellites; a planet has a number.
            r = CALLS.planets()
            @test "Mars" in r.Name && "Phobos" in r.Name && r.Num[findfirst(==("Mars"), r.Name)] == 4

            r = CALLS.name()
            @test length(r.Name) == 11 && "2003 SW341" in r.Name

            # Nothing in the field is a table without rows, with the columns of the output.
            r = CALLS.nothing_there()
            @test length(r.Name) == 0 && Tables.istable(r) && !istruncated(r)
            @test propertynames(r) == (:Num, :Name, :RA, :DEC, :Class, :Mv, :ErrPos, :d,
                                       :dRAcosDec, :dDEC, :Dgeo, :Dhelio, :ExternalLink)
            @test r.RA isa Vector{Union{Missing,Float64}} && r.Num isa Vector{Union{Missing,Int}}
        end

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.some()
        end
        @test istruncated(r) && length(r.Name) == 3

        err = thrown(CALLS.badepoch)
        @test err isa InvalidQuery && occursin("time span does not exist", err.message)
        err = thrown(CALLS.badskybotobserver)
        @test err isa InvalidQuery && occursin("observer", err.message)
    end

    @testset "what SkyBoT is asked" begin
        asked(; kw...) = sentto(() -> query(Skybot(), CENTER; kw...), SKYBOT, skybot(2))
        p = asked(radius = 0.5u"°", epoch = DateTime(2027, 1, 1, 6))
        @test p["-ep"] == "2027-01-01T06:00:00" && p["-rd"] == "0.500000000"
        @test p["-ra"] == "10.684790000" && p["-dec"] == "41.269065000"
        @test p["-mime"] == "votable" && p["-output"] == "basic" && p["-observer"] == "500"
        @test p["-objFilter"] == "111" && p["-from"] == "AstroQuery.jl"
        @test !haskey(p, "-filter") && !haskey(p, "MAXREC") && !haskey(p, "-bd")
        p = asked(width = 1u"°", height = 0.5u"°", epoch = 2461000.5, columns = :all)
        @test p["-bd"] == "1.000000000x0.500000000" && !haskey(p, "-rd")
        @test p["-output"] == "all" && p["-ep"] == "2461000.500000"
        @test asked(radius = 1u"°", epoch = Date(2027, 1, 1), columns = "OBS")["-output"] == "obs"
        now = Dates.now(Dates.UTC)
        @test abs(DateTime(asked(radius = 1u"°")["-ep"]) - now) < Second(30)

        # The right ascension is wrapped around, and kept to the right range.
        p = sentto(() -> query(Skybot(), ICRSCoords(deg2rad(359.9999999999), deg2rad(-12.5));
                               radius = 1u"°", epoch = Date(2027, 1, 1)), SKYBOT, skybot(1))
        @test p["-dec"] == "-12.500000000" && 0 <= parse(Float64, p["-ra"]) < 360

        for (bodies, code) in ((:asteroids, "100"), ("planets", "010"), (:comets, "001"),
                               ((:asteroids, :comets), "101"), ([:planets, "Comets"], "011"))
            @test asked(radius = 1u"°", bodies = bodies)["-objFilter"] == code
        end
        @test asked(radius = 1u"°", uncertainty = 0)["-filter"] == "0"
        @test asked(radius = 1u"°", uncertainty = 30)["-filter"] == "30"
        @test asked(radius = 1u"°", uncertainty = (1 / 60)u"°")["-filter"] == "60.0"
        @test asked(radius = 1u"°", observer = 568)["-observer"] == "568"
        @test asked(radius = 1u"°", observer = 7)["-observer"] == "007"
        @test asked(radius = 1u"°", observer = "@sun")["-observer"] == "@sun"
    end

    @testset "what SkyBoT answers" begin
        # One more row than `maxrec` is asked for, to tell whether there are more.
        p = sentto(() -> query(Skybot(), CENTER; radius = 1u"°", maxrec = 2), SKYBOT, skybot(2))
        @test p["MAXREC"] == "3"
        r = replaying(() -> query(Skybot(), CENTER; radius = 1u"°", maxrec = 2); transport = Server(SKYBOT => skybot(2)))
        @test length(r.Name) == 2 && !istruncated(r)
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(
            () -> query(Skybot(), CENTER; radius = 1u"°", maxrec = 2); transport = Server(SKYBOT => skybot(3)))
        @test length(r.Name) == 2 && istruncated(r) && r.Name == ["Body 1", "Body 2"]
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(
            () -> query(Skybot(), CENTER; radius = 1u"°", maxrec = 0); transport = Server(SKYBOT => skybot(1)))
        @test isempty(r.Name) && istruncated(r)

        # The number of a body is a number if it has one.
        r = replaying(() -> query(Skybot(), CENTER; radius = 1u"°"); transport = Server(SKYBOT => skybot(3)))
        @test r.Num isa Vector{Union{Missing,Int}} && isequal(r.Num, [missing, 2, 3])
        @test r.RA == [10.1, 10.2, 10.3] && r.DEC == [41.1, 41.2, 41.3]
        @test !(:_RAJ2000 in propertynames(r))
        bad = replace(skybot(1), "<vot:TD>-</vot:TD>" => "<vot:TD>one</vot:TD>")
        err = thrown(() -> query(Skybot(), CENTER; radius = 1u"°"); transport = Server(SKYBOT => bad))
        @test err isa AstroQuery.TableParseError && occursin("number", err.message)

        # No body in the field is how SkyBoT says it, with the status of an error.
        none = votable(("ERROR", "No solar system object was found in the requested FOV: RA(deg,hms)"), [])
        for level in (:object, :basic, :obs, :all)
            r = replaying(() -> query(Skybot(), CENTER; radius = 1u"°", columns = level);
                          transport = Server(SKYBOT => none))
            @test length(r.Name) == 0 && :ExternalLink in propertynames(r)
            @test length(propertynames(r)) == (9, 13, 15, 22)[findfirst(==(level), (:object, :basic, :obs, :all))]
        end
        refused = votable(("ERROR", "Skybot.conesearch -> Bad request: radius is too large"), [])
        err = thrown(() -> query(Skybot(), CENTER; radius = 1u"°"); transport = Server(SKYBOT => refused))
        @test err isa InvalidQuery && err.message == "radius is too large"
        err = thrown(() -> query(Skybot(), CENTER; radius = 1u"°"); transport = Server())
        @test err isa AstroQuery.RemoteServiceError && err.status == 404
        err = thrown(() -> query(Skybot(), CENTER; radius = 1u"°");
                     transport = Server(SKYBOT => votable(OK, [("Num", "char")], ("1",))))
        @test err isa AstroQuery.TableParseError
    end

    @testset "wrong queries to SkyBoT" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = Server())
        offline(() -> query(Skybot(), CENTER))                                  # no size
        offline(() -> query(Skybot(), ""; radius = 1u"°"))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", columns = :most))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", columns = 3))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", bodies = :stars))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", bodies = ()))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", uncertainty = -1))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", uncertainty = 3u"m"))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", uncertainty = "a lot"))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", observer = "a b"))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", maxrec = -1))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", maxrec = "all"))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", epoch = Inf))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", epoch = ""))
        offline(() -> query(Skybot(), CENTER; radius = 1u"°", epoch = :now))
    end
end

end
