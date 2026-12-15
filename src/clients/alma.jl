# Queries of the ALMA Science Archive: the observations of the Atacama Large Millimeter/
# submillimeter Array, in the ObsCore table, and the files of each observation. The client is
# written with the public names of AstroQuery only, so that it could be a package of its own.
#
# The observations are asked through TAP, the files of a member observation are listed by a
# DataLink service beside it, and public files are downloaded from the addresses that it
# gives. There is no login, so what is still proprietary cannot be had.
module AlmaClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors, Request,
    Result, VO, VOTable, currenttimeout, preferred, products, query, region, servers,
    submit, trymirrors, withconfig
using Unitful: @u_str
using URIs: URIs

export Alma

const MIRRORS = Tuple(row.url for row in servers("alma"; kind = "tap"))
const LINKS = Tuple(row.url for row in servers("alma"; kind = "datalink"))

# The table of the observations.
const TABLE = "ivoa.obscore"

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# A query of a wide place can take a while.
const TIMEOUT = 300.0

# The columns that a query selects unless it asks for others: what an observation is of, where
# and in what band, how finely and for how long it looked, and whether its data are public.
const USUAL = ["proposal_id", "member_ous_uid", "target_name", "s_ra", "s_dec", "band_list",
               "frequency", "spatial_resolution", "t_exptime", "dataproduct_type",
               "data_rights", "obs_release_date"]

"""
    Alma(; mirrors, links)

The ALMA Science Archive, with the observations of the Atacama Large Millimeter/submillimeter
Array. A query answers with rows of its ObsCore table, one for each spectral window or image
of a member observation, [`products`](@ref) with the files of members, and `download` gets
them:

```julia
using AstroQuery, Unitful

alma = Alma()
found = query(alma, "Crab"; radius = 0.1u"°")
data = products(alma, unique(found.member_ous_uid)[1:1])
download(alma, data.access_url[1], "README.txt")
```

The `mirrors` are the addresses of the TAP service of ALMA, and `links` those of its DataLink
service, by default the ones that `servers("alma")` lists. Set the preferences `alma` and
`almalinks` of AstroQuery to use others.

Only public data can be had, as there is no login. The files of an observation are tar files
of up to hundreds of gigabytes, so look at `content_length` before you download one.
"""
struct Alma <: AbstractService
    mirrors::Mirrors
    links::Mirrors
end

Alma(; mirrors = preferred("alma", MIRRORS), links = preferred("almalinks", LINKS)) =
    Alma(Mirrors(mirrors), Mirrors(links))

Base.show(io::IO, alma::Alma) = print(io, "Alma(", repr(first(alma.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "alma")

"""
    AstroQuery.VO.TAPService(alma::Alma)

The TAP service of ALMA, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Alma()), "SELECT TOP 10 member_ous_uid, target_name FROM ivoa.obscore")
```
"""
VO.TAPService(alma::Alma) = tap(first(alma.mirrors))

"""
    submit(alma::Alma, adql; maxrec, upload, run) -> AstroQuery.VO.Job

Run an ADQL query of ALMA as a job, which is not waited for, see
[`submit`](@ref AstroQuery.submit).
"""
AstroQuery.submit(alma::Alma, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(mirror), adql; kw...), alma.mirrors)

function ask(alma::Alma, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(mirror), adql; maxrec), alma.mirrors)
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
    query(alma::Alma, name; columns, filters, distinct, maxrec) -> AstroQuery.Result

