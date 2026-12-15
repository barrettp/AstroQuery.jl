# The calls of the tests, shared with `record.jl`, which records the answers of SkyView and of
# the name resolver to them. The addresses of images are written down and not fetched, so only
# the list of surveys and the resolving of a name need an answer.

using AstroQuery, SkyCoords, Unitful

# A place near the Crab Nebula.
const CRAB = ICRSCoords(deg2rad(83.63308), deg2rad(22.01447))

const CALLS = (
    surveys = () -> catalogs(SkyView()),
    words = () -> catalogs(SkyView(); words = "2MASS"),
    group = () -> catalogs(SkyView(); group = "optical", words = ["dss"]),
    name = () -> imagelist(SkyView(), "M 51"; survey = ["DSS", "2MASS-J"], radius = 0.1u"°"),
)
