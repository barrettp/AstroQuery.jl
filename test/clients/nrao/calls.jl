# The queries of the tests, shared with `record.jl`, which records the answers of NRAO to them.

using AstroQuery, SkyCoords, Unitful

# The Crab nebula, so that no name has to be resolved.
const CRAB = ICRSCoords(deg2rad(83.63322), deg2rad(22.01446))

const CALLS = (
    cone = nrao -> query(nrao, CRAB; radius = 0.001u"°",
                         columns = ["obs_id", "facility_name", "freq_min"], maxrec = 50),
    box = nrao -> query(nrao, CRAB; width = 0.004u"°", height = 0.002u"°",
                        columns = "obs_id", maxrec = 50),
    filtered = nrao -> query(nrao, CRAB; radius = 0.01u"°", columns = ["obs_id", "freq_min"],
                             filters = ["freq_min" => (9e10, 1.1e11), "calib_level" => 1],
                             maxrec = 50),
    every = nrao -> query(nrao, CRAB; radius = 0.001u"°", maxrec = 2),
    name = nrao -> query(nrao, "Crab"; columns = ["obs_id", "target_name"], maxrec = 5),
    sky = nrao -> query(nrao; columns = ["obs_id", "project_code"],
                        filters = "obs_id" => "uid://alma/execblock/09f4a251-851d-48f6-ab0b-9852fe9eb723",
                        maxrec = 3),
    job = nrao -> fetch(submit(nrao, "SELECT TOP 3 obs_id, s_ra, s_dec FROM tap_schema.obscore " *
                               "WHERE 1 = CONTAINS(POINT('ICRS', s_ra, s_dec), CIRCLE('ICRS', 83.63, 22.01, 0.01))")),
    columns = nrao -> columns(nrao),
    nocolumn = nrao -> query(nrao, CRAB; radius = 0.001u"°", columns = "nosuch"),
    nofilter = nrao -> query(nrao, CRAB; radius = 0.001u"°", filters = "nosuch" => 1),
)
