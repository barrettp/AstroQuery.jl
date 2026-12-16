# Queries of CADC, the Canadian Astronomy Data Centre: the observations of the many
# collections that it holds, such as those of CFHT, JCMT and Gemini and copies of those of
# HST and JWST, in the ObsCore table, and the files of each. The client is written with the
# public names of AstroQuery only, so that it could be a package of its own.
#
# The observations are asked through TAP, the files of an observation are listed by a
# DataLink service beside it, and public files are downloaded from the addresses that it
# gives. There is no login, so what is still proprietary cannot be had.
module CadcClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors, Request,
    Result, VO, VOTable, collections, currenttimeout, preferred, products, query, region,
    servers, submit, trymirrors, withconfig
using Unitful: @u_str
using URIs: URIs

export Cadc

const MIRRORS = Tuple(row.url for row in servers("cadc"; kind = "tap"))
const LINKS = Tuple(row.url for row in servers("cadc"; kind = "datalink"))

# The table of the observations.
const TABLE = "ivoa.ObsCore"

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# A query of a wide place, or of a large collection, can take a while.
const TIMEOUT = 300.0

# The most observations whose files are asked for in one request.
const BATCH = 50

# The columns that a query selects unless it asks for others.
const USUAL = ["obs_collection", "instrument_name", "obs_id", "target_name", "s_ra", "s_dec",
               "dataproduct_type", "calib_level", "t_min", "t_exptime", "em_min", "em_max",
               "obs_release_date", "obs_publisher_did"]

"""
    Cadc(; mirrors, links)

The Canadian Astronomy Data Centre, with the observations of the collections that it holds,
such as those of CFHT, JCMT, Gemini and DAO, and copies of those of HST, JWST and others. A
query answers with rows of its ObsCore table, [`products`](@ref) with the files of
observations, and `download` gets them:

```julia
using AstroQuery, Unitful

cadc = Cadc()
found = query(cadc, "M 101"; radius = 0.01u"°", filters = "obs_collection" => "CFHT")
files = products(cadc, found.obs_publisher_did[1:1])
download(cadc, files.access_url[1:1], "data")
```

The `mirrors` are the addresses of the TAP service of CADC, and `links` those of its DataLink
service, by default the ones that `servers("cadc")` lists. Set the preferences `cadc` and
`cadclinks` of AstroQuery to use others.

Only public data can be had, as there is no login yet.
"""
struct Cadc <: AbstractService
    mirrors::Mirrors
    links::Mirrors
end

Cadc(; mirrors = preferred("cadc", MIRRORS), links = preferred("cadclinks", LINKS)) =
    Cadc(Mirrors(mirrors), Mirrors(links))

Base.show(io::IO, cadc::Cadc) = print(io, "Cadc(", repr(first(cadc.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "cadc")

"""
    AstroQuery.VO.TAPService(cadc::Cadc)

The TAP service of CADC, to be asked in ADQL with `query`. Beside `ivoa.ObsCore` it has the
tables of CADC's own model, such as `caom2.Observation` and `caom2.Plane`:

```julia
query(VO.TAPService(Cadc()), "SELECT TOP 10 observationID, proposal_pi FROM caom2.Observation")
```
"""
VO.TAPService(cadc::Cadc) = tap(first(cadc.mirrors))

"""
    submit(cadc::Cadc, adql; maxrec, upload, run) -> AstroQuery.VO.Job

Run an ADQL query of CADC as a job, which is not waited for, see
[`submit`](@ref AstroQuery.submit).
"""
AstroQuery.submit(cadc::Cadc, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(mirror), adql; kw...), cadc.mirrors)

function ask(cadc::Cadc, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(mirror), adql; maxrec), cadc.mirrors)
    end
end

# The parts of a query

# The columns to select: the usual ones, those asked for, or every one.
function selection(asked)
    asked === :usual && return join(USUAL, ", ")
    asked === :all && return "*"
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :usual or :all"))
    return join(unique!(chosen), ", ")
end

function select(columns, distinct, where)
    adql = "SELECT $(distinct ? "DISTINCT " : "")$(selection(columns)) FROM $TABLE"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return adql
end

# Queries

