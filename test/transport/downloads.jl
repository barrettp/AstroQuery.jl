# What the transport relies on in Julia's Downloads. The "default" testsets describe
# Downloads itself: a failure there means it changed, and src/transport/downloads.jl needs
# another look. The server is on 127.0.0.1; nothing here leaves the machine.

using Downloads: Downloads, Curl
using .Loopback: Seen, header, has

"A `Downloader` with libcurl's defaults as Downloads sets them, whatever hooks exist."
function plain_downloader()
    d = Downloads.Downloader()
    d.easy_hook = nothing
    return d
end

"Make one request. Returns the response (or error) and what the server saw."
function request(server, path; body = nothing, downloader = plain_downloader(), kw...)
    empty!(server.log)
    input = body isa AbstractVector{UInt8} ? IOBuffer(body) : body
    r = Downloads.request(Loopback.url(server, path); input, output = IOBuffer(),
                          throw = false, downloader, kw...)
    return (; r, seen = copy(server.log))
end

response_header(r, name) = join((v for (k, v) in r.headers if lowercase(k) == name), ", ")

# A stream whose size Downloads cannot find out, as a streaming multipart encoder would be.
struct UnsizedStream <: IO
    io::IOBuffer
end
Base.eof(s::UnsizedStream) = eof(s.io)
Base.read(s::UnsizedStream, ::Type{UInt8}) = read(s.io, UInt8)
Base.readbytes!(s::UnsizedStream, buf::AbstractVector{UInt8}, n = length(buf)) =
    readbytes!(s.io, buf, n)
Base.readavailable(s::UnsizedStream) = read(s.io, min(bytesavailable(s.io), 65536))
Base.bytesavailable(s::UnsizedStream) = bytesavailable(s.io)
Base.close(s::UnsizedStream) = close(s.io)

"Run `f` with no proxy and with an empty home folder, so that no real `.netrc` is read."
function isolated(f)
    proxies = ("http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY")
    mktempdir() do home
        withenv("HOME" => home, (name => nothing for name in proxies)...) do
            f(home)
        end
    end
end

const FORM = Vector{UInt8}("REQUEST=doQuery&PHASE=RUN")

isolated() do home
    server = Loopback.start()
    try
        @testset "default: redirects" begin
            @testset "POST answered $code" for (code, body) in
                    ((301, FORM), (302, FORM), (303, UInt8[]), (307, FORM), (308, FORM))
                x = request(server, "/redirect/$code"; method = "POST", body = FORM)
                @test length(x.seen) == 2
                @test x.seen[end].method == "POST"
                @test x.seen[end].body == body
            end

            secrets = ["Authorization" => "Bearer test-token", "Cookie" => "mine=1",
                       "X-Api-Key" => "test-key"]
            x = request(server, "/cross/303"; headers = secrets)
            @test !has(x.seen[end], "authorization")
            @test !has(x.seen[end], "cookie")
            @test has(x.seen[end], "x-api-key")   # forwarded to another host
        end

        @testset "default: cookies" begin
            d = plain_downloader()
            request(server, "/setcookie"; downloader = d)
            @test !has(request(server, "/echo"; downloader = d).seen[end], "cookie")
            x = request(server, "/cookieredirect")
            @test header(x.seen[end], "cookie") == "session=abc"
            x = request(server, "/echo"; headers = ["Cookie" => "mine=1"])
            @test header(x.seen[end], "cookie") == "mine=1"
        end

        @testset "default: uploads and headers" begin
            body = rand(UInt8, 2_000_000)
            x = request(server, "/echo"; method = "POST", body)
            @test header(x.seen[end], "content-length") == string(length(body))
            @test x.seen[end].body == body

            body = rand(UInt8, 100_000)
            x = request(server, "/echo"; method = "POST", body = UnsizedStream(IOBuffer(body)))
            @test header(x.seen[end], "transfer-encoding") == "chunked"
            @test x.seen[end].body == body

            x = request(server, "/echo"; method = "POST", body = UnsizedStream(IOBuffer(body)),
                        headers = ["Content-Length" => string(length(body))])
            @test header(x.seen[end], "content-length") == string(length(body))
            @test !has(x.seen[end], "transfer-encoding")
            @test x.seen[end].body == body

            x = request(server, "/echo"; method = "POST", body = rand(UInt8, 2_000_000),
                        headers = ["Expect" => nothing])
            @test !has(x.seen[end], "expect")

            x = request(server, "/echo"; headers = ["User-Agent" => "AstroQuery.jl/test"])
            @test header(x.seen[end], "user-agent") == "AstroQuery.jl/test"
        end

        @testset "~/.netrc" begin
            netrc = joinpath(home, ".netrc")
            write(netrc, "machine 127.0.0.1 login testuser password not-a-secret\n")
            chmod(netrc, 0o600)
            try
                @test has(request(server, "/echo").seen[end], "authorization")
                x = request(server, "/echo"; downloader = AstroQuery.downloader())
                @test !has(x.seen[end], "authorization")
            finally
                rm(netrc)
            end
        end

        @testset "AstroQuery.downloader: redirects are returned" begin
            @testset "POST answered $code" for code in (301, 303, 307)
                x = request(server, "/redirect/$code"; method = "POST", body = FORM,
                            downloader = AstroQuery.downloader())
                @test x.r.status == code
                @test length(x.seen) == 1
                @test endswith(response_header(x.r, "location"), "/echo")
            end

            x = request(server, "/relative/303"; downloader = AstroQuery.downloader())
            @test response_header(x.r, "location") == "/echo"

            x = request(server, "/cookieredirect"; downloader = AstroQuery.downloader())
            @test response_header(x.r, "set-cookie") == "session=abc; Path=/"
        end

        @testset "AstroQuery.downloader: the user's hook is applied" begin
            urls = String[]
            previous = Downloads.EASY_HOOK[]
            try
                Downloads.EASY_HOOK[] = (easy, info) -> push!(urls, info.url)
                request(server, "/echo"; downloader = AstroQuery.downloader())
            finally
                Downloads.EASY_HOOK[] = previous
            end
            @test urls == [Loopback.url(server, "/echo")]
        end

        # These take about 30 s together, so they run at once. libcurl gives up on a silent
        # server after 20 s by default.
        @testset "slow responses" begin
            slow(path; downloader, kw...) = @async Downloads.request(
                Loopback.url(server, path); output = IOBuffer(), throw = false, downloader, kw...)

            stop = Base.Event()
            @async (sleep(1); notify(stop))

            default = slow("/stallheaders/25"; downloader = plain_downloader())
            headers = slow("/stallheaders/25"; downloader = AstroQuery.downloader())
            body = slow("/stallbody/30"; downloader = AstroQuery.downloader())
            limited = slow("/stallheaders/25"; downloader = AstroQuery.downloader(), timeout = 2)
            cancelled = slow("/stallheaders/25"; downloader = AstroQuery.downloader(),
                             interrupt = stop)

            r = fetch(default)
            @test r isa Downloads.RequestError && r.code == Int(Curl.CURLE_OPERATION_TIMEDOUT)
            @test fetch(headers).status == 200
            r = fetch(body)
            @test r isa Downloads.Response && r.status == 200
            r = fetch(limited)
            @test r isa Downloads.RequestError && r.code == Int(Curl.CURLE_OPERATION_TIMEDOUT)
            # A cancelled request reports code 0, which does not say what happened.
            r = fetch(cancelled)
            @test r isa Downloads.RequestError && r.code == 0
        end
    finally
        Loopback.stop(server)
    end
end
