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
        initial, second = follow(Request(method, base; form = ["a" => 1]), to(status, "job/1"))
        @test second.method == next
        @test string(second.url) == "https://a.example.org/tap/job/1"
        kept = next == method && method != "HEAD" || method == "HEAD"
        @test (second.body !== nothing) == kept
        @test isempty(AstroQuery.header(second.headers, "content-type")) == !kept
    end

    @testset "headers of a dropped body" begin
        aboutbody = ["Content-Type" => "text/plain", "Content-Language" => "en",
                      "Content-Location" => "/x", "Content-Encoding" => "identity"]
        request = Request("POST", base; body = "a", headers = [aboutbody; "Accept" => "text/xml"])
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

@testset "redirect to the HTTP form of an HTTPS address" begin
    to_(from, location) = string(AstroQuery.upgraded(AstroQuery.URI(from), AstroQuery.URI(location)))
    @test to_("https://a.org/x", "http://a.org/y?q=1") == "https://a.org/y?q=1"
    @test to_("https://a.org/x", "http://A.org:80/y") == "https://A.org/y"
    @test to_("https://a.org:8443/x", "http://a.org:8443/y") == "https://a.org:8443/y"
    # Another server or port, and what is not from HTTPS to HTTP, are left as they are.
    for (from, location) in (("https://a.org/x", "http://b.org/y"),
            ("https://a.org/x", "http://a.org:8080/y"), ("https://a.org:8443/x", "http://a.org/y"),
            ("http://a.org/x", "http://a.org/y"), ("https://a.org/x", "https://b.org/y"))
        @test to_(from, location) == location
    end

    request = Request("POST", "https://a.org/x"; form = ["a" => 1],
                      headers = ["Authorization" => "Bearer secret"])
    t = scripted(to(303, "http://a.org/y"), (200, [], "done"))
    response = withconfig(() -> AstroQuery.perform(request; upgrade = true), transport = t)
    @test String(response.body) == "done" && string(t.sent[2].url) == "https://a.org/y"
    @test AstroQuery.header(t.sent[2].headers, "authorization") == "Bearer secret"
    # Without it the redirect is refused, and it is never made to another server over HTTP.
    for (location, upgrade) in (("http://a.org/y", false), ("http://b.org/y", true))
        t = scripted(to(303, location))
        err = thrown(() -> withconfig(() -> AstroQuery.perform(request; upgrade), transport = t))
        @test err isa RemoteServiceError && length(t.sent) == 1
    end
    t = scripted(to(303, "http://b.org/y"))
    response = withconfig(() -> AstroQuery.perform(request; redirect = false), transport = t)
    @test response.status == 303 && length(t.sent) == 1
end
