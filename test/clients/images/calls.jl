# The queries of the tests, shared with `record.jl`, which records the answers of the image
# search of IRSA to them.

using AstroQuery, SkyCoords, Unitful

# Places, so that no name has to be resolved: in M 81, in a field of the sky that WISE and 2MASS
# cover, and near the north celestial pole, where Spitzer took few images.
const M81 = ICRSCoords(deg2rad(148.8882), deg2rad(69.0653))
const FIELD = ICRSCoords(deg2rad(164.7), deg2rad(-5.8))
const NORTH = ICRSCoords(deg2rad(10.0), deg2rad(80.0))

const CALLS = (
    collections = () -> collections(IrsaImages()),
    cone = () -> query(IrsaImages(), M81; radius = 0.01u"°", collection = "wise_allwise",
                       format = "image/fits"),
    box = () -> query(IrsaImages(), FIELD; width = 0.02u"°", height = 0.02u"°",
                      collection = ["wise_allwise", "twomass_allsky"],
                      band = (2e-6u"m", 5e-6u"m"), format = "image/fits"),
    limited = () -> query(IrsaImages(); collection = "wise_allwise", maxrec = 3),
    none = () -> query(IrsaImages(), NORTH; radius = 0.001u"°", collection = "spitzer_sha",
                       calibration = 1),
    unknown = () -> query(IrsaImages(), NORTH; radius = 0.001u"°", collection = "nope"),
)
