using Tables: Tables
using URIs: URI

const KINDS = ("api", "conesearch", "data", "datalink", "lookup", "registry", "sesame", "sia", "ssa",
               "tap", "web")

@testset "the list of servers" begin
    rows = servers()
    @test length(rows) > 100
    @test Tables.columnnames(Tables.columns(rows)) == (:service, :kind, :url)
    @test allunique(rows)
    for row in rows
        @test occursin(r"^[a-z0-9]+$", row.service)
        @test row.kind in KINDS
        uri = URI(row.url)
        @test uri.scheme in ("https", "http", "ftp") && !isempty(uri.host)
    end
    # What the list gives for TAP can be made into a service.
    @test all(row -> VO.TAPService(row.url) isa VO.TAPService, servers(kind = "tap"))
end

@testset "parts of the list" begin
    @test all(row -> row.service == "vizier", servers("vizier"))
    @test all(row -> row.kind == "tap", servers(kind = "tap"))
    @test only(servers("gaia"; kind = "tap")).url == "https://gea.esac.esa.int/tap-server/tap"
    @test isempty(servers("gaia"; kind = "sia"))
    @test_throws ArgumentError servers("nowhere")

    # Mirrors are in the order of preference.
    @test [row.url for row in servers("sesame")] == collect(AstroQuery.SESAME)
    @test first(AstroQuery.SESAME) == "https://cds.unistra.fr/cgi-bin/nph-sesame"

    # A caller cannot change the list.
    empty!(servers())
    @test !isempty(servers())
end
