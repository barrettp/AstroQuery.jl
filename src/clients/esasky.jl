# Queries of ESASky, the all-sky portal of the European Space Agency, through its TAP service:
# the catalogues, the observations and the spectra of the missions that it shows, from Gaia and
# Hipparcos to XMM-Newton, Herschel, JWST and Euclid. The client is written with the public
# names of AstroQuery only, so that it could be a package of its own.
#
# The tables of the service do not agree on the names of the columns that hold the position,
# nor on how a row is placed on the sky: a source is a point, an observation is a footprint.
# What each table does is told by the descriptors that the service publishes for its own
# portal, as JSON, which the client reads and caches.
module EsaskyClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VO, VOTable, columns, currenttimeout,
    missions, perform, preferred, query, readjson, region, servers, trymirrors, withconfig
using Unitful: @u_str

export Esasky

const MIRRORS = Tuple(row.url for row in servers("esasky"; kind = "tap"))

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# A query of a wide place can take a while.
const TIMEOUT = 120.0

# The kinds of tables, as the service names the descriptors of each.
const KINDS = ("catalogs", "observations", "spectra")

"""
    Esasky(; mirrors)

[ESASky](https://sky.esa.int), the portal of the European Space Agency to the sky as its
missions saw it. Its TAP service holds the catalogues, observations and spectra of those
missions, which [`missions`](@ref) lists:

```julia
using AstroQuery, Unitful

esasky = Esasky()
missions(esasky)
query(esasky, "M 31"; mission = "Hipparcos-2", radius = 3u"°")
```

The `mirrors` are the addresses of the TAP service, by default the one that
`servers("esasky"; kind = "tap")` lists. Set the preference `esasky` of AstroQuery to use
others.
"""
struct Esasky <: AbstractService
    mirrors::Mirrors
end

Esasky(; mirrors = preferred("esasky", MIRRORS)) = Esasky(Mirrors(mirrors))

