# Queries of NED, the NASA/IPAC Extragalactic Database: the directory of its objects, with
# their positions, types and redshifts. The client is written with the public names of
# AstroQuery only, so that it could be a package of its own.
#
# The objects are asked through TAP. A name is first looked up at NED itself, which knows
# the names that astronomers use for extragalactic objects better than other services do.
module NedClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, ResolveError, VO, currenttimeout, perform,
    preferred, query, servers, submit, trymirrors, withconfig
using URIs: URIs

export Ned

const MIRRORS = Tuple(row.url for row in servers("ned"; kind = "tap"))
const LOOKUP = Tuple(row.url for row in servers("ned"; kind = "lookup"))

# The table of objects.
const TABLE = "NEDTAP.objdir"

# How far, in degrees, from the position that NED gives for an object its row is looked for:
# one arcsecond, where positions are the same to a far smaller fraction of it.
const NEAR = 1 / 3600

# NED lets a query run for a minute and a little more.
const TIMEOUT = 120.0

"""
    Ned(; mirrors, lookup)

NED, the NASA/IPAC Extragalactic Database. A query answers with rows of its directory of
objects: the preferred name, position, type and redshift of each object, and how much NED
holds of it.

```julia
using AstroQuery, Unitful

ned = Ned()
query(ned, "NGC 1068")                          # the object, under the name NED prefers
query(ned, "M 31"; radius = 0.05u"°")         # the objects around it, the nearest first
query(ned; filters = ["prefphytype" => "QSO", "z" => >(6)], maxrec = 100)
```

The `mirrors` are the addresses of the TAP service of NED, and `lookup` those of its lookup
of object names, by default the ones that `servers("ned")` lists. Set the preferences `ned`
and `nedlookup` of AstroQuery to use others.
"""
struct Ned <: AbstractService
    mirrors::Mirrors
    lookup::Mirrors
end

Ned(; mirrors = preferred("ned", MIRRORS), lookup = preferred("nedlookup", LOOKUP)) =
    Ned(Mirrors(mirrors), Mirrors(lookup))

Base.show(io::IO, ned::Ned) = print(io, "Ned(", repr(first(ned.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "ned")

"""
    AstroQuery.VO.TAPService(ned::Ned)

The TAP service of NED, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Ned()), "SELECT TOP 10 prefname, z FROM NEDTAP.objdir WHERE z > 6.5")
```
"""
VO.TAPService(ned::Ned) = tap(first(ned.mirrors))

"""
    submit(ned::Ned, adql; maxrec, upload, run) -> AstroQuery.VO.Job

Run an ADQL query of NED as a job, which is not waited for, see
[`submit`](@ref AstroQuery.submit). NED stops a job, as it does a query, after a minute.
"""
AstroQuery.submit(ned::Ned, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(mirror), adql; kw...), ned.mirrors)

function ask(ned::Ned, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(mirror), adql; maxrec), ned.mirrors)
    end
end

# Looking up a name

# What NED says of a name: the name that it prefers and the position of that object.
struct Object
    name::String
    ra::Float64
    dec::Float64
end

const NAME = r"\"Preferred\"\s*:\s*\{\s*\"Name\"\s*:\s*\"([^\"\\]*)\""
const POSITION = r"\"Position\"\s*:\s*\{\s*\"RA\"\s*:\s*(-?[0-9.]+(?:[eE][-+]?[0-9]+)?)\s*,\s*\"Dec\"\s*:\s*(-?[0-9.]+(?:[eE][-+]?[0-9]+)?)"

# `nothing` if NED knows no such object, and `missing` if the answer is not one of NED.
function object(text::AbstractString)
    occursin(r"\"ResultCode\"\s*:\s*\d+", text) || return missing
    name, position = match(NAME, text), match(POSITION, text)
    name === nothing && return nothing
    position === nothing && return missing
    ra, dec = tryparse(Float64, position[1]), tryparse(Float64, position[2])
    (ra === nothing || dec === nothing) && return missing
    return Object(name[1], ra, dec)
end

function lookup(ned::Ned, name::AbstractString)
    asked = String(strip(name))
    isempty(asked) && throw(InvalidQuery("the name of an object cannot be empty"))
    any(iscntrl, asked) && throw(InvalidQuery("a name cannot hold control characters"))
    return trymirrors(ned.lookup) do mirror
        request = Request("GET", string(mirror, "?name=", URIs.escapeuri(asked));
                          cache = "ned", repeatable = true)
        response = perform(request; cacheif = r -> object(String(copy(r.body))) isa Object)
        found = object(String(copy(response.body)))
        found === missing && throw(RemoteServiceError(string(request.url), response.status,
            "the answer is not from the name lookup of NED"))
        found === nothing && throw(ResolveError("NED knows no object called $(repr(asked))"))
        return found
    end
