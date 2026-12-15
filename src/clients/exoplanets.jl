# Queries of the NASA Exoplanet Archive: the confirmed planets and their stars, the candidates
# of Kepler, K2 and TESS, and the other tables that the archive holds. The client is written
# with the public names of AstroQuery only, so that it could be a package of its own.
#
# The tables are asked through TAP. The archive keeps them in a database that does not take an
# `AS` before the alias of a table, so queries are written with `table t`.
module ExoplanetsClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors, Result, VO,
    currenttimeout, preferred, query, region, servers, submit, trymirrors, withconfig
using Unitful: @u_str

export Exoplanets

const MIRRORS = Tuple(row.url for row in servers("exoplanets"; kind = "tap"))

# The table of one row for each confirmed planet, with the best values that are known.
const PLANETS = "pscomppars"

# The radius around an object that the archive does not know by name, in degrees: one
# arcminute, which allows for the motion of the star since the epoch of the positions.
const RADIUS = 1 / 60

# The tables that the archive can search by place. It has no index of the sky for the others,
# and answers a query of a place on them with an error of its database.
const INDEXED = ("ps", "pscomppars", "k2pandc")

# A query of a wide place can take a while.
const TIMEOUT = 120.0

# The columns of a table of planets that a query selects unless it asks for others; the other
# tables have a few dozen to hundreds, and give all of them.
const USUAL = ["pl_name", "hostname", "ra", "dec", "sy_dist", "sy_vmag", "discoverymethod",
               "disc_year", "pl_orbper", "pl_rade", "pl_bmasse", "pl_eqt", "st_teff", "st_rad",
               "st_mass"]

"""
    Exoplanets(; mirrors)

The NASA Exoplanet Archive, with the confirmed planets and their stars (`pscomppars`, one row
for each planet, and `ps`, one for each set of values that was published), the candidates of
Kepler, K2 and TESS, and many other tables. A query answers with the rows of a table, and
[`catalogs`](@ref AstroQuery.catalogs) finds the table:

```julia
using AstroQuery, Unitful

exo = Exoplanets()
query(exo, "TRAPPIST-1")
query(exo, "TRAPPIST-1 e"; columns = ["pl_name", "pl_rade", "pl_eqt"])
catalogs(exo; words = "transit")
```

The `mirrors` are the addresses of the TAP service of the archive, by default the one that
`servers("exoplanets"; kind = "tap")` lists. Set the preference `exoplanets` of AstroQuery to
use others.
"""
struct Exoplanets <: AbstractService
    mirrors::Mirrors
end

Exoplanets(; mirrors = preferred("exoplanets", MIRRORS)) = Exoplanets(Mirrors(mirrors))

Base.show(io::IO, exo::Exoplanets) = print(io, "Exoplanets(", repr(first(exo.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "exoplanets")

"""
    AstroQuery.VO.TAPService(exo::Exoplanets)

The TAP service of the archive, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Exoplanets()), "SELECT TOP 10 pl_name, pl_rade FROM pscomppars")
```
"""
VO.TAPService(exo::Exoplanets) = tap(first(exo.mirrors))

"""
    submit(exo::Exoplanets, adql; maxrec, upload, run) -> AstroQuery.VO.Job

Run an ADQL query of the archive as a job, which is not waited for, see
[`submit`](@ref AstroQuery.submit).
"""
AstroQuery.submit(exo::Exoplanets, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(mirror), adql; kw...), exo.mirrors)

function ask(exo::Exoplanets, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(mirror), adql; maxrec), exo.mirrors)
    end
end

# The parts of a query

# The name goes into the query as it is, so it is checked. The archive does not mind its case.
function tablename(name::Union{AbstractString,Symbol})
    table = strip(String(name))
    occursin(r"^[A-Za-z][A-Za-z0-9_]*$", table) ||
        throw(InvalidQuery("not the name of a table of the archive: $(repr(name))"))
    return String(table)
end

