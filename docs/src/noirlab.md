# NOIRLab

The [Astro Data Archive](https://astroarchive.noirlab.edu) of NSF's NOIRLab holds the files
of the telescopes that NOIRLab and its partners run, such as the images of DECam and Mosaic.
Its client, [`Noirlab`](@ref AstroQuery.Noirlab), is part of AstroQuery. It finds the files
that cover a place or whose fields hold given values, lists the fields, and downloads the
files that are public.

```julia
using AstroQuery, Unitful

noirlab = Noirlab()
found = query(noirlab, "M 83"; filters = "instrument" => "decam", maxrec = 10)
```

## A place

A query of a place gives the files that cover it, one row each:

```julia
query(noirlab, "M 83"; radius = 0.5u"°",
      filters = ["instrument" => "decam", "proc_type" => "stacked", "prod_type" => "image"])
```

The archive searches a square, not a circle: it gives the files that hold the middle of the
place, and those whose middle is in the square of side twice the `radius`. A `width` and a
`height` that are equal give the side themselves; a rectangle cannot be searched. A search
often takes half a minute, and the archive fails for a square across right ascension 0.

The `filters` of a place are the values of `instrument`, `telescope`, `proc_type` (`raw`,
`instcal`, `resampled`, `stacked`, ...), `prod_type` (`image`, `dqmask`, `wtmap`, ...),
`obs_type` (`object`, `dark`, ...), `filter` and `caldat`, the date of the night. Without
`filters` the masks and weight maps come with the images.

The columns are `md5sum`, `archive_filename`, `instrument`, `telescope`, `proc_type`,
`prod_type`, `obs_type`, `filter`, `proposal`, `ra_center`, `dec_center`, `exposure`
(seconds), `file_caldat`, `file_dateobs`, `file_release_date`, `file_updated`, `filesize`
(bytes), `original_filename` and `url`. The rows are in no useful order.

## Fields

Without a place, a query asks for the files whose fields hold what the `filters` say: a
value, a `(from, to)` range of numbers or dates, or `startswith`, `endswith` or `contains`
of a text:

```julia
using Dates

query(noirlab; filters = ["instrument" => "decam", "proc_type" => "instcal",
                          "caldat" => (Date(2020, 1, 1), Date(2020, 1, 31)),
                          "ifilter" => startswith("r DECam")], maxrec = 10)
```

`columns` chooses the fields, and `columns(noirlab)` lists those that every file has, with the
filter as `ifilter`. The headers of the files of one instrument and processing have many
more, which `columns(noirlab; instrument = "decam", proc_type = "instcal")` lists. They are
searched and selected when the `filters` choose that `instrument` and `proc_type`:

```julia
query(noirlab; filters = ["instrument" => "decam", "proc_type" => "instcal",
                          "OBJECT" => contains("COSMOS")],
      columns = ["OBJECT", "AIRMASS", "url"], maxrec = 10)
```

Such a search can take minutes, above all when little or nothing is found.

A query gives 1000 rows at most unless `maxrec` asks for another number. A result that was
cut short is returned with a warning, and [`istruncated`](@ref AstroQuery.istruncated) is
then `true`.

## Files

`download` gets one file into a path, or those of a result into a folder, under the names
that they have in the archive:

```julia
found = query(noirlab, "M 83"; filters = ["instrument" => "decam", "prod_type" => "image"],
              maxrec = 2)
download(noirlab, found.url[1], "m83.fits.fz")
download(noirlab, found, "decam")       # everything: mind the size
```

Mind the size, which is the column `filesize`: an image of DECam is hundreds of megabytes.
Files are public some time after they are taken, usually more than a year; there is no login,
so the others cannot be had.

## Settings

Choose another address with `Noirlab(mirrors = ...)`, or for good with the preference
`noirlab`. The client waits for up to five minutes for an answer, or as long as
`Noirlab(timeout = ...)` says.

## Not there yet

The search of single detectors, the headers of a file, cutouts, the login for files that are
not public, and the catalogues of [Astro Data Lab](https://datalab.noirlab.edu), which its
TAP service already gives to [`query`](vo.md).

## Reference

```@docs
AstroQuery.Noirlab
AstroQuery.queryobject(::AstroQuery.Noirlab, ::String)
AstroQuery.queryregion(::AstroQuery.Noirlab, ::AstroQuery.Cone)
AstroQuery.query(::AstroQuery.Noirlab)
AstroQuery.columns(::AstroQuery.Noirlab)
Base.download(::AstroQuery.Noirlab, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Noirlab, ::AstroQuery.Result, ::AbstractString)
```
