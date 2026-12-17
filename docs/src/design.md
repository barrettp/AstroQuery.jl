# Design

This page describes what is intended, and it may change. So far the requests, errors,
settings, cache, downloads, mirror selection, name resolution, query verbs, TAP queries,
jobs, DataLink and the SIMBAD, VizieR, MAST, HEASARC, Gaia, NED, IRSA, NRAO, CASDA, ALMA, ESO, SDSS, Exoplanet Archive, ESA, SkyView, CADC, Horizons, SBDB, SVO, NOIRLab, hips2fits, MocServer, dust map, CDMS and JPL line list, Keck, Minor Planet Center, Las Cumbres, LAMDA, NIST, IRSA image, ESASky, Miriade, SkyBoT, Data Lab and MOST clients are written; see
[Names, coordinates and queries](queries.md),
[Virtual Observatory](vo.md), [Errors and settings](errors.md), [Cache](cache.md) and the
developer notes.

## Packages

`AstroQuery` holds the core and the service clients, each client in a module of its own
under `src/clients`. A client that needs heavy dependencies, or has its own maintainer, can
be a package of its own, see [Service clients](clients.md).

The Virtual Observatory protocols are part of the core, as the `VO` submodule. VOTable
files are read and written by the core too, in the `VOTable` module, which depends on
nothing else in it and could become a package of its own.

## Requests

Every request goes through one transport interface. A test can then replace the network
with recorded responses. Each service keeps building a request apart from reading the
response.

See [Transport](transport.md).

## Results

A result is a table that works with [Tables.jl](https://github.com/JuliaData/Tables.jl).
It keeps the unit, UCD and description of each column, whether the service truncated it,
and the service's messages.

## Errors

- Errors are exceptions of a type of their own, which carry the server's message.
- A truncated result is returned, marked as truncated and logged as a warning.
- An empty table is a normal result.

## Targets and units

- A string given as a target is always an object name. Coordinates written as text are
  parsed explicitly.
- A radius without an angular unit is an error.
