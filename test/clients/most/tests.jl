# Tests of the MOST client, which replay recorded answers and so need no network.

module MostTests
using Test, Tables
using AstroQuery: DataAPI, MostClient, VO, VOTable
include("calls.jl")

const REPLAY = AstroQuery.ReplayTransport(joinpath(@__DIR__, "fixtures"))

# A server that gives each address the answer set for it, and keeps what it was asked. An
# answer is a text, a function of the request, or a pair of a status and a text.
struct Server <: AstroQuery.AbstractTransport
    answers::Dict{String,Any}
    asked::Vector{AstroQuery.Request}
end

Server(answers...) = Server(Dict{String,Any}(answers...), AstroQuery.Request[])

function AstroQuery.send(transport::Server, request::AstroQuery.Request)
    push!(transport.asked, request)
    answer = get(transport.answers, first(split(string(request.url), '?')), nothing)
    answer === nothing && return AstroQuery.Response(request.url, 404, Pair{String,String}[],
                                                     Vector{UInt8}("not found"))
    answer isa Function && (answer = answer(request))
    status, body = answer isa Pair ? answer : (200, answer)
    return AstroQuery.Response(request.url, status, ["content-length" => string(sizeof(body))],
                               Vector{UInt8}(body))
end

# On Julia 1.10 the settings are lost under `@test_logs`, so it goes around this.
replaying(f; transport = REPLAY) = withconfig(f; transport, cache = false)

# What a call throws, to read its message.
function thrown(call; transport = REPLAY)
    try
        replaying(call; transport)
    catch err
        return err
    end
    return nothing
end

const SERVICE = "https://irsa.ipac.caltech.edu/cgi-bin/MOST/nph-most"

# What a request asked, as a dictionary.
function askedof(request)
    pairs = split(String(split(string(request.url), '?'; limit = 2)[2]), '&')
    return Dict(String(first(split(p, '='))) => AstroQuery.URIs.unescapeuri(
        replace(String(last(split(p, '='; limit = 2))), '+' => ' ')) for p in pairs)
end

# An answer of two tables, the images that matched and the path of the body.
const BOTH = """<?xml version="1.0"?>
<VOTABLE version="1.3" xmlns="http://www.ivoa.net/xml/VOTable/v1.3"><RESOURCE name="MOST Output Tables">
<TABLE name="imgframes_matched_final_table.tbl"><FIELD name="ra_obj" datatype="double"/><FIELD name="id" datatype="char" arraysize="*"/>
<DATA><TABLEDATA><TR><TD>1.5</TD><TD>a</TD></TR></TABLEDATA></DATA></TABLE>
<TABLE name="orbital_path.tbl"><FIELD name="JD" datatype="double"/><FIELD name="RA_obs" datatype="double"/>
<DATA><TABLEDATA><TR><TD>2456778.5</TD><TD>321.4</TD></TR></TABLEDATA></DATA></TABLE>
</RESOURCE></VOTABLE>"""

fake(answer = BOTH; kw...) = Server(SERVICE => answer; kw...)

# The parameters that were sent for a call to the service above.
function sentby(call; transport = fake())
    replaying(call; transport)
    return askedof(last(transport.asked))
end

