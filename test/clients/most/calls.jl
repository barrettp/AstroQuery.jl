# The queries of the tests, shared with `record.jl`, which records the answers of MOST to them.

using AstroQuery, Dates, Unitful

const CALLS = (
    matched = most -> query(most, "Victoria"; catalog = "wise_merge", start = Date(2014, 5, 1),
                            stop = DateTime(2014, 5, 30, 12)),
    none = most -> query(most, "Victoria"; catalog = "wise_merge", start = Date(2014, 5, 1),
                         stop = Date(2014, 5, 3)),
    twomass = most -> query(most, "Gaspra"; catalog = "2mass", start = "2000-02-01",
                            stop = Date(2000, 2, 28), step = 1u"d"),
    path = most -> ephemeris(most, "Victoria"; catalog = "wise_merge", start = Date(2014, 5, 1),
                             stop = Date(2014, 5, 3), step = Hour(12)),
    ambiguous = most -> query(most, "Ceres"; catalog = "wise_merge", start = Date(2014, 5, 1),
                              stop = Date(2014, 5, 3)),
    nobody = most -> query(most, "Nosuchbodyxyz"; catalog = "wise_merge", start = Date(2014, 5, 1),
                           stop = Date(2014, 5, 2)),
    nodataset = most -> query(most, "Victoria"; catalog = "nosuch"),
    reversed = most -> query(most, "Victoria"; catalog = "wise_merge", start = Date(2014, 6, 1),
                             stop = Date(2014, 5, 3)),
)
