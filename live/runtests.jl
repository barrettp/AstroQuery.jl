# One cheap question to each service that AstroQuery is used with, to notice when a service
# changes or goes down. These need the network, so they are run on a schedule and never for
# a pull request:
#
#     julia --project=live live/runtests.jl

using AstroQuery, AstroQuerySimbad, Test
using AstroQuery: VO

const SIMBADTAP = ("https://simbad.cds.unistra.fr/simbad/sim-tap",
                   "https://simbad.cfa.harvard.edu/simbad/sim-tap")
const SESAME = ("https://cds.unistra.fr/cgi-bin/nph-sesame",
                "https://vizier.cfa.harvard.edu/viz-bin/nph-sesame",
                "https://vizier.idia.ac.za/viz-bin/nph-sesame")
const GAIA = "https://gea.esac.esa.int/tap-server/tap"
const CADC = "https://ws.cadc-ccda.hia-iha.nrc-cnrc.gc.ca"

# The same query, waited for and as a job, gives the same table.
function bothways(url, adql)
    tap = VO.TAPService(url)
    now = query(tap, adql)
    job = submit(tap, adql)
    try
        later = fetch(job; timeout = 300)
        @test propertynames(now) == propertynames(later)
        @test all(name -> isequal(now[name], later[name]), propertynames(now))
    finally
        delete!(job)
    end
end

withconfig(cache = false, timeout = 60) do
    @testset "live services" verbose = true begin
        @testset "Sesame at $mirror" for mirror in SESAME
            @test resolve("Vega"; mirrors = [mirror]) !== nothing
        end

        @testset "SIMBAD at $url" for url in SIMBADTAP
            @test query(Simbad(mirrors = url), "M 31").main_id == ["M  31"]
        end

        @testset "jobs of SIMBAD" begin
            bothways(SIMBADTAP[2], "SELECT main_id, ra, dec FROM basic WHERE oid = 1")
        end

        @testset "jobs of Gaia" begin
            bothways(GAIA, "SELECT TOP 1 schema_name FROM TAP_SCHEMA.schemas ORDER BY schema_name")
        end

        @testset "DataLink of CADC" begin
            found = query(VO.TAPService("$CADC/argus"), "SELECT TOP 1 access_url FROM " *
                "ivoa.ObsCore WHERE obs_collection = 'JWST' AND access_url IS NOT NULL")
            links = VO.links("$CADC/caom2ops/datalink", only(found.access_url))
            @test "#this" in links.semantics
        end

        @testset "DataLink of Gaia" begin
            found = query(VO.TAPService(GAIA), "SELECT TOP 1 source_id, designation FROM " *
                "gaiadr3.gaia_source WHERE source_id BETWEEN 4111834567779557376 AND " *
                "4111834567879557376")
            @test !isempty(VO.links(found, 1).access_url)
        end
    end
end
