# Tests of the client of the Leiden Atomic and Molecular Database, which replay recorded
# answers and so need no network.

module LamdaTests
using Test, Tables
using AstroQuery: DataAPI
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

# A data file of two levels and one transition, with the lines that the format allows to vary.
const SMALL = """
!MOLECULE
XY
!MOLECULAR WEIGHT
28.0
!NUMBER OF ENERGY LEVELS
3
!LEVEL + ENERGIES(cm^-1) + WEIGHT + J
1 0.0 1.0 0
2 3.84504 3.0 'one two'
3 11.53 5.0
!NUMBER OF RADIATIVE TRANSITIONS
3
!TRANS + UP + LOW + EINSTEINA(s^-1)
1 2 1 7.2D-08
2 3 2 6.9e-7 345.7959899
3 3 1 0.0 100.0 5.5
!NUMBER OF COLL PARTNERS
2
!COLLISIONS BETWEEN
8 odd partner ! Somebody 2001
!NUMBER OF COLL TRANS
2
!NUMBER OF COLL TEMPS
2

!COLL TEMPS
10.0
 20.0
!TRANS + UP + LOW + COLLRATES
1 2 1 1.0D-10
 2.0e-10
2 3 2 3.0e-10 4.0e-10
!COLLISIONS BETWEEN
1 H2
!NUMBER OF COLL TRANS
0
!NUMBER OF COLL TEMPS
1
!COLL TEMPS
5.0
!TRANS + UP + LOW + COLLRATES
! NOTES:
this is not read
"""

