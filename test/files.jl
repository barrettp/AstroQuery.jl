# Downloads to files, from the server on this machine.

isolated() do home
    server = Loopback.start()
    url(path) = Loopback.url(server, path)
    served = server.file
    data = rand(UInt8, 100_000)
    ranges() = [header(s, "range") for s in server.log]

    "Set up the server and a folder, and run `f` with the path to download to."
    function fresh(f; etag = "\"v1\"", ranges = true, content = data)
        served.data, served.etag, served.ranges = content, etag, ranges
        served.cut, served.cutafter, served.changing = nothing, 0, false
        empty!(server.log)
        mktempdir(directory -> f(joinpath(directory, "sub", "file.bin")))
    end
    getfile(path; from = "/file", timeout = 30, kw...) =
        download(Request("GET", url(from); timeout), path; block = 30_000, kw...)
    # One attempt, to see where a download stops.
    getonce(path) = withconfig(() -> getfile(path); retries = 0)
    leftover(path) = filter(!=(basename(path)), readdir(dirname(path)))

    try
        @testset "in blocks" begin
            fresh() do path
                steps = Tuple{Int,Any}[]
                @test getfile(path; progress = (n, total) -> push!(steps, (n, total))) == path
                @test read(path) == data && isempty(leftover(path))
                @test ranges() == ["bytes=0-29999", "bytes=30000-59999", "bytes=60000-89999",
                                   "bytes=90000-119999"]
                @test header(server.log[2], "if-range") == "\"v1\""
                @test issorted(first.(steps)) && last(steps) == (100_000, 100_000)

                empty!(server.log)
                getfile(path)
                getfile(path; size = 100_000)
                @test isempty(server.log)                # the file is kept
                getfile(path; overwrite = true)
                @test length(server.log) == 4
                write(path, "short")
                @test read(getfile(path; size = 100_000)) == data
            end
        end

        @testset "an interrupted download goes on by itself" begin
            fresh() do path
                served.cut, served.cutafter = 5_000, 1   # in the second block
                getfile(path)
                @test ranges()[1:3] == ["bytes=0-29999", "bytes=30000-59999", "bytes=35000-64999"]
                @test read(path) == data && isempty(leftover(path))
            end
        end

        @testset "an interrupted download resumes" begin
            fresh() do path
                served.cut, served.cutafter = 5_000, 1   # in the second block
                err = thrown(() -> getonce(path))
                @test err isa RemoteServiceError
                @test !isfile(path) && filesize(path * ".part") == 35_000
                empty!(server.log)
                getfile(path)
                @test ranges()[1] == "bytes=35000-64999"
                @test header(server.log[1], "if-range") == "\"v1\""
                @test read(path) == data && isempty(leftover(path))
            end
        end

        @testset "the file changes in between" begin
            fresh() do path
                served.cut = 5_000
                @test thrown(() -> getonce(path)) isa RemoteServiceError
                served.data, served.etag = reverse(data), "\"v2\""
                getfile(path)
                @test read(path) == reverse(data)
            end
            fresh() do path
                served.changing = true
                getfile(path)
                @test read(path) == data && length(server.log) == 3   # two blocks, then whole
            end
        end

        @testset "a web page in place of a file" begin
            page = Vector{UInt8}("<!DOCTYPE html>\n<html><head>" *
                                 "<title>Archive &amp; maintenance</title></head></html>")
            for takesranges in (true, false)
                fresh(content = page, ranges = takesranges) do path
                    err = thrown(() -> getfile(path))
                    @test err isa RemoteServiceError && err.status == (takesranges ? 206 : 200)
                    @test err.message ==
                          "the service sent a web page, not a file: Archive & maintenance"
                    @test isempty(readdir(dirname(path)))   # nothing is kept
                    @test read(getfile(path; webpage = true)) == page
                end
            end
            # What had arrived of the file is kept, and the download goes on from there.
            fresh() do path
                served.cut = 5_000
                @test thrown(() -> getonce(path)) isa RemoteServiceError
                served.data, served.etag, served.ranges = page, "\"page\"", false
                @test occursin("web page", thrown(() -> getfile(path)).message)
                @test !isfile(path) && filesize(path * ".part") == 5_000
                served.data, served.etag, served.ranges = data, "\"v1\"", true
                empty!(server.log)
                getfile(path)
                @test ranges()[1] == "bytes=5000-34999"
                @test read(path) == data && isempty(leftover(path))
            end
            # XML, such as a VOTable, is a file like any other.
            table = Vector{UInt8}("<?xml version=\"1.0\"?>\n<VOTABLE></VOTABLE>")
            fresh(content = table) do path
                @test read(getfile(path)) == table
            end
        end

        @testset "a server without ranges" begin
            fresh(ranges = false) do path
                served.cut = 5_000
                @test thrown(() -> getonce(path)) isa RemoteServiceError
                @test filesize(path * ".part") == 5_000
                empty!(server.log)
                getfile(path)
                @test length(server.log) == 1 && read(path) == data
            end
        end

        @testset "a server that does not name the version: $(repr(etag))" for etag in ("", "W/\"v1\"")
            fresh(; etag) do path
                served.cut = 5_000
                @test thrown(() -> getonce(path)) isa RemoteServiceError
                empty!(server.log)
                getfile(path)
                @test read(path) == data && isempty(leftover(path))
                @test ranges() == ["bytes=0-29999", ""]      # from the start, and whole
            end
        end

        @testset "redirects, empty files and failures" begin
            fresh() do path
                getfile(path; from = "/tofile")
                @test read(path) == data
            end
            fresh(content = UInt8[]) do path
                getfile(path)
                @test isfile(path) && filesize(path) == 0 && isempty(leftover(path))
            end
            fresh() do path
                err = thrown(() -> getfile(path; from = "/status/404"))
                @test err isa RemoteServiceError && err.status == 404
                @test startswith(err.message, "you are ")
                @test isempty(readdir(dirname(path)))
                err = thrown(() -> getfile(path; size = 7))
                @test err isa RemoteServiceError && occursin("7 were expected", err.message)
                @test isempty(readdir(dirname(path)))
                @test_throws ArgumentError download(Request("POST", url("/file")), path)
            end
        end

        @testset "the timeout is for silence" begin
            fresh() do path
                getfile(path; from = "/drip/5", timeout = 2)     # takes longer than the timeout
                @test filesize(path) == 40
                seconds = @elapsed err = thrown(() -> getfile(path * "2"; from = "/stallbody/30", timeout = 2))
                @test err isa QueryTimeout && seconds < 20
            end
        end

        @testset "record and replay" begin
            fresh() do path
                mktempdir() do fixtures
                    getfile(path; transport = AstroQuery.RecordTransport(fixtures))
                    empty!(server.log)
                    getfile(path; overwrite = true, transport = AstroQuery.ReplayTransport(fixtures))
                    @test isempty(server.log)
                    @test filesize(path) == 100_000
                end
            end
        end
    finally
        Loopback.stop(server)
    end
end
