# Names, coordinates and queries

Object names can be resolved and coordinates read. The query verbs are what a service
client is asked with; the first is [SIMBAD](simbad.md).

```julia
using AstroQuery, SkyCoords, Unitful, UnitfulAngles

c = resolve("M 31")                             # ICRSCoords, from the name
p = parsecoords("00:42:44.3 +41:16:09")         # ICRSCoords, from text
```

## Object names

```@docs
resolve
```

## Coordinates

Coordinates are those of [SkyCoords.jl](https://github.com/JuliaAstro/SkyCoords.jl), version 1.7
or 2, of any system that converts to ICRS by itself. Horizontal coordinates do not: convert
them first, saying where and when they were observed.

```@docs
parsecoords
```

## Querying a service

A service is asked with one verb, [`query`](@ref):

```julia
query(service, "M 31")                          # an object, by name
query(service, "M 31"; radius = 5u"arcminute")  # a circle around it
query(service, c; width = 1u"°", height = 2u"°") # a rectangle around coordinates
```

A size is a [Unitful.jl](https://github.com/PainterQubits/Unitful.jl) quantity with a unit
of angle. `u"°"` and `u"rad"` come with Unitful; `u"arcminute"` and `u"arcsecond"` need
UnitfulAngles.jl, or UnitfulAstro.jl, which has them from it. A plain number is an error.

```@docs
query
images
imagelist
products
catalogs
columns
```

## Several tables

```@docs
TableList
```
