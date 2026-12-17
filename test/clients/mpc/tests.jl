# Tests of the client of the Minor Planet Center, which replay recorded answers and so need no
# network.

module MpcTests
using Test, Tables
using AstroQuery: DataAPI, readjson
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

body(request) = String(copy(request.body))

# The identification of one body, as the MPC says it, with the bodies it is found for.
found(id; name = "Eros", permid = "433", provisional = "A898 PA", type = "Minor Planet") =
    "\"$id\": {\"citation\": null, \"disambiguation_list\": null, \"found\": 1, " *
    "\"iau_designation\": \"($permid)\", \"name\": \"$name\", \"object_type\": [\"$type\", 0], " *
    "\"permid\": $(permid === nothing ? "null" : "\"$permid\""), " *
    "\"packed_primary_provisional_designation\": \"I98P00A\", " *
    "\"unpacked_primary_provisional_designation\": \"$provisional\"}"
nothing_(id) = "\"$id\": {\"found\": 0, \"name\": null}"
several(id) = "\"$id\": {\"found\": 2, \"name\": null, \"disambiguation_list\": [" *
    "{\"group\": \"Comets\", \"permid\": \"1P\", \"name\": \"Halley\"}, " *
    "{\"group\": \"Minor Planets\", \"permid\": \"2688\", \"name\": \"Halley\"}]}"
identified(entries...) = "{" * join(entries, ", ") * "}"

# A server that identifies, and then answers the program that it is asked next with `answer`.
function after(identity, answer)
    Server() do request
        endswith(string(request.url), "query-identifier") ? identity : answer
    end
end

# A line of the 80-column format, from its parts.
function row(; number = "     ", provisional = "K23F14W", discovery = " ", note = " ",
             technique = "C", date = "2023 02 19.123456", ra = "09 49 14.025",
             dec = "+43 47 08.78", mag = "20.15", band = "R", catalog = "U", ref = "~6CJq",
             code = "I41")
    line = number * provisional * discovery * note * technique * rpad(date, 17) * rpad(ra, 12) *
           rpad(dec, 12) * " "^9 * lpad(mag, 5) * rpad(band, 1) * rpad(catalog, 1) * rpad(ref, 5) * code
    @assert length(line) == 80
    return line
end

observed(lines...) = "[{\"ADES_DF\": null, \"OBS80\": \"" * join(lines, "\\n") * "\\n\"}]"

