# The queries of the tests, shared with `record.jl`, which records the answers of the Atomic
# Spectra Database of NIST to them.

using AstroQuery, Unitful

const CALLS = (
    iron = () -> query(Nist(), "Fe II"; wavelength = (500u"nm", 502u"nm")),
    forbidden = () -> query(Nist(), "Fe II"; wavelength = (500u"nm", 502u"nm"), allowed = false),
    vacuum = () -> query(Nist(), "H I"; wavelength = (100u"nm", 130u"nm")),
    several = () -> query(Nist(), "Fe I; Fe II"; wavelength = (500u"nm", 500.5u"nm")),
    none = () -> query(Nist(), "H I"; wavelength = (1u"nm", 2u"nm")),
    hydrogen = () -> levels(Nist(), "H I"),
    unknown = () -> query(Nist(), "Xx IX"; wavelength = (500u"nm", 502u"nm")),
)