@testset "MOST" begin
    most = Most()

    @testset "settings" begin
        @test sprint(show, most) == "Most(\"$SERVICE\")"
        @test Most(mirrors = "https://example.org/most").mirrors[1] == "https://example.org/most"
    end

    @testset "catalogs" begin
        r = catalogs(most)
        @test propertynames(r) == (:catalog, :title, :first, :last) && Tables.istable(r)
        @test length(r.catalog) == 22 && allunique(r.catalog)
        @test "wise_merge" in r.catalog && "2mass" in r.catalog && "wise_neowiser_yr11" in r.catalog
        @test r.last[findfirst(==("ztf"), r.catalog)] == "present"
        @test r.first[findfirst(==("wise_neowiser_yr3"), r.catalog)] == "2015-12-13"
        @test r.last[findfirst(==("wise_neowiser_yr3"), r.catalog)] == "2016-12-14"
        @test r.last[findfirst(==("wise_neowiser_yr11"), r.catalog)] == "2024-08-02"
    end

    @testset "images that matched" begin
        r = replaying(() -> CALLS.matched(most))
        @test length(r.ra_obj) == 26 && !istruncated(r) && Tables.istable(r)
        @test length(propertynames(r)) == 32 && :scan_id in propertynames(r)
        @test eltype(r.ra_obj) == Float64 && eltype(r.band) == Int32
        @test all(<(1), r.dist_ctr) && all(in(1:4), r.band) && all(==(1), r.match)
        @test startswith(r.date_obs[1], "2014-05-")
        @test allunique(r.id)
    end

    @testset "no image" begin
        r = replaying(() -> CALLS.none(most))
        @test isempty(r.ra_obj) && length(propertynames(r)) == 32 && !istruncated(r)
    end

    @testset "another dataset" begin
        r = replaying(() -> CALLS.twomass(most))
        @test length(r.ra_obj) == 6 && :fname in propertynames(r) && !(:band in propertynames(r))
        @test isapprox(r.ra_obj[1], 154.445162; atol = 1e-6) && all(<(1), r.dist_ctr)
    end

    @testset "the path of a body" begin
        r = replaying(() -> CALLS.path(most))
        @test propertynames(r)[1:4] == (:JD, :Date, :RA_obs, :Dec_obs) && length(r.JD) == 5
        @test isapprox(r.JD[1], 2456778.5) && isapprox(diff(r.JD), fill(0.5, 4))
        @test isapprox(r.RA_obs[1], 321.39921872; atol = 1e-8)
        @test r.Date[1] == "2014-MAY-01 00:00:00.000"
    end

    @testset "what the service rejects" begin
        err = thrown(() -> CALLS.ambiguous(most))
        @test err isa ResolveError && occursin("Multiple matches", err.message) &&
              occursin("NAIF ID", err.message) && !occursin("Workspace", err.message)
        err = thrown(() -> CALLS.nobody(most))
        @test err isa ResolveError && occursin("Nosuchbodyxyz", err.message) &&
              !occursin("workspace", lowercase(err.message))
        err = thrown(() -> CALLS.nodataset(most))
        @test err isa InvalidQuery && occursin("nosuch", err.message) && !occursin("<", err.message)
        err = thrown(() -> CALLS.reversed(most))
        @test err isa InvalidQuery && occursin("start time must be less than end time", err.message)
    end

    @testset "the requests" begin
        p = sentby(() -> query(most, " Victoria "; catalog = "WISE_merge", start = Date(2014, 5, 1),
                               stop = DateTime(2014, 5, 30, 13, 5, 9)))
        @test p == Dict("catalog" => "wise_merge", "input_type" => "name_input",
                        "obj_name" => "Victoria", "output_mode" => "VOTable",
                        "obs_begin" => "2014 05 01 00:00:00", "obs_end" => "2014 05 30 13:05:09")
        p = sentby(() -> query(most, 324; catalog = :ztf))
        @test p["obj_name"] == "324" && p["catalog"] == "ztf" && !haskey(p, "obs_begin") &&
              !haskey(p, "obs_end") && !haskey(p, "ephem_step")

        # Julian dates and texts are times too, and a step is days, whatever it is said in.
        p = sentby(() -> query(most, "Victoria"; catalog = "ptf", start = 2456778.5,
                               stop = "2014-05-03 06:00", step = 6u"hr"))
        @test p["obs_begin"] == "2014 05 01 00:00:00" && p["obs_end"] == "2014 05 03 06:00:00" &&
              p["ephem_step"] == "0.25"
        p = sentby(() -> query(most, "Victoria"; catalog = "ptf", stop = "2014-05-03", step = Day(2)))
        @test p["obs_end"] == "2014 05 03 00:00:00" && p["ephem_step"] == "2.0"
        p = sentby(() -> query(most, "Victoria"; catalog = "ptf", step = Minute(90)))
        @test p["ephem_step"] == "0.0625"
        p = sentby(() -> ephemeris(most, "Victoria"; catalog = "ptf", step = 0.5))
        @test p["ephem_step"] == "0.5" && p["output_mode"] == "VOTable"

        # The names that MOST reads, with their colons, go as they are.
        p = sentby(() -> query(most, "899:NID"; catalog = "2mass"))
        @test p["obj_name"] == "899:NID"
        p = sentby(() -> query(most, "C/2010 N1"; catalog = "2mass"))
        @test p["obj_name"] == "C/2010 N1"
    end

    @testset "the tables of an answer" begin
        r = replaying(() -> query(most, "x"; catalog = "ptf"); transport = fake())
        @test propertynames(r) == (:ra_obj, :id) && r.ra_obj == [1.5]
        r = replaying(() -> ephemeris(most, "x"; catalog = "ptf"); transport = fake())
        @test propertynames(r) == (:JD, :RA_obs) && r.JD == [2456778.5]
        # The order of the tables does not matter.
        swapped = replace(BOTH, r"(<TABLE name=\"imgframes.*?</TABLE>)(\n<TABLE name=\"orbital.*?</TABLE>)"s =>
                                s"\2\n\1")
        @test swapped != BOTH
        r = replaying(() -> query(most, "x"; catalog = "ptf"); transport = fake(swapped))
        @test propertynames(r) == (:ra_obj, :id)
    end

    @testset "answers that cannot be used" begin
        err = thrown(() -> query(most, "x"; catalog = "ptf"); transport = fake(500 => "broken"))
        @test err isa AstroQuery.RemoteServiceError && err.status == 500
        err = thrown(() -> query(most, "x"; catalog = "ptf"); transport = fake("SPICE(BADTIMESTRING) --"))
        @test err isa Union{AstroQuery.TableParseError,AstroQuery.RemoteServiceError}
        one = replace(BOTH, r"<TABLE name=\"orbital.*?</TABLE>"s => "")
        err = thrown(() -> query(most, "x"; catalog = "ptf"); transport = fake(one))
        @test err isa AstroQuery.TableParseError && occursin("two tables", err.message)
        nopath = replace(BOTH, "\"JD\"" => "\"jd\"")
        err = thrown(() -> query(most, "x"; catalog = "ptf"); transport = fake(nopath))
        @test err isa AstroQuery.TableParseError && occursin("path", err.message)
        said = """<VOTABLE version="1.3"><RESOURCE type="results"><INFO name="QUERY_STATUS" value="ERROR">*** start_most: error: nothing here</INFO></RESOURCE></VOTABLE>"""
        err = thrown(() -> query(most, "x"; catalog = "ptf"); transport = fake(said))
        @test err isa InvalidQuery && err.message == "nothing here"
        err = thrown(() -> query(most, "x"; catalog = "ptf");
                     transport = fake(400 => "<html><body><h1>Bad Request</h1><p>MOST: Bad Request - what</p></body></html>"))
        @test err isa InvalidQuery && err.message == "what"
    end

    @testset "more than one mirror" begin
        m = Most(mirrors = ["https://one.example.org/most", "https://two.example.org/most"])
        transport = Server("https://two.example.org/most" => BOTH)
        r = replaying(() -> query(m, "x"; catalog = "ptf"); transport)
        @test r.id == ["a"] && length(transport.asked) >= 2
    end

    @testset "wrong queries" begin
        offline(call) = @test_throws InvalidQuery replaying(call; transport = fake())
        offline(() -> query(most, "Victoria"))                                  # no dataset
        offline(() -> query(most, "Victoria"; catalog = ""))
        offline(() -> query(most, "Victoria"; catalog = "wise merge"))
        offline(() -> query(most, "Victoria"; catalog = "ptf&x=1"))
        offline(() -> query(most, "Victoria"; catalog = 5))
        offline(() -> query(most, ""; catalog = "ptf"))
        offline(() -> query(most, "  "; catalog = "ptf"))
        offline(() -> query(most, "a\nb"; catalog = "ptf"))
        offline(() -> query(most, 0; catalog = "ptf"))
        offline(() -> query(most, -3; catalog = "ptf"))
        offline(() -> query(most, "x"^101; catalog = "ptf"))
        offline(() -> query(most, "Victoria"; catalog = "ptf", step = 0))
        offline(() -> query(most, "Victoria"; catalog = "ptf", step = -1))
        offline(() -> query(most, "Victoria"; catalog = "ptf", step = NaN))
        offline(() -> query(most, "Victoria"; catalog = "ptf", step = Day(0)))
        offline(() -> query(most, "Victoria"; catalog = "ptf", step = 1u"m"))
        offline(() -> query(most, "Victoria"; catalog = "ptf", step = "1"))
        offline(() -> query(most, "Victoria"; catalog = "ptf", start = "May 1"))
        offline(() -> query(most, "Victoria"; catalog = "ptf", start = 5))
        offline(() -> query(most, "Victoria"; catalog = "ptf", stop = NaN))
        offline(() -> query(most, "Victoria"; catalog = "ptf", stop = :now))
        offline(() -> ephemeris(most, "Victoria"))
    end
end

end
