# AstroQueryVizier

Queries of the catalogues of [VizieR](https://vizier.cds.unistra.fr/) for
[AstroQuery.jl](https://github.com/barrettp/AstroQuery.jl).

```julia
using AstroQuery, AstroQueryVizier, Unitful, UnitfulAngles   # or UnitfulAstro

vizier = Vizier()
query(vizier, "Vega"; catalog = "I/239/hip_main")               # at an object
query(vizier, "M 31"; radius = 1u"arcminute", catalog = "II/246")  # around it
query(vizier; catalog = "I/239/hip_main", filters = "Vmag" => "<1")
listcatalogs(vizier; words = "Hipparcos Tycho")
```
