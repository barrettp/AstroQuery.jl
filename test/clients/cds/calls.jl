# The queries of the tests, shared with `record.jl`, which records the answers of the MocServer
# to them. They are narrow ones, as the MocServer knows tens of thousands of sets of data.

using AstroQuery, SkyCoords, Unitful

# A place near the Crab Nebula.
const CRAB = ICRSCoords(deg2rad(83.63308), deg2rad(22.01447))

const CALLS = (
    covers = () -> query(MocServer(), CRAB; radius = 5u"°", intersect = :covers),
    cubes = () -> query(MocServer(), CRAB; radius = 0.1u"°", type = "cube"),
    words = () -> query(MocServer(); type = "cube", words = "HI cube"),
    cut = () -> query(MocServer(); type = "cube", maxrec = 3),
    none = () -> query(MocServer(); type = "nosuch"),
)
