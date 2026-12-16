# The queries of the tests, shared with `record.jl`, which records the answers of the Filter
# Profile Service to them.

using AstroQuery
using Unitful: @u_str

const CALLS = (
    facility = s -> passbands(s; facility = "2MASS"),
    range = s -> passbands(s; facility = "2MASS", wavelength = (1.5u"μm", 1.7u"μm")),
    empty = s -> passbands(s; facility = "Nope"),
    one = s -> query(s, "2MASS/2MASS.J"),
    ab = s -> query(s, "2MASS/2MASS.J"; magsystem = "ab"),
    curve = s -> transmission(s, "2MASS/2MASS.J"),
    none = s -> query(s, "Nope/Nope.J"),
)
