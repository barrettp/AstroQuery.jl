# Las Cumbres Observatory

[Las Cumbres Observatory](https://lco.global/) (LCO) runs a network of robotic telescopes at
seven sites in both hemispheres: 0.4 m, 1 m and 2 m telescopes that take images and, with
FLOYDS on the 2 m ones, spectra. Its [archive](https://archive.lco.global/) holds every frame
that the network has taken, over 45 million. Its client, [`Lco`](@ref AstroQuery.Lco), is part
of AstroQuery.

The archive is searched without a login, so only public frames can be had: calibrations, and
the frames of programs after their proprietary period, usually a year.

## Frames of a place

`query` finds the frames that cover an object, or that overlap a circle or a rectangle, the
newest first:

```julia
using AstroQuery, Unitful

lco = Lco()
frames = query(lco, "M 31"; level = 91, calibrations = false)
query(lco, "47 Tuc"; radius = 0.3u"°", site = "cpt", start = "2024-01-01")
query(lco, "M 31"; width = 0.5u"°", height = 0.5u"°", filter = "V")
```

A frame is the field of a camera, often a degree across, so a frame that is found has the
object somewhere in it; its `ra` and `dec` are the middle of the field. A circle is a polygon of
32 corners for the archive, and a region has to be less than 180° across, short of the poles
and not across the right ascension of 12 hours.

Each row of the result is one frame, with the columns `id`, `basename`, the `time` (UTC, as a
text) and `mjd` of the exposure, `ra` and `dec` in degrees, the `target` that the observer
gave, the `instrument`, `site` and `telescope`, the `filter` (the optical element, or `air` of
a spectrograph), the `type` (`EXPOSE`, `SKYFLAT`, `BIAS`, `ARC`, `GUIDE`, ...), the `exposure`
in seconds, the `level` of processing, the `proposal`, the `public` day, the `observation` and
`request` that it belongs to, its `filename` and its `url`.

A frame is in the archive as it was taken (`level` 0) and, for most cameras, calibrated by the
pipeline of LCO (`level` 91), so a search that does not give a `level` finds both. The archive
does not say how many frames match a query, so a result does not tell it either.

## Frames by time and instrument

Without a place, `query` takes the other keywords alone:

```julia
query(lco; site = "ogg", instrument = "en06", level = 91, start = "2026-12-01", stop = "2026-12-02")
```

The keywords `start` and `stop` take a `Date`, a `DateTime` or a text. `instrument`, `site`,
`telescope`, `proposal`, `filter` and `type` are as the archive keeps them, with their case:
sites are `"ogg"`, `"coj"`, `"lsc"`, `"cpt"`, `"elp"`, `"tfn"` and `"tlv"`, and `target` is
the name from the header, in any case. `oldest = true` gives the oldest first.

At most `maxrec` frames come back, 1000 unless asked otherwise, and no more than 10 000 can be
had without a login; a result that was cut short is returned with a warning, and
[`istruncated`](@ref) is then `true`. A page has 100 frames, so a long list takes several
requests, each of a few seconds.

## Files

`download` gets the files of frames, from their ids or from a result:

```julia
download(lco, frames.id[1:2], "lco")
download(lco, 100925922, "flat.fits.fz")
```

The address in the `url` column is signed by the archive and runs out in two days, so
`download` asks the archive for a new one. The files are FITS files compressed in tiles
(`.fits.fz`), which most FITS readers open as they are. A file that is there is kept, unless
`overwrite = true`.

## Settings

The address is that of `servers("lco")`. Choose another with `Lco(mirrors = ...)`, or for
good with the preference `lco`. Answers are not cached, as frames arrive all the time.

## Not there yet

A login, for the frames that are still proprietary and for larger lists; the thumbnails; the
reduced data of the BANZAI pipeline by name; and the `Request` interface of the Observation
Portal, with which observations are asked for.

## Reference

```@docs
AstroQuery.Lco
AstroQuery.queryobject(::AstroQuery.Lco, ::String)
AstroQuery.queryregion(::AstroQuery.Lco, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Lco)
Base.download(::AstroQuery.Lco, ::Integer, ::AbstractString)
Base.download(::AstroQuery.Lco, ::AbstractVector{<:Integer}, ::AbstractString)
```
