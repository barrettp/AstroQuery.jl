# The queries of the tests, shared with `record.jl`, which records the answers of Horizons
# to them.

using AstroQuery, Dates, Unitful

# Mauna Kea.
const SITE = (lon = -155.47u"°", lat = 19.82u"°", height = 4200u"m")

# The first of 60 days, which is more times than go into one request.
const EPOCH = 2461000.5

const CALLS = (
    span = h -> ephemeris(h, "499"; start = Date(2027, 1, 1), stop = Date(2027, 1, 3)),
    site = h -> ephemeris(h, 499; center = SITE, times = [DateTime(2027, 1, 1, 6)]),
    comet = h -> ephemeris(h, "DES=1P;CAP;"; center = "568", times = EPOCH, quantities = :all),
    hours = h -> ephemeris(h, "499"; start = EPOCH, stop = "2025-11-21 06:00", step = Hour(3),
                           quantities = [1]),
    vectors = h -> vectors(h, "499"; times = [EPOCH + i for i in 0:59]),
    kilometres = h -> vectors(h, "502"; center = "500@599", units = "KM-S", plane = :frame,
                              times = EPOCH),
    elements = h -> elements(h, "Ceres;"; times = DateTime(2027, 1, 1)),
    ambiguous = h -> vectors(h, "Mars"; times = EPOCH),
    apparitions = h -> elements(h, "DES=1P;"; times = EPOCH),
    unknown = h -> vectors(h, "DES=nosuchthing;"; times = EPOCH),
    late = h -> vectors(h, "499"; times = 9999999.5),
    nosite = h -> ephemeris(h, "499"; center = "ZZ9", times = EPOCH),
)
