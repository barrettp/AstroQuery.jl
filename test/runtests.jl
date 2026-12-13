using AstroQuery
using Test

@testset "AstroQuery.jl" begin
    include("transport/loopback.jl")
    include("transport/helpers.jl")

    @testset "transport" begin
        include("transport/downloads.jl")
        include("transport/request.jl")
        include("transport/redirect.jl")
        include("transport/perform.jl")
        include("transport/replay.jl")
    end
end
