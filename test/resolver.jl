# The name resolver, against answers like those of the three Sesame servers.

using SkyCoords: ICRSCoords, GalCoords

sesame(body) = """
    <?xml version="1.0" encoding="UTF-8"?>
    <Sesame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
     xsi:noNamespaceSchemaLocation="https://vizier.cds.unistra.fr/xml/sesame_4x.xsd">
    <Target option="SNV">
      <name>the name</name>
      $body
    </Target>
    </Sesame>
    <!--- ====Done==== -->
    """
const FOUND = sesame("""<Resolver name="Sc=Simbad"><oid>1</oid><jpos>00:42:44.32 +41:16:07.5</jpos>
    <jradeg>10.68470833</jradeg><jdedeg>+41.26875</jdedeg><oname>M  31</oname></Resolver>""")
const NOTFOUND = sesame("<INFO> *** NNNothing found *** </INFO>")
const NOPOSITION = sesame("""<Resolver name="Sc=Simbad"><oname>NAME X</oname></Resolver>""")

"A transport that asks a function for each answer."
struct Answering <: AstroQuery.AbstractTransport
    answers::Function
    sent::Vector{Request}
end
Answering(f) = Answering(f, Request[])
function AstroQuery.send(t::Answering, request::Request)
    push!(t.sent, request)
    status, body = t.answers(request)
    return Response(request.url, status, ["content-type" => "text/plain"], Vector{UInt8}(body))
end

@testset "resolver" begin
    m31(c) = c isa ICRSCoords{Float64} && rad2deg(c.ra) ≈ 10.68470833 && rad2deg(c.dec) ≈ 41.26875
    "Run `f` with `transport` and a cache of its own."
    function with_(f, transport)
        mktempdir() do directory
            withconfig(f; transport, cachedir = directory)
        end
    end
    mirrors = ["https://a.example/sesame/", "https://b.example/sesame", "https://c.example/sesame"]

    @testset "found" begin
        t = scripted((200, [], FOUND))
        with_(t) do
            @test m31(resolve("  M 31 "; mirrors))
            @test string(only(t.sent).url) == "https://a.example/sesame/-oxp/SNV?M%2031"
            @test only(t.sent).timeout == 15
            @test m31(resolve("M 31"; mirrors))          # cached
            @test length(t.sent) == 1
        end
        with_(t) do
            resolve("NGC 1+2&x=y#z"; mirrors, timeout = 30)
            @test string(t.sent[end].url.query) == "NGC%201%2B2%26x%3Dy%23z"
            @test t.sent[end].timeout == 30
            withconfig(() -> resolve("Vega"; mirrors), timeout = 5)
            @test t.sent[end].timeout == 5
        end
    end

    @testset "not found" begin
        for body in (NOTFOUND, NOPOSITION)      # no object, and an object without one
            t = scripted((200, [], body))
            with_(t) do
                err = thrown(() -> resolve("xyzzy"; mirrors))
                @test err isa ResolveError && occursin("\"xyzzy\"", err.message)
                @test length(t.sent) == 1                  # the other mirrors are not asked
                @test_throws ResolveError resolve("xyzzy"; mirrors)
                @test length(t.sent) == 2                  # and it is not cached
            end
        end
    end

    @testset "failover: $what" for (what, status, body) in
            (("server error", 503, ""), ("missing", 404, "no"),
             ("a page in place of an answer", 200, "<html>Down for maintenance</html>"),
             ("broken XML", 200, "<Sesame><Target>"), ("an empty answer", 200, ""),
             ("an error in Sesame", 200, sesame("<INFO>cannot reach the database</INFO>")),
             ("not a number", 200, replace(FOUND, "10.68470833" => "?")))
        t = Answering(r -> r.url.host == "a.example" ? (status, body) : (200, FOUND))
        # The log is checked outside `withconfig`, for Julia 1.10.
        @test_logs (:warn,) with_(t) do
            @test m31(resolve("M 31"; mirrors))
        end
        @test [r.url.host for r in t.sent] == ["a.example", "b.example"]
    end

    @testset "failover: a mirror that does not answer" begin
        t = Answering() do r
            r.url.host == "c.example" || throw(QueryTimeout(string(r.url), r.timeout))
            (200, FOUND)
        end
        @test_logs (:warn,) (:warn,) with_(t) do
            @test m31(resolve("M 31"; mirrors))
        end
        @test length(t.sent) == 3
    end

    @testset "all mirrors fail" begin
        t = scripted((502, ["retry-after" => "0"]))
        err = @test_logs (:warn,) (:warn,) with_(() -> thrown(() -> resolve("M 31"; mirrors)), t)
        @test err isa RemoteServiceError && err.status == 502
        @test length(t.sent) == 5                  # only the last mirror is asked again
    end

    @testset "what is not sent" begin
        t = scripted((200, [], FOUND))
        with_(t) do
            for name in ("", "   ", "M\n31")
                @test_throws InvalidQuery resolve(name; mirrors)
            end
            galactic = GalCoords(0.0, 0.0)
            @test resolve(galactic) == convert(ICRSCoords, galactic)
            @test resolve(ICRSCoords{Float32}(1, 1)) isa ICRSCoords{Float64}
            @test isempty(t.sent)
        end
    end

    @testset "from a recording" begin
        mktempdir() do fixtures
            inner = scripted((200, [], FOUND))
            with_(AstroQuery.RecordTransport(fixtures; inner)) do
                resolve("M 31")
            end
            with_(AstroQuery.ReplayTransport(fixtures)) do
                @test m31(resolve("M 31"))
                @test_throws ReplayError resolve("M 32")
            end
        end
    end

    @test length(AstroQuery.sesamemirrors()) == 3
    @test all(startswith("https://"), AstroQuery.sesamemirrors())
end
