# Tests of the client of the SVO Filter Profile Service, which replay recorded answers and so
# need no network.

module SvoTests
using Test, Tables
using AstroQuery: VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives every request the same answer, and keeps what it was asked.
struct Server <: AstroQuery.AbstractTransport
    status::Int
    answer::String
    asked::Vector{AstroQuery.Request}
end

Server(answer = ""; status = 200) = Server(status, answer, AstroQuery.Request[])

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

votable(status; said = "", data = "") = """<?xml version="1.0"?><VOTABLE version="1.1">
<INFO name="QUERY_STATUS" value="$status"><DESCRIPTION>$said</DESCRIPTION></INFO>$data</VOTABLE>"""

@testset "SVO" begin
    s = Svo()

    @testset "settings" begin
        @test sprint(show, s) == "Svo(\"https://svo2.cab.inta-csic.es/theory/fps/fps.php\")"
        @test Svo(mirrors = "https://example.org/f").mirrors[1] == "https://example.org/f"
    end

    @testset "passbands" begin
        r = replaying(() -> CALLS.facility(s))
        @test Tables.istable(r) && r.filterID == ["2MASS/2MASS.J", "2MASS/2MASS.H", "2MASS/2MASS.Ks"]
        @test r.WavelengthEff == [12350.0, 16620.0, 21590.0] && all(r.ZeroPoint .> 0)
        @test eltype(r.FWHM) == Float64 && all(==("Vega"), r.MagSys)
        units = Dict(f.name => f.unit for f in VOTable.fields(r))
        @test units["WavelengthEff"] == "Angstrom" && units["ZeroPoint"] == "Jy"

        within = replaying(() -> CALLS.range(s))
        @test within.filterID == ["2MASS/2MASS.H"]

        empty = replaying(() -> CALLS.empty(s))
        @test isempty(empty.filterID) && propertynames(empty) == propertynames(r)
        @test [f.unit for f in VOTable.fields(empty)] == [f.unit for f in VOTable.fields(r)]
    end

    @testset "one filter" begin
        columns = propertynames(replaying(() -> CALLS.facility(s)))
        r = replaying(() -> CALLS.one(s))
        @test r.filterID == ["2MASS/2MASS.J"] && r.ZeroPoint == [1594.0] && r.MagSys == ["Vega"]
        @test propertynames(r) == (columns[1:end-1]..., :components)
        @test ismissing(only(r.Instrument)) && ismissing(only(r.Mag0))
        @test only(r.components) == "Filter + Instrument + Atmosphere"

        r = replaying(() -> CALLS.ab(s))
        @test r.MagSys == ["AB"] && r.ZeroPoint == [3631.0]
    end

    @testset "transmission" begin
        r = replaying(() -> CALLS.curve(s))
        @test propertynames(r) == (:Wavelength, :Transmission) && length(r.Wavelength) == 107
        @test issorted(r.Wavelength) && all(0 .<= r.Transmission .<= 1)
        params = Dict(p.field.name => p.value for p in VOTable.params(r))
        @test params["filterID"] == "2MASS/2MASS.J" && params["WavelengthEff"] == 12350
    end

    @testset "requests" begin
        asked(call) = (t = Server(); thrown(call; transport = t); string(only(t.asked).url))
        url = asked(() -> passbands(s; wavelength = (1u"nm", 2u"mm"), width = [0u"nm", 5u"nm"],
                                    instrument = "NIRCam", system = "Johnson"))
        @test occursin("WavelengthEff_min=10.000000", url) && occursin("WavelengthEff_max=20000000.000000", url)
        @test occursin("WidthEff_max=50.000000", url)
        @test occursin("Instrument=NIRCam", url) && occursin("PhotSystem=Johnson", url)
        url = asked(() -> query(s, "a/b.c"; magsystem = :st))
        @test occursin("PhotCalID=a%2Fb.c%2FST", url) && occursin("VERB=0", url)
        url = asked(() -> transmission(s, "a/b.c"))
        @test occursin("ID=a%2Fb.c", url) && !occursin("VERB", url)

        for call in (() -> passbands(s), () -> passbands(s; facility = " "),
                     () -> passbands(s; facility = 2),
                     () -> passbands(s; wavelength = (1, 2)),
                     () -> passbands(s; wavelength = 1u"nm"),
                     () -> passbands(s; wavelength = (2u"nm", 1u"nm")),
                     () -> passbands(s; width = (1u"nm",)),
                     () -> passbands(s; width = (1u"s", 2u"s")),
                     () -> query(s, "a/b.c"; magsystem = "Johnson"),
                     () -> transmission(s, "a\nb"))
            t = Server()
            @test thrown(call; transport = t) isa InvalidQuery && isempty(t.asked)
        end
    end

    @testset "refusals" begin
        err = thrown(() -> CALLS.none(s))
        @test err isa ResolveError && occursin("Nope/Nope.J", err.message)

        call = () -> passbands(s; facility = "x")
        err = thrown(call; transport = Server(votable("ERROR"; said = "Bad value")))
        @test err isa InvalidQuery && occursin("Bad value", err.message)
        for transport in (Server("busy"; status = 500), Server("<html><body>Down</body></html>"))
            @test thrown(call; transport) isa AstroQuery.RemoteServiceError
        end
        @test thrown(call; transport = Server("nonsense")) isa AstroQuery.TableParseError
        @test thrown(call; transport = Server(votable("OK"))) isa AstroQuery.TableParseError
    end
end
end