Base.show(io::IO, esasky::Esasky) = print(io, "Esasky(", repr(first(esasky.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "esasky")

"""
    AstroQuery.VO.TAPService(esasky::Esasky)

The TAP service of ESASky, to be asked in ADQL with `query`.
"""
VO.TAPService(esasky::Esasky) = tap(first(esasky.mirrors))

function ask(esasky::Esasky, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(mirror), adql; maxrec), esasky.mirrors)
    end
end

# The descriptors

# What the service says of a set of data of a mission: the table that holds it, the columns of
# the position, whether a row has a footprint that is to meet a place, and the columns that
# the portal shows, which are the usual ones.
struct Mission
    id::String
    name::String
    kind::String
    table::String
    ra::String
    dec::String
    footprint::Bool
    usual::Vector{String}
end

# An identifier of a table, or a column, goes into a query, so it is one that SQL has.
function identifier(text, what)
    text isa AbstractString && occursin(r"^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)?$", text) ||
        throw(ArgumentError("not $what: $(repr(text))"))
    return String(text)
end

# A text that a descriptor may leave empty.
wording(value) = value isa AbstractString ? String(strip(value)) : ""

function readmission(kind, descriptor)
    descriptor isa AbstractDict || throw(ArgumentError("a descriptor is not an object"))
    table = identifier(get(descriptor, "tapTable", nothing), "a table")
    shown = String[]
    for column in get(descriptor, "metadata", Any[])
        column isa AbstractDict && get(column, "visible", false) === true || continue
        name = get(column, "tapName", nothing)
        name isa AbstractString && occursin(r"^[A-Za-z_][A-Za-z0-9_]*$", name) && push!(shown, String(name))
    end
    name = wording(get(descriptor, "guiLongName", nothing))
    id = wording(get(descriptor, "mission", nothing))
    isempty(id) && throw(ArgumentError("a descriptor has no mission"))
    return Mission(id, isempty(name) ? id : name, kind, table,
                   identifier(get(descriptor, "tapRaColumn", nothing), "a column"),
                   identifier(get(descriptor, "tapDecColumn", nothing), "a column"),
                   get(descriptor, "useIntersectPolygonInsteadOfContainsPoint", false) === true,
                   unique!(shown))
end

# The descriptors of one kind of data, which are at the address of the service without its
# last part, `tap`.
function descriptors(esasky::Esasky, kind::AbstractString)
    return trymirrors(esasky.mirrors) do mirror
        address = replace(rstrip(mirror, '/'), r"/tap$" => "") * "/" * kind
        request = Request("GET", address; cache = "esasky", repeatable = true,
                          timeout = max(currenttimeout(), 60.0))
        response = perform(request; check = false, cacheif = r -> r.status == 200)
        response.status == 200 || throw(RemoteServiceError(address, response.status,
            "the service answered with a status of $(response.status)"))
        found = try
            body = response.body
            text = String(copy(body))
            readjson(isvalid(text) ? text : String(Char.(body)))
        catch err
            err isa ArgumentError || rethrow()
            throw(RemoteServiceError(address, 200, "the descriptors cannot be read"))
        end
        list = found isa AbstractDict ? get(found, "descriptors", nothing) : nothing
        list isa AbstractVector || throw(RemoteServiceError(address, 200,
            "the answer does not hold descriptors"))
        return try
            Mission[readmission(kind, d) for d in list]
        catch err
            err isa ArgumentError || rethrow()
            throw(RemoteServiceError(address, 200, "a descriptor cannot be read: " * err.msg))
        end
    end
end

function kindof(kind)
    kind === nothing && return KINDS
    chosen = lowercase(strip(String(kind)))
    chosen in KINDS || throw(InvalidQuery(
        "the kind of data is one of $(join(repr.(KINDS), ", ")), not $(repr(kind))"))
    return (chosen,)
end

function every(esasky::Esasky, kind)
    return reduce(vcat, [descriptors(esasky, k) for k in kindof(kind)])
end

# The mission that a query is about.
function pick(esasky::Esasky, name, kind)
    name === nothing && throw(InvalidQuery(
        "name the mission, as in mission = \"Gaia-DR3\"; missions lists them"))
    name isa Union{AbstractString,Symbol} || throw(InvalidQuery(
        "not the name of a mission: $(repr(name))"))
    wanted = lowercase(strip(String(name)))
    found = [m for m in every(esasky, kind) if lowercase(m.id) == wanted]
    isempty(found) && throw(InvalidQuery(
        "ESASky has no mission $(repr(String(name))); missions lists them"))
    length(found) > 1 && throw(InvalidQuery(
        "$(found[1].id) is among the $(join([m.kind for m in found], " and ")); " *
        "choose with kind = $(join(repr.([m.kind for m in found]), " or "))"))
    return only(found)
end

"""
    missions(esasky::Esasky; kind) -> AstroQuery.Result

The sets of data of the missions that ESASky shows, with the columns `mission`, which the
keyword `mission` of a query takes, its `name`, its `kind` (`"catalogs"`, `"observations"` or
`"spectra"`), the `table` that holds it, the columns `ra` and `dec` that place a row, and
`footprint`, which is `true` for the data whose rows are fields on the sky, as the images of a
telescope are, and not sources. With `kind`, those of that kind only.

A mission can have several kinds, as Herschel has observations and spectra.

```julia
missions(Esasky(); kind = "catalogs")
```
"""
function AstroQuery.missions(esasky::Esasky; kind = nothing)
    found = every(esasky, kind)
    fields = [VOTable.Field(; name, datatype = "char", arraysize = "*") for name in
              ("mission", "name", "kind", "table", "ra", "dec")]
    push!(fields, VOTable.Field(; name = "footprint", datatype = "boolean"))
    values = AbstractVector[String[m.id for m in found], String[m.name for m in found],
                            String[m.kind for m in found], String[m.table for m in found],
                            String[m.ra for m in found], String[m.dec for m in found],
                            Bool[m.footprint for m in found]]
    return Result(VOTable.Table(fields, values; name = "missions"))
end

# Queries

# The columns that the table has, with their UCDs. The descriptors are made for the portal,
# and a column that they name can be one that the table does not have, or one of another name.
function present(esasky::Esasky, mission::Mission)
    found = ask(esasky, "SELECT column_name, ucd FROM TAP_SCHEMA.columns WHERE table_name = " *
                        VO.literal(mission.table))
    isempty(found.column_name) && throw(InvalidQuery(
        "the table $(mission.table) of $(mission.id) is not in the service; " *
        "its descriptor is out of date"))
    return Dict{String,String}(String(n) => (ismissing(u) ? "" : String(u))
                               for (n, u) in zip(found.column_name, found.ucd))
end

# The columns of a position: those of the descriptor if the table has them, or else the ones
# that the table marks as its main position.
function position(mission::Mission, has)
    mission.ra in keys(has) && mission.dec in keys(has) && return mission.ra, mission.dec
    ra = [n for (n, u) in has if startswith(u, "pos.eq.ra;meta.main")]
    dec = [n for (n, u) in has if startswith(u, "pos.eq.dec;meta.main")]
    length(ra) == 1 && length(dec) == 1 && return only(ra), only(dec)
    throw(InvalidQuery("the rows of $(mission.id) cannot be asked by place: " *
                       "no columns of a position are known"))
end

# The columns to select.
function selection(mission::Mission, has, asked)
    asked === :all && return "*"
    if asked === :usual
        usual = [c for c in unique([mission.usual; position(mission, has)...]) if c in keys(has)]
        return isempty(usual) ? "*" : join(usual, ", ")
    end
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :usual or :all"))
    return join(unique!(chosen), ", ")
end

"""
    query(esasky::Esasky, name; mission, kind, columns, filters, maxrec) -> AstroQuery.Result

The rows of a mission around the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve). The radius is 10 arcseconds. For another radius, give
one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(esasky::Esasky, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(esasky, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(esasky::Esasky, target; radius, mission, kind, columns, filters, maxrec) -> AstroQuery.Result
    query(esasky::Esasky, target; width, height, mission, kind, ...)

The rows of a mission in a circle or a rectangle around `target`, which is an object name or
coordinates: the sources of a catalogue there, or the observations and spectra whose field
meets that place. A name is resolved with [`resolve`](@ref AstroQuery.resolve).

- `mission`: the mission, as [`missions`](@ref) lists it, in any case. It is needed.
- `kind`: `"catalogs"`, `"observations"` or `"spectra"`, for a mission that has more than
  one, such as `"Herschel"`.
- `columns`: the columns to select: a name or a list of names, `:usual`, the default, which
  are those that the portal of ESASky shows, or `:all`. [`columns`](@ref) lists them all.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(1000)`, e.g., `["vmag" => <(6)]`.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

```julia
query(Esasky(), "M 31"; mission = "Hipparcos-2", radius = 3u"°")
query(Esasky(), "NGC 253"; mission = "JWST-NEAR-IR", kind = "observations", radius = 0.1u"°")
```

A mission, column or value that ESASky cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(esasky::Esasky, area::Union{Cone,Box}; mission = nothing,
                                kind = nothing, columns = :usual, filters = nothing,
                                maxrec = nothing)
    chosen = pick(esasky, mission, kind)
    has = present(esasky, chosen)
    where = if chosen.footprint
        ["1 = INTERSECTS($(VO.shape(area)), fov)"]
    else
        ra, dec = position(chosen, has)
        [VO.within(area; ra, dec)]
    end
    append!(where, VO.conditions(filters))
    adql = "SELECT $(selection(chosen, has, columns)) FROM $(chosen.table) WHERE " *
           join(where, " AND ")
    return ask(esasky, adql; maxrec)
end

"""
    query(esasky::Esasky; mission, kind, columns, filters, maxrec) -> AstroQuery.Result

The rows of a mission wherever they are in the sky: all of them, or those that meet the
`filters`. A catalogue has up to billions of rows, so a query needs `filters`, or a `maxrec`
that is not large.

```julia
query(Esasky(); mission = "Hipparcos-2", columns = ["name", "ra", "dec"], filters = "vmag" => <(2))
```
"""
function AstroQuery.query(esasky::Esasky; mission = nothing, kind = nothing,
                          columns = :usual, filters = nothing, maxrec = nothing)
    chosen = pick(esasky, mission, kind)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing && throw(InvalidQuery(
        "a table of ESASky can be too large to give all of it; add filters or maxrec"))
    adql = "SELECT $(selection(chosen, present(esasky, chosen), columns)) FROM $(chosen.table)"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return ask(esasky, adql; maxrec)
end

"""
    columns(esasky::Esasky, mission; kind) -> AstroQuery.Result

The columns of the table of a mission, with their `column`, `unit`, `ucd`, `datatype` and
`description`.

```julia
columns(Esasky(), "Gaia-DR3")
```
"""
function AstroQuery.columns(esasky::Esasky, mission::Union{AbstractString,Symbol}; kind = nothing)
    chosen = pick(esasky, mission, kind)
    found = ask(esasky, "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
        "datatype AS \"datatype\", description AS \"description\" FROM TAP_SCHEMA.columns " *
        "WHERE table_name = $(VO.literal(chosen.table))")
    isempty(found.column) && throw(InvalidQuery(
        "ESASky lists no columns for the mission $(repr(String(mission)))"))
    return found
end

end # module
