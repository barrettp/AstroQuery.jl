# The redirect rules, with a transport that only pretends.

follow(request, responses...) = begin
    t = scripted(responses..., (200,))
    AstroQuery.perform(request; transport = t)
    t.sent
end

@testset "redirects" begin
    base = "https://a.example.org/tap/async"

    @testset "$status after $method gives $next" for (status, method, next) in (
            (301, "POST", "GET"), (302, "POST", "GET"), (303, "POST", "GET"), (303, "PUT", "GET"),
            (303, "HEAD", "HEAD"), (301, "PUT", "PUT"), (307, "POST", "POST"), (308, "POST", "POST"),
            (302, "DELETE", "DELETE"))
        first_, second = follow(Request(method, base; form = ["a" => 1]), to(status, "job/1"))
        @test second.method == next
        @test string(second.url) == "https://a.example.org/tap/job/1"
        kept = next == method && method != "HEAD" || method == "HEAD"
        @test (second.body !== nothing) == kept
        @test isempty(AstroQuery.header(second.headers, "content-type")) == !kept
    end

    @testset "headers of a dropped body" begin
        about_body = ["Content-Type" => "text/plain", "Content-Language" => "en",
                      "Content-Location" => "/x", "Content-Encoding" => "identity"]
        request = Request("POST", base; body = "a", headers = [about_body; "Accept" => "text/xml"])
        second = follow(request, to(302, "/y"))[2]
        @test [first(h) for h in second.headers if first(h) != "User-Agent"] == ["Accept"]
        @test length(follow(request, to(307, "/y"))[2].headers) == 6   # with the User-Agent
    end

    secrets = ["Authorization" => "Bearer t0ken", "Cookie" => "a=1", "X-Api-Key" => "k3y",
               "X-Mine" => "m1ne", "Accept" => "text/xml"]
    names(r) = sort!([lowercase(first(h)) for h in r.headers if lowercase(first(h)) != "user-agent"])

    @testset "credentials stay on the same server" begin
        request = Request("GET", base; headers = secrets, secret = ["X-Mine"])
        @test length(names(follow(request, to(302, "/other"))[2])) == 5
        for location in ("https://b.example.org/x", "https://a.example.org:8443/x", "//evil.example.net/x")
            @test names(follow(request, to(302, location))[2]) == ["accept"]
        end
        # Once dropped, they do not come back.
        sent = follow(request, to(302, "https://b.example.org/x"), to(302, "https://a.example.org/y"))
        @test names(sent[3]) == ["accept"]

        plain = Request("GET", "http://a.example.org/x"; headers = secrets, secret = ["X-Mine"])
        @test length(names(follow(plain, to(301, "https://a.example.org/x"))[2])) == 5
    end

    @testset "a body with credentials stays too" begin
        request = Request("POST", base; form = ["user" => "u", "password" => "hunter22"])
        @test follow(request, to(307, "/login"))[2].body == request.body
        err = thrown(() -> follow(request, to(307, "https://b.example.org/login")))
        @test err isa RemoteServiceError && occursin("holds credentials", err.message)
        @test !occursin("hunter22", sprint(showerror, err))
        # After a 303 the body is not sent at all.
        @test follow(request, to(303, "https://b.example.org/done"))[2].body === nothing
    end

    @testset "refused" begin
        for location in ("http://a.example.org/x", "file:///etc/passwd", "ftp://a.example.org/x")
            t = scripted(to(302, location))
            @test_throws RemoteServiceError AstroQuery.perform(Request("GET", base); transport = t)
            @test length(t.sent) == 1
        end
        t = scripted(to(302, "/again"))
        err = thrown(() -> AstroQuery.perform(Request("GET", base); transport = t))
        @test err isa RemoteServiceError && occursin("more than 20 redirects", err.message)
        @test length(t.sent) == 21
    end

    @testset "other responses" begin
        @test follow(Request("GET", base), to(302, "/a b"))[2].url.path == "/a%20b"
        t = scripted((304,))   # no Location
        @test AstroQuery.perform(Request("GET", base); transport = t).status == 304
    end

    @testset "cookies" begin
        set = ["location" => "/b", "set-cookie" => "sid=abc; Path=/; HttpOnly"]
        sent = follow(Request("GET", base), (303, set))
        @test AstroQuery.header(sent[2].headers, "cookie") == "sid=abc"
        sent = follow(Request("GET", base; headers = ["Cookie" => "mine=1"]), (303, set))
        @test AstroQuery.header(sent[2].headers, "cookie") == "mine=1; sid=abc"
        sent = follow(Request("GET", base), (303, set), to(302, "https://b.example.org/x"))
        @test isempty(AstroQuery.header(sent[3].headers, "cookie"))
        # Not kept for the next request.
        @test isempty(AstroQuery.header(follow(Request("GET", base))[1].headers, "cookie"))
    end
end
