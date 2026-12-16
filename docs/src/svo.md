# SVO filters

The [Filter Profile Service](https://svo2.cab.inta-csic.es/theory/fps/) of the Spanish
Virtual Observatory (SVO) holds the filters of telescopes and instruments, with their zero
points and transmission curves. Its client, [`Svo`](@ref AstroQuery.Svo), is part of
AstroQuery. The service asks that those who publish what they got from it acknowledge it.

```julia
using AstroQuery, Unitful

svo = Svo()
passbands(svo; facility = "2MASS")                   # one row for each filter
band = query(svo, "2MASS/2MASS.J")                   # one row: the properties of a filter
curve = transmission(svo, "2MASS/2MASS.J")           # Wavelength (Å) and Transmission
```

## Searching

`passbands` gives the filters that meet all of the conditions given: the `facility`, the
`instrument`, the photometric `system`, and ranges of the effective `wavelength` and of the
effective `width`, with units of length. At least one condition is needed, and a search that
nothing meets gives no rows. The service does not mind the case of the names.

```julia
passbands(svo; facility = "JWST", instrument = "NIRCam")
passbands(svo; wavelength = (1.2u"μm", 1.3u"μm"))
passbands(svo; facility = "HST", width = (0u"nm", 2u"nm"))
```

A search of a wide range of wavelengths without other conditions finds thousands of filters.

## One filter

A filter is named `Facility/Instrument.Band`, as the column `filterID` of a search says.
`query` gives its properties and `transmission` its curve. Both take the magnitude system of
the zero point, `magsystem`: `"Vega"`, `"AB"` or `"ST"`.

```julia
only(query(svo, "2MASS/2MASS.J"; magsystem = "AB").ZeroPoint)    # 3631.0 (Jy)

curve = transmission(svo, "2MASS/2MASS.J")
curve.Wavelength, curve.Transmission
AstroQuery.VOTable.params(curve)                     # the properties of the filter
```

A value that the service does not say, such as the instrument of a filter of 2MASS, is
`missing`. The units are those of the columns, as `AstroQuery.VOTable.fields` gives them.

## Settings

Choose another address with `Svo(mirrors = ...)`, or for good with the preference `svo`.

## Not there yet

The lists of facilities, instruments and photometric systems, and synthetic photometry from
a curve and a spectrum.

## Reference

```@docs
AstroQuery.Svo
AstroQuery.passbands(::AstroQuery.Svo)
AstroQuery.queryobject(::AstroQuery.Svo, ::String)
AstroQuery.transmission(::AstroQuery.Svo, ::Any)
```
