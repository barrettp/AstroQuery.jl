# Minor Planet Center

The [Minor Planet Center](https://minorplanetcenter.net/) (MPC) is the world's clearing house
for the positions of asteroids and comets. It gives them their numbers, names and
designations, fits their orbits, and keeps every observation of them that was reported. Its
client, [`Mpc`](@ref AstroQuery.Mpc), is part of AstroQuery. It complements those of
[JPL Horizons and SBDB](horizons.md), which give the orbits that JPL fits.

## Who is who

`query` identifies bodies from their numbers, names or designations, one or a list:

```julia
using AstroQuery

mpc = Mpc()
query(mpc, "Sedna")
query(mpc, ["Eros", 99942, "C/1995 O1", "2004 MN4"])
```

A row has the `id` that was asked, the `name`, the number `permid` (`"1P"` for a periodic
comet, `missing` for a body that has none), the primary provisional `designation`, the `iau`
designation, the `type`, the `packed` designation that the MPC writes in its files, and the
`citation` of its name. A name that no body has, or that several share, throws a
[`ResolveError`](@ref AstroQuery.ResolveError); `"Halley"` is both a comet and an asteroid, and
`"1P"` and `2688` tell them apart.

## Orbits

`elements` gives the orbit that the MPC fitted, one element to a row, with its uncertainty:

```julia
orbit = elements(mpc, "Ceres")
orbit.value[findfirst(==("e"), orbit.name)]          # the eccentricity
```

The elements are `a`, `e`, `i`, `node`, `argperi`, `meananomaly`, `q` and `peritime`, and the
`epoch` that they are of is the last row. Angles are in degrees, distances in au and times
are modified Julian dates (TDT). `properties` says what the orbit tells of the body: its
absolute magnitude `H`, the kind of orbit, its period, how many observations it is fitted
to, and how close it comes to the orbit of the Earth (`moid`).

## Observations

`observations` gives what the orbit is fitted to, from the 80-column lines that the MPC
writes, in order of time:

```julia
found = observations(mpc, "2023 FW14")
found.mjd[end] - found.mjd[1]                        # days between the first and the last
```

Each has the time, as a text and as a modified Julian date (UTC), the position `ra` and `dec`
in degrees, the magnitude, the catalogue the position is reduced to and the code of the
observatory. A body can have very many: a well-known asteroid can have hundreds of thousands,
which take a while to arrive. Radar measurements are not included.

## Observatories

`observatories` lists the observatories by their codes, which the observations name, or those
whose code or name holds the `words`:

```julia
observatories(mpc; words = "haleakala")
```

A row has the `code`, the `name`, and the `longitude` and the parallax constants of a place on
the ground. The list is kept in the [cache](cache.md).

## Settings

The address is that of `servers("mpcdata")`. Choose another with `Mpc(mirrors = ...)`, or for
good with the preference `mpcdata`.

The MPC asks that a program makes one request at a time. The answers are not cached, except
the list of observatories, as they change as observations arrive.

## Not there yet

The other programs of the MPC: the observations of several bodies in one request, the
observations on the page of objects that were not yet confirmed (NEOCP), the circulars (MPECs),
the lists of objects of a kind, and the checking of where an observation went (WAMO).

## Reference

```@docs
AstroQuery.Mpc
AstroQuery.query(::AstroQuery.Mpc, ::Union{AbstractString,Integer,AbstractVector})
AstroQuery.elements(::AstroQuery.Mpc, ::Any)
AstroQuery.properties(::AstroQuery.Mpc, ::Any)
AstroQuery.observations(::AstroQuery.Mpc, ::Any)
AstroQuery.observatories(::AstroQuery.Mpc)
```
