# SDSS

The [Sloan Digital Sky Survey](https://www.sdss.org/) imaged a third of the sky in five
bands and took the spectra of millions of stars, galaxies and quasars. Its
[SkyServer](https://skyserver.sdss.org/) answers queries of its database. The client,
[`Sdss`](@ref AstroQuery.Sdss), is part of AstroQuery. It finds the photometric objects and
the spectra around a place, queries any table of the database, lists the files of spectra,
and downloads them.

SkyServer has no TAP service. It takes queries written in the SQL of its database, and the
client writes them, and reads the answer, which is CSV, so that each column is read as
integers, as reals or as text, whichever it holds, and an empty cell is `missing`. The
release is `"dr19"` unless another is chosen with `Sdss(release = "dr18")`.

## Around a place

A query with a name or with coordinates finds the objects in a circle or a rectangle, the
nearest first. A name alone gives the circle of 10 arcseconds around the object:

```julia
using AstroQuery, Unitful

sdss = Sdss()
query(sdss, "Mrk 421")
query(sdss, "Mrk 421"; radius = 0.01u"°", columns = ["objid", "type", "r"])
query(sdss, "Mrk 421"; width = 0.02u"°", height = 0.01u"°", maxrec = 20)
```

The column `dist` is the distance from the middle, in degrees. A rectangle is one in right
ascension and declination, as SkyServer takes it. SDSS has not covered the whole sky,
and an object that it has not observed gives no rows: the Crab Nebula is not there, but
Mrk 421 and M 101 are.

The usual columns of the photometric objects, `catalog = "PhotoObj"`, are `objid`, `ra`,
`dec`, `type` (3 for a galaxy, 6 for a star), the magnitudes `u`, `g`, `r`, `i` and `z`, and
the `run`, `camcol` and `field` of the image. Ask for others with `columns`, or for all 509
of them with `columns = :all`. `columns(sdss)` lists them, with their units, and
`columns(sdss, "SpecObj")` lists those of the spectra.

## Spectra

The spectra are in the table `SpecObj`. Mind that the position of a spectrum is that of its
fibre:

```julia
found = query(sdss, "M 101"; radius = 0.5u"°", catalog = "SpecObj")
found.class, found.z      # "GALAXY", "STAR" or "QSO", and the redshift
```

The usual columns are `specobjid`, `plate`, `mjd`, `fiberid`, `ra`, `dec`, `class`,
`subclass`, `z` (the redshift), `zerr`, `zwarning`, `survey` and `programname`.

## Filters, and the whole table

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `<(20)`. They also work on a whole table of
the database, where a query needs filters, or a `maxrec`, because the tables hold millions
of rows:

```julia
query(sdss, "M 101"; radius = 0.5u"°", filters = ["type" => 3, "r" => (14, 19)],
      columns = ["objid", "r"])
query(sdss; catalog = "SpecObj", columns = ["specobjid", "z"],
      filters = ["class" => "QSO", "z" => (2.0, 2.01)], maxrec = 10)
query(sdss; catalog = "galSpecInfo", columns = :all, maxrec = 5)
```

`catalogs(sdss; words = "spectra")` lists the tables and the views whose name or description
holds the words. The views `PhotoObj`, `Galaxy`, `Star`, `SpecObj` and `SpecPhoto` hold the
objects that most queries need; the tables hold the rest, such as the catalogues of APOGEE
and MaNGA.

`maxrec` is the most rows that are asked for, 100000 by default for a place. SkyServer does
not say that it had more, so a result that has `maxrec` rows is returned with a warning, and
[`istruncated`](@ref AstroQuery.istruncated) is `true`.

## SQL

What these cannot say is written in SQL, which goes to SkyServer as it is. The functions of
the database, such as `dbo.fGetNearbyObjEq` and `dbo.fDistanceArcMinEq`, are there to use.
Only a select statement is accepted, and any other is refused by SkyServer, which the client
reports as [`InvalidQuery`](@ref AstroQuery.InvalidQuery):

```julia
query(sdss; sql = "SELECT TOP 5 objID, ra, dec FROM PhotoObj WHERE r < 14 AND type = 3")
```

A query on a whole table without an index can take a minute or more, and SkyServer limits
the time and the rows of a query. Larger ones are for its batch service CasJobs, which needs
a login and is not supported.

## Files

`products` lists the files of spectra, with the address of each, as a result that has the
column `specobjid`, or an identifier, or a vector of them, 200 at most at a time. `download`
gets files, one into a path, or several into a folder, each under its own name:

```julia
found = query(sdss, "M 101"; radius = 0.5u"°", catalog = "SpecObj", maxrec = 3)
data = products(sdss, found)
data.access_url
download(sdss, data.access_url[1], "spectrum.fits")
download(sdss, data, "spectra")           # everything
```

The files are FITS files of the data server of SDSS, which can be read with
[FITSFiles.jl](https://github.com/JuliaAstro/FITSFiles.jl). The address of a spectrum is
that of the release in which it was last reduced, and may be of an earlier one than the
release that was asked.

## Settings

The address of SkyServer is that of `servers("sdss")`. Choose another with
`Sdss(mirrors = ...)`, or for good with the preference `sdss`. SkyServer is slow at times,
and a query may fail to connect, so the client waits for up to five minutes for an answer
and the library's retries apply to a query that did not reach it.

## Not there yet

Cutouts and finding charts of the images, the files of the images themselves, CasJobs, and
the files of APOGEE and MaNGA.

## Reference

```@docs
AstroQuery.Sdss
AstroQuery.queryobject(::AstroQuery.Sdss, ::String)
AstroQuery.queryregion(::AstroQuery.Sdss, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Sdss)
AstroQuery.catalogs(::AstroQuery.Sdss)
AstroQuery.columns(::AstroQuery.Sdss)
AstroQuery.products(::AstroQuery.Sdss, ::Any)
Base.download(::AstroQuery.Sdss, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Sdss, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
