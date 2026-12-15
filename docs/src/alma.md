# ALMA

The [ALMA Science Archive](https://almascience.org/) holds the observations of the Atacama
Large Millimeter/submillimeter Array, in Chile. Its client, [`Alma`](@ref AstroQuery.Alma),
is part of AstroQuery. It finds rows of the table of observations, lists the files of the
member observations that it finds, and downloads those that are public.

## Observations

A query asks the table of observations, `ivoa.obscore`, for the observations whose footprint
meets the place, so that a mosaic or a wide field is found by an object that lies in it,
whatever its middle. A name alone finds those that meet a circle of 10 arcseconds around the
object:

```julia
using AstroQuery, Unitful

alma = Alma()
query(alma, "Crab")
query(alma, "Crab"; radius = 0.1u"°", columns = ["member_ous_uid", "target_name"],
      distinct = true)
query(alma, "Crab"; width = 0.2u"°", height = 0.1u"°", maxrec = 20)
```

A row is a spectral window or an image of a member observation, so the rows of one
observation are many, and `distinct = true` with a few columns gives it once. The rows are in
no particular order, and the usual columns are the project (`proposal_id`), the observation
(`member_ous_uid`), `target_name`, `s_ra` and `s_dec`, the band (`band_list`) and `frequency`
in GHz, `spatial_resolution` in arcseconds, `t_exptime` in seconds, `dataproduct_type`,
`data_rights` and `obs_release_date`. Ask for others with `columns`, or for all of them with
`columns = :all`. `columns(alma)` lists the 73 columns of the table, with their units.

!!! note "A distance"
    The distance of an observation from the middle of a place is not given: the database
    of ALMA does not compute the `DISTANCE` of ADQL the way that the other archives do.

## Filters, and the sky

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `>(600)`. They also work anywhere in the sky,
where a query needs filters or a `maxrec`:

```julia
query(alma; filters = ["proposal_id" => "2016.1.00123.S"], distinct = true,
      columns = ["member_ous_uid", "target_name"])
query(alma, "M 83"; radius = 0.1u"°", filters = ["data_rights" => "Public",
                                                  "frequency" => (200, 300)])
```

## Files

`products` lists the files of member observations, with their size, as a result that has
the column `member_ous_uid`, or an identifier, or a vector of them:

```julia
found = query(alma, "Crab"; columns = "member_ous_uid", distinct = true)
data = products(alma, found)
data = products(alma, "uid://A001/X879/X41b")
data.semantics        # "#documentation", "#this", "#auxiliary", "#progenitor"
data.content_length   # in bytes
```

The files of a member are its README, its data (`#this`), the raw data of its executions
(`#progenitor`), and what goes with it (`#auxiliary`). The data are tar files of up to
hundreds of gigabytes, so look at `content_length` first. `download` gets files, one into a
path, or several into a folder, each under its own name:

```julia
readme = findfirst(==("#documentation"), data.semantics)
download(alma, data.access_url[readme], "README.txt")
download(alma, String.(data.access_url[[readme]]), "alma")    # into a folder
download(alma, data, "alma")                                  # everything: mind the size
```

There is no login, so the data that are still proprietary cannot be had: `products` lists
no file of them. `data_rights` of a row says which they are, `Public` or `Proprietary`, and
`obs_release_date` when they are released.

## ADQL and jobs

What these cannot say is written in ADQL for the [TAP service](vo.md) of ALMA, which can also
run a query as a job, to be fetched when it is done:

```julia
tap = AstroQuery.VO.TAPService(alma)
query(tap, "SELECT TOP 5 member_ous_uid, target_name FROM ivoa.obscore")

job = submit(alma, "SELECT TOP 100 member_ous_uid, target_name FROM ivoa.obscore " *
                   "WHERE proposal_id = '2016.1.00123.S'")
result = fetch(job)
```

The database takes a polygon in a footprint query only if it is closed, with its first
corner given again at the end, which the client does for a rectangle. Write the corners that
way in your own ADQL, or use `AstroQuery.VO.shape(box; closed = true)`.

## Settings

ALMA has four sites, in Europe, North America, East Asia and the world's address, which sends
on to one of them. The client asks the one of ESO first, then those of NRAO and NAOJ, and
`almascience.org` last, because a redirect gives up the form of a request. Choose other
addresses with `Alma(mirrors = ..., links = ...)`, or for good with the preferences `alma`
and `almalinks`.

## Not there yet

The source catalogue of ALMA, the simple image access service, and the staging of data
that have to be unpacked.

## Reference

```@docs
AstroQuery.Alma
AstroQuery.queryobject(::AstroQuery.Alma, ::String)
AstroQuery.queryregion(::AstroQuery.Alma, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Alma)
AstroQuery.columns(::AstroQuery.Alma)
AstroQuery.products(::AstroQuery.Alma, ::Any)
AstroQuery.submit(::AstroQuery.Alma, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Alma)
Base.download(::AstroQuery.Alma, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.Alma, ::AbstractVector{<:AbstractString}, ::AbstractString)
```
