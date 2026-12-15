# Queries of the Science Archive Facility of ESO: the reduced data products, the raw data of
# its telescopes and the catalogues that observers have given back, and the files of them.
# The client is written with the public names of AstroQuery only, so that it could be a
# package of its own.
#
# The observations are asked through the TAP service `tap_obs`, the catalogues through
# `tap_cat`, and the files of a dataset are listed by a DataLink service. Public files are
# downloaded from the addresses that it gives. There is no login, so what is still
# proprietary cannot be had.
module EsoClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors, Request,
    Result, VO, VOTable, currenttimeout, preferred, products, query, region, servers,
    submit, trymirrors, withconfig
using Unitful: @u_str
using URIs: URIs

export Eso

const MIRRORS = Tuple(row.url for row in servers("eso"; kind = "tap"))
const CATALOGUES = Tuple(row.url for row in servers("esocatalogs"; kind = "tap"))
const LINKS = Tuple(row.url for row in servers("eso"; kind = "datalink"))

# The tables that are searched by the place of their rows: the reduced data products, which
# have a footprint, and the raw data, which have a point.
const OBSCORE = "ivoa.ObsCore"
const RAW = "dbo.raw"

# The schema of the catalogues, which are asked at a service of their own.
const CATALOGUESCHEMA = "safcat"

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# A query of a wide place can take a while.
const TIMEOUT = 300.0

# The columns that a query selects unless it asks for others.
const USUAL = Dict(
    OBSCORE => ["obs_id", "dp_id", "target_name", "s_ra", "s_dec", "instrument_name",
                "dataproduct_type", "obs_collection", "em_min", "em_max", "t_exptime",
                "proposal_id", "obs_release_date"],
    RAW => ["dp_id", "object", "ra", "dec", "instrument", "dp_cat", "dp_type", "exposure",
            "date_obs", "prog_id", "release_date"])

"""
    Eso(; mirrors, catalogues, links)

The Science Archive Facility of the European Southern Observatory. A query answers with rows
of a table: by default of `ivoa.ObsCore`, the reduced data products of all the instruments,
a row for each product. The raw data of the telescopes are in `dbo.raw`, and the catalogues
of the observers in the schema `safcat`. [`products`](@ref) lists the files of a dataset, and
`download` gets them:

```julia
using AstroQuery, Unitful

eso = Eso()
found = query(eso, "Crab"; radius = 0.1u"°")
data = products(eso, found.dp_id[1:1])
download(eso, data.access_url[1], "data.fits")
```

The `mirrors` are the addresses of the TAP service of the observations, `catalogues` that of
the catalogues, and `links` the DataLink service, by default the ones that `servers("eso")`
lists. Set the preferences `eso`, `esocatalogs` and `esolinks` of AstroQuery to use others.

Only public data can be had, as there is no login: a row of a dataset has its `release_date`.
"""
struct Eso <: AbstractService
    mirrors::Mirrors
    catalogues::Mirrors
    links::Mirrors
end

Eso(; mirrors = preferred("eso", MIRRORS), catalogues = preferred("esocatalogs", CATALOGUES),
    links = preferred("esolinks", LINKS)) =
    Eso(Mirrors(mirrors), Mirrors(catalogues), Mirrors(links))

Base.show(io::IO, eso::Eso) = print(io, "Eso(", repr(first(eso.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "eso")

"""
    AstroQuery.VO.TAPService(eso::Eso)

The TAP service of ESO for the observations, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Eso()), "SELECT TOP 10 dp_id, target_name FROM ivoa.ObsCore")
```
"""
VO.TAPService(eso::Eso) = tap(first(eso.mirrors))

"""
    submit(eso::Eso, adql; maxrec, upload, run) -> AstroQuery.Job

Run an ADQL query of ESO as a job at its service of observations, which is not waited for,
see [`submit`](@ref AstroQuery.submit).
"""
AstroQuery.submit(eso::Eso, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(mirror), adql; kw...), eso.mirrors)

function ask(mirrors::Mirrors, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(mirror), adql; maxrec), mirrors)
    end
end

# The parts of a query

