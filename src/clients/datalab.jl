# Queries of the catalogues of Astro Data Lab, the science platform of NOIRLab, through its TAP
# service: surveys such as the DESI and DES releases, the Legacy Surveys, Gaia, 2MASS, WISE,
# SDSS and Euclid, about 4500 tables. The client is written with the public names of
# AstroQuery only, so that it could be a package of its own.
#
# The service reads ADQL, but not its geometry: a `CONTAINS` of a `POINT` and a `CIRCLE` is
# turned into SQL that the database does not have. The places are asked with the functions of
# `q3c`, the index of the database, which the service lets through when they are compared with
# `'t'`, as in `'t' = q3c_radial_query(ra, dec, ra0, dec0, radius)`. A box is a circle that holds
# it, with the conditions that the rest of the circle is left out.
module DatalabClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Result, VO, VOTable, catalogs, columns, currenttimeout, preferred, query,
    region, servers, trymirrors, withconfig
using Unitful: @u_str

export Datalab

const MIRRORS = Tuple(row.url for row in servers("datalab"; kind = "tap"))

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# A query of a large table can take a while.
const TIMEOUT = 300.0

"""
    Datalab(; mirrors)

[Astro Data Lab](https://datalab.noirlab.edu/), the science platform of NOIRLab, whose TAP
service holds the catalogues of surveys such as the Legacy Surveys, DES, DESI, Gaia, 2MASS,
WISE, SDSS and Euclid. [`catalogs`](@ref) finds them, and a query asks one around a place:

```julia
using AstroQuery, Unitful

datalab = Datalab()
catalogs(datalab; words = "legacy")
query(datalab, "M 31"; catalog = "gaia_dr3.gaia_source", radius = 0.01u"°",
      columns = ["source_id", "ra", "dec", "phot_g_mean_mag"])
```

The `mirrors` are the addresses of the TAP service, by default the one that
`servers("datalab"; kind = "tap")` lists. Set the preference `datalab` of AstroQuery to use
others.
"""
struct Datalab <: AbstractService
    mirrors::Mirrors
end

Datalab(; mirrors = preferred("datalab", MIRRORS)) = Datalab(Mirrors(mirrors))

