# Tests of the NED client, which replay recorded answers and so need no network.

module NedTests
using Test, Tables
using AstroQuery: DataAPI, NedClient, VO, VOTable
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

const LOOKUP = "https://ned.ipac.caltech.edu/srs/ObjectLookup"
const TAP = "https://ned.ipac.caltech.edu/tap/sync"

# What the lookup of NED answers for a name that it knows, and for one that it does not.
found(; name = "Messier 031", ra = 10.68479292, dec = 41.269065) =
    """{"QueryTime": "Tue Dec 15 08:12:41 2026", "Copyright": "(C) 2026 California Institute of Technology", "Version": "2.1", "Supplied": "m31", "NameResolver": "NED-NNS", "Interpreted": {"Name": "MESSIER 031"}, "Preferred": {"Name": "$name", "Position": {"RA": $ra, "Dec": $dec, "UncSemiMajor": 2.222222173e-5, "UncSemiMinor": 2.222222173e-5, "PosAngle": 0.0, "RefCode": "2010ApJS..189...37E"}, "ObjType": {"Value": "G", "RefCode": null}, "Redshift": {"Value": -0.000991, "Uncertainty": 3e-6, "RefCode": "2000UZC...C......0F", "QualityFlag": "SUN "}}, "StatusCode": 100, "ResultCode": 3}"""

const NOTHING = """{"QueryTime": "Tue Dec 15 08:14:44 2026", "Version": "2.1", "Supplied": "zzz nothing", "NameResolver": "NED-NNS", "StatusCode": 100, "ResultCode": 0}"""

# A NED that knows the lookup, and answers nothing else. The requests are kept.
function lookups(answer = found())
    return Server(LOOKUP => answer)
end

# The query that NED was sent, and its request, for a call that it cannot answer.
function asked(call; transport = lookups())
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

