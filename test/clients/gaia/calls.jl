# The queries of the tests, shared with `record.jl`, which records the answers of the Gaia
# archive to them.

using AstroQuery, SkyCoords, Unitful

# The middle of the open cluster M 67, so that no name has to be resolved.
const CLUSTER = ICRSCoords(deg2rad(132.84), deg2rad(11.81))

# A star of the cluster, and one that has data of its own, among them epoch photometry.
const STAR = 604917629355038848
const VARIABLE = 66714384142368256

const CALLS = (
    cone = gaia -> query(gaia, CLUSTER; radius = 0.01u"°", columns = ["ra", "dec", "parallax"]),
    box = gaia -> query(gaia, CLUSTER; width = 0.05u"°", height = 0.02u"°", columns = "ra"),
    filtered = gaia -> query(gaia, CLUSTER; radius = 0.05u"°",
                             columns = ["phot_g_mean_mag", "parallax"],
                             filters = ["phot_g_mean_mag" => <(14), "parallax" => (1.0, 1.4)]),
    every = gaia -> query(gaia, CLUSTER; radius = 0.01u"°", maxrec = 2),
    name = gaia -> query(gaia, "M 67"; columns = "phot_g_mean_mag", maxrec = 3),
    third = gaia -> query(AstroQuery.Gaia(release = 3), CLUSTER; radius = 0.01u"°",
                          columns = "ra"),
    source = gaia -> query(gaia; columns = ["designation", "ra"],
                           filters = "source_id" => VARIABLE),
    flagged = gaia -> query(gaia; columns = "has_systemic_rv", maxrec = 2,
                            filters = "has_systemic_rv" => true),
    table = gaia -> query(gaia; catalog = "vari_rrlyrae", columns = "source_id", maxrec = 3),
    job = gaia -> fetch(submit(gaia, "SELECT TOP 3 source_id FROM gaiadr4.gaia_source")),
    catalogs = gaia -> catalogs(gaia; words = "dr4 rrlyrae"),
    columns = gaia -> columns(gaia, "vari_rrlyrae"),
    nocatalog = gaia -> columns(gaia, "nosuch"),
    nocolumn = gaia -> query(gaia; columns = "nosuch", maxrec = 1),
    notable = gaia -> query(gaia; catalog = "nosuch", maxrec = 1),
    products = gaia -> products(gaia, [VARIABLE, STAR]),
)