tablename(name) = throw(InvalidQuery("not the name of a table of the archive: $(repr(name))"))

# The columns to select: those asked for, the usual ones of the table of planets, or all.
function selection(asked, table)
    asked === :all && return "t.*"
    if asked === :usual
        lowercase(table) == PLANETS || lowercase(table) == "ps" || return "t.*"
        return join(("t." * c for c in USUAL), ", ")
    end
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :usual or :all"))
    return join(("t." * c for c in unique!(chosen)), ", ")
end

function limited(maxrec)
    maxrec === nothing || maxrec isa Integer && maxrec >= 1 ||
        throw(InvalidQuery("maxrec is a number of rows, not $(repr(maxrec))"))
    return maxrec
end

# Queries

# The columns of a table that name a planet or its star.
function namecolumns(exo::Exoplanets, table)
    found = ask(exo, "SELECT column_name FROM TAP_SCHEMA.columns WHERE UPPER(table_name) = " *
                     "$(VO.literal(uppercase(table))) AND column_name IN ('pl_name', 'hostname')")
    return String[c for c in found.column_name]
end

"""
    query(exo::Exoplanets, name; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a table for the planet or the star called `name`, such as `"TRAPPIST-1 e"` or
`"TRAPPIST-1"`, whatever its case. The names are those of the archive, in the columns
`pl_name` and `hostname` of the table. If the archive knows no such name, or the table has
no such columns, `name` is resolved with [`resolve`](@ref AstroQuery.resolve) and the rows
are those within 1 arcminute of it, the nearest first, which allows for the motion of the
star since the epoch of the positions of the archive. For another radius, give one with
coordinates or a region.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(exo::Exoplanets, name::String; catalog = PLANETS,
                                columns = :usual, filters = nothing, maxrec = nothing)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    table = tablename(catalog)
    select = selection(columns, table)
    maxrec = limited(maxrec)
    where = VO.conditions(filters)
    named = namecolumns(exo, table)
    if !isempty(named)
        literal = VO.literal(uppercase(object))
        match = "(" * join(("UPPER(t.$c) = $literal" for c in named), " OR ") * ")"
        adql = "SELECT $select FROM $table t WHERE " * join([match; where], " AND ")
        found = ask(exo, adql; maxrec)
        (isempty(found[1]) && lowercase(table) in INDEXED) || return found
    end
    lowercase(table) in INDEXED || throw(InvalidQuery(
        "the table $(repr(table)) has no column of names to look $(repr(object)) up in, and " *
        "the archive cannot search it by place; use filters, as in filters = \"toi\" => \"700.01\""))
    return AstroQuery.queryregion(exo, region(object; radius = RADIUS * u"°"); catalog = table,
                                  columns, filters, maxrec)
end

"""
    query(exo::Exoplanets, target; radius, catalog, columns, filters, maxrec) -> AstroQuery.Result
    query(exo::Exoplanets, target; width, height, catalog, kw...)

The rows of a table in a circle or a rectangle around `target`, which is coordinates or a
region, the nearest first. The column `dist` is the distance of each from the middle, in
degrees. A name is searched for in the archive first, see above; to search around the
position of a name, resolve it: `query(exo, region("TRAPPIST-1"; radius = 1u"°"))`.

- `catalog`: the name of a table, which [`catalogs`](@ref AstroQuery.catalogs) finds. It is `"pscomppars"`, the
  confirmed planets, unless another is chosen.
- `columns`: the columns to select, a name or a list of names, `:usual`, the default, or
  `:all`. [`columns`](@ref AstroQuery.columns) lists them. The usual ones of `pscomppars` and
  `ps` are the name of the planet and of its star, the position, the distance and the `V`
  magnitude of the system, the method and the year of the discovery, the period, radius,
  mass and equilibrium temperature of the planet, and the temperature, radius and mass of the
  star; of the other tables they are all.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `<(2)`, e.g., `["discoverymethod" => "Transit", "pl_rade" => (0.5, 1.6)]`.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

