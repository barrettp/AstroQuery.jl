# Tests of the client of the hips2fits and MocServer services of the CDS, which replay
# recorded answers and so need no network.

module CdsTests
using Test, Tables
using AstroQuery: DataAPI, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives every request the same answer, and keeps what it was asked.
struct Server <: AstroQuery.AbstractTransport
    status::Int
    answer::String
    asked::Vector{AstroQuery.Request}
end

Server(answer = ""; status = 200) = Server(status, answer, AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    return AstroQuery.Response(request.url, transport.status, Pair{String,String}[],
                               Vector{UInt8}(transport.answer))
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

# The address that a call asks, when it is answered with an empty list.
function asked(call)
    transport = Server("[]")
    replaying(call; transport)
    return string(only(transport.asked).url)
end

const SURVEYS = """[
{"ID":"CDS/P/2MASS/J", "obs_title":"2MASS J (1.23um)", "obs_regime":"Infrared",
 "moc_sky_fraction":"1", "hips_pixel_scale":"2.236E-4", "em_min":"1.1E-6", "em_max":"1.4E-6"},
{"ID":"CDS/P/DSS2/red", "obs_title":"DSS2 Red (F+R)", "obs_regime":"Optical",
 "moc_sky_fraction":"0.99", "hips_pixel_scale":"x"},
{"ID":"ov/P/GALEX", "obs_title":["GALEX", "far UV"], "obs_regime":"UV"}]"""

@testset "CDS" begin
    moc, hips = MocServer(), Hips()

    @testset "settings" begin
        @test sprint(show, moc) == "MocServer()" && sprint(show, hips) == "Hips()"
        @test moc.mirrors[1] == "https://alasky.unistra.fr/MocServer/query"
        @test hips.mirrors[1] == "https://alasky.cds.unistra.fr/hips-image-services/hips2fits"
        @test MocServer(mirrors = "https://example.org/q").mirrors[1] == "https://example.org/q"
        @test Hips(registry = "https://example.org/q").registry[1] == "https://example.org/q"
    end

    @testset "sets of data" begin
        r = replaying(CALLS.covers)
        @test Tables.istable(r) && !istruncated(r) && !isempty(r.id) && issorted(r.id)
        @test propertynames(r) == (:id, :title, :type, :regime, :category, :rows)

        r = replaying(CALLS.cubes)
        @test all(==("cube"), r.type)

        r = replaying(CALLS.words)
        @test !isempty(r.id)
        @test all(i -> occursin("hi", lowercase(join(skipmissing((r.id[i], r.title[i], r.category[i])), ' '))),
                  eachindex(r.id))

        r = @test_logs (:warn, r"more sets of data") match_mode = :any replaying(CALLS.cut)
        @test length(r.id) == 3 && istruncated(r)

        r = replaying(CALLS.none)
        @test isempty(r.id) && eltype(r.id) == String && eltype(r.rows) == Int64
    end

    @testset "requests to the MocServer" begin
        url = asked(() -> query(moc, CRAB; radius = 2u"°"))
        @test occursin("RA=83.63308000&DEC=22.01447000&SR=2.00000000&intersect=overlaps", url)
        @test occursin("get=record", url) && occursin("fmt=json", url) && !occursin("expr", url)
        url = asked(() -> query(moc, CRAB; radius = 1u"°", type = "Catalog", intersect = :enclosed))
        @test occursin("intersect=enclosed", url) && occursin("expr=dataproduct_type%3Dcatalog", url)
        url = asked(() -> query(moc; maxrec = 2))
        @test occursin("expr=ID%3D%2A", url) && occursin("MAXREC=3", url)
        @test !occursin("MAXREC", asked(() -> query(moc, CRAB; radius = 1u"°", words = "x", maxrec = 2)))
        url = asked(() -> query(moc; words = "aLLx", type = "image"))
        forms = "%2AaLLx%2A%2C%2Aallx%2A%2C%2AALLX%2A%2C%2AAllx%2A"
        @test occursin("expr=%28ID%3D$forms%7C%7Cobs_title%3D$forms", url)
        @test occursin("%29%20%26%26%20dataproduct_type%3Dimage", url) ||
              occursin("%29+%26%26+dataproduct_type%3Dimage", url)

        for call in (() -> query(moc), () -> query(moc, " "), () -> query(moc; maxrec = 0),
                     () -> query(moc; type = "a b"), () -> query(moc; words = 3),
                     () -> query(moc; words = ["a", ""]),
                     () -> query(moc; words = "a,b"), () -> query(moc; words = "(x)"),
                     () -> query(moc, CRAB; radius = 1u"°", intersect = :touches),
                     () -> query(moc, CRAB; width = 1u"°", height = 1u"°"))
            transport = Server("[]")
            @test thrown(call; transport) isa InvalidQuery && isempty(transport.asked)
        end
    end

    @testset "answers of the MocServer" begin
        rows = """[{"ID":"b", "nb_rows":"7"}, {"ID":"a", "obs_title":["x","y"], "nb_rows":"?"}]"""
        r = replaying(() -> query(moc; type = "catalog"); transport = Server(rows))
        @test r.id == ["a", "b"] && ismissing(r.title[2]) && r.title[1] == "x, y"
        @test ismissing(r.rows[1]) && r.rows[2] == 7

        call = () -> query(moc; type = "catalog")
        err = thrown(call; transport = Server("<html><p>Error: broken</p></html>"; status = 500))
        @test err isa AstroQuery.RemoteServiceError && endswith(sprint(showerror, err), "broken")
        for transport in (Server("<html>form</html>"), Server("{}"), Server("[1]"),
                          Server(""; status = 502))
            @test thrown(call; transport) isa AstroQuery.RemoteServiceError
        end
    end

    @testset "surveys" begin
        transport = Server(SURVEYS)
        r = replaying(() -> catalogs(hips); transport)
        @test r.catalog == ["CDS/P/2MASS/J", "CDS/P/DSS2/red", "ov/P/GALEX"]
        @test propertynames(r) == (:catalog, :title, :regime, :coverage, :pixelscale, :wavemin, :wavemax)
        @test r.coverage[1] == 1.0 && ismissing(r.coverage[3]) && ismissing(r.pixelscale[2])
        @test Dict(f.name => f.unit for f in VOTable.fields(r))["wavemin"] == "m"
        @test occursin("hips_service_url", string(only(transport.asked).url))

        found(; kw...) = replaying(() -> catalogs(hips; kw...); transport = Server(SURVEYS)).catalog
        @test found(words = "2mass") == ["CDS/P/2MASS/J"] && found(words = ["far", "galex"]) == ["ov/P/GALEX"]
        @test found(regime = "optical") == ["CDS/P/DSS2/red"] && isempty(found(words = "nosuch"))
        @test thrown(() -> catalogs(hips; regime = 1); transport = Server(SURVEYS)) isa InvalidQuery
    end

    @testset "addresses of images" begin
        none = Server()
        r = replaying(() -> imagelist(hips, CRAB; radius = 0.1u"°"); transport = none)
        @test r.survey == ["CDS/P/DSS2/red"] && r.columns == [300] && r.rows == [300]
        @test r.width == [0.2] && isempty(none.asked) && r.format == ["fits"]
        @test only(r.access_url) == "https://alasky.cds.unistra.fr/hips-image-services/hips2fits" *
            "?hips=CDS%2FP%2FDSS2%2Fred&ra=83.63308000&dec=22.01447000&fov=0.20000000" *
            "&width=300&height=300&projection=TAN&coordsys=icrs&format=fits"

        r = replaying(() -> imagelist(hips, CRAB; width = 2u"°", height = 1u"°", pixels = 500,
                                      format = "JPG", survey = ["a", "b", "a"]); transport = none)
        @test r.survey == ["a", "b"] && r.columns == [500, 500] && r.rows == [250, 250]
        @test occursin("fov=2.00000000&width=500&height=250", r.access_url[1])
        @test endswith(r.access_url[2], "format=jpg") && r.height == [1.0, 1.0]
        r = replaying(() -> imagelist(hips, CRAB); transport = none)
        @test r.width == [0.2] && r.height == [0.2]
        r = replaying(() -> imagelist(hips, CRAB; width = 360u"°", height = 180u"°",
                                      projection = "ait"); transport = none)
        @test occursin("projection=AIT", only(r.access_url)) && r.rows == [150]

        for call in (() -> imagelist(hips, CRAB; survey = ""), () -> imagelist(hips, CRAB; survey = []),
                     () -> imagelist(hips, CRAB; survey = 1), () -> imagelist(hips, CRAB; pixels = 0),
                     () -> imagelist(hips, CRAB; pixels = 8000), () -> imagelist(hips, CRAB; format = "gif"),
                     () -> imagelist(hips, CRAB; projection = "none"),
                     () -> imagelist(hips, CRAB; radius = 100u"°"))
            @test thrown(call; transport = none) isa InvalidQuery
        end
        @test isempty(none.asked)
    end

    @testset "downloads" begin
        folder = mktempdir()
        images = replaying(() -> imagelist(hips, CRAB; survey = ["CDS/P/DSS2/red", "CDS/P/2MASS/J"]))
        files = Server("data")
        paths = replaying(() -> download(hips, images, folder); transport = files)
        @test basename.(paths) == ["CDS-P-DSS2-red.fits", "CDS-P-2MASS-J.fits"]
        @test all(isfile, paths) && first(files.asked).timeout == 300

        same = replaying(() -> imagelist(hips, CRAB; survey = ["a/b", "a-b"]))
        for data in (same, replaying(CALLS.cut))
            @test thrown(() -> download(hips, data, folder); transport = Server()) isa InvalidQuery
        end
        @test thrown(() -> download(hips, "file:///etc/passwd", "x"); transport = Server()) isa InvalidQuery
    end
end
end