# The name goes into the query as it is, so it is checked. ESO names its tables with the
# schema first, as in `ivoa.ObsCore`. The case of the two that are known is mended.
function catalogname(name::Union{AbstractString,Symbol})
    catalog = strip(String(name))
    occursin(r"^[A-Za-z][A-Za-z0-9_]*\.[A-Za-z][A-Za-z0-9_]*$", catalog) ||
        throw(InvalidQuery("not the name of a table of ESO, which is as in " *
                           "`ivoa.ObsCore`: $(repr(name))"))
    for known in (OBSCORE, RAW)
        lowercase(catalog) == lowercase(known) && return known
    end
    return String(catalog)
end

catalogname(name) = throw(InvalidQuery("not the name of a table of ESO: $(repr(name))"))

# The catalogues are asked at a service of their own.
iscatalogue(table) = startswith(lowercase(table), CATALOGUESCHEMA * ".")

mirrorsof(eso::Eso, table) = iscatalogue(table) ? eso.catalogues : eso.mirrors

# The columns to select: the usual ones of the table, those asked for, or every one.
function selection(asked, table)
    asked === :usual && return join(get(USUAL, table, ["*"]), ", ")
    asked === :all && return "*"
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :usual or :all"))
    return join(unique!(chosen), ", ")
end

function select(asked, table, distinct, extra, where)
    columns = selection(asked, table)
    columns = isempty(extra) ? columns : "$extra, $columns"
    adql = "SELECT $(distinct ? "DISTINCT " : "")$columns FROM $table"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return adql
end

# How a table is searched by the place of its rows.
abstract type Search end

# A table with a footprint in `s_region`, which an area has to meet, and a position of each
# row, by which they are ordered.
struct Footprint <: Search
    ra::String
    dec::String
end

# A catalogue, of which the columns of the position are asked for. Its service takes a circle
# only, and does not compute a distance.
struct Catalogue <: Search end

search(table) =
    table == OBSCORE ? Footprint("s_ra", "s_dec") :
    table == RAW ? Footprint("ra", "dec") :
    iscatalogue(table) ? Catalogue() :
    throw(InvalidQuery("ESO searches a place in $OBSCORE, $RAW and the catalogues " *
                       "($CATALOGUESCHEMA.*): not in $(repr(table)); " *
                       "use filters, or write the query in ADQL"))

# The columns that a catalogue marks as the position of a row, however it names them.
function positioncolumns(eso::Eso, table)
    found = ask(eso.catalogues, "SELECT column_name, ucd FROM TAP_SCHEMA.columns WHERE " *
        "table_name = $(VO.literal(table)) AND " *
        "(ucd = 'pos.eq.ra;meta.main' OR ucd = 'pos.eq.dec;meta.main')")
    ra = [c for (c, u) in zip(found.column_name, found.ucd) if u == "pos.eq.ra;meta.main"]
    dec = [c for (c, u) in zip(found.column_name, found.ucd) if u == "pos.eq.dec;meta.main"]
    length(ra) == 1 && length(dec) == 1 || throw(InvalidQuery(
        "ESO has no catalogue $(repr(table)) with a position to search by"))
    return VO.columnname(only(ra)), VO.columnname(only(dec))
end

# What the search of an area adds to a query: the distance to select, the conditions and the
# order.
function place(eso::Eso, search::Footprint, table, area)
    centre = "$(rad2deg(area.center.ra)), $(rad2deg(area.center.dec))"
    distance = "DISTANCE(POINT('ICRS', $(search.ra), $(search.dec)), POINT('ICRS', $centre)) AS dist"
    return distance, ["1 = INTERSECTS($(VO.shape(area)), s_region)"], " ORDER BY dist"
end

function place(eso::Eso, ::Catalogue, table, area::Cone)
    ra, dec = positioncolumns(eso, table)
    return "", [VO.within(area; ra, dec)], ""
end

place(eso::Eso, ::Catalogue, table, ::Box) = throw(InvalidQuery(
    "the service of the catalogues of ESO takes a circle only: give a radius, not a width"))

# Queries

