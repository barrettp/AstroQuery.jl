# Tests of the client of the archive of Las Cumbres Observatory, which replay recorded answers
# and so need no network.

module LcoTests
using Test, Tables, Dates
using AstroQuery: DataAPI, URIs
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that answers each request as `answer` says, and keeps what it was asked.
struct Server{F} <: AstroQuery.AbstractTransport
    answer::F
    status::Int
    asked::Vector{AstroQuery.Request}
end

Server(answer; status = 200) = Server(answer, status, AstroQuery.Request[])
Server(answer::String; status = 200) = Server(_ -> answer; status)

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    body = transport.answer(request)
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

# What a request asked, as a dictionary.
function params(request)
    text = string(request.url)
    query = last(split(text, '?'; limit = 2))
    return Dict(URIs.unescapeuri(first(split(p, '='))) => URIs.unescapeuri(last(split(p, '=';
                limit = 2))) for p in split(query, '&'))
end

# A frame as the archive says it, with the parts that a test changes.
frame(id = 1; date = "2026-12-17T04:00:07.692000Z", area = nothing, extra = "") =
    "{\"id\": $id, \"basename\": \"ogg0m455-sq30-$id-f00\", \"observation_date\": \"$date\", " *
    "\"observation_day\": \"2026-12-16\", \"proposal_id\": \"calibrate\", \"instrument_id\": \"sq30\", " *
    "\"target_name\": \"Flat\", \"reduction_level\": 0, \"site_id\": \"ogg\", \"telescope_id\": \"0m4b\", " *
    "\"exposure_time\": 1.5, \"primary_optical_element\": \"V\", \"public_date\": \"2026-12-17T04:00:07.692000Z\", " *
    "\"configuration_type\": \"SKYFLAT\", \"observation_id\": 7, \"request_id\": 8, " *
    "\"filename\": \"ogg0m455-sq30-$id-f00.fits.fz\", \"url\": \"https://files.example.org/$id.fits.fz?sig=1\", " *
    "\"area\": $(area === nothing ? "null" : area)$extra}"

page(frames; count = 1, estimated = false, next = nothing) =
    "{\"count\": $count, \"next\": $(next === nothing ? "null" : "\"$next\""), \"previous\": null, " *
    "\"results\": [$(join(frames, ", "))], \"count_estimated\": $estimated}"

# A server of `total` frames, in pages as the archive makes them.
function listing(total; estimated = false, next = true)
    return Server() do request
        p = params(request)
        first = parse(Int, p["offset"]) + 1
        last = min(total, first + parse(Int, p["limit"]) - 1)
        more = last < total && next ? "https://archive-api.lco.global/frames/?offset=$last" : nothing
        return page([frame(i) for i in first:last]; count = total, estimated, next = more)
    end
end

