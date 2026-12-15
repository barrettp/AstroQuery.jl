# Tests of the MAST client, which replay recorded answers and so need no network.

module MastTests
using Test, Tables
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A service that gives the same answer to everything, and keeps what it was asked.
struct Says <: AstroQuery.AbstractTransport
    body::String
    status::Int
    asked::Vector{AstroQuery.Request}
end

Says(body, status = 200) = Says(body, status, AstroQuery.Request[])

function AstroQuery.send(transport::Says, request::AstroQuery.Request)
    push!(transport.asked, request)
    return AstroQuery.Response(request.url, transport.status,
                               ["content-length" => string(sizeof(transport.body))],
                               Vector{UInt8}(transport.body))
end

# MAST, saying of its first `times` answers that the query is still running.
struct Running <: AstroQuery.AbstractTransport
    times::Int
    asked::Vector{Vector{UInt8}}
end

function AstroQuery.send(transport::Running, request::AstroQuery.Request)
    push!(transport.asked, request.body)
    length(transport.asked) <= transport.times || return AstroQuery.send(REPLAY, request)
    return AstroQuery.Response(request.url, 200, Pair{String,String}[],
                               Vector{UInt8}("{\"status\" : \"EXECUTING\", \"msg\" : \"\"}"))
end

# On Julia 1.10 the settings are lost under `@test_logs`, so it goes around this.
replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false)

# What a call throws, to read its message.
function thrown(call; kw...)
    try
        replaying(call; kw...)
    catch err
        return err
    end
    return nothing
end

# What MAST was asked, as the JSON that it was sent.
function asked(call)
    transport = Says("{}")
    thrown(call; transport)
    body = String(copy(only(transport.asked).body))
    return AstroQuery.URIs.unescapeuri(chopprefix(body, "request="))
end

