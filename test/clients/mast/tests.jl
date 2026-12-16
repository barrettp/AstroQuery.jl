# Tests of the MAST client, which replay recorded answers and so need no network.

module MastTests
using Test, Tables, Dates
using AstroQuery: MastClient
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A service that gives the same answer to everything, and keeps what it was asked.
struct Says <: AstroQuery.AbstractTransport
    body::String
    status::Int
    asked::Vector{AstroQuery.Request}
end

Says(body, status = 200) = Says(body, status, AstroQuery.Request[])

function AstroQuery.send(transport::Says, request::AstroQuery.Request)
    push!(transport.asked, request)
    return AstroQuery.Response(request.url, transport.status,
                               ["content-length" => string(sizeof(transport.body))],
                               Vector{UInt8}(transport.body))
end

# MAST, saying of its first `times` answers that the query is still running.
struct Running <: AstroQuery.AbstractTransport
    times::Int
    asked::Vector{Vector{UInt8}}
end

function AstroQuery.send(transport::Running, request::AstroQuery.Request)
    push!(transport.asked, request.body)
    length(transport.asked) <= transport.times || return AstroQuery.send(REPLAY, request)
    return AstroQuery.Response(request.url, 200, Pair{String,String}[],
                               Vector{UInt8}("{\"status\" : \"EXECUTING\", \"msg\" : \"\"}"))
end

# On Julia 1.10 the settings are lost under `@test_logs`, so it goes around this.
replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false)

# What a call throws, to read its message.
function thrown(call; kw...)
    try
        replaying(call; kw...)
    catch err
        return err
    end
    return nothing
end

# What MAST was asked, as the JSON that it was sent.
function asked(call)
    transport = Says("{}")
    thrown(call; transport)
    body = String(copy(only(transport.asked).body))
    return AstroQuery.URIs.unescapeuri(chopprefix(body, "request="))
end

# The catalogues

# A server that answers each query with what `answer` makes of its text, and keeps what
# was asked.
struct Catalogues <: AstroQuery.AbstractTransport
    answer::Function
    asked::Vector{AstroQuery.Request}
end

Catalogues(answer = adql -> table(["ra" => "double", "dec" => "double"])) =
    Catalogues(answer, AstroQuery.Request[])

