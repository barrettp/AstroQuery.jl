# SIMBAD

[SIMBAD](https://simbad.cds.unistra.fr/simbad/) is the database of astronomical objects of
CDS. Its client is the package `AstroQuerySimbad`, which is kept with AstroQuery and is not
yet registered:

```julia
using Pkg
repository = "https://github.com/barrettp/AstroQuery.jl"
Pkg.add([PackageSpec(url = repository),
         PackageSpec(url = repository, subdir = "lib/AstroQuerySimbad")])
```

## Objects

```julia
using AstroQuery, AstroQuerySimbad

simbad = Simbad()
r = query(simbad, "M 31")
r.main_id, r.ra, r.dec             # (["M  31"], [10.6847…], [41.2687…])
```

Any identifier that SIMBAD knows will do, such as `"m31"`, `"vega"` or `"HD 172167"`. An
object that it does not know gives a result without rows.

## Regions

```julia
using Unitful, UnitfulAngles

query(simbad, "M 1"; radius = 2u"arcminute")     # a circle, around an object
query(simbad, parsecoords("05 34 31.9 +22 00 52"); width = 0.1u"°", height = 0.1u"°")
```

SIMBAD returns at most 50 000 rows, or `maxrec` if you give it. A result that it cut short
is returned with a warning, and `istruncated(r)` is `true`.

## Columns

Every result has the position and its errors. Ask for further columns of the SIMBAD table
`basic` by name:

```julia
query(simbad, "Vega"; columns = ["otype", "sp_type", "plx_value"])
listcolumns(AstroQuery.VO.TAPService("https://simbad.cfa.harvard.edu/simbad/sim-tap"), "basic")
```

Magnitudes and other measurements are in other tables of SIMBAD. Reach them, and anything
else, with [ADQL and the TAP service](vo.md).

## Mirrors

SIMBAD is asked at CDS, then at its mirrors at the CfA and IDIA if that fails. The one that answered is asked
first from then on. Choose others with `Simbad(mirrors = ...)`, or for good with the
preference `mirrors`:

```julia
using Preferences, AstroQuerySimbad
set_preferences!(AstroQuerySimbad, "mirrors" => "https://simbad.cfa.harvard.edu/simbad/sim-tap")
```

## Acknowledgement

CDS asks that work that used SIMBAD say so: "This research has made use of the SIMBAD
database, operated at CDS, Strasbourg, France."

## Reference

```@docs
AstroQuerySimbad.AstroQuerySimbad
AstroQuerySimbad.Simbad
AstroQuery.queryobject(::AstroQuerySimbad.Simbad, ::String)
AstroQuery.queryregion(::AstroQuerySimbad.Simbad, ::Union{AstroQuery.Cone,AstroQuery.Box})
```
