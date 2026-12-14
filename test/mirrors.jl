# Choosing a mirror.

isolated() do home
    server = Loopback.start()
    url(path) = Loopback.url(server, path)
    probe(base) = Request("GET", base; timeout = 10)
    try
        @testset "fastestmirror" begin
            slow, fast = url("/stallheaders/3"), url("/echo")
            seconds = @elapsed @test AstroQuery.fastestmirror(probe, [slow, fast]) == fast
            @test seconds < 3

            # A mirror that answers 404, and one that answers without serving the data.
            gone, hollow = url("/status/404"), url("/status/200")
            serves(r) = String(copy(r.body)) == "ok"
            @test AstroQuery.fastestmirror(probe, [gone, hollow, slow]; check = serves) == slow

            err = thrown(() -> AstroQuery.fastestmirror(probe, [gone, hollow]; check = serves))
            @test err isa RemoteServiceError
            @test occursin("404", err.message) && occursin("without the expected data", err.message)
            @test_throws ArgumentError AstroQuery.fastestmirror(probe, String[])
        end

        @testset "trymirrors" begin
            tried = String[]
            visit(base) = (push!(tried, base); AstroQuery.perform(probe(base)).status)
            port, socket = Sockets.listenany(Sockets.ip"127.0.0.1", 9100)
            close(socket)
            down, failing, good = "http://127.0.0.1:$port/", url("/status/503"), url("/echo")

            @test (@test_logs (:warn,) (:warn,) AstroQuery.trymirrors(visit, [down, failing, good])) == 200
            @test tried == [down, failing, good]

            empty!(tried)
            err = thrown(() -> AstroQuery.trymirrors(visit, [url("/status/404"), good]))
            @test err isa RemoteServiceError && err.status == 404 && length(tried) == 1

            err = thrown(() -> AstroQuery.trymirrors(visit, [failing]))
            @test err isa RemoteServiceError && err.status == 503
        end
    finally
        Loopback.stop(server)
    end
end

@testset "the mirrors of a service" begin
    a, b, c = "https://a.example.org", "https://b.example.org", "https://c.example.org"
    failure(status) = RemoteServiceError(a, status, "no")

    mirrors = AstroQuery.Mirrors((a, b, c))
    @test mirrors == [a, b, c] && first(mirrors) == a
    @test AstroQuery.Mirrors(a) == [a]
    @test_throws ArgumentError AstroQuery.Mirrors(String[])
    @test_throws BoundsError mirrors[4]

    # Ask the mirrors, of which those in `down` fail with `err`, and say which were asked.
    function visit(mirrors, down; err = failure(503))
        asked = String[]
        answer = AstroQuery.trymirrors(mirrors) do url
            push!(asked, url)
            url in down ? throw(err) : url
        end
        return answer, asked
    end

    # The one that answered is asked first from then on, then those that follow it.
    @test (@test_logs (:warn,) visit(mirrors, [a])) == (b, [a, b])
    @test mirrors == [b, c, a]
    @test visit(mirrors, [a]) == (b, [b])
    @test (@test_logs (:warn,) visit(mirrors, [b])) == (c, [b, c])
    @test mirrors == [c, a, b]

    # Any failure of a service may be that of the mirror, but not a query that it rejects.
    for err in (failure(404), failure(200), QueryTimeout(a, 1.0), TableParseError("no table"))
        @test (@test_logs (:warn,) visit(AstroQuery.Mirrors([a, b]), [a]; err))[1] == b
    end
    for err in (InvalidQuery("no such column"), ErrorException("a bug"))
        asked = String[]
        @test_throws typeof(err) AstroQuery.trymirrors(AstroQuery.Mirrors([a, b])) do url
            push!(asked, url)
            throw(err)
        end
        @test asked == [a]
    end

    # When all fail, the order stays as it was.
    @test_logs (:warn,) (:warn,) @test_throws RemoteServiceError visit(mirrors, [a, b, c])
    @test mirrors == [c, a, b]

    # The addresses of a preference that is not set.
    @test AstroQuery.preferred("nosuchservice", (a, b)) == [a, b]
    @test AstroQuery.preferred("nosuchservice", a) == [a]
end

@testset "what a warning says of a failed mirror" begin
    page = "<!doctype html>\n<html lang=\"en\">\n<head>\n<title>Page unavailable</title>"
    said = AstroQuery.brief(RemoteServiceError("https://a.example.org/sync", 404, page))
    @test said == "RemoteServiceError: HTTP status 404 from https://a.example.org/sync: <!doctype html>"
    @test length(AstroQuery.brief(ErrorException("x"^500))) == 201
end
