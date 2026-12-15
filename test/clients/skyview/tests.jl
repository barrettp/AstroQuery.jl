# Tests of the SkyView client, which replay recorded answers and so need no network.

module SkyViewTests
using Test, Tables
using AstroQuery: DataAPI, SkyViewClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, or else the address without its
# query, and keeps what it was asked. An answer is a text, or a status and a text.
struct Server <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Server(answers::Pair...) = Server(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = string(request.url)
    answer = get(transport.answers, url, get(transport.answers, first(split(url, '?')), nothing))
    status, body = answer === nothing ? (404, "not found") :
                   answer isa Pair ? (first(answer), last(answer)) : (200, answer)
    return AstroQuery.Response(request.url, status, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
end

replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false, retries = 0)

function thrown(call; transport = REPLAY)
    try
        replaying(call; transport)
    catch err
        return err
    end
    return nothing
end

const RUN = "https://skyview.gsfc.nasa.gov/current/cgi/runquery.pl"
const FORM = "https://skyview.gsfc.nasa.gov/current/cgi/query.pl"

# The address that is asked for: the tail of an address, with its query.
tail(url) = replace(url, RUN * "?" => "")

@testset "SkyView" begin
    @testset "settings" begin
        @test sprint(show, SkyView()) == "SkyView()"
        @test SkyView(; mirrors = "https://example.org").mirrors[1] == "https://example.org"
        sky = SkyView(; mirrors = "https://example.org/")
        data = imagelist(sky, CRAB; pixels = 10)
        @test startswith(data.access_url[1], "https://example.org/current/cgi/runquery.pl?")
    end

    @testset "surveys" begin
        r = replaying(CALLS.surveys)
        @test propertynames(r) == (:catalog, :group) && Tables.istable(r)
        @test length(r.catalog) == 226 && length(unique(r.group)) == 23
        @test r.catalog[1:3] == ["Fermi 5", "Fermi 4", "Fermi 3"] && r.group[1] == "Gamma Ray"
        # The names are as the form has them, with its spaces and its marks.
        @test "IRIS  12" in r.catalog && "EGRET <100 MeV" in r.catalog && "DSS2 Red" in r.catalog
        @test "IR: WMAP & COBE" in r.group && "Optical:DSS" in r.group
        @test allunique(r.catalog)

        r = replaying(CALLS.words)
        @test r.catalog == ["2MASS-J", "2MASS-H", "2MASS-K"] && all(==("IR: 2MASS"), r.group)

        r = replaying(CALLS.group)
        @test length(r.catalog) == 11 && all(g -> startswith(g, "Optical") || g == "Other Optical", r.group)
        @test "DSS2 Red" in r.catalog && "SDSSg" in r.catalog

        names(f) = replaying(f).catalog
        @test names(() -> catalogs(SkyView(); words = ["wise", "22"])) == ["WISE 22"]
        @test names(() -> catalogs(SkyView(); words = "GOODS: hst acs b")) == ["GOODS: HST ACS B"]
        @test names(() -> catalogs(SkyView(); words = "ir: wise")) == ["WISE 3.4", "WISE 4.6", "WISE 12", "WISE 22"]
        @test isempty(names(() -> catalogs(SkyView(); words = "no such survey")))
        @test names(() -> catalogs(SkyView(); group = "gamma")) ==
              ["Fermi 5", "Fermi 4", "Fermi 3", "Fermi 2", "Fermi 1", "EGRET (3D)",
               "EGRET <100 MeV", "EGRET >100 MeV", "COMPTEL"]

        for words in ("", ["a", " "], 3, [1])
            @test_throws InvalidQuery replaying(() -> catalogs(SkyView(); words))
        end
        @test_throws InvalidQuery replaying(() -> catalogs(SkyView(); group = 1))
    end

    @testset "the answer of the form" begin
        page(text) = "<html><body>$text</body></html>"
        err = thrown(() -> catalogs(SkyView()); transport = Server(FORM => page("down")))
        @test err isa AstroQuery.RemoteServiceError && occursin("without a list of surveys", err.message)
        err = thrown(() -> catalogs(SkyView()); transport = Server())
        @test err isa AstroQuery.RemoteServiceError
        # A form that lists none, as when its markup changes.
        err = thrown(() -> catalogs(SkyView()); transport = Server(FORM => page("<select NAME='skv_survey'>")))
        @test err isa AstroQuery.RemoteServiceError && occursin("no surveys can be read", err.message)
        one = page("<label for='a'><b>Group &amp; more</b>:</label><br><select multiple NAME='skv_survey' id='a'>" *
                   "<option>X &lt;1</option><option>Y</option></select>")
        r = replaying(() -> catalogs(SkyView()); transport = Server(FORM => one))
        @test r.catalog == ["X <1", "Y"] && r.group == ["Group & more", "Group & more"]
    end

    @testset "addresses of images" begin
        sky = SkyView()
        data = imagelist(sky, CRAB; radius = 0.1u"°", pixels = 20)
        @test propertynames(data) == (:survey, :access_url, :ra, :dec, :width, :height, :pixels)
        @test data.survey == ["DSS"] && data.pixels == [20] && Tables.istable(data)
        @test tail(data.access_url[1]) == "Position=83.63308%2C22.01447&Survey=DSS&Size=0.2%2C0.2&" *
                                          "Pixels=20&Coordinates=J2000&Return=FITS"
        @test data.ra ≈ [83.63308] && data.dec ≈ [22.01447] && data.width == [0.2] && data.height == [0.2]

        data = imagelist(sky, CRAB; width = 0.05u"°", height = 0.025u"°", survey = "2MASS-J")
        @test tail(data.access_url[1]) == "Position=83.63308%2C22.01447&Survey=2MASS-J&Size=0.05%2C0.025&" *
                                          "Pixels=300&Coordinates=J2000&Return=FITS"
        @test data.height == [0.025]

        # No size is a square of 0.2°.
        data = imagelist(sky, CRAB)
        @test occursin("Size=0.2%2C0.2&Pixels=300", data.access_url[1])

        # One for each survey, in the order given, without a survey twice; the names are
        # written as they are, which has spaces in them.
        data = imagelist(sky, CRAB; survey = ["IRIS  12", " DSS2 Red ", "IRIS  12", "WMAP Ka"], pixels = 5)
        @test data.survey == ["IRIS  12", "DSS2 Red", "WMAP Ka"] && length(data.access_url) == 3
        @test occursin("Survey=IRIS%20%2012&", data.access_url[1])
        @test occursin("Survey=DSS2%20Red&", data.access_url[2])
        @test allunique(data.access_url)

        # The area itself.
        area = AstroQuery.region(CRAB; radius = 0.5u"°")
        @test imagelist(sky, area; survey = "DSS").width == [1.0]

        # A name is resolved, and nothing is fetched but its position.
        r = replaying(CALLS.name)
        @test r.survey == ["DSS", "2MASS-J"] && all(≈(202.469575), r.ra) && all(≈(47.19525833), r.dec)
        @test all(==(0.2), r.width)
    end

    @testset "what is refused" begin
        sky = SkyView()
        for survey in ("", "  ", "a,b", "x\ny", String[], [""], [3], 3, nothing)
            @test_throws InvalidQuery imagelist(sky, CRAB; survey)
        end
        for pixels in (0, -1, 10_001, 2.5, "10", nothing)
            @test_throws InvalidQuery imagelist(sky, CRAB; pixels)
        end
        @test imagelist(sky, CRAB; pixels = 10_000).pixels == [10_000]
        @test_throws InvalidQuery imagelist(sky, CRAB; radius = 91u"°")
        @test_throws InvalidQuery imagelist(sky, CRAB; width = 181u"°", height = 1u"°")
        @test_throws InvalidQuery imagelist(sky, CRAB; width = 1u"°")
        @test_throws InvalidQuery imagelist(sky, CRAB; radius = 1)
        @test_throws InvalidQuery imagelist(sky, CRAB; radius = 1u"°", width = 1u"°", height = 1u"°")
        @test_throws InvalidQuery imagelist(sky, "  ")
        # The sizes are checked before the name is resolved.
        @test_throws InvalidQuery imagelist(sky, "M 51"; radius = 1)
        # SkyView holds images, not rows, so a query has nothing to ask.
        @test_throws MethodError query(sky, CRAB; radius = 1u"°")
    end

    @testset "downloads" begin
        run = "https://skyview.gsfc.nasa.gov/current/cgi/runquery.pl"
        sky = SkyView()
        data = imagelist(sky, CRAB; survey = ["DSS", "DSS2 Red", "IRIS  12", "2MASS-J"], pixels = 5)
        files = Server((url => "SIMPLE  = T $i" for (i, url) in enumerate(data.access_url))...)
        mktempdir() do top
            path = replaying(() -> download(sky, data.access_url[1], joinpath(top, "dss.fits")); transport = files)
            @test path == joinpath(top, "dss.fits") && read(path, String) == "SIMPLE  = T 1"

            paths = replaying(() -> download(sky, data, joinpath(top, "images")); transport = files)
            @test basename.(paths) == ["DSS.fits", "DSS2-Red.fits", "IRIS-12.fits", "2MASS-J.fits"]
            @test read(paths[3], String) == "SIMPLE  = T 3" && all(isfile, paths)
            # The request asks for a long wait: an image is made when it is asked for.
            @test all(r -> r.timeout >= 300, files.asked)

            # Nothing is fetched of a table that is refused.
            empty!(files.asked)
            both = AstroQuery.Result(VOTable.Table(
                [VOTable.Field(; name = "x", datatype = "char", arraysize = "*")],
                AbstractVector[["a"]]; name = "x"))
            @test_throws InvalidQuery replaying(() -> download(sky, both, joinpath(top, "x")); transport = files)
            for url in ("file:///etc/hosts", "ftp://x/y", "")
                @test_throws InvalidQuery replaying(() -> download(sky, url, joinpath(top, "u.fits")); transport = files)
            end
            @test isempty(files.asked) && !ispath(joinpath(top, "u.fits"))

            # A web page in place of an image is refused, and no file is left.
            page = Server(run => "<html><title>SkyView error</title><body>No such survey</body></html>")
            err = thrown(() -> download(sky, data.access_url[1], joinpath(top, "p.fits")); transport = page)
            @test err isa AstroQuery.RemoteServiceError && !isfile(joinpath(top, "p.fits"))
            err = thrown(() -> download(sky, data.access_url[1], joinpath(top, "q.fits")); transport = Server())
            @test err isa AstroQuery.RemoteServiceError && !isfile(joinpath(top, "q.fits"))
        end
        # An answer that holds no image: SkyView sends a one-pixel file, as it does for a place
# that a survey does not cover and for a survey that it does not know.
data = imagelist(sky, CRAB; survey = ["DSS", "NoSuchSurvey"], pixels = 5)
image = read(joinpath(@__DIR__, "data", "image.fits"))
nothing = read(joinpath(@__DIR__, "data", "nodata.fits"))
both = Server(data.access_url[1] => String(copy(image)), data.access_url[2] => String(copy(nothing)))
mktempdir() do top
    path = replaying(() -> download(sky, data.access_url[1], joinpath(top, "a.fits")); transport = both)
    @test read(path) == image && length(image) == 17280
    err = thrown(() -> download(sky, data.access_url[2], joinpath(top, "b.fits")); transport = both)
    @test err isa AstroQuery.RemoteServiceError && occursin("no image there", err.message)
    @test !isfile(joinpath(top, "b.fits"))
    # In a folder, the images before it are kept.
    err = thrown(() -> download(sky, data, joinpath(top, "all")); transport = both)
    @test err isa AstroQuery.RemoteServiceError && isfile(joinpath(top, "all", "DSS.fits"))
    @test !isfile(joinpath(top, "all", "NoSuchSurvey.fits"))
end
@test SkyViewClient.nodata(joinpath(@__DIR__, "data", "nodata.fits"))
@test !SkyViewClient.nodata(joinpath(@__DIR__, "data", "image.fits"))

# The names of the files.
        names = SkyViewClient.savedname
        @test names("DSS2 Red") == "DSS2-Red.fits" && names("UVOT V Intensity") == "UVOT-V-Intensity.fits"
        @test names("EGRET <100 MeV") == "EGRET-100-MeV.fits" && names("WMAP Ka") == "WMAP-Ka.fits"
        @test names("../../x") == "x.fits" && names("GOODS: HST ACS B") == "GOODS-HST-ACS-B.fits"
        @test_throws InvalidQuery names("///")
    end
end
end