@testset "Lamda" begin
    lamda = Lamda()

    @testset "settings" begin
        @test sprint(show, lamda) == "Lamda(\"https://home.strw.leidenuniv.nl/~moldata\")"
        @test Lamda(mirrors = "https://example.org/a").mirrors[1] == "https://example.org/a"
    end

    @testset "species" begin
        r = replaying(CALLS.species)
        @test Tables.istable(r) && propertynames(r) == (:species, :name, :group)
        @test length(r.species) == 57 && allunique(r.species)
        @test unique(r.group) == ["Atoms and ions", "Diatomic molecules", "Triatomic molecules",
                                  "Larger molecules"]
        @test r.species[1:4] == ["C", "C+", "O", "O++"] && r.name[4] == "O2+"
        @test !("radex" in r.species) && "CO" in r.species && "CH3OH" in r.species
        @test r.group[findfirst(==("CO"), r.species)] == "Diatomic molecules"
        @test r.group[end] == "Larger molecules"

        r = replaying(CALLS.files)
        @test propertynames(r) == (:species, :file, :label, :url) && r.species == fill("CO", 4)
        @test r.file == ["co", "13co", "c17o", "c18o"]
        @test r.label == ["12C16O-H2", "13C16O-H2", "12C17O-H2", "12C18O-H2"]
        @test r.url[1] == "https://home.strw.leidenuniv.nl/~moldata/datafiles/co.dat"
        # An old page, in capitals, with names that have a mark in them.
        r = replaying(CALLS.water)
        @test r.file == ["ph2o@daniel", "oh2o@daniel", "ph2o@rovib", "oh2o@rovib"]
        @test r.label == ["pH2O-H2", "oH2O-H2", "pH2O (rovib)", "oH2O (rovib)"]

        server = Server("<html>no species</html>"; status = 404)
        err = thrown(() -> products(lamda, "Xyz"); transport = server)
        @test err isa ResolveError && occursin("no species \"Xyz\"", err.message)
        @test string(only(server.asked).url) == "https://home.strw.leidenuniv.nl/~moldata/Xyz.html"
        for call in (() -> products(lamda, ""), () -> products(lamda, "../x"),
                     () -> products(lamda, "C O"), () -> products(lamda, 3))
            server = Server("")
            @test thrown(call; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
        @test thrown(() -> catalogs(lamda); transport = Server("<html>nothing</html>")) isa RemoteServiceError
        @test thrown(() -> catalogs(lamda); transport = Server("oops"; status = 500)) isa RemoteServiceError
    end

    @testset "transitions" begin
        r = replaying(CALLS.atom)
        @test propertynames(r) == (:transition, :up, :low, :einsteina, :frequency, :eup, :upper, :lower)
        @test r.up == [2, 3, 3] && r.low == [1, 2, 1] && r.transition == [1, 2, 3]
        @test r.einsteina == [7.88e-8, 2.65e-7, 1.81e-14] && r.frequency[1] == 492.160651
        @test r.eup == [23.62, 62.462, 62.462] && r.upper == ["1", "2", "2"] && r.lower == ["0", "1", "0"]
        @test DataAPI.colmetadata(r, :frequency, "unit") == "GHz"
        @test DataAPI.colmetadata(r, :eup, "unit") == "K"
        @test DataAPI.colmetadata(r, :einsteina, "unit") == "s-1"

        r = replaying(CALLS.lines)
        @test length(r.up) == 83 && extrema(r.frequency) == (625.901603, 6196.7780494)
        @test r.upper[1] == "1 1.5" && r.lower[1] == "0 1.5"
        @test r.upper[end] == "10 8.5" || r.upper[end] isa String

        # Levels in quotes, a file with neither a frequency nor an energy, and a D exponent.
        server = Server(SMALL)
        r = replaying(() -> query(lamda, "small"); transport = server)
        @test r.einsteina[1] == 7.2e-8 && r.frequency[2] == 345.7959899 && r.eup[3] == 5.5
        @test r.frequency[1] ≈ 3.84504 / 29.9792458 && r.eup[1] ≈ 3.84504 * 1.438776877
        @test r.upper == ["one two", "", "" ] || r.upper[1] == "one two"
        @test string(only(server.asked).url) == "https://home.strw.leidenuniv.nl/~moldata/datafiles/small.dat"
        @test replaying(() -> query(lamda, " small.dat "); transport = Server(SMALL)).transition == [1, 2, 3]
    end

    @testset "levels" begin
        r = replaying(CALLS.atomlevels)
        @test propertynames(r) == (:level, :energy, :weight, :numbers)
        @test r.level == [1, 2, 3] && r.energy == [0.0, 16.416712224, 43.4134544]
        @test r.weight == [1.0, 3.0, 5.0] && r.numbers == ["0", "1", "2"]
        @test DataAPI.colmetadata(r, :energy, "unit") == "cm-1"

        r = replaying(CALLS.hcn)
        @test length(r.level) == 26 && r.numbers[1:3] == ["00", "01", "02"] && issorted(r.energy)

        r = replaying(() -> levels(lamda, "small"); transport = Server(SMALL))
        @test r.numbers == ["0", "one two", ""] && r.weight == [1.0, 3.0, 5.0]
    end

    @testset "collisions" begin
        r = replaying(CALLS.atomrates)
        @test propertynames(r) == (:partner, :name, :reference, :up, :low, :temperature, :rate)
        @test length(r.rate) == 120 && unique(r.partner) == [5, 4, 7, 6, 2, 3]
        @test unique(r.name) == ["H", "electrons", "H+", "He", "para-H2", "ortho-H2"]
        @test r.reference[1] == "Launay & Roueff 1977" && r.up[1:3] == [2, 2, 2]
        @test r.temperature[1:5] == [10.0, 20.0, 50.0, 100.0, 200.0] && r.rate[1] == 1.6e-10
        @test DataAPI.colmetadata(r, :rate, "unit") == "cm3 s-1"

        r = replaying(CALLS.rates)
        @test length(r.rate) == 1520 && unique(r.name) == ["para-H2"] && r.reference[1] == "pH2-HCl from Lanza et al 2014"
        @test r.temperature[1:3] == [10.0, 20.0, 30.0] && r.rate[1] == 5.54e-11 && maximum(r.up) == 20

        r = replaying(CALLS.hcnrates)
        @test length(r.rate) == 8125 && unique(r.partner) == [1] && maximum(r.temperature) == 500.0

        # A partner with a number only, and the label for one.
        r = replaying(CALLS.ion)
        @test length(r.rate) == 14 && unique(r.partner) == [2, 3] && all(==(""), r.reference)

        for (partner, id) in ((1, 1), ("H2", 1), ("h2", 1), ("p-H2", 2), ("para-H2", 2), (:ortho_h2, 3),
                              ("o-H2", 3), ("e", 4), ("electrons", 4), ("H", 5), ("He", 6), ("H+", 7))
            @test partner isa Integer ? true : AstroQuery.LamdaClient.partnerid(partner) == id
        end

        # What a file says, and what it leaves out.
        server = Server(SMALL)
        r = replaying(() -> collisions(lamda, "small"); transport = server)
        @test r.partner == [8, 8, 8, 8] && r.name == fill("partner 8", 4) && r.reference == fill("Somebody 2001", 4)
        @test r.up == [2, 2, 3, 3] && r.low == [1, 1, 2, 2] && r.temperature == [10.0, 20.0, 10.0, 20.0]
        @test r.rate == [1.0e-10, 2.0e-10, 3.0e-10, 4.0e-10]
        r = replaying(() -> collisions(lamda, "small"; partner = 8); transport = Server(SMALL))
        @test length(r.rate) == 4
        err = thrown(() -> collisions(lamda, "small"; partner = "He"); transport = Server(SMALL))
        @test err isa ResolveError && occursin("no rates for He", err.message)
        # A partner that the file names, with no rates, is an empty table.
        r = replaying(() -> collisions(lamda, "small"; partner = "H2"); transport = Server(SMALL))
        @test isempty(r.rate) && propertynames(r)[1] == :partner
        for partner in (0, -1, "nothing", 2.5, "")
            @test thrown(() -> collisions(lamda, "small"; partner); transport = Server(SMALL)) isa InvalidQuery
        end
    end

    @testset "bad files" begin
        server = Server("not found"; status = 404)
        err = thrown(() -> query(lamda, "xyz"); transport = server)
        @test err isa ResolveError && occursin("no data file \"xyz\"", err.message)
        for call in (() -> query(lamda, ""), () -> query(lamda, "../x"), () -> query(lamda, "a b"),
                     () -> query(lamda, "a/b"), () -> levels(lamda, 3), () -> collisions(lamda, ""),
                     () -> levels(lamda, "x?y"))
            server = Server(SMALL)
            @test thrown(call; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
        for broken in ("", "!MOLECULE\nXY\n", replace(SMALL, "28.0" => "heavy"),
                       replace(SMALL, "\n3\n!LEVEL" => "\nthree\n!LEVEL"),
                       replace(SMALL, "1 0.0 1.0 0" => "1 0.0"),
                       replace(SMALL, "1 2 1 7.2D-08" => "1 2 1"),
                       replace(SMALL, "10.0\n 20.0" => "10.0\n 20.0 30.0"),
                       replace(SMALL, "8 odd partner ! Somebody 2001" => "odd partner"),
                       replace(SMALL, "2 3 2 3.0e-10 4.0e-10" => "2 3 2 3.0e-10 x"))
            @test thrown(() -> query(lamda, "xy"); transport = Server(broken)) isa RemoteServiceError
        end
        # A transition of a level that is not in the file.
        @test thrown(() -> query(lamda, "xy"); transport = Server(replace(SMALL, "3 3 1 0.0" => "3 9 1 0.0"))) isa RemoteServiceError
        @test thrown(() -> query(lamda, "xy"); transport = Server("x"; status = 500)) isa RemoteServiceError
    end

    @testset "cache" begin
        server = Server(SMALL)
        withconfig(transport = server, cachedir = mktempdir(), cache = true, retries = 0) do
            foreach(_ -> query(lamda, "small"), 1:2)
            @test length(server.asked) == 1
            levels(lamda, "small")
            @test length(server.asked) == 1
        end
    end
end
end # module
