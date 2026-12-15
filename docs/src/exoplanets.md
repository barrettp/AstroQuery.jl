# NASA Exoplanet Archive

The [NASA Exoplanet Archive](https://exoplanetarchive.ipac.caltech.edu/) holds the confirmed
planets and the stars that host them, the candidates of Kepler, K2 and TESS, and tables of
transits, spectra and time series. Its client, [`Exoplanets`](@ref AstroQuery.Exoplanets), is
part of AstroQuery. It finds the rows of a table by the name of a planet or a star, by
place, or by what the rows hold, and lists the tables and their columns.

## Planets and stars

The default table is `pscomppars`, which has a row for each confirmed planet, with the best
values that are known for the planet and its star. A name finds the planets of a star, or one
planet:

```julia
using AstroQuery, Unitful

exo = Exoplanets()
query(exo, "TRAPPIST-1")
query(exo, "trappist-1 e"; columns = ["pl_name", "pl_rade", "pl_eqt"])
```

The name is looked up in the names that the archive uses, those of the planet (`pl_name`) and
of its star (`hostname`), whatever the case, such as `GJ 876` and not `Gl 876`. A name that
the archive does not have is resolved as any object name is, and the rows are those of the
planets within an arcminute of the position, the nearest first, with the column `dist` in
degrees. The arcminute allows for the motion of the star since the epoch of the positions of
the archive, which matters for a star such as Proxima Centauri:

```julia
query(exo, "Proxima Centauri"; columns = ["pl_name", "hostname"])
```

The usual columns are the name of the planet and of its star, the position, the distance and
the `V` magnitude of the system, the method and the year of the discovery, the period (days),
radius (Earth radii), mass (Earth masses) and equilibrium temperature (K) of the planet, and
the temperature, radius and mass of the star. Ask for others with `columns`, or for all of
them with `columns = :all`: the table has 400 columns, and `columns(exo)` lists them with
their units and descriptions.

## By place

A circle or a rectangle around coordinates finds the planets in it, the nearest first:

```julia
using SkyCoords

center = ICRSCoords(deg2rad(346.6223), deg2rad(-5.0434))
query(exo, center; radius = 0.05u"°", columns = ["pl_name", "pl_rade"])
query(exo, center; width = 5u"°", height = 3u"°", columns = ["pl_name", "hostname"],
      maxrec = 20)
```

## Filters, and the whole table

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `<(0.5)`. Without a place or a name they work on
the whole table:

```julia
query(exo; columns = ["pl_name", "pl_rade", "pl_eqt"],
      filters = ["discoverymethod" => "Transit", "pl_rade" => (0.5, 1.6),
                 "pl_eqt" => (200, 300)])
query(exo; columns = ["pl_name", "disc_year"], filters = "disc_year" => 2023, maxrec = 10)
```

`maxrec` is the most rows that are asked for. A result that was cut short is returned with a
warning, and [`istruncated`](@ref AstroQuery.istruncated) is then `true`.

## Other tables

`catalog` chooses another table, and `catalogs(exo)` lists them, with the words that find
one:

```julia
catalogs(exo; words = "transit")
query(exo, "TRAPPIST-1 e"; catalog = "ps", columns = ["pl_name", "default_flag", "pl_rade"])
query(exo; catalog = "toi", columns = ["toi", "ra", "dec", "tfopwg_disp"],
      filters = "toi" => "700.01")
query(exo; catalog = "cumulative", columns = ["kepoi_name", "koi_disposition"], maxrec = 10)
```

`ps` has a row for each set of values that was published for a planet, some 40000 in all, and
`default_flag = 1` picks the set that the archive prefers. `toi` holds the candidates of TESS,
`cumulative` the objects of interest of Kepler, and `k2pandc` the planets and candidates of K2.

!!! note "Searching by place"
    The archive can search by place in `pscomppars`, `ps` and `k2pandc` only. In the other
    tables, such as `toi` and `cumulative`, a query by place or by name throws
    [`InvalidQuery`](@ref AstroQuery.InvalidQuery), because the archive would answer with an
    error of its database. Ask them for ranges of `ra` and `dec` with `filters`, or
    by their own names, such as `"toi" => "700.01"`.

## ADQL and jobs

What these cannot say is written in ADQL for the [TAP service](vo.md) of the archive, which
can also run a query as a job, to be fetched when it is done. The database does not take
`AS` before the alias of a table, so write `FROM pscomppars t`:

```julia
tap = AstroQuery.VO.TAPService(exo)
query(tap, "SELECT TOP 5 pl_name, pl_rade FROM pscomppars ORDER BY pl_rade")

job = submit(exo, "SELECT hostname, COUNT(*) AS n FROM pscomppars GROUP BY hostname")
result = fetch(job)
```

## Settings

The address of the TAP service is that of `servers("exoplanets"; kind = "tap")`. Choose
another with `Exoplanets(mirrors = ...)`, or for good with the preference `exoplanets`.

## Not there yet

The files that the archive keeps for its tables: the light curves of Kepler, K2 and TESS, the
spectra, and the bulk downloads of the tables.

## Reference

```@docs
AstroQuery.Exoplanets
AstroQuery.queryobject(::AstroQuery.Exoplanets, ::String)
AstroQuery.queryregion(::AstroQuery.Exoplanets, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Exoplanets)
AstroQuery.catalogs(::AstroQuery.Exoplanets)
AstroQuery.columns(::AstroQuery.Exoplanets, ::Union{AbstractString,Symbol})
AstroQuery.submit(::AstroQuery.Exoplanets, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Exoplanets)
```
