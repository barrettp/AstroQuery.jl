# The queries of the tests, shared with `record.jl`, which records the answers of the NASA
# Exoplanet Archive to them.

using AstroQuery, SkyCoords, Unitful

# The middle of the system of TRAPPIST-1, so that no name has to be resolved.
const CENTER = ICRSCoords(deg2rad(346.6223), deg2rad(-5.0434))

const CALLS = (
    cone = exo -> query(exo, CENTER; radius = 0.05u"°", columns = ["pl_name", "pl_rade"]),
    box = exo -> query(exo, CENTER; width = 0.1u"°", height = 0.04u"°", columns = "pl_name"),
    usual = exo -> query(exo, CENTER; radius = 0.05u"°"),
    all = exo -> query(exo, CENTER; radius = 0.05u"°", columns = :all, maxrec = 2),
    filtered = exo -> query(exo, CENTER; radius = 0.05u"°", columns = ["pl_name", "pl_rade"],
                            filters = "pl_rade" => (1.0, 1.1)),
    every = exo -> query(exo, CENTER; radius = 0.05u"°", maxrec = 3),
    star = exo -> query(exo, "TRAPPIST-1"),
    planet = exo -> query(exo, "trappist-1 e"; columns = ["pl_name", "pl_rade", "pl_eqt"]),
    resolved = exo -> query(exo, "Proxima Centauri"; columns = ["pl_name", "hostname"]),
    nobody = exo -> query(exo, "Crab"),
    sets = exo -> query(exo, "TRAPPIST-1 e"; catalog = "ps", columns = ["pl_name", "default_flag"]),
    k2 = exo -> query(exo, CENTER; radius = 1u"°", catalog = "k2pandc", columns = ["pl_name"],
                      maxrec = 3),
    sky = exo -> query(exo; columns = ["pl_name", "pl_rade"],
                       filters = ["discoverymethod" => "Transit", "pl_rade" => <(0.5)],
                       maxrec = 5),
    candidate = exo -> query(exo; catalog = "toi", columns = ["toi", "ra", "dec"],
                             filters = "toi" => "700.01"),
    koi = exo -> query(exo; catalog = "cumulative", columns = ["kepoi_name", "koi_disposition"],
                       maxrec = 3),
    job = exo -> fetch(submit(exo, "SELECT TOP 3 pl_name FROM pscomppars ORDER BY pl_name")),
    catalogs = exo -> catalogs(exo),
    words = exo -> catalogs(exo; words = "transit"),
    columns = exo -> columns(exo),
    tcolumns = exo -> columns(exo, "TOI"),
    nocatalog = exo -> columns(exo, "nosuch"),
    notable = exo -> query(exo; catalog = "nosuch", maxrec = 1),
    nocolumn = exo -> query(exo; columns = "nosuch", maxrec = 1),
    noname = exo -> query(exo, "TOI-700"; catalog = "toi"),
    noplace = exo -> query(exo, CENTER; radius = 1u"°", catalog = "toi"),
)
