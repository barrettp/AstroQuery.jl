# What the transport relies on in Julia's Downloads. The "default" testsets describe
# Downloads itself: a failure there means it changed, and src/transport/downloads.jl needs
# another look. The server is on 127.0.0.1; nothing here leaves the machine.

using Downloads: Downloads, Curl
using Sockets: @ip_str, accept, listenany
using .Loopback: Seen, header, has

"A `Downloader` with libcurl's defaults as Downloads sets them, whatever hooks exist."
function plaindownloader()
    d = Downloads.Downloader()
    d.easy_hook = nothing
    return d
end

"Make one request. Returns the response (or error) and what the server saw."
function request(server, path; body = nothing, downloader = plaindownloader(), kw...)
    empty!(server.log)
    input = body isa AbstractVector{UInt8} ? IOBuffer(body) : body
    r = Downloads.request(Loopback.url(server, path); input, output = IOBuffer(),
                          throw = false, downloader, kw...)
    return (; r, seen = copy(server.log))
end

responseheader(r, name) = join((v for (k, v) in r.headers if lowercase(k) == name), ", ")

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
            d = plaindownloader()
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

        @testset "a connection that does not open" begin
            # A server that takes a connection and says nothing: no TLS session comes of it.
            port, silent = listenany(ip"127.0.0.1", 40000)
            held = []
            accepting = @async while isopen(silent)
                push!(held, accept(silent))
            end
            # As `AstroQuery.downloader`, giving up on a connection after 1 s, not 30.
            quick = AstroQuery.downloader()
            hook = quick.easy_hook
            quick.easy_hook = function (easy, info)
                hook(easy, info)
                Downloads.Curl.setopt(easy, Downloads.Curl.CURLOPT_CONNECTTIMEOUT_MS, 1000)
            end
            transport = AstroQuery.DownloadsTransport(quick, quick, Dict(5 => quick), ReentrantLock())
            ask(scheme, timeout) = AstroQuery.Request("GET", "$scheme://127.0.0.1:$port/"; timeout)

            err = try AstroQuery.send(transport, ask("https", 60)) catch e; e end
            @test err isa AstroQuery.QueryTimeout && !err.connected
            @test 0.9 <= err.timeout < 20
            @test occursin("no connection to https://127.0.0.1:$port/ after", sprint(showerror, err))

            _, failure = AstroQuery.receive(transport, ask("https", 5), IOBuffer())
            @test failure isa AstroQuery.QueryTimeout && !failure.connected

            # Without TLS there is a connection, and the request waits its own time.
            err = try AstroQuery.send(transport, ask("http", 1)) catch e; e end
            @test err isa AstroQuery.QueryTimeout && err.connected && err.timeout == 1
            @test occursin("no complete response from", sprint(showerror, err))

            close(silent)
            foreach(close, held)

            # What libcurl says when the name or the address is what takes too long.
            for said in ("Resolving timed out after 30000 milliseconds",
                         "Failed to connect to example.org port 443 after 30002 ms: Timeout was reached")
                response = Downloads.Response("https", "https://example.org/", 0, "", [])
                raised = Downloads.RequestError("https://example.org/", 28, said, response)
                e = AstroQuery.failureof(raised, AstroQuery.Request("GET", "https://example.org/"), 30.0)
                @test e isa AstroQuery.QueryTimeout && !e.connected && e.timeout == 30
            end
        end

        @testset "default: compression" begin
            x = request(server, "/gzip/200")
            @test !has(x.seen[end], "accept-encoding")
        end

        @testset "compressed answers to queries" begin
            transport = AstroQuery.DownloadsTransport()
            ask(path; method = "GET", kw...) = AstroQuery.send(transport,
                AstroQuery.Request(method, Loopback.url(server, path); kw...))
            asked() = header(server.log[end], "accept-encoding")
            plain, packed = Vector{UInt8}(Loopback.PLAIN), Loopback.PACKED

            for r in (ask("/gzip/200"), ask("/gzip/200"; method = "POST", body = "x=1"))
                @test occursin("gzip", asked())
                @test r.body == plain
                @test isempty(AstroQuery.header(r.headers, "content-encoding"))
                @test isempty(AstroQuery.header(r.headers, "content-length"))
            end

            # A request that says what it accepts, a part of a file and HEAD are left alone.
            r = ask("/packed/200"; headers = ["Accept-Encoding" => "identity"])
            @test r.body == packed && asked() == "identity"
            @test AstroQuery.header(r.headers, "content-encoding") == "gzip"
            r = ask("/packed/200"; headers = ["Range" => "bytes=0-99"])
            @test r.body == packed && isempty(asked())
            ask("/gzip/200"; method = "HEAD")
            @test isempty(asked())

            # An encoding that libcurl does not know: the answer is asked for again.
            empty!(server.log)
            @test ask("/misnamed/200").body == plain
            @test length(server.log) == 2 && isempty(asked())
            @test_throws AstroQuery.RemoteServiceError ask("/misnamed/200"; method = "POST",
                                                           body = "x=1")
        end

        @testset "files are saved as the server holds them" begin
            folder = mktempdir()
            url = Loopback.url(server, "/packed/200")
            recording = AstroQuery.RecordTransport(joinpath(folder, "record"))
            for (name, transport) in ("direct" => AstroQuery.DownloadsTransport(),
                                      "recorded" => recording)
                path = download(AstroQuery.Request("GET", url), joinpath(folder, name); transport)
                @test read(path) == Loopback.PACKED
            end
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
                @test endswith(responseheader(x.r, "location"), "/echo")
            end

            x = request(server, "/relative/303"; downloader = AstroQuery.downloader())
            @test responseheader(x.r, "location") == "/echo"

            x = request(server, "/cookieredirect"; downloader = AstroQuery.downloader())
            @test responseheader(x.r, "set-cookie") == "session=abc; Path=/"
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

            default = slow("/stallheaders/25"; downloader = plaindownloader())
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
