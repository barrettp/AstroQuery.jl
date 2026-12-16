# Tests of the Small-Body Database client, which replay recorded answers and so need no
# network.

module SbdbTests
using Test, Tables
using AstroQuery: DataAPI, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives every request the same answer, and keeps what it was asked.
struct Server <: AstroQuery.AbstractTransport
    status::Int
    answer::String
    asked::Vector{AstroQuery.Request}
end

Server(answer = "{}"; status = 200) = Server(status, answer, AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    return AstroQuery.Response(request.url, transport.status, Pair{String,String}[],
                               Vector{UInt8}(transport.answer))
end

replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false, retries = 0)

# What a call throws, to read its message.
function thrown(call; transport = REPLAY)
    try
        replaying(call; transport)
    catch err
        return err
    end
    return nothing
end

@testset "SBDB" begin
    s = Sbdb()
    value(r, name) = r.value[findfirst(==(name), r.name)]

    @testset "settings" begin
        @test sprint(show, s) == "Sbdb(\"https://ssd-api.jpl.nasa.gov/sbdb.api\")"
        @test Sbdb(mirrors = "https://example.org/s").mirrors[1] == "https://example.org/s"
    end

    @testset "bodies" begin
        r = replaying(() -> CALLS.object(s))
        @test propertynames(r) == (:fullname, :des, :spkid, :kind, :class, :neo, :pha, :moid,
                                   :n_obs_used, :data_arc, :first_obs, :last_obs,
                                   :condition_code)
        @test Tables.istable(r) && r.des == ["433"] && r.class == ["AMO"]
        @test r.neo == [true] && r.pha == [false] && 0.14 < only(r.moid) < 0.16

        r = replaying(() -> CALLS.comet(s))
        @test r.des == ["1995 O1"] && r.kind == ["cu"] && occursin("Hale-Bopp", only(r.fullname))
        @test r.neo == [false]
    end

    @testset "elements" begin
        r = replaying(() -> CALLS.elements(s))
        @test propertynames(r) == (:name, :value, :sigma, :units, :title)
        @test all(in(r.name), ["e", "a", "q", "i", "om", "w", "ma", "tp", "per", "n", "ad", "epoch"])
        @test value(r, "q") ≈ value(r, "a") * (1 - value(r, "e"))
        @test value(r, "epoch") > 2.4e6 && r.units[findfirst(==("a"), r.name)] == "au"
        @test ismissing(r.sigma[end]) && !ismissing(r.sigma[1])

        r = replaying(() -> CALLS.hyperbola(s))
        @test value(r, "e") > 1 && ismissing(value(r, "per")) && ismissing(value(r, "ad"))
    end

    @testset "properties" begin
        r = replaying(() -> CALLS.properties(s))
        @test propertynames(r) == (:name, :value, :sigma, :units, :title, :ref)
        @test value(r, "extent") == "34.4x11.2x11.2" && parse(Float64, value(r, "H")) > 10
        @test all(!isempty, r.ref)

        answer = """{"object":{"des":"x"}}"""
        r = replaying(() -> properties(s, "x"); transport = Server(answer))
        @test isempty(r.name)
        r = replaying(() -> elements(s, "x"); transport = Server(answer))
        @test r.name == ["epoch"] && ismissing(only(r.value))
        r = replaying(() -> query(s, "x"); transport = Server(answer))
        @test r.des == ["x"] && ismissing(only(r.moid)) && ismissing(only(r.neo)) && r.class == [""]
    end

    @testset "requests" begin
        transport = Server()
        thrown(() -> properties(s, 433); transport)
        url = string(only(transport.asked).url)
        @test occursin("sstr=433", url) && occursin("full-prec=true", url) && occursin("phys-par=1", url)

        for call in (() -> query(s, " "), () -> elements(s, 1.5), () -> properties(s, "a\nb"))
            transport = Server()
            @test thrown(call; transport) isa InvalidQuery && isempty(transport.asked)
        end
    end

    @testset "refusals" begin
        err = thrown(() -> CALLS.none(s))
        @test err isa ResolveError && occursin("nosuchthing", err.message)
        err = thrown(() -> CALLS.several(s))
        @test err isa ResolveError && occursin("3351 Smith", err.message) && occursin("2019 K7", err.message)

        call = () -> query(s, "x")
        err = thrown(call; transport = Server("""{"message":"invalid value","code":"400"}"""; status = 400))
        @test err isa InvalidQuery && occursin("invalid value", err.message)
        for transport in (Server("busy"; status = 500), Server("<html>Down</html>"), Server("[1]"))
            @test thrown(call; transport) isa AstroQuery.RemoteServiceError
        end
    end
end
end
