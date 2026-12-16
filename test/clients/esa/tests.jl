# Tests of the ESA client, which replay recorded answers and so need no network.

module EsaTests
using Test, Tables
using AstroQuery: DataAPI, EsaClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, or else the address without its
# query, and keeps what it was asked. An answer is a text, or a function of the request.
struct Server <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Server(answers...) = Server(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = string(request.url)
    answer = get(transport.answers, url, get(transport.answers, first(split(url, '?')), nothing))
    status, body = answer === nothing ? (404, "not found") :
                   answer isa Pair ? (first(answer), last(answer)) :
                   (200, answer isa Function ? answer(request) : answer)
    return AstroQuery.Response(request.url, status, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
end

# The text that a request carried, and the ADQL in it.
sent(request) = request.body === nothing ? "" : String(copy(request.body))

function adqlof(request)
    query = match(r"(?:^|&)QUERY=([^&]*)", sent(request))
    return AstroQuery.URIs.unescapeuri(replace(query[1], '+' => ' '))
end

# On Julia 1.10 the settings are lost under `@test_logs`, so it goes around this.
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

const HUBBLE = "https://hst.esac.esa.int/tap-server/tap/sync"
const EUCLID = "https://eas.esac.esa.int/tap-server/tap/sync"

# A table of text columns, as the archives answer.
votable(names, rows...) = """<?xml version="1.0" encoding="UTF-8"?>
<VOTABLE version="1.4" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
$(join(("<FIELD name=\"$n\" datatype=\"char\" arraysize=\"*\"/>" for n in names), "\n"))
<DATA><TABLEDATA>
$(join(("<TR>" * join(("<TD>$c</TD>" for c in row)) * "</TR>" for row in rows), "\n"))
</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""

# The queries that a call sends to an archive that says that the position of a table is in the
# columns `ra` and `dec`, in order.
function asked(call; url = HUBBLE)
    transport = Server(url => request -> occursin("TAP_SCHEMA.columns", adqlof(request)) ?
                       votable(["column_name", "ucd"], ["ra", "pos.eq.ra;meta.main"],
                               ["dec", "pos.eq.dec;meta.main"]) : votable(["x"], ["1"]))
    replaying(call; transport)
    return adqlof.(transport.asked)
end

adql(call; kw...) = last(asked(call; kw...))

@testset "ESA" begin
    @testset "settings" begin
        hubble, euclid = Esa("hubble"), Esa("Euclid ")
        @test Esa().mission == "hubble" && euclid.mission == "euclid"
        @test sprint(show, hubble) == "Esa(\"hubble\")" && sprint(show, euclid) == "Esa(\"euclid\")"
        @test VO.TAPService(hubble).url == "https://hst.esac.esa.int/tap-server/tap"
        @test VO.TAPService(euclid).url == "https://eas.esac.esa.int/tap-server/tap"
        @test Esa("hubble"; mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
        for mission in ("jwst", "", "hubble; x", "xmm-newton")
            @test_throws InvalidQuery Esa(mission)
        end
    end

    @testset "observations of XMM-Newton" begin
        xmm = Esa(" XMM")
        @test xmm.mission == "xmm" && sprint(show, xmm) == "Esa(\"xmm\")"
        @test VO.TAPService(xmm).url == "https://nxsa.esac.esa.int/tap-server/tap"
        data = "https://nxsa.esac.esa.int/nxsa-sl/servlet/data-action-aio?obsno="

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.xcone)
        @test propertynames(r) == (:dist, :observation_id, :target, :ra, :dec, :revolution,
                                   :start_utc, :end_utc, :duration, :with_science, :access_url)
        @test length(r.observation_id) == 5 && r.dist == sort(r.dist) && all(<(0.26), r.dist)
        @test r.access_url == data .* r.observation_id

        r = @test_logs (:warn,) match_mode = :any replaying(CALLS.xpicked)
        @test propertynames(r) == (:dist, :observation_id, :access_url)
        @test r.access_url == data .* r.observation_id

        r = @test_logs (:warn,) match_mode = :any replaying(CALLS.xall)
        @test issubset((:dist, :access_url, :stc_s, :observation_fov_scircle), propertynames(r))

        r = @test_logs (:warn,) match_mode = :any replaying(CALLS.xfilter)
        @test r.target == fill("Crab", 3)

        r = @test_logs (:warn,) match_mode = :any replaying(CALLS.xsources)
        @test propertynames(r) == (:dist, :iauname, :ra, :dec) && all(<(0.1), r.dist)

        err = thrown(CALLS.xnoplace)
        @test err isa InvalidQuery && occursin("xsa.v_proposal", err.message)
        r = replaying(CALLS.xcolumns)
        @test "observation_fov_scircle" in r.column && !("access_url" in r.column)
    end

    @testset "observations of INTEGRAL" begin
        integral = Esa("INTEGRAL")
        @test integral.mission == "integral" && sprint(show, integral) == "Esa(\"integral\")"
        @test VO.TAPService(integral).url == "https://isla.esac.esa.int/tap/tap"

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.icone)
        @test propertynames(r) == (:dist, :obs_id, :target_name, :s_ra, :s_dec,
                                   :instrument_name, :t_min, :t_exptime, :obs_release_date,
                                   :access_estsize, :access_url)
        @test length(r.obs_id) == 5 && r.dist == sort(r.dist) && all(<(12.1), r.dist)
        @test all(startswith("https://isla.esac.esa.int/tap/data?retrieval_type=SCW&"), r.access_url)

        r = @test_logs (:warn,) match_mode = :any replaying(CALLS.ibox)
        @test propertynames(r) == (:dist, :obs_id) && length(r.obs_id) == 3

        r = @test_logs (:warn,) match_mode = :any replaying(CALLS.ifilter)
        @test r.target_name == fill("Crab", 3)

        r = replaying(CALLS.isources)
        @test propertynames(r) == (:dist, :name, :ra, :dec) && "Crab" in r.name && all(<(1), r.dist)

        err = thrown(CALLS.inoplace)
        @test err isa InvalidQuery && occursin("ila.instrument", err.message)
        r = replaying(CALLS.icatalogs)
        @test "ila.science_window" in r.catalog && all(==("ila"), r.schema)
        r = replaying(CALLS.icolumns)
        @test "s_region" in r.column && "access_url" in r.column
    end

    @testset "observations of Hubble" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.hcone)
        @test propertynames(r) == (:dist, :obs_id, :target_name) && length(r.obs_id) == 20
        @test Tables.istable(r) && istruncated(r) && r.dist == sort(r.dist) && all(<(0.01), r.dist)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.hbox)
        @test propertynames(r) == (:dist, :obs_id, :instrument_name) && length(r.dist) == 20

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.husual)
        @test propertynames(r) == (:dist, :obs_id, :target_name, :s_ra, :s_dec, :instrument_name,
                                   :dataproduct_type, :calib_level, :em_min, :em_max, :t_exptime,
                                   :obs_release_date, :access_url)
        @test startswith(r.access_url[1], "https://hst.esac.esa.int/tap-server/data?RETRIEVAL_TYPE=")

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.hall)
        @test length(propertynames(r)) == 40 && :s_region in propertynames(r)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.hname)
        @test length(r.obs_id) == 5 && all(==("NGC5194"), r.target_name) && all(<(10 / 3600), r.dist)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.hfilter)
        @test all(==(3), r.calib_level) && length(r.obs_id) == 3 && :dist ∉ propertynames(r)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.hsc)
        @test propertynames(r) == (:dist, :match_ra, :match_dec) && r.dist == sort(r.dist)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.htarget)
        @test propertynames(r) == (:description, :moving, :name, :observation_id)

        r = replaying(CALLS.hjob)
        @test r.obs_id == ["f05i0201m", "f05i0202m", "f05i0203m"]
    end

    @testset "data of Euclid" begin
        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.econe)
        @test propertynames(r) == (:dist, :file_name, :obs_collection, :s_ra, :s_dec,
                                   :instrument_name, :filter, :dataproduct_type, :calib_level,
                                   :access_url)
        @test length(r.file_name) == 5 && r.dist == sort(r.dist)
        @test all(u -> startswith(u, "https://eas.esac.esa.int/sas-dd/data?"), r.access_url)

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.eusual)
        @test propertynames(r) == (:dist, :file_name, :filter, :calib_level) && length(r.filter) == 5

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.ecat)
        @test propertynames(r) == (:dist, :object_id, :right_ascension) && r.dist == sort(r.dist)
        @test all(<(0.005), r.dist) && r.object_id[1] == 2678998173672002444

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying(CALLS.ecatbox)
        @test propertynames(r) == (:dist, :object_id) && length(r.object_id) == 3
    end

    @testset "the query that is sent" begin
        hubble, euclid = Esa("hubble"), Esa("euclid")
        text = adql(() -> query(hubble, CRAB; radius = 0.01u"°", maxrec = 5))
        @test startswith(text, "SELECT DISTANCE(POINT('ICRS', s_ra, s_dec), POINT('ICRS', " *
                               "83.63308, 22.01447)) AS dist, obs_id, target_name, s_ra, s_dec, " *
                               "instrument_name, dataproduct_type, calib_level, em_min, em_max, " *
                               "t_exptime, obs_release_date, access_url FROM ivoa.ObsCore WHERE " *
                               "1 = INTERSECTS(CIRCLE('ICRS', 83.63308, 22.01447, 0.01), s_region)")
        @test endswith(text, " ORDER BY dist")

        text = adql(() -> query(hubble, CRAB; width = 0.02u"°", height = 0.01u"°",
                                catalog = "IVOA.OBSCORE", columns = [:obs_id, "S_RA"],
                                filters = ["calib_level" => (2, 3), "instrument_name" => <("B")]);
                    url = HUBBLE)
        @test occursin("AS dist, obs_id, s_ra FROM ivoa.ObsCore WHERE 1 = INTERSECTS(POLYGON('ICRS', ", text)
        @test occursin("AND calib_level BETWEEN 2 AND 3 AND instrument_name < 'B' ORDER BY dist", text)

        text = adql(() -> query(euclid, CRAB; radius = 0.01u"°", maxrec = 5); url = EUCLID)
        @test occursin("file_name, obs_collection, s_ra, s_dec, instrument_name, filter, " *
                       "dataproduct_type, calib_level, access_url FROM ivoa.ObsCore WHERE", text)

        # Another table is searched by the position that its archive marks, and all columns.
        texts = asked(() -> query(euclid, CRAB; radius = 0.01u"°", catalog = "q1.mer_catalogue",
                                  columns = :all); url = EUCLID)
        @test length(texts) == 2
        @test occursin("LOWER(table_name) = 'q1.mer_catalogue' AND (ucd = 'pos.eq.ra;meta.main'", texts[1])
        @test startswith(texts[2], "SELECT DISTANCE(POINT('ICRS', ra, dec), POINT('ICRS', 83.63308, 22.01447)) " *
                                   "AS dist, * FROM q1.mer_catalogue WHERE 1 = CONTAINS(POINT('ICRS', ra, dec), ")

        # The whole table, with filters or with a limit.
        text = adql(() -> query(hubble; catalog = "ehst.target", filters = ["name" => "M51"]))
        @test text == "SELECT * FROM ehst.target WHERE name = 'M51'"
        text = adql(() -> query(hubble; columns = "obs_id", maxrec = 4))
        @test text == "SELECT obs_id FROM ivoa.ObsCore"
    end

    @testset "tables and columns" begin
        r = replaying(CALLS.hcatalogs)
        @test propertynames(r) == (:catalog, :schema, :title)
        @test r.catalog == ["hsc.hubble_sc", "hsc.hubble_sc_ra_dec"] && all(==("hsc"), r.schema)

        @test replaying(CALLS.hwords).catalog == ["hcv.hcv", "hcv.mv_hcv_agg", "hsc.hubble_sc_ra_dec"]

        r = replaying(CALLS.hcolumns)
        @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
        @test length(r.column) == 39 && "s_region" in r.column && "access_url" in r.column

        r = replaying(CALLS.ecatalogs)
        @test length(r.catalog) == 57 && all(startswith("q1."), r.catalog) && all(==("q1"), r.schema)
        # The links in the descriptions of Euclid are of no use in a table.
        @test all(t -> !occursin('<', t) && !occursin("  ", t), skipmissing(r.title))
        @test r.title[1] == "Click here for more information on NIR Calibrated Frame Click here " *
                            "for more information on Vis Calibrated Quad Frame"

        @test replaying(CALLS.ewords).catalog[end] == "q1.phz_photo_z"
        @test length(replaying(CALLS.ecolumns).column) == 471

        listing = Server(HUBBLE => votable(["catalog", "schema", "title"], ["a.b", "a", "t"]))
        replaying(() -> catalogs(Esa("hubble"); words = "source catalogue", schema = "HSC");
                  transport = listing)
        text = adqlof(only(listing.asked))
        @test occursin("schema_name NOT IN ('tap_schema', 'tap_config', 'public') AND " *
                       "(LOWER(table_name) LIKE '%source%' OR LOWER(description) LIKE '%source%') AND " *
                       "(LOWER(table_name) LIKE '%catalogue%' OR LOWER(description) LIKE '%catalogue%') " *
                       "AND schema_name = 'hsc' ORDER BY schema_name, table_name", text)
        for words in ("a'b", "50%", ["x;y"])
            @test_throws InvalidQuery catalogs(Esa(); words)
        end
        @test_throws InvalidQuery catalogs(Esa(); schema = "a b")
        listing = Server(HUBBLE => votable(["column"], ["x"]))
        replaying(() -> columns(Esa()); transport = listing)
        @test occursin("LOWER(table_name) = 'ivoa.obscore' ORDER BY column_index",
                       adqlof(only(listing.asked)))
    end

    @testset "errors" begin
        for (call, text) in ((CALLS.hnocolumn, "Unknown column"), (CALLS.hnotable, "Unknown table"),
                             (CALLS.hnocatalog, "ehst.nosuch"),
                             (CALLS.hnoplace, "no table \"ehst.target\" with a position"))
            err = thrown(call)
            @test err isa InvalidQuery && occursin(text, err.message)
        end

        # A name goes into a query only as a name of a table or a column.
        for catalog in ("ivoa.ObsCore; DROP TABLE x", "a b", "", "x", "x.y.z", "1x.y")
            @test_throws InvalidQuery query(Esa(); catalog, maxrec = 1)
            @test_throws InvalidQuery columns(Esa(), catalog)
        end
        @test_throws InvalidQuery query(Esa(); catalog = 3, maxrec = 1)
        @test_throws InvalidQuery query(Esa())
        @test_throws InvalidQuery query(Esa(); columns = "x; y", maxrec = 1)
        @test_throws InvalidQuery query(Esa(); columns = String[], maxrec = 1)
        @test_throws InvalidQuery query(Esa(), "  ")
        @test_throws InvalidQuery query(Esa(), CRAB; radius = 1u"°", catalog = "ehst.target")

        # A table that has no position, or one that is not clear, is not searched by place.
        server = Server(HUBBLE => votable(["column_name", "ucd"], ["a", "pos.eq.ra;meta.main"],
                                          ["b", "pos.eq.ra;meta.main"]))
        err = thrown(() -> query(Esa(), CRAB; radius = 1u"°", catalog = "x.y"); transport = server)
        @test err isa InvalidQuery && occursin("position to search by", err.message)

        # A server that fails, or answers with a page.
        err = thrown(() -> query(Esa(); maxrec = 1); transport = Server(HUBBLE => "<html><body>Down</body></html>"))
        @test err isa AstroQuery.RemoteServiceError
        err = thrown(() -> query(Esa(); maxrec = 1); transport = Server())
        @test err isa AstroQuery.RemoteServiceError
    end

    @testset "downloads" begin
        url = "https://eas.esac.esa.int/sas-dd/data?RETRIEVAL_TYPE=FILE&release=dr1&file_name="
        files = Server(url * "a.fits" => "fits a", url * "b%20c.fits" => "fits b",
                       "https://hst.esac.esa.int/tap-server/data" => "zip",
                       url * "page.fits" => "<html><title>Down</title></html>")
        hubble = "https://hst.esac.esa.int/tap-server/data?RETRIEVAL_TYPE=OBSERVATION&OBSERVATIONID=x"
        mktempdir() do top
            esa = Esa("euclid")
            path = replaying(() -> download(esa, url * "a.fits", joinpath(top, "a.fits")); transport = files)
            @test path == joinpath(top, "a.fits") && read(path, String) == "fits a"

            paths = replaying(() -> download(esa, [url * "a.fits", url * "b%20c.fits", url * "a.fits"],
                                             joinpath(top, "d")); transport = files)
            @test basename.(paths) == ["a.fits", "b c.fits"] && read(paths[2], String) == "fits b"

            # An address of Hubble is downloaded to a path of its own.
            path = replaying(() -> download(Esa(), hubble, joinpath(top, "h.zip")); transport = files)
            @test read(path, String) == "zip"

            empty!(files.asked)
            for urls in ([url * "x/a.fits", url * "y/a.fits"], ["file:///etc/hosts"], [hubble],
                         [url * "%2E%2E"], [url * "a%2Fb"], ["s3://esa/x"])
                @test_throws InvalidQuery replaying(
                    () -> download(esa, urls, joinpath(top, "e")); transport = files)
            end
            @test isempty(files.asked) && !ispath(joinpath(top, "e"))
            @test_throws InvalidQuery download(esa, replaying(CALLS.ecat), top)

            @test_throws AstroQuery.RemoteServiceError replaying(
                () -> download(esa, url * "page.fits", joinpath(top, "p.fits")); transport = files)
            @test !isfile(joinpath(top, "p.fits"))
        end
    end
end
end