# A VOTable with columns of the types given.
table(fields, rows...) = """<?xml version="1.0" encoding="UTF-8"?>
<VOTABLE version="1.4" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE type="results"><TABLE>
$(join(("<FIELD name=\"$n\" datatype=\"$t\"$(t == "char" ? " arraysize=\"*\"" : "")/>" for (n, t) in fields), "\n"))
<DATA><TABLEDATA>
$(join(("<TR>" * join(("<TD>$c</TD>" for c in row)) * "</TR>" for row in rows), "\n"))
</TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""

sent(request) = String(copy(request.body))

function adqlof(request)
    query = match(r"(?:^|&)QUERY=([^&]*)", sent(request))
    return query === nothing ? AstroQuery.URIs.unescapeuri(replace(sent(request), '+' => ' ')) :
           AstroQuery.URIs.unescapeuri(replace(query[1], '+' => ' '))
end

function AstroQuery.send(transport::Catalogues, request::AstroQuery.Request)
    push!(transport.asked, request)
    body = transport.answer(adqlof(request))
    return AstroQuery.Response(request.url, 200, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
end

# The text of what a query of a catalogue asks, in order.
function adqls(call, answer...)
    transport = Catalogues(answer...)
    withconfig(() -> call(); transport, cache = false, retries = 0)
    return adqlof.(transport.asked)
end

# A server that answers a request for the columns of a mission with those given, a search
# with the CSV given and a list of products with the JSON given, and keeps the requests.
struct Missions <: AstroQuery.AbstractTransport
    columns::String
    rows::String
    products::String
    status::Int
    asked::Vector{AstroQuery.Request}
end

described(name, datatype = "char", queryable = "yes") =
    """{"field_name": "$name", "column_name": "$name", "datatype": "$datatype", """ *
    """"queryable": "$queryable", "description": "a \\"$name\\""}"""

const HSTCOLUMNS = "[" * join([described("search_pos", "char", "no"),
    described("sci_data_set_name"), described("sci_pep_id", "long"),
    described("sci_instrume"), described("sci_start_time"),
    described("sci_actual_duration", "float"), described("sci_hidden", "char", "no"),
    described("ang_sep", "float")], ", ") * "]"

Missions(; columns = HSTCOLUMNS, rows = "sci_data_set_name,sci_pep_id\nA1,7\n",
         products = """{"products": []}""", status = 200) =
    Missions(columns, rows, products, status, AstroQuery.Request[])

function AstroQuery.send(transport::Missions, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = string(request.url)
    address = request.url
    listing = occursin("column_list", url)
    body = listing ? transport.columns :
           occursin("list_products", url) ? transport.products : transport.rows
    status = listing ? 200 : transport.status
    return AstroQuery.Response(address, status, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
end

missioning(call, transport) = withconfig(call; transport, cache = false, retries = 0)

# What a search of a mission sends.
function searched(call; kw...)
    transport = Missions(; kw...)
    missioning(call, transport)
    return MastClient.readjson(sent(last(transport.asked)))
end

# The cutout that was asked of MAST for the tests: one FITS file of a deep field.
const DEEP = joinpath(@__DIR__, "data", "deep.zip")

# A zip file of files that are stored as they are, as MAST writes them.
function zipped(files::Pair...; method = 0x0000, checksum = nothing)
    io, directory = IOBuffer(), IOBuffer()
    put(out, values...) = foreach(v -> write(out, htol(v)), values)
    for (name, content) in files
        bytes = Vector{UInt8}(content)
        crc = something(checksum, ~MastClient.crc32(0xffffffff, bytes))
        offset, size = UInt32(position(io)), UInt32(length(bytes))
        put(io, 0x04034b50, 0x000a, 0x0000, method, 0x0000, 0x0000, crc, size, size,
            UInt16(ncodeunits(name)), 0x0000)
        write(io, name, bytes)
        put(directory, 0x02014b50, 0x031e, 0x000a, 0x0000, method, 0x0000, 0x0000, crc,
            size, size, UInt16(ncodeunits(name)), 0x0000, 0x0000, 0x0000, 0x0000,
            0x00000000, offset)
        write(directory, name)
    end
    start, listing = UInt32(position(io)), take!(directory)
    write(io, listing)
    put(io, 0x06054b50, 0x0000, 0x0000, UInt16(length(files)), UInt16(length(files)),
        UInt32(length(listing)), start, 0x0000)
    return take!(io)
end

# A server that gives each address, without its query, a status, headers and bytes, and
# keeps what it was asked.
struct Cutter <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Cutter(answers::Pair...) = Cutter(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Cutter, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = first(split(string(request.url), '?'))
    status, headers, body = get(transport.answers, url, (404, [], "not found"))
    bytes = Vector{UInt8}(body)
    headers = [headers; "content-length" => string(length(bytes))]
    return AstroQuery.Response(request.url, status, Pair{String,String}[headers...], bytes)
end

const ZCUT = "https://mast.stsci.edu/zcut/api/v0.1/astrocut"
const TESSCUT = "https://mast.stsci.edu/tesscut/api/v0.1/astrocut"

cutting(call, transport) = withconfig(call; transport, cache = false, retries = 0)

@testset "MAST" begin
    mast = Mast()

    @testset "observations" begin
        r = @test_logs (:warn, r"more rows") match_mode = :any replaying() do
            CALLS.cone(mast)
        end
        @test length(r.obsid) == 5 && istruncated(r)
        @test Tables.istable(r)
        @test :distance in propertynames(r) && :dataURL in propertynames(r)
        @test eltype(skipmissing(r.obsid)) == Int64

        replaying() do
            r = CALLS.filtered(mast)
            @test !isempty(r.obsid) && all(==("SDSS"), r.obs_collection)
            @test !istruncated(r)
            @test SPECTRUM in r.obsid

            @test isempty(CALLS.empty(mast).obsid)
        end

        r = @test_logs (:warn, r"more rows") match_mode = :any replaying() do
            CALLS.ranged(mast)
        end
        @test all(==("JWST"), r.obs_collection)
        @test all(t -> 59800 <= t <= 59801, r.t_min)

        # A name is resolved, and then 0.2° around it is searched.
        r = @test_logs (:warn, r"more rows") match_mode = :any replaying() do
            CALLS.name(mast)
        end
        @test length(r.obsid) == 3
    end

    @testset "what MAST is asked" begin
        @test asked(() -> CALLS.cone(mast)) ==
              "{\"service\":\"Mast.Caom.Cone\",\"params\":{\"ra\":210.80227,\"dec\":54.34895," *
              "\"radius\":0.005},\"format\":\"votable\",\"pagesize\":5,\"page\":1}"
        text = asked(() -> near(mast; filters = ["instrument_name" => ["a\"b\\", "c\n"],
                                                 "t_exptime" => (1, 2.5)]))
        @test occursin("\"service\":\"Mast.Caom.Filtered.Position\"", text)
        @test occursin("{\"paramName\":\"instrument_name\",\"values\":[\"a\\\"b\\\\\"," *
                       "\"c\\u000a\"]}", text)
        @test occursin("{\"paramName\":\"t_exptime\",\"values\":[{\"min\":1,\"max\":2.5}]}", text)
        @test occursin("\"position\":\"210.80227, 54.34895, 0.005\"", text)
        @test occursin("\"obsid\":\"1,2\"", asked(() -> products(mast, [1, missing, 2, 1])))
        named = asked(() -> query(mast; filters = (obs_collection = "HST",)))
        @test occursin("{\"paramName\":\"obs_collection\",\"values\":[\"HST\"]}", named)
    end

    @testset "wrong queries" begin
        err = thrown(() -> CALLS.nocolumn(mast))
        @test err isa InvalidQuery && occursin("MAST rejected", err.message)
        offline(call) = thrown(call; transport = Says("unused", 500)) isa InvalidQuery
        @test offline(() -> query(mast))
        @test offline(() -> query(mast, M101))
        @test offline(() -> query(mast, ""))
        @test offline(() -> near(mast; maxrec = 0))
        @test offline(() -> near(mast; filters = "obs_collection" => String[]))
        @test offline(() -> near(mast; filters = "t_min" => Inf))
        @test offline(() -> near(mast; filters = "t_min" => missing))
        @test offline(() -> products(mast, Int[]))
        @test offline(() -> products(mast, "355135699"))
        @test offline(() -> query(mast, M101; width = 1u"°", height = 1u"°"))
    end

    @testset "data products" begin
        replaying() do
            files = CALLS.products(mast)
            # Files that several observations share are listed too.
            @test all(==(SPECTRUM), files.parent_obsid)
            @test SPECTRUM in files.obsID
            @test all(uri -> startswith(uri, "mast:SDSS/"), files.dataURI)
            @test "spec-1323-52797-0012.fits" in files.productFilename

            # The obsids of a table of observations are asked for.
            @test isempty(CALLS.noobsid(mast).dataURI)
        end
        r = replaying(() -> CALLS.products(mast))
        @test_throws InvalidQuery replaying(() -> products(mast, r))   # it has no obsid
        r = replaying(() -> CALLS.filtered(mast))
        @test occursin("\"obsid\":\"" * join(unique(r.obsid), ",") * "\"",
                       asked(() -> products(mast, r)))
    end

    @testset "a query that is still running" begin
        transport = Running(1, Vector{UInt8}[])
        r = replaying(() -> CALLS.products(mast); transport)
        @test !isempty(r.dataURI)
        @test length(transport.asked) == 2 && allequal(transport.asked)
    end

    @testset "failures of MAST" begin
        for (body, status) in (("<html><title>Down</title></html>", 200), ("oops", 500),
                               ("{\"status\":\"ERROR\",\"msg\":\"no luck\"}", 200))
            err = thrown(() -> CALLS.cone(mast); transport = Says(body, status))
            @test err isa RemoteServiceError
        end
        err = thrown(() -> CALLS.cone(mast);
                     transport = Says("{\"status\":\"ERROR\",\"msg\":\"no luck\"}"))
        @test occursin("no luck", err.message)
    end

    @testset "files" begin
        fake = Says("SIMPLE  = T")
        fetching(f) = withconfig(f; transport = fake, cache = false)
        mktempdir() do folder
            uri = "mast:HST/product/a_drz.fits"
            path = fetching(() -> download(mast, uri, joinpath(folder, "one.fits")))
            @test read(path, String) == "SIMPLE  = T"
            sent = only(fake.asked)
            @test string(sent.url) == "https://mast.stsci.edu/api/v0.1/Download/file?" *
                                      "uri=mast%3AHST%2Fproduct%2Fa_drz.fits"

            # A file that is there is kept.
            fetching(() -> download(mast, uri, path))
            @test length(fake.asked) == 1

            paths = fetching(() -> download(mast, [uri, uri,
                                  "https://archive.stsci.edu/x/b.txt"], joinpath(folder, "two")))
            @test basename.(paths) == ["a_drz.fits", "b.txt"]
            @test all(isfile, paths)
            @test string(fake.asked[end].url) == "https://archive.stsci.edu/x/b.txt"

            empty!(fake.asked)
            refused(uris) = @test_throws InvalidQuery fetching(
                () -> download(mast, uris, joinpath(folder, "three")))
            refused(["mast:A/x.fits", "mast:B/x.fits"])      # one name for two files
            refused(["mast:A/.."])
            refused(["mast:A/x.fits", "mast:A/"])
            refused(["mast:HLA/cgi-bin/fitscut.cgi?a=1"])
            @test_throws InvalidQuery fetching(
                () -> download(mast, "file:///etc/hosts", joinpath(folder, "x")))
            @test isempty(fake.asked) && !ispath(joinpath(folder, "three"))

            files = replaying(() -> CALLS.products(mast))
            paths = fetching(() -> download(mast, files, joinpath(folder, "four")))
            @test sort(basename.(paths)) == sort(unique(files.productFilename))
        end
    end

    @testset "catalogues" begin
        r = replaying(() -> CALLS.tic(mast))
        @test propertynames(r)[1:4] == (:dist, :id, :ra, :dec) && length(r.id) == 14
        @test Tables.istable(r) && !istruncated(r) && issorted(r.dist) && all(<=(0.005), r.dist)

        r = @test_logs (:warn, r"more rows") match_mode = :any replaying(() -> CALLS.ticfiltered(mast))
        @test propertynames(r) == (:dist, :id, :tmag, :ra, :dec) && length(r.id) == 3
        @test all(<(18), r.tmag) && istruncated(r) && issorted(r.dist)

        r = replaying(() -> CALLS.gaia(mast))
        @test propertynames(r)[1:4] == (:dist, :source_id, :ra, :dec) && length(r.source_id) == 5
        @test eltype(r.source_id) == Int64 && issorted(r.dist)

        r = replaying(() -> CALLS.gaiabox(mast))
        @test propertynames(r) == (:dist, :source_id, :ra, :dec) && length(r.source_id) == 11

        r = @test_logs (:warn, r"more rows") match_mode = :any replaying(() -> CALLS.gaianame(mast))
        @test length(r.source_id) == 3 && all(<(10 / 3600), r.dist)

        for (call, columns) in ((CALLS.ps1, (:objid, :ramean, :decmean)),
                                (CALLS.hsc, (:matchid, :matchra, :matchdec)),
                                (CALLS.skymapper, (:object_id, :raj2000, :dej2000)),
                                (CALLS.candels, (:objid, :id, :iau_name)))
            r = withconfig(() -> call(mast); transport = REPLAY, cache = false)
            @test propertynames(r)[2:4] == columns && issorted(r.dist) && !isempty(r.dist)
            @test all(<=(0.01), r.dist)
        end

        r = replaying(() -> CALLS.byid(mast))
        @test propertynames(r) == (:id, :tmag) && r.id == [261136679]

        for (call, text) in ((CALLS.notindexed, "non-indexed"), (CALLS.nocatcolumn, "Unknown column"),
                             (CALLS.nocattable, "dbo.nosuch"))
            err = thrown(() -> call(mast))
            @test err isa InvalidQuery && occursin(text, err.message)
        end
    end

    @testset "the listings of catalogues" begin
        r = replaying(() -> CALLS.collections(mast))
        @test propertynames(r) == (:catalog, :title) && r.catalog[1:3] == ["tic", "gaiadr3", "ps1dr2"]
        @test catalogs(mast; words = ["hubble", "catalog"]).catalog == ["hsc", "hscv2"]
        @test catalogs(mast; words = ["pan-starrs", "release 1"]).catalog == ["ps1dr1"]
        r = replaying(() -> CALLS.tables(mast))
        @test length(r.catalog) == 35 && all(startswith("ps1dr2.dbo."), r.catalog)
        @test all(i -> occursin("stack", lowercase(r.catalog[i] * coalesce(r.title[i], ""))),
                  eachindex(r.catalog))
        r = replaying(() -> CALLS.ticcolumns(mast))
        @test propertynames(r) == (:column, :unit, :ucd, :datatype, :description)
        @test length(r.column) == 125 && "tmag" in r.column
        for words in ("", ["a", " "], 3)
            @test_throws InvalidQuery catalogs(mast; words)
        end
        @test_throws InvalidQuery catalogs(mast; collection = "nosuch")
    end

    @testset "what a catalogue is asked" begin
        centre = "83.633, 22.014"
        text = only(adqls(() -> query(mast, CRAB; catalog = "gaiadr3", radius = 0.01u"°",
                                      columns = "source_id", filters = "ruwe" => <(1.4))))
        @test text == "SELECT TOP 50000 source_id, ra, dec FROM dbo.gaia_source WHERE " *
                      "1 = CONTAINS(POINT('ICRS', ra, dec), CIRCLE('ICRS', $centre, 0.01)) " *
                      "AND ruwe < 1.4"
        text = only(adqls(() -> query(mast, CRAB; catalog = "GaiaDR3", width = 1u"°", height = 1u"°",
                                      columns = :all, maxrec = 7)))
        # A rectangle is asked for as the circle that holds it, and all that are in it.
        @test startswith(text, "SELECT TOP 100000 * FROM dbo.gaia_source WHERE 1 = CONTAINS(" *
                               "POINT('ICRS', ra, dec), CIRCLE('ICRS', $centre, 0.707")

        # Ranges, of a catalogue whose service cannot ask about a circle, and all that are in
        # them, so that the nearest are not missed.
        places = "SELECT TOP 100000 id, ra, dec FROM dbo.candels_master_view WHERE "
        ranged(centre; radius = 0.5u"°") = only(adqls(() -> query(mast, centre;
            catalog = "candels.dbo.candels_master_view", radius, columns = "id", maxrec = 2),
            adql -> occursin("tap_schema", adql) ?
                table(["column_name" => "char", "ucd" => "char"], ["ra", "pos.eq.ra;meta.main"],
                      ["dec", "pos.eq.dec;meta.main"]) :
                table(["id" => "int", "ra" => "double", "dec" => "double"]))[2:2])
        @test ranged(ICRSCoords(deg2rad(150), deg2rad(0))) ==
              places * "dec BETWEEN -0.5 AND 0.5 AND ra BETWEEN 149.5 AND 150.5"
        @test ranged(ICRSCoords(deg2rad(0.2), deg2rad(0))) ==
              places * "dec BETWEEN -0.5 AND 0.5 AND (ra >= 359.7 OR ra <= 0.7)"
        @test ranged(ICRSCoords(deg2rad(10), deg2rad(89.8))) == places * "dec BETWEEN 89.3 AND 90.0"

        # The stars of TIC are found by the portal, and then asked for by their identifiers.
        portal(ids...) = adql -> occursin("Mast.Catalogs.Tic.Cone", adql) ?
            table(["ID" => "char"], ([i] for i in ids)...) :
            table(["id" => "long", "ra" => "double", "dec" => "double"])
        first_, second = adqls(() -> query(mast, CRAB; catalog = "tic", radius = 0.01u"°",
                                           columns = "id"), portal("12", "7"))
        @test occursin("\"params\":{\"ra\":83.633,\"dec\":22.014,\"radius\":0.01}", first_)
        @test second == "SELECT TOP 100000 id, ra, dec FROM dbo.CatalogRecord WHERE id IN (12, 7)"
        @test adqls(() -> query(mast, CRAB; catalog = "tic", radius = 0.01u"°", columns = "id"),
                    portal())[2] == "SELECT TOP 100000 id, ra, dec FROM dbo.CatalogRecord WHERE id IN (-1)"

        # The position of another table is the one that it marks, the plain or mean one.
        marks(rows...) = adql -> occursin("tap_schema", adql) ?
            table(["column_name" => "char", "ucd" => "char"], rows...) :
            table(["x" => "double", "ramean" => "double", "decmean" => "double",
                   "ra" => "double", "dec" => "double"])
        lookup, search = adqls(() -> query(mast, CRAB; catalog = "ps1dr2.dbo.StackObjectView",
                                           radius = 0.01u"°"),
            marks(["sourcera", "pos.eq.ra;meta.main"], ["ramean", "pos.eq.ra;meta.main;stat.mean"],
                  ["decmean", "pos.eq.dec;meta.main"], ["sourcedec", "pos.eq.dec;meta.main"]))
        @test occursin("LOWER(table_name) = 'dbo.stackobjectview' AND ucd LIKE", lookup)
        @test occursin("SELECT TOP 50000 * FROM dbo.StackObjectView WHERE 1 = CONTAINS(" *
                       "POINT('ICRS', ramean, decmean)", search)
        err = thrown(() -> query(mast, CRAB; catalog = "ps1dr2.dbo.filter", radius = 0.01u"°");
                     transport = Catalogues(marks(["ra", "pos.eq.ra;meta.main"])))
        @test err isa InvalidQuery && occursin("marks no position", err.message)

        # The whole of a catalogue, with filters or a number of rows.
        @test only(adqls(() -> query(mast; catalog = "tic", filters = "id" => 5),
                         adql -> table(["id" => "long"]))) ==
              "SELECT TOP 50000 id, ra, dec, tmag, vmag, gaiamag, teff, logg, rad, mass, " *
              "d, plx, pmra, pmdec, objtype FROM dbo.CatalogRecord WHERE id = 5"
        @test only(adqls(() -> query(mast; catalog = "hsc", maxrec = 3),
                         adql -> table(["matchid" => "long"]))) ==
              "SELECT TOP 3 matchid, matchra, matchdec, numimages, numvisits, a_f606w, " *
              "a_f814w, ci, targetname FROM dbo.SumMagAper2CatView"
    end

    @testset "what a catalogue refuses" begin
        refused(call) = @test_throws InvalidQuery withconfig(call; transport = Catalogues(), cache = false)
        for catalog in ("nosuch", "tic; DROP TABLE x", "tic.a.b.c", "tic.x y", "caom", "", 3,
                        "3dhst", "mast_catalogs")
            refused(() -> query(mast, CRAB; catalog, radius = 1u"°"))
        end
        refused(() -> query(mast; catalog = "tic"))
        refused(() -> query(mast, CRAB; catalog = "gaiadr3", radius = 1u"°", columns = "a b"))
        refused(() -> query(mast, CRAB; catalog = "gaiadr3", radius = 1u"°", columns = String[]))
        refused(() -> query(mast, CRAB; catalog = "gaiadr3", radius = 1u"°", maxrec = 0))
        refused(() -> query(mast, CRAB; catalog = "gaiadr3", width = 181u"°", height = 1u"°"))
        refused(() -> query(mast, CRAB; radius = 1u"°", columns = "s_ra"))
        refused(() -> query(mast; filters = "obs_collection" => "HST", columns = "s_ra"))
        refused(() -> query(mast, CRAB; width = 1u"°", height = 1u"°"))
    end

    @testset "what is in an area" begin
        inside, separation = MastClient.inside, MastClient.separation
        cone = AstroQuery.Cone(CRAB, 1.0)
        @test separation(cone, 83.633, 22.014) == 0 && separation(cone, 83.633, 23.014) ≈ 1
        @test inside(cone, 83.633, 22.9) && !inside(cone, 83.633, 23.1)
        box = AstroQuery.Box(ICRSCoords(0.0, 0.0), 2.0, 1.0)
        @test inside(box, 0.99, 0.49) && inside(box, 359.01, -0.49)
        @test !inside(box, 1.01, 0) && !inside(box, 0, 0.51) && !inside(box, 180, 0)
    end

    @testset "missions" begin
        r = replaying(() -> CALLS.hst(mast))
        @test propertynames(r)[1:2] == (:sci_data_set_name, :sci_targname)
        @test length(r.ang_sep) == 5 && issorted(r.ang_sep) && istruncated(r)
        @test eltype(r.sci_ra) == Union{Missing,Float64} && eltype(r.sci_pep_id) == Union{Missing,Int64}
        @test !(:search_pos in propertynames(r))
        angle = only(f for f in VOTable.fields(r) if f.name == "ang_sep")
        @test angle.unit == "arcmin"

        r = @test_logs (:warn, r"more rows") match_mode = :any replaying(() -> CALLS.hstfiltered(mast))
        @test propertynames(r) == (:sci_data_set_name, :sci_pep_id, :sci_actual_duration)
        @test all(==(8591), r.sci_pep_id) && all(<=(100), r.sci_actual_duration)

        r = @test_logs (:warn, r"more rows") match_mode = :any replaying(() -> CALLS.hstname(mast))
        @test length(r.sci_data_set_name) == 3 && all(<=(3), r.ang_sep)

        r = replaying(() -> CALLS.hstnone(mast))
        @test isempty(r.sci_data_set_name) && !istruncated(r) && :sci_ra in propertynames(r)

        err = thrown(() -> CALLS.hstbad(mast))
        @test err isa InvalidQuery && occursin("Bad Request", err.message)

        for (call, key) in ((CALLS.jwst, :fileSetName), (CALLS.iue, :iue_data_id),
                            (CALLS.classy, :Target))
            r = withconfig(() -> call(mast); transport = REPLAY, cache = false)
            @test key in propertynames(r) && length(getproperty(r, key)) == 3
        end
    end

    @testset "the listings of missions" begin
        r = missions(mast)
        @test r.mission == ["hst", "jwst", "iue", "roman", "ullyses", "classy"]
        @test propertynames(r) == (:mission, :title) && r.title[1] == "Hubble Space Telescope"
        r = replaying(() -> CALLS.hstcolumns(mast))
        @test propertynames(r) == (:column, :title, :datatype, :queryable, :description)
        @test length(r.column) == 59 && "sci_data_set_name" in r.column
        @test !any(in(r.column), ("search_pos", "ang_sep"))
    end

    @testset "the files of data sets" begin
        r = replaying(() -> CALLS.hstproducts(mast))
        @test propertynames(r)[1:3] == (:productFilename, :dataURI, :size)
        @test length(r.dataURI) == 44 && all(startswith("mast:HST/product/"), r.dataURI)
        @test eltype(r.size) == Union{Missing,Int64} && "obqu01050_x1d.fits" in r.productFilename
        r = replaying(() -> CALLS.iueproducts(mast))
        @test length(r.dataURI) == 6 && all(startswith("mast:IUE/"), r.dataURI)

        files = """{"products": [{"filename": "a.fits", "jdaviz_uri": "mast:HST/product/a.fits",
            "size": 5, "mrp": false, "exposure": 1.5, "note": ""},
            {"filename": "b.fits", "jdaviz_uri": "mast:HST/product/b.fits", "size": null,
            "mrp": true, "exposure": 2, "note": null}]}"""
        transport = Missions(products = files)
        found = missioning(() -> query(mast; mission = "hst", maxrec = 5), Missions())
        r = missioning(() -> products(mast, found; mission = "hst"), transport)
        @test sent(only(transport.asked)) == "{\"dataset_ids\":[\"A1\"]}"
        @test endswith(string(only(transport.asked).url), "/search/hst/api/v0.1/post_list_products")
        @test r.productFilename == ["a.fits", "b.fits"] && isequal(r.size, [5, missing])
        @test r.mrp == [false, true] && r.exposure == [1.5, 2.0] && all(ismissing, r.note)
        r = @test_logs (:warn, r"more files") missioning(
            () -> products(mast, "A1"; mission = "hst", maxrec = 1), Missions(products = files))
        @test r.productFilename == ["a.fits"] && istruncated(r)
        r = missioning(() -> products(mast, ["A1", "A1", missing]; mission = "hst"), Missions())
        @test isempty(r.productFilename) && propertynames(r) == (:productFilename, :dataURI, :size)

        for observations in (5, String[], [missing], missing)
            @test_throws InvalidQuery missioning(
                () -> products(mast, observations; mission = "hst"), Missions())
        end
        @test_throws InvalidQuery missioning(
            () -> products(mast, found; mission = "jwst"), Missions())
        for answer in ("", "not json", "{\"products\": 3}", "{\"products\": [1]}", "[")
            @test_throws RemoteServiceError missioning(
                () -> products(mast, "A1"; mission = "hst"), Missions(products = answer))
        end
    end

    @testset "what a mission is asked" begin
        body = searched(() -> query(mast, CRAB; mission = "hst", radius = 0.1u"°", maxrec = 7,
                                    columns = "SCI_PEP_ID"))
        @test body["target"] == ["83.633 22.014"] && body["radius"] == 6
        @test body["radius_units"] == "arcminutes" && body["limit"] == 8 && body["skip_count"]
        @test body["select_cols"] == ["sci_data_set_name", "sci_pep_id"]
        @test isempty(body["conditions"])
        body = searched(() -> query(mast; mission = "hst", columns = :all,
            filters = ["sci_pep_id" => [1, 2], "SCI_ACTUAL_DURATION" => (5, 6.5),
                       "sci_instrume" => "!WFC3", "sci_start_time" => >(Date(2012, 5, 24))]))
        @test !haskey(body, "target") && body["limit"] == 50_001
        @test body["conditions"] == [Dict("sci_pep_id" => "1,2"),
            Dict("sci_actual_duration" => "5..6.5"), Dict("sci_instrume" => "!WFC3"),
            Dict("sci_start_time" => ">2012-05-24")]
        @test body["select_cols"] == ["sci_data_set_name", "sci_pep_id", "sci_instrume",
                                      "sci_start_time", "sci_actual_duration", "sci_hidden"]
        body = searched(() -> query(mast; mission = "hst", filters = (; sci_pep_id = <=(3))))
        @test body["conditions"] == [Dict("sci_pep_id" => "<=3")]

        # The rows are of the types that the columns are said to hold.
        r = missioning(() -> query(mast; mission = "hst", maxrec = 1), Missions(rows =
            "sci_data_set_name,sci_pep_id,sci_actual_duration,search_key\n" *
            "12,7,5,x\n13,,6,y\n"))
        @test r.sci_data_set_name == ["12"] && r.sci_pep_id == [7] && r.sci_actual_duration == [5.0]
        @test istruncated(r) && !(:search_key in propertynames(r))
    end

    @testset "what a mission refuses" begin
        refused(call; kw...) = @test_throws InvalidQuery missioning(call, Missions(; kw...))
        refused(() -> query(mast; mission = "kepler", maxrec = 1))
        refused(() -> query(mast; mission = 3, maxrec = 1))
        refused(() -> query(mast; mission = "hst"))
        refused(() -> query(mast; mission = "hst", catalog = "tic", maxrec = 1))
        refused(() -> query(mast, CRAB; mission = "hst", catalog = "tic", radius = 0.1u"°"))
        refused(() -> query(mast, CRAB; mission = "hst", radius = 0.6u"°"))
        refused(() -> query(mast, CRAB; mission = "hst", width = 0.1u"°", height = 0.1u"°"))
        refused(() -> query(mast; mission = "hst", maxrec = 0))
        for columns in ("nosuch", String[], :some)
            refused(() -> query(mast; mission = "hst", columns, maxrec = 1))
        end
        for filters in ("nosuch" => 1, "sci_hidden" => "x", "sci_instrume" => "a,b",
                        "sci_instrume" => "", "sci_instrume" => String[],
                        "sci_instrume" => missing, "sci_pep_id" => !=(3))
            refused(() -> query(mast; mission = "hst", filters))
        end
        refused(() -> query(mast; mission = "hst", maxrec = 1); status = 400,
                rows = "{\"detail\":\"Bad Request\"}")
        for (status, rows) in ((500, "oops"), (200, "<html></html>"), (200, "{}"),
                               (200, "a,b\n1\n"))
            @test_throws RemoteServiceError missioning(
                () -> query(mast; mission = "hst", maxrec = 1), Missions(; status, rows))
        end
        @test_throws RemoteServiceError missioning(
            () -> columns(mast; mission = "hst"), Missions(columns = "[]"))
    end

    @testset "reading JSON" begin
        read = MastClient.readjson
        value = read(""" {"a": [1, -2.5, 3e2, true, false, null, "x\\n\\"y\\u00e9\\ud83d\\ude00é"],
                        "b": {}, "c": []} """)
        @test isequal(value["a"], [1, -2.5, 300.0, true, false, missing, "x\n\"yé😀é"])
        @test value["a"][1] isa Int && isempty(value["b"]) && isempty(value["c"])
        for text in ("", "{", "[1,]", "{\"a\" 1}", "\"x", "1 2", "nope", "\"\\q\"", "\"\\u12")
            @test_throws ArgumentError read(text)
        end
    end

    @testset "cutouts" begin
        r = replaying(() -> CALLS.cutouts(mast))
        @test propertynames(r) == (:survey, :sector, :access_url, :ra, :dec)
        @test r.sector == [43, 44, 45, 71, 72, 1751] && all(==("tess"), r.survey)
        @test r.access_url[1] ==
              "$TESSCUT?ra=83.633&dec=22.014&y=5&x=5&units=px&sector=43"
        @test r.ra[1] == 83.633 && r.dec[1] == 22.014

        # A size is in pixels, or in degrees, of which a circle makes a square.
        urls(; kw...) = imagelist(mast, CRAB; kw...).access_url
        @test urls(survey = "tess", pixels = (5, 7), sector = 3) ==
              ["$TESSCUT?ra=83.633&dec=22.014&y=7&x=5&units=px&sector=3"]
        @test length(urls(survey = "TESS", pixels = 1, sector = [1, 2, 1])) == 2
        @test urls(survey = "hst", radius = 0.01u"°") ==
              ["https://mast.stsci.edu/hapcut/api/v0.1/astrocut?" *
               "ra=83.633&dec=22.014&y=0.02&x=0.02&units=d"]
        @test urls(survey = "deep", width = 0.1u"°", height = 0.2u"°", field = "a b") ==
              ["$ZCUT?ra=83.633&dec=22.014&y=0.2&x=0.1&units=d&survey=a%20b"]
        @test all(ismissing, imagelist(mast, CRAB; survey = "hst", pixels = 9).sector)

        nothing_ = """{"results": []}"""
        transport = Cutter("https://mast.stsci.edu/tesscut/api/v0.1/sector" => (200, [], nothing_))
        r = cutting(() -> imagelist(mast, CRAB; survey = "tess", pixels = 5), transport)
        @test isempty(r.access_url) && only(transport.asked).url.query == "ra=83.633&dec=22.014"

        for kw in ((;), (; survey = "wise", pixels = 5), (; survey = 3, pixels = 5),
                   (; survey = "tess", pixels = 0), (; survey = "tess", pixels = 1.5),
                   (; survey = "tess", pixels = 5, radius = 1u"°"),
                   (; survey = "tess", pixels = 5, sector = 0),
                   (; survey = "tess", pixels = 5, sector = "1"),
                   (; survey = "hst", pixels = 5, sector = 1),
                   (; survey = "tess", pixels = 5, field = "x"),
                   (; survey = "hst", radius = 46u"°"))
            @test_throws InvalidQuery imagelist(mast, CRAB; kw...)
        end
    end

    @testset "unpacking a zip file" begin
        unpack = MastClient.unpack
        mktempdir() do folder
            path = only(unpack(DEEP, joinpath(folder, "deep")))
            @test basename(path) ==
                  "3dhst_goods-n_189.4920600_62.2061480_20.0pix-x-20.0pix_astrocut.fits"
            @test filesize(path) == 100_800 && String(open(io -> read(io, 6), path)) == "SIMPLE"
            # A file that is there is kept.
            write(path, "mine")
            @test unpack(DEEP, joinpath(folder, "deep")) == [path] && read(path, String) == "mine"

            archive(bytes) = (write(joinpath(folder, "a.zip"), bytes); joinpath(folder, "a.zip"))
            long = rand(UInt8, 200_000)
            paths = unpack(archive(zipped("a.fits" => long, "b.fits" => "")), joinpath(folder, "two"))
            @test basename.(paths) == ["a.fits", "b.fits"] && read(paths[1]) == long
            @test filesize(paths[2]) == 0

            refused = joinpath(folder, "refused")
            for bytes in (zipped("a" => "x"; method = 0x0008), zipped("a" => "x"; checksum = 0x00000001),
                          zipped("a" => "x", "a" => "y"), "not a zip", "",
                          zipped("a" => "x")[1:40])
                @test_throws ArgumentError unpack(archive(bytes), refused)
            end
            for name in ("../a", "a/b", "..", "")
                @test_throws InvalidQuery unpack(archive(zipped(name => "x")), refused)
            end
            @test !isdir(refused) || isempty(readdir(refused))
        end
    end

    @testset "downloading cutouts" begin
        images = imagelist(mast, CRAB; survey = "deep", pixels = 20)
        zip = read(DEEP)
        mktempdir() do folder
            paths = cutting(() -> download(mast, images, folder), Cutter(ZCUT => (200, [], zip)))
            @test filesize(only(paths)) == 100_800 && readdir(folder) == [basename(paths[1])]

            # One cutout can be had as its zip file.
            path = cutting(() -> download(mast, images.access_url[1], joinpath(folder, "c.zip")),
                           Cutter(ZCUT => (200, [], zip)))
            @test read(path) == zip
        end

        # TESSCut sends on to where it has put the zip file.
        staged = "https://stpubdata.s3.amazonaws.com/tess/a.zip"
        transport = Cutter(TESSCUT => (303, ["location" => staged], ""),
                           staged => (200, [], zipped("tess.fits" => "SIMPLE")))
        tess = imagelist(mast, CRAB; survey = "tess", pixels = 5, sector = 43)
        mktempdir() do folder
            paths = cutting(() -> download(mast, tess, folder), transport)
            @test basename.(paths) == ["tess.fits"] && length(transport.asked) == 2
        end

        mktempdir() do folder
            for answer in ((200, [], """{"results": []}"""), (200, [], zipped("a" => "x"; method = 0x0008)),
                           (400, [], """{"detail": "no"}"""))
                @test_throws RemoteServiceError cutting(
                    () -> download(mast, images, folder), Cutter(ZCUT => answer))
            end
            @test isempty(readdir(folder))
        end
    end
end
end
