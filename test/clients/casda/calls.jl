# The queries of the tests, shared with `record.jl`, which records the answers of CASDA to them.

using AstroQuery, SkyCoords, Unitful

# A place that ASKAP has observed, so that no name has to be resolved.
const FIELD = ICRSCoords(deg2rad(20.0), deg2rad(-30.0))

const RACS = "AS110.racs_low2_v02"

const CALLS = (
    cone = casda -> query(casda, FIELD; radius = 0.01u"°",
                          columns = ["obs_id", "dataproduct_type", "obs_collection"], maxrec = 20),
    box = casda -> query(casda, FIELD; width = 0.02u"°", height = 0.01u"°",
                         columns = "obs_id", maxrec = 20),
    filtered = casda -> query(casda, FIELD; radius = 0.1u"°", columns = ["obs_id", "filename"],
                              filters = "dataproduct_type" => "cube", maxrec = 10),
    every = casda -> query(casda, FIELD; radius = 0.01u"°", maxrec = 2),
    catalogue = casda -> query(casda, FIELD; catalog = RACS, radius = 0.5u"°",
                               columns = ["gaussian_id", "ra", "dec", "total_flux"], maxrec = 20),
    name = casda -> query(casda, "NGC 1313"; columns = ["obs_id", "dataproduct_type"], maxrec = 5),
    sky = casda -> query(casda; catalog = RACS, columns = ["gaussian_id", "total_flux"],
                         filters = "total_flux" => >(5000), maxrec = 3),
    job = casda -> fetch(submit(casda, "SELECT TOP 3 obs_id, dataproduct_type FROM ivoa.obscore")),
    words = casda -> catalogs(casda; words = "racs low2"),
    schema = casda -> catalogs(casda; schema = "ivoa"),
    columns = casda -> columns(casda),
    racs = casda -> columns(casda, RACS),
    nocatalog = casda -> columns(casda, "nosuch.nosuch"),
    notable = casda -> query(casda; catalog = "nosuch.nosuch", maxrec = 1),
    nocolumn = casda -> query(casda; columns = "nosuch", maxrec = 1),
    noposition = casda -> query(casda, FIELD; catalog = "casda.project", radius = 0.1u"°"),
)
