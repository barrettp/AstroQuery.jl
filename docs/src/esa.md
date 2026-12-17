# ESA

The science archives of the [European Space Agency](https://www.cosmos.esa.int/) hold the
data of its missions. The client, [`Esa`](@ref AstroQuery.Esa), is part of AstroQuery. It
asks the archive of one mission, chosen by its name: `"hubble"` for the Hubble Space
Telescope, `"euclid"` for Euclid, `"xmm"` for XMM-Newton, or `"integral"` for INTEGRAL. It
finds the observations by place, the catalogues of the missions by place or by what the
rows hold, lists the tables and their columns, and downloads the files of the observations
that are public.

```julia
using AstroQuery, SkyCoords, Unitful

hubble = Esa("hubble")
euclid = Esa("euclid")
xmm = Esa("xmm")
integral = Esa("integral")
```

The archives of the other missions are not here yet.

## Observations

A query asks the table of observations of the mission for the rows whose footprint meets the
place, nearest first. That of Hubble and Euclid is `ivoa.ObsCore`; for the others see
[XMM-Newton](@ref) and [INTEGRAL](@ref). The rows have the column `dist`, the distance in
degrees of the position of the row from the middle of the place. A name alone finds those that meet a circle of 10
arcseconds around the object:

```julia
query(hubble, "M 51")
query(hubble, "M 51"; radius = 0.05u"°", columns = ["obs_id", "instrument_name"], maxrec = 20)
query(hubble, "M 51"; width = 0.1u"°", height = 0.05u"°", maxrec = 20)
```

A row is a product of an observation, so an observation has several rows, one for each level
of calibration, and the rows are many. Mind that a place has often been observed again and
again. The usual columns of Hubble are `obs_id`, `target_name`, `s_ra`, `s_dec`,
`instrument_name`, `dataproduct_type`, `calib_level`, `em_min` and `em_max` (in metres),
`t_exptime` (in seconds), `obs_release_date` and `access_url`. Those of Euclid are
`file_name`, `obs_collection` (the release that holds the file, `dr1` or `q1`, or `sedm`
for data that are not public), `s_ra`, `s_dec`, `instrument_name`, `filter`,
`dataproduct_type`, `calib_level` and `access_url`. Ask for others with `columns`, or for all
of them with `columns = :all`. `columns(hubble)` lists the 39 columns of the table with their
descriptions.

```julia
query(euclid, ICRSCoords(deg2rad(267.9), deg2rad(67.2)); radius = 0.05u"°", maxrec = 10)
```

## XMM-Newton

The observations of XMM-Newton are in `xsa.v_public_observations`, a row for each
observation that is public. A place is searched by the field of view of the observations, a
circle of a quarter of a degree around where the telescope pointed, so that a query of an
object finds the observations that may hold it, also those that were aimed elsewhere:

```julia
query(xmm, "Crab"; maxrec = 10)
query(xmm; filters = "target" => "Crab", columns = ["observation_id", "start_utc", "duration"],
      maxrec = 10)
```

The usual columns are `observation_id`, `target`, `ra`, `dec`, `revolution`, `start_utc`,
`end_utc`, `duration` (in seconds), `with_science` and `access_url`. The archive has no
addresses in its table, so the client makes `access_url` of the `observation_id`; `filters`
cannot use it.

The catalogues of the archive are searched like any other table,
such as `xsa.v_epic_source_cat`, the serendipitous sources of the X-ray cameras, and
`xsa.v_om_source_cat`, those of the optical monitor. A source may have several rows, one for
each time it was seen.

```julia
query(xmm, "Crab"; radius = 0.1u"°", catalog = "xsa.v_epic_source_cat",
      columns = ["iauname", "ra", "dec"], maxrec = 10)
```

## INTEGRAL

The observations of INTEGRAL, the gamma-ray observatory, are in `ivoa.obscore`, a row for
each. Its instruments see a wide part of the sky: a place is searched by a circle of 12
degrees around where the satellite pointed, so that a query finds every observation that may
hold the object, many of them aimed far from it, the nearest first:

```julia
query(integral, "Cyg X-1"; maxrec = 10)
query(integral; filters = "target_name" => "Crab", columns = ["obs_id", "t_min", "t_exptime"],
      maxrec = 10)
```

The usual columns are `obs_id`, `target_name`, `s_ra`, `s_dec`, `instrument_name`, `t_min`
(a modified Julian date), `t_exptime` (in seconds), `obs_release_date`, `access_estsize` (in
kilobytes) and `access_url`. The other tables of the archive, such as the catalogue of
sources `ila.cat_source` or the pointings `ila.science_window`, are searched by their
columns `ra` and `dec`:

```julia
query(integral, "Crab"; radius = 1u"°", catalog = "ila.cat_source",
      columns = ["name", "ra", "dec"])
```

## Filters, and the whole table

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `>(600)`. They also work anywhere in the sky,
where a query needs filters or a `maxrec`, as the table of Hubble holds millions of rows:

```julia
query(hubble; filters = ["instrument_name" => "ACS/WFC", "calib_level" => 3],
      columns = ["obs_id", "target_name"], maxrec = 10)
```

`maxrec` is the most rows that are asked for. A result that was cut short is returned with a
warning, and [`istruncated`](@ref AstroQuery.istruncated) is then `true`.

## Catalogues and other tables

`catalog` chooses another table, and `catalogs` lists them, with the words that find one, and
the schema:

```julia
catalogs(euclid; words = "photo z")
catalogs(hubble; schema = "hsc")
columns(euclid, "q1.mer_catalogue")
```

A place can be searched in any table that has a position: the archive marks the columns of
it, such as `right_ascension` and `declination` of `q1.mer_catalogue`, and the client finds
them. The rows are those in a circle or a rectangle, nearest first:

```julia
field = ICRSCoords(deg2rad(267.9), deg2rad(67.2))
query(euclid, field; radius = 0.005u"°", catalog = "q1.mer_catalogue",
      columns = ["object_id", "right_ascension", "declination"], maxrec = 10)
query(hubble, ICRSCoords(deg2rad(83.633), deg2rad(22.014)); radius = 0.01u"°",
      catalog = "hsc.hubble_sc", columns = ["match_ra", "match_dec"], maxrec = 5)
```

Euclid has some 190 tables of the releases `q1` and `dr1`, the catalogues of the sources
with their morphology and photometric redshifts among them; Hubble has the tables of its
archive (`ehst`), the Hubble Source Catalogue (`hsc`) and the Hubble Catalogue of Variables
(`hcv`). A table with no position, such as `ehst.target`, is asked with `filters` only.

## Files

A row of the observations has the address of its file in `access_url`. `download` gets one
file into a path:

```julia
found = query(hubble, "M 51"; columns = ["obs_id", "calib_level", "access_url"], maxrec = 5)
download(hubble, found.access_url[1], "observation.zip")
```

The files of Hubble are a zip archive for each observation, which the server names itself, so
download them one by one into paths of your own. The files of Euclid are FITS files whose
address names them, and are downloaded into a folder under their names:

```julia
found = query(euclid, field; radius = 0.05u"°", columns = ["file_name", "obs_collection", "access_url"],
              filters = ["obs_collection" => "dr1"], maxrec = 3)
download(euclid, found, "euclid")       # everything: mind the size
```

The `access_url` of XMM-Newton gets all the data of an observation in a tar archive, which may
be hundreds of megabytes. The address takes more to get less, as the
[data service](https://nxsa.esac.esa.int/nxsa-web/) of XMM-Newton says, such as the products
of one instrument:

```julia
found = query(xmm, "Crab"; maxrec = 1)
download(xmm, found.access_url[1] * "&level=PPS&instname=OM", "optical.tar")
```

The `access_url` of INTEGRAL gets all the data of an observation in a zip archive, which may
be gigabytes; `access_estsize` says about how many kilobytes:

```julia
found = query(integral, "Crab"; columns = ["obs_id", "access_estsize", "access_url"], maxrec = 1)
download(integral, found.access_url[1], "integral.zip")
```

Mind the size: a mosaic of Euclid is hundreds of megabytes. There is no login, so the data
that are not yet public cannot be had.

## ADQL and jobs

What these cannot say is written in ADQL for the [TAP service](vo.md) of the archive, which
can also run a query as a job, to be fetched when it is done:

```julia
tap = AstroQuery.VO.TAPService(hubble)
query(tap, "SELECT TOP 5 obs_id, target_name FROM ivoa.ObsCore")

job = submit(hubble, "SELECT TOP 100 obs_id FROM ivoa.ObsCore WHERE target_name = 'M51'")
result = fetch(job)
```

## Settings

The addresses of the TAP services are those of `servers("hubble"; kind = "tap")`, and
likewise for `"euclid"`, `"xmm"` and `"integral"`. Choose others with `Esa("hubble"; mirrors = ...)`, or for
good with the preferences `hubble`, `euclid`, `xmm` and `integral`. A query can take a while, and the client
waits for up to five minutes for the answer. The servers of ESA sometimes answer with
status 408 when a connection that they had let go of is used, and the request is then made
again.

## Not there yet

The other missions, the light curves, spectra and mosaics of INTEGRAL, the cutouts of Euclid, the spectra and the other products that have
a service of their own, and the data that need a login. The catalogues, observations and
spectra that the portal ESASky shows, of these missions and many others, are asked by place
with [`Esasky`](@ref AstroQuery.Esasky), see [ESASky](esasky.md).

## Reference

```@docs
AstroQuery.Esa
AstroQuery.queryobject(::AstroQuery.Esa, ::String)
AstroQuery.queryregion(::AstroQuery.Esa, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Esa)
AstroQuery.catalogs(::AstroQuery.Esa)
AstroQuery.columns(::AstroQuery.Esa)
AstroQuery.submit(::AstroQuery.Esa, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Esa)
Base.download(::AstroQuery.Esa, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Esa, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
