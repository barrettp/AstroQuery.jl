# JPL Small-Body Database

The [Small-Body Database](https://ssd.jpl.nasa.gov/tools/sbdb_lookup.html) of JPL holds the
asteroids and comets that are known. Its client, [`Sbdb`](@ref AstroQuery.Sbdb), is part of
AstroQuery. It identifies a body and gives its orbit and what is known of the body itself.
Where a body is at a time is asked of [Horizons](horizons.md).

A body is named by its number, its name or its designation, such as `433`, `"Eros"`, `"1P"`,
`"2000 SG344"` or `"3I"`. A name that no body has, or that several share, throws a
[`ResolveError`](@ref AstroQuery.ResolveError).

```julia
using AstroQuery

sbdb = Sbdb()
query(sbdb, "Eros")                  # one row: names, kind, class, neo, pha, moid, ...
orbit = elements(sbdb, "Eros")
orbit.value[findfirst(==("e"), orbit.name)]          # the eccentricity
body = properties(sbdb, "Eros")
body.value[findfirst(==("diameter"), body.name)]     # a text, in the units of body.units
```

`query` gives one row: `fullname`, the designation `des`, `spkid`, `kind`, the code of the
orbit `class`, whether the body is a near-Earth object (`neo`) and potentially hazardous
(`pha`), the least distance between its orbit and that of the Earth (`moid`, AU), and how well
the orbit is known.

`elements` has one row for each element, with its `value`, uncertainty `sigma`, `units` and
`title`, and a last row `epoch`, the Julian date (TDB) of the elements. A value that an orbit
does not have, such as the period of a hyperbola, is `missing`.

`properties` has one row for each physical property that is known, such as the absolute
magnitude `H`, `diameter`, `albedo` and rotation period `rot_per`, with where it is from
(`ref`). The values are texts, as some are not one number.

## Settings

Choose another address with `Sbdb(mirrors = ...)`, or for good with the preference `sbdb`.
JPL asks that only one request is made at a time.

## Not there yet

Close approaches and virtual impactors, the covariance of an orbit, and searches for all
bodies that meet conditions.

## Reference

```@docs
AstroQuery.Sbdb
AstroQuery.queryobject(::AstroQuery.Sbdb, ::String)
AstroQuery.elements(::AstroQuery.Sbdb, ::Any)
AstroQuery.properties(::AstroQuery.Sbdb, ::Any)
```
