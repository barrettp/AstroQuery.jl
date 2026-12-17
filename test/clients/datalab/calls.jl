# The queries of the tests, shared with `record.jl`, which records the answers of Data Lab to them.

using AstroQuery, SkyCoords, Unitful

# The middle of the galaxy M 31, so that no name has to be resolved.
const CENTER = ICRSCoords(deg2rad(10.68479), deg2rad(41.269065))

const GAIA = "gaia_dr3.gaia_source"

const CALLS = (
    catalogs = datalab -> catalogs(datalab; words = "photometric redshift", schema = "ls_dr10"),
    survey = datalab -> catalogs(datalab; schema = "hipparcos2"),
    columns = datalab -> columns(datalab, "twomass.psc"),
    cone = datalab -> query(datalab, CENTER; catalog = GAIA, radius = 0.005u"°",
                            columns = ["source_id", "ra", "dec", "phot_g_mean_mag"]),
    box = datalab -> query(datalab, CENTER; catalog = GAIA, width = 0.01u"°", height = 0.004u"°",
                           columns = ["source_id", "ra", "dec"]),
    every = datalab -> query(datalab, CENTER; catalog = GAIA, radius = 0.005u"°", columns = :all,
                             maxrec = 2),
    cut = datalab -> query(datalab, CENTER; catalog = GAIA, radius = 0.01u"°",
                           columns = "source_id", maxrec = 5),
    filtered = datalab -> query(datalab, CENTER; catalog = GAIA, radius = 0.05u"°",
                                columns = ["source_id", "phot_g_mean_mag"],
                                filters = "phot_g_mean_mag" => <(15)),
    position = datalab -> query(datalab, CENTER; catalog = "hipparcos2.main", radius = 5u"°",
                                columns = ["hip", "radeg", "dedeg", "hpmag"],
                                position = ("radeg", "dedeg")),
    sky = datalab -> query(datalab; catalog = "hipparcos2.main", columns = ["hip", "hpmag"],
                           filters = "hpmag" => <(0.5), maxrec = 3),
    noposition = datalab -> query(datalab, CENTER; catalog = "hipparcos2.main", radius = 1u"°"),
    nocatalog = datalab -> query(datalab, CENTER; catalog = "gaia_dr3.nosuch", radius = 0.01u"°"),
    nocolumn = datalab -> query(datalab, CENTER; catalog = GAIA, columns = "nosuch",
                                radius = 0.01u"°"),
)
