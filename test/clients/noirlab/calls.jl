# The queries of the tests, shared with `record.jl`, which records the answers of the Astro
# Data Archive of NOIRLab to them.

using AstroQuery, SkyCoords, Unitful

# A place of the COSMOS field.
const COSMOS = ICRSCoords(deg2rad(150.11), deg2rad(2.22))

const CALLS = (
    cone = () -> query(Noirlab(), COSMOS; radius = 0.01u"°", maxrec = 5),
    filtered = () -> query(Noirlab(), COSMOS; radius = 0.01u"°",
                           filters = ["instrument" => "decam", "proc_type" => "stacked",
                                      "prod_type" => "image"]),
    nowhere = () -> query(Noirlab(), ICRSCoords(deg2rad(10.0), deg2rad(-89.9));
                          radius = 0.001u"°", filters = "instrument" => "newfirm"),
    fields = () -> query(Noirlab(); filters = ["instrument" => "decam", "proc_type" => "instcal",
                                               "caldat" => ("2020-01-01", "2020-01-31"),
                                               "ifilter" => startswith("r DECam")], maxrec = 3),
    all = () -> query(Noirlab(); filters = "instrument" => "decam", columns = :all, maxrec = 2),
    headers = () -> query(Noirlab(); filters = ["instrument" => "decam", "proc_type" => "instcal",
                                                "OBJECT" => contains("COSMOS")],
                          columns = ["OBJECT", "AIRMASS", "url"], maxrec = 3),
    none = () -> query(Noirlab(); filters = "instrument" => "nosuch"),
    refused = () -> query(Noirlab(); filters = "instrument" => "decam", columns = "nosuch",
                          maxrec = 1),
    corecolumns = () -> columns(Noirlab()),
    headercolumns = () -> columns(Noirlab(); instrument = "decam", proc_type = "instcal"),
)