end

# The parts of a query

# The columns to select.
function selection(asked)
    asked === :all && return "*"
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :all"))
    return join(unique!(chosen), ", ")
end

# Booleans are not in the directory, but a filter could ask for one.
conditions(filters) = VO.conditions(filters)

# Queries

"""
    query(ned::Ned, name; columns) -> AstroQuery.Result

The object that NED calls `name`: a table of one row, or none if the directory lacks it.
NED looks the name up itself and answers with the name that it prefers, so that `"M 31"`
and `"Andromeda"` both find `"Messier 031"`. The row has the columns that
[`columns`](@ref AstroQuery.columns) lists.

- `columns`: the columns to select, or `:all`, the default.

Throws [`ResolveError`](@ref AstroQuery.ResolveError) if NED knows no such object.
"""
function AstroQuery.queryobject(ned::Ned, name::String; columns = :all)
    found = lookup(ned, name)
    select = selection(columns)
    near = "CONTAINS(POINT('ICRS', ra, dec), CIRCLE('ICRS', $(found.ra), $(found.dec), $NEAR)) = 1"
    adql = "SELECT $select FROM $TABLE WHERE $near AND prefname = $(VO.literal(found.name))"
    return ask(ned, adql)
end

"""
    query(ned::Ned, target; radius, columns, filters, maxrec) -> AstroQuery.Result
    query(ned::Ned, target; width, height, kw...)

The objects in a circle or a rectangle around `target`, which is an object name or
coordinates, the nearest first. The column `dist` is the distance of each from the middle,
in degrees. A name is resolved with [`resolve`](@ref AstroQuery.resolve).

- `columns`: the columns to select, or `:all`, the default.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(6)`, e.g., `["prefphytype" => "QSO", "z" => (0.1, 0.5)]`.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

NED holds very many objects, up to thousands within a degree, and a wide circle takes up to
a minute to answer. NED stops a query after a minute, and it is then thrown as an error: ask
for a smaller place or fewer rows. Other queries can be written in ADQL for
[`AstroQuery.VO.TAPService`](@ref AstroQuery.VO.TAPService(::AstroQuery.Ned)).
A column or value that NED cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(ned::Ned, area::Union{Cone,Box}; columns = :all,
                                filters = nothing, maxrec = nothing)
    select = selection(columns)
    centre = "$(rad2deg(area.center.ra)), $(rad2deg(area.center.dec))"
    distance = "DISTANCE(POINT('ICRS', ra, dec), POINT('ICRS', $centre)) AS dist"
    where = [VO.within(area); conditions(filters)]
    adql = "SELECT $distance, $select FROM $TABLE WHERE " * join(where, " AND ") *
           " ORDER BY dist"
    return ask(ned, adql; maxrec)
end

"""
    query(ned::Ned; columns, filters, maxrec) -> AstroQuery.Result

The objects that meet the `filters`, wherever they are in the sky. NED holds hundreds of
millions of objects, so a query needs `filters`, or a `maxrec` that is not large.

```julia
query(Ned(); filters = ["prefphytype" => "QSO", "z" => >(6)], maxrec = 20)
```
"""
function AstroQuery.query(ned::Ned; columns = :all, filters = nothing, maxrec = nothing)
    where = conditions(filters)
    isempty(where) && maxrec === nothing &&
        throw(InvalidQuery("NED holds too many objects to give them all; add filters or maxrec"))
    adql = "SELECT $(selection(columns)) FROM $TABLE"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return ask(ned, adql; maxrec)
end

"""
    columns(ned::Ned) -> AstroQuery.Result

The columns of the directory of objects, with their `column`, `description`, `unit` and
`datatype`.
"""
function AstroQuery.columns(ned::Ned)
    adql = "SELECT column_name AS \"column\", description AS \"description\", " *
           "unit AS \"unit\", datatype AS \"datatype\" FROM TAP_SCHEMA.columns " *
           "WHERE table_name = $(VO.literal(TABLE)) ORDER BY column_index"
    return ask(ned, adql)
end

end # module
