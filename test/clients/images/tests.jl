# Tests of the client of the image search of IRSA, which replay recorded answers and so need
# no network.

module ImagesTests
using Test, Tables, Unitful
using AstroQuery: DataAPI, URIs
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, and keeps what it was asked. An
# answer is a text, or a function of the request. An address that has none is not found.
struct Server <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    status::Int
    asked::Vector{AstroQuery.Request}
end

serve(answers...; status = 200) = Server(Dict{String,Any}(answers...), status, AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = string(request.url)
    answer = get(transport.answers, url, get(transport.answers, first(split(url, '?')), nothing))
    answer === nothing && return AstroQuery.Response(request.url, 404, Pair{String,String}[],
                                                     Vector{UInt8}("not found"))
    body = answer isa Function ? answer(request) : answer
    return AstroQuery.Response(request.url, transport.status,
                               ["content-length" => string(sizeof(body))], Vector{UInt8}(body))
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

const SIA = "https://irsa.ipac.caltech.edu/SIA"

# The answer of the service to a query that gives no rows, and one that it refuses.
answer(status, text = "") = """<?xml version="1.0"?>
<VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results">
<INFO name="QUERY_STATUS" value="$status">$text</INFO>
<TABLE><FIELD name="access_url" datatype="char" arraysize="*"/><DATA><TABLEDATA/></DATA></TABLE>
</RESOURCE></VOTABLE>"""

# The query that the first request of a server holds, as a vector of pairs.
function asked(server)
    text = string(first(server.asked).url)
    query = last(split(text, '?'; limit = 2))
    return [URIs.unescapeuri(replace(first(split(p, '=')), '+' => ' ')) =>
            URIs.unescapeuri(replace(last(split(p, '='; limit = 2)), '+' => ' '))
            for p in split(query, '&')]
end

# The list of collections, with those that the tests name.
const LIST = "https://irsa.ipac.caltech.edu/include/SIA2_collection_info.tsv"
const COLLECTIONS = "SIA2 Collection\tDescription\tDocumentation\n" *
                    "wise_allwise\tA\thttps://x\ntwomass_allsky\tB\thttps://y\n"

# What a call asks of a service that finds nothing.
function sent(call)
    server = serve(SIA => answer("OK"), LIST => COLLECTIONS)
    replaying(call; transport = server)
    return asked(server)
end

@testset "IrsaImages" begin
    images = IrsaImages()

    @testset "construction" begin
        @test images isa AstroQuery.AbstractService
        @test sprint(show, images) == "IrsaImages(\"https://irsa.ipac.caltech.edu/SIA\")"
        @test sprint(show, IrsaImages(mirrors = ["https://example.org/SIA"])) ==
              "IrsaImages(\"https://example.org/SIA\")"
    end

    @testset "collections" begin
        r = replaying(CALLS.collections)
        @test Tables.istable(r) && propertynames(r) == (:collection, :description, :documentation)
        @test length(r.collection) == 121 && allunique(r.collection)
        @test r.collection[1:2] == ["akari_allskymaps", "blast"] && "wise_allwise" in r.collection
        @test r.description[1] == "The AKARI Far-Infrared All-Sky Survey Maps"
        @test r.documentation[1] == "https://irsa.ipac.caltech.edu/data/AKARI/overview.html"

        # The list is at the host of the service, whichever mirror it is.
        server = serve("https://example.org/include/SIA2_collection_info.tsv" =>
                        "SIA2 Collection\tDescription\tDocumentation\na\tA\thttps://x/a\nb\tB\n")
        r = replaying(() -> collections(IrsaImages(mirrors = ["https://example.org/SIA"]));
                      transport = server)
        @test r.collection == ["a", "b"] && r.description == ["A", "B"] && r.documentation == ["https://x/a", ""]
        @test thrown(() -> collections(images);
                     transport = serve("https://irsa.ipac.caltech.edu/include/SIA2_collection_info.tsv" => "<html>oops</html>")) isa
              AstroQuery.RemoteServiceError
    end

    @testset "files" begin
        r = replaying(CALLS.cone)
        @test Tables.istable(r) && length(r.access_url) == 4 && !istruncated(r)
        @test length(propertynames(r)) == 51 && :access_url in propertynames(r)
        @test unique(r.obs_collection) == ["wise_allwise"] && unique(r.facility_name) ==
              ["Wide-field Infrared Survey Explorer"]
        @test r.energy_bandpassname == ["W4", "W3", "W2", "W1"] && unique(r.access_format) == ["image/fits"]
        @test unique(r.dataproduct_subtype) == ["science"] && r.calib_level == [3, 3, 3, 3]
        @test r.em_min == [1.985e-5, 7.95e-6, 4.1e-6, 3.15e-6] && r.t_min[1] == 55297.944432
        @test all(startswith("https://irsa.ipac.caltech.edu/ibe/data/wise/allwise/"), r.access_url)
        @test count(ismissing, r.access_estsize) == 4
        @test DataAPI.colmetadata(r, :em_min, "unit") == "m" && DataAPI.colmetadata(r, :t_min, "unit") == "d"

        # Two collections, and the wavelengths that both have in common.
        r = replaying(CALLS.box)
        @test length(r.access_url) == 2 && r.energy_bandpassname == ["W2", "W1"]

        r = replaying(CALLS.limited)
        @test length(r.access_url) == 3 && istruncated(r)

        r = replaying(CALLS.none)
        @test Tables.istable(r) && length(r.access_url) == 0 && !istruncated(r)
        @test length(propertynames(r)) == 51
    end

    @testset "what is asked" begin
        circle = sent(() -> query(images, NORTH; radius = 0.5u"°"))
        @test circle == ["POS" => "circle 10.0 80.0 0.5"]

        box = sent(() -> query(images, FIELD; width = 0.5u"°", height = 0.25u"°"))
        @test only(box).first == "POS" && startswith(only(box).second, "polygon ")
        corners = parse.(Float64, split(only(box).second)[2:end])
        @test length(corners) == 8
        @test isapprox(collect(extrema(corners[1:2:end])), [164.45, 164.95]; atol = 0.01)
        @test isapprox(collect(extrema(corners[2:2:end])), [-5.925, -5.675]; atol = 0.01)

        r = sent(() -> query(images, NORTH; radius = (5 / 60)u"°", collection = ["wise_allwise", "twomass_allsky"],
                             calibration = [2, 3], band = (1.1u"μm", 1.4u"μm"), exposure = 60u"s",
                             time = (55123.5, 55123.75), instrument = "WISE", facility = ["a", "b"],
                             target = "M 81", format = "image/fits", maxrec = 7))
        @test r == ["POS" => "circle 10.0 80.0 0.08333333333333333", "COLLECTION" => "wise_allwise",
                    "COLLECTION" => "twomass_allsky", "CALIB" => "2", "CALIB" => "3",
                    "BAND" => "1.1e-6 1.4e-6", "EXPTIME" => "60.0", "TIME" => "55123.5 55123.75",
                    "INSTRUMENT" => "WISE", "FACILITY" => "a", "FACILITY" => "b", "TARGET" => "M 81",
                    "FORMAT" => "image/fits", "MAXREC" => "7"]

        # Without a place, the limits only; and a single value for a wavelength.
        r = sent(() -> query(images; collection = "wise_allwise", band = 2.2u"μm", maxrec = 0))
        @test r == ["COLLECTION" => "wise_allwise", "BAND" => "2.2e-6", "MAXREC" => "0"]
    end

    @testset "answers" begin
        # A service that cuts a result short says so.
        table = replaying(() -> query(images; collection = "wise_allwise", maxrec = 3); transport = REPLAY)
        @test istruncated(table)
        # With no rows to give, a collection that does not exist is told from a place without images.
        server = serve(SIA => answer("OK"), "https://irsa.ipac.caltech.edu/include/SIA2_collection_info.tsv" =>
                        "SIA2 Collection\tDescription\tDocumentation\nwise_allwise\tA\thttps://x\n")
        r = replaying(() -> query(images, NORTH; radius = 0.1u"°", collection = "wise_allwise"); transport = server)
        @test length(r.access_url) == 0
        err = thrown(() -> query(images, NORTH; radius = 0.1u"°", collection = ["wise_allwise", "nope", "gone"]);
                     transport = server)
        @test err isa InvalidQuery && occursin("\"nope\", \"gone\"", err.message)
        err = thrown(CALLS.unknown)
        @test err isa InvalidQuery && occursin("no collection \"nope\"", err.message)

        # The service refuses what it cannot read, and the message is its own.
        refusal = answer("ERROR", "UsageFault: BAD_REQUEST: The value of parameter &apos;dec&apos; could not be converted")
        err = thrown(() -> query(images, NORTH; radius = 0.1u"°"); transport = serve(SIA => refusal))
        @test err isa InvalidQuery && err.message == "The value of parameter 'dec' could not be converted"
        err = thrown(() -> query(images, NORTH; radius = 0.1u"°"); transport = serve(SIA => refusal; status = 400))
        @test err isa InvalidQuery
        err = thrown(() -> query(images, NORTH; radius = 0.1u"°"); transport = serve(SIA => "down"; status = 503))
        @test err isa AstroQuery.RemoteServiceError && err.status == 503
        err = thrown(() -> query(images, NORTH; radius = 0.1u"°"); transport = serve(SIA => "<html>oops</html>"))
        @test err isa AstroQuery.RemoteServiceError
        err = thrown(() -> query(images, NORTH; radius = 0.1u"°"); transport = serve(SIA => "no table here"))
        @test err isa AstroQuery.TableParseError || err isa AstroQuery.RemoteServiceError
    end

    @testset "errors" begin
        # Nothing is sent for a query that cannot be right.
        for call in (() -> query(images), () -> query(images; maxrec = 5),
                     () -> query(images, NORTH; radius = 1u"°", collection = ""),
                     () -> query(images, NORTH; radius = 1u"°", collection = 5),
                     () -> query(images, NORTH; radius = 1u"°", collection = ["a", "b\nc"]),
                     () -> query(images, NORTH; radius = 1u"°", calibration = 7),
                     () -> query(images, NORTH; radius = 1u"°", calibration = "2"),
                     () -> query(images, NORTH; radius = 1u"°", calibration = []),
                     () -> query(images, NORTH; radius = 1u"°", band = (5u"s", 6u"s")),
                     () -> query(images, NORTH; radius = 1u"°", band = (2u"μm", 1u"μm")),
                     () -> query(images, NORTH; radius = 1u"°", band = 2e-6),
                     () -> query(images, NORTH; radius = 1u"°", band = (1u"μm", 2u"μm", 3u"μm")),
                     () -> query(images, NORTH; radius = 1u"°", exposure = 5u"m^2"),
                     () -> query(images, NORTH; radius = 1u"°", time = (5, 4)),
                     () -> query(images, NORTH; radius = 1u"°", time = 5u"d"),
                     () -> query(images, NORTH; radius = 1u"°", time = (NaN, 5)),
                     () -> query(images, NORTH; radius = 1u"°", maxrec = -1),
                     () -> query(images, NORTH; radius = 1u"°", maxrec = 1.5),
                     () -> query(images, NORTH; radius = 1u"°", instrument = nothing, target = 5),
                     () -> query(images, "  "))
            server = serve()
            @test thrown(call; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
    end

    @testset "downloads" begin
        files = "https://irsa.ipac.caltech.edu/ibe/data/wise/allwise/"
        server = serve(files * "a.fits" => "one", files * "b%20c.fits" => "two",
                        files * "page.html" => "<html><title>Down</title></html>")
        mktempdir() do top
            path = replaying(() -> download(images, files * "a.fits", joinpath(top, "r.fits"));
                             transport = server)
            @test path == joinpath(top, "r.fits") && read(path, String) == "one"

            paths = replaying(() -> download(images, [files * "a.fits", files * "b%20c.fits",
                                                      files * "a.fits"], joinpath(top, "d"));
                              transport = server)
            @test basename.(paths) == ["a.fits", "b c.fits"] && read(paths[2], String) == "two"

            # The files of a result, which lists some twice.
            found = replaying(CALLS.cone)
            urls = String.(found.access_url)
            empty!(server.asked)
            for urls in ([files * "x/a.fits", files * "y/a.fits"], ["file:///etc/hosts"], ["ftp://x/y"],
                         [files * "..%2Fa.fits"])
                @test thrown(() -> download(images, urls, joinpath(top, "e")); transport = server) isa InvalidQuery
            end
            @test isempty(server.asked) && !ispath(joinpath(top, "e"))
            @test_throws InvalidQuery download(images, replaying(CALLS.collections), top)

            @test_throws AstroQuery.RemoteServiceError replaying(
                () -> download(images, files * "page.html", joinpath(top, "p.fits")); transport = server)
            @test !isfile(joinpath(top, "p.fits"))
        end
    end
end

end # module
