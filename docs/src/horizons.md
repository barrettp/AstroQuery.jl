# JPL Horizons

[JPL Horizons](https://ssd.jpl.nasa.gov/horizons/) computes where the planets, moons,
asteroids, comets and many spacecraft of the Solar System are, have been and will be. Its
client, [`Horizons`](@ref AstroQuery.Horizons), is part of AstroQuery. It answers with tables
of what an observer sees, of positions and velocities, and of orbital elements. What is known
of an asteroid or a comet itself is in the [Small-Body Database](sbdb.md). The ephemerides of [Miriade](imcce.md) are those of the Paris Observatory.

## Bodies

A body is named as in Horizons:

| Name | Body |
|:--|:--|
| `"499"` or `499` | Mars, by its number |
| `"502"` | Europa; `"Europa"` also matches a spacecraft |
| `"Ceres;"`, `"433;"` | a small body, with a semicolon after its name or number |
| `"DES=2000 SG344;"` | a small body by its designation |
| `"DES=1P;CAP;"` | the apparition of a comet nearest in time |

A name that matches no body, or several, throws a
[`ResolveError`](@ref AstroQuery.ResolveError), which lists those that it matches.

## What an observer sees

```julia
using AstroQuery, Dates, Unitful

horizons = Horizons()
ephemeris(horizons, "499"; start = Date(2027, 1, 1), stop = Date(2027, 1, 10))
ephemeris(horizons, "499")                                  # now
ephemeris(horizons, "Ceres;"; center = "568",               # from an observatory
          times = [DateTime(2027, 1, 1, 6), DateTime(2027, 1, 2, 6)])
ephemeris(horizons, "499"; center = (lon = -155.47u"°", lat = 19.82u"°", height = 4.2u"km"),
          start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 2), step = Hour(1))
```

The times of this table are in UT, and by default it is seen from the middle of the Earth.
The columns are the `target`, the `time` and the Julian date `jd`, the marks `sun` and `moon`
of a lit sky, and the quantities asked for. The usual ones are the direction `RA` and `DEC`
(degrees, ICRF), the magnitude `APmag` and surface brightness `Sbrt`, the distance `r` from
the Sun and `delta` from the observer (AU) with their rates `rdot` and `deldot` (km/s), the
elongation `SOT` with `lead`, which says whether the body leads or trails the Sun, and the
phase angle `STO`. A comet has `Tmag` and `Nmag` instead of `APmag`.

`quantities` chooses others, by the [numbers of Horizons](https://ssd.jpl.nasa.gov/horizons/manual.html#output),
and `quantities = :all` gives every one. The names of the columns are those of Horizons with
only letters and digits, such as `RAapp` for the apparent right ascension.

## Positions, velocities and elements

```julia
vectors(horizons, "499"; times = DateTime(2027, 1, 1))
vectors(horizons, "502"; center = "500@599", units = "KM-S",    # Europa from Jupiter
        plane = :frame, times = DateTime(2027, 1, 1))
elements(horizons, "Ceres;"; start = Date(2027, 1, 1), stop = Date(2028, 1, 1), step = Month(1))
```

Both are measured from the middle of the Sun unless `center` names another point, their times
are in TDB, and their units are AU and days unless `units` says otherwise. `vectors` gives
`X`, `Y`, `Z`, `VX`, `VY`, `VZ`, the light time `LT`, the distance `RG` and its rate `RR`.
`elements` gives the two-body orbit that has the position and velocity of the body at each
time: `EC`, `QR`, `IN`, `OM`, `W`, `Tp`, `N`, `MA`, `TA`, `A`, `AD` and `PR`.

## Times

A span has a `start`, a `stop` and a `step`: a `Minute`, `Hour`, `Day` (the default), `Week`,
`Month` or `Year`, or a number of equal intervals. Or `times` gives one time or a vector of
them, as `DateTime`, `Date` or Julian dates; many are asked for in several requests. With
neither, the time is now. Horizons gives at most 90000 rows.

## Settings

Choose another address with `Horizons(mirrors = ...)`, or for good with the preference
`horizons`. JPL asks that only one request is made at a time.

## Not there yet

Close approaches, the files of SPICE kernels, and bodies of your own given by their elements.

## Reference

```@docs
AstroQuery.Horizons
AstroQuery.ephemeris(::AstroQuery.Horizons, ::Any)
AstroQuery.vectors(::AstroQuery.Horizons, ::Any)
AstroQuery.elements(::AstroQuery.Horizons, ::Any)
```
