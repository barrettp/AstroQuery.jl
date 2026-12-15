# Tests of the Gaia client, which replay recorded answers and so need no network.

module GaiaTests
using Test, Tables
using AstroQuery: DataAPI, GaiaClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, or else the address without its
# query, and keeps what it was asked. An answer is a text, or a function of the request.
struct Archive <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Archive(answers...) = Archive(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Archive, request::AstroQuery.Request)
    push!(transport.asked, request)
    url = string(request.url)
    answer = get(transport.answers, url, get(transport.answers, first(split(url, '?')), nothing))
    answer === nothing && return AstroQuery.Response(request.url, 404, Pair{String,String}[],
                                                     Vector{UInt8}("not found"))
    body = answer isa Function ? answer(request) : answer
    return AstroQuery.Response(request.url, 200, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
end

# The text that a request carried.
sent(request) = request.body === nothing ? "" : String(copy(request.body))

# On Julia 1.10 the settings are lost under `@test_logs`, so it goes around this.
replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false)

# What a call throws, to read its message.
function thrown(call)
    try
        replaying(call)
    catch err
        return err
    end
    return nothing
end

# The query that the archive was sent, and the first request, for a call that it cannot
# answer.
function asked(call)
    transport = Archive()
    try
        replaying(call; transport)
    catch err
        err isa AstroQuery.RemoteServiceError || rethrow()
    end
    request = first(transport.asked)
    query = match(r"(?:^|&)QUERY=([^&]*)", sent(request))
    return AstroQuery.URIs.unescapeuri(replace(query[1], '+' => ' ')), request
end

adql(call) = first(asked(call))

# The answer of the DataLink service for sources: five kinds of data for each.
const KINDS = ("EPOCH_PHOTOMETRY", "RVS", "XP_SAMPLED", "XP_CONTINUOUS", "MCMC_MSC")

function links(request)
    ids = split(match(r"ID=([^&]*)", AstroQuery.URIs.unescapeuri(
        replace(string(request.url), '+' => ' ') * "&" * sent(request)))[1], ",")
    rows = join(("""<TR><TD>$id</TD><TD>SOURCE_ID</TD>
        <TD><![CDATA[https://gea.esac.esa.int/data-server/data?ID=$(replace(id, ' ' => '+'))&RETRIEVAL_TYPE=$kind&LINKING_PARAMETER=SOURCE_ID]]></TD>
        <TD></TD><TD></TD><TD>#this</TD><TD>$kind of $id</TD><TD>application/x-votable+xml</TD><TD></TD></TR>"""
                  for id in ids for kind in KINDS), "\n")
    return """<?xml version="1.0"?>
        <VOTABLE version="1.4" xmlns="http://www.ivoa.net/xml/VOTable/v1.4"><RESOURCE type="results">
        <INFO name="QUERY_STATUS" value="OK"/>
        <TABLE>
        <FIELD name="ID" datatype="char" arraysize="*"/>
        <FIELD name="linking_parameter" datatype="char" arraysize="*"/>
        <FIELD name="access_url" datatype="char" arraysize="*"/>
        <FIELD name="service_def" datatype="char" arraysize="*"/>
        <FIELD name="error_message" datatype="char" arraysize="*"/>
        <FIELD name="semantics" datatype="char" arraysize="*"/>
        <FIELD name="description" datatype="char" arraysize="*"/>
        <FIELD name="content_type" datatype="char" arraysize="*"/>
        <FIELD name="content_length" datatype="long" unit="byte"/>
        <DATA><TABLEDATA>
        $rows
        </TABLEDATA></DATA></TABLE></RESOURCE></VOTABLE>"""
end

const DATA = "https://gea.esac.esa.int/data-server/data"
address(id, kind, release = 3) =
    "$DATA?ID=Gaia+DR$release+$id&RETRIEVAL_TYPE=$kind&LINKING_PARAMETER=SOURCE_ID"

