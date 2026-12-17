# The queries of the tests, shared with `record.jl`, which records the answers of the Minor
# Planet Center to them.

using AstroQuery

const CALLS = (
    bodies = () -> query(Mpc(), ["Sedna", 433, "C/1995 O1"]),
    elements = () -> elements(Mpc(), "Ceres"),
    comet = () -> elements(Mpc(), "C/1995 O1"),
    properties = () -> properties(Mpc(), 433),
    observations = () -> observations(Mpc(), "2023 FW14"),
    observatories = () -> observatories(Mpc(); words = "haleakala"),
)
