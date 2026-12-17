# IMCCE

The Institut de mécanique céleste et de calcul des éphémérides (IMCCE) of the Paris
Observatory runs services about the bodies of the Solar System. Two of them have clients, which
are part of AstroQuery: [`Miriade`](@ref AstroQuery.Miriade), which computes where a body is,
and [`Skybot`](@ref AstroQuery.Skybot), which finds the known bodies that are in a part of the
sky at a time.

## Where a body is

[`ephemeris`](@ref AstroQuery.ephemeris(::AstroQuery.Miriade, ::Any)) gives the position of a
planet, a satellite, an asteroid or a comet at a time, or at a series of them, with how bright
it is, how far, and how fast it moves:

```julia
using AstroQuery, Dates, Unitful

miriade = Miriade()
ephemeris(miriade, "Ceres"; start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 10))
ephemeris(miriade, "Mars"; observer = "568", start = DateTime(2027, 1, 1),
          stop = DateTime(2027, 1, 2), step = Hour(6))
ephemeris(miriade, "c:P/Halley")
```

A body is named as Miriade reads it: `"Mars"`, `"Ceres"`, `"1999 TC36"`, or with the kind of
body before a colon, `"p:Mars"`, `"a:Ceres"`, `"c:P/Halley"`, which tells bodies of one name
apart. So does `type`, which is `:asteroid`, `:comet`, `:planet`, `:dwarfplanet` or
`:satellite`. A name that Miriade does not know throws a
[`ResolveError`](@ref AstroQuery.ResolveError).

The observer is the code of the IAU for an observatory, `"500"`, the default, for the middle
of the Earth, or a place that Miriade knows, such as `"@sun"`. Times are in UTC. The span is
`start`, `stop` and `step`, and a query holds at most 5000 dates, with steps of at most 100
days. Without a `stop` there is one date, which is now unless there is a `start`.

The positions `RA` and `DEC` are in degrees, whereas Miriade writes them in hours and
degrees with minutes and seconds. Each row has its `time` and its Julian date `jd`.

## Which bodies are there

A query for coordinates or an object name gives the known bodies that are in a circle, or in a
rectangle, around them at a `epoch`, which is now by default. The coordinates are those of the
middle of the field, as seen from the `observer`:

```julia
skybot = Skybot()
query(skybot, "M 31"; radius = 0.5u"°", epoch = DateTime(2027, 1, 1))
query(skybot, parsecoords("10.68 41.27"); width = 1u"°", height = 1u"°", epoch = DateTime(2027, 1, 1),
      columns = :all)
query(skybot, "NGC 253"; epoch = DateTime(2027, 1, 1))    # ten arcminutes around the object
```

How much is given of each body is chosen by `columns`: `:object` for its number, name, position,
class and magnitude, `:basic`, the default, which adds its motion and distances, `:obs` its
phase and elongation, and `:all` its position and velocity in the Sun's frame. The position
`RA` and `DEC` is in degrees. The number is `missing` for a body that has none. A field
without bodies gives a table without rows, and not an error.

Some bodies are left out. SkyBoT lets only those through whose position is known to 120
arcseconds or better, which `uncertainty` changes, where 0 means any. The kinds that are sought
are `bodies`: any of `:asteroids`, `:planets` and `:comets`, where the planets include their
satellites. `maxrec` limits the number of rows, and a result that was cut short is returned
with a warning and `istruncated` is then `true`.

SkyBoT is not always the same. In the tests for this client, the same query gave two bodies
three times and one body once. Ask again if a body that you expect is missing; the answers
are [cached](cache.md), so use `withconfig(cache = false)` for that.

## Settings

Choose other addresses with `Miriade(mirrors = ...)` and `Skybot(mirrors = ...)`, or for good with
the preferences `miriade` and `skybot`.

## Not there yet

What Miriade gives besides positions in the sky: rectangular, local and hour-angle coordinates, the
ephemerides in other frames and theories, the orbital elements that it uses, bodies given as
orbital elements, and ephemerides of the bodies of a list; and of SkyBoT the search in ecliptic
coordinates and the page of an object, `ssodnet`.

## Acknowledgement

IMCCE asks that its services be cited in the work that used them: see the pages of
[Miriade](https://ssp.imcce.fr/webservices/miriade/) and
[SkyBoT](https://ssp.imcce.fr/webservices/skybot/).

## Reference

```@docs
AstroQuery.Miriade
AstroQuery.ephemeris(::AstroQuery.Miriade, ::Any)
AstroQuery.Skybot
AstroQuery.queryobject(::AstroQuery.Skybot, ::String)
AstroQuery.queryregion(::AstroQuery.Skybot, ::Union{AstroQuery.Cone,AstroQuery.Box})
```
