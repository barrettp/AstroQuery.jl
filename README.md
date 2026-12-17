# AstroQuery

[![Documentation](https://img.shields.io/badge/docs-dev-blue.svg)](https://barrettp.github.io/AstroQuery.jl/dev/)
[![Build Status](https://github.com/barrettp/AstroQuery.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/barrettp/AstroQuery.jl/actions/workflows/CI.yml?query=branch%3Amain)

A package for accessing astronomical web services, such as CDS, HEASARC, and MAST. Start
with [the documentation](https://barrettp.github.io/AstroQuery.jl/dev/).

```julia
using Pkg
Pkg.add(url = "https://github.com/barrettp/AstroQuery.jl")   # until a release is registered
# Pkg.add("AstroQuery")                                      # after that
```

```julia
using AstroQuery, Dates, Unitful

simbad = Simbad()
query(simbad, "M 31")                       # an object, by name
query(simbad, "M 1"; radius = 0.05u"°")     # the objects around it

# The rows of a VizieR catalogue around an object
query(Vizier(), "M 31"; radius = 0.02u"°", catalog = "II/246")

# The observations in MAST of a place, and the files of one of them
mast = Mast()
found = query(mast, "M 101"; radius = 0.02u"°", filters = "obs_collection" => "JWST")
products(mast, found.obsid[1])      # and download(mast, ...) gets them

# The NuSTAR observations in HEASARC of an object
query(Heasarc(), "Crab"; catalog = "numaster")

# The sources of Gaia around an object, the nearest first
query(Gaia(), "M 67"; radius = 0.05u"°", columns = ["ra", "dec", "parallax"])

# An object of NED, under the name that NED prefers
query(Ned(), "NGC 1068")

# The observations of the Hubble Space Telescope at an object
query(Esa("hubble"), "M 51"; columns = ["obs_id", "instrument_name"], maxrec = 10)
query(Esa("xmm"), "Crab"; maxrec = 10)
query(Esa("integral"), "Cyg X-1"; maxrec = 10)

# The addresses of images of the sky in two surveys of SkyView
imagelist(SkyView(), "M 51"; survey = ["DSS", "2MASS-J"], radius = 0.1u"°")

# The stars of the TESS Input Catalog near a place
query(Mast(), "TOI-700"; catalog = "tic", radius = 0.01u"°")

# The observations of a place in Hubble's own records, with their instruments
query(Mast(), "M 101"; mission = "hst")

# A cutout of TESS around a star, unpacked into a folder
cutouts = imagelist(Mast(), "TOI-700"; survey = "tess", pixels = 5, sector = 1)
download(Mast(), cutouts, "images")

# The planets of a star in the NASA Exoplanet Archive
query(Exoplanets(), "TRAPPIST-1"; columns = ["pl_name", "pl_rade", "pl_eqt"])

# The photometric objects of SDSS at an object, nearest first
query(Sdss(), "Mrk 421"; columns = ["objid", "type", "r"])

# The observations of NRAO of an object, and of CASDA, ALMA and ESO that cover it
query(Nrao(), "Crab"; columns = ["obs_id", "facility_name"], maxrec = 10)
query(Casda(), "NGC 1313"; columns = ["obs_id", "obs_collection"], maxrec = 10)
query(Alma(), "Crab"; columns = ["member_ous_uid", "target_name"], distinct = true)
query(Eso(), "Crab"; columns = ["dp_id", "instrument_name"], maxrec = 10)

# Where Mars will be, and the orbit of an asteroid, from JPL
ephemeris(Horizons(), "499"; start = "2027-01-01", stop = "2027-01-10")
elements(Sbdb(), "Eros")

# The filters of 2MASS, and the transmission curve of one, from the SVO
passbands(Svo(); facility = "2MASS")
transmission(Svo(), "2MASS/2MASS.J")

# The DECam images of NOIRLab that cover a galaxy
query(Noirlab(), "M 83"; filters = ["instrument" => "decam", "prod_type" => "image"], maxrec = 10)

# The GALEX data that cover a galaxy, and an image of it from the Digitized Sky Survey
query(MocServer(), "M 51"; type = "image", words = "galex")
imagelist(Hips(), "M 51"; radius = 0.1u"°")

# The reddening by the dust of the Milky Way towards a galaxy, and the extinction in each band
query(Dust(), "M 81")
extinction(Dust(), "M 81")

# The lines of carbon monoxide between two frequencies, from the catalogue of Cologne
query(Cdms(), "CO"; frequency = (100u"GHz", 400u"GHz"))

# The HIRES spectra that the Keck telescope took of a galaxy
query(Keck(), "M 31"; instrument = "hires", filters = "koaimtyp" => "object", radius = 0.2u"°")

# The orbit of an asteroid that the Minor Planet Center fitted, and what it was fitted to
elements(Mpc(), "Eros")
observations(Mpc(), "2023 FW14")

# The calibrated frames of a galaxy in the archive of Las Cumbres Observatory
query(Lco(), "M 31"; level = 91, calibrations = false, maxrec = 20)

# The levels, transitions and collision rates of HCl, for radiative transfer
query(Lamda(), "hcl")
collisions(Lamda(), "hcl"; partner = "para-H2")

# The lines of singly ionized iron between 500 and 510 nm, from the NIST Atomic Spectra Database
query(Nist(), "Fe II"; wavelength = (500u"nm", 510u"nm"))

# The WISE images that cover a galaxy, from the image search of IRSA
query(IrsaImages(), "M 81"; collection = "wise_allwise", format = "image/fits")

# The Hipparcos stars within three degrees of a galaxy, from ESASky
query(Esasky(), "M 31"; mission = "Hipparcos-2", radius = 3u"°")

# Where Ceres is for ten days, and the known asteroids around a galaxy, from IMCCE
ephemeris(Miriade(), "Ceres"; start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 10))
query(Skybot(), "M 31"; radius = 0.5u"°", epoch = DateTime(2027, 1, 1))

# The WISE images that covered an asteroid in a month, from the Moving Object Search Tool of IRSA
query(Most(), "Victoria"; catalog = "wise_merge", start = Date(2014, 5, 1), stop = Date(2014, 5, 30))

# The Gaia sources around the centre of a galaxy, from Astro Data Lab
query(Datalab(), "M 31"; catalog = "gaia_dr3.gaia_source", radius = 0.005u"°", columns = ["source_id", "ra", "dec"])

# The CFHT observations of CADC that cover a galaxy, and their files
found = query(Cadc(), "M 101"; filters = "obs_collection" => "CFHT", maxrec = 3)
products(Cadc(), found)

# The 2MASS sources of IRSA around an object, the nearest first
query(Irsa(), "M 31"; catalog = "fp_psc", radius = 0.01u"°", columns = ["designation", "j_m"])

tap = VO.TAPService("https://gea.esac.esa.int/tap-server/tap")    # any TAP service
query(tap, "SELECT TOP 10 source_id, ra, dec FROM gaiadr3.gaia_source")
```

`servers()` lists the addresses of the data servers of many services, and `servers(kind = "tap")`
those of the TAP services.

Results implement [Tables.jl](https://github.com/JuliaData/Tables.jl). The service clients
are in [`src/clients`](src/clients). A client with heavy dependencies or its own maintainer
can be a package of its own; to write one, start from
[the template](template/AstroQueryExample).
