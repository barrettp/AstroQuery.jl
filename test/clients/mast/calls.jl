# The queries of the tests, shared with `record.jl`, which records the answers of MAST to
# them.

using AstroQuery, SkyCoords, Unitful

# A position, so that no name has to be resolved.
const M101 = ICRSCoords(deg2rad(210.80227), deg2rad(54.34895))

# An SDSS spectrum, which is an observation with few files.
const SPECTRUM = 355135699

near(mast; kw...) = query(mast, M101; radius = 0.005u"°", kw...)

const CALLS = (
    name = mast -> query(mast, "M 101"; maxrec = 3),
    cone = mast -> near(mast; maxrec = 5),
    filtered = mast -> near(mast; filters = "obs_collection" => "SDSS", maxrec = 4),
    ranged = mast -> query(mast; maxrec = 3,
                           filters = ("obs_collection" => ["JWST"], "t_min" => (59800, 59801))),
    empty = mast -> query(mast; filters = "obs_collection" => "NOSUCH"),
    products = mast -> products(mast, SPECTRUM),
    nocolumn = mast -> query(mast; filters = "nosuch" => "x"),
    noobsid = mast -> products(mast, 1234567890123),
)
