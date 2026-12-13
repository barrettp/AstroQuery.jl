# Virtual Observatory

The submodule `VO` holds the protocols that many archives share. So far it runs queries of
services of the Table Access Protocol (TAP) and waits for their results, reads what a
service says of itself, and builds the harder parts of a query. Jobs that run on after the
request, and DataLink, are not written yet.

```julia
using AstroQuery, SkyCoords, Unitful

tap = VO.TAPService("https://simbad.cfa.harvard.edu/simbad/sim-tap")
r = query(tap, "SELECT TOP 10 main_id, ra, dec FROM basic")
r.ra                              # a column
```

## Results

A result implements [Tables.jl](https://github.com/JuliaData/Tables.jl), so that, e.g.,
`DataFrame(r)` works. The unit, UCD and description of a column are its column metadata:

```julia
using DataAPI
DataAPI.colmetadata(r, :ra, "unit")     # "deg"
```

Units are the text that the service sends. They are not yet converted to `Unitful`.

A service returns no more than a number of rows. If it cuts a result short, the result is
returned all the same, a warning is logged and `istruncated(r)` is `true`.

```@docs
AstroQuery.query(::AstroQuery.VO.TAPService, ::AbstractString)
AstroQuery.Result
AstroQuery.istruncated
AstroQuery.messages
```

## Uploads

A table of your own can be used in a query, where it is called `TAP_UPLOAD` and the name
that you give it:

```julia
stars = (name = ["a", "b"], ra = [10.68, 83.82], dec = [41.27, -5.39])
query(tap, """
    SELECT s.name, b.main_id FROM TAP_UPLOAD.stars AS s
    JOIN basic AS b ON 1 = CONTAINS(POINT('ICRS', b.ra, b.dec),
                                    CIRCLE('ICRS', s.ra, s.dec, 0.001))
    """; upload = "stars" => stars)
```

## Services

```julia
VO.availability(tap)
VO.capabilities(tap).outputlimit
listcatalogs(tap)                 # the tables
listcolumns(tap, "basic")         # the columns of one, with units and UCDs
```

```@docs
AstroQuery.VO
AstroQuery.VO.TAPService
AstroQuery.VO.availability
AstroQuery.VO.capabilities
AstroQuery.listcatalogs(::AstroQuery.VO.TAPService)
AstroQuery.listcolumns(::AstroQuery.VO.TAPService, ::AbstractString)
```

## Building a query

Put values into a query with `literal` and names with `identifier`, never by pasting text
together.

```julia
where = VO.within(tap, AstroQuery.region("M 31"; radius = 0.1u"°"))
adql = "SELECT main_id FROM basic WHERE " * where * " AND otype = " * VO.literal("Star")
```

```@docs
AstroQuery.VO.literal
AstroQuery.VO.identifier
AstroQuery.VO.within
```

## What a response says

```@docs
AstroQuery.VO.querystatus
AstroQuery.VO.QueryStatus
```

## VOTable

Tables are read and written by AstroQuery itself, in the module `VOTable`, which knows
nothing of services. It can also be used for a file:

```julia
tables = VOTable.read(read("stars.xml"))
write("copy.xml", VOTable.write(first(tables)))
```

```@docs
AstroQuery.VOTable
AstroQuery.VOTable.read
AstroQuery.VOTable.write
AstroQuery.VOTable.Table
AstroQuery.VOTable.Field
AstroQuery.VOTable.Param
AstroQuery.VOTable.Info
AstroQuery.VOTable.fields
AstroQuery.VOTable.params
AstroQuery.VOTable.FormatError
```
