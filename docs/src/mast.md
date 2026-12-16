# MAST

[MAST](https://archive.stsci.edu/), the Mikulski Archive for Space Telescopes at STScI,
holds the data of HST, JWST, TESS, Kepler and other missions. Its client,
[`Mast`](@ref AstroQuery.Mast), is part of AstroQuery. It finds observations, lists their
files and downloads them. It also searches the catalogues that MAST holds, such as the TESS
Input Catalog, Gaia, Pan-STARRS and the Hubble Source Catalog, and the records of single
missions, such as Hubble and JWST. And it cuts images out of those of TESS, Hubble and
deep fields.

!!! note "Public data, and a slow service"
    There is no login yet, so only public data can be had. MAST can take minutes over a
    query, above all over a large circle, so the client gives each one 300 seconds or
    more.

## Observations

```julia
using AstroQuery, Unitful

mast = Mast()
query(mast, "M 101"; radius = 0.02u"°")      # what has observed this place
query(mast, "M 101")                         # within 0.2°, which takes longer
```

The answer is an [`AstroQuery.Result`](@ref), a row for each observation whose footprint
reaches into the circle. MAST has no search of a rectangle.

`filters` narrows the search. Each is a column and what it may hold: a value, a list of
values, or a `(from, to)` pair of numbers. Without a target, they search the whole archive:

```julia
found = query(mast, "M 101"; radius = 0.02u"°", filters = "obs_collection" => "JWST")

query(mast; filters = ["obs_collection" => "JWST",
                       "instrument_name" => ["NIRCAM/IMAGE", "MIRI/IMAGE"],
                       "t_min" => (59800, 59801)])              # a Modified Julian Date
```

A query is given at most 50 000 rows, or `maxrec`. A result with that many is returned with a
warning, and `istruncated` is then `true`.

## Catalogues

MAST holds catalogues of sources besides its observations. Ask one of them with `catalog`,
by a name or a place:

```julia
query(mast, "TOI-700"; catalog = "tic", radius = 0.01u"°")      # the TESS Input Catalog
query(mast, "M 101"; catalog = "gaiadr3")                      # within 10 arcseconds
query(mast, ICRSCoords(deg2rad(83.633), deg2rad(22.014)); catalog = "ps1dr2",
      width = 0.02u"°", height = 0.01u"°", columns = ["objid", "rmeanpsfmag"],
      filters = "rmeanpsfmag" => <(20), maxrec = 100)
```

The rows come nearest first, with the column `dist`, the distance in degrees from the middle
of the place. `filters` and `columns` are as in the other clients: a value, a list of values,
a `(from, to)` pair of numbers or a comparison, and `:usual`, `:all` or names of columns.
Without a place, a query needs `filters` or a `maxrec`:

```julia
query(mast; catalog = "tic", filters = "id" => 261136679)
```

A `catalog` is a collection, which has a table that is asked unless another is named, or a
collection and a table of it, such as `"ps1dr2.dbo.StackObjectThin"`. The collections are
`"tic"`, `"gaiadr3"`, `"ps1dr2"`, `"ps1dr1"`, `"hsc"`, `"hscv2"`, `"skymapperdr4"`,
`"3dhst"`, `"candels"`, `"deepspace"`, `"goods"`, `"ullyses"`, `"classy"` and
`"mast_catalogs"`. `catalogs` lists them and their tables, and `columns` the columns:

```julia
catalogs(mast)
catalogs(mast; collection = "ps1dr2", words = "stack")
columns(mast, "tic")
```

!!! note "What MAST can search by place"
    The services of the large catalogues can search by place only in the tables that they
    have indexed, among them the usual tables, and answer others with an error. For the
    other collections the client asks for ranges of right ascension and declination and
    leaves out what is outside the place. The TESS Input Catalog is too large for either, so
    the portal of MAST finds its stars in the place, up to 10 000 of them, and the rows are
    then asked for by their identifiers. The services do not sort by distance: a result that
    was cut short at `maxrec` rows is not necessarily of the nearest ones.

## Missions

Some missions have records of their own, with many more columns than the observations of
MAST: the gratings and apertures of Hubble, the exposure types of JWST, the targets of IUE.
`missions` lists them. Ask one with `mission`, by a name or a place:

```julia
query(mast, "M 101"; mission = "hst")                        # within 3 arcminutes
query(mast, "M 101"; mission = "jwst", radius = 0.1u"°",
      filters = "instrume" => "MIRI", maxrec = 100)
query(mast; mission = "hst", filters = ["sci_pep_id" => 8591,
                                        "sci_actual_duration" => >=(500)])
```

The missions are `"hst"`, `"jwst"`, `"iue"`, `"roman"`, `"ullyses"` and `"classy"`. A
search of a place reaches 30 arcminutes at most, and there is none of a rectangle. Its rows
come nearest first, with the column `ang_sep`, the distance in arcminutes. Without a place,
a query needs `filters` or a `maxrec`.

A filter holds a value, a list of values, a `(from, to)` pair or a comparison such as
`<(16)`, `<=`, `>` or `>=`. A value may be a date. In text, `*` stands for any characters,
and a leading `!` leaves out what follows. A value cannot hold a comma, as MAST reads one
as a list.

`columns` takes `:usual`, the default, `:all` or names. The column that names a data set,
such as `sci_data_set_name` of Hubble, is always selected. The columns of a mission are
listed with what they hold:

```julia
columns(mast; mission = "hst")
```

The files of data sets are listed by [`products`](@ref), from a result of a query or the
names of data sets, and `download` takes the table:

```julia
found = query(mast, "M 101"; mission = "iue", radius = 0.05u"°", maxrec = 2)
files = products(mast, found; mission = "iue")
download(mast, files.dataURI[1:1], "data")
```

## Cutouts

MAST cuts images of any size out of the full-frame images of TESS, the mosaics of Hubble and
those of deep fields. `imagelist` writes down the addresses of cutouts, and `download` cuts
and fetches them:

```julia
tess = imagelist(mast, "TOI-700"; survey = "tess", pixels = 5, sector = 1)
download(mast, tess, "images")                 # a target pixel file for each sector

hubble = imagelist(mast, "M 101"; survey = "hst", radius = 1u"°" / 3600)
download(mast, hubble, "images")               # an image for each filter
```

- `survey`: `"tess"`, `"hst"` or `"deep"`.
- The size: `radius`, for a square that holds the circle; `width` and `height`; or `pixels`,
  a number or `(width, height)`. A pixel of TESS is 21 arcseconds wide, so ask for a small
  cutout of it.
- `sector`: with `"tess"`, the sector or sectors to cut from. Without it, there is a row for
  each sector that saw the place, which `sector` of the result says.
- `field`: with `"deep"`, one field, by the name that MAST gives it, such as
  `"candels_gn_60mas"`.

Each cutout comes as a zip file, which `download` unpacks: the folder then holds the FITS
files, and the paths of these are returned. A file that is there is kept. To keep the zip
file, give one address and a path: `download(mast, tess.access_url[1], "cutout.zip")`.

A place that Hubble or a deep field did not see is found out only when it is downloaded,
and is a [`RemoteServiceError`](@ref AstroQuery.RemoteServiceError). The service of the deep
fields can take a minute to answer.

## Data products

[`products`](@ref) lists the files of observations, given as a result of a query, an `obsid`
or a vector of them:

```julia
files = products(mast, found.obsid[1:2])
science = files.dataURI[isequal.(files.productType, "SCIENCE")]
```

Files that several observations share are listed too: `parent_obsid` is the observation
that was asked for, and `obsID` the one that a file belongs to.

## Downloads

```julia
download(mast, science[1], "image.fits")     # one file, to a path
download(mast, science[1:3], "data")        # several, into a folder
```

A file that is there is kept, and a download that stopped is taken up again, as with
[any download](files.md). In a folder the files keep their own names, and two different
files of one name are refused. A whole result of `products` can be given in place of the
URIs, which gets every file that it lists. Look at `sum(skipmissing(files.size))` first, as
it can be many gigabytes.

## Settings

Choose another address with `Mast(mirrors = ...)`, or for good with the preference `mast`.
`Mast(timeout = 30)` gives each answer 30 seconds.

## Not there yet

The addresses of data in the cloud and logins. The searches of TESS and Kepler targets have
no API of this kind, and cutouts of moving targets are not here.

## Acknowledgement

MAST asks that work that used it say so, and cite the data by their DOIs where there are
any; see its [publication guidelines](https://archive.stsci.edu/publishing/).

## Reference

```@docs
AstroQuery.Mast
AstroQuery.queryobject(::AstroQuery.Mast, ::String)
AstroQuery.queryregion(::AstroQuery.Mast, ::AstroQuery.Cone)
AstroQuery.query(::AstroQuery.Mast)
AstroQuery.queryregion(::AstroQuery.Mast, ::AstroQuery.Box)
AstroQuery.catalogs(::AstroQuery.Mast)
AstroQuery.columns(::AstroQuery.Mast, ::Any)
AstroQuery.missions(::AstroQuery.Mast)
AstroQuery.columns(::AstroQuery.Mast)
AstroQuery.imagelist(::AstroQuery.Mast, ::Any)
AstroQuery.products(::AstroQuery.Mast, ::Any)
Base.download(::AstroQuery.Mast, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Mast, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
