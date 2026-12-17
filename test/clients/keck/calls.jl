# The queries of the tests, shared with `record.jl`, which records the answers of the Keck
# Observatory Archive to them.

using AstroQuery, Dates, Unitful

# A place in the Orion Nebula, and one in the galaxy M 31.
const ORION = parsecoords("83.82 -5.39")
const ANDROMEDA = parsecoords("10.68 41.27")

const CALLS = (
    cone = () -> query(Keck(), ORION; radius = 0.1u"°", instrument = "nirc2", maxrec = 3),
    box = () -> query(Keck(), ANDROMEDA; width = 0.4u"°", height = 0.4u"°", instrument = "hires",
                      filters = "koaimtyp" => "object", dates = Date(1997, 11, 1), maxrec = 3),
    dated = () -> query(Keck(); instrument = "nirc", dates = "2004-12-22",
                        columns = ["koaid", "targname"], maxrec = 2),
    empty = () -> query(Keck(), parsecoords("200 -80"); radius = 0.001u"°", instrument = "esi"),
    columns = () -> columns(Keck(), "lws"),
)
