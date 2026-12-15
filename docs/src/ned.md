# NED

The [NASA/IPAC Extragalactic Database](https://ned.ipac.caltech.edu/) (NED) is a directory of
objects beyond the Milky Way, and of many within it: galaxies, quasars, clusters, radio and
X-ray sources and more. For each it holds a name that it prefers, a position, a type and a
redshift, and counts of what else it has of it, such as images and spectra. Its client,
[`Ned`](@ref AstroQuery.Ned), is part of AstroQuery. It finds the rows of this directory.

!!! note "Slow answers"
    NED holds hundreds of millions of objects. A query that it has to search the whole sky
    for, or that gives many thousands of rows, can take up to a minute, and NED stops a
    query that takes longer, whether it is waited for or run as a job. A query that was
    stopped throws a [`RemoteServiceError`](@ref AstroQuery.RemoteServiceError). Ask for
    a smaller place or fewer rows, with `maxrec`.

## An object

NED looks a name up itself, and answers with the name that it prefers, so different names
of one object find one row:

```julia
using AstroQuery, Unitful

ned = Ned()
query(ned, "NGC 1068")                       # a table of one row: Messier 077
query(ned, "Andromeda"; columns = ["prefname", "ra", "dec", "z"])
```

A name that NED does not know throws a [`ResolveError`](@ref AstroQuery.ResolveError).

## Around a place

With a `radius`, or a `width` and a `height`, a query gives the objects around an object or
coordinates, the nearest first. The column `dist` is the distance of each, in degrees:

```julia
query(ned, "M 31"; radius = 0.01u"°", columns = ["prefname", "prefphytype"])
query(ned, parsecoords("10.68 41.27"); width = 0.02u"°", height = 0.01u"°")
```

## Filters, and the sky

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `>(6)`. They also work anywhere in the sky, where
a query needs filters or a `maxrec`:

```julia
query(ned, "M 31"; radius = 0.02u"°", filters = "prefphytype" => "Nova")
query(ned; filters = ["prefphytype" => "QSO", "z" => (6.5, 7.0)], maxrec = 20)
```

`columns(ned)` lists the columns of the directory: among them `prefname`, `ra` and `dec`,
`prefphytype` (the type, such as `G` for a galaxy or `QSO`), `z` and its uncertainty `zunc`,
and the counts `n_images`, `n_spectra` and `n_gphot`, of what NED holds of the object.

## ADQL and jobs

What these cannot say is written in ADQL for NED's [TAP service](vo.md), which can also run
a query as a job, to be fetched when it is done:

```julia
tap = AstroQuery.VO.TAPService(ned)
query(tap, "SELECT TOP 10 prefname, z FROM NEDTAP.objdir WHERE z > 6.5")

job = submit(ned, "SELECT TOP 1000 prefname, ra, dec FROM NEDTAP.objdir WHERE z > 7")
result = fetch(job)
```

## Settings

Choose other addresses with `Ned(mirrors = ..., lookup = ...)`, or for good with the
preferences `ned` and `nedlookup`.

## Not there yet

NED's other tables, which are not in its TAP service: photometry, redshifts, positions and
diameters of an object, its references and notes, and its images and spectra. Neither are
searches by reference code or by IAU name.

## Acknowledgement

NED asks that work that used it say so; its words are in
[Acknowledging NED](https://ned.ipac.caltech.edu/Documents/Overview/Acknowledgments).

## Reference

```@docs
AstroQuery.Ned
AstroQuery.queryobject(::AstroQuery.Ned, ::String)
AstroQuery.queryregion(::AstroQuery.Ned, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Ned)
AstroQuery.columns(::AstroQuery.Ned)
AstroQuery.submit(::AstroQuery.Ned, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Ned)
```
