# Services

SIMBAD can be queried. The others are planned, and their order may change.

## First release

The first release holds the core of the package and one client to show that the core is
enough to write one:

- [SIMBAD](simbad.md), at CDS: queries by object and by region.

The package also lists the [addresses of the data servers](servers.md) of many services,
including those that have no client yet.

The core includes the Virtual Observatory protocols that many archives share (TAP, UWS,
VOSI and DataLink), and name resolution.

## Later

| Order | Services |
|:--|:--|
| Catalogues | VizieR and X-Match (CDS), Gaia, NED, IRSA, NASA Exoplanet Archive, JPL Horizons and SBDB, SVO filters |
| Archives | [MAST](https://archive.stsci.edu), [HEASARC](https://heasarc.gsfc.nasa.gov), ESO, ALMA, SDSS, ESA missions, SkyView, ADS |
| On request | Line lists and smaller services |

Where a Julia package already covers a service, as for Horizons, SBDB and the SVO filters,
AstroQuery is meant to use it and not to write it again.
