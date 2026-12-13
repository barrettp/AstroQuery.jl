# Several tables with names.

@testset "TableList" begin
    tables = TableList("b" => [1, 2], "a" => [3])
    @test tables isa AbstractDict{String,Vector{Int}}
    @test length(tables) == 2 && collect(keys(tables)) == ["b", "a"]     # in the order given
    @test collect(values(tables)) == [[1, 2], [3]]
    @test tables["a"] == tables[2] == [3]
    @test haskey(tables, "b") && !haskey(tables, "c")
    @test get(tables, "c", 0) == 0
    @test_throws KeyError tables["c"]
    @test_throws BoundsError tables[3]
    @test [name for (name, table) in tables] == ["b", "a"]
    @test repr(tables) == "TableList(\"b\", \"a\")"
    @test repr("text/plain", tables) == "TableList of 2 tables\n 1: b\n 2: a"

    @test TableList(["x" => 1]) == TableList("x" => 1)
    @test isempty(TableList()) && repr("text/plain", TableList()) == "TableList of 0 tables"
    @test_throws ArgumentError TableList("x" => 1, "x" => 2)
end
