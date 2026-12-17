# Synchronous queries of a TAP service, answered with documents like those of SIMBAD.

using AstroQuery: AstroQuery, VO, VOTable
using DataAPI: DataAPI
using Tables: Tables

# A result of one column, `ra`, with a row for each value, and what follows the data.
function answerxml(values...; after = "")
    rows = join("<TR><TD>$v</TD></TR>" for v in values)
    return votable("""<TABLE><FIELD name="ra" datatype="double" unit="deg" ucd="pos.eq.ra"/>
        <DATA><TABLEDATA>$rows</TABLEDATA></DATA></TABLE>$after""")
end

@testset "TAP queries" begin
    tap = VO.TAPService("https://example.org/sim-tap")
    # Run `f` with a transport that gives the responses in turn, and return the transport.
    function serving(f, responses...; cache = false)
        t = scripted(responses...)
        mktempdir(d -> withconfig(f, transport = t, cachedir = d, cache = cache))
        return t
    end
    sentbody(t, i = 1) = String(copy(t.sent[i].body))

    t = serving((200, [], answerxml(1.5, 2.5))) do
        r = query(tap, "SELECT TOP 2 ra FROM basic")
        @test r isa AstroQuery.Result && !istruncated(r)
        @test r.ra == [1.5, 2.5] && r[:ra] === r.ra && propertynames(r) == (:ra,)
        @test Tables.istable(r) && Tables.getcolumn(Tables.columns(r), :ra) === r.ra
        @test DataAPI.colmetadata(r, :ra, "unit") == "deg" && DataAPI.nrow(r) == 2
        @test VOTable.fields(r)[1].ucd == "pos.eq.ra"
        @test [i.value for i in AstroQuery.messages(r)] == ["OK"]
        @test repr(r) == "Result with 2 rows and 1 column"
        @test occursin("Float64  deg  pos.eq.ra", repr("text/plain", r))
    end
    @test t.sent[1].method == "POST" && string(t.sent[1].url) == "https://example.org/sim-tap/sync"
    @test sentbody(t) == "REQUEST=doQuery&LANG=ADQL&QUERY=SELECT%20TOP%202%20ra%20FROM%20basic"

    # A result that is cut short is returned and flagged, not thrown.
    cut = answerxml(1.5; after = OVERFLOW)
    # On Julia 1.10, the settings of withconfig are lost inside @test_logs, so it goes outside.
    t = @test_logs (:warn, r"cut the result short") serving((200, [], cut)) do
        r = query(tap, "SELECT ra FROM basic"; maxrec = 1)
        @test istruncated(r) && r.ra == [1.5]
        @test repr(r) == "Result with 1 row and 1 column, cut short"
    end
    @test endswith(sentbody(t), "&MAXREC=1")
    @test_throws InvalidQuery query(tap, "SELECT 1"; maxrec = -1)
    @test_throws InvalidQuery query(tap, "SELECT 1"; maxrec = 1.5)

    # Some services say OVERFLOW of an answer with no rows, which nothing was cut from unless
    # no rows were asked for.
    none = answerxml(; after = OVERFLOW)
    serving((200, [], none), (200, [], none)) do
        for maxrec in (nothing, 5)
            r = query(tap, "SELECT ra FROM basic"; maxrec)
            @test !istruncated(r) && isempty(r.ra)
        end
    end
    t = @test_logs (:warn, r"cut the result short") serving((200, [], none)) do
        @test istruncated(query(tap, "SELECT ra FROM basic"; maxrec = 0))
    end

    # A bad query raises an error with the message of the service.
    for code in (400, 200)
        serving((code, [], BADQUERY)) do
            err = thrown(() -> query(tap, "SELECT nosuch FROM basic"))
            @test err isa InvalidQuery && startswith(err.message, "Unknown column \"nosuch\"")
        end
    end
    serving((503, [], "<html>busy</html>")) do
        err = thrown(() -> query(tap, "SELECT 1"))
        @test err isa RemoteServiceError && err.status == 503
    end
    for body in (votable(""), "not XML at all", answerxml("twelve"), "<htmlx/>",
                 votable("<!-- <html> -->"))
        serving((200, [], body)) do
            err = thrown(() -> query(tap, "SELECT 1"))
            @test err isa TableParseError && occursin("example.org/sim-tap/sync", err.message)
        end
    end

    # A web page in place of a table, as sent by a service that is down, is its failure.
    title = "Archive — Temporarily unavailable"
    for (page, said) in (
            "<!doctype html>\n<html lang=\"en\"><head><title>$title</title></head></html>" => title,
            "\ufeff  <!-- proxy -->\n<HTML><TITLE>\n Down &amp;\n\e out </TITLE></HTML>" => "Down & out",
            "<?xml version=\"1.0\"?>\n<!DOCTYPE html>\n<html><body/></html>" => "",
            "<html>maintenance</html>" => "",
            "<html/>" => "",
            UInt8[codeunits("<html><title>Arr"); 0xea; codeunits("t</title></html>")] => "Arrêt")
        serving((200, [], page)) do
            err = thrown(() -> query(tap, "SELECT 1"))
            @test err isa RemoteServiceError && err.status == 200
            @test occursin("example.org/sim-tap/sync", err.url)
            expected = "the service sent a web page, not a table"
            @test err.message == (isempty(said) ? expected : "$expected: $said")
        end
    end

    # The table of the results is taken, also if a description of a service comes first.
    both = replace(answerxml(3.5), "<RESOURCE type=\"results\">" =>
        """<RESOURCE type="meta"><TABLE><FIELD name="other" datatype="int"/></TABLE></RESOURCE>
           <RESOURCE type="results">""")
    serving((200, [], both)) do
        @test query(tap, "SELECT 1").ra == [3.5]
    end

    # Whole answers are cached; errors and answers that stop early are not.
    t = serving((200, [], answerxml(1.5)); cache = true) do
        @test query(tap, "SELECT ra FROM basic").ra == query(tap, "SELECT ra FROM basic").ra
        query(tap, "SELECT ra FROM ident")
    end
    @test length(t.sent) == 2
    for response in ((400, [], BADQUERY), (200, [], BADQUERY),
                     (200, [], first(split(answerxml(1.5), "</TABLE>"))))
        t = serving(response; cache = true) do
            thrown(() -> query(tap, "SELECT 1"))
            thrown(() -> query(tap, "SELECT 1"))
        end
        @test length(t.sent) == 2
    end

    # An upload goes with the query as a VOTable.
    stars = (id = [1, 2], ra = [10.5, 20.5])
    t = serving((200, [], answerxml(10.5))) do
        query(tap, "SELECT ra FROM TAP_UPLOAD.stars"; upload = "stars" => stars)
        query(tap, "SELECT 1"; upload = [:stars => stars, "more" => [(a = 1,)]])
    end
    body = sentbody(t)
    @test startswith(AstroQuery.header(t.sent[1].headers, "content-type"),
                     "multipart/form-data; boundary=")
    @test occursin("name=\"UPLOAD\"\r\n\r\nstars,param:table1\r\n", body)
    @test occursin("name=\"table1\"; filename=\"stars.xml\"\r\nContent-Type: application/x-votable+xml", body)
    sentxml = match(r"<\?xml.*?</VOTABLE>\n"s, body).match
    back = only(VOTable.read(Vector{UInt8}(sentxml)))
    @test back.id == [1, 2] && back.ra == [10.5, 20.5]
    @test occursin("stars,param:table1;more,param:table2", sentbody(t, 2))

    serving((200, [], answerxml(1.5))) do
        for upload in ("my table" => stars, "1st" => stars, "a,b" => stars,
                       ["a" => stars, "A" => stars], "a" => (x = [1u"m"],))
            @test_throws InvalidQuery query(tap, "SELECT 1"; upload)
        end
        @test_throws ArgumentError query(tap, "SELECT 1"; upload = [stars])
    end
