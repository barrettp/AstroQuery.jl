# Queries of IRSA, the NASA/IPAC Infrared Science Archive: its catalogues, among them those
# of 2MASS, WISE, Spitzer, Herschel, Planck, ZTF and Euclid. The client is written with the
# public names of AstroQuery only, so that it could be a package of its own.
#
# The catalogues are asked through TAP, and in each the position of a row is in the columns
# `ra` and `dec`, unless a query says otherwise.
module IrsaClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors, Result, VO,
    VOTable, catalogs, columns, currenttimeout, istruncated, preferred, query, region, servers,
    submit, trymirrors, withconfig
using Unitful: @u_str

export Irsa

const MIRRORS = Tuple(row.url for row in servers("irsa"; kind = "tap"))

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# A query of a wide place can take a while.
const TIMEOUT = 120.0

"""
    Irsa(; mirrors)

IRSA, the NASA/IPAC Infrared Science Archive, with the catalogues of 2MASS, WISE and
NEOWISE, Spitzer, Herschel, Planck, ZTF, Euclid and many other infrared and optical surveys.
A query answers with the rows of a catalogue, and [`catalogs`](@ref) finds the catalogue:

```julia
using AstroQuery, Unitful

irsa = Irsa()
catalogs(irsa; words = "2mass")
query(irsa, "M 31"; catalog = "fp_psc", radius = 0.01u"°", columns = ["designation", "j_m"])
```

The `mirrors` are the addresses of the TAP service of IRSA, by default the one that
`servers("irsa"; kind = "tap")` lists. Set the preference `irsa` of AstroQuery to use others.
"""
struct Irsa <: AbstractService
    mirrors::Mirrors
end

Irsa(; mirrors = preferred("irsa", MIRRORS)) = Irsa(Mirrors(mirrors))

Base.show(io::IO, irsa::Irsa) = print(io, "Irsa(", repr(first(irsa.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "irsa")

"""
    AstroQuery.VO.TAPService(irsa::Irsa)

The TAP service of IRSA, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Irsa()), "SELECT TOP 10 designation, j_m FROM fp_psc WHERE j_m < 5")
```
"""
VO.TAPService(irsa::Irsa) = tap(first(irsa.mirrors))

"""
    submit(irsa::Irsa, adql; maxrec, upload, run) -> AstroQuery.VO.Job

Run an ADQL query of IRSA as a job, which is not waited for, see
[`submit`](@ref AstroQuery.submit).
"""
AstroQuery.submit(irsa::Irsa, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(mirror), adql; kw...), irsa.mirrors)

function ask(irsa::Irsa, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(mirror), adql; maxrec), irsa.mirrors)
    end
end

# The parts of a query

catalogname(::Nothing) =
    throw(InvalidQuery("name the catalogue, as in catalog = \"fp_psc\""))

# The name goes into the query as it is, so it is checked. A name may hold the name of its
# schema before a dot, as `cosmos.cosmos_cfht` does.
function catalogname(name::Union{AbstractString,Symbol})
    catalog = strip(String(name))
    occursin(r"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)?$", catalog) ||
        throw(InvalidQuery("not the name of a catalogue: $(repr(name))"))
    return String(catalog)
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

# Queries

"""
    query(irsa::Irsa, name; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a catalogue around the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve). The radius is 10 arcseconds. For another radius, give
one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(irsa::Irsa, name::String; catalog = nothing, kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    table = catalogname(catalog)
    return AstroQuery.queryregion(irsa, region(object; radius = RADIUS * u"°");
                                  catalog = table, kw...)
end

"""
    query(irsa::Irsa, target; radius, catalog, columns, filters, maxrec) -> AstroQuery.Result
    query(irsa::Irsa, target; width, height, catalog, kw...)

The rows of a catalogue in a circle or a rectangle around `target`, which is an object name
or coordinates, the nearest first. The column `dist` is the distance of each from the middle,
in arcseconds. A name is resolved with [`resolve`](@ref AstroQuery.resolve).

