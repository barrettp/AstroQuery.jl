# Quoting and positions in ADQL.

using AstroQuery: VO, Cone, Box
using SkyCoords: ICRSCoords, GalCoords, cartesian, separation

@testset "quoting" begin
    @test VO.literal("M 31") == "'M 31'"
    @test VO.literal("Barnard's Star") == "'Barnard''s Star'"
    @test VO.literal("' OR 1=1 --") == "''' OR 1=1 --'"
    @test VO.literal(3) == "3" && VO.literal(-2.5) == "-2.5" && VO.literal(1.0f-7) != ""
    @test VO.literal(missing) == VO.literal(nothing) == "NULL"
    for bad in (true, NaN, Inf, "a\0b")
        @test_throws InvalidQuery VO.literal(bad)
    end

    @test VO.identifier("ra") == "\"ra\""
    @test VO.identifier("I/355/gaiadr3") == "\"I/355/gaiadr3\""
    @test VO.identifier("public", "odd\"name") == "\"public\".\"odd\"\"name\""
    for bad in (("",), ("a\nb",), ("a", ""))
        @test_throws InvalidQuery VO.identifier(bad...)
    end
    @test_throws InvalidQuery VO.identifier()
end

@testset "positions" begin
    center = ICRSCoords(deg2rad(10.0), deg2rad(20.0))
    cone = Cone(center, 0.5)
    @test VO.within(cone) ==
        "1 = CONTAINS(POINT('ICRS', ra, dec), CIRCLE('ICRS', 10.0, 20.0, 0.5))"
    @test VO.within(cone; ra = "raj2000", dec = "dej2000", system = nothing) ==
        "1 = CONTAINS(POINT(raj2000, dej2000), CIRCLE(10.0, 20.0, 0.5))"
    old = VO.TAPService("https://example.org/tap"; system = "J2000")
    @test occursin("POINT('J2000', ra, dec)", VO.within(old, cone))
    @test occursin("CIRCLE(10.0,", VO.within(VO.TAPService("https://example.org/tap"; system = nothing), cone))

    corners = [ICRSCoords(0.1, 0.1), ICRSCoords(0.2, 0.1), GalCoords(0.0, 0.0)]
    text = VO.within(corners)
    @test startswith(text, "1 = CONTAINS(POINT('ICRS', ra, dec), POLYGON('ICRS', ")
    @test count(',', split(text, "POLYGON(")[2]) == 6      # the system and three corners
    @test_throws InvalidQuery VO.within(corners[1:2])

    # The middle of each side of a box is half its size from the center, anywhere in the sky.
    for place in (center, ICRSCoords(0.0, deg2rad(89.0)), ICRSCoords(3.0, -1.0))
        a, b, c, d = VO.boxcorners(Box(place, 4, 2))
        middle(p, q) = begin
            v = cartesian(p).vec + cartesian(q).vec
            ICRSCoords(atan(v[2], v[1]), atan(v[3], hypot(v[1], v[2])))
        end
        away(p, q) = rad2deg(separation(place, middle(p, q)))
        @test away(b, c) ≈ 2 && away(d, a) ≈ 2       # west and east
        @test away(a, b) ≈ 1 && away(c, d) ≈ 1       # south and north
    end
    @test startswith(VO.within(Box(center, 1, 1)), "1 = CONTAINS(POINT('ICRS', ra, dec), POLYGON(")
    @test_throws InvalidQuery VO.within(Box(center, 180, 1))

    # The shape alone, for conditions that are not of a point in it.
    @test VO.shape(cone) == "CIRCLE('ICRS', 10.0, 20.0, 0.5)"
    @test VO.shape(cone; system = nothing) == "CIRCLE(10.0, 20.0, 0.5)"
    @test startswith(VO.shape(Box(center, 1, 1)), "POLYGON('ICRS', ")
    @test startswith(VO.shape(corners), "POLYGON('ICRS', ")
    @test VO.within(cone) == "1 = CONTAINS(POINT('ICRS', ra, dec), $(VO.shape(cone)))"
    @test_throws InvalidQuery VO.shape(corners[1:2])

    # A closed polygon repeats its first corner.
    open, closed = VO.shape(corners), VO.shape(corners; closed = true)
    @test count(',', closed) == count(',', open) + 2
    first = match(r"POLYGON\('ICRS', ([^,]+, [^,]+),", open)
    @test endswith(closed, first[1] * ")")
    @test_throws InvalidQuery VO.shape(Box(center, 180, 1))
end
