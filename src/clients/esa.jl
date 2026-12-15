# Queries of the science archives of the European Space Agency: the observations of the Hubble
# Space Telescope and the data products and catalogues of Euclid. The client is written with
# the public names of AstroQuery only, so that it could be a package of its own.
#
# Each mission has a TAP service of the same kind. The observations are in the table
# `ivoa.ObsCore`, one row for each product, with its footprint and the address of its file.
# The other tables, such as the catalogues of Euclid, are searched by the columns that the
# service marks as their position. There is no login, so what is not public cannot be had.
module EsaClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors, Request,
    Result, VO, VOTable, currenttimeout, istruncated, preferred, query, region, servers, submit,
    trymirrors, withconfig
using Unitful: @u_str
using URIs: URIs

export Esa

# The missions whose archives are asked, and the address of the TAP service of each.
const MISSIONS = ("hubble", "euclid")

mirrorsof(mission) = Tuple(row.url for row in servers(mission; kind = "tap"))

# The table of the observations, in which a place is searched by the footprint of its rows.
const OBSCORE = "ivoa.ObsCore"

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# A query of a wide place can take a while.
const TIMEOUT = 300.0

# The columns that a query of the observations selects unless it asks for others.
const USUAL = Dict(
    "hubble" => ["obs_id", "target_name", "s_ra", "s_dec", "instrument_name", "dataproduct_type",
                 "calib_level", "em_min", "em_max", "t_exptime", "obs_release_date",
                 "access_url"],
    "euclid" => ["file_name", "obs_collection", "s_ra", "s_dec", "instrument_name", "filter",
                 "dataproduct_type", "calib_level", "access_url"])

"""
    Esa(mission = "hubble"; mirrors)

The science archive of a mission of the European Space Agency: `"hubble"` for the Hubble
Space Telescope, or `"euclid"` for Euclid. A query answers with rows of a table: by default
of `ivoa.ObsCore`, the observations, a row for each product, with the address of its file
in the column `access_url`. `download` gets the files:

```julia
using AstroQuery, SkyCoords, Unitful

hubble = Esa("hubble")
found = query(hubble, "M 51"; radius = 0.05u"°", maxrec = 10)
download(hubble, found.access_url[1], "m51.zip")

euclid = Esa("euclid")
field = ICRSCoords(deg2rad(267.9), deg2rad(67.2))
query(euclid, field; catalog = "q1.mer_catalogue", radius = 0.005u"°", maxrec = 10)
```

The `mirrors` are the addresses of the TAP service of the mission, by default the ones that
`servers(mission; kind = "tap")` lists. Set the preference of AstroQuery that is named after
the mission, `hubble` or `euclid`, to use others.

Only public data can be had, as there is no login: a row of the observations has its
`obs_release_date` or its `obs_collection`, the release of Euclid that holds it.
"""
struct Esa <: AbstractService
    mission::String
    mirrors::Mirrors
end

function Esa(mission::AbstractString = "hubble"; mirrors = nothing)
    name = lowercase(strip(String(mission)))
    name in MISSIONS || throw(InvalidQuery(
        "not a mission with an archive here: $(repr(String(mission))); the missions are " *
        join(repr.(MISSIONS), ", ", " and ")))
    return Esa(name, Mirrors(mirrors === nothing ? preferred(name, mirrorsof(name)) : mirrors))
end

Base.show(io::IO, esa::Esa) = print(io, "Esa(", repr(esa.mission), ")")

# The TAP service at a mirror.
tap(esa::Esa, mirror) = VO.TAPService(mirror; name = esa.mission)

"""
    AstroQuery.VO.TAPService(esa::Esa)

The TAP service of the archive of the mission, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Esa("hubble")), "SELECT TOP 10 obs_id, target_name FROM ivoa.ObsCore")
```
"""
VO.TAPService(esa::Esa) = tap(esa, first(esa.mirrors))

