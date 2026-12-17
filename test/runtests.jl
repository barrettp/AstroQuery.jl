using AstroQuery
using Test
using Aqua

# The tests ask a server of this machine, which need not be spared.
withconfig(spacing = 0) do
    @testset "AstroQuery.jl" begin
        include("transport/loopback.jl")
        include("transport/helpers.jl")

        @testset "transport" begin
            include("transport/downloads.jl")
            include("transport/request.jl")
            include("transport/redirect.jl")
            include("transport/perform.jl")
            include("transport/replay.jl")
            include("transport/retry.jl")
        end

        @testset "cache" begin
            include("cache.jl")
        end

        @testset "files" begin
            include("files.jl")
        end

        @testset "mirrors" begin
            include("mirrors.jl")
        end

        @testset "servers" begin
            include("servers.jl")
        end

        @testset "coords" begin
            include("coords.jl")
        end

        @testset "resolver" begin
            include("resolver.jl")
        end

        @testset "api" begin
            include("api.jl")
        end

        @testset "results" begin
            include("results.jl")
        end

        @testset "votable" begin
            include("votable.jl")
        end

        @testset "status" begin
            include("status.jl")
        end

        @testset "adql" begin
            include("adql.jl")
        end

        @testset "vosi" begin
            include("vosi.jl")
        end

        @testset "tap" begin
            include("tap.jl")
        end

        @testset "uws" begin
            include("uws.jl")
        end

        @testset "datalink" begin
            include("datalink.jl")
        end

        @testset "clients" begin
            include("clients/simbad/tests.jl")
            include("clients/vizier/tests.jl")
            include("clients/mast/tests.jl")
            include("clients/heasarc/tests.jl")
            include("clients/gaia/tests.jl")
            include("clients/ned/tests.jl")
            include("clients/irsa/tests.jl")
            include("clients/nrao/tests.jl")
            include("clients/casda/tests.jl")
            include("clients/alma/tests.jl")
            include("clients/eso/tests.jl")
            include("clients/sdss/tests.jl")
            include("clients/exoplanets/tests.jl")
            include("clients/esa/tests.jl")
            include("clients/skyview/tests.jl")
            include("clients/cadc/tests.jl")
            include("clients/horizons/tests.jl")
            include("clients/sbdb/tests.jl")
            include("clients/svo/tests.jl")
            include("clients/noirlab/tests.jl")
            include("clients/cds/tests.jl")
            include("clients/dust/tests.jl")
            include("clients/lines/tests.jl")
            include("clients/keck/tests.jl")
            include("clients/mpc/tests.jl")
            include("clients/lco/tests.jl")
            include("clients/lamda/tests.jl")
            include("clients/nist/tests.jl")
            include("clients/images/tests.jl")
            include("clients/esasky/tests.jl")
            include("clients/imcce/tests.jl")
            include("clients/datalab/tests.jl")
            include("clients/most/tests.jl")
            include("clients/names.jl")
        end

        @testset "quality" begin
            Aqua.test_all(AstroQuery)
        end
    end
end
