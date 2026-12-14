# DataLink, with a service descriptor like that of Gaia and links like those of CADC.

using AstroQuery: AstroQuery, VO, VOTable

const DESCRIPTOR = """
<RESOURCE type="meta" utype="adhoc:service" name="ancillary">
  <DESCRIPTION>Links of a source</DESCRIPTION>
  <PARAM name="standardID" datatype="char" arraysize="*" value="ivo://ivoa.net/std/DataLink#links-1.0"/>
  <PARAM name="accessURL" datatype="char" arraysize="*" value="https://example.org/links"/>
  <PARAM name="contentType" datatype="char" arraysize="*" value="application/x-votable+xml;content=datalink"/>
  <GROUP name="inputParams">
    <PARAM name="ID" datatype="char" arraysize="*" value="" ref="DESIGNATION"/>
  </GROUP>
</RESOURCE>"""
const CUTOUT = """
<RESOURCE type="meta" utype="adhoc:service" ID="cutout">
  <PARAM name="accessURL" datatype="char" arraysize="*" value="https://example.org/soda"/>
  <GROUP name="inputParams">
    <PARAM name="ID" datatype="char" arraysize="*" value="" ref="id"/>
    <PARAM name="BAND" datatype="double" arraysize="2" value="">
      <VALUES><MIN value="1e-7"/><MAX value="2e-6"/></VALUES></PARAM>
    <PARAM name="POL" datatype="char" arraysize="*" value="I">
      <VALUES><OPTION value="I"/><OPTION value="Q"/></VALUES></PARAM>
  </GROUP>
</RESOURCE>"""

sources = """<?xml version="1.0"?><VOTABLE version="1.4">
<RESOURCE type="results"><INFO name="QUERY_STATUS" value="OK"/><TABLE>
<FIELD ID="SOURCE_ID" name="source_id" datatype="long"/>
<FIELD ID="DESIGNATION" name="designation" datatype="char" arraysize="*"/>
<DATA><TABLEDATA><TR><TD>5</TD><TD>Gaia DR3 5</TD></TR><TR><TD>6</TD><TD/></TR></TABLEDATA></DATA>
</TABLE></RESOURCE>$DESCRIPTOR</VOTABLE>"""

const LINKCOLUMNS = ("ID", "access_url", "service_def", "error_message", "semantics")
function linksxml(rows...; after = "")
    fields = join("""<FIELD name="$n" datatype="char" arraysize="*"$(n == "ID" ? " ID=\"id\"" : "")/>"""
                  for n in LINKCOLUMNS)
    body = join("<TR>" * join("<TD>$c</TD>" for c in row) * "</TR>" for row in rows)
    return """<VOTABLE version="1.4"><RESOURCE type="results">
        <TABLE>$fields<DATA><TABLEDATA>$body</TABLEDATA></DATA></TABLE></RESOURCE>$after</VOTABLE>"""
end

