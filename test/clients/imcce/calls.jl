# The queries of the tests, shared with `record.jl`, which records the answers of Miriade and
# SkyBoT to them.

using AstroQuery, Dates, SkyCoords, Unitful

# The middle of the galaxy M 31, so that no name has to be resolved, and a time for SkyBoT.
const CENTER = ICRSCoords(deg2rad(10.68479), deg2rad(41.269065))
const EPOCH = DateTime(2025, 11, 20, 12)

const CALLS = (
    ceres = () -> ephemeris(Miriade(), "Ceres"; start = EPOCH, stop = EPOCH + Day(2)),
    mars = () -> ephemeris(Miriade(), "Mars"; type = :planet, observer = "568",
                           start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 1, 6),
                           step = Hour(3)),
    comet = () -> ephemeris(Miriade(), "c:1P"; start = EPOCH),
    satellite = () -> ephemeris(Miriade(), "Io"; type = "Satellite", start = EPOCH),
    unknown = () -> ephemeris(Miriade(), "nosuchthing"; start = EPOCH),
    badobserver = () -> ephemeris(Miriade(), "Ceres"; observer = "zzzz", start = EPOCH),
    cone = () -> query(Skybot(), CENTER; radius = 0.5u"°", epoch = EPOCH),
    box = () -> query(Skybot(), CENTER; width = 1u"°", height = 1u"°", epoch = EPOCH,
                      columns = :all),
    object = () -> query(Skybot(), CENTER; radius = 0.5u"°", epoch = EPOCH, columns = :object),
    some = () -> query(Skybot(), CENTER; radius = 5u"°", epoch = EPOCH, maxrec = 3),
    all = () -> query(Skybot(), CENTER; radius = 0.5u"°", epoch = EPOCH, columns = :obs,
                      observer = "568"),
    nothing_there = () -> query(Skybot(), CENTER; radius = (5 / 3600)u"°", epoch = EPOCH),
    name = () -> query(Skybot(), "M 31"; radius = 1u"°", epoch = EPOCH),
    planets = () -> query(Skybot(), ICRSCoords(deg2rad(249.5), deg2rad(-22.7)); radius = 3u"°",
                          epoch = EPOCH, bodies = :planets),
    badepoch = () -> query(Skybot(), CENTER; radius = 0.5u"°", epoch = 2500000),
    badskybotobserver = () -> query(Skybot(), CENTER; radius = 0.5u"°", epoch = EPOCH,
                                    observer = "zzz"),
)