"""
    query(cadc::Cadc, name; columns, filters, distinct, maxrec) -> AstroQuery.Result

The observations of the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve): those whose footprint meets a circle of 10 arcseconds
around it. For another radius, give one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(cadc::Cadc, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(cadc, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(cadc::Cadc, target; radius, columns, filters, distinct, maxrec) -> AstroQuery.Result
    query(cadc::Cadc, target; width, height, kw...)

The observations whose footprint meets a circle or a rectangle around `target`, which is an
object name or coordinates, in no particular order. A name is resolved with
[`resolve`](@ref AstroQuery.resolve).

- `columns`: the columns to select, a name or a list of names, `:usual`, the default, or
  `:all`. [`columns`](@ref AstroQuery.columns) lists them. The usual ones say what was
  observed, where, when, with what and for how long, and the `obs_publisher_did`, by which
  [`products`](@ref) asks for files.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(100)`, e.g., `["obs_collection" => ["CFHT", "JCMT"], "t_exptime" => >(600)]`.
- `distinct`: `true` for each different row once.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

A column or value that CADC cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(cadc::Cadc, area::Union{Cone,Box}; columns = :usual,
                                filters = nothing, distinct::Bool = false, maxrec = nothing)
    meets = "1 = INTERSECTS(s_region, $(VO.shape(area)))"
    return ask(cadc, select(columns, distinct, [meets; VO.conditions(filters)]); maxrec)
end

"""
    query(cadc::Cadc; columns, filters, distinct, maxrec) -> AstroQuery.Result

The observations that meet the `filters`, wherever they are in the sky. The archive holds
tens of millions of rows, so a query needs `filters`, or a `maxrec` that is not large.

```julia
query(Cadc(); filters = ["obs_collection" => "JCMT", "target_name" => "M101"], maxrec = 100)
```
"""
function AstroQuery.query(cadc::Cadc; columns = :usual, filters = nothing,
                          distinct::Bool = false, maxrec = nothing)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing &&
        throw(InvalidQuery("the archive of CADC is too large to give all of it; add filters or maxrec"))
    return ask(cadc, select(columns, distinct, where); maxrec)
end

"""
    collections(cadc::Cadc) -> AstroQuery.Result

The collections that CADC holds, with the columns `collection`, which a filter of
`obs_collection` takes, and `rows`, the number of rows that the table of observations has
of it.
"""
function AstroQuery.collections(cadc::Cadc)
    # A table that CADC keeps of what the observations hold, which is quick to add up.
    adql = "SELECT obs_collection AS collection, SUM(num_tuples) AS rows " *
           "FROM caom2.ObsCoreEnumField GROUP BY obs_collection ORDER BY obs_collection"
    return ask(cadc, adql)
end

"""
    columns(cadc::Cadc) -> AstroQuery.Result

The columns of the table of observations, with their `column`, `unit`, `ucd`, `datatype`
and `description`.
"""
function AstroQuery.columns(cadc::Cadc)
    adql = "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
           "datatype AS \"datatype\", description AS \"description\" FROM tap_schema.columns " *
           "WHERE table_name = $(VO.literal(TABLE)) ORDER BY column_index"
    return unquoted(ask(cadc, adql))
end

# CADC keeps the quotes of an alias in the name of a column: `"column"` is not `column`.
function unquoted(found::Result)
    others = [k for k in fieldnames(VOTable.Field) if k !== :name]
    fields = VOTable.Field[VOTable.Field(; name = strip(f.name, '"'),
                                         (k => getfield(f, k) for k in others)...)
                           for f in VOTable.fields(found)]
    return Result(VOTable.Table(fields, AbstractVector[found[i] for i in eachindex(fields)];
                                name = "columns"))
end

# The files of observations

text(value) = ismissing(value) ? "" : String(value)

# The identifier that CADC publishes a data set under, as in
# `ivo://cadc.nrc.ca/CFHT?1303024/1303024p`.
function checkidentifier(id::AbstractString)
    startswith(id, "ivo://") && !any(c -> isspace(c) || iscntrl(c), id) ||
        throw(InvalidQuery("not an identifier of data of CADC: $(repr(String(id)))"))
    return String(id)
end

checkidentifier(id) =
    throw(InvalidQuery("not an identifier of data of CADC: $(repr(id))"))

identifiers(id::AbstractString) = [checkidentifier(id)]
identifiers(ids::AbstractVector) =
    unique!(String[checkidentifier(id) for id in skipmissing(ids)])

function identifiers(found::Result)
    :obs_publisher_did in propertynames(found) || throw(InvalidQuery(
        "the table has no column obs_publisher_did, the identifiers of data sets"))
    return identifiers(found[:obs_publisher_did])
end

identifiers(other) = throw(InvalidQuery("not observations of CADC: $(repr(other))"))

# The columns of the links of DataLink that a list of products keeps.
const COPIED = ["access_url", "content_type", "content_length", "semantics", "description"]

"""
    products(cadc::Cadc, observations) -> AstroQuery.Result

