# ESASky

[ESASky](https://sky.esa.int) is the portal of the European Space Agency to the sky as its
missions and others saw it. Behind it is a TAP service that holds the catalogues, the
observations and the spectra that the portal shows: Gaia, Hipparcos, Tycho-2, 2MASS and
AllWise, XMM-Newton, Chandra, Herschel, Planck, Fermi and eROSITA, and the observations of
HST, JWST, Euclid, CHEOPS, ALMA and others, 72 sets of data in all. Its client,
[`Esasky`](@ref AstroQuery.Esasky), is part of AstroQuery. It finds the rows of these
around a place, or wherever they are.

## Which mission

A query names a mission, and [`missions`](@ref) lists them. The columns are the `mission`,
the `name` that the portal shows, the `kind` of data, the `table` that holds them, the
columns `ra` and `dec` that place a row, and `footprint`:

```julia
using AstroQuery, Unitful

esasky = Esasky()
missions(esasky)                              # all of them
missions(esasky; kind = "catalogs")           # the catalogues: sources, as points
```

There are three kinds. The rows of a `"catalogs"` table are sources, each at a point. Those
of `"observations"` and `"spectra"` are fields on the sky, as the images and spectra of a
telescope are. A mission with more than one kind, such as Herschel, needs `kind` in a query.
The list is that which the portal itself reads, so it is as current as the portal.

## Around a place

With a `radius`, or a `width` and a `height`, a query gives the rows around an object or
coordinates. For a catalogue they are the sources inside, and for observations and spectra
the fields that meet that place:

```julia
query(esasky, "M 31"; mission = "Hipparcos-2", radius = 3u"°")
query(esasky, "M 31"; mission = "Gaia-DR3", width = 0.02u"°", height = 0.01u"°",
      columns = ["designation", "ra", "dec", "phot_g_mean_mag"])
query(esasky, "NGC 253"; mission = "JWST-NEAR-IR", kind = "observations", radius = 0.1u"°")
query(esasky, "M 31"; mission = "Herschel", kind = "spectra", radius = 0.5u"°")
```

The name of a mission is read in any case. Without a size, a name finds the rows within ten
arcseconds of the object, which is enough to identify a source.

The tables of ESASky name their columns as their archives do, and a table can have hundreds
of them, so the default `columns = :usual` selects those that the portal shows, with the
position. Ask for others by name, or for `:all`. [`columns`](@ref) lists the columns of a
mission, with their units and UCDs:

```julia
columns(esasky, "Gaia-DR3")
query(esasky, "M 31"; mission = "Hipparcos-2", radius = 1u"°", columns = :all)
```

The columns of position are those that the service names for a mission. Where a table has
others, as the catalogue of Euclid does, the ones that the table itself marks as its main
position are used.

## Filters, and the sky

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `<(2)`. They also work anywhere in the sky. The
catalogues hold up to billions of rows, so a query without a place needs filters or a
`maxrec`:

```julia
query(esasky, "M 31"; mission = "Hipparcos-2", radius = 10u"°", filters = "hp_mag" => <(8))
query(esasky; mission = "Hipparcos-2", columns = ["name", "hp_mag"],
      filters = "hp_mag" => <(1), maxrec = 20)
```

A result that `maxrec`, or a limit of ESASky, cut short is returned with a warning, and
[`istruncated`](@ref AstroQuery.istruncated) is then `true`.

## ADQL

What these cannot say is written in ADQL for the [TAP service](vo.md) of ESASky. The names
of its tables are those of the `table` column of `missions`:

```julia
tap = AstroQuery.VO.TAPService(esasky)
query(tap, "SELECT TOP 10 name, hp_mag FROM catalogues.mv_hipparcos_fdw WHERE hp_mag < 2")
```

## Settings

Choose other addresses with `Esasky(mirrors = ...)`, or for good with the preference
`esasky`. The answers and the list of missions are [cached](cache.md).

A mission can be listed in the portal and be gone from the TAP service, or the other way
round; a query of one that is gone throws [`InvalidQuery`](@ref AstroQuery.InvalidQuery) with
that said. On 17 December 2026 this was so for the Spitzer catalogue, `"Spitzer"` of kind
`"catalogs"`.

## Not there yet

Jobs, which the service takes but, when this was written, gave only empty results for; the
images and the files of the observations, which the portal links; and the services of other
archives that the portal reaches through its cone searches.

## Reference

```@docs
AstroQuery.Esasky
AstroQuery.queryobject(::AstroQuery.Esasky, ::String)
AstroQuery.queryregion(::AstroQuery.Esasky, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Esasky)
AstroQuery.missions(::AstroQuery.Esasky)
AstroQuery.columns(::AstroQuery.Esasky, ::Union{AbstractString,Symbol})
AstroQuery.VO.TAPService(::AstroQuery.Esasky)
```
