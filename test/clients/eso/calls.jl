# The queries of the tests, shared with `record.jl`, which records the answers of ESO to them.

using AstroQuery, SkyCoords, Unitful

# The Crab pulsar, so that no name has to be resolved.
const CRAB = ICRSCoords(deg2rad(83.63308), deg2rad(22.01447))

# A field of the COSMOS survey, in UltraVISTA.
const COSMOS = ICRSCoords(deg2rad(150.1), deg2rad(2.2))

# A reduced spectrum of the Crab pulsar, with its progenitors.
const DATASET = "ADP.2017-05-12T10:03:31.057"

const ULTRAVISTA = "safcat.UltraVISTA_V3"

const CALLS = (
    cone = eso -> query(eso, CRAB; radius = 0.05u"°",
                        columns = ["obs_id", "dp_id", "target_name", "instrument_name"], maxrec = 20),
    box = eso -> query(eso, CRAB; width = 0.04u"°", height = 0.02u"°", distinct = true,
                       columns = ["obs_id", "target_name", "instrument_name"], maxrec = 20),
    filtered = eso -> query(eso, CRAB; radius = 0.1u"°", columns = ["dp_id", "instrument_name"],
                            filters = ["dataproduct_type" => "spectrum",
                                       "instrument_name" => ["XSHOOTER", "UVES"]], maxrec = 10),
    every = eso -> query(eso, CRAB; radius = 0.05u"°", maxrec = 2),
    all = eso -> query(eso, CRAB; radius = 0.05u"°", columns = :all, maxrec = 1),
    name = eso -> query(eso, "Crab"; columns = ["obs_id", "target_name"], distinct = true,
                        maxrec = 5),
    raw = eso -> query(eso, CRAB; catalog = "dbo.raw", radius = 0.01u"°", maxrec = 5),
    catalogue = eso -> query(eso, COSMOS; catalog = ULTRAVISTA, radius = 0.01u"°",
                             columns = ["SOURCE_ID", "ALPHA_J2000", "DELTA_J2000"], maxrec = 10),
    sky = eso -> query(eso; columns = ["dp_id", "target_name"], maxrec = 5,
                       filters = ["instrument_name" => "MUSE", "dataproduct_type" => "cube"]),
    job = eso -> fetch(submit(eso, "SELECT TOP 3 dp_id, target_name FROM ivoa.ObsCore " *
                              "WHERE instrument_name = 'XSHOOTER'")),
    catalogs = eso -> catalogs(eso),
    words = eso -> catalogs(eso; words = "vhs"),
    schema = eso -> catalogs(eso; schema = "ivoa"),
    columns = eso -> columns(eso),
    catalogcolumns = eso -> columns(eso, ULTRAVISTA),
    products = eso -> products(eso, DATASET),
    unknown = eso -> products(eso, "ADP.2000-01-01T00:00:00.000"),
    nocolumn = eso -> query(eso, CRAB; radius = 0.01u"°", columns = "nosuch"),
    nofilter = eso -> query(eso, CRAB; radius = 0.01u"°", filters = "nosuch" => 1),
    notable = eso -> columns(eso, "ivoa.nosuch"),
    noposition = eso -> query(eso, CRAB; catalog = "safcat.VVV_VAR_V2",
                              radius = 0.01u"°", maxrec = 1),
)
