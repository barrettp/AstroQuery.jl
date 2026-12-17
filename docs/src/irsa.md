# IRSA

The [NASA/IPAC Infrared Science Archive](https://irsa.ipac.caltech.edu/) (IRSA) holds the
catalogues of infrared and other surveys and missions: 2MASS, WISE and NEOWISE, Spitzer,
Herschel, Planck, ZTF, Euclid, SPHEREx and many more, about a thousand tables in all. Its
client, [`Irsa`](@ref AstroQuery.Irsa), is part of AstroQuery. It finds the rows of these
tables around a place, or wherever they are.

## Which catalogue

A query needs the name of a catalogue, and [`catalogs`](@ref) finds it. The columns are the
`catalog` name, the `schema` (the mission or survey that it belongs to), the `title` and the
number of `rows`. The list holds the other tables of a survey too, such as those of its
frames and images:

```julia
using AstroQuery, Unitful

irsa = Irsa()
catalogs(irsa; words = "allwise")             # names or titles that hold the words
catalogs(irsa; schema = "wise")               # everything of WISE and NEOWISE
columns(irsa, "fp_psc")                       # the columns of the 2MASS point sources
```

## Around a place

With a `radius`, or a `width` and a `height`, a query gives the rows around an object or
coordinates, the nearest first. The column `dist` is the distance of each, in arcseconds. A
catalogue can have hundreds of columns, so name those that you need:

```julia
query(irsa, "M 31"; catalog = "fp_psc", radius = 0.01u"°",
      columns = ["designation", "j_m", "h_m", "k_m"])
query(irsa, parsecoords("10.68 41.27"); catalog = "fp_psc", width = 0.02u"°", height = 0.01u"°")
```

Without a size, a name finds the rows within ten arcseconds of the object, which is enough
to identify a source:

```julia
query(irsa, "NGC 1068"; catalog = "allwise_p3as_psd", columns = ["designation", "w1mpro", "w2mpro"])
```

The position of a row is taken from its columns `ra` and `dec`. A table that has none, or
others, such as the tables of images, cannot be asked by place, but with ADQL.

## Filters, and the sky

`filters` say what a row has to meet: a value, a list of values, a `(from, to)` pair of
numbers for a range, or a comparison such as `<(2)`. They also work anywhere in the sky. IRSA
holds catalogues of billions of rows, so a query without a place needs filters or a `maxrec`:

```julia
query(irsa, "M 31"; catalog = "fp_psc", radius = 0.02u"°",
      columns = ["designation", "j_m"], filters = ["j_m" => (10, 12), "cc_flg" => "000"])
query(irsa; catalog = "fp_psc", columns = ["designation", "j_m"], filters = "j_m" => <(2), maxrec = 20)
```

A result that `maxrec`, or a limit of IRSA, cut short is returned with a warning, and
[`istruncated`](@ref AstroQuery.istruncated) is then `true`.

## ADQL and jobs

What these cannot say is written in ADQL for IRSA's [TAP service](vo.md), which can also run
a query as a job, to be fetched when it is done:

```julia
tap = AstroQuery.VO.TAPService(irsa)
query(tap, "SELECT TOP 10 designation, j_m FROM fp_psc WHERE j_m < 5")

job = submit(irsa, "SELECT TOP 1000 designation, ra, dec, j_m FROM fp_psc WHERE j_m < 8")
result = fetch(job)
```

## Settings

Choose other addresses with `Irsa(mirrors = ...)`, or for good with the preference `irsa`.

## Not there yet

Cutouts of IRSA's images, its spectra, the Gator and other web forms, and the data of
Spitzer, WISE and other missions by observation. Only the catalogues are asked; for the
images, see [IRSA images](images.md).

## Acknowledgement

IRSA asks that work that used its data say so; its words are in
[Acknowledging IRSA](https://irsa.ipac.caltech.edu/ack.html).

## Reference

```@docs
AstroQuery.Irsa
AstroQuery.queryobject(::AstroQuery.Irsa, ::String)
AstroQuery.queryregion(::AstroQuery.Irsa, ::Union{AstroQuery.Cone,AstroQuery.Box})
AstroQuery.query(::AstroQuery.Irsa)
AstroQuery.catalogs(::AstroQuery.Irsa)
AstroQuery.columns(::AstroQuery.Irsa, ::Union{AbstractString,Symbol})
AstroQuery.submit(::AstroQuery.Irsa, ::AbstractString)
AstroQuery.VO.TAPService(::AstroQuery.Irsa)
```