"""
    submit(esa::Esa, adql; maxrec, upload, run) -> AstroQuery.Job

Run an ADQL query of the archive as a job, which is not waited for, see
[`submit`](@ref AstroQuery.submit).
"""
AstroQuery.submit(esa::Esa, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(esa, mirror), adql; kw...), esa.mirrors)

function ask(esa::Esa, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(esa, mirror), adql; maxrec), esa.mirrors)
    end
end

# The parts of a query

# The name goes into the query as it is, so it is checked. The archives name their tables with
# the schema first, as in `ivoa.ObsCore`, and do not mind the case.
function catalogname(name::Union{AbstractString,Symbol})
    catalog = strip(String(name))
    occursin(r"^[A-Za-z][A-Za-z0-9_]*\.[A-Za-z][A-Za-z0-9_]*$", catalog) ||
        throw(InvalidQuery("not the name of a table, which is as in `ivoa.ObsCore`: " *
                           "$(repr(name))"))
    return lowercase(catalog) == lowercase(OBSCORE) ? OBSCORE : String(catalog)
end

catalogname(name) = throw(InvalidQuery("not the name of a table: $(repr(name))"))

# The columns to select: the usual ones of the observations, those asked for, or every one.
function selection(asked, esa::Esa, table)
    if asked === :usual
        table == OBSCORE || return "*"
        return join(USUAL[esa.mission], ", ")
    end
    asked === :all && return "*"
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :usual or :all"))
    return join(unique!(chosen), ", ")
end

function select(columns, table, extra, where)
    adql = "SELECT $(isempty(extra) ? columns : "$extra, $columns") FROM $table"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return adql
end

# The columns that a table marks as the position of a row, however it names them.
function positioncolumns(esa::Esa, table)
    found = ask(esa, "SELECT column_name, ucd FROM TAP_SCHEMA.columns WHERE " *
        "LOWER(table_name) = $(VO.literal(lowercase(table))) AND " *
        "(ucd = 'pos.eq.ra;meta.main' OR ucd = 'pos.eq.dec;meta.main')")
    ra = [c for (c, u) in zip(found.column_name, found.ucd) if u == "pos.eq.ra;meta.main"]
    dec = [c for (c, u) in zip(found.column_name, found.ucd) if u == "pos.eq.dec;meta.main"]
    length(ra) == 1 && length(dec) == 1 || throw(InvalidQuery(
        "the archive has no table $(repr(table)) with a position to search by; " *
        "use filters, or write the query in ADQL"))
    return VO.columnname(only(ra)), VO.columnname(only(dec))
end

# What the search of an area adds to a query: the distance to select, and the conditions. The
# rows of the observations are those whose footprint meets the area; those of another table
# are those whose position is in it.
function place(esa::Esa, table, area)
    centre = "$(rad2deg(area.center.ra)), $(rad2deg(area.center.dec))"
    if table == OBSCORE
        ra, dec = "s_ra", "s_dec"
        where = "1 = INTERSECTS($(VO.shape(area)), s_region)"
    else
        ra, dec = positioncolumns(esa, table)
        where = VO.within(area; ra, dec)
    end
    distance = "DISTANCE(POINT('ICRS', $ra, $dec), POINT('ICRS', $centre)) AS dist"
    return distance, [where]
end

# Queries

