# AstroQuerySimbad

Queries of [SIMBAD](https://simbad.cds.unistra.fr/simbad/) for
[AstroQuery.jl](https://github.com/barrettp/AstroQuery.jl).

```julia
using AstroQuery, AstroQuerySimbad, Unitful

simbad = Simbad()
query(simbad, "M 31")                       # an object, by name
query(simbad, "M 1"; radius = 0.05u"°")     # the objects around it
```
