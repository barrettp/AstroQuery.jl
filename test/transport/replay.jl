# Recording responses and playing them back.

files(directory) = join((read(joinpath(directory, f), String) for f in readdir(directory)), "\n")

@testset "record and replay" begin
    @testset "from a server" begin
        mktempdir() do directory
            isolated() do home
                server = Loopback.start()
                request(token) = Request("GET", Loopback.url(server, "/status/200"); query = ["token" => token],
                                         headers = ["Authorization" => "Bearer $token"])
                recorder = AstroQuery.RecordTransport(directory)
                live = AstroQuery.perform(request("first-token"); transport = recorder)
                Loopback.stop(server)
                @test occursin("first-token", String(copy(live.body)))

                written = files(directory)
                @test !occursin("first-token", written)
                @test !occursin("10.1.2.3", written)
                @test !occursin("x-client", written)

                # Without the server, and without knowing the token.
                replayed = AstroQuery.perform(request("other-token"); transport = AstroQuery.ReplayTransport(directory))
                @test replayed.status == 200
                @test String(copy(replayed.body)) == "you are 0.0.0.0 and sent REDACTED"
                @test AstroQuery.header(replayed.headers, "content-type") == "text/plain"
            end
        end
    end

    @testset "redirects, bytes and missing recordings" begin
        mktempdir() do directory
            binary = UInt8[0x00, 0x0a, 0xff, 0x31, 0x2e, 0x32, 0x2e, 0x33, 0x2e, 0x34]
            inner = scripted((303, ["location" => "/result?token=abcd1234", "set-cookie" => "sid=zzzz9999"]),
                             (200, ["content-type" => "application/fits"], binary))
            request = Request("POST", "http://example.org/run"; form = ["password" => "hunter22", "n" => 1])
            AstroQuery.perform(request; transport = AstroQuery.RecordTransport(directory; inner))
            written = join((String(read(joinpath(directory, f))) for f in readdir(directory) if endswith(f, ".toml")))
            @test !occursin("abcd1234", written) && !occursin("zzzz9999", written)

            replay = AstroQuery.ReplayTransport(directory)
            @test AstroQuery.perform(request; transport = replay).body == binary
            other = Request("POST", "http://example.org/run"; form = ["password" => "different", "n" => 1])
            @test AstroQuery.perform(other; transport = replay).body == binary

            missing_ = Request("POST", "http://example.org/run"; form = ["password" => "hunter22", "n" => 2])
            err = thrown(() -> AstroQuery.perform(missing_; transport = replay))
            @test err isa ReplayError && err.method == "POST"
            @test occursin("no recorded response", sprint(showerror, err))
        end
    end

    @testset "addresses" begin
        scrub = AstroQuery.scrub_addresses
        @test scrub("from 192.168.10.4.") == "from 0.0.0.0."
        @test scrub("from 2001:db8:85a3:8d3:1319:8a2e:370:7348!") == "from ::!"
        @test scrub("from 2001:db8::8a2e:370:7334") == "from ::"
        @test scrub("from fe80::1") == "from ::"
        for harmless in ("12:34:56.7 -12:34:56", "version 1.2.3", "std::string", "1.5 2.25")
            @test scrub(harmless) == harmless
        end
    end
end
