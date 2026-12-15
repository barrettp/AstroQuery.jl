# Tests of the NRAO client, which replay recorded answers and so need no network.

module NraoTests
using Test, Tables
using AstroQuery: DataAPI, NraoClient, VO, VOTable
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

const TAP = "https://data-query.nrao.edu/tap/sync"

# The query that NRAO was sent, and its request, for a call that it cannot answer.
function asked(call; transport = Server())
    try
        replaying(call; transport)
    catch err
        err isa AstroQuery.RemoteServiceError || rethrow()
    end
    request = last(transport.asked)
    query = match(r"(?:^|&)QUERY=([^&]*)", sent(request))
    return AstroQuery.URIs.unescapeuri(replace(query[1], '+' => ' ')), request
end

adql(call; kw...) = first(asked(call; kw...))

# What a database says of a query that it cannot answer.
refusal(message) = """<?xml version="1.0" encoding="UTF-8"?>
<VOTABLE xmlns="http://www.ivoa.net/xml/VOTable/v1.2" version="1.2"><RESOURCE type="results">
<INFO name="QUERY_STATUS" value="ERROR">$message</INFO></RESOURCE></VOTABLE>"""

@testset "NRAO" begin
    nrao = Nrao()

    @testset "settings" begin
        @test sprint(show, nrao) == "Nrao(\"https://data-query.nrao.edu/tap\")"
        @test VO.TAPService(nrao).url == "https://data-query.nrao.edu/tap"
        @test Nrao(mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
    end

    @testset "around a place" begin
        # Each of these ended at its maxrec: the Crab nebula has been observed often.
        for label in (:cone, :box, :filtered)
            r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
                CALLS[label](nrao)
            end
            @test istruncated(r) && length(r.obs_id) == 50 && Tables.istable(r)
        end
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.cone(nrao)
        end
        @test propertynames(r) == (:obs_id, :facility_name, :freq_min)
        @test all(==("ALMA"), r.facility_name) && all(>(9e10), r.freq_min)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.filtered(nrao)
        end
        @test all(f -> 9e10 <= f <= 1.1e11, r.freq_min)

        # With no columns named, every one of the table.
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(nrao)
        end
        @test length(propertynames(r)) == 41 && length(r.obs_id) == 2
        @test startswith(r.access_url[1], "https://data.nrao.edu/portal/")

        # An object is looked for within an arcminute.
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.name(nrao)
        end
        @test length(r.target_name) == 5 && all(==("Crab_nebula"), r.target_name)
    end

    @testset "anywhere in the sky, and jobs" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.sky(nrao)
        end
        @test istruncated(r) && length(r.obs_id) == 3 && all(==("2012.1.01099.S"), r.project_code)

        r = replaying(() -> CALLS.job(nrao))
        @test length(r.obs_id) == 3 && !istruncated(r) && propertynames(r) == (:obs_id, :s_ra, :s_dec)

        replaying() do
            listed = CALLS.columns(nrao)
            @test propertynames(listed) == (:column, :unit, :datatype, :description)
            @test length(listed.column) == 41 && listed.column[1] == "dataproduct_type"
            @test "s_ra" in listed.column && "access_url" in listed.column
        end
        for call in (:nocolumn, :nofilter)
            err = thrown(() -> CALLS[call](nrao))
            @test err isa InvalidQuery && occursin("nosuch", err.message)
        end
    end

    @testset "what NRAO is asked" begin
        every(; kw...) = adql(() -> query(nrao; kw...))
        @test every(maxrec = 5) == "SELECT * FROM tap_schema.obscore"
        @test every(columns = ["Obs_Id", :s_ra], maxrec = 5) ==
              "SELECT obs_id, s_ra FROM tap_schema.obscore"
        @test every(filters = ["calib_level" => >(0), "facility_name" => "ALMA"]) ==
              "SELECT * FROM tap_schema.obscore WHERE calib_level > 0 AND facility_name = 'ALMA'"
        @test every(filters = (freq_min = (9e10, 1e11), target_name = "a'b")) ==
              "SELECT * FROM tap_schema.obscore WHERE freq_min BETWEEN 9.0e10 AND 1.0e11 " *
              "AND target_name = 'a''b'"
        @test every(filters = "project_code" => ["a", "b"]) ==
              "SELECT * FROM tap_schema.obscore WHERE project_code IN ('a', 'b')"

        # The position of an observation is that of its centre.
        around = adql(() -> query(nrao, CRAB; radius = 0.01u"°", columns = "obs_id"))
        @test startswith(around, "SELECT obs_id FROM tap_schema.obscore WHERE 1 = CONTAINS(" *
                                 "POINT('ICRS', s_ra, s_dec), CIRCLE('ICRS', 83.63322")
        @test endswith(around, ", 0.01))")
        inside = adql(() -> query(nrao, CRAB; width = 0.01u"°", height = 0.004u"°"))
        @test occursin("CONTAINS(POINT('ICRS', s_ra, s_dec), POLYGON('ICRS', ", inside)
        also = adql(() -> query(nrao, CRAB; radius = 0.01u"°", filters = "calib_level" => 1))
        @test endswith(also, ") AND calib_level = 1")

        listed = adql(() -> columns(nrao))
        @test startswith(listed, "SELECT column_name AS \"column\", unit AS \"unit\", datatype")
        @test endswith(listed, "WHERE table_name = 'tap_schema.obscore' ORDER BY column_index")

        _, request = asked(() -> query(nrao; maxrec = 7))
        @test string(request.url) == TAP && occursin("MAXREC=7", sent(request))
        _, request = asked(() -> submit(nrao, "SELECT TOP 5 obs_id FROM tap_schema.obscore"))
        @test endswith(string(request.url), "/async")
    end

    @testset "a database that gives up" begin
        # The database stops a query that conflicts with its own updates. It is not at fault
        # in the query, which is worth a second try.
        NraoClient.PAUSE[] = 0.0
        gaveup = refusal("PSQLException: ERROR: canceling statement due to conflict with recovery")
        busy = Server(TAP => gaveup)
        err = thrown(() -> query(nrao; maxrec = 1); transport = busy)
        @test err isa AstroQuery.RemoteServiceError && occursin("try again", err.message)
        @test length(busy.asked) == NraoClient.TRIES                    # it was asked again

        # Asked again, the query is answered.
        table = """<?xml version="1.0"?>
        <VOTABLE version="1.2" xmlns="http://www.ivoa.net/xml/VOTable/v1.2"><RESOURCE type="results"><TABLE>
        <FIELD name="obs_id" datatype="char" arraysize="*"/>
        <DATA><TABLEDATA><TR><TD>a</TD></TR></TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""
        calls = Ref(0)
        later = Server(TAP => request -> (calls[] += 1) < 3 ? gaveup : table)
        r = replaying(() -> query(nrao; columns = "obs_id", maxrec = 1); transport = later)
        @test r.obs_id == ["a"] && calls[] == 3

        # Other refusals are of the query.
        wrong = Server(TAP => refusal("PSQLException: ERROR: function distance(spoint) does not exist"))
        @test thrown(() -> query(nrao; maxrec = 1); transport = wrong) isa InvalidQuery
    end

    @testset "wrong queries" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = Server())
        offline(() -> query(nrao))
        offline(() -> query(nrao; columns = "obs_id FROM x", maxrec = 1))
        offline(() -> query(nrao; columns = String[], maxrec = 1))
        offline(() -> query(nrao; filters = "1=1 OR calib_level" => 1, maxrec = 1))
        offline(() -> query(nrao; filters = "calib_level" => Inf, maxrec = 1))
        offline(() -> query(nrao; filters = "calib_level" => Int[], maxrec = 1))
        offline(() -> query(nrao, ""))
        offline(() -> query(nrao, CRAB))                                        # no size
        offline(() -> query(nrao, CRAB; radius = 0.01u"°", columns = "a b"))
        offline(() -> query(nrao; maxrec = -1))
    end
end

end
