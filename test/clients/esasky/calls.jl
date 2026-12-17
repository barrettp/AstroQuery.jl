# The queries of the tests, shared with `record.jl`, which records the answers of ESASky to them.

using AstroQuery, SkyCoords, Unitful

# The middle of the galaxy M 31 and a star that CHEOPS looked at, so that no name has to be
# resolved.
const CENTER = ICRSCoords(deg2rad(10.68479), deg2rad(41.269065))
const STAR = ICRSCoords(deg2rad(152.28), deg2rad(-25.8))

# A field of the Fornax deep field, which Euclid has covered.
const FORNAX = ICRSCoords(deg2rad(53.1), deg2rad(-28.1))

const CALLS = (
    missions = esasky -> missions(esasky),
    catalogs = esasky -> missions(esasky; kind = "catalogs"),
    cone = esasky -> query(esasky, CENTER; mission = "Hipparcos-2", radius = 3u"°"),
    box = esasky -> query(esasky, CENTER; mission = "gaia-dr3", width = 0.02u"°", height = 0.01u"°",
                          columns = ["designation", "ra", "dec", "phot_g_mean_mag"]),
    every = esasky -> query(esasky, CENTER; mission = "Hipparcos-2", radius = 3u"°", columns = :all,
                            maxrec = 2),
    filtered = esasky -> query(esasky, CENTER; mission = "Hipparcos-2", radius = 10u"°",
                               columns = ["name", "hp_mag"], filters = "hp_mag" => <(8)),
    renamed = esasky -> query(esasky, FORNAX; mission = "Euclid-MER", radius = 0.01u"°", maxrec = 2),
    footprint = esasky -> query(esasky, STAR; mission = "CHEOPS", radius = 0.5u"°"),
    footprints = esasky -> query(esasky, STAR; mission = "CHEOPS", radius = 0.5u"°", columns = :all,
                                 maxrec = 1),
    spectra = esasky -> query(esasky, CENTER; mission = "Herschel", kind = "spectra", radius = 0.5u"°",
                              maxrec = 2),
    sky = esasky -> query(esasky; mission = "Hipparcos-2", columns = ["name", "hp_mag"],
                          filters = "hp_mag" => <(1), maxrec = 3),
    columns = esasky -> columns(esasky, "Gaia-DR3"),
    nomission = esasky -> query(esasky, CENTER; mission = "nosuch", radius = 0.1u"°"),
    both = esasky -> query(esasky, CENTER; mission = "Herschel", radius = 0.1u"°"),
    nocolumn = esasky -> query(esasky; mission = "Hipparcos-2", columns = "nosuch", maxrec = 1),
    oldtable = esasky -> query(esasky, CENTER; mission = "Spitzer", kind = "catalogs", radius = 0.1u"°"),
)
