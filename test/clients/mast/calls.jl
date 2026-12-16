# The queries of the tests, shared with `record.jl`, which records the answers of MAST to
# them.

using AstroQuery, SkyCoords, Unitful

# A position, so that no name has to be resolved.
const M101 = ICRSCoords(deg2rad(210.80227), deg2rad(54.34895))

# An SDSS spectrum, which is an observation with few files.
const SPECTRUM = 355135699

near(mast; kw...) = query(mast, M101; radius = 0.005u"°", kw...)

# Places of the catalogues: the Crab Nebula, the same in the south, and the COSMOS field.
const CRAB = ICRSCoords(deg2rad(83.633), deg2rad(22.014))
const SOUTH = ICRSCoords(deg2rad(83.633), deg2rad(-22.014))
const COSMOS = ICRSCoords(deg2rad(150.12), deg2rad(2.2))

around(mast, catalog, centre = CRAB; radius = 0.005u"°", kw...) =
    query(mast, centre; catalog, radius, kw...)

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
    tic = mast -> around(mast, "tic"),
    ticfiltered = mast -> around(mast, "tic"; columns = ["id", "tmag"], maxrec = 3,
                                 filters = "tmag" => <(18)),
    gaia = mast -> around(mast, "gaiadr3"; maxrec = 20),
    gaiabox = mast -> query(mast, CRAB; catalog = "gaiadr3", width = 0.02u"°",
                            height = 0.01u"°", columns = "source_id", maxrec = 20),
    gaianame = mast -> query(mast, "M 101"; catalog = "gaiadr3", maxrec = 3),
    ps1 = mast -> around(mast, "ps1dr2"; maxrec = 5),
    hsc = mast -> around(mast, "hsc"; maxrec = 5),
    skymapper = mast -> around(mast, "skymapperdr4", SOUTH; radius = 0.01u"°", maxrec = 5),
    candels = mast -> around(mast, "candels.dbo.candels_master_view", COSMOS;
                             radius = 0.01u"°", maxrec = 5),
    byid = mast -> query(mast; catalog = "tic", columns = ["id", "tmag"],
                         filters = "id" => 261136679),
    collections = mast -> catalogs(mast),
    tables = mast -> catalogs(mast; collection = "ps1dr2", words = "stack"),
    ticcolumns = mast -> columns(mast, "tic"),
    notindexed = mast -> around(mast, "ps1dr2.dbo.StackObjectThin"; maxrec = 3),
    nocatcolumn = mast -> around(mast, "gaiadr3"; columns = "nosuch"),
    nocattable = mast -> columns(mast, "tic.dbo.nosuch"),
    hst = mast -> query(mast, M101; mission = "hst", radius = 0.02u"°", maxrec = 5),
    hstfiltered = mast -> query(mast; mission = "hst", maxrec = 3,
                                columns = ["sci_pep_id", "sci_actual_duration"],
                                filters = ["sci_pep_id" => 8591,
                                           "sci_actual_duration" => <=(100)]),
    hstname = mast -> query(mast, "M 101"; mission = "hst", maxrec = 3),
    hstnone = mast -> query(mast; mission = "hst", filters = "sci_pep_id" => 999999),
    hstbad = mast -> query(mast; mission = "hst", filters = "sci_actual_duration" => "abc"),
    jwst = mast -> query(mast, M101; mission = "jwst", radius = 0.1u"°", maxrec = 3),
    iue = mast -> query(mast, M101; mission = "iue", radius = 0.1u"°", maxrec = 3),
    classy = mast -> query(mast; mission = "classy", maxrec = 3),
    hstcolumns = mast -> columns(mast; mission = "hst"),
    hstproducts = mast -> products(mast, "OBQU01050"; mission = "hst"),
    iueproducts = mast -> products(mast, ["LWP00501"]; mission = "iue"),
    cutouts = mast -> imagelist(mast, CRAB; survey = "tess", pixels = 5),
)
