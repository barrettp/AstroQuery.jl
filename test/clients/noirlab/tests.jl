# Tests of the client of the Astro Data Archive of NOIRLab, which replay recorded answers and
# so need no network.

module NoirlabTests
using Test, Tables
using AstroQuery: DataAPI, VOTable
using Dates: Date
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

# What a call sends, when it is answered with nothing that can be read.
function asked(call)
    transport = Server()
    thrown(call; transport)
    return only(transport.asked)
end

sent(request) = String(copy(request.body))

answer(rows...) = "[{\"HEADER\":{}}" * join("," .* rows) * "]"

@testset "NOIRLab" begin
    n = Noirlab()

    @testset "settings" begin
        @test sprint(show, n) == "Noirlab(\"https://astroarchive.noirlab.edu\")"
        @test Noirlab(mirrors = "https://example.org").mirrors[1] == "https://example.org"
        @test asked(() -> query(n; maxrec = 1)).timeout == 300
        @test asked(() -> query(Noirlab(timeout = 5); maxrec = 1)).timeout == 5
    end

    @testset "places" begin
        r = @test_logs (:warn, r"more files") match_mode = :any replaying(CALLS.cone)
        @test Tables.istable(r) && length(r.md5sum) == 5 && istruncated(r)
        @test propertynames(r)[1:3] == (:md5sum, :archive_filename, :instrument)
        @test eltype(r.ra_center) == Float64 && eltype(r.filesize) == Int64
        @test all(startswith("https://astroarchive.noirlab.edu/api/retrieve/"), r.url)
        units = Dict(f.name => f.unit for f in VOTable.fields(r))
        @test units["exposure"] == "s" && units["filesize"] == "byte" && units["ra_center"] == "deg"

        r = replaying(CALLS.filtered)
        @test !istruncated(r) && all(==("decam"), r.instrument)
        @test all(==("stacked"), r.proc_type) && all(==("image"), r.prod_type)

        r = replaying(CALLS.nowhere)
        @test isempty(r.md5sum) && length(propertynames(r)) == 19 && eltype(r.exposure) == Float64
    end

    @testset "fields" begin
        r = @test_logs (:warn,) match_mode = :any replaying(CALLS.fields)
        @test length(r.md5sum) == 3 && istruncated(r)
        @test all(startswith("r DECam"), r.ifilter) && all(startswith("2020-01"), r.caldat)
        @test propertynames(r)[end] == :url && eltype(r.exposure) == Float64

        r = @test_logs (:warn,) match_mode = :any replaying(CALLS.all)
        @test length(propertynames(r)) == 30 && all(ismissing, r.seeing)

        r = @test_logs (:warn,) match_mode = :any replaying(CALLS.headers)
        @test propertynames(r) == (:OBJECT, :AIRMASS, :url) && all(==("COSMOS"), r.OBJECT)
        @test eltype(r.AIRMASS) == Float64

        r = replaying(CALLS.none)
        @test isempty(r.md5sum) && !istruncated(r)
    end

    @testset "columns" begin
        r = replaying(CALLS.corecolumns)
        @test propertynames(r) == (:column, :datatype, :description) && "md5sum" in r.column
        r = replaying(CALLS.headercolumns)
        @test "AIRMASS" in r.column && length(r.column) > 100
        @test thrown(() -> columns(n; instrument = "x", proc_type = "y");
                     transport = Server("[]")) isa InvalidQuery
    end

    @testset "requests" begin
        request = asked(() -> query(n, COSMOS; radius = 1u"°", maxrec = 7,
                                    filters = ["instrument" => "decam", "caldat" => Date(2020, 1, 2)]))
        url = string(request.url)
        @test request.method == "GET" && occursin("/api/sia/voimg?", url)
        @test occursin("POS=150.11000000%2C2.22000000", url) && occursin("SIZE=2.00000000", url)
        @test occursin("limit=8", url) && occursin("caldat=2020-01-02", url)
        url = string(asked(() -> query(n, COSMOS; width = 1u"°", height = 1u"°")).url)
        @test occursin("SIZE=1.00000000", url) && occursin("limit=1001", url)

        request = asked(() -> query(n; columns = "md5sum", filters = [
            "instrument" => "decam", "exposure" => (10, 20.5), "seeing" => 1,
            "caldat" => Date(2020, 1, 2), "OBJECT" => contains("a\"b"),
            "archive_filename" => endswith(".fz"), "DATE-OBS" => startswith("2020")]))
        @test request.method == "POST" && occursin("limit=1001", string(request.url))
        @test sent(request) == "{\"outfields\":[\"md5sum\"],\"search\":[" *
            "[\"instrument\",\"decam\"],[\"exposure\",10,20.5],[\"seeing\",1,1]," *
            "[\"caldat\",\"2020-01-02\",\"2020-01-02\"],[\"OBJECT\",\"a\\\"b\",\"contains\"]," *
            "[\"archive_filename\",\".fz\",\"endswith\"],[\"DATE-OBS\",\"2020\",\"startswith\"]]}"
        @test occursin("\"ra_center\"", sent(asked(() -> query(n; maxrec = 1))))

        url = string(asked(() -> columns(n; instrument = "goodman spectrograph", proc_type = "raw")).url)
        @test endswith(url, "/api/adv_search/aux_file_fields/goodman%20spectrograph/raw/")

        for call in (() -> query(n), () -> query(n; maxrec = 0), () -> query(n, " "),
                     () -> query(n, COSMOS; width = 1u"°", height = 2u"°"),
                     () -> query(n, COSMOS; radius = 1u"°", filters = "OBJECT" => "M31"),
                     () -> query(n, COSMOS; radius = 1u"°", filters = "exposure" => 1),
                     () -> query(n, COSMOS; radius = 1u"°", filters = "instrument"),
                     () -> query(n; filters = "a b" => "x"),
                     () -> query(n; filters = "exposure" => [1, 2]),
                     () -> query(n; filters = "exposure" => (NaN, 2)),
                     () -> query(n; filters = 3),
                     () -> query(n; filters = "instrument" => "x", columns = String[]),
                     () -> columns(n; instrument = "decam"),
                     () -> columns(n; instrument = "../x", proc_type = "raw"))
            transport = Server()
            @test thrown(call; transport) isa InvalidQuery && isempty(transport.asked)
        end
    end

    @testset "answers" begin
        row = "{\"md5sum\":\"a\",\"exposure\":null,\"filesize\":2}"
        r = replaying(() -> query(n, COSMOS; radius = 1u"°"); transport = Server(answer(row)))
        @test r.md5sum == ["a"] && ismissing(only(r.exposure)) && r.filesize == [2]
        @test ismissing(only(r.url))

        err = thrown(CALLS.refused)
        @test err isa InvalidQuery && occursin("proc_type", err.message)

        call = () -> query(n; maxrec = 1)
        err = thrown(call; transport = Server("""{"errorMessage":"Broke\\nTraceback"}"""; status = 500))
        @test err isa AstroQuery.RemoteServiceError && endswith(sprint(showerror, err), "Broke")
        for transport in (Server("busy"; status = 502), Server("<html>Down</html>"),
                          Server("[]"), Server("{}"), Server("nothing"; status = 400))
            @test thrown(call; transport) isa AstroQuery.RemoteServiceError
        end
    end

    @testset "downloads" begin
        folder = mktempdir()
        url = "https://astroarchive.noirlab.edu/api/retrieve/a/"
        files = Server("data")
        path = replaying(() -> download(n, url, joinpath(folder, "x.fz")); transport = files)
        @test read(path, String) == "data" && only(files.asked).timeout == 300

        row(name, url) = "{\"archive_filename\":\"$name\",\"url\":\"$url\"}"
        found(rows...) = replaying(() -> query(n, COSMOS; radius = 1u"°");
                                   transport = Server(answer(rows...)))
        data = found(row("/net/a/one.fits.fz", url), row("/net/a/one.fits.fz", url))
        paths = replaying(() -> download(n, data, folder); transport = Server("data"))
        @test basename.(paths) == ["one.fits.fz"] && isfile(only(paths))

        for data in (found(row("a/x.fz", url), row("b/x.fz", url * "b")), found(row("a/..", url)))
            @test thrown(() -> download(n, data, folder); transport = Server()) isa InvalidQuery
        end
        @test thrown(() -> download(n, "file:///etc/passwd", "x"); transport = Server()) isa InvalidQuery
    end
end
end