Base.show(io::IO, datalab::Datalab) = print(io, "Datalab(", repr(first(datalab.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "datalab")

"""
    AstroQuery.VO.TAPService(datalab::Datalab)

The TAP service of Data Lab, to be asked in ADQL with `query`. Its ADQL has no geometry: ask
a place with the `q3c` functions, as `catalogs` and `query` of a place do.
"""
VO.TAPService(datalab::Datalab) = tap(first(datalab.mirrors))

# What the service says without the name of its Java and database exceptions.
function reason(message)
    text = replace(message, r"^\s*(?:IllegalArgumentException|PSQLException):\s*" => "")
    text = String(strip(replace(text, r"^ERROR:\s*" => "")))
    found = match(r"^Column \[(\w+)\] does not exist", text)
    found !== nothing && found[1] in ("ra", "dec") && (text *= "; if the table has the " *
        "position in other columns, name them with position = (\"ra\", \"dec\")")
    return text
end

# The database of the service is out of connections, or down: no fault of the query.
busy(message) = occursin(r"CannotGetJdbcConnection|too many clients|connection.*refused"i, message)

function ask(datalab::Datalab, adql)
    try
        return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
            trymirrors(mirror -> query(tap(mirror), adql), datalab.mirrors)
        end
    catch err
        err isa InvalidQuery || rethrow()
        busy(err.message) && throw(RemoteServiceError(first(datalab.mirrors), 200,
            "the database of the service is busy: " * reason(err.message)))
        throw(InvalidQuery(reason(err.message)))
    end
end

# The parts of a query

catalogname(::Nothing) =
    throw(InvalidQuery("name the catalogue, as in catalog = \"gaia_dr3.gaia_source\""))

# The name goes into the query as it is, so it is checked. A table is named with its schema.
function catalogname(name::Union{AbstractString,Symbol})
    catalog = strip(String(name))
    occursin(r"^[A-Za-z][A-Za-z0-9_]*\.[A-Za-z][A-Za-z0-9_]*$", catalog) ||
        throw(InvalidQuery("not the name of a catalogue, which is `schema.table`: $(repr(name))"))
    return String(catalog)
end

catalogname(name) = throw(InvalidQuery("not the name of a catalogue: $(repr(name))"))

# The columns of a position.
positioncolumns(::Nothing) = ("ra", "dec")
function positioncolumns(columns::Union{Tuple,AbstractVector})
    length(columns) == 2 || throw(InvalidQuery(
        "the position is the names of two columns, `(\"ra\", \"dec\")`, not $(repr(columns))"))
    return VO.columnname(columns[1]), VO.columnname(columns[2])
end
positioncolumns(columns) = throw(InvalidQuery(
    "the position is the names of two columns, `(\"ra\", \"dec\")`, not $(repr(columns))"))

# The columns to select.
function selection(asked)
    asked === :all && return "*"
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :all"))
    return join(unique!(chosen), ", ")
end

number(x) = string(Float64(x))

# The conditions that a position is in a circle. The service gives no datatype to a column that
# is computed, such as the distance, which a result cannot hold, nor can it order by one.
function within(area::Cone, ra, dec)
    middle = "$(number(rad2deg(area.center.ra))), $(number(rad2deg(area.center.dec)))"
    return ["'t' = q3c_radial_query($ra, $dec, $middle, $(number(area.radius)))"]
end

# A box is a rectangle on the plane that touches the sky at its middle, where the sides are
# great circles. A position is in it if its coordinates on that plane are, which is told by
# the sines and cosines of its angles, without the division by that of the angle from the middle.
function within(area::Box, ra, dec)
    area.width < 180 && area.height < 180 || throw(InvalidQuery(
        "a box must be less than 180° wide and high"))
    ra0, dec0 = rad2deg(area.center.ra), rad2deg(area.center.dec)
    x, y = tand(area.width / 2), tand(area.height / 2)
    reach = atand(hypot(x, y))
    s0, c0 = number(sind(dec0)), number(cosd(dec0))
    dra = "radians($ra - $(number(ra0)))"
    sd, cd = "sin(radians($dec))", "cos(radians($dec))"
    cosine = "($s0 * $sd + $c0 * $cd * cos($dra))"
    conditions = ["'t' = q3c_radial_query($ra, $dec, $(number(ra0)), $(number(dec0)), $(number(reach)))",
                  "ABS($cd * sin($dra)) <= $(number(x)) * $cosine",
                  "ABS($c0 * $sd - $s0 * $cd * cos($dra)) <= $(number(y)) * $cosine"]
    return conditions
end

# The first rows of a result.
function head(found::Result, n)
    fields = VOTable.fields(found)
    values = AbstractVector[found[i][1:n] for i in eachindex(fields)]
    return Result(VOTable.Table(fields, values; name = "result"); truncated = true,
                  messages = AstroQuery.messages(found), resources = VOTable.resources(found))
end

# The number of rows of a result.
rows(found::Result) = isempty(propertynames(found)) ? 0 : length(found[1])

# The service gives all the rows that `TOP` allows, and does not say if there are more, so
# one more is asked for.
function limit(maxrec)
    maxrec === nothing && return "", nothing
    maxrec isa Integer && maxrec >= 0 || throw(InvalidQuery(
        "maxrec is a number of rows, not $(repr(maxrec))"))
    return "TOP $(maxrec + 1) ", maxrec
end

function cut(found::Result, maxrec)
    maxrec === nothing && return found
    rows(found) > maxrec || return found
    @warn "the service cut the result short" maxrec
    return head(found, maxrec)
end

# Queries

"""
    query(datalab::Datalab, name; catalog, columns, filters, position, maxrec) -> AstroQuery.Result

The rows of a catalogue around the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve). The radius is 10 arcseconds. For another radius, give
one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(datalab::Datalab, name::String; catalog = nothing, kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    table = catalogname(catalog)
    return AstroQuery.queryregion(datalab, region(object; radius = RADIUS * u"°");
                                  catalog = table, kw...)
end

"""
    query(datalab::Datalab, target; radius, catalog, columns, filters, position, maxrec)
        -> AstroQuery.Result
    query(datalab::Datalab, target; width, height, catalog, kw...)

The rows of a catalogue in a circle or a rectangle around `target`, which is an object name or
coordinates, in no particular order. A name is resolved with [`resolve`](@ref AstroQuery.resolve).

- `catalog`: the name of a catalogue, `schema.table`, which [`catalogs`](@ref) finds. It is
  needed.
- `columns`: the columns to select, or `:all`, the default. A catalogue can have hundreds.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(1000)`, e.g., `["phot_g_mean_mag" => <(18)]`.
- `position`: the names of the columns of the position, `("ra", "dec")` by default, for a
  table that has other columns for it.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

A rectangle has its sides along great circles, as for the other services. The service can take
a minute for a wide place in a large catalogue, and a catalogue of billions of rows needs a
small one. A catalogue, column or value that the service cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).

```julia
query(Datalab(), "M 31"; catalog = "ls_dr10.tractor", radius = 0.005u"°", maxrec = 100)
```
"""
function AstroQuery.queryregion(datalab::Datalab, area::Union{Cone,Box}; catalog = nothing,
                                columns = :all, filters = nothing, position = nothing,
                                maxrec = nothing)
    table = catalogname(catalog)
    ra, dec = positioncolumns(position)
    top, wanted = limit(maxrec)
    where = [within(area, ra, dec); VO.conditions(filters)]
    adql = "SELECT $top$(selection(columns)) FROM $table WHERE " * join(where, " AND ")
    return cut(ask(datalab, adql), wanted)
end

"""
    query(datalab::Datalab; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a catalogue wherever they are in the sky: all of them, or those that meet the
`filters`. Data Lab holds catalogues of billions of rows, so a query needs `filters`, or a
`maxrec` that is not large.

```julia
query(Datalab(); catalog = "gaia_dr3.gaia_source", columns = ["source_id", "phot_g_mean_mag"],
      filters = "phot_g_mean_mag" => <(3))
```
"""
function AstroQuery.query(datalab::Datalab; catalog = nothing, columns = :all,
                          filters = nothing, maxrec = nothing)
    table = catalogname(catalog)
    top, wanted = limit(maxrec)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing && throw(InvalidQuery(
        "a catalogue of Data Lab is too large to give all of it; add filters or maxrec"))
    adql = "SELECT $top$(selection(columns)) FROM $table"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return cut(ask(datalab, adql), wanted)
end

# Catalogues and their columns

"""
    catalogs(datalab::Datalab; words, schema) -> AstroQuery.Result

The catalogues and other tables of Data Lab, with the columns `catalog` (as `schema.table`),
`schema` (the survey or data release that a table belongs to) and `title`. With `words`, those
whose name or title holds all of them, whatever their case. With `schema`, those of one survey.

```julia
catalogs(Datalab(); words = "photometric redshift")
catalogs(Datalab(); schema = "ls_dr10")
```
"""
function AstroQuery.catalogs(datalab::Datalab; words = nothing, schema = nothing)
    where = String[]
    for word in (words === nothing ? String[] : split(lowercase(String(words))))
        occursin('%', word) && throw(InvalidQuery("a word cannot hold %: $(repr(word))"))
        like = VO.literal("%" * word * "%")
        push!(where, "(LOWER(table_name) LIKE $like OR LOWER(description) LIKE $like)")
    end
    schema === nothing || push!(where, "schema_name = $(VO.literal(strip(String(schema))))")
    adql = "SELECT table_name AS \"catalog\", schema_name AS \"schema\", " *
           "description AS \"title\" FROM tap_schema.tables"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return ask(datalab, adql * " ORDER BY schema_name, table_name")
end

"""
    columns(datalab::Datalab, catalog) -> AstroQuery.Result

The columns of a catalogue, with their `column`, `unit`, `ucd`, `datatype` and `description`.

```julia
columns(Datalab(), "gaia_dr3.gaia_source")
```
"""
function AstroQuery.columns(datalab::Datalab, catalog::Union{AbstractString,Symbol})
    table = catalogname(catalog)
    found = ask(datalab, "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
        "datatype AS \"datatype\", description AS \"description\" FROM tap_schema.columns " *
        "WHERE table_name = $(VO.literal(table))")
    isempty(found.column) && throw(InvalidQuery("Data Lab has no catalogue $(repr(table))"))
    return found
end

end # module
