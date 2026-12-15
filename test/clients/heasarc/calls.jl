# The queries of the tests, shared with `record.jl`, which records the answers of HEASARC to
# them.

using AstroQuery, SkyCoords, Unitful

# A position, so that no name has to be resolved.
const CRAB = ICRSCoords(deg2rad(83.633), deg2rad(22.014))

# Two observations of the Crab by NuSTAR, and the numbers of their rows.
const OBSIDS = ["10013038008", "10610007002"]
const ROWS = ["4630", "4636"]

# A small folder of the data of one of them.
const AUXIL = "https://heasarc.gsfc.nasa.gov/FTP/nustar/data/obs/00/1//10013038008/auxil/"

near(heasarc; kw...) = query(heasarc, CRAB; radius = 0.2u"°", catalog = "numaster", kw...)

const CALLS = (
    cone = heasarc -> near(heasarc; maxrec = 5),
    box = heasarc -> query(heasarc, CRAB; width = 1u"°", height = 0.1u"°",
                           catalog = "numaster"),
    filtered = heasarc -> near(heasarc; columns = "caldb_version",
                               filters = ["exposure_a" => >(1000), "time" => (56000, 60000),
                                          "observation_mode" => ["SCIENCE"]]),
    every = heasarc -> near(heasarc; columns = :all, maxrec = 2),
    name = heasarc -> query(heasarc, "M 101"; catalog = "chanmaster", maxrec = 3),
    rows = heasarc -> query(heasarc; catalog = "NuMaster", filters = "obsid" => OBSIDS),
    empty = heasarc -> query(heasarc; catalog = "numaster", filters = "obsid" => "0"),
    catalogs = heasarc -> catalogs(heasarc),
    columns = heasarc -> columns(heasarc, "numaster"),
    nocatalog = heasarc -> columns(heasarc, "nosuch"),
    nocolumn = heasarc -> query(heasarc; catalog = "numaster", filters = "nosuch" => 1),
    notable = heasarc -> query(heasarc; catalog = "nosuch"),
    products = heasarc -> products(heasarc, ROWS; catalog = "numaster"),
    norow = heasarc -> products(heasarc, 999999999; catalog = "numaster"),
    nodata = heasarc -> products(heasarc, 1; catalog = "nosuch"),
    listing = heasarc -> AstroQuery.HeasarcClient.listing(AUXIL),
)
