# The response cache, with a transport that only pretends and a temporary folder.

@testset "cache" begin
    url = "https://example.org/tap/sync"
    cached(; cache = "simbad", kw...) = Request("GET", url; cache, kw...)
    "Perform `request` twice and return how many exchanges that took."
    function exchanges(request, response = (200, ["content-type" => "text/plain"], "data"); kw...)
        t = scripted(response)
        a = AstroQuery.perform(request; transport = t, kw...)
        b = AstroQuery.perform(request; transport = t, kw...)
        @test a.body == b.body && a.status == b.status
        return length(t.sent)
    end
    fresh(f) = mktempdir(directory -> withconfig(() -> f(directory), cachedir = directory))

    @testset "only when asked for" begin
        fresh() do directory
            @test exchanges(Request("GET", url)) == 2
            @test isempty(readdir(directory))
            @test exchanges(cached()) == 1
            @test readdir(directory) == ["simbad"]
        end
    end

    @testset "what comes back" begin
        fresh() do directory
            t = scripted((200, ["content-type" => "text/plain", "set-cookie" => "sid=zzzz9999"], "data"))
            AstroQuery.perform(cached(); transport = t)
            r = AstroQuery.perform(cached(); transport = t)
            @test String(copy(r.body)) == "data" && r.status == 200 && string(r.url) == url
            @test r.headers == ["content-type" => "text/plain"]
            @test !occursin("zzzz9999", files(joinpath(directory, "simbad")))
        end
    end

    @testset "the key is the whole request" begin
        fresh() do _
            t = scripted((200,))
            requests = [cached(), cached(query = (q = 1,)), cached(headers = ["Accept" => "text/csv"]),
                        Request("POST", url; cache = "simbad", form = ["q" => "1"]),
                        Request("POST", url; cache = "simbad", form = ["q" => "2"])]
            foreach(r -> AstroQuery.perform(r; transport = t), [requests; requests])
            @test length(t.sent) == length(requests)
        end
    end

    @testset "never with credentials" begin
        fresh() do directory
            for request in (cached(headers = ["Authorization" => "Bearer t0ken"]),
                            cached(headers = ["Cookie" => "a=b"]),
                            cached(query = (token = "abcd1234",)),
                            cached(secret = ["mine"], query = (mine = "abcd1234",)),
                            Request("GET", "https://me:pw@example.org/x"; cache = "simbad"),
                            Request("POST", url; cache = "simbad", form = ["password" => "hunter22"]))
                @test exchanges(request) == 2
            end
            @test isempty(readdir(directory))
        end
    end

    @testset "errors are not kept" begin
        fresh() do directory
            @test exchanges(cached(), (404, [], "no"); check = false) == 2
            for info in ("<INFO name=\"QUERY_STATUS\" value=\"ERROR\">bad</INFO>",
                         "<INFO value='ERROR' name='QUERY_STATUS'/>")
                @test exchanges(cached(), (200, [], "<VOTABLE><RESOURCE>$info</RESOURCE></VOTABLE>")) == 2
            end
            @test exchanges(cached(); cacheif = r -> false) == 2
            @test isempty(readdir(directory))
            # A truncated result is a result.
            @test exchanges(cached(), (200, [], "<INFO name=\"QUERY_STATUS\" value=\"OVERFLOW\"/>")) == 1
        end
    end

    @testset "settings" begin
        fresh() do directory
            @test withconfig(() -> exchanges(cached()), cache = false) == 2
            @test isempty(readdir(directory))
            t = scripted((200,))
            AstroQuery.perform(cached(); transport = t)
            withconfig(expiry = 0.05) do
                sleep(0.1)
                AstroQuery.perform(cached(); transport = t)
            end
            @test length(t.sent) == 2
            @test_throws ArgumentError withconfig(() -> nothing; expiry = 0)
        end
        @testset "the default folder" begin
            @test isdir(AstroQuery.cachedir())
        end
    end

    @testset "damaged entries" begin
        fresh() do directory
            t = scripted((200, [], "data"))
            AstroQuery.perform(cached(); transport = t)
            body = only(filter(endswith(".body"), readdir(joinpath(directory, "simbad"); join = true)))
            write(body, "da")                                   # not the recorded length
            @test String(AstroQuery.perform(cached(); transport = t).body) == "data"
            write(replace(body, ".body" => ".toml"), "not toml [")
            @test String(AstroQuery.perform(cached(); transport = t).body) == "data"
            @test length(t.sent) == 3
        end
    end

    @testset "recording and replay do not use it" begin
        fresh() do directory
            mktempdir() do fixtures
                inner = scripted((200, [], "data"))
                recorder = AstroQuery.RecordTransport(fixtures; inner)
                AstroQuery.perform(cached(); transport = recorder)
                AstroQuery.perform(cached(); transport = recorder)
                @test length(inner.sent) == 2
                AstroQuery.perform(cached(); transport = AstroQuery.ReplayTransport(fixtures))
                @test isempty(readdir(directory))
            end
        end
    end

    @testset "clearing" begin
        fresh() do directory
            t = scripted((200,))
            for service in ("simbad", "gaia")
                AstroQuery.perform(Request("GET", url; cache = service); transport = t)
            end
            mine = joinpath(directory, "simbad", "notes.txt")
            write(mine, "keep me")
            write(joinpath(directory, "other.txt"), "and me")
            mkdir(joinpath(directory, "empty"))                    # not made by the cache
            write(joinpath(directory, "simbad", "jl_notes"), "mine too")
            write(joinpath(directory, "gaia", "0"^32 * ".body.0123abcd.tmp"), "left over")
            clearcache("simbad")
            @test sort(readdir(joinpath(directory, "simbad"))) == ["jl_notes", "notes.txt"]
            @test length(readdir(joinpath(directory, "gaia"))) == 3
            clearcache()
            @test sort(readdir(directory)) == ["empty", "other.txt", "simbad"]
            @test isfile(mine)
        end
        for name in ("..", ".", "a/b", "a\\b", "", "/tmp")
            @test_throws ArgumentError cached(cache = name)
            @test_throws ArgumentError withconfig(() -> clearcache(name), cachedir = tempdir())
        end
    end
end
