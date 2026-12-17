# Tests of the client of the Atomic Spectra Database of NIST, which replay recorded answers and
# so need no network.

module NistTests
using Test, Tables, Unitful
using AstroQuery: DataAPI, URIs
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that answers each request as `answer` says, and keeps what it was asked.
struct Server{F} <: AstroQuery.AbstractTransport
    answer::F
    status::Int
    asked::Vector{AstroQuery.Request}
end

Server(answer; status = 200) = Server(answer, status, AstroQuery.Request[])
Server(answer::String; status = 200) = Server(_ -> answer; status)

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    body = transport.answer(request)
    return AstroQuery.Response(request.url, transport.status, Pair{String,String}[],
                               Vector{UInt8}(body))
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

# The page that the database answers with where it refuses a query.
refusal(message) = """
<html><head><title>NIST ASD : Input Error</title></head><body>
<h2>Error Message:</h2><hr>
<font color=red>$message</font>
<p>Please check the query.</p></body></html>
"""

# The query that the only request of a server holds, as a dictionary.
function asked(server)
    text = string(only(server.asked).url)
    query = last(split(text, '?'; limit = 2))
    return Dict(URIs.unescapeuri(first(split(p, '='))) => URIs.unescapeuri(last(split(p, '='; limit = 2)))
                for p in split(query, '&'))
end

