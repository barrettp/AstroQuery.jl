# Tests of the client of the dust maps of IRSA, which replay recorded answers and so need no
# network.

module DustTests
using Test, Tables
using AstroQuery: DataAPI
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
    return AstroQuery.Response(request.url, transport.status, Pair{String,String}[],
                               Vector{UInt8}(transport.answer(request)))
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

# An answer of the service in small: the statistics of the three maps.
function statistics(stem, values, calibrations = [""])
    cells = ["<$s$c>$v (x)</$s$c>" for c in calibrations,
             (s, v) in zip(("refPixelValue", "meanValue", "std", "minValue", "maxValue"), values)]
    return "<result><desc>$stem</desc><data><image>https://example.org/a.fits</image>" *
           "<table>https://example.org/extinction.tbl</table></data>" *
           "<statistics>$(join(cells))</statistics></result>"
end

answer(results...) = "<?xml version=\"1.0\"?>\n<results status=\"ok\">$(join(results))</results>"

const RED = statistics("E(B-V) Reddening", [1, 2, 3, 4, 5], ["SandF", "SFD"])
const HOT = statistics("100 Micron Emission", [6, 7, 8, 9, 10])
const WARM = statistics("Dust Temperature", [11, 12, 13, 14, 15])
const SMALL = answer(RED, HOT, WARM)

const BANDS = """
\\ a comment
|Filter_name    |LamEff  |A_over_E_B_V_SandF |A_SandF |A_over_E_B_V_SFD |A_SFD |
|char           |float   |float              |float   |float            |float |
 CTIO U          0.3734   4.107               0.329    4.968             0.398
 2MASS Ks        2.16     0.310               0.025    0.382             0.031
"""

# The answer and then the table that it names.
tables(table) = request -> endswith(string(request.url), ".tbl") ? table : SMALL

