# The queries of the tests, shared with `record.jl`, which records the answers of SIMBAD to
# them.

using AstroQuery, AstroQuerySimbad, SkyCoords, Unitful

const CFA = "https://simbad.cfa.harvard.edu/simbad/sim-tap"

# The Crab nebula, so that no name has to be resolved.
const CRAB = ICRSCoords(deg2rad(83.6324), deg2rad(22.0174))

const CALLS = (
    name = simbad -> query(simbad, "m31"),
    apostrophe = simbad -> query(simbad, "Barnard's star"),
    unknown = simbad -> query(simbad, "no such object 123"),
    columns = simbad -> query(simbad, "M 1"; columns = ["OTYPE", :sp_type, "ra"]),
    nocolumn = simbad -> query(simbad, "M 1"; columns = "nosuch"),
    cone = simbad -> query(simbad, CRAB; radius = 0.01u"°", maxrec = 3),
    box = simbad -> query(simbad, CRAB; width = 0.004u"°", height = 0.004u"°"),
)
