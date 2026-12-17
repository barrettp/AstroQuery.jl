# One cheap question to each service that AstroQuery is used with, to notice when a service
# changes or goes down. These need the network, so they are run on a schedule and never for
# a pull request:
#
#     julia --project=live live/runtests.jl

using AstroQuery, Test
using AstroQuery: VO
using Unitful: @u_str

const SIMBADTAP = [row.url for row in servers("simbad"; kind = "tap")]
const SESAME = [row.url for row in servers("sesame")]
const VIZIER = first([row.url for row in servers("vizier"; kind = "web")], 3)
const GAIA = only(servers("gaia"; kind = "tap")).url
const CADC = "https://ws.cadc-ccda.hia-iha.nrc-cnrc.gc.ca"

# A server may now and then leave a request unanswered, so a check that could not get an
# answer is made once more before it counts as failed. A wrong answer is not asked again.
function unanswered(_, err)
    err isa Union{QueryTimeout,RemoteServiceError} || return false
    @warn "No answer; asking once more" error = first(split(sprint(showerror, err), '\n'))
    return true
end

twice(f) = retry(f; delays = [5.0], check = unanswered)()

# The same query, waited for and as a job, gives the same table.
function bothways(url, adql)
    tap = VO.TAPService(url)
    now, later = twice() do
        answer = query(tap, adql)
        job = submit(tap, adql)
        try
            (answer, fetch(job; timeout = 300))
        finally
            delete!(job)
        end
    end
    @test propertynames(now) == propertynames(later)
    @test all(name -> isequal(now[name], later[name]), propertynames(now))
end

