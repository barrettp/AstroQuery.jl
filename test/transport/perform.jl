# Requests made over the network, to the server on this machine.

using Preferences: set_preferences!, delete_preferences!
using Sockets: Sockets

isolated() do home
    server = Loopback.start()
    url(path; kw...) = Loopback.url(server, path; kw...)
    last_seen() = server.log[end]
    try
        @testset "perform" begin
            r = AstroQuery.perform(Request("GET", url("/echo"); query = ["q" => "M 31"]))
            @test r.status == 200 && String(copy(r.body)) == "ok"
            @test last_seen().target == "/echo?q=M%2031"
            @test startswith(header(last_seen(), "user-agent"), "AstroQuery.jl/0.1")
            AstroQuery.perform(Request("GET", url("/echo"); headers = ["User-Agent" => "mine"]))
            @test header(last_seen(), "user-agent") == "mine"

            @testset "bodies" begin
                AstroQuery.perform(Request("POST", url("/echo"); form = ["a" => "1 2"]))
                @test String(copy(last_seen().body)) == "a=1%202"
                @test header(last_seen(), "content-type") == "application/x-www-form-urlencoded"
                @test !has(last_seen(), "expect")

                request = Request("POST", url("/echo");
                                  multipart = ["t" => AstroQuery.FilePart("t.bin", rand(UInt8, 2_000_000))])
                AstroQuery.perform(request)
                @test last_seen().body == request.body

                AstroQuery.perform(Request("POST", url("/echo")))
                @test header(last_seen(), "content-length") == "0"
                AstroQuery.perform(Request("DELETE", url("/echo")))
                @test last_seen().method == "DELETE"
                @test isempty(AstroQuery.perform(Request("HEAD", url("/echo"))).body)
            end

            @testset "redirects" begin
                empty!(server.log)
                r = AstroQuery.perform(Request("POST", url("/redirect/303"); form = ["a" => 1]))
                @test r.status == 200 && r.url.path == "/echo"
                @test [s.method for s in server.log] == ["POST", "GET"]

                AstroQuery.perform(Request("GET", url("/cross/302");
                    headers = ["Authorization" => "Bearer t0ken", "X-Api-Key" => "k3y"]))
                @test !has(last_seen(), "authorization") && !has(last_seen(), "x-api-key")

                AstroQuery.perform(Request("GET", url("/cookieredirect")))
                @test header(last_seen(), "cookie") == "session=abc"
            end

            @testset "errors" begin
                request = Request("GET", url("/status/404"); query = ["token" => "abcd1234"],
                                  headers = ["Authorization" => "Bearer s3cr3t-value"])
                err = thrown(() -> AstroQuery.perform(request))
                @test err isa RemoteServiceError && err isa AstroQueryError
                @test err.status == 404
                @test startswith(err.message, "you are ")
                text = sprint(showerror, err)
                @test occursin("HTTP status 404", text)
                @test !occursin("s3cr3t-value", text) && !occursin("abcd1234", text)
                @test AstroQuery.perform(request; check = false).status == 404

                # A port on which nothing listens.
                port, socket = Sockets.listenany(Sockets.ip"127.0.0.1", 9000)
                close(socket)
                err = thrown(() -> AstroQuery.perform(Request("GET", "http://127.0.0.1:$port/?token=abcd1234")))
                @test err isa RemoteServiceError && err.status == 0 && !isempty(err.message)
                @test !occursin("abcd1234", sprint(showerror, err))
            end

            @testset "timeout" begin
                err = thrown(() -> AstroQuery.perform(Request("GET", url("/stallheaders/8"); timeout = 1)))
                @test err isa QueryTimeout && err.timeout == 1
                @test occursin("in 1.0 s", sprint(showerror, err))
            end

            @testset "logging" begin
                logs, _ = Test.collect_test_logs(min_level = Base.CoreLogging.Debug) do
                    AstroQuery.perform(Request("POST", url("/echo"); query = ["token" => "abcd1234"],
                        form = ["password" => "hunter22"], headers = ["Authorization" => "Bearer s3cr3t-value"]))
                end
                ours = filter(l -> startswith(l.message, "AstroQuery"), logs)
                @test [l.message for l in ours] == ["AstroQuery request", "AstroQuery response"]
                text = join((string(l.kwargs) for l in ours))
                @test occursin("REDACTED", text) && occursin("200", text)
                for hidden in ("abcd1234", "hunter22", "s3cr3t-value")
                    @test !occursin(hidden, text)
                end
            end
        end

        @testset "configuration" begin
            timeout() = Request("GET", "http://example.org").timeout
            @test timeout() == 60
            with_config(timeout = 300) do
                @test timeout() == 300
                @test fetch(@async timeout()) == 300        # tasks started here too
                with_config(() -> (@test timeout() == 5), timeout = 5)
                @test Request("GET", "http://example.org"; timeout = 2).timeout == 2
            end
            @test timeout() == 60
            @test_throws ArgumentError with_config(() -> nothing; timeout = 0)

            t = scripted((200,))
            with_config(() -> AstroQuery.perform(Request("GET", "http://example.org")); transport = t)
            @test length(t.sent) == 1

            try
                set_preferences!(AstroQuery, "timeout" => 12.5; force = true)
                @test timeout() == 12.5
                with_config(() -> (@test timeout() == 3), timeout = 3)
            finally
                delete_preferences!(AstroQuery, "timeout"; force = true)
            end
            @test timeout() == 60
        end
    finally
        Loopback.stop(server)
    end
end