- `catalog`: the name of a catalogue, which [`catalogs`](@ref) finds. It is needed.
- `columns`: the columns to select, or `:all`, the default. A catalogue can have hundreds.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(1000)`, e.g., `["j_m" => (8, 12), "cc_flg" => "000"]`.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

The position of a row is taken from its columns `ra` and `dec`. A table that has none, or
others, such as `w1mfra` and `w1mfdec` of `allwise_mfpos`, cannot be asked by place: write
the query in ADQL for [`AstroQuery.VO.TAPService`](@ref AstroQuery.VO.TAPService(::AstroQuery.Irsa)).
A catalogue, column or value that IRSA cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(irsa::Irsa, area::Union{Cone,Box}; catalog = nothing,
                                columns = :all, filters = nothing, maxrec = nothing)
    table = catalogname(catalog)
    # IRSA gives the distance with all the columns only for a table that has an alias.
    select = columns === :all ? "t.*" : selection(columns)
    centre = "$(rad2deg(area.center.ra)), $(rad2deg(area.center.dec))"
    distance = "DISTANCE(POINT('ICRS', t.ra, t.dec), POINT('ICRS', $centre)) AS dist"
    where = [VO.within(area; ra = "t.ra", dec = "t.dec"); VO.conditions(filters)]
    adql = "SELECT $distance, $select FROM $table AS t WHERE " * join(where, " AND ") *
           " ORDER BY dist"
    return ask(irsa, adql; maxrec)
end

"""
    query(irsa::Irsa; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a catalogue wherever they are in the sky: all of them, or those that meet the
`filters`. IRSA holds catalogues of billions of rows, so a query needs `filters`, or a
`maxrec` that is not large.

```julia
query(Irsa(); catalog = "fp_psc", columns = ["designation", "j_m"], filters = "j_m" => <(2))
```
"""
function AstroQuery.query(irsa::Irsa; catalog = nothing, columns = :all, filters = nothing,
                          maxrec = nothing)
    table = catalogname(catalog)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing && throw(InvalidQuery(
        "a catalogue of IRSA is too large to give all of it; add filters or maxrec"))
    adql = "SELECT $(selection(columns)) FROM $table"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return ask(irsa, adql; maxrec)
end

# Catalogues and their columns

# The descriptions of IRSA hold links, which are of no use in a table.
function untagged(title::AbstractString)
    text = replace(replace(title, r"<[^>]*>" => ""), r"\s+" => " ")
    return String(strip(replace(text, "( " => "(", " )" => ")")))
end
untagged(title) = title

"""
    catalogs(irsa::Irsa; words, schema) -> AstroQuery.Result

The catalogues and other tables of IRSA, with the columns `catalog`, `schema` (the mission or
survey that a table belongs to), `title` and `rows` (how many). With `words`, those whose name
or title holds all of them, whatever their case. With `schema`, those of one mission or survey.

```julia
catalogs(Irsa(); words = "allwise")
catalogs(Irsa(); schema = "wise")
```
"""
function AstroQuery.catalogs(irsa::Irsa; words = nothing, schema = nothing)
    where = String[]
    for word in (words === nothing ? String[] : split(lowercase(String(words))))
        occursin('%', word) && throw(InvalidQuery("a word cannot hold %: $(repr(word))"))
        like = VO.literal("%" * word * "%")
        push!(where, "(LOWER(table_name) LIKE $like OR LOWER(description) LIKE $like)")
    end
    schema === nothing || push!(where, "schema_name = $(VO.literal(strip(String(schema))))")
    adql = "SELECT table_name AS \"catalog\", schema_name AS \"schema\", " *
           "description AS \"title\", irsa_nrows AS \"rows\" FROM TAP_SCHEMA.tables"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    found = ask(irsa, adql * " ORDER BY schema_name, table_name")
    titles = AbstractVector[found[1], found[2], untagged.(found[3]), found[4]]
    table = VOTable.Table(VOTable.fields(found), titles; name = "catalogs")
    return Result(table; truncated = istruncated(found),
                  messages = AstroQuery.messages(found), resources = VOTable.resources(found))
end

"""
    columns(irsa::Irsa, catalog) -> AstroQuery.Result

The columns of a catalogue, with their `column`, `unit`, `ucd`, `datatype` and `description`.

```julia
columns(Irsa(), "fp_psc")
```
"""
function AstroQuery.columns(irsa::Irsa, catalog::Union{AbstractString,Symbol})
    table = catalogname(catalog)
    found = ask(irsa, "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
        "datatype AS \"datatype\", description AS \"description\" FROM TAP_SCHEMA.columns " *
        "WHERE table_name = $(VO.literal(table)) ORDER BY column_index")
    isempty(found.column) && throw(InvalidQuery("IRSA has no catalogue $(repr(table))"))
    return found
end

end # module
