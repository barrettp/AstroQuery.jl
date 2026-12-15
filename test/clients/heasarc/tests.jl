# Tests of the HEASARC client, which replay recorded answers and so need no network.

module HeasarcTests
using Test, Tables
using AstroQuery: DataAPI, HeasarcClient, VO
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, and keeps what it was asked.
struct Archive <: AstroQuery.AbstractTransport
    answers::Dict{String,String}
    asked::Vector{AstroQuery.Request}
end

Archive(answers...) = Archive(Dict{String,String}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Archive, request::AstroQuery.Request)
    push!(transport.asked, request)
    body = get(transport.answers, string(request.url), nothing)
    body === nothing && return AstroQuery.Response(request.url, 404, Pair{String,String}[],
                                                   Vector{UInt8}("not found"))
    return AstroQuery.Response(request.url, 200, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
end

# A list of a folder, as the web server of the archive writes it.
function folder(entries...)
    links = join("<a href=\"$entry\">$entry</a>\n" for entry in entries)
    return """<html><head><title>Index of /FTP/x</title></head><body><pre>
        <a href="?C=N;O=D">Name</a> <a href="/FTP/">Parent Directory</a>
        $links</pre></body></html>"""
end

const BASE = "https://heasarc.gsfc.nasa.gov/FTP/x/data/"

# On Julia 1.10 the settings are lost under `@test_logs`, so it goes around this.
replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false)

# What a call throws, to read its message.
function thrown(call)
    try
        replaying(call)
    catch err
        return err
    end
    return nothing
end

# What HEASARC was asked, of a query that selects every column and so asks nothing first.
function asked(call)
    transport = Archive()
    try
        replaying(call; transport)
    catch err
        err isa RemoteServiceError || rethrow()
    end
    body = String(copy(only(transport.asked).body))
    query = match(r"(?:^|&)QUERY=([^&]*)", body)[1]
    return AstroQuery.URIs.unescapeuri(replace(query, '+' => ' '))
end

