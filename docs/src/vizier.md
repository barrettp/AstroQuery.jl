# VizieR

[VizieR](https://vizier.cds.unistra.fr/) is the collection of astronomical catalogues of
CDS. Its client is the package `AstroQueryVizier`, which is kept with AstroQuery and is not
yet registered:

```julia
using Pkg
repository = "https://github.com/barrettp/AstroQuery.jl"
Pkg.add([PackageSpec(url = repository),
         PackageSpec(url = repository, subdir = "lib/AstroQueryVizier")])
```

## Objects and regions

A query names a catalogue, such as `"II/246"`, or one of its tables, such as
`"I/239/hip_main"`:

```julia
using AstroQuery, AstroQueryVizier, Unitful, UnitfulAngles   # or UnitfulAstro

vizier = Vizier()
query(vizier, "Vega"; catalog = "I/239/hip_main")            # within 2 arcminutes
query(vizier, "M 31"; radius = 1u"arcminute", catalog = "II/246")
query(vizier, parsecoords("18 36 56.3 +38 47 01"); width = 1u"°", height = 0.5u"°",
      catalog = "I/239/hip_main")
```

## Results

The answer is a [`TableList`](@ref): the tables of the catalogue by name, each an
[`AstroQuery.Result`](@ref).

```julia
r = query(vizier, "M 31"; radius = 1u"arcminute", catalog = ["II/246", "I/355/gaiadr3"])
collect(keys(r))              # ["II/246/out", "I/355/gaiadr3"]
r["II/246/out"].Jmag
r[2].Plx
```

Positions are in degrees, and the units and descriptions of the columns are their metadata.
VizieR may leave a table without rows out of the answer, so an object that a catalogue does
not have can give a `TableList` with no table. Each table has at most 50 000 rows, or `maxrec`
if you give it; one that was cut short is returned with a warning, and `istruncated` is then
`true`.

## Columns, conditions and order

A table shows some of its columns by default. Ask for others by name, or for all with
`columns = :all`; `"_r"` is the distance from the target. Conditions are written as VizieR
writes them, and `sort` orders the rows, downward with a leading `-`:

```julia
query(vizier, "M 31"; radius = 1u"arcminute", catalog = "II/246",
      columns = ["_r"], filters = "Jmag" => "<14", sort = "_r")
```

## Without a target

Leave the target out to search a whole catalogue:

```julia
query(vizier; catalog = "I/239/hip_main", filters = "Vmag" => "<1")
```

A column or a condition that VizieR does not know is an
[`InvalidQuery`](@ref AstroQuery.InvalidQuery), and is not passed over as VizieR would do.

## Finding catalogues

```julia
listcatalogs(vizier; words = "Hipparcos Tycho")     # their names and titles
listcolumns(vizier, "II/246")                       # the columns, with their units
```

## Mirrors

VizieR is asked at CDS, then at its mirrors if that fails. The one that answered is asked
first from then on. Choose others with `Vizier(mirrors = ...)`, or for good with the
preference `mirrors`:

```julia
using Preferences, AstroQueryVizier
set_preferences!(AstroQueryVizier, "mirrors" => "https://vizier.cfa.harvard.edu/viz-bin")
```

## Acknowledgement

CDS asks that work that used VizieR say so: "This research has made use of the VizieR
catalogue access tool, CDS, Strasbourg, France", and cite the description of the service,
Ochsenbein et al. 2000, A&AS 143, 23. Cite also the catalogues that you use.

## Reference

```@docs
AstroQueryVizier.AstroQueryVizier
AstroQueryVizier.Vizier
AstroQuery.queryobject(::AstroQueryVizier.Vizier, ::String)
AstroQuery.queryregion(::AstroQueryVizier.Vizier, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQueryVizier.Vizier)
AstroQuery.listcatalogs(::AstroQueryVizier.Vizier)
AstroQuery.listcolumns(::AstroQueryVizier.Vizier, ::Union{AbstractString,Symbol})
```