"""
    query(eso::Eso, name; catalog, columns, filters, distinct, maxrec) -> AstroQuery.Result

The rows of a table around the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve): those that meet a circle of 10 arcseconds around it.
For another radius, give one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(eso::Eso, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(eso, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(eso::Eso, target; radius, catalog, columns, filters, distinct, maxrec) -> AstroQuery.Result
    query(eso::Eso, target; width, height, catalog, kw...)

The rows of a table in a circle or a rectangle around `target`, which is an object name or
coordinates. A name is resolved with [`resolve`](@ref AstroQuery.resolve).

- `catalog`: the table, as [`catalogs`](@ref AstroQuery.catalogs) names it. A place can be
  searched in `"ivoa.ObsCore"`, the default, which holds the reduced data products, in
  `"dbo.raw"`, the raw data, and in the catalogues of the schema `safcat`. For the first two
  the rows are those whose footprint meets the place, nearest first, with the column `dist`,
  the distance in degrees of their position from the middle of the place. A catalogue
  takes a circle only, not a rectangle, and its rows are in no particular order.
- `columns`: the columns to select, a name or a list of names, `:usual`, the default, or
  `:all`. [`columns`](@ref AstroQuery.columns) lists them. The usual ones of `ivoa.ObsCore`
  are `obs_id`, `dp_id` (what [`products`](@ref) asks for), `target_name`, `s_ra`, `s_dec`,
  `instrument_name`, `dataproduct_type`, `obs_collection`, `em_min` and `em_max` (in
  metres), `t_exptime` (in seconds), `proposal_id` and `obs_release_date`; of `dbo.raw`
  `dp_id`, `object`, `ra`, `dec`, `instrument`, `dp_cat`, `dp_type`, `exposure`,
  `date_obs`, `prog_id` and `release_date`; of a catalogue all of them.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(600)`, e.g., `["instrument_name" => "MUSE", "dataproduct_type" => "cube"]`.
- `distinct`: `true` for each different row once.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

A query of a place takes up to a minute. A column or value that ESO cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(eso::Eso, area::Union{Cone,Box}; catalog = OBSCORE,
                                columns = :usual, filters = nothing, distinct::Bool = false,
                                maxrec = nothing)
    table = catalogname(catalog)
    extra, where, order = place(eso, search(table), table, area)
    adql = select(columns, table, distinct, extra, [where; VO.conditions(filters)]) * order
    return ask(mirrorsof(eso, table), adql; maxrec)
end

"""
    query(eso::Eso; catalog, columns, filters, distinct, maxrec) -> AstroQuery.Result

The rows of a table wherever they are in the sky: all of them, or those that meet the
`filters`. Any table can be asked, not only those that a place is searched in. The archive
holds millions of rows, so a query needs `filters`, or a `maxrec` that is not large.

```julia
query(Eso(); filters = ["instrument_name" => "MUSE", "proposal_id" => "094.B-0321(A)"],
      columns = ["dp_id", "target_name"], maxrec = 10)
```
"""
function AstroQuery.query(eso::Eso; catalog = OBSCORE, columns = :usual, filters = nothing,
                          distinct::Bool = false, maxrec = nothing)
    table = catalogname(catalog)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing && throw(InvalidQuery(
        "the archive of ESO is too large to give all of it; add filters or maxrec"))
    return ask(mirrorsof(eso, table), select(columns, table, distinct, "", where); maxrec)
end

# Tables and their columns

"""
    catalogs(eso::Eso; words, schema) -> AstroQuery.Result

The tables of a schema of ESO, with the columns `catalog`, `schema` and `title`. The
schema is `"safcat"` by default, the catalogues of the observers, such as VHS and UltraVISTA.
The others are `"ivoa"` (the reduced data products), `"dbo"` (the raw data and the
spectra), `"ist"` (the raw data of each instrument), `"phase3v2"`, `"asm"` (the weather and
the seeing of the sites) and `"util"`. With `words`, those whose name or title holds all of
them, whatever their case.

