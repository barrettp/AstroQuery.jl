# AstroQuery.jl

A package for accessing astronomical web services, such as CDS, HEASARC, and MAST. It is
written in Julia, along the lines of Python's
[astroquery](https://astroquery.readthedocs.io).

!!! warning "Early development"
    TAP services can be queried, also with jobs, object names resolved and SIMBAD asked
    about objects. No other service has a client of its own yet, and names may still change.

## Installation

AstroQuery needs Julia 1.10.10 or later. It is not yet registered, so add it from its
repository:

```julia
using Pkg
Pkg.add(url = "https://github.com/barrettp/AstroQuery.jl")
```

## Where to look

- [Services](services.md): which web services are planned, and in what order.
- [SIMBAD](simbad.md): its client, in the package `AstroQuerySimbad`.
- [VizieR](vizier.md): its client, in the package `AstroQueryVizier`.
- [Design](design.md): how the package is meant to behave.
- [Names, coordinates and queries](queries.md): what you can call.
- [Virtual Observatory](vo.md): TAP queries and jobs, DataLink, service metadata, ADQL and
  VOTable.
- [Errors and settings](errors.md): what you can catch and configure.
- [Cache](cache.md): which responses are kept, and for how long.
- [Service clients](clients.md), [Making requests](requests.md),
  [Downloads and mirrors](files.md), [Transport](transport.md) and [Testing](testing.md):
  notes for contributors.