@testset "HEASARC" begin
    heasarc = Heasarc()

    @testset "catalogues" begin
        replaying() do
            found = CALLS.catalogs(heasarc)
            @test length(found.catalog) > 900
            @test "numaster" in found.catalog
            @test !any(c -> occursin('.', c), found.catalog)

            # Every word has to be there, whatever its case.
            found = catalogs(heasarc; words = "NuSTAR master", master = true)
            @test found.catalog == ["numaster"]
            @test found.title == ["NuSTAR Master Catalog"]
            @test all(c -> occursin("mast", c), catalogs(heasarc; master = true).catalog)
            @test isempty(catalogs(heasarc; words = "nosuchword").catalog)

            listed = CALLS.columns(heasarc)
            @test all(==("numaster"), listed.table)
            @test "time" in listed.column && "__row" in listed.column
            @test listed.unit[findfirst(==("time"), listed.column)] == "mjd"
        end
        err = thrown(() -> CALLS.nocatalog(heasarc))
        @test err isa InvalidQuery && occursin("nosuch", err.message)
    end

    @testset "rows" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.cone(heasarc)
        end
        @test length(r.obsid) == 5 && istruncated(r)
        @test Tables.istable(r) && DataAPI.metadata(r, "name") == "numaster"
        @test :__row in propertynames(r) && :exposure_a in propertynames(r)
        @test DataAPI.colmetadata(r, :ra, "unit") == "deg"

        replaying() do
            r = CALLS.box(heasarc)
            @test !isempty(r.obsid) && all(d -> abs(d - 22.014) < 0.06, r.dec)

            r = CALLS.filtered(heasarc)
            @test :caldb_version in propertynames(r)
            @test all(>(1000), r.exposure_a) && all(t -> 56000 <= t <= 60000, r.time)
            @test all(==("SCIENCE"), r.observation_mode)

            r = CALLS.rows(heasarc)
            @test sort(r.obsid) == sort(OBSIDS) && sort(r.__row) == sort(ROWS)
            @test DataAPI.metadata(r, "name") == "numaster"

            @test isempty(CALLS.empty(heasarc).obsid)
        end

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.every(heasarc)
        end
        @test length(propertynames(r)) > 40

        # A name is resolved, and the radius of the catalogue is searched.
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.name(heasarc)
        end
        @test length(r.__row) == 3 && DataAPI.metadata(r, "name") == "chanmaster"
    end

    @testset "what HEASARC is asked" begin
        every(; kw...) = asked(() -> query(heasarc; catalog = "numaster", columns = :all, kw...))
        @test every() == "SELECT * FROM numaster"
        @test every(filters = ("Exposure_A" => <=(5), "obsid" => ["a'b", "c"])) ==
              "SELECT * FROM numaster WHERE exposure_a <= 5 AND obsid IN ('a''b', 'c')"
        @test every(filters = (time = (1, 2.5), status = !=("x"))) ==
              "SELECT * FROM numaster WHERE time BETWEEN 1 AND 2.5 AND status <> 'x'"
        text = asked(() -> near(heasarc; columns = :all))
        @test text == "SELECT * FROM numaster WHERE 1 = CONTAINS(POINT('ICRS', ra, dec), " *
                      "CIRCLE('ICRS', 83.633, 22.014, 0.2))"
    end

    @testset "wrong queries" begin
        for name in (:nocolumn, :notable, :nodata)
            @test thrown(() -> CALLS[name](heasarc)) isa InvalidQuery
        end
        offline(call) = @test_throws InvalidQuery replaying(call; transport = Archive())
        offline(() -> query(heasarc, "M 31"))                      # no catalogue
        offline(() -> query(heasarc, CRAB; radius = 1u"°"))
        offline(() -> query(heasarc, CRAB))
        offline(() -> query(heasarc; catalog = "numaster; DROP"))
        offline(() -> query(heasarc; catalog = 3))
        offline(() -> query(heasarc; catalog = "numaster", columns = "ra FROM x"))
        offline(() -> query(heasarc; catalog = "numaster", columns = :all,
                            filters = "1=1 OR ra" => 1))
        offline(() -> query(heasarc, ""; catalog = "numaster"))
        offline(() -> query(heasarc; catalog = "numaster", columns = :all,
                            filters = "obsid" => String[]))
        offline(() -> query(heasarc; catalog = "numaster", columns = :all,
                            filters = "exposure_a" => Inf))
        offline(() -> query(heasarc; catalog = "numaster", columns = :all, maxrec = -1))
        offline(() -> products(heasarc, Int[]; catalog = "numaster"))
        offline(() -> products(heasarc, "1 OR 1"; catalog = "numaster"))
        offline(() -> products(heasarc, 1.5; catalog = "numaster"))
        offline(() -> products(heasarc, [1]))                      # no catalogue
    end

    @testset "data products" begin
        replaying() do
            data = CALLS.products(heasarc)
            @test propertynames(data) == (:__row, :access_url, :content_type, :description,
                                          :content_length, :aws, :ID)
            @test data.__row == ROWS
            @test all(==("directory"), data.content_type)
            @test all(u -> startswith(u, "https://heasarc.gsfc.nasa.gov/FTP/nustar/"),
                      data.access_url)
            @test all(>(1_000_000), data.content_length)
            @test all(a -> startswith(a, "s3://nasa-heasarc/nustar/"), data.aws)
            @test DataAPI.colmetadata(data, :content_length, "unit") == "byte"

            # The rows of a result, and its catalogue, are taken from it.
            rows = CALLS.rows(heasarc)
            transport = Archive()
            try
                withconfig(() -> products(heasarc, rows); transport, cache = false)
            catch err
                err isa RemoteServiceError || rethrow()
            end
            sent = only(transport.asked)
            @test string(sent.url) == "https://heasarc.gsfc.nasa.gov/xamin/vo/datalink/numaster"
            @test count("ID=", String(copy(sent.body))) == 2
        end
        data = @test_logs (:warn, r"could not list") match_mode = :any replaying() do
            CALLS.norow(heasarc)
        end
        @test isempty(data.access_url)
    end

    @testset "folders" begin
        replaying() do
            files = CALLS.listing(heasarc)
            @test length(files) == 3
            @test all(f -> startswith(first(f), AUXIL) && length(last(f)) == 1, files)
        end
        archive = Archive(
            BASE => folder("sub/", "a.fits", "report.html", "b%2Bc.txt", "./d:e/"),
            BASE * "sub/" => folder("x.gz"),
            BASE * "./d:e/" => folder(),
        )
        # A colon cannot be in the name of a file everywhere.
        fetching(f) = withconfig(f; transport = archive, cache = false, retries = 0)
        mktempdir() do top
            @test_throws InvalidQuery fetching(
                () -> download(heasarc, BASE, joinpath(top, "data")))
            @test !ispath(joinpath(top, "data"))
        end

        archive = Archive(
            BASE => folder("sub/", "a.fits", "report.html", "b%2Bc.txt"),
            BASE * "sub/" => folder("x.gz", "empty/"),
            BASE * "sub/empty/" => folder(),
            BASE * "a.fits" => "SIMPLE  = T",
            BASE * "report.html" => "<html><body>a report</body></html>",
            BASE * "b%2Bc.txt" => "text",
            BASE * "sub/x.gz" => "zipped",
        )
        mktempdir() do top
            path = fetching(() -> download(heasarc, BASE, joinpath(top, "data")))
            @test path == joinpath(top, "data")
            @test read(joinpath(path, "a.fits"), String) == "SIMPLE  = T"
            @test read(joinpath(path, "sub", "x.gz"), String) == "zipped"
            @test read(joinpath(path, "b+c.txt"), String) == "text"
            @test startswith(read(joinpath(path, "report.html"), String), "<html>")

            # What is there is kept: only the folders are listed again.
            empty!(archive.asked)
            fetching(() -> download(heasarc, BASE, path))
            @test all(r -> endswith(string(r.url), '/'), archive.asked)

            paths = fetching(() -> download(heasarc,
                [BASE, BASE, BASE * "a.fits"], joinpath(top, "two")))
            @test basename.(paths) == ["data", "a.fits"]

            # Addresses that cannot be saved under one name, or are not of the web.
            empty!(archive.asked)
            for urls in ([BASE * "a.fits", BASE * "sub/a.fits"], ["file:///etc/hosts"],
                         [BASE * "%2E%2E"], ["s3://nasa-heasarc/x/"])
                @test_throws InvalidQuery fetching(
                    () -> download(heasarc, urls, joinpath(top, "three")))
            end
            @test isempty(archive.asked) && !ispath(joinpath(top, "three"))
        end

        # A list that leads out of the folder, and a page that is not a list.
        for (page, what) in ((folder("%2E%2E/"), InvalidQuery),
                             (folder("..%2Fx"), InvalidQuery),
                             ("<html><title>Down</title></html>", RemoteServiceError))
            archive = Archive(BASE => page)
            mktempdir() do top
                @test_throws what fetching(() -> download(heasarc, BASE, joinpath(top, "d")))
                @test isempty(readdir(top))
            end
        end

        # A web page in place of a data file is not saved.
        archive = Archive(BASE * "a.fits" => "<html><title>Down</title></html>")
        mktempdir() do top
            @test_throws RemoteServiceError fetching(
                () -> download(heasarc, BASE * "a.fits", joinpath(top, "a.fits")))
            @test !isfile(joinpath(top, "a.fits"))
        end

        # Tar files that HEASARC makes when they are asked for are named by the observation.
        @test HeasarcClient.savedname(
            "https://heasarc.gsfc.nasa.gov/cgi-bin/W3Browse/xteTar.pl?obsid=00008-14-01-00") ==
              "00008-14-01-00.tar"

        result = replaying(() -> CALLS.rows(heasarc))
        @test_throws InvalidQuery download(heasarc, result, "unused")    # not products
    end
end
end
