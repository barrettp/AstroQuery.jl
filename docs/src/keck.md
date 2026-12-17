# Keck

The [Keck Observatory Archive](https://koa.ipac.caltech.edu/) (KOA) holds the raw data of the
instruments of the two Keck telescopes on Maunakea. Its client,
[`Keck`](@ref AstroQuery.Keck), is part of AstroQuery.

## Files of an instrument

The archive has a table of files for each instrument, so a query names one:

```julia
using AstroQuery, Unitful

keck = Keck()
found = query(keck, "M 31"; instrument = "hires", radius = 0.1u"°")
found = query(keck, parsecoords("83.82 -5.39"); instrument = "nirc2", width = 0.2u"°", height = 0.1u"°")
```

The instruments are `"deimos"`, `"esi"`, `"guider"`, `"hires"`, `"kcwi"`, `"kpf"`, `"lris"`,
`"lws"`, `"mosfire"`, `"nirc"`, `"nirc2"`, `"nires"`, `"nirspec"` and `"osiris"`. To search
several, ask each in turn.

A place finds the files whose position, where the telescope pointed, is inside it, nearest
first. The column `dist` is the distance in degrees from the middle. Without a radius, an
object name means a circle of one arcminute.

## Days and other conditions

`dates` takes a day, or the first and the last of a range, in UT, and `filters` says what
columns have to hold:

```julia
query(keck; instrument = "hires", dates = "2020-01-31")
query(keck, "M 31"; instrument = "hires", dates = ("2000-01-01", "2010-12-31"),
      filters = ["koaimtyp" => "object", "elaptime" => >(600)])
```

`koaimtyp` is `"object"` for an exposure of the sky, and other values mark calibrations.

## Columns

A query selects a short list of columns, among them `koaid`, `targname`, `ra`, `dec`,
`utdatetime`, `elaptime`, `progpi` and `filehand`. `columns = :all` gives every one, several
hundred for most instruments, and `columns` lists them with what each means:

```julia
columns(keck, "hires")
query(keck, "M 31"; instrument = "hires", columns = ["koaid", "slitwidt", "xdangl"])
```

## Files

`download` gets the file that a `filehand` names, or all those of a result:

```julia
found = query(keck, "HR 8799"; instrument = "nirc2", maxrec = 3)
download(keck, found, "data")                  # into the folder data
download(keck, found.filehand[1], "first.fits")
```

The files are raw, so reducing them needs calibrations too, which are files of the same
instrument with another `koaimtyp`.

## What is proprietary

The data of a program are its own for a while, mostly 18 months or longer (`propint`, in
months). The archive leaves such files out of what it answers, and there is no login, so
they cannot be had here.

## ADQL

The TAP service can be asked anything in ADQL:

```julia
query(VO.TAPService(Keck()), "SELECT DISTINCT targname FROM koa_hires WHERE progpi = 'J.Brodie'")
```

It takes the rows of `TOP` *before* `ORDER BY` puts them in order. For the first rows of an
order, give `maxrec` in place of `TOP`, as the client does.

## Settings

The addresses are those of `servers("keck")`. Choose others with
`Keck(mirrors = ..., files = ...)`, or for good with the preferences `keck` and `keckfiles`.

Acknowledge the archive if you use its data, as
[its guide](https://koa.ipac.caltech.edu/UserGuide/) asks.

## Not there yet

Logging in for one's own proprietary data, finding the calibrations that belong to an
observation, the reduced data that the archive has for some instruments, and queries of
several instruments at once.

## Reference

```@docs
AstroQuery.Keck
AstroQuery.queryregion(::AstroQuery.Keck, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.queryobject(::AstroQuery.Keck, ::String)
AstroQuery.query(::AstroQuery.Keck)
AstroQuery.columns(::AstroQuery.Keck, ::Any)
AstroQuery.VO.TAPService(::AstroQuery.Keck)
Base.download(::AstroQuery.Keck, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Keck, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
