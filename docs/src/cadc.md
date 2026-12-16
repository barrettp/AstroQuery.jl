# CADC

The [Canadian Astronomy Data Centre](https://www.cadc-ccda.hia-iha.nrc-cnrc.gc.ca/) holds
the observations of many telescopes, among them CFHT, JCMT, Gemini and DAO, and copies of
those of HST, JWST, TESS and others. Its client, [`Cadc`](@ref AstroQuery.Cadc), is part of
AstroQuery. It finds rows of the table of observations, lists the files of those that it
finds, and downloads the public ones.

## Observations

A query asks the table of observations, `ivoa.ObsCore`, for the observations whose
footprint meets the place, so that a wide field is found by an object that lies in it,
whatever its middle. A name alone finds those that meet a circle of 10 arcseconds around the
object:

```julia
using AstroQuery, Unitful

cadc = Cadc()
query(cadc, "M 101"; maxrec = 100)
query(cadc, "M 101"; radius = 0.01u"°", filters = "obs_collection" => "CFHT",
      columns = ["obs_id", "instrument_name", "t_exptime", "obs_publisher_did"])
query(cadc, "M 101"; width = 0.1u"°", height = 0.05u"°", maxrec = 20)
```

The rows are in no particular order, and the usual columns are the collection
(`obs_collection`), `instrument_name`, `obs_id`, `target_name`, `s_ra` and `s_dec`,
`dataproduct_type`, `calib_level`, the start (`t_min`, a Modified Julian Date) and
`t_exptime` in seconds, the band (`em_min` and `em_max`, wavelengths in metres),
`obs_release_date` and `obs_publisher_did`. Ask for others with `columns`, or for all of
them with `columns = :all`. `columns(cadc)` lists the 33 columns of the table, with their
units.

!!! note "A large archive"
    The table holds tens of millions of rows. A popular place has many thousands of them, so
    narrow a query with `filters` or `maxrec`. A query with `distinct = true` of a wide
    place has to read them all, and may take some minutes.

## Collections and filters

`collections` lists the collections, with the number of rows that each has, and a filter of
`obs_collection` chooses among them:

```julia
collections(cadc)
query(cadc, "M 101"; radius = 0.05u"°", maxrec = 50,
      filters = ["obs_collection" => ["CFHT", "JCMT"], "t_exptime" => >(600)])
```

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `>(600)`. They also work anywhere in the sky,
where a query needs filters or a `maxrec`:

```julia
query(cadc; filters = ["obs_collection" => "JCMT", "target_name" => "M101"], maxrec = 100)
```

## Files

`products` lists the files of observations, with their size, as a result that has the column
`obs_publisher_did`, or an identifier, or a vector of them:

```julia
found = query(cadc, "M 101"; radius = 0.01u"°", filters = "obs_collection" => "CFHT",
              maxrec = 5)
files = products(cadc, found)
files = products(cadc, "ivo://cadc.nrc.ca/CFHT?1303024/1303024p")
files.semantics        # "#this", "#preview", "#thumbnail", "#auxiliary"
files.content_length   # in bytes
```

The data of an observation are the files marked `#this`. `download` gets files, one into a
path, or several into a folder, each under its own name:

```julia
data = files.access_url[files.semantics .== "#this"]
download(cadc, data[1], "image.fits.fz")
download(cadc, String.(data), "cadc")          # into a folder
download(cadc, files, "cadc")                  # everything, previews too
```

There is no login yet, so what is still proprietary cannot be had: `products` leaves such
files out, with a warning. `obs_release_date` says when an observation is released. CADC
cannot list the files of every collection that it holds a record of; those give a warning
and no rows.

## ADQL and jobs

What these cannot say is written in ADQL for the [TAP service](vo.md) of CADC, which can
also run a query as a job, to be fetched when it is done. Beside `ivoa.ObsCore` it has the
tables of CADC's own model, such as `caom2.Observation` and `caom2.Plane`, with the proposal
and much else of an observation:

```julia
tap = AstroQuery.VO.TAPService(cadc)
query(tap, "SELECT TOP 5 observationID, proposal_pi FROM caom2.Observation " *
           "WHERE collection = 'JCMT'")

job = submit(cadc, "SELECT TOP 100 obs_id FROM ivoa.ObsCore WHERE obs_collection = 'JCMT'")
result = fetch(job)
```

## Settings

Choose other addresses with `Cadc(mirrors = ..., links = ...)`, or for good with the
preferences `cadc` and `cadclinks`.

## Not there yet

Logins, for proprietary data; cutouts made by CADC's services; and the packages that hold
all files of an observation in one.

## Reference

```@docs
AstroQuery.Cadc
AstroQuery.queryobject(::AstroQuery.Cadc, ::String)
AstroQuery.queryregion(::AstroQuery.Cadc, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Cadc)
AstroQuery.collections(::AstroQuery.Cadc)
AstroQuery.columns(::AstroQuery.Cadc)
AstroQuery.products(::AstroQuery.Cadc, ::Any)
AstroQuery.submit(::AstroQuery.Cadc, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Cadc)
Base.download(::AstroQuery.Cadc, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Cadc, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
