# Astro Data Lab

[Astro Data Lab](https://datalab.noirlab.edu/) is the science platform of NOIRLab. It keeps
the catalogues of the large surveys of the sky in one database, about 4500 tables: the Legacy
Surveys, DES, DESI, Gaia, 2MASS, WISE, SDSS, Euclid, Hipparcos, Tycho-2 and many more. Its
client, [`Datalab`](@ref AstroQuery.Datalab), is part of AstroQuery. It finds the rows of
these around a place, or wherever they are.

## Which catalogue

A catalogue is a table with the name of its survey, or data release, before it:
`gaia_dr3.gaia_source`, `ls_dr10.tractor`, `twomass.psc`. [`catalogs`](@ref) finds them, by
words in the name or the title, or by survey; the columns are the `catalog`, the `schema`
(the survey) and the `title`:

```julia
using AstroQuery, Unitful

datalab = Datalab()
catalogs(datalab; words = "photometric redshift")
catalogs(datalab; schema = "hipparcos2")
```

[`columns`](@ref) lists the columns of a catalogue, with their units and UCDs:

```julia
columns(datalab, "gaia_dr3.gaia_source")
```

## Around a place

With a `radius`, or a `width` and a `height`, a query gives the rows around an object or
coordinates. The catalogue is needed:

```julia
query(datalab, "M 31"; catalog = "gaia_dr3.gaia_source", radius = 0.005u"°",
      columns = ["source_id", "ra", "dec", "phot_g_mean_mag"])
query(datalab, "M 31"; catalog = "gaia_dr3.gaia_source", width = 0.01u"°", height = 0.004u"°")
```

Without a size, a name finds the rows within ten arcseconds of the object. A rectangle has
its sides along great circles, as for the other services. A catalogue can have hundreds of
columns, and `columns = :all` is the default, so name those you need when the table is large.

The rows come in no particular order, and with `maxrec` they are any of those in the place.
The service gives no distance, and it cannot order by one; compute it from the position if
the nearest is wanted.

## Filters, and the sky

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `<(15)`. They also work anywhere in the sky. The
catalogues hold billions of rows, so a query without a place needs filters or a `maxrec`:

```julia
query(datalab, "M 31"; catalog = "gaia_dr3.gaia_source", radius = 0.05u"°",
      columns = ["source_id", "phot_g_mean_mag"], filters = "phot_g_mean_mag" => <(15))
query(datalab; catalog = "hipparcos2.main", columns = ["hip", "hpmag"],
      filters = "hpmag" => <(0.5), maxrec = 3)
```

A result that `maxrec` cut short is returned with a warning, and
[`istruncated`](@ref AstroQuery.istruncated) is then `true`.

Most tables name their position `ra` and `dec`. For those that do not, as the Hipparcos
catalogue, which has `radeg` and `dedeg`, say so with `position`:

```julia
query(datalab, "M 31"; catalog = "hipparcos2.main", radius = 5u"°", position = ("radeg", "dedeg"))
```

## ADQL

What these cannot say is written in ADQL for the [TAP service](vo.md) of Data Lab. Its ADQL
has a database behind it that does not read the geometry of the standard, such as
`CONTAINS` of a `POINT` and a `CIRCLE`; a place is asked with the functions of `q3c`, the
index of the database, which the service lets through when they are compared with `'t'`:

```julia
tap = AstroQuery.VO.TAPService(datalab)
query(tap, "SELECT TOP 10 ra, dec FROM twomass.psc WHERE 't' = q3c_radial_query(ra, dec, 10.68, 41.27, 0.01)")
```

## Settings

Choose other addresses with `Datalab(mirrors = ...)`, or for good with the preference
`datalab`. The answers are [cached](cache.md). A query of a large table can take a minute;
the timeout for these is five minutes at least.

The database of the service has few connections. When it has none, a query throws
[`RemoteServiceError`](@ref AstroQuery.RemoteServiceError) with "busy" in its message, and
can be tried again a little later. A query that the service cannot read, such as one with a
column that the table lacks, throws [`InvalidQuery`](@ref AstroQuery.InvalidQuery) with what
the service said.

## Not there yet

Jobs, the tables of a user of Data Lab, which need a login, the cross-matches of its
catalogues, and the spectra and images of its other services.

## Reference

```@docs
AstroQuery.Datalab
AstroQuery.queryobject(::AstroQuery.Datalab, ::String)
AstroQuery.queryregion(::AstroQuery.Datalab, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Datalab)
AstroQuery.catalogs(::AstroQuery.Datalab)
AstroQuery.columns(::AstroQuery.Datalab, ::Union{AbstractString,Symbol})
AstroQuery.VO.TAPService(::AstroQuery.Datalab)
```