The files of observations: a result of a query that has the column `obs_publisher_did`, one
identifier such as `"ivo://cadc.nrc.ca/CFHT?1303024/1303024p"`, or a vector of them. The
columns are `obs_publisher_did`, `access_url`, `content_type`, `content_length` (in bytes),
`semantics` and `description`. The `semantics` say what a file is: `#this` for the data,
`#auxiliary`, `#preview` and `#thumbnail`.

Files that are still proprietary are left out, with a warning, as there is no login. So is
an observation that CADC cannot list the files of.

```julia
files = products(Cadc(), "ivo://cadc.nrc.ca/CFHT?1303024/1303024p")
data = files.access_url[files.semantics .== "#this"]
```
"""
function AstroQuery.products(cadc::Cadc, observations)
    ids = identifiers(observations)
    isempty(ids) && throw(InvalidQuery("there are no observations to list the files of"))
    idfield = VOTable.Field(; name = "obs_publisher_did", datatype = "char", arraysize = "*")
    fields = VOTable.Field[]
    values = AbstractVector[]
    failed, closed = String[], 0
    reason = ""
    for batch in Iterators.partition(ids, BATCH)
        table = trymirrors(mirror -> VO.links(mirror, batch...), cadc.links)
        given = Dict(f.name => f for f in VOTable.fields(table))
        allowed = :link_authorized in propertynames(table) ? table.link_authorized :
                  fill(true, length(table.access_url))
        kept = Int[]
        for i in eachindex(table.access_url)
            why = text(table.error_message[i])
            if !isempty(why)
                push!(failed, String(table.ID[i]))
                reason = why
            elseif isempty(text(table.access_url[i])) || text(table.semantics[i]) == "#package"
                # A cutout service has no address, and a package repeats the other files.
                continue
            elseif isequal(allowed[i], false) || isequal(allowed[i], "false")
                closed += 1
            else
                push!(kept, i)
            end
        end
        part = AbstractVector[table.ID[kept]]
        append!(part, AbstractVector[table[name][kept] for name in COPIED])
        if isempty(fields)
            fields = [idfield; [given[name] for name in COPIED]]
            values = part
        else
            values = AbstractVector[vcat(a, b) for (a, b) in zip(values, part)]
        end
    end
    isempty(failed) || @warn "CADC could not list the files of some observations" observations =
        unique(failed) why = reason
    closed == 0 || @warn "some files are still proprietary and are left out" files = closed
    return Result(VOTable.Table(fields, values; name = "products"))
end

# Files

checkaddress(url) = occursin(r"^https?://"i, url) ? String(url) :
    throw(InvalidQuery("not the address of a file of CADC: $(repr(String(url)))"))

# A name for a file. It is the word of the server, so it must not lead out of the folder,
# nor be one that a file cannot have.
function checkname(name)
    bad(c) = c in ('/', '\\', ':', '*', '?', '"', '<', '>', '|') || iscntrl(c)
    (isempty(name) || name in (".", "..") || any(bad, name)) && throw(InvalidQuery(
        "not a name for a file: $(repr(String(name))); download it to a path of your own"))
    return String(name)
end

savedname(url) = checkname(URIs.unescapeuri(last(split(first(split(url, '?')), '/'; keepempty = false))))

"""
    download(cadc::Cadc, url, path; kw...) -> path

Download a file of CADC, such as an `access_url` of [`products`](@ref), into `path`.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, and a download that stopped is taken up again.
"""
Base.download(cadc::Cadc, url::AbstractString, path::AbstractString; kw...) =
    download(Request("GET", checkaddress(url); timeout = max(currenttimeout(), TIMEOUT)), path;
             kw...)

"""
    download(cadc::Cadc, data, folder; kw...) -> paths

Download several files into `folder`, each under its own name: `data` is a vector of
addresses, or a result of [`products`](@ref), of which everything is got, the previews too.
What is listed twice is got once, and two files of one name are refused.
"""
function Base.download(cadc::Cadc, urls::AbstractVector{<:AbstractString},
                       folder::AbstractString; kw...)
    addresses = unique(map(checkaddress, urls))
    saved = map(savedname, addresses)
    allunique(saved) || throw(InvalidQuery(
        "several have one name; download them to paths of their own"))
    return String[download(cadc, url, joinpath(folder, name); kw...)
                  for (url, name) in zip(addresses, saved)]
end

function Base.download(cadc::Cadc, data::Result, folder::AbstractString; kw...)
    :access_url in propertynames(data) ||
        throw(InvalidQuery("the table is not one of products"))
    return download(cadc, String[url for url in data.access_url if !ismissing(url)], folder;
                    kw...)
end

end # module
