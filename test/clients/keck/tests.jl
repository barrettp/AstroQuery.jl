# Tests of the client of the Keck Observatory Archive, which replay recorded answers and so
# need no network.

module KeckTests
using Test, Tables
using AstroQuery: DataAPI, VO
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that answers each request as `answer` says, and keeps what it was asked.
struct Server{F} <: AstroQuery.AbstractTransport
    answer::F
    status::Int
    asked::Vector{AstroQuery.Request}
end

Server(answer; status = 200) = Server(answer, status, AstroQuery.Request[])
Server(answer::String = ""; status = 200) = Server(_ -> answer; status)

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    body = transport.answer(request)
    return AstroQuery.Response(request.url, transport.status,
                               ["content-length" => string(sizeof(body))], Vector{UInt8}(body))
end

# A parameter of what a request asked.
function sent(request, name)
    form = request.body === nothing ? "" : String(copy(request.body))
    m = match(Regex("(?:^|&)$name=([^&]*)"), form)
    return m === nothing ? "" : AstroQuery.URIs.unescapeuri(replace(m[1], '+' => ' '))
end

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

# An answer of the service in small.
answer(rows = String[]; status = "OK") = """<?xml version="1.0"?>
<VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results">
<INFO name="QUERY_STATUS" value="$status"/><TABLE>
<FIELD name="koaid" datatype="char" arraysize="*"/><FIELD name="filehand" datatype="char" arraysize="*"/>
<DATA><TABLEDATA>$(join("<TR><TD>$(basename(r))</TD><TD>$r</TD></TR>" for r in rows))</TABLEDATA></DATA>
</TABLE></RESOURCE></VOTABLE>"""

# The query that the archive would be sent.
function adql(call)
    server = Server(answer())
    replaying(call; transport = server)
    return sent(only(server.asked), "QUERY")
end

# What Sesame answers for M 31.
const SESAME = """<?xml version="1.0" encoding="UTF-8"?>
<Sesame><Target option="SNV"><name>M 31</name><Resolver name="Sc=Simbad">
<jradeg>10.68470833</jradeg><jdedeg>+41.26875</jdedeg><oname>M  31</oname></Resolver></Target></Sesame>"""

const FILE = "/koadata11/NIRC2/20210708/lev0/N2.20210708.47174.fits"
const OTHER = "/HIRES/2026/20260216/lev0/HI.20260216.05828.49.fits"
const FITS = "SIMPLE  =                    T"

