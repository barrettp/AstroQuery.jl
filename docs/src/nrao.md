# NRAO

The archive of the [National Radio Astronomy Observatory](https://data.nrao.edu/) (NRAO)
holds the observations of its radio telescopes, such as the VLA, and of ALMA, as the ObsCore
table of the Virtual Observatory describes them: one row for each product of an observation,
with its position, time, frequency range, the telescope and the project. Its client,
[`Nrao`](@ref AstroQuery.Nrao), is part of AstroQuery. It finds these rows.

!!! note "Observations only"
    The archive gives out no files to a program. Each row names, in `access_url`, the page
    of the NRAO portal where its data can be had, and downloads are done there. The client
    lists what exists and where, and no more.

## Around a place

With a `radius`, or a `width` and a `height`, a query gives the observations whose centre is
in that place around an object or coordinates. A name alone finds those within an arcminute:

```julia
using AstroQuery, Unitful

nrao = Nrao()
query(nrao, "Crab"; columns = ["obs_id", "facility_name", "freq_min"], maxrec = 20)
query(nrao, "M 82"; radius = 0.05u"°", columns = ["obs_id", "target_name", "freq_min"])
query(nrao, parsecoords("83.63 22.01"); width = 0.02u"°", height = 0.01u"°")
```

A table has 41 columns, which `columns(nrao)` lists. Among them are `obs_id`, `target_name`,
`s_ra` and `s_dec`, `t_min` and `t_max` (MJD), `freq_min` and `freq_max` (hertz),
`facility_name`, `instrument_name`, `project_code`, `calib_level` and `access_url`.
The rows are in no particular order, as the database of NRAO cannot give the distance.

## Filters, and the sky

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `>(1)`. Anywhere in the sky a query needs
filters or a `maxrec`:

```julia
query(nrao, "M 82"; radius = 0.1u"°", columns = ["obs_id", "facility_name"],
      filters = "freq_min" => (1e9, 2e9), maxrec = 20)
query(nrao; columns = ["obs_id", "target_name"], filters = "project_code" => "2012.1.01099.S")
```

!!! note "A database that gives up"
    The database of NRAO stops a query that it cannot finish beside its own updates, and
    it does so most for queries of many rows that no index helps. The client asks such a
    query again, twice, with a pause. If the database still gives up, it throws a
    [`RemoteServiceError`](@ref AstroQuery.RemoteServiceError): try again, or ask for a
    smaller place or fewer rows.

## ADQL and jobs

What these cannot say is written in ADQL for NRAO's [TAP service](vo.md), which can also run
a query as a job, to be fetched when it is done:

```julia
tap = AstroQuery.VO.TAPService(nrao)
query(tap, "SELECT TOP 5 obs_id, target_name FROM tap_schema.obscore")

job = submit(nrao, "SELECT TOP 100 obs_id, target_name FROM tap_schema.obscore")
result = fetch(job)
```

## Settings

Choose other addresses with `Nrao(mirrors = ...)`, or for good with the preference `nrao`.

## Not there yet

Downloads of data, which need the portal, and the other products of NRAO's archive, such
as its images and its tables of sources.

## Reference

```@docs
AstroQuery.Nrao
AstroQuery.queryobject(::AstroQuery.Nrao, ::String)
AstroQuery.queryregion(::AstroQuery.Nrao, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Nrao)
AstroQuery.columns(::AstroQuery.Nrao)
AstroQuery.submit(::AstroQuery.Nrao, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Nrao)
```
