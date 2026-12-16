# The queries of the tests, shared with `record.jl`, which records the answers of the
# Small-Body Database to them.

using AstroQuery

const CALLS = (
    object = s -> query(s, "Eros"),
    comet = s -> query(s, "C/1995 O1"),
    elements = s -> elements(s, 433),
    hyperbola = s -> elements(s, "3I"),
    properties = s -> properties(s, "Eros"),
    none = s -> query(s, "nosuchthing"),
    several = s -> query(s, "Smith"),
)
