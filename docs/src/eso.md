# ESO

The [Science Archive Facility](https://archive.eso.org/) of the European Southern
Observatory holds the data of the telescopes of La Silla and Paranal, and of APEX: the raw
data, the reduced data products that the instruments' pipelines and the observers have given
back, and the catalogues of surveys such as VHS and UltraVISTA. Its client,
[`Eso`](@ref AstroQuery.Eso), is part of AstroQuery. It finds rows of these tables, lists the
files of a dataset, and downloads those that are public.

## Observations

A query asks `ivoa.ObsCore`, the table of the reduced data products of all the instruments,
for the rows whose footprint meets the place, so that a cube of a field is found by an
object that lies in it, whatever its middle. A name alone finds those that meet a circle of
10 arcseconds around the object:

```julia
using AstroQuery, Unitful

eso = Eso()
query(eso, "Crab")
query(eso, "Crab"; radius = 0.1u"°", columns = ["obs_id", "target_name", "instrument_name"],
      distinct = true)
query(eso, "Crab"; width = 0.2u"°", height = 0.1u"°", maxrec = 20)
```

The result is the nearest first, and the column `dist` is the distance of each from the middle
of the place, in degrees. The usual columns are `obs_id`, `dp_id`, `target_name`, `s_ra` and
`s_dec`, `instrument_name`, `dataproduct_type`, `obs_collection`, `em_min` and `em_max`
(wavelengths in metres), `t_exptime` (seconds), `proposal_id` and `obs_release_date`. Ask
for others with `columns`, or for all of them with `columns = :all`. `columns(eso)` lists
the 55 columns of the table, with their units. The `dp_id` is the identifier of a file of the
archive, which `products` asks for.

!!! note "The data of other observatories"
    `ivoa.ObsCore` holds the products that ESO distributes, which include those of ALMA, so a
    query finds them too. Their `obs_collection` or `instrument_name` tells the telescope.

## Raw data

The raw data of the telescopes are in `dbo.raw`, and those of each instrument in a table of
the schema `ist`, such as `ist.muse`. A place can be searched in `dbo.raw`, in the same way:

```julia
query(eso, "Crab"; catalog = "dbo.raw", radius = 0.1u"°",
      columns = ["dp_id", "object", "instrument", "exposure", "release_date"])
catalogs(eso; schema = "ist")           # the tables of the instruments
columns(eso, "ist.muse")
```

The other tables have no footprint to search by, and a query of a place in one of them throws
an [`InvalidQuery`](@ref AstroQuery.InvalidQuery). Ask them with filters, or in ADQL.

## Filters, and the sky

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of numbers
for a range, or a comparison such as `>(600)`. They also work anywhere in the sky, where a
query needs filters or a `maxrec`:

```julia
query(eso; filters = ["instrument_name" => "MUSE", "dataproduct_type" => "cube"],
      columns = ["dp_id", "target_name"], maxrec = 10)
query(eso; catalog = "ist.muse", filters = "prog_id" => "094.B-0321(A)", columns = "dp_id",
      maxrec = 10)
```

## Catalogues

The catalogues of the observers are the tables of the schema `safcat`, and `catalogs` lists
them, `words` narrowing the list:

```julia
catalogs(eso; words = "vhs")
columns(eso, "safcat.VHS_CAT_V3")
query(eso, "NGC 1313"; catalog = "safcat.VHS_CAT_V3", radius = 0.05u"°",
      columns = ["sourcename", "ra2000", "dec2000"])
```

A catalogue names its position in its own columns, as `ALPHA_J2000` in one and `RA2000` in
another. The client asks ESO which columns they are and uses them. One that marks none is
refused with an [`InvalidQuery`](@ref AstroQuery.InvalidQuery).

!!! note "Circles only"
    The service of the catalogues takes a circle only, and computes no distance. A search of
    a catalogue by a width and a height throws an error, and its rows come in no particular
    order.

## Files

`products` lists the files that belong to datasets, with their size, as a result that has
the column `dp_id`, or an identifier, or a vector of them:

```julia
found = query(eso, "Crab"; columns = ["dp_id", "dataproduct_type"], distinct = true, maxrec = 5)
data = products(eso, found)
data = products(eso, "ADP.2017-05-12T10:03:31.057")
data.semantics        # "#this", "#auxiliary", "#progenitor", ...
data.content_length   # in bytes
```

The `semantics` say what a file is: the dataset itself (`#this`), what goes with it
(`#auxiliary`), the raw files that it was made of (`#progenitor`), and the documentation of
its collection. `download` gets files, one into a path, or several into a folder, each under
the name of its identifier, with `_` in place of its colons:

```julia
download(eso, data.access_url[1], "spectrum.fits")
download(eso, String.(data.access_url[1:2]), "eso")     # into a folder
```

There is no login, so the data that are still proprietary cannot be had: a row has its
`obs_release_date`, or its `release_date` for raw data, and ESO refuses the download of a
file before it. The files of a dataset can be big, so look at `content_length` first.

## ADQL and jobs

What these cannot say is written in ADQL for the [TAP service](vo.md) of the observations, which
can also run a query as a job, to be fetched when it is done:

```julia
tap = AstroQuery.VO.TAPService(eso)
query(tap, "SELECT TOP 5 dp_id, target_name FROM ivoa.ObsCore")

job = submit(eso, "SELECT TOP 100 dp_id, target_name FROM ivoa.ObsCore " *
                  "WHERE instrument_name = 'XSHOOTER'")
result = fetch(job)
```

## Settings

The observations, the catalogues and the DataLink service have an address each. Choose
others with `Eso(mirrors = ..., catalogues = ..., links = ...)`, or for good with the
preferences `eso`, `esocatalogs` and `esolinks`.

## Not there yet

The cutouts of the service of the archive (SODA), the spectra of its simple spectral access
service, and the downloads of proprietary data with a login.

## Reference

```@docs
AstroQuery.Eso
AstroQuery.queryobject(::AstroQuery.Eso, ::String)
AstroQuery.queryregion(::AstroQuery.Eso, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Eso)
AstroQuery.catalogs(::AstroQuery.Eso)
AstroQuery.columns(::AstroQuery.Eso)
AstroQuery.products(::AstroQuery.Eso, ::Any)
AstroQuery.submit(::AstroQuery.Eso, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Eso)
Base.download(::AstroQuery.Eso, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Eso, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
