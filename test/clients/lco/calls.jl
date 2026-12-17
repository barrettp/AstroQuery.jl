# The queries of the tests, shared with `record.jl`, which records the answers of the archive of
# Las Cumbres Observatory to them.

using AstroQuery, Unitful

# A place in the Orion Nebula, and one in the galaxy M 31.
const ORION = parsecoords("83.82 -5.39")
const ANDROMEDA = parsecoords("10.68 41.27")

const CALLS = (
    cone = () -> query(Lco(), ORION; radius = 0.2u"°", level = 91, calibrations = false, maxrec = 3),
    box = () -> query(Lco(), ANDROMEDA; width = 0.4u"°", height = 0.4u"°", site = "ogg",
                      level = 91, maxrec = 3),
    dated = () -> query(Lco(); site = "ogg", instrument = "en06", level = 91,
                        start = "2026-12-15", stop = "2026-12-16", maxrec = 3),
    empty = () -> query(Lco(), ANDROMEDA; radius = 0.001u"°", instrument = "nothing", maxrec = 3),
)
