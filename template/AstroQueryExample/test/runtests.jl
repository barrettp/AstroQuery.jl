# Tests need no network. Here a transport answers with a table made on the spot; for a real
# service, record its answers and replay them.

using AstroQuery, AstroQueryExample, SkyCoords, Test, Unitful

# Keeps the requests that it is given, and answers each with the same table.
struct Fake <: AstroQuery.AbstractTransport
    asked::Vector{String}
end

function AstroQuery.send(transport::Fake, request::AstroQuery.Request)
    push!(transport.asked, String(copy(request.body)))
    table = (name = ["a"], ra = [1.5], dec = [-2.0])
    return AstroQuery.Response(request.url, 200, Pair{String,String}[],
                               AstroQuery.VOTable.write(table))
end

@testset "AstroQueryExample" begin
    fake = Fake(String[])
    withconfig(transport = fake, cache = false) do
        service = Example()
        @test query(service, "a'b").name == ["a"]
        @test occursin("name%20%3D%20%27a%27%27b%27", fake.asked[end])     # name = 'a''b'
        @test query(service, ICRSCoords(0.0, 0.0); radius = 1u"°").dec == [-2.0]
        @test occursin("CIRCLE", fake.asked[end])
        @test_throws InvalidQuery query(service, " ")
    end
end