@testset "Mpc" begin
    mpc = Mpc()

    @testset "settings" begin
        @test sprint(show, mpc) == "Mpc(\"https://data.minorplanetcenter.net/api\")"
        @test Mpc(mirrors = "https://example.org/a").mirrors[1] == "https://example.org/a"
    end

    @testset "bodies" begin
        r = replaying(CALLS.bodies)
        @test Tables.istable(r) && !istruncated(r)
        @test propertynames(r) == (:id, :name, :permid, :designation, :iau, :type, :packed, :citation)
        @test r.id == ["Sedna", "433", "C/1995 O1"] && r.name == ["Sedna", "Eros", "Hale-Bopp"]
        @test isequal(r.permid, ["90377", "433", missing])
        @test r.designation == ["2003 VB12", "A898 PA", "C/1995 O1"]
        @test r.type == ["Minor Planet", "Minor Planet", "Comet"] && r.packed[1] == "K03V12B"
        @test startswith(r.citation[1], "(90377) Sedna = 2003 VB12") && !occursin("<br>", r.citation[1])
        @test ismissing(r.citation[2]) && ismissing(r.citation[3])

        server = Server(identified(found("433"), found("A898 PA")))
        r = replaying(() -> query(mpc, [433, " 433 ", "A898 PA"]); transport = server)
        @test r.id == ["433", "A898 PA"] && !any(ismissing, r.permid)
        req = only(server.asked)
        @test req.method == "GET" && string(req.url) == "https://data.minorplanetcenter.net/api/query-identifier"
        @test body(req) == "{\"ids\": [\"433\", \"A898 PA\"]}"
        @test AstroQuery.header(req.headers, "content-type") == "application/json"
    end

    @testset "orbits" begin
        r = replaying(CALLS.elements)
        @test propertynames(r) == (:name, :value, :sigma, :units, :title)
        @test r.name == ["a", "e", "i", "node", "argperi", "meananomaly", "q", "peritime", "epoch"]
        @test r.value[1] ≈ 2.7655525987075684 && r.sigma[1] ≈ 1.03436e-9 && r.units[1] == "au"
        @test r.value[2] ≈ 0.079692348726086 && r.units[end] == "MJD" && r.value[end] == 61200.0
        @test ismissing(r.sigma[end])

        # An orbit that is not an ellipse has no semi-major axis.
        r = replaying(CALLS.comet)
        @test r.name == ["e", "i", "node", "argperi", "q", "peritime", "epoch"]
        @test r.value[end] > 50000

        r = replaying(CALLS.properties)
        @test propertynames(r) == (:name, :value, :units, :title)
        @test r.name[1:2] == ["H", "G"] && r.units[1] == "mag" && all(!isempty, r.value)
        @test "moid" in r.name && "nobs" in r.name

        server = after(identified(found("Eros")), "[{\"mpc_orb\": []}, 200]")
        err = thrown(() -> elements(mpc, "Eros"); transport = server)
        @test err isa ResolveError && occursin("holds no orbit of \"Eros\"", err.message)
        @test body(server.asked[2]) == "{\"desig\": \"433\"}"
        @test endswith(string(server.asked[2].url), "/get-orb")
        for answer in ("[]", "{}", "[{\"mpc_orb\": 3}]", "not json")
            @test thrown(() -> elements(mpc, "Eros"); transport = after(identified(found("Eros")), answer)) isa
                  RemoteServiceError
        end
    end

    @testset "observations" begin
        r = replaying(CALLS.observations)
        @test propertynames(r) == (:time, :mjd, :ra, :dec, :mag, :band, :catalog, :ref, :obscode,
                                   :discovery, :note, :technique)
        @test length(r.mjd) == 51 && issorted(r.mjd) && all(in(("B", "C")), r.technique)
        @test r.time[1] == "2008-03-28T09:20:49.344" && r.mjd[1] ≈ 54553.38946
        @test r.ra[1] ≈ 219.6575 && r.dec[1] ≈ -12.738083333333332 && r.mag[1] == 21.0
        @test r.obscode[1] == "G96" && r.band[1] == "G" && r.ref[1] == "~6hdi"
        @test DataAPI.colmetadata(r, :ra, "unit") == "deg"

        lines = [row(date = "2023 02 19.5", ra = "00 00 00.000", dec = "-00 30 00.0", mag = "", band = ""),
                 row(provisional = "K23F14W", discovery = "*", note = "H", date = "2023 02 19.25",
                     ra = "12 30.5", dec = "+10 15.5"),
                 row(technique = "s", date = "2023 02 19.250000", ra = "1", dec = "1"),
                 row(technique = "R", date = "2023 02 19.2", ra = "1", dec = "1"),
                 row(technique = "S", date = "2023 02 19.75")]
        server = after(identified(found("2023 FW14"; name = "x", permid = nothing,
                                        provisional = "2023 FW14")), observed(lines...))
        r = replaying(() -> observations(mpc, "2023 FW14"); transport = server)
        @test length(r.mjd) == 3
        @test r.mjd == [59994.25, 59994.5, 59994.75] && r.time[2] == "2023-02-19T12:00:00.000"
        @test r.ra[1] ≈ 15 * (12 + 30.5 / 60) && r.dec[1] ≈ 10 + 15.5 / 60
        @test r.discovery == [true, false, false] && r.note[1] == "H"
        @test r.dec[2] ≈ -0.5 && ismissing(r.mag[2]) && r.band[2] == ""
        @test r.technique == ["C", "C", "S"]
        @test body(server.asked[2]) ==
              "{\"desigs\": [\"2023 FW14\"], \"output_format\": [\"OBS80\"]}"

        for bad in (row(date = "2023 02 30.5"), row(ra = "ab cd ef"), row(dec = "10 15 00.0"),
                    row(date = "xxxx"), "short")
            @test thrown(() -> observations(mpc, "2023 FW14");
                         transport = after(identified(found("2023 FW14")), observed(bad))) isa
                  RemoteServiceError
        end
        @test thrown(() -> observations(mpc, "2023 FW14");
                     transport = after(identified(found("2023 FW14")), "[{\"OBS80\": 4}]")) isa
              RemoteServiceError
    end

    @testset "observatories" begin
        r = replaying(CALLS.observatories)
        @test propertynames(r) == (:code, :name, :longitude, :rhocosphi, :rhosinphi, :type, :first, :last)
        @test r.code == ["566", "608", "F51"] && r.name[3] == "Pan-STARRS 1, Haleakala"
        @test r.longitude[3] == 203.74409 && r.type == fill("optical", 3)
        @test ismissing(r.first[1]) && r.first[3] == "2008-01-01"

        everyone = Server("""{"A00": {"obscode": "A00", "name_utf8": "Zürich", "longitude": null,
            "rhocosphi": null, "rhosinphi": null, "observations_type": "satellite",
            "firstdate": null, "lastdate": null}, "B01": {"obscode": "B01", "name_utf8": "Mauna Kea",
            "longitude": "204.5", "rhocosphi": "0.9", "rhosinphi": "0.3", "observations_type": "optical",
            "firstdate": "2001-01-01", "lastdate": "2020-12-31"}}""")
        r = replaying(() -> observatories(mpc); transport = everyone)
        @test r.code == ["A00", "B01"] && ismissing(r.longitude[1]) && r.longitude[2] == 204.5
        @test r.last[2] == "2020-12-31" && body(only(everyone.asked)) == "{}"
        @test replaying(() -> observatories(mpc; words = "MAUNA kea"); transport = everyone).code == ["B01"]
        @test replaying(() -> observatories(mpc; words = ["a00"]); transport = everyone).code == ["A00"]
        @test isempty(replaying(() -> observatories(mpc; words = "nowhere"); transport = everyone).code)
        @test thrown(() -> observatories(mpc; words = 3); transport = everyone) isa InvalidQuery
        @test thrown(() -> observatories(mpc); transport = Server("[]")) isa RemoteServiceError
    end

    @testset "names" begin
        server = Server(identified(nothing_("nothing at all")))
        err = thrown(() -> query(mpc, "nothing at all"); transport = server)
        @test err isa ResolveError && occursin("knows no body \"nothing at all\"", err.message)
        err = thrown(() -> query(mpc, "Halley"); transport = Server(identified(several("Halley"))))
        @test err isa ResolveError && occursin("1P (Comets), 2688 (Minor Planets)", err.message)
        err = thrown(() -> query(mpc, ["433", "Halley"]);
                     transport = Server(identified(found("433"), several("Halley"))))
        @test err isa ResolveError

        for call in (() -> query(mpc, ""), () -> query(mpc, "   "), () -> query(mpc, String[]),
                     () -> query(mpc, 1.5), () -> query(mpc, "a\nb"), () -> query(mpc, [3.0]),
                     () -> query(mpc, "433"; radius = 1), () -> elements(mpc, ""),
                     () -> observations(mpc, nothing))
            server = Server(identified(found("433")))
            @test thrown(call; transport = server) isa InvalidQuery
            @test isempty(server.asked)
        end
        # Quotes in a name stay in it.
        server = Server(identified(nothing_("a\\\"b\\\\c")))
        @test thrown(() -> query(mpc, "a\"b\\c"); transport = server) isa ResolveError
        @test body(only(server.asked)) == "{\"ids\": [\"a\\\"b\\\\c\"]}"

        # An answer that does not name what was asked.
        for answer in ("{}", "[]", "not json", identified(found("other")))
            @test thrown(() -> query(mpc, "433"); transport = Server(answer)) isa RemoteServiceError
        end
    end

    @testset "refusals" begin
        refused = "{\"error\": \"input_error\", \"message\": \"Malformed input: \\\"obscode\\\"\"}"
        err = thrown(() -> query(mpc, "433"); transport = Server(refused; status = 501))
        @test err isa InvalidQuery && occursin("Malformed input", err.message)
        failed = "{\"error\": \"general_error\", \"message\": \"it failed\"}"
        err = thrown(() -> query(mpc, "433"); transport = Server(failed; status = 500))
        @test err isa RemoteServiceError && err.status == 500 && err.message == "it failed"
        err = thrown(() -> query(mpc, "433"); transport = Server("<html>Internal Server Error</html>"; status = 500))
        @test err isa RemoteServiceError && occursin("answered with an error", err.message)
    end

    @testset "cache" begin
        server = Server("""{"A00": {"obscode": "A00", "name_utf8": "x", "observations_type": "optical"}}""")
        withconfig(transport = server, cachedir = mktempdir(), cache = true, retries = 0) do
            foreach(_ -> observatories(mpc), 1:2)
            @test length(server.asked) == 1
        end
        server = Server(identified(found("433")))
        withconfig(transport = server, cachedir = mktempdir(), cache = true, retries = 0) do
            foreach(_ -> query(mpc, 433), 1:2)
            @test length(server.asked) == 2
        end
    end
end
end # module
