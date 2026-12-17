# The queries of the tests, shared with `record.jl`, which records the answers of the Leiden
# Atomic and Molecular Database to them.

using AstroQuery

const CALLS = (
    species = () -> catalogs(Lamda()),
    files = () -> products(Lamda(), "CO"),
    water = () -> products(Lamda(), "H2O"),
    atom = () -> query(Lamda(), "catom"),
    atomlevels = () -> levels(Lamda(), "catom"),
    atomrates = () -> collisions(Lamda(), "catom"),
    lines = () -> query(Lamda(), "hcl"),
    rates = () -> collisions(Lamda(), "hcl"; partner = "para-H2"),
    hcn = () -> levels(Lamda(), "hcn"),
    hcnrates = () -> collisions(Lamda(), "hcn"; partner = "H2"),
    ion = () -> collisions(Lamda(), "o-h2d+"),
)
