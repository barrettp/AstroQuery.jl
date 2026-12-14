# The queries of the tests, shared with `record.jl`, which records the answers of VizieR to
# them.

using AstroQuery, AstroQueryVizier, SkyCoords, Unitful

const CFA = "https://vizier.cfa.harvard.edu/viz-bin"

# Positions, so that no name has to be resolved.
const M31 = ICRSCoords(deg2rad(10.684708), deg2rad(41.26875))
const VEGA = ICRSCoords(deg2rad(279.23473479), deg2rad(38.78368896))

const HIP = "I/239/hip_main"

near(vizier; kw...) = query(vizier, M31; radius = 0.01u"°", catalog = "II/246", kw...)

const CALLS = (
    name = vizier -> query(vizier, "Vega"; catalog = HIP),
    cone = vizier -> near(vizier; maxrec = 3),
    columns = vizier -> near(vizier; columns = ["_r", :Jcmsig], sort = "_r",
                             filters = "Jmag" => "<16"),
    every = vizier -> near(vizier; columns = :all, sort = "-Jmag", maxrec = 1),
    wide = vizier -> query(vizier, VEGA; width = 4u"°", height = 1u"°", catalog = HIP),
    tall = vizier -> query(vizier, VEGA; width = 1u"°", height = 4u"°", catalog = HIP),
    empty = vizier -> query(vizier, ICRSCoords(0.0, 0.0); radius = 0.0003u"°",
                            catalog = HIP),
    two = vizier -> near(vizier; catalog = ["II/246", "I/355/gaiadr3"], maxrec = 3),
    bright = vizier -> query(vizier; catalog = HIP, filters = ["Vmag" => "<1"]),
    nocatalog = vizier -> near(vizier; catalog = "XYZ/999"),
    halfknown = vizier -> near(vizier; catalog = ["II/246", "XYZ/999"]),
    nofilter = vizier -> near(vizier; filters = "nosuch" => "<3"),
    nocolumn = vizier -> near(vizier; columns = "nosuch"),
    nosort = vizier -> near(vizier; sort = "nosuch"),
    badvalue = vizier -> query(vizier; catalog = HIP, filters = "Vmag" => "<abc"),
    search = vizier -> listcatalogs(vizier; words = "Hipparcos Tycho", maxrec = 5),
    columnsof = vizier -> listcolumns(vizier, "II/246"),
    columnsofnone = vizier -> listcolumns(vizier, "XYZ/999"),
)