"""
    query(esa::Esa, name; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a table around the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve): those within 10 arcseconds of it. For another radius,
give one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(esa::Esa, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(esa, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(esa::Esa, target; radius, catalog, columns, filters, maxrec) -> AstroQuery.Result
    query(esa::Esa, target; width, height, catalog, kw...)

The rows of a table in a circle or a rectangle around `target`, which is an object name or
coordinates, the nearest first. A name is resolved with
[`resolve`](@ref AstroQuery.resolve). The column `dist` is the distance in degrees of the
position of each row from the middle of the place.

- `catalog`: the table, as [`catalogs`](@ref AstroQuery.catalogs) names it. It is
  `"ivoa.ObsCore"` unless another is chosen: the observations, of which the rows are those
  whose footprint meets the place. In another table, such as `"q1.mer_catalogue"` of Euclid
  or `"hsc.hubble_sc"` of Hubble, the rows are those whose position is in the place, where
  the position is that which the archive marks as such in the columns of the table.
- `columns`: the columns to select, a name or a list of names, `:usual`, the default, or
  `:all`. [`columns`](@ref AstroQuery.columns) lists them. The usual ones of the observations
  of Hubble are `obs_id`, `target_name`, `s_ra`, `s_dec`, `instrument_name`,
  `dataproduct_type`, `calib_level`, `em_min` and `em_max` (in metres), `t_exptime` (in
  seconds), `obs_release_date` and `access_url`; those of Euclid are `file_name`,
  `obs_collection`, `s_ra`, `s_dec`, `instrument_name`, `filter`, `dataproduct_type`,
  `calib_level` and `access_url`. Of another table the usual ones are all of them.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(600)`, e.g., `["instrument_name" => "ACS/WFC", "calib_level" => 3]`.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

A query of a place can take a while. A column or value that the archive cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(esa::Esa, area::Union{Cone,Box}; catalog = OBSCORE,
                                columns = :usual, filters = nothing, maxrec = nothing)
    table = catalogname(catalog)
    distance, where = place(esa, table, area)
    adql = select(selection(columns, esa, table), table, distance,
                  [where; VO.conditions(filters)]) * " ORDER BY dist"
    return ask(esa, adql; maxrec)
end

"""
    query(esa::Esa; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a table wherever they are in the sky: all of them, or those that meet the
`filters`. Any table can be asked, not only those that a place is searched in. The archives
hold millions of rows, so a query needs `filters`, or a `maxrec` that is not large.

```julia
query(Esa("hubble"); filters = ["instrument_name" => "WFC3/UVIS", "calib_level" => 3],
      columns = ["obs_id", "target_name"], maxrec = 10)
```
"""
function AstroQuery.query(esa::Esa; catalog = OBSCORE, columns = :usual, filters = nothing,
                          maxrec = nothing)
    table = catalogname(catalog)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing && throw(InvalidQuery(
        "the archive is too large to give all of it; add filters or maxrec"))
    return ask(esa, select(selection(columns, esa, table), table, "", where); maxrec)
end

# Tables and their columns

# The descriptions of Euclid hold links, which are of no use in a table.
untagged(title::AbstractString) =
    String(strip(replace(replace(title, r"<[^>]*>" => " "), r"\s+" => " ")))
untagged(title) = title

"""
    catalogs(esa::Esa; words, schema) -> AstroQuery.Result

The tables of the archive, with the columns `catalog`, `schema` and `title`. With `words`,
those whose name or title holds all of them, whatever their case. With `schema`, those of one
schema, such as `"ehst"` or `"hsc"` of Hubble, or `"q1"` and `"dr1"` of Euclid.

```julia
catalogs(Esa("euclid"); words = "photo z")
catalogs(Esa("hubble"); schema = "hsc")
```
"""
function AstroQuery.catalogs(esa::Esa; words = nothing, schema = nothing)
    where = ["schema_name NOT IN ('tap_schema', 'tap_config', 'public')"]
    for word in wordlist(words)
        like = VO.literal("%" * word * "%")
        push!(where, "(LOWER(table_name) LIKE $like OR LOWER(description) LIKE $like)")
    end
    schema === nothing || push!(where, "schema_name = $(VO.literal(checkschema(schema)))")
    adql = "SELECT table_name AS \"catalog\", schema_name AS \"schema\", " *
           "description AS \"title\" FROM TAP_SCHEMA.tables WHERE " * join(where, " AND ") *
           " ORDER BY schema_name, table_name"
    found = ask(esa, adql)
    titles = AbstractVector[found[1], found[2], untagged.(found[3])]
    table = VOTable.Table(VOTable.fields(found), titles; name = "catalogs")
    return Result(table; truncated = istruncated(found),
                  messages = AstroQuery.messages(found), resources = VOTable.resources(found))
end

function checkschema(schema)
    text = strip(String(schema))
    occursin(r"^[A-Za-z][A-Za-z0-9_]*$", text) ||
        throw(InvalidQuery("not the name of a schema: $(repr(schema))"))
    return lowercase(text)
end

wordlist(::Nothing) = String[]
wordlist(word::Union{AbstractString,Symbol}) = wordlist(split(String(word)))

function wordlist(words::AbstractVector)
    list = [lowercase(strip(String(w))) for w in words]
    filter!(!isempty, list)
    all(w -> occursin(r"^[a-z0-9._-]+$", w), list) ||
        throw(InvalidQuery("words are made of letters, digits and . _ - only: $(repr(words))"))
    return list
end

"""
    columns(esa::Esa, catalog = "ivoa.ObsCore") -> AstroQuery.Result

The columns of a table of the archive, with their `column`, `unit`, `ucd`, `datatype` and
`description`.
"""
function AstroQuery.columns(esa::Esa, catalog = OBSCORE)
    table = catalogname(catalog)
    found = ask(esa, "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
        "datatype AS \"datatype\", description AS \"description\" FROM TAP_SCHEMA.columns " *
        "WHERE LOWER(table_name) = $(VO.literal(lowercase(table))) ORDER BY column_index")
    isempty(found.column) && throw(InvalidQuery(
        "the archive has no table $(repr(table)); `catalogs` lists them"))
    return found
end

# Files

checkaddress(url) = occursin(r"^https?://"i, url) ? String(url) :
    throw(InvalidQuery("not the address of a file of the archive: $(repr(String(url)))"))

# A name for a file. It is the word of the server, so it must not lead out of the folder,
# nor be one that a file cannot have.
function checkname(name)
    bad(c) = c in ('/', '\\', ':', '*', '?', '"', '<', '>', '|') || iscntrl(c)
    (isempty(name) || name in (".", "..") || any(bad, name)) && throw(InvalidQuery(
        "not a name for a file: $(repr(String(name))); download it to a path of your own"))
    return String(name)
end

# The file that an address gets, if it names it, as the addresses of Euclid do. Those of Hubble
# give an archive of the observation that is named by the server, so they have no name here.
function savedname(url)
    name = get(URIs.queryparams(URIs.URI(url)), "file_name", "")
    isempty(name) && throw(InvalidQuery(
        "the address does not name its file: $(repr(String(url))); download it to a path of your own"))
    return checkname(name)
end

"""
    download(esa::Esa, url, path; kw...) -> path

Download a file of the archive, such as an `access_url` of a query of the observations, into
`path`. The data of Hubble come in a zip archive for each observation, so a `path` that ends
in `.zip` is a good one for them, and those of Euclid are FITS files.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, and a download that stopped is taken up again, so calling this again finishes
what is missing. Mind the size: a mosaic of Euclid is hundreds of megabytes.
"""
Base.download(esa::Esa, url::AbstractString, path::AbstractString; kw...) =
    download(Request("GET", checkaddress(url)), path; kw...)

"""
    download(esa::Esa, data, folder; kw...) -> paths

Download several files of Euclid into `folder`, each under its own name: `data` is a vector
of addresses, or a result of a query that has the column `access_url`, of which everything is
got. What is listed twice is got once, and two of one name are refused. The addresses of
Hubble do not name their files, and are downloaded one by one into paths of your own.
"""
function Base.download(esa::Esa, urls::AbstractVector{<:AbstractString},
                       folder::AbstractString; kw...)
    addresses = unique(map(checkaddress, urls))
    saved = map(savedname, addresses)
    allunique(saved) || throw(InvalidQuery(
        "several have one name; download them to paths of their own"))
    return String[download(esa, url, joinpath(folder, name); kw...)
                  for (url, name) in zip(addresses, saved)]
end

function Base.download(esa::Esa, data::Result, folder::AbstractString; kw...)
    :access_url in propertynames(data) ||
        throw(InvalidQuery("the table has no column access_url"))
    return download(esa, String[url for url in data.access_url if !ismissing(url)], folder;
                    kw...)
end

end # module
