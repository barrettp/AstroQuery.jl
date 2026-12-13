# Coordinates written as text, and sizes on the sky.

using SkyCoords: ICRSCoords, GalCoords
using Unitful, UnitfulAngles

@testset "parsecoords" begin
    degrees(c) = (rad2deg(c.ra), rad2deg(c.dec))
    function reads(text, ra, dec)
        got = degrees(parsecoords(text))
        @test got[1] ≈ ra atol = 1e-9
        @test got[2] ≈ dec atol = 1e-9
    end
    ra = 15 * (42 / 60 + 44.33 / 3600)
    dec = 41 + 16 / 60 + 7.5 / 3600

    for text in ("00:42:44.33 +41:16:07.5", "00h42m44.33s +41d16m07.5s",
                 "00h 42m 44.33s +41d 16m 07.5s", "00 42 44.33 +41 16 07.5",
                 "00 42 44.33 41 16 07.5", "00:42:44.33, +41:16:07.5", "00:42:44.33,+41:16:07.5",
                 "00h42m44.33s+41d16m07.5s", "  00:42:44.33\t+41°16′07.5″ ")
        reads(text, ra, dec)
    end
    reads("10.6847 +41.2687", 10.6847, 41.2687)
    reads("10.6847, 41.2687", 10.6847, 41.2687)
    reads("10.6847d 41.2687d", 10.6847, 41.2687)
    reads("10d42m +41d16m", 10.7, 41 + 16 / 60)          # marked as degrees
    reads("10 -5.25", 10, -5.25)
    reads("10:00:00 -00:30:00", 150, -0.5)                # the sign of a zero
    reads("10:00:00 −05:00:00", 150, -5)                  # a typographic minus
    reads("0 -90", 0, -90)

    for text in ("", "1", "M 31", "10.6", "400 10", "360 0", "10 91", "-10 +10", "1 2 3",
                 "10,20,30", "00:60:00 +10:00:00", "00:00:60 +10:00:00", "25:00:00 +10:00:00",
                 "00h42m +41h16m", "00:42:44 +41:16:07:5", "ten +5", "NaN +5")
        @test_throws InvalidQuery parsecoords(text)
    end
end

@testset "sizes" begin
    center = ICRSCoords(0.1, 0.2)
    radius(r) = AstroQuery.region(center; radius = r).radius

    @test radius(2u"°") == 2
    @test radius(30u"arcminute") ≈ 0.5
    @test radius(36u"arcsecond") ≈ 0.01
    @test radius(1u"rad") ≈ rad2deg(1)
    @test radius(3_600_000u"mas") ≈ 1
    @test radius(1u"hourAngle") ≈ 15

    cone = AstroQuery.region(center; radius = 1u"°")
    @test cone isa AstroQuery.Cone && cone.center == center
    box = AstroQuery.region(center; width = 2u"°", height = 30u"arcminute")
    @test box isa AstroQuery.Box && box.width == 2 && box.height ≈ 0.5

    # A plain number, another quantity or a ratio is not an angle.
    for bad in (5, 5u"m", 5u"m/m", 5u"percent", 1u"sr", 1u"°^2", "5 arcmin", 0u"°", -1u"°",
                181u"°", NaN * u"°", [1, 2] * u"°")
        @test_throws InvalidQuery radius(bad)
    end
    for sizes in ((;), (width = 1u"°",), (height = 1u"°",), (width = 1u"°", height = 2),
                  (width = 1u"°", height = 181u"°"), (radius = 1u"°", width = 1u"°"))
        @test_throws InvalidQuery AstroQuery.region(center; sizes...)
    end
end
