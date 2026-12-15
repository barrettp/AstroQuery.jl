# Virtual Observatory

The submodule `VO` holds the protocols that many archives share. It runs queries of
services of the Table Access Protocol (TAP), while you wait or as jobs, follows DataLink
from a row to what belongs to it, reads what a service says of itself, and builds the harder
parts of a query.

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

## Jobs

A query that is waited for is cut off by the service after a short time. A longer one is
run as a job, which the service runs on its own:

```julia
job = submit(tap, "SELECT main_id, ra, dec FROM basic WHERE otype = 'QSO'")
wait(job; timeout = 600)          # asks now and then until the job is over
r = fetch(job)                    # an AstroQuery.Result
delete!(job)
```

`fetch` waits by itself, so `wait` is only needed to wait without fetching. A job stays on
the service until it is removed, or until the time of its destruction, and its address is
all that is needed to come back to it, also in a later session:

```julia
job.url                           # keep this
job = VO.Job(url)                 # and later
VO.phase(job)                     # :queued, :executing, :completed, ...
VO.status(job)                    # also its times, its query and why it failed
```

`abort(job)` stops a job, and `jobs(tap)` returns the jobs that a service lets you see,
which may be those of others too, or none. Jobs are not cached.

```@docs
AstroQuery.submit
AstroQuery.VO.Job
AstroQuery.VO.phase
AstroQuery.VO.status(::AstroQuery.VO.Job)
AstroQuery.VO.JobStatus
Base.wait(::AstroQuery.VO.Job)
Base.fetch(::AstroQuery.VO.Job)
AstroQuery.abort
AstroQuery.jobs
```

## DataLink

[DataLink](https://www.ivoa.net/documents/DataLink/) says what belongs to a row of a
table: its files, previews, and services that can cut out or convert them. `VO.links`
returns those links as a result, and `VO.request` makes the request for one of them, which
can be downloaded:

```julia
links = VO.links(url)             # e.g. an access_url of an ObsCore table
links.semantics                   # "#this", "#preview", ...
download(VO.request(links, findfirst(==("#this"), links.semantics)), "data.fits")
```

Some services, such as Gaia, say in their query results how to ask for links, and then a
result and a row are enough:

```julia
r = query(tap, "SELECT TOP 1 source_id, designation FROM gaiadr3.gaia_source")
links = VO.links(r, 1)
```

Such a description of a service is a *service descriptor*. Its inputs take their values from
the row, and others can be given as keywords:

```julia
VO.descriptors(links)
VO.request(links, 1; service = "cutout", CIRCLE = [10.68, 41.27, 0.01])
```

```@docs
AstroQuery.VO.links
AstroQuery.VO.request
AstroQuery.VO.descriptors
AstroQuery.VO.Descriptor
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
catalogs(tap)                 # the tables
columns(tap, "basic")         # the columns of one, with units and UCDs
```

```@docs
AstroQuery.VO
AstroQuery.VO.TAPService
AstroQuery.VO.availability
AstroQuery.VO.capabilities
AstroQuery.catalogs(::AstroQuery.VO.TAPService)
AstroQuery.columns(::AstroQuery.VO.TAPService, ::AbstractString)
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
AstroQuery.VO.shape
AstroQuery.VO.columnname
AstroQuery.VO.conditions
```

## What a response says

```@docs
AstroQuery.VO.status(::AstroQuery.Response)
AstroQuery.VO.QueryStatus
AstroQuery.VO.failure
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
AstroQuery.VOTable.Resource
AstroQuery.VOTable.Group
AstroQuery.VOTable.resources
AstroQuery.VOTable.fields
AstroQuery.VOTable.params
AstroQuery.VOTable.FormatError
```
