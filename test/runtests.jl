using AstroQuery
using Test

@testset "AstroQuery.jl" begin
    include("transport/loopback.jl")

    @testset "transport" begin
        include("transport/downloads.jl")
    end
end