@testset "Nist" begin
    nist = Nist()

    @testset "construction" begin
        @test nist isa AstroQuery.AbstractService
        @test sprint(show, nist) == "Nist(\"https://physics.nist.gov/cgi-bin/ASD\")"
        @test sprint(show, Nist(mirrors = ["https://example.org/asd"])) == "Nist(\"https://example.org/asd\")"
    end

    @testset "lines" begin
        r = replaying(CALLS.iron)
        @test Tables.istable(r) && length(r.ritz) == 22
        @test propertynames(r) == (:spectrum, :medium, :observed, :ritz, :intensity, :aki, :accuracy,
                                   :lowerenergy, :upperenergy, :lowerconf, :lowerterm, :lowerj,
                                   :upperconf, :upperterm, :upperj, :type, :transition, :reference)
        @test unique(r.spectrum) == ["Fe II"] && unique(r.medium) == ["air"]
        # A line that was not seen has no observed wavelength, and one that has no probability none.
        @test ismissing(r.observed[1]) && r.observed[2] == 500.15574 && count(ismissing, r.observed) == 3
        @test r.ritz[1:3] == [500.07304, 500.15578, 500.19529] && issorted(r.ritz)
        @test r.aki[1:3] == [1800.0, 800000.0, 1.57e8] && ismissing(r.aki[4]) && count(ismissing, r.aki) == 3
        @test r.accuracy[1:4] == ["E", "D+", "B+", ""] && r.intensity[1:4] == ["", "60", "13000", "5"]
        @test r.lowerenergy[1] == 22409.8178 && r.upperenergy[1] == 42401.3198
        @test r.lowerconf[1] == "3d6.(3P2).4s" && r.lowerterm[1] == "b 4P" && r.lowerj[1] == "1/2"
        @test r.upperconf[1] == "3d6.(5D).4p" && r.upperterm[1] == "z 6F*" && r.upperj[1] == "3/2"
        @test r.transition[1] == "T6892c83" && r.reference[1] == "" && r.reference[2] == "L18349c139"
        @test DataAPI.colmetadata(r, :ritz, "unit") == "nm" && DataAPI.colmetadata(r, :aki, "unit") == "s-1"
        @test DataAPI.colmetadata(r, :upperenergy, "unit") == "cm-1"

        r = replaying(CALLS.forbidden)
        @test length(r.ritz) == 2 && sort(unique(r.type)) == ["E2", "M1"]

        # Below 200 nm the wavelengths are those in vacuum.
        r = replaying(CALLS.vacuum)
        @test length(r.ritz) == 10 && unique(r.medium) == ["vac"] && r.ritz[1] == 102.572144677
        @test r.accuracy[1] == "AAA" && r.lowerenergy[1] == 0.0 && !any(ismissing, r.aki)
        @test DataAPI.colmetadata(r, :ritz, "unit") == "nm"

        # Several spectra have the element and the stage in two columns.
        r = replaying(CALLS.several)
        @test length(r.ritz) == 14 && unique(r.spectrum) == ["Fe I", "Fe II"]
        @test r.spectrum[1] == "Fe I" && issorted(r.ritz)

        # No lines is an empty table with all its columns.
        r = replaying(CALLS.none)
        @test Tables.istable(r) && length(r.ritz) == 0 && length(propertynames(r)) == 18
        @test eltype(r.ritz) == Float64 && eltype(r.spectrum) == String
    end

    @testset "levels" begin
        r = replaying(CALLS.hydrogen)
        @test propertynames(r) == (:configuration, :term, :j, :energy, :uncertainty, :flag, :g,
                                   :percentages, :reference)
        @test length(r.energy) == 106
        @test r.configuration[1:3] == ["1s", "2p", "2p"] && r.term[1:3] == ["2S", "2P*", "2P*"]
        @test r.j[1:3] == ["1/2", "1/2", "3/2"] && r.energy[1:3] == [0.0, 82258.9191133, 82259.2850014]
        @test r.uncertainty[1:3] == [1.0e-9, 3.0e-7, 4.0e-7] && r.reference[1:3] == ["", "L15291", "L15291"]
        @test all(ismissing, r.g) && r.percentages[1] == "100"
        # The limit of the series, and the levels that were worked out, with their marks.
        @test r.term[end] == "Limit" && r.j[end] == "---" && r.flag[end] == "()"
        @test r.energy[end] ≈ 109678.77174307
        @test "[]" in r.flag && r.flag[1] == ""
        @test DataAPI.colmetadata(r, :energy, "unit") == "cm-1"
    end

    @testset "what is asked" begin
        server = Server(refusal("No lines are available in ASD with the parameters selected"))
        r = replaying(() -> query(nist, "fe ii"; wavelength = (500u"nm", 0.502u"μm")); transport = server)
        @test length(r.ritz) == 0
        q = asked(server)
        @test startswith(string(only(server.asked).url), "https://physics.nist.gov/cgi-bin/ASD/lines1.pl?")
        @test q["spectra"] == "fe ii" && q["low_w"] == "500.0" && q["upp_w"] == "502.0" && q["unit"] == "1"
        @test q["format"] == "3" && q["output"] == "0" && q["allowed_out"] == "1" && q["forbid_out"] == "1"

        server = Server(refusal("No lines are available in ASD with the parameters selected"))
        replaying(() -> query(nist, " Fe I ; Fe II "; allowed = false); transport = server)
        q = asked(server)
        @test q["spectra"] == "Fe I ; Fe II" && q["low_w"] == "" && q["upp_w"] == ""
        @test !haskey(q, "allowed_out") && q["forbid_out"] == "1"

        server = Server(refusal("No lines are available in ASD with the parameters selected"))
        replaying(() -> levels(nist, "H I"); transport = server)
        @test startswith(string(only(server.asked).url), "https://physics.nist.gov/cgi-bin/ASD/energy1.pl?")
        q = asked(server)
        @test q["spectrum"] == "H I" && q["units"] == "0" && q["format"] == "3" && q["output"] == "0"
    end

    @testset "errors" begin
        err = thrown(CALLS.unknown)
        @test err isa InvalidQuery && occursin("XX is not a valid element symbol", err.message)

        # Where the page is not one that the database writes, the answer is a refusal still.
        err = thrown(() -> query(nist, "H I"); transport = Server("<html>oops</html>"))
        @test err isa InvalidQuery && occursin("refused", err.message)
        err = thrown(() -> query(nist, "H I"); transport = Server(refusal("Invalid wavelength limits")))
        @test err isa InvalidQuery && err.message == "Invalid wavelength limits"
        err = thrown(() -> levels(nist, "H I"); transport = Server(refusal("Unrecognized token (elem).")))
        @test err isa InvalidQuery && err.message == "Unrecognized token (elem)."
        err = thrown(() -> query(nist, "H I"); transport = Server("down"; status = 503))
        @test err isa RemoteServiceError && err.status == 503

        # Nothing is sent for a query that cannot be right.
        for call in (() -> query(nist, ""), () -> query(nist, "Hydrogen"), () -> query(nist, "Fe 2"),
                     () -> query(nist, "H I; "), () -> query(nist, "H I&x=1"), () -> query(nist, "Fe II"; allowed = false, forbidden = false),
                     () -> query(nist, "Fe II"; wavelength = (510u"nm", 500u"nm")),
                     () -> query(nist, "Fe II"; wavelength = (500u"nm", 500u"nm")),
                     () -> query(nist, "Fe II"; wavelength = (-1u"nm", 500u"nm")),
                     () -> query(nist, "Fe II"; wavelength = (1u"s", 2u"s")),
                     () -> query(nist, "Fe II"; wavelength = (500, 510)),
                     () -> query(nist, "Fe II"; wavelength = 500u"nm"),
                     () -> query(nist, "Fe II"; wavelength = (500u"nm", 510u"nm", 520u"nm")),
                     () -> query(nist, "Fe II"; allowed = 1),
                     () -> levels(nist, "Fe I; Fe II"), () -> levels(nist, 5), () -> levels(nist, ""))
            server = Server("")
            @test thrown(call; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
    end

    @testset "spectra" begin
        # The names that the database reads, which the client lets through.
        for name in ("Fe II", "fe ii", "Fe+", "Fe++", "Mg I-III", "Fe I; Fe II", "Fe I, Fe II", "Ne", "H I")
            server = Server(refusal("No lines are available in ASD with the parameters selected"))
            @test length(replaying(() -> query(nist, name); transport = server).ritz) == 0
            @test length(server.asked) == 1
        end
    end
end

end # module
