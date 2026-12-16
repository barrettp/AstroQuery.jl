# The queries of the tests, shared with `record.jl`, which records the answers of the dust
# service of IRSA to them.

using AstroQuery, SkyCoords, Unitful

# The place of the galaxy M 81.
const PLACE = ICRSCoords(deg2rad(148.88822), deg2rad(69.0653))

const CALLS = (
    values = () -> query(Dust(), PLACE),
    bands = () -> extinction(Dust(), PLACE),
    cutouts = () -> imagelist(Dust(), PLACE; width = 3u"°"),
)
