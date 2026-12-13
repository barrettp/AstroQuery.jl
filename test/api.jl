# The verbs, with a service that only repeats what it is asked.

using SkyCoords: ICRSCoords
using Unitful, UnitfulAngles

struct Parrot <: AstroQuery.AbstractService end
AstroQuery.queryobject(::Parrot, name::String; kw...) = (name, values(kw))
AstroQuery.queryregion(::Parrot, region; kw...) = (region, values(kw))

@testset "query" begin
    t = scripted((200, [], FOUND))
    mktempdir() do directory
        withconfig(transport = t, cachedir = directory) do
            @test query(Parrot(), "M 31") == ("M 31", (;))
            @test query(Parrot(), SubString("M 31 etc", 1, 4); limit = 5) == ("M 31", (limit = 5,))
            # A string that looks like coordinates is still a name.
            @test query(Parrot(), "10.0 +20.0")[1] == "10.0 +20.0"
            @test isempty(t.sent)

            center = ICRSCoords(1.0, 0.5)
            cone, kw = query(Parrot(), center; radius = 6u"arcminute", limit = 5)
            @test cone == AstroQuery.Cone(center, 0.1) && kw == (limit = 5,)
            box, _ = query(Parrot(), center; width = 1u"°", height = 2u"°")
            @test box == AstroQuery.Box(center, 1, 2)
            @test isempty(t.sent)

            cone, _ = query(Parrot(), "M 31"; radius = 1u"°")
            @test rad2deg(cone.center.ra) ≈ 10.68470833
            @test length(t.sent) == 1

            @test_throws InvalidQuery query(Parrot(), center)
            @test_throws InvalidQuery query(Parrot(), "M 32"; radius = 5)
            @test length(t.sent) == 1                  # a bad size is found before the name
        end
    end
    for verb in (images, imagelist, listcatalogs, listcolumns)
        @test_throws MethodError verb(Parrot(), "M 31")
    end
end