@testset "Lco" begin
    lco = Lco()

    @testset "settings" begin
        @test sprint(show, lco) == "Lco(\"https://archive-api.lco.global\")"
        @test Lco(mirrors = "https://example.org/a").mirrors[1] == "https://example.org/a"
    end

    @testset "a circle" begin
        r = @test_logs (:warn, r"cut short") replaying(CALLS.cone)
        @test Tables.istable(r) && istruncated(r)
        @test propertynames(r) == (:id, :basename, :time, :mjd, :ra, :dec, :target, :instrument,
                                   :site, :telescope, :filter, :type, :exposure, :level, :proposal,
                                   :public, :observation, :request, :filename, :url)
        @test length(r.id) == 3 && r.level == fill(91, 3) && all(r.mjd .> 50000)
        @test all(endswith(".fits.fz"), r.filename) && all(startswith("https://"), r.url)
        @test all(u -> occursin("?versionId=SIGNED", u), r.url)
        @test all(t -> occursin(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}$", t), r.time)
        @test all(abs.(r.ra .- 83.82) .< 1) && all(abs.(r.dec .- (-5.39)) .< 1)
        @test DataAPI.colmetadata(r, :ra, "unit") == "deg"
        @test DataAPI.colmetadata(r, :exposure, "unit") == "s"

        server = Server(page([frame(1)]))
        replaying(() -> query(lco, ORION; radius = 0.2u"°", level = 91, calibrations = false);
                  transport = server)
        p = params(only(server.asked))
        @test p["reduction_level"] == "91" && p["exclude_calibrations"] == "true"
        @test p["limit"] == "100" && p["offset"] == "0" && !haskey(p, "covers")
        corners = [parse.(Float64, split(c)) for c in split(p["intersects"][10:end-2], ", ")]
        @test length(corners) == 33 && corners[1] == corners[end]
        @test all(c -> isapprox(hypot((c[1] - 83.82) * cosd(c[2]), c[2] + 5.39), 0.2; atol = 0.002),
                  corners[1:end-1])
        @test startswith(string(only(server.asked).url), "https://archive-api.lco.global/frames/?")
    end

    @testset "a rectangle" begin
        r = @test_logs (:warn, r"cut short") replaying(CALLS.box)
        @test length(r.id) == 3 && all(==("ogg"), r.site)

        server = Server(page([frame(1)]))
        replaying(() -> query(lco, ANDROMEDA; width = 0.4u"°", height = 0.2u"°"); transport = server)
        p = params(only(server.asked))
        @test !haskey(p, "reduction_level") && !haskey(p, "exclude_calibrations")
        corners = [parse.(Float64, split(c)) for c in split(p["intersects"][10:end-2], ", ")]
        @test length(corners) == 5 && corners[1] == corners[end]
        @test all(isapprox.(extrema(c[2] for c in corners), (41.17, 41.37); atol = 0.01))
        @test all(c -> abs(c[1] - 10.68) < 0.3, corners)
        # East is to larger right ascensions.
        @test corners[1][1] > 10.68 && corners[2][1] < 10.68
    end

    @testset "an object" begin
        sesame = """<?xml version="1.0" encoding="UTF-8"?>
        <Sesame><Target option="SNV"><name>M 31</name><Resolver name="Sc=Simbad">
        <jradeg>10.68470833</jradeg><jdedeg>+41.26875</jdedeg><oname>M  31</oname></Resolver></Target></Sesame>"""
        server = Server(request -> occursin("sesame", string(request.url)) || occursin("cds", string(request.url)) ||
                        !occursin("archive-api", string(request.url)) ? sesame : page([frame(1)]))
        r = replaying(() -> query(lco, "M 31"; instrument = "sq30"); transport = server)
        @test length(r.id) == 1
        asked = last(server.asked)
        @test params(asked)["covers"] == "POINT(10.684708 41.26875)"
        @test params(asked)["instrument_id"] == "sq30" && !haskey(params(asked), "intersects")
    end

    @testset "no place" begin
        r = replaying(CALLS.dated)
        @test length(r.id) == 3 && all(==("en06"), r.instrument) && all(==("ogg"), r.site)

        server = Server(page([frame(1)]))
        replaying(transport = server) do
            query(lco; start = Date(2026, 12, 1), stop = DateTime(2026, 12, 2, 6, 30), instrument = "sq30",
                  site = :ogg, telescope = "0m4b", proposal = "calibrate", target = "Flat",
                  filter = "V", type = "SKYFLAT", level = 0, oldest = true, maxrec = 5)
        end
        p = params(only(server.asked))
        @test p["start"] == "2026-12-01" && p["end"] == "2026-12-02T06:30:00.000Z"
        @test p["instrument_id"] == "sq30" && p["site_id"] == "ogg" && p["telescope_id"] == "0m4b"
        @test p["proposal_id"] == "calibrate" && p["target_name"] == "Flat"
        @test p["primary_optical_element"] == "V" && p["configuration_type"] == "SKYFLAT"
        @test p["reduction_level"] == "0" && p["ordering"] == "observation_date"
        @test !haskey(p, "covers") && !haskey(p, "intersects")

        replaying(transport = server) do
            query(lco; start = "2026-12-01T06:30:00Z", maxrec = 1)
        end
        @test params(last(server.asked))["start"] == "2026-12-01T06:30:00Z"

        r = replaying(CALLS.empty)
        @test isempty(r.id) && !istruncated(r)
        @test propertynames(r)[1] == :id && r.ra isa AbstractVector
    end

    @testset "paging" begin
        pages(total, maxrec; kw...) = begin
            server = listing(total; kw...)
            r = replaying(() -> query(lco; site = "ogg", maxrec); transport = server)
            return r, [parse(Int, params(q)["offset"]) for q in server.asked]
        end
        r, offsets = pages(250, 1000)
        @test length(r.id) == 250 && r.id == 1:250 && offsets == [0, 100, 200] && !istruncated(r)
        r, offsets = pages(200, 1000)
        @test length(r.id) == 200 && offsets == [0, 100, 200] && !istruncated(r)
        r, offsets = @test_logs (:warn, r"cut short") pages(250, 120)
        @test length(r.id) == 120 && offsets == [0, 100] && istruncated(r)
        r, offsets = @test_logs (:warn, r"cut short") pages(250, 100)
        @test length(r.id) == 100 && offsets == [0] && istruncated(r)
        r, offsets = pages(100, 100; next = false)
        @test length(r.id) == 100 && offsets == [0] && !istruncated(r)
        # With a guess for a count and no link to a next page, a full page may have more.
        r, offsets = @test_logs (:warn, r"cut short") pages(300, 100; estimated = true, next = false)
        @test length(r.id) == 100 && istruncated(r)
        r, offsets = pages(130, 1000; estimated = true, next = false)
        @test length(r.id) == 130 && offsets == [0, 100] && !istruncated(r)
        r, offsets = pages(0, 10)
        @test isempty(r.id) && offsets == [0]
        r, offsets = pages(5, 5)
        @test length(r.id) == 5 && !istruncated(r)
        # The default is a thousand.
        r, offsets = @test_logs (:warn, r"cut short") pages(2500, nothing)
        @test length(r.id) == 1000 && length(offsets) == 10 && istruncated(r)
    end

    @testset "frames" begin
        ring(lon, lat, d = 0.5) = "{\"type\": \"Polygon\", \"coordinates\": [[[$(lon - d), $(lat - d)], " *
            "[$(lon + d), $(lat - d)], [$(lon + d), $(lat + d)], [$(lon - d), $(lat + d)], [$(lon - d), $(lat - d)]]]}"
        server = Server(page([
            frame(1; date = "2000-01-01T12:00:00Z", area = ring(10, 20)),
            frame(2; area = ring(0, 10, 0.1)),
            frame(3; area = ring(-170, 0)),
            frame(4),
            frame(5; date = "2026-12-17T04:00:07.5Z", area = "{\"type\": \"Polygon\", \"coordinates\": []}"),
            frame(6; date = "2026-12-17T04:00:07Z")]))
        r = replaying(() -> query(lco; site = "ogg"); transport = server)
        @test r.time[1] == "2000-01-01T12:00:00.000" && r.mjd[1] == 51544.5
        @test r.time[5] == "2026-12-17T04:00:07.500" && r.time[6] == "2026-12-17T04:00:07.000"
        @test isapprox(r.ra[1], 10; atol = 0.01) && isapprox(r.dec[1], 20; atol = 0.01)
        # A footprint across the right ascension of 0 has its middle there.
        @test min(r.ra[2], 360 - r.ra[2]) < 0.01 && isapprox(r.dec[2], 10; atol = 0.01)
        @test isapprox(r.ra[3], 190; atol = 0.01)
        @test all(ismissing, r.ra[4:5]) && all(ismissing, r.dec[4:5])
        @test r.public[1] == "2026-12-17" && r.level == fill(0, 6)
        @test r.id == 1:6 && r.observation == fill(7, 6) && r.request == fill(8, 6)

        # What the archive does not say is missing.
        bare = Server("{\"count\": 1, \"results\": [{\"id\": 4, \"basename\": \"a\"}]}")
        r = replaying(() -> query(lco; site = "ogg"); transport = bare)
        @test r.id == [4] && ismissing(only(r.time)) && ismissing(only(r.mjd)) && ismissing(only(r.target))
        @test ismissing(only(r.level)) && ismissing(only(r.observation)) && ismissing(only(r.url))
    end

    @testset "bad keywords" begin
        for call in (() -> query(lco), () -> query(lco; calibrations = false),
                     () -> query(lco; start = "yesterday"), () -> query(lco; start = 3),
                     () -> query(lco; stop = "2026-13"), () -> query(lco; instrument = ""),
                     () -> query(lco; site = "a\nb"), () -> query(lco; telescope = 3),
                     () -> query(lco; level = -1), () -> query(lco; level = "91"),
                     () -> query(lco; level = 91.0), () -> query(lco; site = "ogg", calibrations = 1),
                     () -> query(lco; site = "ogg", oldest = "yes"),
                     () -> query(lco; site = "ogg", maxrec = 0),
                     () -> query(lco; site = "ogg", maxrec = 10_001),
                     () -> query(lco; site = "ogg", maxrec = 1.5),
                     () -> query(lco, ""), () -> query(lco, "  "),
                     () -> query(lco, ORION)
                     )
            server = Server(page([frame(1)]))
            @test thrown(call; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
    end

    @testset "bad regions" begin
        for area in (() -> query(lco, parsecoords("10 89.5"); radius = 1u"°"),
                     () -> query(lco, parsecoords("180 0"); radius = 1u"°"),
                     () -> query(lco, parsecoords("10 -89.9"); width = 1u"°", height = 1u"°"),
                     () -> query(lco, ORION; width = 190u"°", height = 1u"°"))
            server = Server(page([frame(1)]))
            @test thrown(area; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
        # A circle near the right ascension of 0 is one shape.
        server = Server(page([frame(1)]))
        replaying(() -> query(lco, parsecoords("359.9 10"); radius = 0.3u"°"); transport = server)
        corners = [parse.(Float64, split(c)) for c in
                   split(params(only(server.asked))["intersects"][10:end-2], ", ")]
        @test all(c -> abs(c[1]) < 1, corners)
    end

    @testset "refusals" begin
        said = "[\"Error with covers query: Point must be specified with exact format 'POINT(RA DEC)'\"]"
        err = thrown(() -> query(lco; site = "ogg"); transport = Server(said; status = 400))
        @test err isa InvalidQuery && occursin("exact format 'POINT(RA DEC)'", err.message)
        err = thrown(() -> query(lco; site = "ogg"); transport = Server("{\"start\": [\"Enter a valid date/time.\"]}"; status = 400))
        @test err isa InvalidQuery && occursin("start: Enter a valid date/time.", err.message)
        err = thrown(() -> query(lco; site = "ogg"); transport = Server("Large limit not allowed for anonymous users."; status = 400))
        @test err isa InvalidQuery && occursin("answered with an error", err.message)
        err = thrown(() -> query(lco; site = "ogg"); transport = Server("<html>oops</html>"; status = 500))
        @test err isa RemoteServiceError && err.status == 500
        for answer in ("[]", "{}", "not json", "{\"results\": 3}", "{\"results\": [3]}",
                       "{\"results\": [{\"id\": 3}]}")
            @test thrown(() -> query(lco; site = "ogg"); transport = Server(answer)) isa RemoteServiceError
        end
    end

    @testset "download" begin
        wanted(request) = string(request.url)
        data = Server() do request
            u = wanted(request)
            m = match(r"frames/(\d+)/", u)
            m !== nothing && return frame(parse(Int, m[1]))
            return "SIMPLE  =                    T"
        end
        folder = mktempdir()
        replaying(transport = data) do
            path = download(lco, 7, joinpath(folder, "a.fits.fz"))
            @test read(path, String) == "SIMPLE  =                    T"
            @test wanted(data.asked[1]) == "https://archive-api.lco.global/frames/7/"
            @test wanted(data.asked[2]) == "https://files.example.org/7.fits.fz?sig=1"
            # A file that is there is kept, with no request.
            download(lco, 7, path)
            @test length(data.asked) == 2
            download(lco, 7, path; overwrite = true)
            @test length(data.asked) == 4

            paths = download(lco, [7, 8, 7], joinpath(folder, "more"))
            @test basename.(paths) == ["ogg0m455-sq30-7-f00.fits.fz", "ogg0m455-sq30-8-f00.fits.fz"]
            @test all(isfile, paths)
            @test isempty(download(lco, Int[], folder))
        end

        found = replaying(() -> query(lco; site = "ogg"); transport = Server(page([frame(3), frame(4)])))
        replaying(transport = data) do
            @test basename.(download(lco, found, mktempdir())) ==
                  ["ogg0m455-sq30-3-f00.fits.fz", "ogg0m455-sq30-4-f00.fits.fz"]
        end

        err = thrown(() -> download(lco, 9, joinpath(folder, "n")); transport = Server("{\"detail\": \"Not found.\"}"; status = 404))
        @test err isa InvalidQuery && occursin("no frames/9/", err.message)
        err = thrown(() -> download(lco, 9, joinpath(folder, "n")); transport = Server("{\"detail\": \"x\"}"; status = 500))
        @test err isa RemoteServiceError
        for answer in ("{}", "[]", "{\"url\": \"https://a.org/x\"}", "{\"filename\": \"x.fits\"}",
                       "{\"url\": \"http://a.org/x\", \"filename\": \"x.fits\"}",
                       "{\"url\": \"https://a.org/x\", \"filename\": \"../x.fits\"}",
                       "{\"url\": \"https://a.org/x\", \"filename\": \"a/x.fits\"}")
            @test thrown(() -> download(lco, 9, joinpath(folder, "n")); transport = Server(answer)) isa RemoteServiceError
        end
        for call in (() -> download(lco, 0, joinpath(folder, "n")), () -> download(lco, -3, joinpath(folder, "n")),
                     () -> download(lco, replaying(CALLS.empty).ra, folder))
            @test thrown(call) isa Union{InvalidQuery,MethodError}
        end
        table = AstroQuery.Result(AstroQuery.VOTable.Table(
            [AstroQuery.VOTable.Field(; name = "x", datatype = "int")], AbstractVector[[1]]; name = "t"))
        @test thrown(() -> download(lco, table, folder)) isa InvalidQuery
    end
end
end # module
