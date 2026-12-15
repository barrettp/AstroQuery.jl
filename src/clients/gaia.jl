# Queries of the Gaia archive at ESA: the source catalogue of the mission and its other tables,
# and the data of single sources, such as light curves and spectra. The client is written with
# the public names of AstroQuery only, so that it could be a package of its own.
#
# The tables are asked through TAP, the data of sources are listed by a DataLink service beside
# it, and each is a file of the data service that the list names.
module GaiaClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, EmptyResponse, InvalidQuery,
    Mirrors, Request, Result, VO, VOTable, catalogs, columns, currenttimeout, perform,
    preferred, products, query, region, servers, submit, trymirrors, withconfig
using URIs: URIs
using UnitfulAngles: arcminute

export Gaia

const MIRRORS = Tuple(row.url for row in servers("gaia"; kind = "tap"))
const DATALINK = Tuple(row.url for row in servers("gaia"; kind = "datalink"))

# The data release that is asked, unless another is named.
const RELEASE = 4

# How far around an object is searched.
const RADIUS = 1arcminute

# The most rows of a query that is waited for. More are asked for as a job.
const SYNCLIMIT = 50_000

# The most sources that the DataLink service takes at once from those who have not logged in.
const SOURCES = 50

# The data services can take minutes to answer, above all just after a release.
const TIMEOUT = 600.0

"""
    Gaia(; release, mirrors, datalink)

The Gaia archive of ESA. A query answers with sources of a data `release`, the fourth by
default, or with rows of another of its tables; [`products`](@ref) lists the light curves,
spectra and other data of sources, and `download` gets them:

```julia
using AstroQuery, Unitful

gaia = Gaia()
found = query(gaia, "M 67"; radius = 0.1u"°")      # nearest first
data = products(gaia, found.source_id[1:3])
download(gaia, data, "data")
```

The `mirrors` are the addresses of the TAP service of the archive, and `datalink` those of its
DataLink service, by default the ones that `servers("gaia")` lists. Set the preferences `gaia`
and `gaiadatalink` of AstroQuery to use others.

Only public data can be had, as there is no login.
"""
struct Gaia <: AbstractService
    release::Int
    mirrors::Mirrors
    datalink::Mirrors

    function Gaia(release::Integer, mirrors, datalink)
        release > 0 || throw(ArgumentError("a data release is a positive number"))
        return new(release, Mirrors(mirrors), Mirrors(datalink))
    end
end

Gaia(; release = RELEASE, mirrors = preferred("gaia", MIRRORS),
     datalink = preferred("gaiadatalink", DATALINK)) = Gaia(release, mirrors, datalink)