@testset "NED" begin
    ned = Ned()

    @testset "settings" begin
        @test sprint(show, ned) == "Ned(\"https://ned.ipac.caltech.edu/tap\")"
        @test VO.TAPService(ned).url == "https://ned.ipac.caltech.edu/tap"
        @test Ned(mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
        @test Ned(lookup = "https://example.org/lookup").lookup[1] == "https://example.org/lookup"
        @test first(ned.lookup) == LOOKUP
    end

    @testset "objects" begin
        replaying() do
            r = CALLS.object(ned)
            @test r.prefname == ["Messier 031"] && r.prefphytype == ["G"]
            @test r.z == [-0.000991]
            @test length(propertynames(r)) == 26 && Tables.istable(r)
            @test !istruncated(r)

            # Another name of the same object finds the same row, and a few columns suffice.
            r = CALLS.alias(ned)
            @test propertynames(r) == (:prefname, :z) && r.prefname == ["Messier 031"]
        end
        err = thrown(() -> CALLS.unknown(ned))
        @test err isa ResolveError && occursin("zzz nothing", err.message)
    end

    @testset "around a place" begin
        replaying() do
            r = CALLS.cone(ned)
            @test length(r.prefname) == 73 && propertynames(r) == (:dist, :prefname, :prefphytype)
            @test issorted(r.dist) && all(<(0.005), r.dist)
            @test r.prefname[1] == "Messier 031" && !istruncated(r)

            r = CALLS.box(ned)
            @test length(r.prefname) == 51 && issorted(r.dist) && all(<(0.0053), r.dist)

            r = CALLS.filtered(ned)
            @test length(r.prefname) == 52 && all(==("Nova"), r.prefphytype)
            @test issorted(r.dist) && all(<(0.02), r.dist)
        end

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(ned)
        end
        @test istruncated(r) && length(r.prefname) == 2 && issorted(r.dist)
    end

    @testset "anywhere in the sky" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.sky(ned)
        end
        @test istruncated(r) && length(r.prefname) == 3 && all(>(7.5), r.z)
        @test propertynames(r) == (:prefname, :z)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.quasars(ned)
        end
        @test length(r.z) == 3 && all(z -> 6.5 <= z <= 7.0, r.z)

        replaying() do
            r = CALLS.job(ned)
            @test length(r.prefname) == 3 && !istruncated(r)

            listed = CALLS.columns(ned)
            @test propertynames(listed) == (:column, :description, :unit, :datatype)
            @test length(listed.column) == 26 && listed.column[1] == "prefname"
            @test "z" in listed.column && "prefphytype" in listed.column
        end
        for call in (:nocolumn, :nofilter)
            err = thrown(() -> CALLS[call](ned))
            @test err isa InvalidQuery && occursin("nosuch", err.message)
        end
    end

    @testset "what NED is asked" begin
        every(; kw...) = adql(() -> query(ned; kw...))
        @test every(maxrec = 5) == "SELECT * FROM NEDTAP.objdir"
        @test every(columns = ["PrefName", :z], maxrec = 5) == "SELECT prefname, z FROM NEDTAP.objdir"
        @test every(filters = ["z" => >(6), "prefphytype" => "QSO"]) ==
              "SELECT * FROM NEDTAP.objdir WHERE z > 6 AND prefphytype = 'QSO'"
        @test every(filters = (z = (6.5, 7), prefname = "a'b")) ==
              "SELECT * FROM NEDTAP.objdir WHERE z BETWEEN 6.5 AND 7 AND prefname = 'a''b'"
        @test every(filters = "prefphytype" => ["QSO", "G"]) ==
              "SELECT * FROM NEDTAP.objdir WHERE prefphytype IN ('QSO', 'G')"

        # The object is looked for near the position that NED gives, under its own name.
        @test adql(() -> query(ned, "m31")) ==
              "SELECT * FROM NEDTAP.objdir WHERE CONTAINS(POINT('ICRS', ra, dec), " *
              "CIRCLE('ICRS', 10.68479292, 41.269065, $(1 / 3600))) = 1 AND prefname = 'Messier 031'"
        @test adql(() -> query(ned, "m31"; columns = "z"),
                   transport = lookups(found(name = "O'Neil 1"))) ==
              "SELECT z FROM NEDTAP.objdir WHERE CONTAINS(POINT('ICRS', ra, dec), " *
              "CIRCLE('ICRS', 10.68479292, 41.269065, $(1 / 3600))) = 1 AND prefname = 'O''Neil 1'"

        around = adql(() -> query(ned, CENTER; radius = 0.01u"°", columns = "prefname"))
        @test startswith(around, "SELECT DISTANCE(POINT('ICRS', ra, dec), POINT('ICRS', 10.68479")
        @test occursin("AS dist, prefname FROM NEDTAP.objdir WHERE 1 = CONTAINS(" *
                       "POINT('ICRS', ra, dec), CIRCLE('ICRS', 10.68479", around)
        @test endswith(around, ", 0.01)) ORDER BY dist")

        inside = adql(() -> query(ned, CENTER; width = 0.01u"°", height = 0.004u"°",
                                  columns = "prefname"))
        @test occursin("CONTAINS(POINT('ICRS', ra, dec), POLYGON('ICRS', ", inside)
        @test endswith(inside, "ORDER BY dist")

        also = adql(() -> query(ned, CENTER; radius = 0.01u"°", filters = "z" => >(1)))
        @test occursin(") AND z > 1 ORDER BY dist", also)

        listed = adql(() -> columns(ned))
        @test startswith(listed, "SELECT column_name AS \"column\", description AS \"description\"")
        @test endswith(listed, "WHERE table_name = 'NEDTAP.objdir' ORDER BY column_index")

        _, request = asked(() -> query(ned; maxrec = 7))
        @test string(request.url) == TAP && occursin("MAXREC=7", sent(request))
        _, request = asked(() -> submit(ned, "SELECT TOP 5 prefname FROM NEDTAP.objdir"))
        @test endswith(string(request.url), "/async")
    end

    @testset "the lookup of names" begin
        transport = lookups()
        asked(() -> query(ned, " M 31&x=1 "); transport)
        request = first(transport.asked)
        @test string(request.url) == "$LOOKUP?name=M%2031%26x%3D1"
        @test request.method == "GET"

        # Numbers in the position may have exponents and signs.
        text = found(ra = 1.5e-3, dec = -5.5e1)
        @test occursin("-55.0", adql(() -> query(ned, "x"); transport = lookups(text)))
        @test occursin("0.0015", adql(() -> query(ned, "x"); transport = lookups(text)))

        # NED does not know the name.
        err = thrown(() -> query(ned, "zzz"); transport = lookups(NOTHING))
        @test err isa ResolveError && occursin("zzz", err.message)

        # What is not the answer of the lookup, such as a page of errors, is not taken for one.
        for page in ("<html><body>Service Unavailable</body></html>", "", "{}")
            err = thrown(() -> query(ned, "zzz"); transport = lookups(page))
            @test err isa AstroQuery.RemoteServiceError
        end
        err = thrown(() -> query(ned, "zzz"); transport = Server())
        @test err isa AstroQuery.RemoteServiceError
    end

    @testset "wrong queries" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = Server())
        offline(() -> query(ned))
        offline(() -> query(ned; columns = "ra FROM x", maxrec = 1))
        offline(() -> query(ned; columns = String[], maxrec = 1))
        offline(() -> query(ned; filters = "1=1 OR z" => 1, maxrec = 1))
        offline(() -> query(ned; filters = "z" => Inf, maxrec = 1))
        offline(() -> query(ned; filters = "z" => Int[], maxrec = 1))
        offline(() -> query(ned, ""))
        offline(() -> query(ned, "a\nb"))
        offline(() -> query(ned, CENTER))
        offline(() -> query(ned, CENTER; radius = 0.01u"°", columns = "a b"))
        offline(() -> query(ned; maxrec = -1))
    end
end

end
