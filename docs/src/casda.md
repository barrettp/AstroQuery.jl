# CASDA

The [CSIRO ASKAP Science Data Archive](https://research.csiro.au/casda/) (CASDA) holds the
observations of ASKAP, the Australian SKA Pathfinder, and of other Australian radio
telescopes, and the catalogues of the sources that the surveys with them have found, such as
RACS, EMU, VAST and WALLABY. Its client, [`Casda`](@ref AstroQuery.Casda), is part of
AstroQuery. It finds rows of the table of observations, and of the catalogues.

!!! note "Without a login"
    The data of an observation can be had only with a login to CASDA, which the client does
    not do. Each row of the observations has in `access_url` the address of a document of
    DataLink that tells where its data are, but CASDA answers it only to a login. The
    catalogues, and the lists of observations, need none.

## Observations

A query asks the table of observations, `ivoa.obscore`, unless it names a catalogue. It
finds the observations whose footprint meets the place, so that an observation of a field
that holds an object is found, whatever the middle of the field. A name alone finds those
that meet a circle of 10 arcseconds around the object:

```julia
using AstroQuery, Unitful

casda = Casda()
query(casda, "NGC 1313"; columns = ["obs_id", "obs_collection", "dataproduct_type"])
query(casda, "NGC 1313"; radius = 1u"°", columns = ["obs_id", "filename"],
      filters = "dataproduct_type" => "cube", maxrec = 10)
```

The result is the nearest first. The column `dist` is the distance of each from the middle
of the place, in degrees, which for an observation is the distance of its middle.
`columns(casda)` lists the columns of the table: among them `obs_id`, `obs_collection` (the
project), `dataproduct_type`, `filename`, `s_ra` and `s_dec`, `s_region` (the footprint),
`t_min` and `t_max`, `em_min` and `em_max` (wavelengths in metres) and `access_url`.

## Catalogues

`catalogs` lists the tables of CASDA, and `words` or `schema` narrow the list. A schema is
a project: `AS110` has RACS, `AS101` EMU, and `AS207` has thousands of tables, one for each
field of VAST. Put the name of a table in `catalog`:

```julia
catalogs(casda; words = "racs")
columns(casda, "AS110.racs_low2_v02")
query(casda, "NGC 1313"; catalog = "AS110.racs_low2_v02", radius = 0.1u"°",
      columns = ["gaussian_id", "ra", "dec", "total_flux"])
```

A catalogue names its position in its own columns, as `ra` in one and `ra_deg_cont` in
another. The client asks CASDA which columns they are and uses them, so that every
catalogue that marks its position is searched alike. One that does not, such as
`casda.project`, throws an [`InvalidQuery`](@ref AstroQuery.InvalidQuery).

## Filters, and the sky

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `>(5000)`. They also work anywhere in the sky,
where a query needs filters or a `maxrec`:

```julia
query(casda; catalog = "AS110.racs_low2_v02", columns = ["gaussian_id", "total_flux"],
      filters = "total_flux" => >(5000), maxrec = 10)
```

## ADQL and jobs

What these cannot say is written in ADQL for CASDA's [TAP service](vo.md), which can also
run a query as a job, to be fetched when it is done:

```julia
tap = AstroQuery.VO.TAPService(casda)
query(tap, "SELECT TOP 5 obs_id, target_name FROM ivoa.obscore")

job = submit(casda, "SELECT TOP 100 obs_id, obs_collection FROM ivoa.obscore " *
                    "WHERE dataproduct_type = 'cube'")
result = fetch(job)
```

## Settings

Choose other addresses with `Casda(mirrors = ...)`, or for good with the preference `casda`.

## Not there yet

Downloads and the staging of data, cutouts, and the simple image access service of CASDA:
they need a login.

## Reference

```@docs
AstroQuery.Casda
AstroQuery.queryobject(::AstroQuery.Casda, ::String)
AstroQuery.queryregion(::AstroQuery.Casda, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Casda)
AstroQuery.catalogs(::AstroQuery.Casda)
AstroQuery.columns(::AstroQuery.Casda)
AstroQuery.submit(::AstroQuery.Casda, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Casda)
```
