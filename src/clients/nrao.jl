# Queries of the archive of NRAO, the National Radio Astronomy Observatory: its observations
# in the ObsCore table, among them those of the VLA and of ALMA. The client is
# written with the public names of AstroQuery only, so that it could be a package of its own.
#
# The observations are asked through TAP. The archive does not give the files themselves to
# a program, only the page of a portal for each, which a row names in `access_url`.
module NraoClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, VO, currenttimeout, preferred, query, region, servers, submit,
    trymirrors, withconfig
using Unitful: @u_str

export Nrao

const MIRRORS = Tuple(row.url for row in servers("nrao"; kind = "tap"))

# The table of the observations.
const TABLE = "tap_schema.obscore"

# The radius around an object, in degrees, for a query that names none: one arcminute.
const RADIUS = 1 / 60

# The database of NRAO can take minutes to answer.
const TIMEOUT = 300.0

# What the database says when it gives up on a query that took too long to run beside
# its own updates. That is not a fault of the query.
const GAVEUP = r"^PSQLException: ERROR: canceling statement"

# How many times such a query is asked, and the seconds between them. Asked again, it is
# usually answered.
const TRIES = 3
const PAUSE = Ref(2.0)

"""
    Nrao(; mirrors)

The archive of NRAO, the National Radio Astronomy Observatory, with the observations of its
telescopes, such as the VLA, and of ALMA, as the ObsCore table of the Virtual Observatory
describes them. A query answers with rows of that table, one for each product of an observation:

```julia
using AstroQuery, Unitful

nrao = Nrao()
query(nrao, "Crab"; radius = 0.1u"°", columns = ["obs_id", "facility_name", "freq_min"])
```

The `mirrors` are the addresses of the TAP service of NRAO, by default the one that
`servers("nrao"; kind = "tap")` lists. Set the preference `nrao` of AstroQuery to use others.

The archive gives out no files to a program, so the client lists observations and no more.
Each row has in `access_url` the page of the portal where its data can be had.
"""
struct Nrao <: AbstractService
    mirrors::Mirrors
end

Nrao(; mirrors = preferred("nrao", MIRRORS)) = Nrao(Mirrors(mirrors))

Base.show(io::IO, nrao::Nrao) = print(io, "Nrao(", repr(first(nrao.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "nrao")

"""
    AstroQuery.VO.TAPService(nrao::Nrao)

The TAP service of NRAO, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Nrao()), "SELECT TOP 10 obs_id, target_name FROM tap_schema.obscore")
```
"""
VO.TAPService(nrao::Nrao) = tap(first(nrao.mirrors))

"""
    submit(nrao::Nrao, adql; maxrec, upload, run) -> AstroQuery.VO.Job

Run an ADQL query of NRAO as a job, which is not waited for, see
[`submit`](@ref AstroQuery.submit).
"""
AstroQuery.submit(nrao::Nrao, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(mirror), adql; kw...), nrao.mirrors)

function ask(nrao::Nrao, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        for attempt in 1:TRIES
            try
                return trymirrors(mirror -> query(tap(mirror), adql; maxrec), nrao.mirrors)
            catch err
                err isa InvalidQuery && occursin(GAVEUP, err.message) || rethrow()
                attempt < TRIES && (sleep(PAUSE[]); continue)
                throw(RemoteServiceError(string(first(nrao.mirrors)), 200,
                    "the database of NRAO gave up on the query; try again: $(err.message)"))
            end
        end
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

# Queries

"""
    query(nrao::Nrao, name; columns, filters, maxrec) -> AstroQuery.Result

The observations around the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve). The radius is 1 arcminute. For another radius, give one
with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(nrao::Nrao, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(nrao, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(nrao::Nrao, target; radius, columns, filters, maxrec) -> AstroQuery.Result
    query(nrao::Nrao, target; width, height, kw...)

The observations whose centre is in a circle or a rectangle around `target`, which is an
object name or coordinates, in no particular order: the database of NRAO cannot give the
distance. A name is resolved with [`resolve`](@ref AstroQuery.resolve).

- `columns`: the columns to select, or `:all`, the default, which
  [`columns`](@ref AstroQuery.columns) lists.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(1000)`, e.g., `["facility_name" => "VLA", "freq_min" => (1e9, 2e9)]`.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

Times are MJD, and frequencies are in hertz. The archive holds hundreds of thousands of
rows, and only a query of a place is quick. If the database gives up on a query, which it
does more often for one of a column that it has no index of, the query is asked again
twice, and then a [`RemoteServiceError`](@ref AstroQuery.RemoteServiceError) is thrown.
A column or value that NRAO cannot read throws [`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(nrao::Nrao, area::Union{Cone,Box}; columns = :all,
                                filters = nothing, maxrec = nothing)
    where = [VO.within(area; ra = "s_ra", dec = "s_dec"); VO.conditions(filters)]
    adql = "SELECT $(selection(columns)) FROM $TABLE WHERE " * join(where, " AND ")
    return ask(nrao, adql; maxrec)
end

"""
    query(nrao::Nrao; columns, filters, maxrec) -> AstroQuery.Result

The observations that meet the `filters`, wherever they are in the sky. The archive is
large, so a query needs `filters`, or a `maxrec` that is not large.

```julia
query(Nrao(); columns = ["obs_id", "target_name"], filters = "project_code" => "13A-084",
      maxrec = 20)
```
"""
function AstroQuery.query(nrao::Nrao; columns = :all, filters = nothing, maxrec = nothing)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing &&
        throw(InvalidQuery("the archive of NRAO is too large to give all of it; add filters or maxrec"))
    adql = "SELECT $(selection(columns)) FROM $TABLE"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return ask(nrao, adql; maxrec)
end

"""
    columns(nrao::Nrao) -> AstroQuery.Result

The columns of the table of observations, with their `column`, `unit`, `datatype` and
`description`.
"""
function AstroQuery.columns(nrao::Nrao)
    adql = "SELECT column_name AS \"column\", unit AS \"unit\", datatype AS \"datatype\", " *
           "description AS \"description\" FROM tap_schema.columns " *
           "WHERE table_name = $(VO.literal(TABLE)) ORDER BY column_index"
    return ask(nrao, adql)
end

end # module