@testset "Dust" begin
    dust = Dust()

    @testset "settings" begin
        @test sprint(show, dust) == "Dust()"
        @test dust.mirrors[1] == "https://irsa.ipac.caltech.edu/cgi-bin/DUST/nph-dust"
        @test Dust(mirrors = "https://example.org/d").mirrors[1] == "https://example.org/d"
    end

    @testset "values" begin
        r = replaying(CALLS.values)
        @test Tables.istable(r) && !istruncated(r)
        @test propertynames(r) ==
              (:statistic, :reddening, :reddeningsfd, :emission, :temperature)
        @test r.statistic == ["mean", "std", "min", "max", "pixel"]
        @test r.reddening == [0.0689, 0.0001, 0.0686, 0.0691, 0.069]
        @test r.reddeningsfd == [0.0801, 0.0001, 0.0798, 0.0803, 0.0802]
        @test first(r.emission) == 2.7229 && last(r.temperature) == 17.1522
        @test DataAPI.colmetadata(r, :reddening, "unit") == "mag"
        @test DataAPI.colmetadata(r, :emission, "unit") == "MJy/sr"
        @test DataAPI.colmetadata(r, :temperature, "unit") == "K"

        # Each column is read from the statistics of its own map.
        server = Server(SMALL)
        r = replaying(() -> query(Dust(), PLACE); transport = server)
        @test r.reddening == [2, 3, 4, 5, 1] && r.reddeningsfd == [2, 3, 4, 5, 1]
        @test r.emission == [7, 8, 9, 10, 6] && r.temperature == [12, 13, 14, 15, 11]
        @test string(only(server.asked).url) ==
              dust.mirrors[1] * "?locstr=148.888220%2069.065300%20equ%20j2000"
    end

    @testset "extinction" begin
        r = replaying(CALLS.bands)
        @test propertynames(r) ==
              (:filter, :wavelength, :ratio, :extinction, :ratiosfd, :extinctionsfd)
        @test length(r.filter) == 25 && allunique(r.filter)
        @test only(r.extinction[r.filter .== "SDSS g"]) == 0.265
        @test first(r.filter) == "CTIO U" && first(r.wavelength) == 0.3734
        @test first(r.ratio) == 4.107 && first(r.ratiosfd) == 4.968
        @test first(r.extinctionsfd) == 0.398
        @test DataAPI.colmetadata(r, :wavelength, "unit") == "um"

        server = Server(tables(BANDS))
        r = replaying(() -> extinction(Dust(), PLACE); transport = server)
        @test r.filter == ["CTIO U", "2MASS Ks"] && r.extinctionsfd == [0.398, 0.031]
        @test endswith(string(server.asked[1].url), "&regSize=2.0")
        @test string(server.asked[2].url) == "https://example.org/extinction.tbl"
    end

    @testset "cutouts" begin
        r = replaying(CALLS.cutouts)
        @test r.map == ["reddening", "emission", "temperature"]
        @test all(u -> startswith(u, "https://irsa.ipac.caltech.edu") && endswith(u, ".fits"),
                  r.access_url)
        @test allunique(r.access_url)
        @test r.width == fill(3.0, 3) && r.format == fill("fits", 3)
        @test r.ra ≈ fill(148.88822, 3) && r.dec ≈ fill(69.0653, 3)

        asked(call) = (server = Server(SMALL); replaying(call; transport = server);
                       string(only(server.asked).url))
        @test endswith(asked(() -> imagelist(Dust(), PLACE)), "&regSize=5.0000")
        @test endswith(asked(() -> imagelist(Dust(), PLACE; radius = 2u"°")), "&regSize=4.0000")
        @test endswith(asked(() -> imagelist(Dust(), PLACE; width = 0.05u"rad")),
                       "&regSize=2.8648")
    end

    @testset "arguments" begin
        for call in (() -> imagelist(Dust(), PLACE; width = 1u"°"),
                     () -> imagelist(Dust(), PLACE; width = 40u"°"),
                     () -> imagelist(Dust(), PLACE; width = 3u"°", height = 4u"°"),
                     () -> imagelist(Dust(), PLACE; width = 3u"°", radius = 2u"°"),
                     () -> imagelist(Dust(), PLACE; width = 3),
                     () -> query(Dust(), PLACE; radius = 1u"°"))
            server = Server(SMALL)
            @test thrown(call; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
    end

    @testset "answers that are not as they should be" begin
        rejected = "<results status=\"error\"><message> ERROR: no such place </message></results>"
        err = thrown(() -> query(Dust(), PLACE); transport = Server(rejected))
        @test err isa InvalidQuery && occursin("no such place", err.message)

        for body in ("", "<html>down for maintenance</html>", "<results status=\"ok\">",
                     "<!DOCTYPE results [<!ENTITY a \"b\">]><results status=\"ok\"/>",
                     "<results/>", answer(RED, HOT), answer(HOT, WARM),
                     replace(SMALL, "2 (x)" => "much (x)"))
            @test thrown(() -> query(Dust(), PLACE); transport = Server(body)) isa
                  RemoteServiceError
        end
        @test thrown(() -> query(Dust(), PLACE); transport = Server(SMALL; status = 500)) isa
              RemoteServiceError

        # An address that is not one of the web is not passed on.
        local_ = replace(SMALL, "https://example.org/a.fits" => "file:///etc/passwd")
        @test thrown(() -> imagelist(Dust(), PLACE); transport = Server(local_)) isa
              RemoteServiceError

        for table in ("", "no table here", replace(BANDS, "A_SFD " => "B_SFD "),
                      replace(BANDS, "4.107" => "  nan?"))
            @test thrown(() -> extinction(Dust(), PLACE); transport = Server(tables(table))) isa
                  RemoteServiceError
        end
    end

    @testset "cache" begin
        server = Server(tables(BANDS))
        withconfig(transport = server, cachedir = mktempdir(), cache = true, retries = 0) do
            foreach(_ -> query(Dust(), PLACE), 1:2)
            @test length(server.asked) == 1
            # The addresses of an answer do not last, so they are asked for every time.
            foreach(_ -> imagelist(Dust(), PLACE), 1:2)
            @test length(server.asked) == 3
            foreach(_ -> extinction(Dust(), PLACE), 1:2)
            @test length(server.asked) == 7
        end
    end

    @testset "download" begin
        images = replaying(CALLS.cutouts)
        server = Server("SIMPLE  =                    T")
        folder = mktempdir()
        replaying(transport = server) do
            paths = download(dust, images, folder)
            @test basename.(paths) == ["reddening.fits", "emission.fits", "temperature.fits"]
            @test all(isfile, paths)
            @test string.(getfield.(server.asked, :url)) == images.access_url
            path = download(dust, images.access_url[1], joinpath(folder, "one.fits"))
            @test startswith(read(path, String), "SIMPLE")
        end

        many(maps, urls) = (map = maps, access_url = urls)
        for wrong in (many(["../x"], ["https://example.org/a"]),
                      many(["reddening"], ["file:///etc/passwd"]),
                      many(["emission", "emission"], fill("https://example.org/a", 2)))
            table = AstroQuery.Result(AstroQuery.VOTable.Table(
                [AstroQuery.VOTable.Field(; name, datatype = "char", arraysize = "*")
                 for name in ("map", "access_url")], AbstractVector[wrong...]))
            @test thrown(() -> download(dust, table, folder); transport = server) isa
                  InvalidQuery
        end
        @test_throws InvalidQuery download(dust, "ftp://example.org/a", joinpath(folder, "b"))
        other = replaying(CALLS.values)
        @test_throws InvalidQuery download(dust, other, folder)
    end
end
end # module