```julia
catalogs(Eso(); words = "vhs")
catalogs(Eso(); schema = "ist")
```
"""
function AstroQuery.catalogs(eso::Eso; words = nothing, schema = CATALOGUESCHEMA)
    schema = checkschema(schema)
    mirrors = mirrorsof(eso, schema * ".")
    adql = "SELECT table_name AS \"catalog\", schema_name AS \"schema\", description AS \"title\" " *
           "FROM TAP_SCHEMA.tables WHERE schema_name = $(VO.literal(schema))"
    found = ask(mirrors, adql)
    needed = wordlist(words)
    isempty(needed) && return found
    # The service has no function for the case of a text, so the words are looked for here.
    names = String[name for (name, title) in zip(found.catalog, found.title)
                   if all(w -> occursin(w, lowercase(name * " " * coalesce(title, ""))), needed)]
    chosen = isempty(names) ? "1 = 0" : "table_name IN ($(join(VO.literal.(names), ", ")))"
    return ask(mirrors, adql[1:first(findfirst(" WHERE ", adql))-1] * " WHERE " * chosen)
end

function checkschema(schema)
    text = strip(String(schema))
    occursin(r"^[A-Za-z][A-Za-z0-9_]*$", text) ||
        throw(InvalidQuery("not the name of a schema: $(repr(schema))"))
    return text
end

wordlist(::Nothing) = String[]
wordlist(word::Union{AbstractString,Symbol}) = wordlist(split(String(word)))
function wordlist(words::AbstractVector)
    list = [lowercase(strip(String(w))) for w in words]
    filter!(!isempty, list)
    return list
end

"""
    columns(eso::Eso, catalog = "ivoa.ObsCore") -> AstroQuery.Result

The columns of a table of ESO, with their `column`, `unit`, `ucd`, `datatype` and
`description`.
"""
function AstroQuery.columns(eso::Eso, catalog = OBSCORE)
    table = catalogname(catalog)
    adql = "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
           "datatype AS \"datatype\", description AS \"description\" FROM TAP_SCHEMA.columns " *
           "WHERE table_name = $(VO.literal(table)) ORDER BY column_index"
    found = ask(mirrorsof(eso, table), adql)
    isempty(found.column) && throw(InvalidQuery(
        "ESO has no table $(repr(table)); `catalogs` lists them"))
    return found
end

# The files of datasets

text(value) = ismissing(value) ? "" : String(value)

const IDPREFIX = "ivo://eso.org/ID?"

# The most datasets of one request: their identifiers go into the address.
const MOST = 50

# The identifier of a file of the archive, as in `ADP.2017-05-12T10:03:31.057`. It goes into
# an address as it is, so it is checked.
function checkfile(id::AbstractString)
    name = String(startswith(id, IDPREFIX) ? id[length(IDPREFIX)+1:end] : id)
    occursin(r"^[A-Za-z0-9_-]+\.[0-9][0-9T:.-]*$", name) ||
        throw(InvalidQuery("not the identifier of a file of ESO: $(repr(String(id)))"))
    return name
end

checkfile(id) = throw(InvalidQuery("not the identifier of a file of ESO: $(repr(id))"))

files(id::AbstractString) = [checkfile(id)]
files(ids::AbstractVector) = unique!(String[checkfile(id) for id in skipmissing(ids)])

function files(found::Result)
    :dp_id in propertynames(found) || throw(InvalidQuery(
        "the table has no column dp_id, the identifiers of the files of the archive"))
    return files(found[:dp_id])
end

files(other) = throw(InvalidQuery("not datasets of ESO: $(repr(other))"))

"""
    products(eso::Eso, datasets) -> AstroQuery.Result

The files that belong to datasets: a result of a query that has the column `dp_id`, one
identifier such as `"ADP.2017-05-12T10:03:31.057"`, or a vector of them. The columns are
`dp_id` (of the dataset asked), `access_url`, `content_type`, `content_length` (in bytes),
`semantics` and `description`. The `semantics` say what a file is: `#this` for the dataset,
`#auxiliary`, `#progenitor` for the raw files that it was made of, and a link to the
documentation of the collection.

A dataset that ESO tells nothing of is left out, with a warning that gives its reason. A
dataset that is not yet public has its files listed, but ESO refuses a download of them.