@testset "Keck" begin
    keck = Keck()

    @testset "settings" begin
        @test sprint(show, keck) == "Keck(\"https://koa.ipac.caltech.edu/TAP\")"
        @test keck.files[1] == "https://koa.ipac.caltech.edu/cgi-bin/getKOA/nph-getKOA"
        @test Keck(mirrors = "https://example.org/t").mirrors[1] == "https://example.org/t"
        @test Keck(files = "https://example.org/f").files[1] == "https://example.org/f"
        @test VO.TAPService(keck).url == "https://koa.ipac.caltech.edu/TAP"
    end

    @testset "a place" begin
        r = replaying(CALLS.cone)
        @test Tables.istable(r) && istruncated(r)
        @test propertynames(r) ==
              (:dist, :koaid, :instrume, :targname, :koaimtyp, :ra, :dec, :utdatetime,
               :elaptime, :progpi, :progtitl, :semid, :propint, :filehand, :filesize_mb)
        @test length(r.koaid) == 3 && issorted(r.dist) && all(<=(0.1), r.dist)
        @test all(endswith.(r.filehand, r.koaid))

        r = replaying(CALLS.box)
        @test all(==("object"), r.koaimtyp) && all(startswith("1997-11-01"), r.utdatetime)

        r = replaying(CALLS.empty)
        @test isempty(r.koaid) && !istruncated(r)
    end

    @testset "what a place asks" begin
        q = adql(() -> query(Keck(), ORION; radius = 0.1u"°", instrument = :NIRC2))
        @test startswith(q, "SELECT DISTANCE(POINT('ICRS', ra, dec), POINT('ICRS', 83.8")
        @test occursin("FROM koa_nirc2 WHERE 1 = CONTAINS(POINT('ICRS', ra, dec), CIRCLE('ICRS', ", q)
        @test endswith(q, " ORDER BY dist")

        q = adql(() -> query(Keck(), ORION; width = 1u"°", height = 2u"°", instrument = "koa_lws"))
        @test occursin("POLYGON('ICRS', ", q) && occursin("FROM koa_lws", q)
        @test !occursin("filesize_mb", q) && occursin("instrume", q)
        q = adql(() -> query(Keck(), ORION; radius = 1u"°", instrument = "guider"))
        @test !occursin("instrume", q) && occursin("filesize_mb", q)

        q = adql(() -> query(Keck(), ORION; radius = 1u"°", instrument = "esi", columns = :all))
        @test occursin("AS dist, koa_esi.* FROM koa_esi", q)
        q = adql(() -> query(Keck(), ORION; radius = 1u"°", instrument = "esi",
                             columns = ["KOAID", :airmass, "koaid"]))
        @test occursin("AS dist, koaid, airmass FROM", q)

        # An object, whose name is resolved, has a radius of an arcminute.
        server = Server(request -> occursin("Sesame", string(request.url)) || occursin("sesame", string(request.url)) ? SESAME : answer())
        replaying(() -> query(Keck(), "M 31"; instrument = "esi"); transport = server)
        q = sent(server.asked[end], "QUERY")
        @test occursin("CIRCLE('ICRS', 10.68470833, 41.26875, 0.016666666666666666)", q)
    end

    @testset "days and filters" begin
        day(d) = "to_date('$d', 'yyyy-mm-dd')"
        q = adql(() -> query(Keck(); instrument = "hires", dates = Date(2020, 1, 31)))
        @test endswith(q, "FROM koa_hires WHERE utdatetime >= $(day("2020-01-31")) AND " *
                          "utdatetime < $(day("2020-02-01"))")
        q = adql(() -> query(Keck(); instrument = "hires", dates = ("2019-12-31", Date(2020, 1, 2)),
                             filters = ["koaimtyp" => "object", "elaptime" => >(600),
                                        "progpi" => "O'Brien"]))
        @test occursin("utdatetime >= $(day("2019-12-31")) AND utdatetime < $(day("2020-01-03"))", q)
        @test endswith(q, "AND koaimtyp = 'object' AND elaptime > 600 AND progpi = 'O''Brien'")
        q = adql(() -> query(Keck(); instrument = "hires", maxrec = 2, columns = "koaid"))
        @test q == "SELECT koaid FROM koa_hires"

        r = replaying(CALLS.dated)
        @test propertynames(r) == (:koaid, :targname) && length(r.koaid) == 2
        @test all(startswith("N1.20041222"), r.koaid)
    end

    @testset "columns" begin
        r = replaying(CALLS.columns)
        @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
        @test length(r.column) == 28 && "filehand" in r.column
    end

    @testset "arguments" begin
        place(; kw...) = () -> query(Keck(), ORION; radius = 1u"°", kw...)
        for call in (place(), place(instrument = "nirc3"), place(instrument = "reduced_data"),
                     place(instrument = 2),
                     place(instrument = "esi", columns = String[]),
                     place(instrument = "esi", columns = "a b"),
                     place(instrument = "esi", filters = "x; y" => 1),
                     place(instrument = "esi", dates = "2020"),
                     place(instrument = "esi", dates = "2020-02-30"),
                     place(instrument = "esi", dates = ("2020-01-02", "2020-01-01")),
                     place(instrument = "esi", dates = ["2020-01-02"]),
                     place(instrument = "esi", dates = 2020),
                     () -> query(Keck(); instrument = "esi"),
                     () -> query(Keck(); maxrec = 1),
                     () -> columns(Keck(), "nothing"),
                     () -> query(Keck(), ""; instrument = "esi"))
            server = Server(answer())
            @test thrown(call; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
    end

    @testset "download" begin
        server = Server(FITS)
        folder = mktempdir()
        replaying(transport = server) do
            path = download(keck, FILE, joinpath(folder, "a.fits"))
            @test read(path, String) == FITS
            @test string(only(server.asked).url) == keck.files[1] *
                  "?filehand=%2Fkoadata11%2FNIRC2%2F20210708%2Flev0%2FN2.20210708.47174.fits"
            # A file that is there is kept.
            download(keck, FILE, path)
            @test length(server.asked) == 1
            download(keck, FILE, path; overwrite = true)
            @test length(server.asked) == 2

            paths = download(keck, [FILE, OTHER, FILE], folder)
            @test basename.(paths) == basename.([FILE, OTHER]) && all(isfile, paths)
        end

        found = replaying(() -> query(Keck(); instrument = "nirc2", maxrec = 9);
                          transport = Server(answer([FILE, OTHER])))
        replaying(transport = server) do
            @test basename.(download(keck, found, mktempdir())) == basename.([FILE, OTHER])
        end

        @test_throws InvalidQuery download(keck, "koadata/x.fits", joinpath(folder, "b"))
        @test_throws InvalidQuery download(keck, "/koadata/../x.fits", joinpath(folder, "b"))
        @test_throws InvalidQuery download(keck, "https://example.org/x.fits", joinpath(folder, "b"))
        @test_throws InvalidQuery download(keck, ["/a/x.fits", "/b/x.fits"], folder)
        @test_throws InvalidQuery download(keck, replaying(CALLS.dated), folder)
    end

    @testset "no file" begin
        note = "{\"status\":\"error\", \"msg\":\"Cannot determine instrument\"}"
        folder = mktempdir()
        path = joinpath(folder, "a.fits")
        err = thrown(() -> download(keck, FILE, path); transport = Server(note))
        @test err isa RemoteServiceError && occursin("Cannot determine instrument", err.message)
        @test isempty(readdir(folder))

        # A file that was there stays.
        write(path, FITS)
        err = thrown(() -> download(keck, FILE, path; overwrite = true); transport = Server(note))
        @test err isa RemoteServiceError
        @test read(path, String) == FITS && readdir(folder) == ["a.fits"]

        # The service writes a web page where it has no file.
        page = "<html><body><p align=\"center\"><b>Error:</b> Cannot determine instrument</p></body></html>"
        err = thrown(() -> download(keck, FILE, joinpath(folder, "c")); transport = Server(page))
        @test err isa RemoteServiceError && endswith(err.message, "no file: Cannot determine instrument")
        down = "<html><title>down for maintenance</title></html>"
        err = thrown(() -> download(keck, FILE, joinpath(folder, "c")); transport = Server(down))
        @test err isa RemoteServiceError && readdir(folder) == ["a.fits"]
    end
end
end # module
