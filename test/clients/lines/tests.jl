# Tests of the client of the line lists of CDMS and JPL, which replay recorded answers and so
# need no network.

module LinesTests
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

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    return AstroQuery.Response(request.url, transport.status, Pair{String,String}[],
                               Vector{UInt8}(transport.answer(request)))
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

asked(transport) = [string(r.url) for r in transport.asked]

# The catalogues in small: rows of the two tables of species, with their names.
const CDMSSPECIES = """
<small><pre>
 tag   molecule                 #lines   lg(Q(1000))  lg(Q(500))
==================================================================
 28503 CO, v=0                      95       2.5595       2.2584       2.0369       1.9123       1.7370       1.4386       1.1429       0.8526       0.5733       0.3389       0.1478
 28512 CO, v=1-3                   298          ---          ---       2.0369       1.9123       1.7370       1.4386       1.1429       0.8526       0.5733          ---          ---
 29001 H2O v2,2v2,v                  7       2.5595       2.2584       2.0369       1.9123       1.7370       1.4386       1.1429       0.8526       0.5733       0.3389       0.1478
</pre></small>
"""

const JPLSPECIES = """
 28001 CO               91 2.0369 1.9123 1.7370 1.4386 1.1429 0.8526 0.5733 4*
 29006 HCO+ v=0,1,2    116 2.0369 1.9123 1.7370 1.4386 1.1429 0.8526 0.5733 1
 76012 C3H8O2 II     21295 4.9583 4.7292 4.3511 3.4826 2.1448-0.0891-4.0000 1*
"""

# A line as CDMS writes it, and as JPL does.
cdmsrow(frequency, error; tag = 28503, degeneracy = "  3") =
    lpad(frequency, 13) * lpad(error, 11) * "    -5.0105" * " 2" * "    0.0000" * degeneracy *
    lpad(tag, 7) * " 101" * " 1          " * " 0          " * "  CO, v=0"

jplrow(frequency; intensity = "-5.0105", tag = 28001) =
    lpad(frequency, 13) * "   .0005" * lpad(intensity, 8) * " 2" * "     .0000" * "  3" *
    lpad(tag, 7) * " 101" * " 1          " * " 0          "

frameset(name) = "<html><a href=\"/classic/predictions/cdmscache/$name\">tabular</a></html>"
tabulated(rows...) = "<html><body>\n<pre>\n$(join(rows, '\n'))\n</pre></body></html>"

# CDMS with the table `page`.
cdmsserver(page; link = frameset("cdmstab1.html")) = Server(function (request)
    url = string(request.url)
    endswith(url, "partition_function.html") && return CDMSSPECIES
    return endswith(url, "cdmssearch") ? link : page
end)

jplserver(files::Pair...; species = JPLSPECIES) = Server(function (request)
    name = basename(request.url.path)
    name == "catdir.cat" && return species
    return Dict(files...)[name]
end)

