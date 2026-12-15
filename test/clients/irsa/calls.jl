# The queries of the tests, shared with `record.jl`, which records the answers of IRSA to them.

using AstroQuery, SkyCoords, Unitful

# The middle of the galaxy M 31, so that no name has to be resolved.
const CENTER = ICRSCoords(deg2rad(10.68479), deg2rad(41.269065))

const CALLS = (
    cone = irsa -> query(irsa, CENTER; catalog = "fp_psc", radius = 0.005u"°",
                         columns = ["designation", "j_m"]),
    box = irsa -> query(irsa, CENTER; catalog = "fp_psc", width = 0.01u"°", height = 0.004u"°",
                        columns = "designation"),
    filtered = irsa -> query(irsa, CENTER; catalog = "fp_psc", radius = 0.02u"°",
                             columns = ["designation", "j_m"], filters = "j_m" => (10, 12)),
    every = irsa -> query(irsa, CENTER; catalog = "fp_psc", radius = 0.005u"°", maxrec = 2),
    name = irsa -> query(irsa, "M 31"; catalog = "fp_psc", columns = ["designation", "j_m"]),
    sky = irsa -> query(irsa; catalog = "fp_psc", columns = ["designation", "j_m"],
                        filters = "j_m" => <(2), maxrec = 3),
    job = irsa -> fetch(submit(irsa, "SELECT TOP 3 designation, j_m FROM fp_psc WHERE j_m < 2")),
    words = irsa -> catalogs(irsa; words = "allwise source"),
    schema = irsa -> catalogs(irsa; schema = "2mass"),
    columns = irsa -> columns(irsa, "fp_psc"),
    qualified = irsa -> columns(irsa, "cosmos.cosmos_cfht"),
    nocatalog = irsa -> columns(irsa, "nosuch"),
    notable = irsa -> query(irsa; catalog = "nosuch", maxrec = 1),
    nocolumn = irsa -> query(irsa; catalog = "fp_psc", columns = "nosuch", maxrec = 1),
    noposition = irsa -> query(irsa, CENTER; catalog = "caom.plane", radius = 0.1u"°"),
)