@testset "Gaia" begin
    gaia = Gaia()

    @testset "settings" begin
        @test gaia.release == 4
        @test sprint(show, gaia) == "Gaia(release = 4, \"https://gea.esac.esa.int/tap-server/tap\")"
        @test Gaia(release = 3).release == 3
        @test_throws ArgumentError Gaia(release = 0)
        @test VO.TAPService(gaia).url == "https://gea.esac.esa.int/tap-server/tap"
        @test Gaia(mirrors = "https://example.org/tap").mirrors[1] == "https://example.org/tap"
    end

    @testset "tables" begin
        replaying() do
            found = CALLS.catalogs(gaia)
            @test found.catalog == ["gaiadr4.ap_rvs_epoch", "gaiadr4.vari_rrlyrae"]
            @test all(!ismissing, found.title)

            listed = CALLS.columns(gaia)
            @test length(listed.column) == 116 && all(==("gaiadr4.vari_rrlyrae"), listed.table)
            @test "source_id" in listed.column
            @test propertynames(listed) == (:table, :column, :unit, :ucd, :datatype, :description)
        end
        for call in (:nocatalog, :nocolumn, :notable)
            @test thrown(() -> CALLS[call](gaia)) isa InvalidQuery
        end
        @test occursin("nosuch", thrown(() -> CALLS.nocatalog(gaia)).message)
        @test occursin("nosuch", thrown(() -> CALLS.nocolumn(gaia)).message)
    end

    @testset "sources" begin
        replaying() do
            r = CALLS.cone(gaia)
            @test length(r.source_id) == 12 && !istruncated(r)
            @test propertynames(r) == (:dist, :source_id, :ra, :dec, :parallax)
            @test issorted(r.dist) && all(<(0.01), r.dist)
            @test Tables.istable(r)

            r = CALLS.box(gaia)
            @test length(r.ra) == 36 && issorted(r.dist)
            @test all(d -> abs(d - 132.84) < 0.04, r.ra) && all(<(0.027), r.dist)

            r = CALLS.filtered(gaia)
            @test length(r.source_id) == 48
            @test all(<(14), r.phot_g_mean_mag) && all(p -> 1.0 <= p <= 1.4, r.parallax)

            r = CALLS.third(gaia)
            @test !isempty(r.ra) && all(<(0.01), r.dist)

            r = CALLS.source(gaia)
            @test r.source_id == [VARIABLE] && r.designation == ["Gaia DR4 $VARIABLE"]

            r = CALLS.job(gaia)
            @test length(r.source_id) == 3 && !istruncated(r)
        end

        for call in (:every, :name)
            r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
                CALLS[call](gaia)
            end
            @test istruncated(r) && issorted(r.dist)
            @test call == :every ? length(r.source_id) == 2 && length(propertynames(r)) > 100 :
                  length(r.source_id) == 3
        end

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.flagged(gaia)
        end
        @test r.has_systemic_rv == [true, true]

        r = @test_logs (:warn, r"cut the result short") match_mode = :any replaying() do
            CALLS.table(gaia)
        end
        @test propertynames(r) == (:source_id,) && length(r.source_id) == 3
    end

    @testset "what the archive is asked" begin
        every(; kw...) = adql(() -> query(gaia; kw...))
        @test every() == "SELECT * FROM gaiadr4.gaia_source"
        @test every(catalog = "gaiadr3.gaia_source") == "SELECT * FROM gaiadr3.gaia_source"
        @test every(catalog = "Vari_RRLyrae") == "SELECT * FROM gaiadr4.vari_rrlyrae"
        @test adql(() -> query(Gaia(release = 3); catalog = "vari_cepheid")) ==
              "SELECT * FROM gaiadr3.vari_cepheid"
        @test every(columns = ["Parallax", :ra]) == "SELECT source_id, parallax, ra FROM gaiadr4.gaia_source"
        @test every(catalog = "vari_rrlyrae", columns = "source_id") ==
              "SELECT source_id FROM gaiadr4.vari_rrlyrae"
        @test every(filters = ("Parallax" => >=(5), "source_id" => [1, 2])) ==
              "SELECT * FROM gaiadr4.gaia_source WHERE parallax >= 5 AND source_id IN (1, 2)"
        @test every(filters = (phot_g_mean_mag = (10, 12.5), name = "a'b")) ==
              "SELECT * FROM gaiadr4.gaia_source WHERE phot_g_mean_mag BETWEEN 10 AND 12.5 AND name = 'a''b'"
        @test every(filters = ["has_rvs" => true, "has_xp" => false]) ==
              "SELECT * FROM gaiadr4.gaia_source WHERE has_rvs = 'True' AND has_xp = 'False'"

        around = adql(() -> query(gaia, CLUSTER; radius = 0.01u"°", columns = "ra"))
        @test startswith(around, "SELECT DISTANCE(POINT('ICRS', ra, dec), POINT('ICRS', 132.84")
        @test occursin("AS dist, source_id, ra FROM gaiadr4.gaia_source WHERE 1 = CONTAINS(" *
                       "POINT('ICRS', ra, dec), CIRCLE('ICRS', 132.84", around)
        @test endswith(around, ", 0.01)) ORDER BY dist")
        @test !occursin("POLYGON", around)

        # A rectangle is asked for as the circle around it too, as the archive finds those fast.
        inside = adql(() -> query(gaia, CLUSTER; width = 0.05u"°", height = 0.02u"°", columns = "ra"))
        @test occursin(r"CIRCLE\('ICRS', 132\.84\d*, 11\.81\d*, 0\.0269\d*\)\) AND 1 = CONTAINS\(POINT\('ICRS', ra, dec\), POLYGON\(", inside)
        @test endswith(inside, "ORDER BY dist")

        also = adql(() -> query(gaia, CLUSTER; radius = 0.01u"°", columns = "ra",
                                filters = "parallax" => >(1)))
        @test occursin(") AND parallax > 1 ORDER BY dist", also)

        # Searching a table of sources, the archive is asked at the service of the release.
        _, request = asked(() -> query(gaia; maxrec = 7))
        @test string(request.url) == "https://gea.esac.esa.int/tap-server/tap/sync"
        @test occursin("MAXREC=7", sent(request))
    end

    @testset "more rows than are waited for" begin
        _, request = asked(() -> query(gaia; columns = "ra", maxrec = 50_000))
        @test endswith(string(request.url), "/sync")
        _, request = asked(() -> query(gaia; columns = "ra", maxrec = 50_001))
        @test endswith(string(request.url), "/async")
        @test occursin("MAXREC=50001", sent(request))
        _, request = asked(() -> submit(gaia, "SELECT TOP 5 ra FROM gaiadr4.gaia_source"))
        @test endswith(string(request.url), "/async")
    end

    @testset "wrong queries" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = Archive())
        offline(() -> query(gaia; catalog = "gaia source"))
        offline(() -> query(gaia; catalog = "a.b.c"))
        offline(() -> query(gaia; catalog = "x; DROP TABLE y"))
        offline(() -> query(gaia; catalog = 3))
        offline(() -> columns(gaia, "a b"))
        offline(() -> query(gaia; columns = "ra FROM x"))
        offline(() -> query(gaia; columns = String[]))
        offline(() -> query(gaia; filters = "1=1 OR ra" => 1))
        offline(() -> query(gaia; filters = "ra" => Inf))
        offline(() -> query(gaia; filters = "source_id" => Int[]))
        offline(() -> query(gaia, ""))
        offline(() -> query(gaia, CLUSTER))
        offline(() -> query(gaia; maxrec = -1))
        offline(() -> products(gaia, Int[]))
        offline(() -> products(gaia, "Gaia DR3 1; DROP"))
        offline(() -> products(gaia, 1.5))
        offline(() -> products(gaia, (a = 1,)))
    end

    @testset "data products" begin
        replaying() do
            data = CALLS.products(gaia)
            @test propertynames(data) == (:ID, :type, :access_url, :description, :content_type)
            @test Set(data.ID) == Set(["Gaia DR4 $VARIABLE", "Gaia DR4 $STAR"])
            @test "EPOCH_PHOTOMETRY" in data.type
            @test all(u -> startswith(u, "$DATA?ID=Gaia+DR4+"), data.access_url)
            @test all(t -> occursin("RETRIEVAL_TYPE=$t&", data.access_url[findfirst(==(t), data.type)]),
                      unique(data.type))
            @test all(==("application/x-votable+xml"), data.content_type)
        end

        # What is asked for: a number is of the release, a designation of its own.
        function listed(sources; gaia = gaia)
            transport = Archive("https://gea.esac.esa.int/data-server/datalink/links" => links)
            data = withconfig(() -> products(gaia, sources); transport, cache = false)
            return data, transport.asked
        end
        data, requests = listed(66714384142368256)
        @test length(data.type) == length(KINDS) && Tuple(data.type) == KINDS
        @test data.ID == fill("Gaia DR4 66714384142368256", length(KINDS))
        @test occursin("ID=Gaia%20DR4%2066714384142368256", string(only(requests).url))
        data, _ = listed(["Gaia DR3 5", "7"]; gaia = Gaia(release = 3))
        @test unique(data.ID) == ["Gaia DR3 5", "Gaia DR3 7"]
        @test data.access_url[1] == address(5, "EPOCH_PHOTOMETRY")

        # A result gives its designations, or else its numbers.
        found = replaying(() -> CALLS.source(gaia))
        @test unique(listed(found)[1].ID) == ["Gaia DR4 $VARIABLE"]
        number = replaying(() -> CALLS.cone(Gaia(release = 4)))
        @test length(unique(listed(number; gaia = Gaia(release = 3))[1].ID)) == 12
        @test_throws InvalidQuery listed(replaying(() -> CALLS.columns(gaia)))   # no sources

        # Many sources are asked for in turn.
        data, requests = listed(1:120)
        @test length(requests) == 3
        @test length(unique(data.ID)) == 120 && length(data.type) == 120 * length(KINDS)
        @test all(r -> count(',', AstroQuery.URIs.unescapeuri(string(r.url))) < 50, requests)

        # A source that has no data is left out.
        none = Archive("https://gea.esac.esa.int/data-server/datalink/links" =>
            r -> replace(links(r), r"<TR>.*</TR>"s => ""))
        data = withconfig(() -> products(gaia, 1); transport = none, cache = false)
        @test isempty(data.access_url)
    end

    @testset "files" begin
        files = Dict(address(1, "RVS") => "<VOTABLE>rvs</VOTABLE>",
                     address(1, "XP_SAMPLED") => "<VOTABLE>xp</VOTABLE>",
                     address(2, "RVS") => "<VOTABLE>other</VOTABLE>",
                     address(3, "RVS") => "",
                     address(4, "RVS") => "<html><head><title>Service error</title></head></html>",
                     address(1, "RVS") * "&FORMAT=csv" => "a,b\n1,2\n",
                     address(1, "RVS") * "&FORMAT=fits" => "FITS")
        archive = Archive(files)
        fetching(f) = withconfig(f; transport = archive, cache = false, retries = 0)

        mktempdir() do top
            path = fetching(() -> download(gaia, address(1, "RVS"), joinpath(top, "rvs.xml")))
            @test path == joinpath(top, "rvs.xml") && read(path, String) == "<VOTABLE>rvs</VOTABLE>"
            # The request has a longer patience than most.
            @test only(archive.asked).timeout >= 600

            paths = fetching(() -> download(gaia, [address(1, "RVS"), address(1, "XP_SAMPLED"),
                                                   address(2, "RVS"), address(1, "RVS")],
                                            joinpath(top, "data")))
            @test basename.(paths) == ["RVS-DR3-1.xml", "XP_SAMPLED-DR3-1.xml", "RVS-DR3-2.xml"]
            @test read(paths[2], String) == "<VOTABLE>xp</VOTABLE>"

            # Data are asked for in another format, and named for it.
            paths = fetching(() -> download(gaia, [address(1, "RVS")], joinpath(top, "csv");
                                            format = "csv"))
            @test basename.(paths) == ["RVS-DR3-1.csv"] && read(only(paths), String) == "a,b\n1,2\n"
            @test endswith(string(last(archive.asked).url), "&FORMAT=csv")
            one = fetching(() -> download(gaia, address(1, "RVS"), joinpath(top, "one.fits");
                                          format = "fits"))
            @test read(one, String) == "FITS"

            # The archive sends nothing for a source that has no data of the kind.
            @test_throws EmptyResponse fetching(
                () -> download(gaia, address(3, "RVS"), joinpath(top, "empty.xml")))
            @test !ispath(joinpath(top, "empty.xml"))
            # A page of the service in place of data is not saved.
            @test_throws RemoteServiceError fetching(
                () -> download(gaia, address(4, "RVS"), joinpath(top, "page.xml")))
            @test !ispath(joinpath(top, "page.xml"))

            # What is not Gaia's data to save, or cannot be saved under one name.
            before = length(archive.asked)
            for urls in (["file:///etc/hosts"], ["ftp://gea.esac.esa.int/data"],
                         ["$DATA?ID=Gaia+DR3+..%2F..&RETRIEVAL_TYPE=RVS"],
                         ["$DATA?ID=Gaia+DR3+1&RETRIEVAL_TYPE=A%2FB"])
                @test_throws InvalidQuery fetching(
                    () -> download(gaia, urls, joinpath(top, "three")))
            end
            @test_throws InvalidQuery fetching(() -> download(gaia, [address(1, "RVS")],
                joinpath(top, "three"); format = "pdf"))
            @test_throws InvalidQuery fetching(() -> download(gaia, address(1, "RVS"),
                joinpath(top, "three.xml"); format = "pdf"))
            @test length(archive.asked) == before && !ispath(joinpath(top, "three"))

            # A whole result of `products` is downloaded.
            transport = Archive("https://gea.esac.esa.int/data-server/datalink/links" => links)
            data = withconfig(() -> products(Gaia(release = 3), [1, 2]); transport, cache = false)
            for kind in KINDS, id in (1, 2)
                archive.answers[address(id, kind)] = "$kind $id"
            end
            paths = fetching(() -> download(gaia, data, joinpath(top, "all")))
            @test length(paths) == 2 * length(KINDS) && all(isfile, paths)
            @test read(joinpath(top, "all", "XP_SAMPLED-DR3-2.xml"), String) == "XP_SAMPLED 2"
        end
        @test_throws InvalidQuery download(gaia, replaying(() -> CALLS.source(gaia)), "unused")
    end
end
end
