# MAST

[MAST](https://archive.stsci.edu/), the Mikulski Archive for Space Telescopes at STScI,
holds the data of HST, JWST, TESS, Kepler and other missions. Its client,
[`Mast`](@ref AstroQuery.Mast), is part of AstroQuery. It finds observations, lists their
files and downloads them.

!!! note "Public data, and a slow service"
    There is no login yet, so only public data can be had. MAST can take minutes over a
    query, above all over a large circle, so the client gives each one 300 seconds or
    more.

## Observations

```julia
using AstroQuery, Unitful

mast = Mast()
query(mast, "M 101"; radius = 0.02u"°")      # what has observed this place
query(mast, "M 101")                         # within 0.2°, which takes longer
```

The answer is an [`AstroQuery.Result`](@ref), a row for each observation whose footprint
reaches into the circle. MAST has no search of a rectangle.

`filters` narrows the search. Each is a column and what it may hold: a value, a list of
values, or a `(from, to)` pair of numbers. Without a target, they search the whole archive:

```julia
found = query(mast, "M 101"; radius = 0.02u"°", filters = "obs_collection" => "JWST")

query(mast; filters = ["obs_collection" => "JWST",
                       "instrument_name" => ["NIRCAM/IMAGE", "MIRI/IMAGE"],
                       "t_min" => (59800, 59801)])              # a Modified Julian Date
```

A query is given at most 50 000 rows, or `maxrec`. A result with that many is returned with a
warning, and `istruncated` is then `true`.

## Data products

[`products`](@ref) lists the files of observations, given as a result of a query, an `obsid`
or a vector of them:

```julia
files = products(mast, found.obsid[1:2])
science = files.dataURI[isequal.(files.productType, "SCIENCE")]
```

Files that several observations share are listed too: `parent_obsid` is the observation
that was asked for, and `obsID` the one that a file belongs to.

## Downloads

```julia
download(mast, science[1], "image.fits")     # one file, to a path
download(mast, science[1:3], "data")        # several, into a folder
```

A file that is there is kept, and a download that stopped is taken up again, as with
[any download](files.md). In a folder the files keep their own names, and two different
files of one name are refused. A whole result of `products` can be given in place of the
URIs, which gets every file that it lists. Look at `sum(skipmissing(files.size))` first, as
it can be many gigabytes.

## Settings

Choose another address with `Mast(mirrors = ...)`, or for good with the preference `mast`.
`Mast(timeout = 30)` gives each answer 30 seconds.

## Not there yet

The catalogues of MAST, the searches of single missions, image cutouts, the addresses of
data in the cloud and logins.

## Acknowledgement

MAST asks that work that used it say so, and cite the data by their DOIs where there are
any; see its [publication guidelines](https://archive.stsci.edu/publishing/).

## Reference

```@docs
AstroQuery.Mast
AstroQuery.queryobject(::AstroQuery.Mast, ::String)
AstroQuery.queryregion(::AstroQuery.Mast, ::AstroQuery.Cone)
AstroQuery.query(::AstroQuery.Mast)
AstroQuery.products(::AstroQuery.Mast, ::Any)
Base.download(::AstroQuery.Mast, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Mast, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
