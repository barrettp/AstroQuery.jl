# HEASARC

[HEASARC](https://heasarc.gsfc.nasa.gov/), NASA's archive of high-energy astrophysics, holds
the data of Chandra, XMM-Newton, Swift, NuSTAR, NICER, ROSAT and other missions, and about a
thousand catalogues. Its client, [`Heasarc`](@ref AstroQuery.Heasarc), is part of AstroQuery.
It finds rows of catalogues, lists the data of rows and downloads them.

!!! note "Public data only"
    There is no login, so only public data can be had.

## Catalogues

A mission has a *master catalogue*, which lists its observations. Find catalogues by words of
their names and titles, and see what is in one:

```julia
using AstroQuery, Unitful

heasarc = Heasarc()
catalogs(heasarc; words = "nustar", master = true)      # numaster
columns(heasarc, "numaster")                            # its columns, with their units
```

## Rows of a catalogue

A query names its `catalog`, and searches around an object, in a circle, in a rectangle or
the whole sky:

```julia
query(heasarc, "Crab"; catalog = "numaster")                 # the catalogue's own radius
query(heasarc, "Crab"; catalog = "numaster", radius = 0.1u"°")
query(heasarc, parsecoords("83.633 22.014"); width = 1u"°", height = 0.5u"°",
      catalog = "chanmaster")

query(heasarc, "Crab"; catalog = "numaster",
      filters = ["observation_mode" => "SCIENCE",       # a value
                 "exposure_a" => >(10_000),             # a comparison
                 "time" => (58000, 59000)])             # a range, here of MJD

query(heasarc; catalog = "numaster", filters = "obsid" => ["10013038008", "10610007002"])
```

The result has the columns that HEASARC shows by default. `columns` adds others, and
`columns = :all` gives every one. HEASARC gives at most 100 000 rows; a result that was cut
short, there or at `maxrec`, is returned with a warning, and `istruncated` is then `true`.

Queries that these cannot say, such as joins of two catalogues, can be written in ADQL for
HEASARC's [TAP service](vo.md):

```julia
tap = AstroQuery.VO.TAPService("https://heasarc.gsfc.nasa.gov/xamin/vo/tap")
query(tap, "SELECT TOP 10 name, obsid, exposure_a FROM numaster ORDER BY exposure_a DESC")
```

## Data

[`products`](@ref) lists the data of rows, given as a result of a query, or as numbers of
rows (the column `__row`) with their `catalog`:

```julia
found = query(heasarc, "Crab"; catalog = "numaster")
data = products(heasarc, found.__row[1:2]; catalog = "numaster")
sum(skipmissing(data.content_length)) / 1e9                   # gigabytes

data = products(heasarc, found)                               # every row that was found
```

A whole result knows its catalogue. Numbers do not, so give the `catalog` with them.

Most rows have a folder, such as that of an observation; some have single files too. The
column `aws` gives the address of the same data in HEASARC's open bucket at Amazon, for work
done there.

## Downloads

```julia
url = data.access_url[1]                        # the folder of an observation
download(heasarc, url * "event_cl/", "events")  # one folder within it
download(heasarc, url, "observation")           # all of it
download(heasarc, data, "data")                 # all that was listed, each under its name
```

An address that ends in `/` is a folder: every file below it is got, one by one. A file that
is there is kept, and a download that stopped is taken up again, as with
[any download](files.md), so calling `download` again finishes what is missing.

## Settings

Choose another address of the TAP service with `Heasarc(mirrors = ...)`, or for good with the
preference `heasarc`.

## Not there yet

Logins, downloads from the Amazon bucket, and tables of your own in a query (which
[`AstroQuery.VO`](vo.md) can upload).

## Acknowledgement

HEASARC asks that work that used it say so. The words to use are in its
[FAQ](https://heasarc.gsfc.nasa.gov/docs/faq.html) and its
[data policy](https://heasarc.gsfc.nasa.gov/docs/heasarc/data_policy.html), which also has
what some missions ask for.

## Reference

```@docs
AstroQuery.Heasarc
AstroQuery.queryobject(::AstroQuery.Heasarc, ::String)
AstroQuery.queryregion(::AstroQuery.Heasarc, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Heasarc)
AstroQuery.catalogs(::AstroQuery.Heasarc)
AstroQuery.columns(::AstroQuery.Heasarc, ::Union{AbstractString,Symbol})
AstroQuery.products(::AstroQuery.Heasarc, ::Any)
Base.download(::AstroQuery.Heasarc, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Heasarc, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
