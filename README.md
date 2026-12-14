# AstroQuery

[![Build Status](https://github.com/barrettp/AstroQuery.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/barrettp/AstroQuery.jl/actions/workflows/CI.yml?query=branch%3Amain)

A package for accessing astronomical web services, such as CDS, HEASARC, and MAST.

```julia
using Pkg
repository = "https://github.com/barrettp/AstroQuery.jl"   # not yet registered
Pkg.add([PackageSpec(url = repository),
         PackageSpec(url = repository, subdir = "lib/AstroQuerySimbad"),
         PackageSpec(url = repository, subdir = "lib/AstroQueryVizier")])
```

```julia
using AstroQuery, AstroQuerySimbad, AstroQueryVizier, Unitful

simbad = Simbad()
query(simbad, "M 31")                       # an object, by name
query(simbad, "M 1"; radius = 0.05u"°")     # the objects around it

# The rows of a VizieR catalogue around an object
query(Vizier(), "M 31"; radius = 0.02u"°", catalog = "II/246")

tap = VO.TAPService("https://gea.esac.esa.int/tap-server/tap")    # any TAP service
query(tap, "SELECT TOP 10 source_id, ra, dec FROM gaiadr3.gaia_source")
```

`servers()` lists the addresses of the data servers of many services, and `servers(kind = "tap")`
those of the TAP services.

Results implement [Tables.jl](https://github.com/JuliaData/Tables.jl). Each service client
is a package of its own under [`lib/`](lib); to write one, start from
[the template](template/AstroQueryExample).
