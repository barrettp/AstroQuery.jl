# What a service says of itself, in documents like those of SIMBAD and Gaia.

using AstroQuery: VO

const AVAILABILITY = """<?xml version="1.0" encoding="UTF-8"?>
<availability xmlns="http://www.ivoa.net/xml/VOSIAvailability/v1.0">
  <available>true</available><note>TAP service available.</note>
</availability>"""
const CAPABILITIES = """<?xml version="1.0" encoding="UTF-8"?>
<vosi:capabilities xmlns:vosi="http://www.ivoa.net/xml/VOSICapabilities/v1.0"
    xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:tr="urn:tr">
  <capability standardID="ivo://ivoa.net/std/VOSI#availability"/>
  <capability standardID="ivo://ivoa.net/std/TAP" xsi:type="tr:TableAccess">
    <language><name>ADQL</name><version>2.0</version><version>2.1</version></language>
    <outputFormat><mime>text/csv</mime></outputFormat>
    <outputFormat><mime>application/x-votable+xml</mime></outputFormat>
    <uploadMethod ivo-id="ivo://ivoa.net/std/TAPRegExt#upload-inline"/>
    <outputLimit><default unit="row">50000</default><hard unit="row">2000000</hard></outputLimit>
  </capability>
</vosi:capabilities>"""
const TABLESET = """<?xml version="1.0" encoding="UTF-8"?>
<vosi:tableset xmlns:vosi="http://www.ivoa.net/xml/VOSITables/v1.0"
    xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:vod="urn:vod">
  <schema><name>public</name>
    <table><name>basic</name><description>General data</description>
      <column><name>ra</name><description>Right ascension</description><unit>deg</unit>
        <ucd>pos.eq.ra</ucd><dataType xsi:type="vod:TAPType">DOUBLE</dataType></column>
      <column><name>main_id</name><dataType xsi:type="vod:TAPType">VARCHAR</dataType></column>
    </table>
    <table><name>ident</name></table>
  </schema>
</vosi:tableset>"""

@testset "service metadata" begin
    service = VO.TAPService("https://example.org:8080/sim-tap/")
    "Run `f` with a transport that answers `body`, and return the transport."
    function answering(f, body; code = 200)
        t = scripted((code, [], body))
        mktempdir(d -> withconfig(f, transport = t, cachedir = d))
        return t
    end

    @test service.url == "https://example.org:8080/sim-tap" && service.name == "example.org"
    @test repr(service) == "TAPService(\"https://example.org:8080/sim-tap\")"
    @test !isempty(VO.TAPService("http://[::1]/tap").name)
    @test VO.TAPService("https://example.org/tap"; name = "mine").name == "mine"
    @test_throws ArgumentError VO.TAPService("ftp://example.org")
    @test_throws ArgumentError VO.TAPService("https://example.org"; name = "../x")

    t = answering(AVAILABILITY) do
        @test VO.availability(service) == (available = true, note = "TAP service available.")
        VO.availability(service)
    end
    @test length(t.sent) == 2                       # not cached
    @test string(t.sent[1].url) == "https://example.org:8080/sim-tap/availability"

    answering(CAPABILITIES) do
        c = VO.capabilities(service)
        @test c.languages == ["ADQL-2.0", "ADQL-2.1"]
        @test c.formats == ["text/csv", "application/x-votable+xml"]
        @test c.uploads == ["upload-inline"]
        @test c.outputlimit == (default = 50000, hard = 2000000, unit = "row")
        @test c.uploadlimit === nothing
    end

    t = answering(TABLESET) do
        @test listcatalogs(service) == [(name = "basic", description = "General data"),
                                        (name = "ident", description = "")]
        columns = listcolumns(service, "BASIC")
        @test columns[1] == (name = "ra", datatype = "DOUBLE", unit = "deg", ucd = "pos.eq.ra",
                             description = "Right ascension")
        @test [c.name for c in columns] == ["ra", "main_id"]
    end
    @test length(t.sent) == 1                       # cached

    for body in ("<html>maintenance</html>", "<capabilities", AVAILABILITY)
        t = answering(body) do
            @test_throws RemoteServiceError VO.capabilities(service)
            @test_throws RemoteServiceError VO.capabilities(service)
        end
        @test length(t.sent) == 2                   # and not kept
    end
    answering("<capabilities/>") do
        @test_throws RemoteServiceError VO.capabilities(service)
    end
    answering("gone"; code = 404) do
        @test thrown(() -> VO.capabilities(service)).status == 404
    end
end
