# The queries of the tests, shared with `record.jl`, which records the answers of the archives
# of the European Space Agency to them. Those with a name that starts with `h` ask the archive
# of Hubble, with `e` that of Euclid, with `x` that of XMM-Newton, and with `i` that of
# INTEGRAL.

using AstroQuery, SkyCoords, Unitful

# A place of the Hubble archive, near the Crab Nebula, which has observations of it.
const CRAB = ICRSCoords(deg2rad(83.63308), deg2rad(22.01447))

# A place of the Euclid Deep Field North.
const FIELD = ICRSCoords(deg2rad(267.9), deg2rad(67.2))

const CALLS = (
    hcone = () -> query(Esa("hubble"), CRAB; radius = 0.01u"°", columns = ["obs_id", "target_name"],
                        maxrec = 20),
    hbox = () -> query(Esa("hubble"), CRAB; width = 0.02u"°", height = 0.01u"°",
                       columns = ["obs_id", "instrument_name"], maxrec = 20),
    husual = () -> query(Esa("hubble"), CRAB; radius = 0.01u"°", maxrec = 3),
    hall = () -> query(Esa("hubble"), CRAB; radius = 0.01u"°", columns = :all, maxrec = 1),
    hname = () -> query(Esa("hubble"), "M 51"; columns = ["obs_id", "target_name"], maxrec = 5),
    hfilter = () -> query(Esa("hubble"); filters = ["instrument_name" => "ACS/WFC", "calib_level" => 3],
                          columns = ["obs_id", "target_name", "calib_level"], maxrec = 3),
    hsc = () -> query(Esa("hubble"), CRAB; radius = 0.01u"°", catalog = "hsc.hubble_sc",
                      columns = ["match_ra", "match_dec"], maxrec = 3),
    htarget = () -> query(Esa("hubble"); catalog = "ehst.target", maxrec = 3),
    hjob = () -> fetch(submit(Esa("hubble"), "SELECT TOP 3 obs_id FROM ivoa.ObsCore ORDER BY obs_id")),
    hcatalogs = () -> catalogs(Esa("hubble"); schema = "hsc"),
    hwords = () -> catalogs(Esa("hubble"); words = "variables"),
    hcolumns = () -> columns(Esa("hubble")),
    hnocolumn = () -> query(Esa("hubble"), CRAB; radius = 0.01u"°", columns = "nosuch"),
    hnotable = () -> query(Esa("hubble"); catalog = "ehst.nosuch", maxrec = 1),
    hnocatalog = () -> columns(Esa("hubble"), "ehst.nosuch"),
    hnoplace = () -> query(Esa("hubble"), CRAB; radius = 0.01u"°", catalog = "ehst.target"),
    econe = () -> query(Esa("euclid"), FIELD; radius = 0.05u"°", maxrec = 5),
    eusual = () -> query(Esa("euclid"), FIELD; radius = 0.05u"°", columns = ["file_name", "filter", "calib_level"],
                         filters = "dataproduct_type" => "image", maxrec = 5),
    ecat = () -> query(Esa("euclid"), FIELD; radius = 0.005u"°", catalog = "q1.mer_catalogue",
                       columns = ["object_id", "right_ascension"], maxrec = 3),
    ecatbox = () -> query(Esa("euclid"), FIELD; width = 0.02u"°", height = 0.02u"°",
                          catalog = "q1.mer_catalogue", columns = "object_id", maxrec = 3),
    ecatalogs = () -> catalogs(Esa("euclid"); schema = "q1"),
    ewords = () -> catalogs(Esa("euclid"); words = "photo z"),
    ecolumns = () -> columns(Esa("euclid"), "q1.mer_catalogue"),
    xcone = () -> query(Esa("xmm"), CRAB; radius = 0.01u"°", maxrec = 5),
    xpicked = () -> query(Esa("xmm"), CRAB; radius = 0.01u"°",
                          columns = ["observation_id", "Access_URL"], maxrec = 2),
    xall = () -> query(Esa("xmm"), CRAB; radius = 0.01u"°", columns = :all, maxrec = 1),
    xfilter = () -> query(Esa("xmm"); filters = "target" => "Crab",
                          columns = ["observation_id", "target"], maxrec = 3),
    xsources = () -> query(Esa("xmm"), CRAB; radius = 0.1u"°", catalog = "xsa.v_epic_source_cat",
                           columns = ["iauname", "ra", "dec"], maxrec = 3),
    xnoplace = () -> query(Esa("xmm"), CRAB; radius = 0.01u"°", catalog = "xsa.v_proposal"),
    xcolumns = () -> columns(Esa("xmm")),
    icone = () -> query(Esa("integral"), CRAB; radius = 0.01u"°", maxrec = 5),
    ibox = () -> query(Esa("integral"), CRAB; width = 1u"°", height = 1u"°",
                       columns = "obs_id", maxrec = 3),
    ifilter = () -> query(Esa("integral"); filters = "target_name" => "Crab",
                          columns = ["obs_id", "target_name"], maxrec = 3),
    isources = () -> query(Esa("integral"), CRAB; radius = 1u"°", catalog = "ila.cat_source",
                           columns = ["name", "ra", "dec"]),
    inoplace = () -> query(Esa("integral"), CRAB; radius = 0.01u"°", catalog = "ila.instrument"),
    icatalogs = () -> catalogs(Esa("integral"); schema = "ila"),
    icolumns = () -> columns(Esa("integral")),
)