withconfig(cache = false, timeout = 60) do
    @testset "live services" verbose = true begin
        @testset "Sesame at $mirror" for mirror in SESAME
            @test twice(() -> resolve("Vega"; mirrors = [mirror])) !== nothing
        end

        @testset "SIMBAD at $url" for url in SIMBADTAP
            @test twice(() -> query(Simbad(mirrors = url), "M 31")).main_id == ["M  31"]
        end

        @testset "VizieR at $url" for url in VIZIER
            found = twice(() -> query(Vizier(mirrors = url), "Vega"; catalog = "I/239/hip_main"))
            @test found["I/239/hip_main"].HIP == [91262]
        end

        @testset "MAST" begin
            mast = Mast()
            found = twice(() -> query(mast; filters = ["obs_collection" => "SDSS",
                                                       "obs_id" => "sdss_spectro_1323-52797-0012"]))
            @test length(found.obsid) == 1
            @test "spec-1323-52797-0012.fits" in twice(() -> products(mast, found)).productFilename
            crab = AstroQuery.ICRSCoords(deg2rad(83.633), deg2rad(22.014))
            for catalog in ("gaiadr3", "ps1dr2", "tic")
                stars = twice(() -> query(mast, crab; catalog, radius = 0.005u"°", maxrec = 1000))
                @test !isempty(stars.dist) && issorted(stars.dist)
            end
            @test "tmag" in twice(() -> columns(mast, "tic")).column
            for mission in ("hst", "jwst", "iue")
                found = twice(() -> query(mast, crab; mission, radius = 0.1u"°", maxrec = 1000))
                @test !isempty(found.ang_sep) && issorted(found.ang_sep)
            end
            @test !isempty(twice(() -> products(mast, "OBQU01050"; mission = "hst")).dataURI)
            @test !isempty(twice(() -> imagelist(mast, crab; survey = "tess", pixels = 5)).sector)
        end

        @testset "HEASARC" begin
            heasarc = Heasarc()
            found = twice(() -> query(heasarc; catalog = "numaster",
                                      filters = "obsid" => "10013038008"))
            @test found.obsid == ["10013038008"]
            data = twice(() -> products(heasarc, found))
            @test data.content_type == ["directory"]
        end

        @testset "Gaia" begin
            gaia = Gaia()
            found = twice(() -> query(gaia; columns = "designation",
                                      filters = "source_id" => 66714384142368256))
            @test found.designation == ["Gaia DR4 66714384142368256"]
        end

        @testset "NED" begin
            ned = Ned()
            found = twice(() -> query(ned, "M 31"; columns = ["prefname", "prefphytype"]))
            @test found.prefname == ["Messier 031"] && found.prefphytype == ["G"]
        end

        @testset "IRSA" begin
            irsa = Irsa()
            found = twice(() -> query(irsa; catalog = "fp_psc", columns = ["designation", "j_m"],
                                      filters = "designation" => "00424433+4116085"))
            @test found.designation == ["00424433+4116085"]
            @test only(found.j_m) ≈ 9.453 atol = 0.01
        end

        @testset "NRAO" begin
            nrao = Nrao()
            id = "uid://alma/execblock/09f4a251-851d-48f6-ab0b-9852fe9eb723"
            found = twice(() -> query(nrao; columns = "obs_id", filters = "obs_id" => id, maxrec = 1))
            @test found.obs_id == [id]
        end

        @testset "CASDA" begin
            casda = Casda()
            found = twice(() -> columns(casda))
            @test "s_region" in found.column && "access_url" in found.column
            found = twice(() -> query(casda; columns = "dataproduct_type", maxrec = 1))
            @test length(found.dataproduct_type) == 1
        end

        @testset "ALMA" begin
            alma = Alma()
            found = twice(() -> columns(alma))
            @test "s_region" in found.column && "member_ous_uid" in found.column
            member = "uid://A001/X879/X41b"
            found = twice(() -> query(alma; columns = ["member_ous_uid", "data_rights"],
                                      filters = "member_ous_uid" => member, distinct = true))
            @test found.member_ous_uid == [member] && found.data_rights == ["Public"]
            data = twice(() -> products(alma, member))
            @test "#documentation" in data.semantics && "#this" in data.semantics
        end

        @testset "ESO" begin
            eso = Eso()
            found = twice(() -> columns(eso))
            @test "s_region" in found.column && "dp_id" in found.column
            id = "ADP.2017-05-12T10:03:31.057"
            found = twice(() -> query(eso; columns = ["dp_id", "instrument_name"],
                                      filters = "dp_id" => id))
            @test found.dp_id == [id] && found.instrument_name == ["XSHOOTER"]
            data = twice(() -> products(eso, id))
            @test "#this" in data.semantics && "#progenitor" in data.semantics
            found = twice(() -> catalogs(eso; words = "ultravista"))
            @test "safcat.UltraVISTA_V3" in found.catalog
        end

        @testset "SDSS" begin
            sdss = Sdss()
            found = twice(() -> columns(sdss, "SpecObj"))
            @test "specObjID" in found.column && "z" in found.column
            found = twice(() -> query(sdss, "Mrk 421"; columns = ["objid", "type"], maxrec = 5))
            @test length(found.objid) == 1 && found.dist[1] < 10 / 3600
            found = twice(() -> query(sdss, "M 101"; catalog = "SpecObj", maxrec = 3))
            data = twice(() -> products(sdss, found))
            @test startswith(data.access_url[1], "https://data.sdss.org/sas/")
            found = twice(() -> catalogs(sdss; words = "spectra"))
            @test "SpecObj" in found.catalog
        end

        @testset "Exoplanet Archive" begin
            exo = Exoplanets()
            found = twice(() -> query(exo, "TRAPPIST-1"; columns = ["pl_name", "pl_rade"]))
            @test sort(found.pl_name) == ["TRAPPIST-1 $c" for c in "bcdefgh"]
            found = twice(() -> query(exo; catalog = "toi", columns = "toi", filters = "toi" => "700.01"))
            @test found.toi == ["700.01"]
            found = twice(() -> catalogs(exo; words = "transit"))
            @test "TD" in found.catalog
            found = twice(() -> columns(exo))
            @test "pl_rade" in found.column
        end

        @testset "ESA" begin
            hubble = Esa("hubble")
            found = twice(() -> columns(hubble))
            @test "s_region" in found.column && "access_url" in found.column
            found = twice(() -> query(hubble, "M 51"; columns = ["obs_id", "target_name"], maxrec = 5))
            @test length(found.obs_id) == 5 && all(<(10 / 3600), found.dist)
            found = twice(() -> query(Esa("xmm"), "Crab"; maxrec = 3))
            @test length(found.observation_id) == 3 && all(startswith("https"), found.access_url)
            found = twice(() -> query(Esa("integral"), "Crab"; maxrec = 3))
            @test length(found.obs_id) == 3 && all(startswith("https"), found.access_url)
            euclid = Esa("euclid")
            found = twice(() -> catalogs(euclid; words = "photo z"))
            @test "q1.phz_photo_z" in found.catalog
            found = twice(() -> query(euclid; catalog = "q1.mer_catalogue", columns = "object_id",
                                      maxrec = 3))
            @test length(found.object_id) == 3
        end

        @testset "SkyView" begin
            found = twice(() -> catalogs(SkyView(); words = "2MASS"))
            @test found.catalog == ["2MASS-J", "2MASS-H", "2MASS-K"]
            @test length(twice(() -> catalogs(SkyView())).catalog) > 100
        end

        @testset "CADC" begin
            cadc = Cadc()
            found = twice(() -> columns(cadc))
            @test "s_region" in found.column && "obs_publisher_did" in found.column
            found = twice(() -> collections(cadc))
            @test "CFHT" in found.collection && "JCMT" in found.collection
            found = twice(() -> query(cadc, "M 101"; maxrec = 3,
                                      filters = "obs_collection" => "CFHT"))
            @test length(found.obs_id) == 3 && all(==("CFHT"), found.obs_collection)
            files = twice(() -> products(cadc, "ivo://cadc.nrc.ca/CFHT?1303024/1303024p"))
            @test "#this" in files.semantics
        end

        @testset "JPL Horizons" begin
            found = twice(() -> ephemeris(Horizons(), "499"; times = 2461406.5))
            @test found.target == ["Mars (499)"] && 162 < found.RA[1] < 163
            found = twice(() -> elements(Horizons(), "Ceres;"; times = 2461406.5))
            @test 0.07 < found.EC[1] < 0.09
        end

        @testset "JPL SBDB" begin
            found = twice(() -> query(Sbdb(), "Eros"))
            @test found.des == ["433"]
            found = twice(() -> properties(Sbdb(), "Eros"))
            @test "diameter" in found.name
        end

        @testset "SVO filters" begin
            found = twice(() -> passbands(Svo(); facility = "2MASS"))
            @test "2MASS/2MASS.J" in found.filterID
            found = twice(() -> query(Svo(), "2MASS/2MASS.J"; magsystem = "AB"))
            @test found.ZeroPoint == [3631]
            found = twice(() -> transmission(Svo(), "2MASS/2MASS.J"))
            @test length(found.Wavelength) > 100
        end

        @testset "NOIRLab" begin
            found = twice(() -> query(Noirlab(), "M 83"; filters = "instrument" => "decam", maxrec = 2))
            @test length(found.url) == 2 && all(==("decam"), found.instrument)
            found = twice(() -> query(Noirlab(); filters = "instrument" => "decam", maxrec = 2))
            @test length(found.md5sum) == 2
            found = twice(() -> columns(Noirlab()))
            @test "md5sum" in found.column
        end

        @testset "CDS" begin
            found = twice(() -> query(MocServer(), "M 31"; type = "image", words = "2mass"))
            @test "CDS/P/2MASS/J" in found.id
            found = twice(() -> query(MocServer(); words = "supernova remnant", type = "catalog", maxrec = 3))
            @test length(found.id) == 3
            found = twice(() -> catalogs(Hips(); words = "DSS2"))
            @test "CDS/P/DSS2/red" in found.catalog
        end

        @testset "Dust maps" begin
            place = AstroQuery.ICRSCoords(deg2rad(148.88822), deg2rad(69.0653))
            found = twice(() -> query(Dust(), place))
            @test isapprox(first(found.reddening), 0.069; atol = 0.005)
            found = twice(() -> extinction(Dust(), place))
            @test "SDSS g" in found.filter
            found = twice(() -> imagelist(Dust(), place; width = 2u"°"))
            @test found.map == ["reddening", "emission", "temperature"]
        end

        @testset "Spectral lines" begin
            for service in (Cdms(), JplSpec())
                found = twice(() -> query(service, "CO"; frequency = (115u"GHz", 116u"GHz")))
                @test 115271.2018 in found.frequency
            end
        end

        @testset "Keck" begin
            found = twice(() -> query(Keck(), AstroQuery.parsecoords("83.82 -5.39"); instrument = "nirc2",
                                     radius = 0.1u"°", maxrec = 3))
            @test length(found.filehand) == 3
            found = twice(() -> columns(Keck(), "hires"))
            @test "filehand" in found.column
        end

        @testset "Minor Planet Center" begin
            found = twice(() -> query(Mpc(), ["Sedna", 433]))
            @test found.permid == ["90377", "433"]
            found = twice(() -> elements(Mpc(), 433))
            @test "a" in found.name
            found = twice(() -> observatories(Mpc(); words = "F51"))
            @test found.code == ["F51"]
        end

        @testset "Las Cumbres" begin
            found = twice(() -> query(Lco(), AstroQuery.parsecoords("83.82 -5.39"); radius = 0.2u"°",
                                     level = 91, calibrations = false, maxrec = 3))
            @test length(found.id) == 3
            found = twice(() -> query(Lco(); site = "ogg", instrument = "en06", start = "2026-01-01", maxrec = 2))
            @test all(==("en06"), found.instrument)
        end

        @testset "LAMDA" begin
            found = twice(() -> products(Lamda(), "CO"))
            @test "co" in found.file
            found = twice(() -> query(Lamda(), "hcl"))
            @test length(found.up) == 83
            found = twice(() -> collisions(Lamda(), "hcl"; partner = "para-H2"))
            @test !isempty(found.rate)
        end

        @testset "NIST" begin
            found = twice(() -> query(Nist(), "Fe II"; wavelength = (500u"nm", 502u"nm")))
            @test length(found.ritz) == 22 && unique(found.spectrum) == ["Fe II"]
            found = twice(() -> levels(Nist(), "H I"))
            @test found.configuration[1] == "1s" && found.energy[1] == 0.0
        end

        @testset "IRSA images" begin
            found = twice(() -> collections(IrsaImages()))
            @test "wise_allwise" in found.collection
            found = twice(() -> query(IrsaImages(), "M 81"; collection = "wise_allwise", format = "image/fits"))
            @test length(found.access_url) == 4 && unique(found.obs_collection) == ["wise_allwise"]
        end

        @testset "ESASky" begin
            found = twice(() -> missions(Esasky(); kind = "catalogs"))
            @test "Gaia-DR3" in found.mission && all(==("catalogs"), found.kind)
            found = twice(() -> query(Esasky(), "M 31"; mission = "Hipparcos-2", radius = 3u"°"))
            @test length(found.name) > 10 && :plx in propertynames(found)
            found = twice(() -> query(Esasky(); mission = "Hipparcos-2", columns = ["name", "hp_mag"],
                                      filters = "hp_mag" => <(1), maxrec = 3))
            @test length(found.name) == 3 && all(<(1), found.hp_mag)
        end

        @testset "MOST" begin
            found = twice(() -> query(Most(), "Victoria"; catalog = "wise_merge",
                                      start = 2456778.5, stop = 2456808.5))
            @test length(found.ra_obj) > 10 && all(<(1), found.dist_ctr)
            found = twice(() -> ephemeris(Most(), "Victoria"; catalog = "wise_merge",
                                          start = 2456778.5, stop = 2456780.5, step = 0.5))
            @test length(found.JD) == 5 && isapprox(found.RA_obs[1], 321.399; atol = 1e-3)
            @test_throws ResolveError query(Most(), "Ceres"; catalog = "wise_merge",
                                            start = 2456778.5, stop = 2456779.5)
        end

        @testset "Data Lab" begin
            found = twice(() -> query(Datalab(), "M 31"; catalog = "gaia_dr3.gaia_source", radius = 0.005u"°",
                                      columns = ["source_id", "ra", "dec"]))
            @test length(found.ra) > 10 && :source_id in propertynames(found)
            found = twice(() -> query(Datalab(); catalog = "hipparcos2.main", columns = ["hip", "hpmag"],
                                      filters = "hpmag" => <(0.5), maxrec = 3))
            @test length(found.hip) == 3 && all(<(0.5), found.hpmag)
            @test "twomass.psc" in twice(() -> catalogs(Datalab(); schema = "twomass")).catalog
        end

        @testset "IMCCE" begin
            found = twice(() -> ephemeris(Miriade(), "Ceres"; start = 2461000, stop = 2461002))
            @test length(found.RA) == 3 && isapprox(found.RA[1], 6.835413375; atol = 1e-6)
            found = twice(() -> query(Skybot(), "M 31"; radius = 1u"°", epoch = 2461000))
            @test "2003 SW341" in found.Name
        end

        @testset "jobs of SIMBAD" begin
            bothways(SIMBADTAP[2], "SELECT main_id, ra, dec FROM basic WHERE oid = 1")
        end

        @testset "jobs of Gaia" begin
            bothways(GAIA, "SELECT TOP 1 schema_name FROM TAP_SCHEMA.schemas ORDER BY schema_name")
        end

        @testset "DataLink of CADC" begin
            links = twice() do
                found = query(VO.TAPService("$CADC/argus"), "SELECT TOP 1 access_url FROM " *
                    "ivoa.ObsCore WHERE obs_collection = 'JWST' AND access_url IS NOT NULL")
                VO.links("$CADC/caom2ops/datalink", only(found.access_url))
            end
            @test "#this" in links.semantics
        end

        @testset "DataLink of Gaia" begin
            links = twice() do
                found = query(VO.TAPService(GAIA), "SELECT TOP 1 source_id, designation " *
                    "FROM gaiadr3.gaia_source WHERE source_id BETWEEN 4111834567779557376 " *
                    "AND 4111834567879557376")
                VO.links(found, 1)
            end
            @test !isempty(links.access_url)
        end
    end
end