@testset "DataLink" begin
    function serving(f, responses...)
        t = scripted(responses...)
        mktempdir(d -> withconfig(f, transport = t, cachedir = d))
        return t
    end
    tap = VO.TAPService("https://example.org/tap")
    links = linksxml(("ivo://a?b", "https://example.org/file.fits", "", "", "#this"),
                     ("ivo://a?b", "", "cutout", "", "#cutout"); after = CUTOUT)

    t = serving((200, [], sources), (200, [], links)) do
        r = query(tap, "SELECT source_id, designation FROM x")
        descriptor = only(VO.descriptors(r))
        @test descriptor.accessurl == "https://example.org/links" && descriptor.name == "ancillary"
        @test descriptor.standardid == "ivo://ivoa.net/std/DataLink#links-1.0"
        @test descriptor.contenttype == "application/x-votable+xml;content=datalink"
        @test descriptor.description == "Links of a source" && descriptor.id == ""
        @test repr(descriptor) == "VO.Descriptor(\"ancillary\", \"https://example.org/links\")"

        # The identifier is taken from the row, from the column that the input refers to.
        asked = VO.request(r, 1)
        @test string(asked.url) == "https://example.org/links?ID=Gaia%20DR3%205"
        @test string(VO.request(r, 2).url) == "https://example.org/links"
        found = VO.links(r, 1)
        @test found.semantics == ["#this", "#cutout"]
    end
    @test string(t.sent[2].url) == "https://example.org/links?ID=Gaia%20DR3%205"

    serving((200, [], links)) do
        found = VO.links("https://example.org/links", "ivo://a?b")
        file = VO.request(found, 1)
        @test file.method == "GET" && string(file.url) == "https://example.org/file.fits"
        @test string(VO.request(found, 1; extra = 2).url) == "https://example.org/file.fits?extra=2"

        cutout = only(VO.descriptors(found))
        @test [p.field.name for p in cutout.inputs] == ["ID", "BAND", "POL"]
        @test cutout.inputs[2].field.minimum == "1e-7" && cutout.inputs[2].field.maximum == "2e-6"
        @test cutout.inputs[3].field.options == ["I", "Q"] && cutout.inputs[1].field.ref == "id"
        @test string(VO.request(found, 2).url) == "https://example.org/soda?ID=ivo%3A%2F%2Fa%3Fb&POL=I"
        given = VO.request(found, 2; BAND = [1.0e-7, 2.0e-7], POL = "Q")
        @test string(given.url) ==
              "https://example.org/soda?ID=ivo%3A%2F%2Fa%3Fb&BAND=1.0e-7%202.0e-7&POL=Q"
        @test string(VO.request(cutout, found, 1; ID = "c").url) == "https://example.org/soda?ID=c&POL=I"
        err = thrown(() -> VO.request(found, 2; CIRCLE = "1 2 3"))
        @test err isa InvalidQuery && occursin("CIRCLE", err.message) && occursin("BAND", err.message)
        @test_throws InvalidQuery VO.request(found, 1; service = "nosuch")
        @test VO.request(found, 1; service = "cutout").url.path == "/soda"
        @test_throws InvalidQuery VO.links(found, 1)     # it describes no DataLink service
    end

    # Which identifiers are asked about, and how.
    t = serving((200, [], links)) do
        VO.links("https://example.org/links?ID=x")
        VO.links("https://example.org/links", "a b")
        VO.links("https://example.org/links", "a", "b")
        VO.links("https://example.org/links", "a", "b")
    end
    @test [r.method for r in t.sent] == ["GET", "GET", "POST", "POST"]      # nothing cached
    @test string(t.sent[1].url) == "https://example.org/links?ID=x"
    @test string(t.sent[2].url) == "https://example.org/links?ID=a%20b"
    @test String(copy(t.sent[3].body)) == "ID=a&ID=b"

    failed = linksxml(("ivo://a?c", "", "", "NotFoundFault: ivo://a?c", "#this"))
    t = @test_logs (:warn, r"could not give some links") serving((200, [], failed)) do
        found = VO.links("https://example.org/links", "ivo://a?c")
        err = thrown(() -> VO.request(found, 1))
        @test err isa InvalidQuery && err.message == "NotFoundFault: ivo://a?c"
    end
    for (response, kind) in (((200, [], BADQUERY), InvalidQuery), ((404, [], "no"), RemoteServiceError),
                             ((200, [], "<html/>"), RemoteServiceError))
        serving(response) do
            @test thrown(() -> VO.links("https://example.org/links", "x")) isa kind
        end
    end
    # Two services, and none that is asked for.
    both = replace(DESCRIPTOR, "ref=\"DESIGNATION\"" => "ref=\"id\"") * CUTOUT
    serving((200, [], linksxml(("a", "", "", "", "x"); after = both))) do
        found = VO.links("https://example.org/links", "a")
        err = thrown(() -> VO.request(found, 1))
        @test err isa InvalidQuery && occursin("\"ancillary\", \"cutout\"", err.message)
        @test string(VO.request(found, 1; service = "ancillary").url) == "https://example.org/links?ID=a"
    end
    missingcolumn = linksxml(("a", "", "cutout", "", "x"); after = replace(CUTOUT, "ref=\"id\"" => "ref=\"gone\""))
    serving((200, [], missingcolumn)) do
        found = VO.links("https://example.org/links", "a")
        @test_throws TableParseError VO.request(found, 1)
    end

    @test [s.name for s in VOTable.resources(Vector{UInt8}(links))] == [""]
    @test only(VOTable.read(Vector{UInt8}(links))).semantics == ["#this", "#cutout"]
end