@testset "Lines" begin
    @testset "settings" begin
        @test sprint(show, Cdms()) == "Cdms()" && sprint(show, JplSpec()) == "JplSpec()"
        @test Cdms().mirrors[1] == "https://cdms.astro.uni-koeln.de/cgi-bin/cdmssearch"
        @test JplSpec().mirrors[1] == "https://spec.jpl.nasa.gov/ftp/pub/catalog/"
        @test length(JplSpec().mirrors) == 2
        @test Cdms(mirrors = "https://example.org/s").mirrors[1] == "https://example.org/s"
        @test JplSpec(mirrors = "https://example.org/c").mirrors[1] == "https://example.org/c"
    end

    @testset "species" begin
        r = replaying(CALLS.species)
        @test Tables.istable(r) && !istruncated(r)
        @test propertynames(r) == (:molecule, :tag, :lines, :lgq1000, :lgq500, :lgq300,
                                   :lgq225, :lgq150, :lgq75, :lgq37, :lgq18, :lgq9, :lgq5, :lgq2)
        co = findfirst(==(28503), r.tag)
        @test r.molecule[co] == "CO, v=0" && r.lines[co] == 95 && r.lgq300[co] == 2.0369
        @test any(ismissing, r.lgq1000)

        j = replaying(CALLS.jplspecies)
        @test propertynames(j) == (:molecule, :tag, :lines, :lgq300, :lgq225, :lgq150, :lgq75,
                                   :lgq37, :lgq18, :lgq9)
        @test length(j.tag) == 403 && eltype(j.lgq300) == Float64
        co = findfirst(==(28001), j.tag)
        @test j.molecule[co] == "CO" && j.lines[co] == 91 && j.lgq9[co] == 0.5733

        # Values that run into each other are told apart.
        small = replaying(() -> catalogs(JplSpec()); transport = jplserver())
        @test small.lgq18[end] == -0.0891 && small.lgq9[end] == -4.0

        with(words) = replaying(() -> catalogs(JplSpec(); words); transport = jplserver()).tag
        @test with("co") == [28001, 29006]
        @test with("co V=0") == [29006] && with(["hco+"]) == [29006]
        @test isempty(with("nothing"))
        @test thrown(() -> catalogs(Cdms(); words = 3); transport = cdmsserver("")) isa
              InvalidQuery
    end

    @testset "CDMS lines" begin
        r = replaying(CALLS.lines)
        @test propertynames(r) == (:molecule, :tag, :frequency, :uncertainty, :intensity, :dof,
                                   :lowerenergy, :degeneracy, :measured, :qnfmt, :upper, :lower)
        @test sort(unique(r.molecule)) == ["CO, v=0", "CO, v=1-3"]
        @test issorted(r.frequency) && all(f -> 1e5 <= f <= 4e5, r.frequency)
        first_ = findfirst(==(28503), r.tag)
        @test r.frequency[first_] == 115271.2018 && r.uncertainty[first_] == 0.0005
        @test r.intensity[first_] == -5.0105 && r.dof[first_] == 2 && r.degeneracy[first_] == 3
        @test r.measured[first_] && r.qnfmt[first_] == 101
        @test (r.upper[first_], r.lower[first_]) == ("1", "0")
        @test DataAPI.colmetadata(r, :frequency, "unit") == "MHz"
        @test DataAPI.colmetadata(r, :lowerenergy, "unit") == "cm-1"

        methanol = replaying(CALLS.methanol)
        @test unique(methanol.tag) == [32504] && methanol.upper[1] == "2 1 2 2"

        every = replaying(CALLS.every)
        @test length(unique(every.tag)) > 5 && all(>=(-6), every.intensity)
        @test all(!isempty, every.molecule)

        none = replaying(CALLS.none)
        @test isempty(none.frequency) && eltype(none.frequency) == Float64
    end

    @testset "what CDMS is asked" begin
        server = cdmsserver(tabulated(cdmsrow("115271.2018", "0.0005")))
        replaying(() -> query(Cdms(), "CO"; frequency = (0.1u"THz", 120u"GHz")); transport = server)
        @test asked(server) ==
              ["https://cdms.astro.uni-koeln.de/classic/entries/partition_function.html",
               "https://cdms.astro.uni-koeln.de/cgi-bin/cdmssearch",
               "https://cdms.astro.uni-koeln.de/classic/predictions/cdmscache/cdmstab1.html"]
        form = String(copy(server.asked[2].body))
        @test server.asked[2].method == "POST" && server.asked[2].repeatable
        for part in ("MinNu=100.0&", "MaxNu=120.0&", "UnitNu=GHz", "StrLim=-500.0", "temp=300",
                     "Molecules=028503", "Molecules=028512")
            @test occursin(part, form)
        end
        @test !occursin("Moleculesgrp", form)

        server = cdmsserver(tabulated(cdmsrow("115271.2018", "0.0005")))
        replaying(() -> query(Cdms(); frequency = [1u"GHz", 2u"GHz"], minintensity = -3);
                  transport = server)
        form = String(copy(server.asked[2].body))
        @test occursin("Moleculesgrp=all%20species", form) && occursin("StrLim=-3.0", form)

        # A tag or a name with its state asks for one species.
        for molecule in (28512, "CO, v=1-3", ["CO, v=1-3", "CO, v=1-3"])
            server = cdmsserver(tabulated(cdmsrow("115271.2018", "0.0005")))
            replaying(() -> query(Cdms(), molecule); transport = server)
            @test count("Molecules=", String(copy(server.asked[2].body))) == 1
        end
    end

    @testset "rows" begin
        read(rows...) = replaying(() -> query(Cdms(), 28503);
                                  transport = cdmsserver(tabulated(rows...)))
        # A negative error says that frequency and error are in cm⁻¹.
        r = read(cdmsrow("10.0000", "-0.0010"))
        @test only(r.frequency) ≈ 299792.458 && only(r.uncertainty) ≈ 29.9792458
        # A letter stands for the digits of a number that is too wide for its column.
        r = read(cdmsrow("100.0000", "0.1000"; degeneracy = "A23", tag = -28503))
        @test only(r.degeneracy) == 1023 && only(r.measured) && only(r.tag) == 28503
        r = read(cdmsrow("100.0000", "0.1000"), "")
        @test only(r.frequency) == 100 && !only(r.measured)
    end

    @testset "JPL lines" begin
        r = replaying(CALLS.jpllines)
        @test r.frequency == [115271.2018, 230538.0, 345795.9899]
        @test all(==("CO"), r.molecule) && all(==(28001), r.tag) && all(r.measured)
        @test r.lowerenergy == [0.0, 3.845, 11.535] && r.degeneracy == [3, 5, 7]
        @test (r.upper[1], r.lower[1]) == ("1", "0")

        r = replaying(CALLS.isotopes)
        @test sort(unique(r.molecule)) == ["C-13-O", "CO"]
        @test issorted(r.frequency) && all(>=(-4), r.intensity)

        files = ("c028001.cat" => jplrow("200.0000") * "\n" * jplrow("100.0000") * "\n",
                 "c029006.cat" => jplrow("150.0000"; intensity = "-7.0000", tag = 29006))
        server = jplserver(files...)
        r = replaying(() -> query(JplSpec(), ["CO", "HCO+"]); transport = server)
        @test r.frequency == [100, 150, 200] && r.molecule == ["CO", "HCO+ v=0,1,2", "CO"]
        @test asked(server) == [JplSpec().mirrors[1] * f
                                for f in ("catdir.cat", "c028001.cat", "c029006.cat")]
        r = replaying(() -> query(JplSpec(), ["CO", "HCO+"]; minintensity = -6,
                                  frequency = (20u"MHz", 0.18u"GHz"));
                      transport = jplserver(files...))
        # One line is too weak, and another too high.
        @test r.frequency == [100]
        r = replaying(() -> query(JplSpec(), 28001; frequency = (100u"MHz", 100u"MHz"));
                      transport = jplserver(files...))
        @test r.frequency == [100]
    end

    @testset "arguments" begin
        for call in (() -> query(Cdms()), () -> query(JplSpec()),
                     () -> query(JplSpec(); frequency = BAND),
                     () -> query(Cdms(), "CO"; frequency = (100, 200)),
                     () -> query(Cdms(), "CO"; frequency = 100u"GHz"),
                     () -> query(Cdms(), "CO"; frequency = [100u"GHz"]),
                     () -> query(Cdms(), "CO"; frequency = (2u"GHz", 1u"GHz")),
                     () -> query(Cdms(), "CO"; frequency = (1u"m", 2u"m")),
                     () -> query(Cdms(), "CO"; frequency = (1u"GHz", Inf * u"GHz")),
                     () -> query(Cdms(), "CO"; minintensity = "weak"),
                     () -> query(JplSpec(), "CO"; minintensity = NaN))
            server = cdmsserver("")
            @test thrown(call; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
        for call in (() -> query(Cdms(), String[]), () -> query(Cdms(), 1.5))
            @test thrown(call; transport = cdmsserver("")) isa InvalidQuery
        end
        err = thrown(() -> query(Cdms(), "unobtainium"); transport = cdmsserver(""))
        @test err isa ResolveError && occursin("catalogs(Cdms()", sprint(showerror, err))
        @test thrown(() -> query(JplSpec(), ["CO", "unobtainium"]); transport = jplserver()) isa
              ResolveError
    end

    @testset "answers that are not as they should be" begin
        down = "<html>down for maintenance</html>"
        for server in (cdmsserver(down), cdmsserver(""; link = down),
                       cdmsserver(tabulated("garbled")), cdmsserver(tabulated(cdmsrow("x", "1"))),
                       Server(_ -> down), Server(_ -> CDMSSPECIES; status = 500))
            @test thrown(() -> query(Cdms(), "CO"); transport = server) isa RemoteServiceError
        end
        for species in ("", down, replace(JPLSPECIES, "1.9123" => "much"))
            @test thrown(() -> catalogs(JplSpec()); transport = jplserver(; species)) isa
                  RemoteServiceError
        end
        for file in (down, "garbled", jplrow("100.0000")[1:40])
            @test thrown(() -> query(JplSpec(), "CO");
                         transport = jplserver("c028001.cat" => file)) isa RemoteServiceError
        end
    end

    @testset "cache" begin
        server = cdmsserver(tabulated(cdmsrow("115271.2018", "0.0005")))
        withconfig(transport = server, cachedir = mktempdir(), cache = true, retries = 0) do
            foreach(_ -> query(Cdms(), "CO"), 1:2)
            # The table of species is kept, a search is asked again.
            @test count(endswith("partition_function.html"), asked(server)) == 1
            @test count(endswith("cdmssearch"), asked(server)) == 2
        end
        server = jplserver("c028001.cat" => jplrow("100.0000"))
        withconfig(transport = server, cachedir = mktempdir(), cache = true, retries = 0) do
            foreach(_ -> query(JplSpec(), "CO"), 1:2)
            @test length(server.asked) == 2
        end
    end
end
end # module
