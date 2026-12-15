# Tests of the NASA Exoplanet Archive client, which replay recorded answers and so need no
# network.

module ExoplanetsTests
using Test, Tables
using AstroQuery: DataAPI, ExoplanetsClient, VO, VOTable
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

# The ADQL of a request.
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

const TAP = "https://exoplanetarchive.ipac.caltech.edu/TAP/sync"

# A table of one column of text, as the archive answers.
votable(name, values...) = """<?xml version="1.0" encoding="UTF-8"?>
<VOTABLE version="1.4" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
<FIELD name="$name" datatype="char" arraysize="*"/>
<DATA><TABLEDATA>
$(join(("<TR><TD>$v</TD></TR>" for v in values), "\n"))
</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""

# The queries that an archive that knows the columns `named` is sent by a call, in order.
function asked(call; named = String[], rows = String[])
    transport = Server(TAP => request -> occursin("TAP_SCHEMA.columns", adqlof(request)) ?
                       votable("column_name", named...) : votable("pl_name", rows...))
    replaying(call; transport)
    return adqlof.(transport.asked)
end

adql(call; kw...) = last(asked(call; kw...))

@testset "Exoplanet Archive" begin
    exo = Exoplanets()

    @testset "settings" begin
        @test sprint(show, exo) == "Exoplanets(\"https://exoplanetarchive.ipac.caltech.edu/TAP\")"
        @test VO.TAPService(exo).url == "https://exoplanetarchive.ipac.caltech.edu/TAP"
        @test Exoplanets(mirrors = "https://example.org/TAP").mirrors[1] == "https://example.org/TAP"
    end

    @testset "queries of a place" begin
        r = replaying(() -> CALLS.cone(exo))
        @test propertynames(r) == (:dist, :pl_name, :pl_rade)
        @test length(r.pl_name) == 7 && Tables.istable(r) && !istruncated(r)
        @test all(<(0.05), r.dist) && r.dist == sort(r.dist)
        @test sort(r.pl_name) == ["TRAPPIST-1 $c" for c in "bcdefgh"]
        @test sort(r.pl_rade) == [0.755, 0.788, 0.92, 1.045, 1.097, 1.116, 1.129]

        r = replaying(() -> CALLS.box(exo))
        @test propertynames(r) == (:dist, :pl_name) && length(r.pl_name) == 7

        r = replaying(() -> CALLS.usual(exo))
        @test propertynames(r) == (:dist, :pl_name, :hostname, :ra, :dec, :sy_dist, :sy_vmag,
                                   :discoverymethod, :disc_year, :pl_orbper, :pl_rade,
                                   :pl_bmasse, :pl_eqt, :st_teff, :st_rad, :st_mass)
        @test all(==("TRAPPIST-1"), r.hostname) && all(==("Transit"), r.discoverymethod)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(
            () -> CALLS.all(exo))
        @test length(r.pl_name) == 2 && istruncated(r)
        @test length(propertynames(r)) > 600 && :pl_eqt in propertynames(r)

        r = replaying(() -> CALLS.filtered(exo))
        @test sort(r.pl_name) == ["TRAPPIST-1 c", "TRAPPIST-1 f"]

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(
            () -> CALLS.every(exo))
        @test length(r.pl_name) == 3 && istruncated(r)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(
            () -> CALLS.k2(exo))
        @test propertynames(r) == (:dist, :pl_name) && length(r.pl_name) == 3
    end

    @testset "queries of a name" begin
        r = replaying(() -> CALLS.star(exo))
        @test :dist ∉ propertynames(r) && :pl_name in propertynames(r)
        @test sort(r.pl_name) == ["TRAPPIST-1 $c" for c in "bcdefgh"]
        @test all(==("TRAPPIST-1"), r.hostname) && abs(r.sy_dist[1] - 12.43) < 0.01

        r = replaying(() -> CALLS.planet(exo))
        @test r.pl_name == ["TRAPPIST-1 e"] && r.pl_rade == [0.92] && r.pl_eqt == [249.7]

        # A name that the archive does not have is resolved, and the star is found by its place.
        r = replaying(() -> CALLS.resolved(exo))
        @test propertynames(r) == (:dist, :pl_name, :hostname)
        @test sort(r.pl_name) == ["Proxima Cen b", "Proxima Cen d"] && all(<(1 / 60), r.dist)

        r = replaying(() -> CALLS.nobody(exo))
        @test length(r.pl_name) == 0

        r = replaying(() -> CALLS.sets(exo))
        @test length(r.pl_name) == 5 && sum(r.default_flag) == 1
    end

    @testset "the query that is sent" begin
        text = adql(() -> query(exo, CENTER; radius = 0.05u"°", maxrec = 5))
        @test startswith(text, "SELECT DISTANCE(POINT('ICRS', t.ra, t.dec), POINT('ICRS', " *
                               "346.6223, -5.0434")
        @test occursin(") AS dist, t.pl_name, t.hostname, t.ra, t.dec, t.sy_dist, t.sy_vmag, " *
                       "t.discoverymethod, t.disc_year, t.pl_orbper, t.pl_rade, t.pl_bmasse, " *
                       "t.pl_eqt, t.st_teff, t.st_rad, t.st_mass FROM pscomppars t WHERE " *
                       "1 = CONTAINS(POINT('ICRS', t.ra, t.dec), CIRCLE('ICRS', ", text)
        @test endswith(text, " ORDER BY dist") && !occursin(" AS t", text)

        text = adql(() -> query(exo, CENTER; width = 0.1u"°", height = 0.04u"°", catalog = "PS",
                                columns = [:pl_name, "PL_RADE"],
                                filters = ["default_flag" => 1, "pl_rade" => <(2)]))
        @test occursin("AS dist, t.pl_name, t.pl_rade FROM PS t WHERE 1 = CONTAINS(POINT(", text)
        @test occursin("POLYGON('ICRS', ", text)
        @test endswith(text, "AND default_flag = 1 AND pl_rade < 2 ORDER BY dist")

        text = adql(() -> query(exo, CENTER; radius = 0.05u"°", columns = :all, catalog = "k2pandc"))
        @test occursin("AS dist, t.* FROM k2pandc t WHERE", text)

        # The whole table, with filters or without.
        text = adql(() -> query(exo; columns = "pl_name", filters = ["pl_rade" => (0.5, 1.6),
                                                                  "discoverymethod" => "Transit"]))
        @test text == "SELECT t.pl_name FROM pscomppars t WHERE pl_rade BETWEEN 0.5 AND 1.6 " *
                      "AND discoverymethod = 'Transit'"
        text = adql(() -> query(exo; catalog = "toi", maxrec = 3))
        @test text == "SELECT t.* FROM toi t"

        # A name is looked for in the columns of names that the table has, whatever its case.
        texts = asked(() -> query(exo, "O'Neil 1"; columns = "pl_name"); named = ["pl_name", "hostname"],
                      rows = ["a"])
        @test length(texts) == 2 && occursin("UPPER(table_name) = 'PSCOMPPARS'", texts[1])
        @test texts[2] == "SELECT t.pl_name FROM pscomppars t WHERE (UPPER(t.pl_name) = 'O''NEIL 1' " *
                          "OR UPPER(t.hostname) = 'O''NEIL 1')"
        texts = asked(() -> query(exo, "x"; catalog = "nexolist", columns = "pl_name",
                                  filters = "disc_year" => 2020); named = ["hostname"])
        @test texts[2] == "SELECT t.pl_name FROM nexolist t WHERE (UPPER(t.hostname) = 'X') " *
                          "AND disc_year = 2020"
        # A name that is found is not looked for by place.
        @test length(asked(() -> query(exo, "x"); named = ["hostname"], rows = ["a"])) == 2
    end

    @testset "other tables" begin
        r = replaying(() -> CALLS.candidate(exo))
        @test r.toi == ["700.01"] && r.ra == [97.095717]

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(
            () -> CALLS.koi(exo))
        @test r.koi_disposition == ["CONFIRMED", "CONFIRMED", "CANDIDATE"]

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(
            () -> CALLS.sky(exo))
        @test length(r.pl_name) == 5 && all(<(0.5), r.pl_rade)

        # The tables that the archive cannot search by place say so, and send nothing.
        for call in (CALLS.noname, CALLS.noplace)
            transport = Server(TAP => votable("column_name"))
            err = thrown(() -> call(exo); transport)
            @test err isa InvalidQuery && occursin("filters", err.message)
            @test all(r -> !occursin("CONTAINS", adqlof(r)), transport.asked)
        end
        @test_throws InvalidQuery query(exo, CENTER; radius = 1u"°", catalog = "cumulative")
        @test_throws InvalidQuery query(exo, "x"; catalog = "toi")
    end

    @testset "jobs" begin
        r = replaying(() -> CALLS.job(exo))
        @test r.pl_name == ["Kepler-1711 b", "OGLE-2016-BLG-1266L b", "TOI-7550 b"]
    end

    @testset "tables and columns" begin
        r = replaying(() -> CALLS.catalogs(exo))
        @test propertynames(r) == (:catalog, :title) && length(r.catalog) == 41
        @test "pscomppars" in r.catalog && "toi" in r.catalog && all(!startswith("TAP_SCHEMA"), r.catalog)

        r = replaying(() -> CALLS.words(exo))
        @test r.catalog == ["TD", "transitspec"]

        r = replaying(() -> CALLS.columns(exo))
        @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
        @test length(r.column) == 400 && r.column[1:2] == ["pl_name", "pl_letter"]

        @test length(replaying(() -> CALLS.tcolumns(exo)).column) == 90

        err = thrown(() -> CALLS.nocatalog(exo))
        @test err isa InvalidQuery && occursin("nosuch", err.message)

        @test adql(() -> catalogs(exo; words = "transit spec")) ==
              "SELECT table_name AS \"catalog\", description AS \"title\" FROM TAP_SCHEMA.tables " *
              "WHERE schema_name = 'exo_tap' AND (LOWER(table_name) LIKE '%transit%' OR " *
              "LOWER(description) LIKE '%transit%') AND (LOWER(table_name) LIKE '%spec%' OR " *
              "LOWER(description) LIKE '%spec%') ORDER BY table_name"
        @test_throws InvalidQuery catalogs(exo; words = "100%")
        transport = Server(TAP => votable("column", "x"))
        replaying(() -> columns(exo, "toi"); transport)
        @test endswith(adqlof(only(transport.asked)), "WHERE UPPER(table_name) = 'TOI' ORDER BY column_index")
    end

    @testset "errors" begin
        for (label, text) in ((:notable, "not available for querying"),
                              (:nocolumn, "invalid identifier"))
            err = thrown(() -> getfield(CALLS, label)(exo))
            @test err isa InvalidQuery && occursin(text, err.message)
        end

        # A name goes into a query only as a name of a table or a column.
        for catalog in ("pscomppars; DROP TABLE x", "a b", "", "1x", "x.y")
            @test_throws InvalidQuery query(exo; catalog, maxrec = 1)
            @test_throws InvalidQuery columns(exo, catalog)
        end
        @test_throws InvalidQuery query(exo; catalog = 3, maxrec = 1)
        @test_throws InvalidQuery query(exo; columns = "x; y")
        @test_throws InvalidQuery query(exo; columns = String[])
        @test_throws InvalidQuery query(exo; maxrec = 0)
        @test_throws InvalidQuery query(exo; maxrec = 1.5)
        @test_throws InvalidQuery query(exo, "  ")
        @test_throws InvalidQuery query(exo, CENTER; radius = 1u"°", maxrec = -1)

        # A server that fails, or answers with a page.
        err = thrown(() -> query(exo; maxrec = 1); transport = Server(TAP => "<html><body>Down</body></html>"))
        @test err isa AstroQuery.RemoteServiceError
        err = thrown(() -> query(exo; maxrec = 1); transport = Server())
        @test err isa AstroQuery.RemoteServiceError
    end
end
end
