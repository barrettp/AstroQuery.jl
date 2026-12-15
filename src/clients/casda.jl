# Queries of CASDA, the CSIRO ASKAP Science Data Archive: the observations of ASKAP and other
# Australian radio telescopes, in the ObsCore table, and the catalogues of sources that
# surveys with them have made. The client is written with the public names of AstroQuery
# only, so that it could be a package of its own.
#
# Everything is asked through TAP. The files themselves can be had only with a login, which
# this client does not do, so it lists observations and catalogues and no more.
module CasdaClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    VO, currenttimeout, preferred, query, region, servers, submit, trymirrors, withconfig
using Unitful: @u_str

export Casda

const MIRRORS = Tuple(row.url for row in servers("casda"; kind = "tap"))

# The table of the observations, which a query asks unless it names a catalogue.
const OBSCORE = "ivoa.obscore"

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# A query of a catalogue of millions of rows can take a while.
const TIMEOUT = 120.0

"""
    Casda(; mirrors)

CASDA, the CSIRO ASKAP Science Data Archive, with the observations of ASKAP and other
Australian radio telescopes, and the catalogues of the sources that its surveys have found,
such as RACS, EMU, VAST and WALLABY. A query answers with rows of its table of observations,
or of a catalogue that [`catalogs`](@ref AstroQuery.catalogs) finds:

```julia
using AstroQuery, Unitful

casda = Casda()
query(casda, "NGC 1313"; columns = ["obs_id", "obs_collection", "dataproduct_type"])
query(casda, "NGC 1313"; catalog = "AS110.racs_low2_v02", radius = 0.1u"°")
```

The `mirrors` are the addresses of the TAP service of CASDA, by default the one that
`servers("casda"; kind = "tap")` lists. Set the preference `casda` of AstroQuery to use others.

The data of an observation can be had only with a login, which the client does not do. Each
row has in `access_url` the address of a document of DataLink that tells where they are.
"""
struct Casda <: AbstractService
    mirrors::Mirrors
end

Casda(; mirrors = preferred("casda", MIRRORS)) = Casda(Mirrors(mirrors))

Base.show(io::IO, casda::Casda) = print(io, "Casda(", repr(first(casda.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "casda")

"""
    AstroQuery.VO.TAPService(casda::Casda)

The TAP service of CASDA, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Casda()), "SELECT TOP 10 obs_id, target_name FROM ivoa.obscore")
```
"""
VO.TAPService(casda::Casda) = tap(first(casda.mirrors))

"""
    submit(casda::Casda, adql; maxrec, upload, run) -> AstroQuery.VO.Job

Run an ADQL query of CASDA as a job, which is not waited for, see
[`submit`](@ref AstroQuery.submit).
"""
AstroQuery.submit(casda::Casda, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(mirror), adql; kw...), casda.mirrors)

function ask(casda::Casda, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(mirror), adql; maxrec), casda.mirrors)
    end
end

# The parts of a query

# The name goes into the query as it is, so it is checked. CASDA names its tables with the
# schema first, as in `AS110.racs_low2_v02`.
function catalogname(name::Union{AbstractString,Symbol})
    catalog = strip(String(name))
    occursin(r"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)?$", catalog) ||
        throw(InvalidQuery("not the name of a catalogue: $(repr(name))"))
    return lowercase(catalog) == OBSCORE ? OBSCORE : String(catalog)
end

catalogname(name) = throw(InvalidQuery("not the name of a catalogue: $(repr(name))"))

# The columns to select.
function selection(asked)
    asked === :all && return "*"
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :all"))
    return join(unique!(chosen), ", ")
end

# The columns of the position of a catalogue. CASDA's catalogues name them in many ways, such
# as `ra`, `ra_deg` and `ra_deg_cont`, but mark them all, as the main right ascension and
# declination of a row, with the same words.
function positioncolumns(casda::Casda, catalog)
    found = ask(casda, "SELECT column_name, ucd FROM TAP_SCHEMA.columns WHERE table_name = " *
        "$(VO.literal(catalog)) AND (ucd = 'pos.eq.ra;meta.main' OR ucd = 'pos.eq.dec;meta.main')")
    ra = [c for (c, u) in zip(found.column_name, found.ucd) if u == "pos.eq.ra;meta.main"]
    dec = [c for (c, u) in zip(found.column_name, found.ucd) if u == "pos.eq.dec;meta.main"]
    length(ra) == 1 && length(dec) == 1 || throw(InvalidQuery(
        "CASDA has no catalogue $(repr(catalog)) with a position to search by"))
    return VO.columnname(only(ra)), VO.columnname(only(dec))
end

# Queries

