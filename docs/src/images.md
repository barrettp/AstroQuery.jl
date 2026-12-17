# IRSA images

IRSA, the NASA/IPAC Infrared Science Archive, holds the images of many surveys and missions:
2MASS, WISE and NEOWISE, Spitzer, Herschel, Planck, GALEX, SPHEREx and Euclid, among
more than a hundred collections. [`IrsaImages`](@ref AstroQuery.IrsaImages) finds the files that
cover a place, with the IVOA protocol Simple Image Access, version 2, which IRSA recommends
for new programs, and gets them. The catalogues of IRSA are those of the client
[`Irsa`](irsa.md).

## The collections

`collections` lists them, with a line of description and a link to the documentation of each:

```julia
using AstroQuery, Unitful

images = IrsaImages()
collections(images)
```

## Files that cover a place

`query` takes an object or coordinates, with a radius, or a width and a height, as the other
clients do. Without a radius, the place is a circle of 10 arcseconds. The table has a row for
each file, and the same columns, those of the ObsCore standard, for all the collections:

```julia
found = query(images, "M 81"; collection = "wise_allwise", format = "image/fits")
found.energy_bandpassname, found.access_url
```

The files are the calibrated images, and also the masks, the maps of coverage and uncertainty,
and tables, of which `dataproduct_subtype` and `access_format` say which is which. The columns
to look at are:

| Column | Holds |
|:--|:--|
| `obs_collection`, `facility_name`, `instrument_name` | where the file comes from |
| `energy_bandpassname`, `em_min`, `em_max` | the band, and its wavelengths in m |
| `t_min`, `t_max`, `t_exptime` | when, in MJD, and for how long, in s |
| `calib_level` | 0 for raw data, up to 4 for analysis products |
| `s_ra`, `s_dec`, `s_region`, `s_fov`, `s_pixel_scale` | where, and how large |
| `access_url`, `access_format`, `access_estsize` | the file, its type and its size in kB |

A query can be limited with keywords, all of which are optional:

- `collection`, one or a list.
- `calibration`, a level or a list of them.
- `band`, a wavelength or a `(from, to)` pair of lengths, such as `(2u"μm", 5u"μm")`: the files
  that cover it.
- `exposure`, a time or a pair of times, and `time`, an MJD or a pair of them.
- `instrument`, `facility` and `target`, one name or a list.
- `format`, the type of the file.
- `maxrec`, the most rows that are asked for. A result that was cut short has a warning, and
  `istruncated` is then `true`.

```julia
query(images, "M 81"; collection = ["wise_allwise", "twomass_allsky"],
      band = (2u"μm", 5u"μm"), format = "image/fits")
```

A query without a place needs at least one limit, because the archive holds nearly a billion
records. One that has no rows because no collection has the name given, as one with a
misspelling, throws an [`InvalidQuery`](@ref AstroQuery.InvalidQuery) that says so; a place
without images gives an empty table.

## Getting the files

`download` gets a file by its `access_url`, or the files of a result into a folder:

```julia
download(images, found, "m81")
```

Everything in the table is got, so limit it first, by `format` or `calibration`: a mosaic of
WISE is tens of megabytes, and the tables of artifacts are larger. A file that is there is
kept, and a download that stopped is taken up again, as for [`download`](@ref
Base.download(::AstroQuery.Request, ::AbstractString)). What is listed twice is got once.

## Settings

The address is that of `servers("irsa"; kind = "sia")`. Choose another with
`IrsaImages(mirrors = ...)`, or for good with the preference `irsa`. The answers are
[cached](cache.md); the files are not.

IRSA asks that the data of its collections be cited as their documentation, which
`collections` links, says.

## Not there yet

Cutouts of the images, which IRSA makes for a list of files; the spectra of its collections,
asked in the same way through Simple Spectral Access; and searches of many positions at once,
for which the service takes a table.

## Reference

```@docs
AstroQuery.IrsaImages
AstroQuery.queryobject(::AstroQuery.IrsaImages, ::String)
AstroQuery.query(::AstroQuery.IrsaImages)
AstroQuery.collections(::AstroQuery.IrsaImages)
Base.download(::AstroQuery.IrsaImages, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.IrsaImages, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