```julia
data = products(Eso(), "ADP.2017-05-12T10:03:31.057")
data.content_length ./ 1e6              # megabytes
```
"""
function AstroQuery.products(eso::Eso, datasets)
    ids = files(datasets)
    isempty(ids) && throw(InvalidQuery("there are no datasets to list the files of"))
    length(ids) <= MOST || throw(InvalidQuery(
        "ask for $MOST datasets at most at a time, not $(length(ids))"))
    # The service of ESO takes a GET only, for one dataset or several.
    address(mirror) = mirror * "?" * join(("ID=" * URIs.escapeuri(IDPREFIX * id) for id in ids), "&")
    table = trymirrors(mirror -> VO.links(address(mirror)), eso.links)

    failed = findall(!isempty ∘ text, table.error_message)
    isempty(failed) || @warn "ESO could not list the files of some datasets" datasets =
        unique(String.(table.ID[failed])) why = text(table.error_message[first(failed)])
    kept = [i for i in eachindex(table.access_url)
            if !isempty(text(table.access_url[i])) && !(i in failed)]

    given = Dict(f.name => f for f in VOTable.fields(table))
    copied = ["access_url", "content_type", "content_length", "semantics", "description"]
    idfield = VOTable.Field(; name = "dp_id", datatype = "char", arraysize = "*")
    fields = [idfield; [given[name] for name in copied]]
    values = AbstractVector[String[checkfile(text(id)) for id in table.ID[kept]]]
    append!(values, AbstractVector[table[name][kept] for name in copied])
    return Result(VOTable.Table(fields, values; name = "products"))
end

# Files

checkaddress(url) = occursin(r"^https?://"i, url) ? String(url) :
    throw(InvalidQuery("not the address of a file of ESO: $(repr(String(url)))"))

# A name for a file. It is the word of the server, so it must not lead out of the folder,
# nor be one that a file cannot have.
function checkname(name)
    bad(c) = c in ('/', '\\', ':', '*', '?', '"', '<', '>', '|') || iscntrl(c)
    (isempty(name) || name in (".", "..") || any(bad, name)) && throw(InvalidQuery(
        "not a name for a file: $(repr(String(name))); download it to a path of your own"))
    return String(name)
end

# The identifier of a file is its name, but for the colons of its time, which not every
# system allows in a name. The documentation of a collection has an address of the service of
# links, and is named by what is asked of it.
function savedname(url)
    parts = URIs.URI(url)
    name = URIs.unescapeuri(last(split(parts.path, '/'; keepempty = false)))
    if name == "links"
        what = get(URIs.queryparams(parts), "eso_download", "")
        isempty(what) || (name = what)
    end
    return checkname(replace(name, ':' => '_'))
end

"""
    download(eso::Eso, url, path; kw...) -> path

Download a file of ESO, such as an `access_url` of [`products`](@ref), into `path`.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, and a download that stopped is taken up again, so calling this again finishes
what is missing. The data of ESO are FITS files mostly, so a `path` that ends in `.fits` is
a good one.
"""
Base.download(eso::Eso, url::AbstractString, path::AbstractString; kw...) =
    download(Request("GET", checkaddress(url)), path; kw...)

"""
    download(eso::Eso, data, folder; kw...) -> paths

Download several files into `folder`, each under the name of its identifier, with `_` for the
colons: `data` is a vector of addresses, or a result of [`products`](@ref), of which everything
is got, the progenitors too. A result of `products` has missing addresses left out, and a part
of it is chosen with `String.(data.access_url[rows])`. What is listed twice is got once, and
two of one name are refused.
"""
function Base.download(eso::Eso, urls::AbstractVector{<:AbstractString},
                       folder::AbstractString; kw...)
    addresses = unique(map(checkaddress, urls))
    saved = map(savedname, addresses)
    allunique(saved) || throw(InvalidQuery(
        "several have one name; download them to paths of their own"))
    return String[download(eso, url, joinpath(folder, name); kw...)
                  for (url, name) in zip(addresses, saved)]
end

function Base.download(eso::Eso, data::Result, folder::AbstractString; kw...)
    :access_url in propertynames(data) ||
        throw(InvalidQuery("the table is not one of products"))
    return download(eso, String[url for url in data.access_url if !ismissing(url)], folder;
                    kw...)
end

end # module