@testset "MAST" begin
    mast = Mast()

    @testset "observations" begin
        r = @test_logs (:warn, r"more rows") match_mode = :any replaying() do
            CALLS.cone(mast)
        end
        @test length(r.obsid) == 5 && istruncated(r)
        @test Tables.istable(r)
        @test :distance in propertynames(r) && :dataURL in propertynames(r)
        @test eltype(skipmissing(r.obsid)) == Int64

        replaying() do
            r = CALLS.filtered(mast)
            @test !isempty(r.obsid) && all(==("SDSS"), r.obs_collection)
            @test !istruncated(r)
            @test SPECTRUM in r.obsid

            @test isempty(CALLS.empty(mast).obsid)
        end

        r = @test_logs (:warn, r"more rows") match_mode = :any replaying() do
            CALLS.ranged(mast)
        end
        @test all(==("JWST"), r.obs_collection)
        @test all(t -> 59800 <= t <= 59801, r.t_min)

        # A name is resolved, and then 0.2° around it is searched.
        r = @test_logs (:warn, r"more rows") match_mode = :any replaying() do
            CALLS.name(mast)
        end
        @test length(r.obsid) == 3
    end

    @testset "what MAST is asked" begin
        @test asked(() -> CALLS.cone(mast)) ==
              "{\"service\":\"Mast.Caom.Cone\",\"params\":{\"ra\":210.80227,\"dec\":54.34895," *
              "\"radius\":0.005},\"format\":\"votable\",\"pagesize\":5,\"page\":1}"
        text = asked(() -> near(mast; filters = ["instrument_name" => ["a\"b\\", "c\n"],
                                                 "t_exptime" => (1, 2.5)]))
        @test occursin("\"service\":\"Mast.Caom.Filtered.Position\"", text)
        @test occursin("{\"paramName\":\"instrument_name\",\"values\":[\"a\\\"b\\\\\"," *
                       "\"c\\u000a\"]}", text)
        @test occursin("{\"paramName\":\"t_exptime\",\"values\":[{\"min\":1,\"max\":2.5}]}", text)
        @test occursin("\"position\":\"210.80227, 54.34895, 0.005\"", text)
        @test occursin("\"obsid\":\"1,2\"", asked(() -> products(mast, [1, missing, 2, 1])))
        named = asked(() -> query(mast; filters = (obs_collection = "HST",)))
        @test occursin("{\"paramName\":\"obs_collection\",\"values\":[\"HST\"]}", named)
    end

    @testset "wrong queries" begin
        err = thrown(() -> CALLS.nocolumn(mast))
        @test err isa InvalidQuery && occursin("MAST rejected", err.message)
        offline(call) = thrown(call; transport = Says("unused", 500)) isa InvalidQuery
        @test offline(() -> query(mast))
        @test offline(() -> query(mast, M101))
        @test offline(() -> query(mast, ""))
        @test offline(() -> near(mast; maxrec = 0))
        @test offline(() -> near(mast; filters = "obs_collection" => String[]))
        @test offline(() -> near(mast; filters = "t_min" => Inf))
        @test offline(() -> near(mast; filters = "t_min" => missing))
        @test offline(() -> products(mast, Int[]))
        @test offline(() -> products(mast, "355135699"))
        @test_throws MethodError query(mast, M101; width = 1u"°", height = 1u"°")
    end

    @testset "data products" begin
        replaying() do
            files = CALLS.products(mast)
            # Files that several observations share are listed too.
            @test all(==(SPECTRUM), files.parent_obsid)
            @test SPECTRUM in files.obsID
            @test all(uri -> startswith(uri, "mast:SDSS/"), files.dataURI)
            @test "spec-1323-52797-0012.fits" in files.productFilename

            # The obsids of a table of observations are asked for.
            @test isempty(CALLS.noobsid(mast).dataURI)
        end
        r = replaying(() -> CALLS.products(mast))
        @test_throws InvalidQuery replaying(() -> products(mast, r))   # it has no obsid
        r = replaying(() -> CALLS.filtered(mast))
        @test occursin("\"obsid\":\"" * join(unique(r.obsid), ",") * "\"",
                       asked(() -> products(mast, r)))
    end

    @testset "a query that is still running" begin
        transport = Running(1, Vector{UInt8}[])
        r = replaying(() -> CALLS.products(mast); transport)
        @test !isempty(r.dataURI)
        @test length(transport.asked) == 2 && allequal(transport.asked)
    end

    @testset "failures of MAST" begin
        for (body, status) in (("<html><title>Down</title></html>", 200), ("oops", 500),
                               ("{\"status\":\"ERROR\",\"msg\":\"no luck\"}", 200))
            err = thrown(() -> CALLS.cone(mast); transport = Says(body, status))
            @test err isa RemoteServiceError
        end
        err = thrown(() -> CALLS.cone(mast);
                     transport = Says("{\"status\":\"ERROR\",\"msg\":\"no luck\"}"))
        @test occursin("no luck", err.message)
    end

    @testset "files" begin
        fake = Says("SIMPLE  = T")
        fetching(f) = withconfig(f; transport = fake, cache = false)
        mktempdir() do folder
            uri = "mast:HST/product/a_drz.fits"
            path = fetching(() -> download(mast, uri, joinpath(folder, "one.fits")))
            @test read(path, String) == "SIMPLE  = T"
            sent = only(fake.asked)
            @test string(sent.url) == "https://mast.stsci.edu/api/v0.1/Download/file?" *
                                      "uri=mast%3AHST%2Fproduct%2Fa_drz.fits"

            # A file that is there is kept.
            fetching(() -> download(mast, uri, path))
            @test length(fake.asked) == 1

            paths = fetching(() -> download(mast, [uri, uri,
                                  "https://archive.stsci.edu/x/b.txt"], joinpath(folder, "two")))
            @test basename.(paths) == ["a_drz.fits", "b.txt"]
            @test all(isfile, paths)
            @test string(fake.asked[end].url) == "https://archive.stsci.edu/x/b.txt"

            empty!(fake.asked)
            refused(uris) = @test_throws InvalidQuery fetching(
                () -> download(mast, uris, joinpath(folder, "three")))
            refused(["mast:A/x.fits", "mast:B/x.fits"])      # one name for two files
            refused(["mast:A/.."])
            refused(["mast:A/x.fits", "mast:A/"])
            refused(["mast:HLA/cgi-bin/fitscut.cgi?a=1"])
            @test_throws InvalidQuery fetching(
                () -> download(mast, "file:///etc/hosts", joinpath(folder, "x")))
            @test isempty(fake.asked) && !ispath(joinpath(folder, "three"))

            files = replaying(() -> CALLS.products(mast))
            paths = fetching(() -> download(mast, files, joinpath(folder, "four")))
            @test sort(basename.(paths)) == sort(unique(files.productFilename))
        end
    end
end

end
