# Tests of the IRSA client, which replay recorded answers and so need no network.

module IrsaTests
using Test, Tables
using AstroQuery: DataAPI, IrsaClient, VO, VOTable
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

const TAP = "https://irsa.ipac.caltech.edu/TAP/sync"

# The query that IRSA was sent, and its request, for a call that it cannot answer.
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

# A table that IRSA answers with, of the names and descriptions of two catalogues.
const CATALOGS = """<?xml version="1.0" encoding="utf-8"?>
<VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
<FIELD name="catalog" datatype="char" arraysize="*"/><FIELD name="schema" datatype="char" arraysize="*"/>
<FIELD name="title" datatype="char" arraysize="*"/><FIELD name="rows" datatype="long"/>
<DATA><TABLEDATA>
<TR><TD>one</TD><TD>wise</TD><TD>The first (&lt;a href='https://example.org/doc' target='doc'&gt; Caution &lt;/a&gt;)
  catalogue</TD><TD>12</TD></TR>
<TR><TD>two</TD><TD>wise</TD><TD>The second</TD><TD>3</TD></TR>
</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""

@testset "IRSA" begin
    irsa = Irsa()

    @testset "settings" begin
        @test sprint(show, irsa) == "Irsa(\"https://irsa.ipac.caltech.edu/TAP\")"
        @test VO.TAPService(irsa).url == "https://irsa.ipac.caltech.edu/TAP"
        @test Irsa(mirrors = "https://example.org/TAP").mirrors[1] == "https://example.org/TAP"
    end

    @testset "around a place" begin
        replaying() do
            r = CALLS.cone(irsa)
            @test length(r.designation) == 30 && propertynames(r) == (:dist, :designation, :j_m)
            @test issorted(r.dist) && all(<(18.1), r.dist)   # arcseconds, as IRSA says
            @test Tables.istable(r) && !istruncated(r)
            @test only(f.unit for f in VOTable.fields(r) if f.name == "dist") == "arcsec"

            r = CALLS.box(irsa)
            @test length(r.designation) == 17 && issorted(r.dist) && all(<(15), r.dist)

            r = CALLS.filtered(irsa)
            @test length(r.designation) == 86 && all(m -> 10 <= m <= 12, r.j_m)
            @test issorted(r.dist)

            # The rows around an object are those within ten arcseconds of it.
            r = CALLS.name(irsa)
            @test length(r.designation) == 19 && issorted(r.dist) && all(<=(10), r.dist)
        end

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(irsa)
        end
        @test istruncated(r) && length(r.dist) == 2 && issorted(r.dist)
        @test length(propertynames(r)) == 65 && :j_m in propertynames(r) && r.dist[1] < 1
    end

    @testset "anywhere in the sky" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.sky(irsa)
        end
        @test istruncated(r) && length(r.designation) == 3 && all(<(2), r.j_m)
        @test propertynames(r) == (:designation, :j_m)

        r = replaying(() -> CALLS.job(irsa))
        @test length(r.designation) == 3 && all(<(2), r.j_m) && !istruncated(r)
    end

    @testset "catalogues and columns" begin
        replaying() do
            r = CALLS.words(irsa)
            @test propertynames(r) == (:catalog, :schema, :title, :rows)
            @test r.catalog == ["allwise_p3as_psd"] && r.schema == ["wise"]

            r = CALLS.schema(irsa)
            @test length(r.catalog) == 54 && all(==("2mass"), r.schema)
            @test "fp_psc" in r.catalog && !any(t -> occursin('<', t), r.title)
            @test r.rows isa AbstractVector{<:Integer}

            r = CALLS.columns(irsa)
            @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
            @test length(r.column) == 64 && r.column[1:2] == ["ra", "dec"]
            @test r.unit[1] == "deg" && r.datatype[1] == "double"

            # A name may begin with that of its schema.
            r = CALLS.qualified(irsa)
            @test length(r.column) == 39 && "ra" in r.column
        end
        err = thrown(() -> CALLS.nocatalog(irsa))
        @test err isa InvalidQuery && occursin("nosuch", err.message)

        # The links in the titles are of no use in a table.
        r = replaying(() -> catalogs(irsa); transport = Server(TAP => CATALOGS))
        @test r.title == ["The first (Caution) catalogue", "The second"]
        @test r.rows == [12, 3]
    end

    @testset "what IRSA is asked" begin
        every(; kw...) = adql(() -> query(irsa; catalog = "fp_psc", kw...))
        @test every(maxrec = 5) == "SELECT * FROM fp_psc"
        @test every(columns = ["Designation", :j_m], maxrec = 5) ==
              "SELECT designation, j_m FROM fp_psc"
        @test every(filters = ["j_m" => <(2), "ph_qual" => "AAA"]) ==
              "SELECT * FROM fp_psc WHERE j_m < 2 AND ph_qual = 'AAA'"
        @test every(filters = (j_m = (8, 9.5), designation = "a'b")) ==
              "SELECT * FROM fp_psc WHERE j_m BETWEEN 8 AND 9.5 AND designation = 'a''b'"
        @test every(filters = "cc_flg" => ["000", "0a0"]) ==
              "SELECT * FROM fp_psc WHERE cc_flg IN ('000', '0a0')"
        @test adql(() -> query(irsa; catalog = "cosmos.cosmos_cfht", maxrec = 1)) ==
              "SELECT * FROM cosmos.cosmos_cfht"
        @test adql(() -> query(irsa; catalog = :dr4_MM, maxrec = 1)) == "SELECT * FROM dr4_MM"

        # The distance goes with the columns, and the table has an alias for it.
        around = adql(() -> query(irsa, CENTER; catalog = "fp_psc", radius = 0.01u"°",
                                  columns = "designation"))
        @test startswith(around, "SELECT DISTANCE(POINT('ICRS', t.ra, t.dec), POINT('ICRS', 10.68479")
        @test occursin("AS dist, designation FROM fp_psc AS t WHERE 1 = CONTAINS(" *
                       "POINT('ICRS', t.ra, t.dec), CIRCLE('ICRS', 10.68479", around)
        @test endswith(around, ", 0.01)) ORDER BY dist")

        all = adql(() -> query(irsa, CENTER; catalog = "fp_psc", radius = 0.01u"°"))
        @test occursin("AS dist, t.* FROM fp_psc AS t WHERE", all)

        inside = adql(() -> query(irsa, CENTER; catalog = "fp_psc", width = 0.01u"°",
                                  height = 0.004u"°"))
        @test occursin("CONTAINS(POINT('ICRS', t.ra, t.dec), POLYGON('ICRS', ", inside)
        @test endswith(inside, "ORDER BY dist")

        also = adql(() -> query(irsa, CENTER; catalog = "fp_psc", radius = 0.01u"°",
                                filters = "j_m" => >(1)))
        @test occursin(") AND j_m > 1 ORDER BY dist", also)

        @test adql(() -> catalogs(irsa)) ==
              "SELECT table_name AS \"catalog\", schema_name AS \"schema\", description AS " *
              "\"title\", irsa_nrows AS \"rows\" FROM TAP_SCHEMA.tables ORDER BY schema_name, table_name"
        found = adql(() -> catalogs(irsa; words = "2MASS it's", schema = "2mass"))
        @test occursin("WHERE (LOWER(table_name) LIKE '%2mass%' OR LOWER(description) " *
                       "LIKE '%2mass%') AND (LOWER(table_name) LIKE '%it''s%' OR ", found)
        @test occursin("AND schema_name = '2mass' ORDER BY schema_name, table_name", found)

        listed = adql(() -> columns(irsa, "fp_psc"))
        @test startswith(listed, "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS")
        @test endswith(listed, "WHERE table_name = 'fp_psc' ORDER BY column_index")

        _, request = asked(() -> query(irsa; catalog = "fp_psc", maxrec = 7))
        @test string(request.url) == TAP && occursin("MAXREC=7", sent(request))
        _, request = asked(() -> submit(irsa, "SELECT TOP 5 j_m FROM fp_psc"))
        @test endswith(string(request.url), "/async")
    end

    @testset "wrong queries" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = Server())
        for call in (:notable, :nocolumn, :noposition)
            err = thrown(() -> CALLS[call](irsa))
            @test err isa InvalidQuery
        end
        @test occursin("nosuch", thrown(() -> CALLS.notable(irsa)).message)
        @test occursin("NOSUCH", thrown(() -> CALLS.nocolumn(irsa)).message)

        offline(() -> query(irsa; maxrec = 1))                                  # no catalogue
        offline(() -> query(irsa; catalog = "fp_psc"))                          # all of it
        offline(() -> query(irsa; catalog = "fp_psc", columns = "ra FROM x", maxrec = 1))
        offline(() -> query(irsa; catalog = "fp_psc", columns = String[], maxrec = 1))
        offline(() -> query(irsa; catalog = "fp_psc", filters = "1=1 OR j_m" => 1, maxrec = 1))
        offline(() -> query(irsa; catalog = "fp_psc", filters = "j_m" => Inf, maxrec = 1))
        offline(() -> query(irsa; catalog = "fp_psc", filters = "j_m" => Int[], maxrec = 1))
        offline(() -> query(irsa; catalog = "fp_psc; DROP", maxrec = 1))
        offline(() -> query(irsa; catalog = "a b", maxrec = 1))
        offline(() -> query(irsa; catalog = ".fp", maxrec = 1))
        offline(() -> query(irsa; catalog = "a.b.c", maxrec = 1))
        offline(() -> query(irsa; catalog = 5, maxrec = 1))
        offline(() -> query(irsa, ""; catalog = "fp_psc"))
        offline(() -> query(irsa, CENTER; catalog = "fp_psc"))                  # no size
        offline(() -> query(irsa, CENTER; radius = 0.01u"°"))                   # no catalogue
        offline(() -> query(irsa, CENTER; catalog = "fp_psc", radius = 0.01u"°", columns = "a b"))
        offline(() -> columns(irsa, "fp psc"))
        offline(() -> catalogs(irsa; words = "100%"))
    end
end

end
