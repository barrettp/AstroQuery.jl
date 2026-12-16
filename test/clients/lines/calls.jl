# The queries of the tests, shared with `record.jl`, which records the answers of CDMS and of
# the catalogue of JPL to them.

using AstroQuery, Unitful

const BAND = (100u"GHz", 400u"GHz")

const CALLS = (
    species = () -> catalogs(Cdms()),
    lines = () -> query(Cdms(), "CO"; frequency = BAND),
    methanol = () -> query(Cdms(), "CH3OH"; frequency = (96.7u"GHz", 96.8u"GHz")),
    every = () -> query(Cdms(); frequency = (115.27u"GHz", 115.28u"GHz"), minintensity = -6),
    none = () -> query(Cdms(), 28503; frequency = (1u"GHz", 1.001u"GHz")),
    jplspecies = () -> catalogs(JplSpec()),
    jpllines = () -> query(JplSpec(), "CO"; frequency = BAND),
    isotopes = () -> query(JplSpec(), [29001, 28001]; minintensity = -4),
)