The observations of the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve): those whose footprint meets a circle of 10 arcseconds
around it. For another radius, give one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(alma::Alma, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(alma, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(alma::Alma, target; radius, columns, filters, distinct, maxrec) -> AstroQuery.Result
    query(alma::Alma, target; width, height, kw...)

The observations whose footprint meets a circle or a rectangle around `target`, which is an
object name or coordinates, in no particular order. A name is resolved with
[`resolve`](@ref AstroQuery.resolve). The footprint is the region that an observation covers,
so a mosaic or a wide field is found by an object in it, whatever its middle.

- `columns`: the columns to select, a name or a list of names, `:usual`, the default, or
  `:all`. [`columns`](@ref AstroQuery.columns) lists them. The usual ones are the
  `proposal_id`, `member_ous_uid`, `target_name`, `s_ra`, `s_dec`, `band_list`, `frequency`
  (GHz), `spatial_resolution` (arcseconds), `t_exptime` (seconds), `dataproduct_type`,
  `data_rights` and `obs_release_date`.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(100)`, e.g., `["data_rights" => "Public", "frequency" => (200, 300)]`.
- `distinct`: `true` for each different row once. There is a row for each spectral window
  or image of an observation, so `columns = ["member_ous_uid", "target_name"]` with
  `distinct = true` has one for each member observation and target.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

A query of a place takes up to a minute. A column or value that ALMA cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(alma::Alma, area::Union{Cone,Box}; columns = :usual,
                                filters = nothing, distinct::Bool = false, maxrec = nothing)
    # The database of ALMA takes a polygon only if it is closed.
    meets = "1 = INTERSECTS($(VO.shape(area; closed = true)), s_region)"
    return ask(alma, select(columns, distinct, [meets; VO.conditions(filters)]); maxrec)
end

"""
    query(alma::Alma; columns, filters, distinct, maxrec) -> AstroQuery.Result

The observations that meet the `filters`, wherever they are in the sky. The archive holds
hundreds of thousands of rows, so a query needs `filters`, or a `maxrec` that is not large.

```julia
query(Alma(); filters = ["proposal_id" => "2016.1.00123.S"], distinct = true,
      columns = ["member_ous_uid", "target_name"])
```
"""
function AstroQuery.query(alma::Alma; columns = :usual, filters = nothing,
                          distinct::Bool = false, maxrec = nothing)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing &&
        throw(InvalidQuery("the archive of ALMA is too large to give all of it; add filters or maxrec"))
    return ask(alma, select(columns, distinct, where); maxrec)
end

"""
    columns(alma::Alma) -> AstroQuery.Result

The columns of the table of observations, with their `column`, `unit`, `ucd`, `datatype`
and `description`.
"""
function AstroQuery.columns(alma::Alma)
    adql = "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
           "datatype AS \"datatype\", description AS \"description\" FROM tap_schema.columns " *
           "WHERE table_name = $(VO.literal(TABLE)) ORDER BY column_index"
    return unquoted(ask(alma, adql))
end

# ALMA keeps the quotes of an alias in the name of a column: `"column"` is not `column`.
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

# The identifier of a member observation, as in `uid://A001/X879/X41b`. It goes into an
# address as it is, so it is checked.
function checkmember(id::AbstractString)
    occursin(r"^uid://[A-Za-z0-9]+/[A-Za-z0-9]+/[A-Za-z0-9]+$", id) ||
        throw(InvalidQuery("not the identifier of a member observation: $(repr(String(id)))"))
    return String(id)
end

checkmember(id) = throw(InvalidQuery("not the identifier of a member observation: $(repr(id))"))

members(id::AbstractString) = [checkmember(id)]
members(ids::AbstractVector) = unique!(String[checkmember(id) for id in skipmissing(ids)])

function members(found::Result)
    :member_ous_uid in propertynames(found) || throw(InvalidQuery(
        "the table has no column member_ous_uid, the identifiers of member observations"))
    return members(found[:member_ous_uid])
end

members(other) = throw(InvalidQuery("not observations of ALMA: $(repr(other))"))

function links(alma::Alma, ids)
    return trymirrors(mirror -> VO.links(mirror, ids...), alma.links)
end

"""
    products(alma::Alma, members) -> AstroQuery.Result

The files of observations: a result of a query that has the column `member_ous_uid`, one
identifier such as `"uid://A001/X879/X41b"`, or a vector of them. The columns are
`member_ous_uid`, `access_url`, `content_type`, `content_length` (in bytes), `semantics` and
`description`. The `semantics` say what a file is: `#this` for the data, `#auxiliary`,
`#progenitor` for the raw data, and `#documentation` for the README.

A member that ALMA tells nothing of is left out, with a warning that gives its reason. The
files of data that are not public are not listed, as there is no login: such a member gives
no row. The data of a member are one tar file, of up to hundreds of gigabytes.

```julia
data = products(Alma(), "uid://A001/X879/X41b")
data.content_length ./ 1e9               # gigabytes
```
"""
function AstroQuery.products(alma::Alma, rows)
    ids = members(rows)
    isempty(ids) && throw(InvalidQuery("there are no observations to list the files of"))
    table = links(alma, ids)

    failed = findall(!isempty ∘ text, table.error_message)
    isempty(failed) || @warn "ALMA could not list the files of some members" members =
        unique(String.(table.ID[failed])) why = text(table.error_message[first(failed)])
    kept = [i for i in eachindex(table.access_url)
            if !isempty(text(table.access_url[i])) && !(i in failed)]

    given = Dict(f.name => f for f in VOTable.fields(table))
    copied = ["access_url", "content_type", "content_length", "semantics", "description"]
    idfield = VOTable.Field(; name = "member_ous_uid", datatype = "char", arraysize = "*")
    fields = [idfield; [given[name] for name in copied]]
    values = AbstractVector[table.ID[kept]]
    append!(values, AbstractVector[table[name][kept] for name in copied])
    return Result(VOTable.Table(fields, values; name = "products"))
end

# Files

checkaddress(url) = occursin(r"^https?://"i, url) ? String(url) :
    throw(InvalidQuery("not the address of a file of ALMA: $(repr(String(url)))"))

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
    download(alma::Alma, url, path; kw...) -> path

Download a file of ALMA, such as an `access_url` of [`products`](@ref), into `path`.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, and a download that stopped is taken up again, so calling this again finishes
what is missing.

The data of an observation are one tar file, of up to hundreds of gigabytes, so look at
`content_length` first.
"""
Base.download(alma::Alma, url::AbstractString, path::AbstractString; kw...) =
    download(Request("GET", checkaddress(url)), path; kw...)

"""
    download(alma::Alma, data, folder; kw...) -> paths

Download several files into `folder`, each under its own name: `data` is a vector of addresses,
or a result of [`products`](@ref), of which everything is got, all the tar files too. A
result of `products` has missing addresses left out, and a part of it is chosen with
`String.(data.access_url[rows])`. What is listed twice is got once, and two of one name are
refused.
"""
function Base.download(alma::Alma, urls::AbstractVector{<:AbstractString},
                       folder::AbstractString; kw...)
    addresses = unique(map(checkaddress, urls))
    saved = map(savedname, addresses)
    allunique(saved) || throw(InvalidQuery(
        "several have one name; download them to paths of their own"))
    return String[download(alma, url, joinpath(folder, name); kw...)
                  for (url, name) in zip(addresses, saved)]
end

function Base.download(alma::Alma, data::Result, folder::AbstractString; kw...)
    :access_url in propertynames(data) ||
        throw(InvalidQuery("the table is not one of products"))
    return download(alma, String[url for url in data.access_url if !ismissing(url)], folder;
                    kw...)
end

end # module
