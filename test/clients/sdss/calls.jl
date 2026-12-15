# The queries of the tests, shared with `record.jl`, which records the answers of SDSS to them.

using AstroQuery, SkyCoords, Unitful

# A place on the celestial equator that SDSS has imaged and taken spectra in.
const FIELD = ICRSCoords(deg2rad(180.0), deg2rad(0.0))

const CALLS = (
    cone = sdss -> query(sdss, FIELD; radius = 0.01u"°", columns = ["objid", "ra", "dec", "type", "r"],
                         maxrec = 10),
    box = sdss -> query(sdss, FIELD; width = 0.02u"°", height = 0.01u"°", maxrec = 10),
    every = sdss -> query(sdss, FIELD; radius = 0.01u"°", maxrec = 3),
    all = sdss -> query(sdss, FIELD; radius = 0.01u"°", columns = :all, maxrec = 1),
    filtered = sdss -> query(sdss, FIELD; radius = 0.05u"°", columns = ["objid", "type", "r"],
                             filters = ["type" => 3, "r" => (14, 22)], maxrec = 5),
    spectra = sdss -> query(sdss, FIELD; radius = 0.3u"°", catalog = "SpecObj", maxrec = 5),
    specbox = sdss -> query(sdss, FIELD; width = 0.3u"°", height = 0.3u"°", catalog = "SpecObj",
                            columns = ["specobjid", "class", "z"], maxrec = 5),
    name = sdss -> query(sdss, "Mrk 421"; maxrec = 5),
    specname = sdss -> query(sdss, "M 101"; catalog = "SpecObj", maxrec = 5),
    sky = sdss -> query(sdss; catalog = "SpecObj", columns = ["specobjid", "class", "z"],
                        filters = ["class" => "QSO", "z" => (2.0, 2.01)], maxrec = 5),
    sql = sdss -> query(sdss; sql = "SELECT TOP 3 objID, ra, dec FROM PhotoObj WHERE r < 14 AND type = 3"),
    catalogs = sdss -> catalogs(sdss; words = "spectra"),
    columns = sdss -> columns(sdss),
    speccolumns = sdss -> columns(sdss, "SpecObj"),
    products = sdss -> products(sdss, query(sdss, "M 101"; catalog = "SpecObj", maxrec = 3)),
    unknown = sdss -> products(sdss, 1234),
    nocolumn = sdss -> query(sdss, FIELD; radius = 0.01u"°", columns = "nosuch", maxrec = 1),
    nofilter = sdss -> query(sdss, FIELD; radius = 0.01u"°", filters = "nosuch" => 1, maxrec = 1),
    notable = sdss -> columns(sdss, "NoSuchTable"),
    notsql = sdss -> query(sdss; sql = "DELETE FROM PhotoObj"),
)