The archive searches by place in `pscomppars`, `ps` and `k2pandc` only. The other tables, such
as `toi` and `cumulative`, have no index of the sky; ask them for ranges of `ra` and `dec`
with `filters`, or write the query in ADQL for
[`AstroQuery.VO.TAPService`](@ref AstroQuery.VO.TAPService(::AstroQuery.Exoplanets)).
A table, column or value that the archive cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(exo::Exoplanets, area::Union{Cone,Box}; catalog = PLANETS,
                                columns = :usual, filters = nothing, maxrec = nothing)
    table = tablename(catalog)
    lowercase(table) in INDEXED || throw(InvalidQuery(
        "the archive searches by place in $(join(INDEXED, ", ", " and ")) only, not in " *
        "$(repr(table)); ask for ranges of ra and dec with filters, or write the query in ADQL"))
    select = selection(columns, table)
    centre = "$(rad2deg(area.center.ra)), $(rad2deg(area.center.dec))"
    distance = "DISTANCE(POINT('ICRS', t.ra, t.dec), POINT('ICRS', $centre)) AS dist"
    where = [VO.within(area; ra = "t.ra", dec = "t.dec"); VO.conditions(filters)]
    adql = "SELECT $distance, $select FROM $table t WHERE " * join(where, " AND ") *
           " ORDER BY dist"
    return ask(exo, adql; maxrec = limited(maxrec))
end

"""
    query(exo::Exoplanets; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a table wherever they are in the sky: all of them, or those that meet the
`filters`. The table of planets has some 6000 rows, and `ps` about 40000 with many columns.

```julia
query(Exoplanets(); columns = ["pl_name", "pl_rade"],
      filters = ["discoverymethod" => "Transit", "pl_rade" => (0.5, 1.6)])
```
"""
function AstroQuery.query(exo::Exoplanets; catalog = PLANETS, columns = :usual, filters = nothing,
                          maxrec = nothing)
    table = tablename(catalog)
    where = VO.conditions(filters)
    adql = "SELECT $(selection(columns, table)) FROM $table t"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return ask(exo, adql; maxrec = limited(maxrec))
end

# Tables and their columns

"""
    catalogs(exo::Exoplanets; words) -> AstroQuery.Result

The tables of the archive, with the columns `catalog` and `title`. With `words`, those whose
name or title holds all of them, whatever their case.

```julia
catalogs(Exoplanets(); words = "transit")
```
"""
function AstroQuery.catalogs(exo::Exoplanets; words = nothing)
    where = ["schema_name = 'exo_tap'"]
    for word in (words === nothing ? String[] : split(lowercase(String(words))))
        occursin('%', word) && throw(InvalidQuery("a word cannot hold %: $(repr(word))"))
        like = VO.literal("%" * word * "%")
        push!(where, "(LOWER(table_name) LIKE $like OR LOWER(description) LIKE $like)")
    end
    adql = "SELECT table_name AS \"catalog\", description AS \"title\" FROM TAP_SCHEMA.tables " *
           "WHERE " * join(where, " AND ") * " ORDER BY table_name"
    return ask(exo, adql)
end

"""
    columns(exo::Exoplanets, catalog = "pscomppars") -> AstroQuery.Result

The columns of a table, with their `column`, `unit`, `ucd`, `datatype` and `description`.

```julia
columns(Exoplanets())
columns(Exoplanets(), "toi")
```
"""
function AstroQuery.columns(exo::Exoplanets, catalog::Union{AbstractString,Symbol} = PLANETS)
    table = tablename(catalog)
    found = ask(exo, "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
        "datatype AS \"datatype\", description AS \"description\" FROM TAP_SCHEMA.columns " *
        "WHERE UPPER(table_name) = $(VO.literal(uppercase(table))) ORDER BY column_index")
    isempty(found.column) && throw(InvalidQuery("the archive has no table $(repr(table))"))
    return found
end

end # module
