# Retries and the spacing of requests.

using Dates: Dates

# A transport that fails in the given ways first, and then answers.
struct Failing <: AstroQuery.AbstractTransport
    errors::Vector{Exception}
    sent::Vector{Request}
end
Failing(errors::Exception...) = Failing(collect(Exception, errors), Request[])

function AstroQuery.send(t::Failing, request::Request)
    push!(t.sent, request)
    length(t.sent) <= length(t.errors) && throw(t.errors[length(t.sent)])
    return Response(request.url, 200, Pair{String,String}[], Vector{UInt8}("ok"))
end

@testset "retries and spacing" begin
    address = "https://a.example.org/x"
    get_ = Request("GET", address)
    now_ = ["retry-after" => "0"]
    ask(t; request = get_, kw...) = AstroQuery.perform(request; transport = t, kw...)

    @testset "what may be repeated" begin
        for method in ("GET", "HEAD", "OPTIONS", "PUT", "DELETE")
            @test Request(method, address).repeatable
        end
        @test !Request("POST", address).repeatable
        @test Request("POST", address; repeatable = true).repeatable
        @test !Request("GET", address; repeatable = false).repeatable
    end

    @testset "a busy server" begin
        for status in (408, 429, 502, 503, 504)
            t = scripted((status, now_), (200,))
            @test ask(t).status == 200 && length(t.sent) == 2
        end
        t = scripted((503, now_))
        err = thrown(() -> ask(t))
        @test err isa RemoteServiceError && err.status == 503 && length(t.sent) == 3
        t = scripted((503, now_))
        @test ask(t; check = false).status == 503 && length(t.sent) == 3
        for retries in (0, 4)
            t = scripted((503, now_))
            withconfig(() -> thrown(() -> ask(t)); retries)
            @test length(t.sent) == retries + 1
        end
    end

    @testset "what is not tried again" begin
        for status in (400, 404, 500)
            t = scripted((status, now_), (200,))
            @test thrown(() -> ask(t)).status == status && length(t.sent) == 1
        end
        # A server that asks for a long wait is not waited for.
        t = scripted((429, ["retry-after" => "3600"]), (200,))
        @test thrown(() -> ask(t)).status == 429 && length(t.sent) == 1
        # A POST may have done something.
        t = scripted((503, now_), (200,))
        @test thrown(() -> ask(t; request = Request("POST", address))).status == 503
        @test length(t.sent) == 1
        t = scripted((503, now_), (200,))
        @test ask(t; request = Request("POST", address; repeatable = true)).status == 200
        # What a POST was redirected to is only read.
        t = scripted((303, ["location" => address]), (503, now_), (200,))
        @test ask(t; request = Request("POST", address)).status == 200 && length(t.sent) == 3
        t = Failing(QueryTimeout(address, 1.0))
        @test thrown(() -> ask(t)) isa QueryTimeout && length(t.sent) == 1
    end

    @testset "a failed connection" begin
        t = Failing(RemoteServiceError(address, 0, "no route"))
        seconds = @elapsed @test ask(t).status == 200
        @test length(t.sent) == 2 && seconds >= 0.9
    end

    @testset "how long to wait" begin
        @test AstroQuery.retryafter(" 7 ") == 7.0
        @test AstroQuery.retryafter("-1") == 0.0
        @test AstroQuery.retryafter("Wed, 21 Oct 2015 07:28:00 GMT") == 0.0
        later = Dates.now(Dates.UTC) + Dates.Second(30)
        date = Dates.format(later, "e, dd u yyyy HH:MM:SS") * " GMT"
        @test 25 < AstroQuery.retryafter(date) <= 30
        @test AstroQuery.retryafter("") === nothing
        @test AstroQuery.retryafter("soon") === nothing
        @test AstroQuery.retryafter("soon GMT") === nothing
        @test [AstroQuery.pause("", n) for n in 1:3] == [1.0, 2.0, 4.0]
        @test AstroQuery.pause("", 30) == 60.0
        @test AstroQuery.pause("5", 1) == 5.0
        @test AstroQuery.pause("61", 1) === nothing
    end

    @testset "mirrors" begin
        # Only the last is asked again, as another mirror is the better thing to try.
        t = scripted((503, now_))
        mirrors = ["https://a.example.org", "https://b.example.org"]
        err = @test_logs (:warn,) thrown() do
            AstroQuery.trymirrors(mirrors) do url
                ask(t; request = Request("GET", url))
            end
        end
        @test err.status == 503
        @test [r.url.host for r in t.sent] ==
              ["a.example.org"; fill("b.example.org", 3)]
    end

    @testset "spacing" begin
        elapsed(host, interval) = @elapsed AstroQuery.space(host, interval)
        AstroQuery.space("one.invalid", 0.3)
        @test elapsed("two.invalid", 0.3) < 0.2        # another server
        @test elapsed("one.invalid", 0.3) > 0.1
        @test elapsed("one.invalid", 0) < 0.1
        # Tasks that ask at once take their turns.
        seconds = @elapsed @sync for _ in 1:3
            @async AstroQuery.space("three.invalid", 0.2)
        end
        @test seconds >= 0.35
        @test !AstroQuery.continues(get_)
        ranged(r) = Request("GET", address; headers = ["Range" => r])
        @test !AstroQuery.continues(ranged("bytes=0-99"))
        @test AstroQuery.continues(ranged("bytes=100-199"))
    end

    @testset "settings" begin
        @test AstroQuery.currentretries() == 2
        @test withconfig(AstroQuery.currentspacing; spacing = 1) == 1.0
        @test_throws ArgumentError withconfig(() -> nothing; retries = -1)
        @test_throws ArgumentError withconfig(() -> nothing; retries = 1.5)
        @test_throws ArgumentError withconfig(() -> nothing; spacing = -1)
    end

    @testset "the network" begin
        isolated() do home
            server = Loopback.start()
            try
                request = Request("GET", Loopback.url(server, "/echo"); timeout = 10)
                withconfig(spacing = 0.3) do
                    AstroQuery.perform(request)
                    @test (@elapsed AstroQuery.perform(request)) > 0.2
                end
            finally
                Loopback.stop(server)
            end
        end
    end
end
