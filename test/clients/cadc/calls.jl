# The queries of the tests, shared with `record.jl`, which records the answers of CADC to
# them.

using AstroQuery, SkyCoords, Unitful

# A place in M 101, so that no name has to be resolved.
const M101 = ICRSCoords(deg2rad(210.80227), deg2rad(54.34895))

# A CFHT data set, and a JWST data set of which some files are still proprietary.
const CFHT = "ivo://cadc.nrc.ca/CFHT?1303024/1303024p"
const CLOSED = "ivo://cadc.nrc.ca/mirror/JWST?jw08581072001_02105_00004_mirimage/" *
               "jw08581072001_02105_00004_mirimage-CALIBRATED"

const CALLS = (
    cone = cadc -> query(cadc, M101; radius = 0.01u"°", maxrec = 5,
                         columns = ["obs_collection", "obs_id", "obs_publisher_did"],
                         filters = "obs_collection" => "CFHT"),
    box = cadc -> query(cadc, M101; width = 0.1u"°", height = 0.05u"°", maxrec = 4,
                        columns = ["obs_collection", "obs_id"]),
    every = cadc -> query(cadc, M101; radius = 0.01u"°", maxrec = 2),
    all = cadc -> query(cadc, M101; radius = 0.01u"°", columns = :all, maxrec = 1),
    name = cadc -> query(cadc, "M 101"; columns = ["obs_collection", "obs_id"], maxrec = 3),
    sky = cadc -> query(cadc; columns = ["obs_id", "target_name"], maxrec = 3,
                        filters = ["obs_collection" => "JCMT", "target_name" => "M101"]),
    job = cadc -> fetch(submit(cadc, "SELECT TOP 3 obs_id FROM ivoa.ObsCore " *
                                     "WHERE obs_collection = 'JCMT'")),
    collections = cadc -> collections(cadc),
    columns = cadc -> columns(cadc),
    products = cadc -> products(cadc, CFHT),
    closed = cadc -> products(cadc, CLOSED),
    unlisted = cadc -> products(cadc, "ivo://cadc.nrc.ca/mirror/TESS?tess2019231202928-s0015-4-1-01"),
    nocolumn = cadc -> query(cadc, M101; radius = 0.01u"°", columns = "nosuch"),
    nofilter = cadc -> query(cadc; filters = "nosuch" => 1, maxrec = 1),
)
