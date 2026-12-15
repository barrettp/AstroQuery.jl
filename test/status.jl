# The status of a query, in documents like those of SIMBAD and Gaia.

using AstroQuery: VO

votable(inside; before = """<INFO name="QUERY_STATUS" value="OK"/>""") = """
    <?xml version="1.0" encoding="utf-8"?>
    <VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3">
    <RESOURCE type="results">
    $before
    $inside
    </RESOURCE>
    </VOTABLE>
    """
const DATA = """<TABLE><FIELD name="a" datatype="char" arraysize="*"/>
    <DATA><TABLEDATA><TR><TD>&lt;INFO name="QUERY_STATUS" value="ERROR"/&gt;</TD></TR></TABLEDATA></DATA></TABLE>"""
const OVERFLOW = """<INFO name="QUERY_STATUS" value="OVERFLOW"/>"""
const BADQUERY = votable(""; before = """<INFO name="QUERY_STATUS" value="ERROR">
    Unknown column "nosuch" &amp; 1 &gt; 0 &#33; &#x41;
    </INFO>
    <INFO  name="ERROR_TYPE" value="fatal"/>""")

respond(body) =
    Response(AstroQuery.URI("https://example.org"), 200, [], Vector{UInt8}(body))
status(text) = VO.status(respond(text))

@testset "query status" begin
    @test status(votable(DATA)).state === :ok
    @test status(votable(DATA * OVERFLOW)).state === :overflow
    @test status(votable(DATA; before = "")).state === :none
    err = status(BADQUERY)
    @test err.state === :error
    @test err.message == "Unknown column \"nosuch\" & 1 > 0 ! A"
    @test [i.name for i in err.infos] == ["QUERY_STATUS", "ERROR_TYPE"]

    # An error partway through the data, other ways of writing XML, and what is not there.
    late = votable(DATA * """<INFO name="QUERY_STATUS" value="ERROR">ran out</INFO>""")
    @test status(late).state === :error && status(late).message == "ran out"
    @test status("<v:INFO value='overflow' name='QUERY_STATUS' />").state === :overflow
    @test status("<INFO name=\"QUERY_STATUS\" value=\"ERROR\"><![CDATA[a < b]]></INFO >").message == "a < b"
    @test status("<INFO name=\"QUERY\" value=\"a > 1\"/>").infos == [VO.Info("QUERY", "a > 1", "")]
    @test status("<!-- <INFO name=\"QUERY_STATUS\" value=\"ERROR\"/> -->").state === :none
    @test status("<INFORMATION name=\"QUERY_STATUS\" value=\"ERROR\"/>").state === :none
    @test VO.status(respond(UInt8[0x00, 0x01])).state === :none
    @test status(votable("x"^2_000_000 * OVERFLOW)).state === :overflow
end

@testset "what a response reports" begin
    request = Request("POST", "https://example.org/sync"; form = ["token" => "abcd1234"])
    check(code, body) = VO.checkresponse(request, Response(request.url, code, [], Vector{UInt8}(body)))

    @test check(200, votable(DATA)).state === :ok
    @test check(200, votable(DATA * OVERFLOW)).state === :overflow
    for code in (400, 200)
        err = thrown(() -> check(code, BADQUERY))
        @test err isa InvalidQuery && startswith(err.message, "Unknown column")
    end
    err = thrown(() -> check(503, BADQUERY))
    @test err isa RemoteServiceError && err.status == 503 && startswith(err.message, "Unknown column")
    err = thrown(() -> check(404, "<html>not here</html>"))
    @test err isa RemoteServiceError && err.status == 404 && occursin("not here", err.message)
    # What was sent in secret is not repeated.
    echoed = replace(BADQUERY, "nosuch" => "abcd1234")
    @test !occursin("abcd1234", thrown(() -> check(400, echoed)).message)
end
