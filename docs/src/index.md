# AstroQuery.jl

A package for accessing astronomical web services, such as CDS, HEASARC, and MAST. It is
written in Julia, along the lines of Python's
[astroquery](https://astroquery.readthedocs.io).

!!! warning "Early development"
    TAP services can be queried, also with jobs, object names resolved, and SIMBAD,
    VizieR, MAST, HEASARC, Gaia, NED, IRSA, NRAO, CASDA, ALMA, ESO, SDSS, CADC, JPL Horizons and SBDB, the filters of the SVO, the archive of NOIRLab, the images and sets of data of the CDS, the dust maps of IRSA, the line catalogues of CDMS and JPL, the archive of Keck, the Minor Planet Center, the archive of Las Cumbres, the molecular data of LAMDA, the atomic spectra of NIST, the images of IRSA, ESASky, Miriade and SkyBoT of IMCCE, the catalogues of Data Lab, the moving object search of IRSA, the NASA Exoplanet Archive and the archives of Hubble, Euclid, XMM-Newton and INTEGRAL asked through clients of their own. Names may still change.

## Installation

AstroQuery needs Julia 1.10.10 or later. Once the first release is in the General registry,
add it with

```julia
using Pkg
Pkg.add("AstroQuery")
```

Until then, add it from its repository:

```julia
using Pkg
Pkg.add(url = "https://github.com/barrettp/AstroQuery.jl")
```

## First queries

The examples also use Unitful, for the units of angle: `Pkg.add("Unitful")`.

Ask SIMBAD about an object, or about the objects around it:

```julia
using AstroQuery, Unitful

simbad = Simbad()
query(simbad, "M 31")                       # an object, by name
query(simbad, "M 1"; radius = 0.05u"°")     # the objects around it
```

Ask for the rows of a VizieR catalogue around an object:

```julia
query(Vizier(), "M 31"; radius = 0.02u"°", catalog = "II/246")
```

Ask MAST for the observations of a place, and for the files of one of them:

```julia
mast = Mast()
found = query(mast, "M 101"; radius = 0.02u"°", filters = "obs_collection" => "JWST")
files = products(mast, found.obsid[1])
```

Ask HEASARC for the NuSTAR observations of the Crab:

```julia
query(Heasarc(), "Crab"; catalog = "numaster")
```

Ask Gaia for the sources around an object, the nearest first:

```julia
query(Gaia(), "M 67"; radius = 0.05u"°", columns = ["ra", "dec", "parallax"])
```

Ask NED for an object, under the name that it prefers:

```julia
query(Ned(), "NGC 1068")
```

Ask IRSA for the 2MASS sources around an object, the nearest first:

```julia
query(Irsa(), "M 31"; catalog = "fp_psc", radius = 0.01u"°", columns = ["designation", "j_m"])
```

Ask any TAP service, here that of Gaia, with a query in ADQL:

```julia
tap = VO.TAPService("https://gea.esac.esa.int/tap-server/tap")
result = query(tap, "SELECT TOP 10 source_id, ra, dec FROM gaiadr3.gaia_source")
```

A result is a table that works with [Tables.jl](https://github.com/JuliaData/Tables.jl), so
that it can be given to anything that reads a table, such as a `DataFrame`. `servers()`
lists the addresses of the data servers of many services.

## Where to look

- [Services](services.md): which web services are planned, and in what order.
- [SIMBAD](simbad.md): its client, `Simbad`.
- [VizieR](vizier.md): its client, `Vizier`.
- [MAST](mast.md): its client, `Mast`.
- [HEASARC](heasarc.md): its client, `Heasarc`.
- [Gaia](gaia.md): its client, `Gaia`.
- [NED](ned.md): its client, `Ned`.
- [IRSA](irsa.md): its client, `Irsa`.
- [NRAO](nrao.md): its client, `Nrao`.
- [CASDA](casda.md): its client, `Casda`.
- [ALMA](alma.md): its client, `Alma`.
- [ESO](eso.md): its client, `Eso`.
- [SDSS](sdss.md): its client, `Sdss`.
- [Exoplanet Archive](exoplanets.md): its client, `Exoplanets`.
- [ESA](esa.md): its client, `Esa`, for Hubble, Euclid, XMM-Newton and INTEGRAL.
- [SkyView](skyview.md): its client, `SkyView`, for images of the sky.
- [CADC](cadc.md): its client, `Cadc`.
- [JPL Horizons](horizons.md) and [SBDB](sbdb.md): their clients, `Horizons` and `Sbdb`, for the
  Solar System.
- [SVO filters](svo.md): its client, `Svo`, for filters and their transmission curves.
- [NOIRLab](noirlab.md): its client, `Noirlab`.
- [CDS](cds.md): its clients, `Hips` for images and `MocServer` for what covers a place.
- [Dust maps](dust.md): its client, `Dust`, for reddening and extinction.
- [Spectral lines](lines.md): their clients, `Cdms` and `JplSpec`, for the lines of molecules.
- [Keck](keck.md): its client, `Keck`, for the data of the Keck telescopes.
- [Minor Planet Center](mpc.md): its client, `Mpc`, for asteroids and comets.
- [Las Cumbres](lco.md): its client, `Lco`, for the frames of a network of robotic telescopes.
- [LAMDA](lamda.md): its client, `Lamda`, for the levels, transitions and collision rates of molecules.
- [NIST](nist.md): its client, `Nist`, for the lines and energy levels of atoms and ions.
- [IRSA images](images.md): its client, `IrsaImages`, for the images of IRSA that cover a place, and their files.
- [IMCCE](imcce.md): its clients, `Miriade` for the ephemerides of bodies of the Solar System and `Skybot` for the known bodies in a field.
- [MOST](most.md): its client, `Most`, for the images of IRSA that covered a body of the Solar System, and where it was.
- [Data Lab](datalab.md): its client, `Datalab`, for the catalogues of the surveys of NOIRLab's Astro Data Lab, around a place or by their columns.
- [ESASky](esasky.md): its client, `Esasky`, for the catalogues, observations and spectra of the missions that ESASky shows, around a place or by their columns.
- [Design](design.md): how the package is meant to behave.
- [Names, coordinates and queries](queries.md): what you can call.
- [Virtual Observatory](vo.md): TAP queries and jobs, DataLink, service metadata, ADQL and
  VOTable.
- [Errors and settings](errors.md): what you can catch and configure.
- [Cache](cache.md): which responses are kept, and for how long.
- [Service clients](clients.md), [Making requests](requests.md),
  [Downloads and mirrors](files.md), [Transport](transport.md) and [Testing](testing.md):
  notes for contributors.
