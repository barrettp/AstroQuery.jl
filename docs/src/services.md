# Services

SIMBAD, VizieR, MAST, HEASARC, Gaia, NED, IRSA, NRAO, CASDA, ALMA, ESO, SDSS, CADC, JPL Horizons and SBDB, the filters of the SVO, the archive of NOIRLab, the images and sets of data of the CDS, the dust maps of IRSA, the line catalogues of CDMS and JPL, the archive of Keck, the Minor Planet Center, the archive of Las Cumbres, the molecular data of LAMDA, the atomic spectra of NIST, the images of IRSA, ESASky, Miriade and SkyBoT of IMCCE, the catalogues of Data Lab, the moving object search of IRSA, the NASA Exoplanet Archive and the archives of Hubble, Euclid, XMM-Newton and INTEGRAL have clients. The others are planned, and their order may change.

## First release

The first release holds the core of the package and clients to show that the core is enough
to write them:

- [SIMBAD](simbad.md), at CDS: queries by object and by region.
- [VizieR](vizier.md), at CDS: the tables of a catalogue, by object, by region or whole, and
  the search for catalogues.
- [MAST](mast.md): observations, their data products and downloads, the catalogues that MAST holds, the searches of single missions, and image cutouts.
- [HEASARC](heasarc.md): its catalogues, the data of their rows and downloads.
- [Gaia](gaia.md): its sources and tables, and the light curves and spectra of sources.
- [NED](ned.md): its directory of objects, by name, by region and by their type and redshift.
- [IRSA](irsa.md): its catalogues, such as 2MASS and WISE, by object, by region or whole.
- [NRAO](nrao.md): its observations, by object and by region.
- [CASDA](casda.md): its observations, by the footprint, and the catalogues of its surveys.
- [ALMA](alma.md): its observations, by the footprint, the files of its members and their download.
- [ESO](eso.md): its reduced and raw data, by the footprint, its catalogues, and the files of its datasets.
- [SDSS](sdss.md): its photometric objects and spectra by position, any table of its database, and the files of spectra.
- [NASA Exoplanet Archive](exoplanets.md): the confirmed planets and their stars, by name or by position, and its other tables.
- [ESA](esa.md): the observations and catalogues of the archives of Hubble, Euclid, XMM-Newton and INTEGRAL, by place, and the files of the observations.
- [SkyView](skyview.md): the surveys of SkyView, and the addresses and files of images of any place and size cut out of them.
- [CADC](cadc.md): the observations of its collections, such as those of CFHT, JCMT and Gemini, by the footprint, and their files.
- [JPL Horizons](horizons.md): where the bodies of the Solar System are: ephemerides, positions and velocities, and orbital elements.
- [JPL SBDB](sbdb.md): the orbit and physical properties of an asteroid or a comet.
- [SVO filters](svo.md): the filters of telescopes and instruments, their zero points and transmission curves.
- [NOIRLab](noirlab.md): the files of its telescopes, such as the images of DECam, by place and by their fields, and their download.
- [CDS](cds.md): images cut out of the HiPS surveys of the sky, and which sets of data cover a place.
- [Dust maps](dust.md): the reddening, extinction and emission of the dust of the Milky Way at a place, and cutouts of the maps.
- [Spectral lines](lines.md): the lines of molecules and atoms by frequency, from CDMS and JPL.
- [Keck](keck.md): the public raw data of the instruments of the Keck telescopes, searched by place and day, and their files.
- [Minor Planet Center](mpc.md): the names, orbits and observations of asteroids and comets, and the codes of observatories.
- [Las Cumbres](lco.md): the frames that a network of robotic telescopes took, searched by place, time and instrument, and their files.
- [LAMDA](lamda.md): the energy levels, radiative transitions and collision rates of atoms, ions and molecules, for radiative transfer.
- [NIST](nist.md): the wavelengths, probabilities and energy levels of the spectral lines of atoms and ions.
- [IRSA images](images.md): the files of the images of 2MASS, WISE, Spitzer, SPHEREx and the other collections of IRSA that cover a place, and their download.
- [IMCCE](imcce.md): the ephemerides of the planets, satellites, asteroids and comets from Miriade, and the known bodies of the Solar System that are in a field at a time from SkyBoT.
- [MOST](most.md): the images of WISE and NEOWISE, 2MASS, Spitzer, PTF, ZTF, SOFIA and SPHEREx that covered a body of the Solar System, from the Moving Object Search Tool of IRSA.
- [Data Lab](datalab.md): the catalogues of the surveys of Astro Data Lab, such as the Legacy Surveys, DES, DESI, Gaia, 2MASS and WISE, around a place or by their columns.
- [ESASky](esasky.md): the catalogues, observations and spectra of Gaia, Hipparcos, XMM-Newton, Herschel, JWST, Euclid and the other missions of ESASky, around a place or by their columns.

The package also lists the [addresses of the data servers](servers.md) of many services,
including those that have no client yet.

The core includes the Virtual Observatory protocols that many archives share (TAP, UWS,
VOSI and DataLink), and name resolution.

## Later

| Order | Services |
|:--|:--|
| Next, in this order | NASA ADS (it needs a token) |
| Catalogues | X-Match (CDS) |
| Archives | The other ESA missions |
| On request | Line lists and smaller services |
