# Making requests. Nothing is sent.

@testset "Request" begin
    r = Request("get", "http://example.org/path")
    @test r.method == "GET" && r.body === nothing && r.timeout == 60

    @testset "query and form" begin
        r = Request("GET", "http://example.org/s?a=1"; query = ["name" => "M 31", "q" => "x&y=z"])
        @test string(r.url) == "http://example.org/s?a=1&name=M%2031&q=x%26y%3Dz"
        r = Request("GET", "http://example.org/s"; query = (n = 5,))
        @test string(r.url) == "http://example.org/s?n=5"

        r = Request("post", "http://example.org/s"; form = ["QUERY" => "SELECT 1", "LANG" => "ADQL"])
        @test String(copy(r.body)) == "QUERY=SELECT%201&LANG=ADQL"
        @test AstroQuery.header(r.headers, "content-type") == "application/x-www-form-urlencoded"
    end

    @testset "multipart" begin
        data = UInt8[0x00, 0xff, 0x0d, 0x0a]
        parts = ["LANG" => "ADQL", "t1" => AstroQuery.FilePart("a\"b.vot", data)]
        r = Request("POST", "http://example.org/s"; multipart = parts)
        content_type = AstroQuery.header(r.headers, "content-type")
        boundary = last(split(content_type, "boundary="))
        @test startswith(content_type, "multipart/form-data; boundary=astroquery-")
        @test r.body == vcat(
            Vector{UInt8}("--$boundary\r\nContent-Disposition: form-data; name=\"LANG\"\r\n\r\nADQL\r\n" *
                          "--$boundary\r\nContent-Disposition: form-data; name=\"t1\"; filename=\"a%22b.vot\"\r\n" *
                          "Content-Type: application/octet-stream\r\n\r\n"),
            data, Vector{UInt8}("\r\n--$boundary--\r\n"))
        # The same parts give the same bytes, so that a recording can be found again.
        @test Request("POST", "http://example.org/s"; multipart = parts).body == r.body
    end

    @testset "rejected" begin
        for url in ("ftp://example.org/a", "file:///etc/passwd", "example.org", "http://",
                    "http://example.org/a b", "http://example.org/\r\nX: 1")
            @test_throws ArgumentError Request("GET", url)
        end
        url = "http://example.org"
        @test_throws ArgumentError Request("GET", url; headers = ["X-A" => "1\r\nX-B: 2"])
        @test_throws ArgumentError Request("GET", url; headers = ["X-A: 1" => "2"])
        @test_throws ArgumentError Request("POST", url; form = ["a" => 1], body = "a=1")
        for timeout in (0, -1, Inf, NaN)
            @test_throws ArgumentError Request("GET", url; timeout)
        end
    end

    @testset "printing hides credentials" begin
        r = Request("GET", "http://user:pass1234@example.org/a;jsessionid=abcd1234?token=abcd5678&q=1&mine=zzzz9999";
                    secret = ["Mine"])
        text = sprint(show, r)
        for hidden in ("pass1234", "abcd1234", "abcd5678", "zzzz9999")
            @test !occursin(hidden, text)
        end
        @test occursin("q=1", text)
        @test !occursin("abcd5678", sprint(show, Response(r.url, 200, [], UInt8[])))
    end
end