Base.show(io::IO, gaia::Gaia) =
    print(io, "Gaia(release = ", gaia.release, ", ", repr(first(gaia.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "gaia")

"""
    AstroQuery.VO.TAPService(gaia::Gaia)

The TAP service of the Gaia archive, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Gaia()), "SELECT TOP 10 source_id, ra, dec FROM gaiadr4.gaia_source")
```
"""
VO.TAPService(gaia::Gaia) = tap(first(gaia.mirrors))

"""
    submit(gaia::Gaia, adql; maxrec, upload, run) -> AstroQuery.VO.Job

Run an ADQL query of the Gaia archive as a job, which may give more rows and take longer than
a query that is waited for, see [`submit`](@ref AstroQuery.submit).
"""
AstroQuery.submit(gaia::Gaia, adql::AbstractString; kw...) =
    trymirrors(mirror -> submit(tap(mirror), adql; kw...), gaia.mirrors)

# Remove a job whose result has been read, or could not be. That it stays is no failure.
function discard(job)
    try
        delete!(job)
    catch err
        err isa InterruptException && rethrow()
        @debug "the job could not be removed" job exception = err
    end
end

# Wait for a query, or run it as a job if more rows are wanted than one that is waited for
# can give.
function ask(gaia::Gaia, adql; maxrec = nothing)
    maxrec isa Integer && maxrec > SYNCLIMIT ||
        return trymirrors(mirror -> query(tap(mirror), adql; maxrec), gaia.mirrors)
    job = submit(gaia, adql; maxrec)
    try
        return fetch(job)
    finally
        discard(job)
    end
end

# The parts of a query

# The full name of a table. One without a schema is of the data release.
function tablename(gaia::Gaia, name::Union{AbstractString,Symbol})
    table = lowercase(strip(String(name)))
    occursin(r"^([a-z][a-z0-9_]*\.)?[a-z][a-z0-9_]*$", table) ||
        throw(InvalidQuery("not the name of a table: $(repr(name))"))
    return occursin('.', table) ? String(table) : "gaiadr$(gaia.release).$table"
end

tablename(gaia::Gaia, name) = throw(InvalidQuery("not the name of a table: $(repr(name))"))

# The columns to select. Sources are always given their `source_id`, by which their data are
# found.
function selection(table, asked)
    asked === :all && return "*"
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :all"))
    endswith(table, ".gaia_source") && pushfirst!(chosen, "source_id")
    return join(unique!(chosen), ", ")
end

# Booleans are compared with words here.
literal(value::Bool) = value ? "'True'" : "'False'"
literal(value) = VO.literal(value)

conditions(filters) = VO.conditions(filters; literal)

function select(gaia::Gaia, catalog, asked, filters; maxrec)
    table = tablename(gaia, catalog)
    adql = "SELECT $(selection(table, asked)) FROM $table"
    where = conditions(filters)
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return ask(gaia, adql; maxrec)
end

# The conditions that a place is in a part of the sky. The archive finds a circle quickly, but
# a polygon only by going through all of its sources, which takes longer than it allows, so a
# box is also asked for as the circle around it.
areas(cone::Cone) = [VO.within(cone)]

function areas(box::Box)
    radius = atand(hypot(tand(box.width / 2), tand(box.height / 2)))
    return [VO.within(Cone(box.center, radius * (1 + 1e-9))); VO.within(box)]
end

# Queries

"""
    query(gaia::Gaia, name; catalog, columns, filters, maxrec) -> AstroQuery.Result

The sources within one arcminute of the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve), the nearest first. The keywords are those of a query
around a place.

The position is not moved to the epoch of the data release, so a star that moves fast may be
farther from it than the radius.
"""
function AstroQuery.queryobject(gaia::Gaia, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(gaia, region(object; radius = RADIUS); kw...)
end

"""
    query(gaia::Gaia, target; radius, catalog, columns, filters, maxrec) -> AstroQuery.Result
    query(gaia::Gaia, target; width, height, kw...)

The sources in a circle or a rectangle around `target`, which is an object name or
coordinates, the nearest first. The column `dist` is the distance of each from the middle, in
degrees.

- `catalog`: the table to search, `"gaia_source"` of the data release by default. A name
  without a schema is of the release; give another in full, as in `"gaiadr3.gaia_source"`.
  The table needs the columns `ra` and `dec`.
- `columns`: the columns to select, or `:all`, the default. A table of sources always has
  its `source_id`.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `<(1.4)`, e.g., `["phot_g_mean_mag" => <(15), "parallax" => (5, 10)]`.
- `maxrec`: the most rows that are asked for. The default is 50 000. More are asked for as a
  job, which is not cached. A result that was cut short is returned with a warning, and
  `istruncated` is then `true`.

A table, column or value that the archive cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery). Other queries, such as joins, can be written
in ADQL for [`AstroQuery.VO.TAPService`](@ref AstroQuery.VO.TAPService(::AstroQuery.Gaia)) or
[`submit`](@ref AstroQuery.submit(::AstroQuery.Gaia, ::AbstractString)).
"""
function AstroQuery.queryregion(gaia::Gaia, area::Union{Cone,Box}; catalog = "gaia_source",
                                columns = :all, filters = nothing, maxrec = nothing)
    table = tablename(gaia, catalog)
    centre = "$(rad2deg(area.center.ra)), $(rad2deg(area.center.dec))"
    distance = "DISTANCE(POINT('ICRS', ra, dec), POINT('ICRS', $centre)) AS dist"
    where = [areas(area); conditions(filters)]
    adql = "SELECT $distance, $(selection(table, columns)) FROM $table WHERE " *
           join(where, " AND ") * " ORDER BY dist"
    return ask(gaia, adql; maxrec)
end

"""
    query(gaia::Gaia; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a table wherever they are in the sky: those that meet the `filters`, or else any.
The `catalog`, `"gaia_source"` by default, need not have positions.

```julia
query(Gaia(); filters = "source_id" => 66714384142368256)
query(Gaia(); catalog = "vari_rrlyrae", maxrec = 10)
```
"""
function AstroQuery.query(gaia::Gaia; catalog = "gaia_source", columns = :all,
                          filters = nothing, maxrec = nothing)
    return select(gaia, catalog, columns, filters; maxrec)
end

# Tables and their columns

"""
    catalogs(gaia::Gaia; words) -> AstroQuery.Result

The tables of the archive, of all its data releases, with the columns `catalog` and `title`.
With `words`, those whose name or title holds all of them, whatever their case.

```julia
catalogs(Gaia(); words = "dr4 rrlyrae")
```
"""
function AstroQuery.catalogs(gaia::Gaia; words = nothing)
    wanted = words === nothing ? String[] : String.(split(lowercase(words)))
    where = ["table_name NOT LIKE 'tap%'"]
    for word in wanted
        pattern = VO.literal("%$word%")
        push!(where, "(LOWER(table_name) LIKE $pattern OR LOWER(description) LIKE $pattern)")
    end
    return ask(gaia, "SELECT table_name AS \"catalog\", description AS \"title\" " *
        "FROM TAP_SCHEMA.tables WHERE $(join(where, " AND ")) ORDER BY table_name")
end

"""
    columns(gaia::Gaia, catalog = "gaia_source") -> AstroQuery.Result

The columns of a table, with the columns `table`, `column`, `unit`, `ucd`, `datatype` and
`description`.
"""
function AstroQuery.columns(gaia::Gaia, catalog::Union{AbstractString,Symbol} = "gaia_source")
    table = tablename(gaia, catalog)
    listed = ask(gaia, "SELECT table_name AS \"table\", column_name AS \"column\", unit, ucd, " *
        "datatype, description FROM TAP_SCHEMA.columns WHERE table_name = $(VO.literal(table))")
    isempty(listed.column) && throw(InvalidQuery("Gaia has no table $(repr(table))"))
    return listed
end

# Data products

# What the archive calls a source: its data release and its number there.
designation(gaia::Gaia, id::Integer) = "Gaia DR$(gaia.release) $id"

function designation(gaia::Gaia, name::AbstractString)
    text = String(strip(name))
    occursin(r"^[0-9]+$", text) && return "Gaia DR$(gaia.release) $text"
    occursin(r"^Gaia (DR[0-9]+|EDR3|FPR) [0-9]+$", text) && return text
    throw(InvalidQuery("not a source of Gaia: $(repr(name))"))
end

designation(gaia::Gaia, other) = throw(InvalidQuery("not a source of Gaia: $(repr(other))"))

designations(gaia::Gaia, source::Union{Integer,AbstractString}) = [designation(gaia, source)]
designations(gaia::Gaia, sources::AbstractVector) =
    unique!(String[designation(gaia, s) for s in skipmissing(sources)])

# A designation says which release it is of, so it is taken where there is one.
function designations(gaia::Gaia, found::Result)
    :designation in propertynames(found) && return designations(gaia, found.designation)
    :source_id in propertynames(found) && return designations(gaia, found.source_id)
    throw(InvalidQuery("the table has no column source_id or designation"))
end

designations(gaia::Gaia, other) = [designation(gaia, other)]

# The kind of data that an address of the data service gets, if it says.
function retrievaltype(url)
    ismissing(url) && return missing
    found = match(r"[?&]RETRIEVAL_TYPE=([^&]+)", url)
    return found === nothing ? missing : String(found[1])
end

# The DataLink service's answer for some sources. It takes them in one value, with commas.
function links(gaia::Gaia, sources)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> VO.links(mirror, join(sources, ",")), gaia.datalink)
    end
end

"""
    products(gaia::Gaia, sources) -> AstroQuery.Result

The data of sources: a result of a query, a `source_id` or designation, or a vector of them.
A number is a source of the data release of `gaia`.

The columns are `ID`, the designation of the source, `type`, the kind of data, such as
`"EPOCH_PHOTOMETRY"`, `"XP_SAMPLED"` or `"RVS"`, `access_url`, `description` and
`content_type`. A source without data is left out. The archive takes 50 sources at once, so
more are asked for in turn, and it can be slow.

```julia
data = products(gaia, found.source_id[1:10])
curves = data.access_url[data.type .== "EPOCH_PHOTOMETRY"]
```
"""
function AstroQuery.products(gaia::Gaia, sources)
    ids = designations(gaia, sources)
    isempty(ids) && throw(InvalidQuery("there are no sources to list the data of"))
    tables = [links(gaia, part) for part in Iterators.partition(ids, SOURCES)]

    copied = [:ID, :access_url, :description, :content_type]
    values = Dict(name => Union{Missing,String}[] for name in [copied; :type])
    for table in tables
        # A row without an address says why, of which there has been a warning.
        kept = findall(!ismissing, table.access_url)
        for name in copied
            append!(values[name], table[name][kept])
        end
        append!(values[:type], map(retrievaltype, table.access_url[kept]))
    end

    names = [:ID, :type, :access_url, :description, :content_type]
    fields = [VOTable.Field(; name = String(name), datatype = "char", arraysize = "*")
              for name in names]
    return Result(VOTable.Table(fields, AbstractVector[values[name] for name in names];
                                name = "products"))
end

# Files

checkaddress(uri) = occursin(r"^https?://"i, uri) ? String(uri) :
    throw(InvalidQuery("not the address of data of Gaia: $(repr(String(uri)))"))

const EXTENSIONS = Dict("votable" => "xml", "votable_plain" => "xml", "fits" => "fits",
                        "csv" => "csv", "ecsv" => "ecsv")

# The same data in another format.
reformat(url, ::Nothing) = url

function reformat(url, format)
    haskey(EXTENSIONS, format) || throw(InvalidQuery(
        "not a format of Gaia data: $(repr(format)); use votable, votable_plain, fits, csv or ecsv"))
    others = replace(url, r"([?&])FORMAT=[^&]*&?" => s"\1")
    return rstrip(others, ['&', '?']) * (occursin('?', others) ? "&" : "?") * "FORMAT=" * format
end

# The name under which data are saved: the kind of data, the data release, the source and the
# extension of the format. It comes from the word of the server, so it is checked.
function savedname(url, format)
    given = URIs.queryparams(URIs.URI(url))
    source = replace(get(given, "ID", ""), r"^Gaia " => "", " " => "-")
    kind = get(given, "RETRIEVAL_TYPE", "")
    name = if isempty(source) || isempty(kind)
        URIs.unescapeuri(last(split(first(split(url, '?')), '/'; keepempty = false)))
    else
        extension = EXTENSIONS[something(format, get(given, "FORMAT", "votable"))]
        "$kind-$source.$extension"
    end
    occursin(r"^[A-Za-z0-9_][A-Za-z0-9._-]*$", name) || throw(InvalidQuery(
        "not a name for a file: $(repr(String(name))); download it to a path of your own"))
    return String(name)
end

"""
    download(gaia::Gaia, url, path; format, kw...) -> path

Download data of a source, such as an `access_url` of [`products`](@ref), into the file
`path`. The `format` is `"votable"`, which the archive gives by default, `"votable_plain"`,
`"fits"`, `"csv"` or `"ecsv"`. A VOTable can be read with
[`AstroQuery.VOTable.read`](@ref).

The other keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept. An answer without any data, which the archive gives for a source that has none
of the kind, throws [`EmptyResponse`](@ref AstroQuery.EmptyResponse).
"""
function Base.download(gaia::Gaia, url::AbstractString, path::AbstractString;
                       format = nothing, kw...)
    address = reformat(checkaddress(url), format)
    request = Request("GET", address; timeout = max(currenttimeout(), TIMEOUT))
    download(request, path; kw...)
    if filesize(path) == 0
        rm(path)
        throw(EmptyResponse("the Gaia archive sent no data for $address"))
    end
    return String(path)
end

"""
    download(gaia::Gaia, data, folder; format, kw...) -> paths

Download several into `folder`: `data` is a vector of addresses, or a result of
[`products`](@ref), of which everything is got. Each file is named by the kind of data, the
data release and the source, as in `"RVS-DR3-215483083382633728.xml"`.
"""
function Base.download(gaia::Gaia, urls::AbstractVector{<:AbstractString},
                       folder::AbstractString; format = nothing, kw...)
    addresses = unique(map(checkaddress, urls))
    foreach(url -> reformat(url, format), addresses)     # an unknown format is refused first
    names = [savedname(url, format) for url in addresses]
    allunique(names) || throw(InvalidQuery(
        "several have one name; download them to folders or paths of their own"))
    return String[download(gaia, url, joinpath(folder, name); format, kw...)
                  for (url, name) in zip(addresses, names)]
end

function Base.download(gaia::Gaia, data::Result, folder::AbstractString; kw...)
    :access_url in propertynames(data) ||
        throw(InvalidQuery("the table is not one of products"))
    return download(gaia, String[url for url in data.access_url if !ismissing(url)], folder;
                    kw...)
end

end
