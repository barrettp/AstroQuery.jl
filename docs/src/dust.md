# Dust maps

How much the dust of the Milky Way dims and reddens what lies behind it is needed to correct
the brightness of nearly anything outside the Galaxy. The
[Galactic Dust Reddening and Extinction](https://irsa.ipac.caltech.edu/applications/DUST/)
service of IRSA answers that for a place from the maps of Schlegel, Finkbeiner & Davis (1998),
and its client, [`Dust`](@ref AstroQuery.Dust), is part of AstroQuery.

## Values at a place

A place is an object name or coordinates:

```julia
using AstroQuery, Unitful

dust = Dust()
found = query(dust, "M 81")
found = query(dust, parsecoords("148.888 69.065"))
```

The table has a row for each `statistic` of the pixels of the maps within 5′ of the place,
`"mean"`, `"std"`, `"min"` and `"max"`, and one for the `"pixel"` at the place itself, so
`first(found.reddening)` is the mean. Its columns are:

- `reddening`: the color excess E(B-V), in mag, as recalibrated by Schlafly & Finkbeiner (2011);
- `reddeningsfd`: the same as Schlegel et al. (1998) gave it;
- `emission`: the emission of the dust at 100 μm, in MJy/sr;
- `temperature`: the temperature of the dust, in K.

## Extinction in the bands of filters

`extinction` gives the extinction A, in mag, in the bands of some twenty-five filters, among
them those of SDSS, 2MASS, WISE and IRAC:

```julia
bands = extinction(dust, "M 81")
only(bands.extinction[bands.filter .== "SDSS g"])
```

Each row has the `filter`, its effective `wavelength` in μm, the `ratio` of its extinction to
E(B-V) and the `extinction`, after Schlafly & Finkbeiner, and `ratiosfd` and `extinctionsfd`
after Schlegel et al.

## Cutouts of the maps

`imagelist` asks for square cutouts of the three maps around a place and writes down their
addresses, and `download` gets them as FITS files:

```julia
images = imagelist(dust, "M 81"; width = 3u"°")
download(dust, images, "maps")          # reddening.fits, emission.fits and temperature.fits
download(dust, images.access_url[1], "m81-reddening.fits")
```

The map of reddening holds E(B-V) as Schlegel et al. gave it, the `reddeningsfd` of `query`,
not the recalibrated `reddening`, which is 0.86 of it.

A cutout is from 2° to 37.5° on a side, 5° unless `width` or `radius` is given. The service
makes the files for the answer and removes them after a while, so download them soon. A file
that is already there is kept, so give each place a folder of its own.

## Settings

The address is that of `servers("dust")`. Choose another with `Dust(mirrors = ...)`, or for
good with the preference `dust`.

## Not there yet

Several places in one call, and the other choices of the web page, such as positions in
galactic coordinates.

## Reference

```@docs
AstroQuery.Dust
AstroQuery.query(::AstroQuery.Dust, ::Any)
AstroQuery.extinction(::AstroQuery.Dust, ::Any)
AstroQuery.imagelist(::AstroQuery.Dust, ::Any)
Base.download(::AstroQuery.Dust, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Dust, ::AstroQuery.Result, ::AbstractString)
```