"""
    query(casda::Casda, name; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a table around the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve). The radius is 10 arcseconds. For another radius, give
one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(casda::Casda, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(casda, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(casda::Casda, target; radius, catalog, columns, filters, maxrec) -> AstroQuery.Result
    query(casda::Casda, target; width, height, catalog, kw...)

The rows of a table in a circle or a rectangle around `target`, which is an object name or
coordinates, the nearest first. The column `dist` is the distance of each from the middle, in
degrees. A name is resolved with [`resolve`](@ref AstroQuery.resolve).

- `catalog`: the table, which [`catalogs`](@ref AstroQuery.catalogs) finds. The default is `"ivoa.obscore"`, the
  observations: those whose footprint meets the region, so that an observation of a field
  that holds the object is found, whatever the middle of the field. For a catalogue of
  sources, it is those sources that are in the region.
- `columns`: the columns to select, or `:all`, the default. A catalogue can have hundreds.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(1000)`, e.g., `["dataproduct_type" => "cube", "obs_collection" => ["RACS", "VAST"]]`.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

The position of a source is taken from the columns that its catalogue marks as such. A column
or value that CASDA cannot read throws [`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(casda::Casda, area::Union{Cone,Box}; catalog = OBSCORE,
                                columns = :all, filters = nothing, maxrec = nothing)
    table = catalogname(catalog)
    select = selection(columns)
    if table == OBSCORE
        ra, dec = "s_ra", "s_dec"
        within = "1 = INTERSECTS($(VO.shape(area)), s_region)"
    else
        ra, dec = positioncolumns(casda, table)
        within = VO.within(area; ra, dec)
    end
    centre = "$(rad2deg(area.center.ra)), $(rad2deg(area.center.dec))"
    distance = "DISTANCE(POINT('ICRS', $ra, $dec), POINT('ICRS', $centre)) AS dist"
    where = [within; VO.conditions(filters)]
    adql = "SELECT $distance, $select FROM $table WHERE " * join(where, " AND ") *
           " ORDER BY dist"
    return ask(casda, adql; maxrec)
end

"""
    query(casda::Casda; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a table wherever they are in the sky: all of them, or those that meet the
`filters`. The tables hold millions of rows, so a query needs `filters`, or a `maxrec` that
is not large.

```julia
query(Casda(); catalog = "AS110.racs_low2_v02", columns = ["gaussian_id", "total_flux"],
      filters = "total_flux" => >(5000), maxrec = 10)
```
"""
function AstroQuery.query(casda::Casda; catalog = OBSCORE, columns = :all, filters = nothing,
                          maxrec = nothing)
    table = catalogname(catalog)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing && throw(InvalidQuery(
        "a table of CASDA is too large to give all of it; add filters or maxrec"))
    adql = "SELECT $(selection(columns)) FROM $table"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return ask(casda, adql; maxrec)
end

# Catalogues and their columns

"""
    catalogs(casda::Casda; words, schema) -> AstroQuery.Result

The tables of CASDA, with the columns `catalog`, `schema` (the project that a table belongs to,
such as `AS110` for RACS, or `ivoa` for the observations) and `title`. With `words`, those
whose name or title holds all of them, whatever their case. With `schema`, those of one
project. VAST alone has thousands of tables, one for each of its fields, so name `words`.

```julia
catalogs(Casda(); words = "racs")
catalogs(Casda(); schema = "ivoa")
```
"""
function AstroQuery.catalogs(casda::Casda; words = nothing, schema = nothing)
    where = String[]
    for word in (words === nothing ? String[] : split(lowercase(String(words))))
        occursin('%', word) && throw(InvalidQuery("a word cannot hold %: $(repr(word))"))
        like = VO.literal("%" * word * "%")
        push!(where, "(LOWER(table_name) LIKE $like OR LOWER(description) LIKE $like)")
    end
    schema === nothing || push!(where, "schema_name = $(VO.literal(strip(String(schema))))")
    adql = "SELECT table_name AS \"catalog\", schema_name AS \"schema\", " *
           "description AS \"title\" FROM TAP_SCHEMA.tables"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return ask(casda, adql * " ORDER BY schema_name, table_name")
end

"""
    columns(casda::Casda, catalog = "ivoa.obscore") -> AstroQuery.Result

The columns of a table, with their `column`, `unit`, `ucd`, `datatype` and `description`.

```julia
columns(Casda())
columns(Casda(), "AS110.racs_low2_v02")
```
"""
function AstroQuery.columns(casda::Casda, catalog::Union{AbstractString,Symbol} = OBSCORE)
    table = catalogname(catalog)
    found = ask(casda, "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
        "datatype AS \"datatype\", description AS \"description\" FROM TAP_SCHEMA.columns " *
        "WHERE table_name = $(VO.literal(table))")
    isempty(found.column) && throw(InvalidQuery("CASDA has no table $(repr(table))"))
    return found
end

end # module
