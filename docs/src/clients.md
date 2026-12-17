# Service clients

This is how a client of a service is written, and what it promises. The clients for
[SIMBAD](simbad.md), [VizieR](vizier.md), [MAST](mast.md), [HEASARC](heasarc.md),
[Gaia](gaia.md), [NED](ned.md), [IRSA](irsa.md), [NRAO](nrao.md), [CASDA](casda.md), [ALMA](alma.md), [ESO](eso.md), [SDSS](sdss.md), the [NASA Exoplanet Archive](exoplanets.md), [ESA](esa.md), [SkyView](skyview.md), [CADC](cadc.md), [Horizons](horizons.md), [SBDB](sbdb.md), [SVO filters](svo.md), [NOIRLab](noirlab.md), those of the [CDS](cds.md), that of the [dust maps](dust.md) of IRSA those of the [line catalogues](lines.md) CDMS and JPL that of the [Keck archive](keck.md), that of the [Minor Planet Center](mpc.md) that of [Las Cumbres Observatory](lco.md) that of [LAMDA](lamda.md), that of [NIST](nist.md), the [image search](images.md) of IRSA, that of [ESASky](esasky.md), those of [IMCCE](imcce.md) that of [Data Lab](datalab.md) and that of [MOST](most.md) are part of AstroQuery, in `src/clients`.

A client is a subtype of [`AstroQuery.AbstractService`](@ref) with methods for what
[`query`](@ref) calls. The core reads the target and the sizes, so a client does not.

```julia
struct MyService <: AstroQuery.AbstractService end

function AstroQuery.queryobject(service::MyService, name::String; limit = 100)
    request = AstroQuery.Request("GET", url; query = (object = name, limit), cache = "myservice")
    response = AstroQuery.perform(request)
    # ...
end

function AstroQuery.queryregion(service::MyService, cone::AstroQuery.Cone; limit = 100)
    ra, dec = rad2deg(cone.center.ra), rad2deg(cone.center.dec)
    # ... cone.radius is in degrees
end
```

A client that does not do rectangles defines no method for [`AstroQuery.Box`](@ref). The
other verbs, such as [`images`](@ref), are defined by adding methods to them.

## What a client promises

**Its place.** It is a file in `src/clients`, holding a module of its own, and AstroQuery
exports its type. A client that needs heavy dependencies, has its own maintainer or is still
changing can be a package of its own instead: start from the template in
`template/AstroQueryExample`. It can move into AstroQuery later. Either way it has one type
for the service, a subtype of `AbstractService`, and a named maintainer, listed
[below](#Maintainers).

**The public names only.** It uses what AstroQuery exports or declares public, which is what
these pages document, so that it can be a package or a part of AstroQuery. A test checks
this, see `test/clients/names.jl`. Something that is missing is added to the core first.

**The verbs.** It adds methods to the verbs of AstroQuery and makes up no new names for what
they already say. A string as a target is always an object name. A size has a unit of angle,
which the core checks.

**Results.** A query returns a table that implements Tables.jl, usually an
[`AstroQuery.Result`](@ref), or a [`TableList`](@ref) of them where a service answers with
several. No rows is a normal result. A result that the service cut short
is returned, with [`istruncated`](@ref AstroQuery.istruncated) `true` and a warning.

**Errors.** It throws subtypes of [`AstroQuery.AstroQueryError`](@ref): `InvalidQuery` for a
query that is wrong, with the message of the service, and `RemoteServiceError` or
`QueryTimeout` for a service that failed. It moves on to a mirror only for a failure that a
mirror can mend.

**Requests.** It sends them with [`AstroQuery.perform`](@ref), or through `VO`, so that
timeouts, redirects, the cache, redaction and offline tests work. It builds its request
apart from reading the response. Values go into ADQL with `VO.literal` and names with
`VO.identifier`. A `POST` that only asks something is made with `repeatable = true`, so that
it can be made again after a failure.

**Settings.** The addresses can be changed, by a keyword and by a preference.

**Mirrors.** Where a service has several addresses, the client holds them in an
[`AstroQuery.Mirrors`](@ref) and sends each query with
[`AstroQuery.trymirrors`](@ref), which remembers the mirror that answered:

```julia
struct MyService <: AstroQuery.AbstractService
    mirrors::AstroQuery.Mirrors
end

MyService(; mirrors = AstroQuery.preferred("myservice", ADDRESSES)) =
    MyService(AstroQuery.Mirrors(mirrors))

function AstroQuery.queryobject(service::MyService, name::String)
    return AstroQuery.trymirrors(service.mirrors) do url
        # ... send the request to `url` and read the response
    end
end
```

**Tests.** They need no network: record the answers of the service with a
[`AstroQuery.RecordTransport`](@ref), read the files before committing them, and replay
them. One cheap query goes into `live/runtests.jl`, which is run on a schedule.

**Documentation.** A page in `docs/src` with examples, and the acknowledgement that the
service asks for.

## Maintainers

A maintainer answers the issues about a client and keeps it working when its service
changes.

| Client | Service | Maintainer |
|:--|:--|:--|
| [`Simbad`](simbad.md) | SIMBAD | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Vizier`](vizier.md) | VizieR | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Mast`](mast.md) | MAST | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Heasarc`](heasarc.md) | HEASARC | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Gaia`](gaia.md) | Gaia archive | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Ned`](ned.md) | NED | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Irsa`](irsa.md) | IRSA | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Nrao`](nrao.md) | NRAO | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Casda`](casda.md) | CASDA | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Alma`](alma.md) | ALMA | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Eso`](eso.md) | ESO | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Sdss`](sdss.md) | SDSS | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Exoplanets`](exoplanets.md) | NASA Exoplanet Archive | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Esa`](esa.md) | ESA archives of Hubble, Euclid, XMM-Newton and INTEGRAL | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`SkyView`](skyview.md) | SkyView images of the sky | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Cadc`](cadc.md) | CADC | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Horizons`](horizons.md) | JPL Horizons | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Sbdb`](sbdb.md) | JPL Small-Body Database | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Svo`](svo.md) | SVO Filter Profile Service | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Noirlab`](noirlab.md) | NOIRLab Astro Data Archive | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Hips`](cds.md), [`MocServer`](cds.md) | CDS hips2fits and MocServer | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Dust`](dust.md) | IRSA dust maps | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Cdms`](lines.md), [`JplSpec`](lines.md) | CDMS and JPL spectral line catalogues | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Keck`](keck.md) | Keck Observatory Archive | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Mpc`](mpc.md) | Minor Planet Center | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Lco`](lco.md) | Las Cumbres Observatory archive | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Lamda`](lamda.md) | Leiden Atomic and Molecular Database | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Nist`](nist.md) | NIST Atomic Spectra Database | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`IrsaImages`](images.md) | IRSA image search | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Esasky`](esasky.md) | ESASky catalogues, observations and spectra | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Miriade`](imcce.md), [`Skybot`](imcce.md) | IMCCE ephemerides and known bodies in a field | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Datalab`](datalab.md) | NOIRLab Astro Data Lab catalogues | Paul Barrett ([@barrettp](https://github.com/barrettp)) |
| [`Most`](most.md) | IRSA Moving Object Search Tool | Paul Barrett ([@barrettp](https://github.com/barrettp)) |

## The names

```@docs
AstroQuery.AbstractService
AstroQuery.queryobject
AstroQuery.queryregion
AstroQuery.region
AstroQuery.currenttimeout
AstroQuery.Cone
AstroQuery.Box
```

See [Making requests](requests.md) and [Downloads and mirrors](files.md) for what a client
builds on.
