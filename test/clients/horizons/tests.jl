# Tests of the Horizons client, which replay recorded answers and so need no network.

module HorizonsTests
using Test, Tables
using AstroQuery: DataAPI, VOTable, URIs
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives every request the same answer, and keeps what it was asked.
struct Server <: AstroQuery.AbstractTransport
    status::Int
    answer::String
    asked::Vector{AstroQuery.Request}
end

Server(answer = "nothing"; status = 200) = Server(status, answer, AstroQuery.Request[])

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

# The parameters of each request that a call makes, of a Horizons that answers with a table.
function asked(call; names = "JDTDB, X,", row = "1.0, 2.0,")
    answer = "API VERSION: 1.2\n*****\n $names\n*****\n\$\$SOE\n$row\n\$\$EOE\n"
    transport = Server(answer)
    replaying(call; transport)
    return map(transport.asked) do request
        query = split(string(request.url), '?'; limit = 2)[2]
        Dict(map(split(query, '&')) do pair
            name, value = split(pair, '='; limit = 2)
            String(name) => AstroQuery.URIs.unescapeuri(value)
        end)
    end
end

unit(r, name) = only(f.unit for f in VOTable.fields(r) if f.name == name)

@testset "Horizons" begin
    h = Horizons()

    @testset "settings" begin
        @test sprint(show, h) == "Horizons(\"https://ssd.jpl.nasa.gov/api/horizons.api\")"
        @test Horizons(mirrors = "https://example.org/h").mirrors[1] == "https://example.org/h"
    end

    @testset "ephemeris" begin
        r = replaying(() -> CALLS.span(h))
        @test propertynames(r) == (:target, :time, :jd, :sun, :moon, :RA, :DEC, :APmag, :Sbrt,
                                   :r, :rdot, :delta, :deldot, :SOT, :lead, :STO)
        @test Tables.istable(r) && length(r.time) == 3 && all(==("Mars (499)"), r.target)
        @test DateTime.(r.time) == DateTime(2027, 1, 1):Day(1):DateTime(2027, 1, 3)
        @test r.jd == [2461406.5, 2461407.5, 2461408.5]
        @test all(x -> 162 < x < 163, r.RA) && all(x -> 10 < x < 12, r.DEC)
        @test unit(r, "RA") == "deg" && unit(r, "r") == "AU" && unit(r, "rdot") == "km.s-1"
        @test all(in(("/L", "/T")), r.lead)

        r = replaying(() -> CALLS.site(h))
        @test r.time == ["2027-01-01T06:00:00.000"]

        # Every quantity: names of letters and digits, and missing for what is not known.
        r = replaying(() -> CALLS.comet(h))
        names = String.(propertynames(r))
        @test length(names) > 70 && allunique(names) && all(n -> all(c -> isletter(c) || isdigit(c), n), names)
        @test all(in(names), ["RAapp", "DECapp", "Elevapp", "Tmag", "lighttime", "Cnst", "amass"])
        @test r.target == ["1P/Halley"] && r.sun == ["*"] && r.moon == ["m"] && ismissing(only(r.magex))

        r = replaying(() -> CALLS.hours(h))
        @test propertynames(r) == (:target, :time, :jd, :sun, :moon, :RA, :DEC)
        @test r.time == ["2025-11-21T00:00:00.000", "2025-11-21T03:00:00.000",
                         "2025-11-21T06:00:00.000"]
    end

    @testset "vectors and elements" begin
        r = replaying(() -> CALLS.vectors(h))
        @test propertynames(r) == (:target, :jd, :time, :X, :Y, :Z, :VX, :VY, :VZ, :LT, :RG, :RR)
        @test r.jd == [EPOCH + i for i in 0:59] && r.time[1] == "2025-11-21T00:00:00.000"
        @test all(i -> r.RG[i] ≈ hypot(r.X[i], r.Y[i], r.Z[i]), 1:60)
        @test unit(r, "X") == "AU" && unit(r, "VX") == "AU.d-1" && unit(r, "LT") == "d"

        r = replaying(() -> CALLS.kilometres(h))
        @test unit(r, "X") == "km" && unit(r, "VX") == "km.s-1" && unit(r, "LT") == "s"
        @test 6e5 < only(r.RG) < 7e5    # Europa from Jupiter

        r = replaying(() -> CALLS.elements(h))
        @test propertynames(r) == (:target, :jd, :time, :EC, :QR, :IN, :OM, :W, :Tp, :N, :MA,
                                   :TA, :A, :AD, :PR)
        @test startswith(only(r.target), "1 Ceres") && 0.07 < only(r.EC) < 0.09
        @test only(r.QR) ≈ only(r.A) * (1 - only(r.EC))
        @test unit(r, "A") == "AU" && unit(r, "IN") == "deg" && unit(r, "PR") == "d"
    end

    @testset "requests" begin
        p = only(asked(() -> vectors(h, "499"; times = EPOCH)))
        @test p["COMMAND"] == "'499'" && p["EPHEM_TYPE"] == "'VECTORS'" && p["CENTER"] == "'500@10'"
        @test p["TLIST"] == "'2461000.500000000'" && p["OUT_UNITS"] == "'AU-D'"
        @test p["REF_PLANE"] == "'ECLIPTIC'" && p["format"] == "text"

        p = only(asked(() -> ephemeris(h, 499; center = SITE, times = DateTime(2000, 1, 1, 12))))
        @test p["CENTER"] == "'coord@399'" && p["COORD_TYPE"] == "GEODETIC"
        @test p["SITE_COORD"] == "'-155.470000000,19.820000000,4.200000000'"
        @test p["TLIST"] == "'2451545.000000000'" && p["QUANTITIES"] == "'1,9,19,20,23,24'"

        p = only(asked(() -> ephemeris(h, "499"; start = Date(2027, 1, 1), stop = "2027-02-01",
                                       step = Week(1), quantities = 4)))
        @test p["START_TIME"] == "'2027-01-01 00:00:00.000'" && p["STOP_TIME"] == "'2027-02-01'"
        @test p["STEP_SIZE"] == "'7 d'" && p["QUANTITIES"] == "'4'" && !haskey(p, "TLIST")

        for (step, words) in (Minute(10) => "10 m", Hour(2) => "2 h", Month(1) => "1 mo",
                              Year(1) => "1 y", 20 => "20", "5 m" => "5 m")
            p = only(asked(() -> vectors(h, "499"; start = EPOCH, stop = EPOCH + 1, step)))
            @test p["STEP_SIZE"] == "'$words'" && p["START_TIME"] == "'JD2461000.500000000'"
        end

        # With no time the time is now, and many times take several requests.
        p = only(asked(() -> vectors(h, "499")))
        @test parse(Float64, strip(p["TLIST"], '\'')) > 2461000
        @test length(asked(() -> vectors(h, "499"; times = EPOCH .+ (1:120)))) == 3
    end

    @testset "wrong requests" begin
        t = EPOCH
        for call in (() -> vectors(h, "4'99"; times = t), () -> vectors(h, ""; times = t),
                     () -> vectors(h, 1.5; times = t), () -> vectors(h, "499"; times = Float64[]),
                     () -> vectors(h, "499"; times = "now"),
                     () -> vectors(h, "499"; times = t, start = t),
                     () -> vectors(h, "499"; start = t), () -> vectors(h, "499"; step = Day(1)),
                     () -> vectors(h, "499"; start = t, stop = t + 1, step = Second(1)),
                     () -> vectors(h, "499"; start = t, stop = t + 1, step = Day(0)),
                     () -> vectors(h, "499"; times = t, units = "pc"),
                     () -> vectors(h, "499"; times = t, plane = :galactic),
                     () -> vectors(h, "499"; times = t, center = 10),
                     () -> ephemeris(h, "499"; times = t, center = (lon = 1, lat = 2)),
                     () -> ephemeris(h, "499"; times = t, center = (lon = 1u"°",)),
                     () -> ephemeris(h, "499"; times = t, center = (lon = 1u"m", lat = 1u"°")),
                     () -> ephemeris(h, "499"; times = t, quantities = Int[]))
            transport = Server()
            @test thrown(call; transport) isa InvalidQuery && isempty(transport.asked)
        end
    end

    @testset "refusals" begin
        err = thrown(() -> CALLS.ambiguous(h))
        @test err isa ResolveError && occursin("499", err.message) && occursin("Mars", err.message)
        err = thrown(() -> CALLS.apparitions(h))
        @test err isa ResolveError && occursin("90000001", err.message) && occursin("...", err.message)
        err = thrown(() -> CALLS.unknown(h))
        @test err isa ResolveError && occursin("knows no body", err.message)
        err = thrown(() -> CALLS.late(h))
        @test err isa InvalidQuery && occursin("No ephemeris", err.message)
        err = thrown(() -> CALLS.nosite(h))
        @test err isa InvalidQuery && occursin("No site matches", err.message)

        call = () -> vectors(h, "499"; times = EPOCH)
        transport = Server("API ERROR: HTTP code 400\nAPI MESSAGE: bad parameter\n"; status = 400)
        err = thrown(call; transport)
        @test err isa InvalidQuery && occursin("bad parameter", err.message)
        for transport in (Server("busy"; status = 500), Server("<html>Down</html>"),
                          Server("API VERSION: 1.2\n\$\$SOE\n\$\$EOE\n"),
                          Server("API VERSION: 1.2\n*\n JDTDB, X,\n*\n\$\$SOE\n1.0,\n\$\$EOE\n"))
            @test thrown(call; transport) isa AstroQuery.RemoteServiceError
        end
    end

    @testset "values" begin
        answer = "API VERSION: 1.2\n*\n Date__(UT)__HR:MN, , APmag, vis.,\n*\n\$\$SOE\n" *
                 " b2000-Jan-01 00:00, , n.a., *,\n 2000-Feb-02 01:02, , 1.5, -,\n\$\$EOE\n"
        r = replaying(() -> ephemeris(h, "499"; times = EPOCH); transport = Server(answer))
        @test r.time == ["b2000-Jan-01 00:00", "2000-02-02T01:02:00.000"]
        @test isequal(r.APmag, [missing, 1.5]) && r.vis == ["*", "-"] && r.sun == ["", ""]
        @test r.target == ["", ""]
    end
end
end
