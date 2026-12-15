# Gaia

The [Gaia archive](https://gea.esac.esa.int/archive/) of ESA holds the sources of the Gaia
mission: their positions, parallaxes, proper motions, photometry and spectra, with many
tables of derived quantities, in several data releases. Its client,
[`Gaia`](@ref AstroQuery.Gaia), is part of AstroQuery. It finds sources, lists the data of
single sources, such as light curves and spectra, and downloads them.

!!! note "Public data, and a busy service"
    There is no login, so only public data can be had, and the limits of anonymous users
    hold. The archive can be slow to answer, above all the lists and files of the data of
    sources, so the client gives them up to 600 seconds.

## Sources

```julia
using AstroQuery, Unitful

gaia = Gaia()
query(gaia, "M 67")                          # within 1 arcminute, the nearest first
query(gaia, "M 67"; radius = 0.1u"°")
query(gaia, parsecoords("132.84 11.81"); width = 0.1u"°", height = 0.05u"°")
```

The answer is an [`AstroQuery.Result`](@ref) with a row for each source, the nearest to the
middle first, and the column `dist`, the distance in degrees. Without `columns` it has every
column of `gaia_source`, more than a hundred; name the ones that you need:

```julia
query(gaia, "M 67"; radius = 0.1u"°", columns = ["ra", "dec", "parallax", "phot_g_mean_mag"],
      filters = ["phot_g_mean_mag" => <(15), "parallax" => (1.0, 1.4)])
```

A `filters` entry is a column and what it may hold: a value (`true` and `false` for the
columns that hold such), a list of values, a `(from, to)` pair of numbers or a comparison
such as `<(15)`. A table of sources always has its `source_id`.

Gaia has several data releases, each in a schema of its own. `Gaia()` asks the fourth,
`Gaia(release = 3)` the third. A table is of that release unless it is named in full:

```julia
query(Gaia(release = 3), "M 67"; radius = 0.01u"°")
query(gaia, "M 67"; catalog = "gaiadr3.gaia_source")      # another release
query(gaia; catalog = "vari_rrlyrae", maxrec = 10)        # a table without positions
query(gaia; filters = "source_id" => 66714384142368256)
```

The position of an object is the one that its name gives, not the one that it had at the
epoch of the release, so a star that moves fast can lie farther away than the radius.

## Tables

Gaia has hundreds of tables. Find them by words of their names and titles, and see what is in
one:

```julia
catalogs(gaia; words = "dr4 variable")
columns(gaia, "vari_rrlyrae")           # with units and descriptions
```

## Many rows, and ADQL

A query is waited for, and the archive gives it at most 50 000 rows and about a minute. Ask
for more with `maxrec`, and it is run as a [job](vo.md), which is removed when its result has
been read. A result that was cut short is returned with a warning, and `istruncated` is then
`true`.

```julia
query(gaia; columns = ["source_id", "ra", "dec"], maxrec = 200_000,
      filters = "phot_g_mean_mag" => <(8))
```

Anything else is written in ADQL, for the TAP service of the archive:

```julia
query(VO.TAPService(gaia), "SELECT TOP 10 source_id, ra, dec FROM gaiadr4.gaia_source")
job = submit(gaia, "SELECT source_id FROM gaiadr4.gaia_source WHERE parallax > 100")
```

A rectangle is searched as the polygon of its corners and also as the circle around it, as
the archive finds a circle fast and a polygon only by going through all of its sources.

## Data of sources

Light curves, spectra and other data of single sources are not in the tables. [`products`](@ref)
lists them: a row for each kind of data that a source has, such as `EPOCH_PHOTOMETRY`,
`XP_SAMPLED` or `RVS`.

```julia
found = query(gaia, parsecoords("56.75 24.12"); radius = 0.5u"°", columns = "phot_g_mean_mag",
              filters = "phot_variable_flag" => "VARIABLE", maxrec = 5)
data = products(gaia, found)                  # or source numbers, or designations
curves = data.access_url[data.type .== "EPOCH_PHOTOMETRY"]
```

The archive lists 50 sources at once, so more are asked for in turn, and it can take minutes.
The kinds of data depend on the release.

## Downloads

```julia
download(gaia, curves[1], "curve.xml")                  # one file
download(gaia, curves, "data")                          # several, into a folder
download(gaia, data, "data"; format = "csv")            # all that were listed
```

A file is named for the kind of data, the release and the source, as in
`EPOCH_PHOTOMETRY-DR4-66714384142368256.xml`. The `format` is `votable` (the default),
`votable_plain`, `fits`, `csv` or `ecsv`; read a VOTable with
[`VOTable.read`](@ref AstroQuery.VOTable.read). A source that has no data of a kind gets no
file, and the archive's empty answer throws an [`EmptyResponse`](@ref AstroQuery.EmptyResponse).
A file that is there is kept, as with [any download](files.md).

## Settings

Choose other addresses with `Gaia(mirrors = ..., datalink = ...)`, or for good with the
preferences `gaia` and `gaiadatalink`.

## Not there yet

Logins, tables of your own in the archive, cross-matches that the archive runs for you and the
files of images.

## Acknowledgement

Gaia asks that work that used its data say so and cite the mission and the data release; the
words are in its [credit and citation instructions](https://gea.esac.esa.int/archive/documentation/GDR4/Miscellaneous/sec_credit_and_citation_instructions/)
and its [credits](https://www.cosmos.esa.int/web/gaia-users/credits).

## Reference

```@docs
AstroQuery.Gaia
AstroQuery.queryobject(::AstroQuery.Gaia, ::String)
AstroQuery.queryregion(::AstroQuery.Gaia, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Gaia)
AstroQuery.catalogs(::AstroQuery.Gaia)
AstroQuery.columns(::AstroQuery.Gaia, ::Union{AbstractString,Symbol})
AstroQuery.products(::AstroQuery.Gaia, ::Any)
AstroQuery.submit(::AstroQuery.Gaia, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Gaia)
Base.download(::AstroQuery.Gaia, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Gaia, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
