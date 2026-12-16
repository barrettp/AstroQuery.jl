# CDS: HiPS images and MocServer

Two services of the [CDS](https://cds.unistra.fr) are about the surveys of the sky in
[HiPS](https://aladin.cds.unistra.fr/hips/), the tiles that Aladin shows. Their clients are
part of AstroQuery:

- [`Hips`](@ref AstroQuery.Hips) cuts an image of any place and size out of a survey, with
  the [hips2fits](https://alasky.cds.unistra.fr/hips-image-services/hips2fits) service.
- [`MocServer`](@ref AstroQuery.MocServer) says which sets of data cover a place: the
  catalogues of VizieR, surveys and cubes, some 40,000 in all.

## Images

`catalogs` lists the surveys, more than a thousand, by words of their names and titles, or by
their part of the spectrum:

```julia
using AstroQuery, Unitful

hips = Hips()
catalogs(hips; words = "2MASS")
catalogs(hips; regime = "UV")
```

The `catalog` of a survey is its name. `imagelist` writes down the addresses of images, one
for each survey, without fetching them, and `download` gets them:

```julia
data = imagelist(hips, "M 51"; survey = ["CDS/P/DSS2/red", "CDS/P/2MASS/J"], radius = 0.1u"°")
download(hips, data, "images")          # CDS-P-DSS2-red.fits and CDS-P-2MASS-J.fits
```

The image is a square that holds the circle of the `radius`, or a rectangle of a `width` and a
`height`, 0.2° on a side unless one of these is given. It has 300 pixels along its longer side
unless `pixels` says otherwise, and the pixels are square. The `format` is `"fits"`, or
`"jpg"` or `"png"`, in which a color survey is in color:

```julia
data = imagelist(hips, "M 51"; survey = "CDS/P/DSS2/color", width = 1u"°", height = 0.5u"°",
                 pixels = 1000, format = "jpg")
download(hips, data.access_url[1], "m51.jpg")
```

The `projection` is that of the tangent plane, `"TAN"`, which holds less than 180°; choose one
such as `"AIT"` for the whole sky. A place that a survey does not cover gives an empty image.

## Which data cover a place

```julia
moc = MocServer()
query(moc, "M 31")
query(moc, "M 31"; type = "image", words = "galex")
query(moc, "Crab"; radius = 5u"°", intersect = :covers)
```

A query gives the sets of data that have something in a circle around the object, 10
arcseconds in radius unless another is given. `intersect = :covers` asks for those that have
all of the circle, and `:enclosed` for those that lie within it. The table has the `id`,
`title`, `type`, `regime`, `category` and, for a catalogue, the number of `rows`. A catalogue
of VizieR has its name there after `CDS/`, such as `CDS/I/355/gaiadr3`, and can be asked with
the [VizieR client](vizier.md).

Without a place, a query asks for sets of data by their `type` or by `words`:

```julia
query(moc; words = "supernova remnant", type = "catalog", maxrec = 20)
```

A place often has a thousand sets of data and more, so a query can take a little while. With
a place the words are found whatever their case. Without one the MocServer looks for them,
and only as they are written, in lower case, in capitals or capitalized: `"galex"` finds
`GALEX`, but `"panstarrs"` does not find `PanSTARRS`.

## Settings

The addresses are those of `servers("hips2fits")` and `servers("mocserver")`. Choose others
with `Hips(mirrors = ..., registry = ...)` or `MocServer(mirrors = ...)`, or for good with the
preferences `hips2fits` and `mocserver`.

## Not there yet

The coverage maps (MOC) themselves, rectangles in the MocServer, searches by time or
frequency, images of a given WCS or in galactic coordinates, and the scaling of JPEG and PNG
images. The cross-match service of the CDS, X-Match, is not here either.

## Reference

```@docs
AstroQuery.Hips
AstroQuery.catalogs(::AstroQuery.Hips)
AstroQuery.imagelist(::AstroQuery.Hips, ::Any)
Base.download(::AstroQuery.Hips, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Hips, ::AstroQuery.Result, ::AbstractString)
AstroQuery.MocServer
AstroQuery.queryobject(::AstroQuery.MocServer, ::String)
AstroQuery.queryregion(::AstroQuery.MocServer, ::AstroQuery.Cone)
AstroQuery.query(::AstroQuery.MocServer)
```