end

@testset "tables of a service from TAP_SCHEMA" begin
    tap = VO.TAPService("https://example.org/tap")
    function rowsxml(names, rows)
        fields = join("""<FIELD name="$n" datatype="char" arraysize="*"/>""" for n in names)
        body = join("<TR>" * join("<TD>$c</TD>" for c in row) * "</TR>" for row in rows)
        return votable("<TABLE>$fields<DATA><TABLEDATA>$body</TABLEDATA></DATA></TABLE>")
    end
    tablerows = rowsxml(["table_name", "description"], [["a.b", "Stars"], ["c", ""]])
    columnrows = rowsxml(["column_name", "datatype", "unit", "ucd", "description"],
                         [["ra", "double", "deg", "pos.eq.ra", ""]])
    none = rowsxml(["column_name", "datatype", "unit", "ucd", "description"], [])
    function serving(f, responses...)
        t = scripted(responses...)
        mktempdir(d -> withconfig(f, transport = t, cachedir = d, cache = false))
        return t
    end

    # A service that does not give its tables document, or gives an empty one.
    for first in ((500, [], "out of memory"), (200, [], "<html>too large</html>"),
                  (200, [], "<tableset/>"))
        t = serving(first, (200, [], tablerows)) do
            @test catalogs(tap) == [(name = "a.b", description = "Stars"),
                                    (name = "c", description = "")]
        end
        @test occursin("FROM%20TAP_SCHEMA.tables", String(copy(t.sent[2].body)))
        @test occursin("MAXREC=1000000", String(copy(t.sent[2].body)))
    end

    # A table that the document lists without its columns, or does not list.
    for name in ("ident", "o'neil")
        t = serving((200, [], TABLESET), (200, [], columnrows)) do
            @test columns(tap, name) == [(name = "ra", datatype = "double", unit = "deg",
                                          ucd = "pos.eq.ra", description = "")]
        end
        @test occursin("table_name = " * VO.literal(name),
                       AstroQuery.URIs.unescapeuri(String(copy(t.sent[2].body))))
    end
    serving((200, [], TABLESET), (200, [], none)) do
        err = thrown(() -> columns(tap, "nosuch"))
        @test err isa InvalidQuery && occursin("nosuch", err.message)
    end
end
