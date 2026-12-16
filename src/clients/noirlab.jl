# Queries of the Astro Data Archive of NOIRLab: the files of the telescopes that NOIRLab and
# its partners run, such as the images of DECam. The client is written with the public names
# of AstroQuery only, so that it could be a package of its own.
#
# The archive has an interface of its own. `sia/voimg` finds the files that cover a place,
# and `adv_search/find` those whose fields hold given values, but knows a file only by the
# position of its middle. Both answer, in JSON, with a list: what was asked and what the
# columns are first, and then a row for each file. The VOTables of `sia/voimg` are not used,
# as one that finds nothing describes the service instead.
module NoirlabClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VOTable, columns, currenttimeout, perform, preferred,
    readjson, region, servers, trymirrors
using Dates: Date
using Printf: @sprintf
using Unitful: @u_str
using URIs: URIs

export Noirlab

const MIRRORS = Tuple(row.url for row in servers("noirlab"; kind = "api"))

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# The most rows of a query that names no number.
const MAXREC = 1000

# A search can take the better part of a minute.
const TIMEOUT = 300.0

# The columns of a search of a place, with their types and units.
const PLACED = (("md5sum", String, ""), ("archive_filename", String, ""),
    ("instrument", String, ""), ("telescope", String, ""), ("proc_type", String, ""),
    ("prod_type", String, ""), ("obs_type", String, ""), ("filter", String, ""),
    ("proposal", String, ""), ("ra_center", Float64, "deg"), ("dec_center", Float64, "deg"),
    ("exposure", Float64, "s"), ("file_caldat", String, ""), ("file_dateobs", String, ""),
    ("file_release_date", String, ""), ("file_updated", String, ""),
    ("filesize", Int64, "byte"), ("original_filename", String, ""), ("url", String, ""))

# What a search of a place can be restricted by.
const PLACEFILTERS = ("instrument", "telescope", "proc_type", "prod_type", "obs_type",
    "filter", "caldat")

# The fields of every file, which the archive searches fast, and those that are selected
# unless others are asked for.
const CORE = ("md5sum", "archive_filename", "instrument", "telescope", "site", "proc_type",
    "prod_type", "obs_type", "obs_mode", "ifilter", "proposal", "survey", "ra_center",
    "dec_center", "ra_min", "ra_max", "dec_min", "dec_max", "exposure", "seeing", "depth",
    "caldat", "dateobs_center", "dateobs_min", "dateobs_max", "release_date", "updated",
    "filesize", "original_filename", "url")
const USUAL = ("md5sum", "archive_filename", "instrument", "proc_type", "prod_type",
    "obs_type", "ifilter", "proposal", "ra_center", "dec_center", "exposure", "caldat",
    "release_date", "filesize", "url")

const UNITS = Dict("ra_center" => "deg", "dec_center" => "deg", "exposure" => "s",
    "filesize" => "byte")

"""
    Noirlab(; mirrors, timeout)

The [Astro Data Archive](https://astroarchive.noirlab.edu) of NOIRLab, with the files of the
telescopes that NOIRLab and its partners run, such as the images of DECam and Mosaic.
`query` finds the files that cover a place or whose fields hold given values,
[`columns`](@ref AstroQuery.columns) lists the fields, and `download` gets the files:

```julia
using AstroQuery, Unitful

noirlab = Noirlab()
found = query(noirlab, "M 83"; filters = "instrument" => "decam", maxrec = 10)
query(noirlab; filters = ["instrument" => "decam", "caldat" => ("2020-01-01", "2020-01-31")])
download(noirlab, found.url[1], "m83.fits.fz")
```

The `mirrors` are the addresses of the archive, by default the ones that `servers("noirlab")`
lists. Set the preference `noirlab` of AstroQuery to use others. The `timeout` is the seconds
that an answer is waited for, five minutes unless AstroQuery is set to wait for longer. Only
public files can be had, as there is no login.
"""
struct Noirlab <: AbstractService
    mirrors::Mirrors
    timeout::Union{Nothing,Float64}
end

Noirlab(; mirrors = preferred("noirlab", MIRRORS), timeout = nothing) =
    Noirlab(Mirrors(mirrors), timeout)

Base.show(io::IO, noirlab::Noirlab) =
    print(io, "Noirlab(", repr(first(noirlab.mirrors)), ")")

patience(noirlab::Noirlab) = something(noirlab.timeout, max(currenttimeout(), TIMEOUT))

# Writing a request

json(text::AbstractString) = string('"', replace(text, r"[\"\\\x00-\x1f]" => escaped), '"')

function json(number::Real)
    isfinite(number) || throw(InvalidQuery("not a finite number: $number"))
    return string(number isa Integer ? number : Float64(number))
end

json(date::Date) = json(string(date))
json(list::Union{AbstractVector,Tuple}) = string('[', join(map(json, list), ','), ']')

function escaped(found)
    character = only(found)
    character in ('"', '\\') && return string('\\', character)
    return "\\u" * string(UInt16(character); base = 16, pad = 4)
end

# Reading an answer

# The list that a text of JSON holds, or nothing if it holds none.
function listed(text)
    value = try
        readjson(text)
    catch err
        err isa ArgumentError || rethrow()
        return nothing
    end
    return value isa Union{Vector,Dict} ? value : nothing
end

# A search is answered with what was asked, with the types of the columns, and the rows.
searched(value) = value isa Vector && !isempty(value) && first(value) isa Dict &&
    get(first(value), "HEADER", nothing) isa Dict

listing(value) = value isa Vector && all(e -> e isa Dict && haskey(e, "Field"), value)

# What the archive says is wrong, in one line.
function reason(value)
    value isa Dict || return ""
    said = get(value, "errorMessage", get(value, "detail", ""))
    return String(first(split(string(said), '\n')))
end

# The answer to a request, if it is of the shape that `wanted` accepts.
function ask(request, wanted)
    response = perform(request; check = false, cacheif = r ->
                       r.status == 200 && wanted(listed(String(copy(r.body)))))
    value = listed(String(copy(response.body)))
    failed(why) = throw(RemoteServiceError(string(request.url), response.status, why))
    said = reason(value)
    if response.status >= 500
        failed(isempty(said) ? "the archive answered with a status of $(response.status)" : said)
    end
    response.status == 400 && !isempty(said) &&
        throw(InvalidQuery("the archive rejected the query: $said"))
    response.status == 200 && wanted(value) ||
        failed("the archive answered with something that cannot be read")
    return value
end

# The values of a column, as the type that they have.
typed(::Type{Float64}, value::Real) = Float64(value)
typed(::Type{Int64}, value::Real) = isinteger(value) ? Int64(value) : missing
typed(::Type{String}, value::AbstractString) = String(value)
typed(::Type{String}, value::Real) = string(value)
typed(::Type, value) = missing

datatype(::Type{Float64}) = "double"
datatype(::Type{Int64}) = "long"
datatype(::Type{String}) = "char"

field(name, T, unit) = VOTable.Field(; name, datatype = datatype(T),
    arraysize = T === String ? "*" : "", unit)

# The table of the rows, with the columns given as (name, type, unit).
function tabulate(wanted, rows, name; maxrec)
    truncated = length(rows) > maxrec
    truncated && @warn "NOIRLab has more files than were asked for" maxrec
    truncated && (rows = rows[1:maxrec])
    fields = VOTable.Field[field(column...) for column in wanted]
    values = AbstractVector[]
    for (column, T, _) in wanted
        cells = Union{T,Missing}[typed(T, get(row, column, missing)) for row in rows]
        push!(values, any(ismissing, cells) ? cells : convert(Vector{T}, cells))
    end
    return Result(VOTable.Table(fields, values; name); truncated)
end

function rowlimit(maxrec)
    maxrec === nothing && return MAXREC
    maxrec isa Integer && maxrec > 0 ||
        throw(InvalidQuery("maxrec is a positive number of rows, not $(repr(maxrec))"))
    return Int(maxrec)
end

# Filters

pairsof(::Nothing) = []
pairsof(pair::Pair) = [pair]
pairsof(filters::Union{AbstractVector,AbstractDict}) = collect(filters)
pairsof(filters) = throw(InvalidQuery("filters are pairs of a field and what it holds"))

function checkfield(name)
    text = strip(String(name))
    occursin(r"^[A-Za-z][A-Za-z0-9_:-]*$", text) ||
        throw(InvalidQuery("not the name of a field: $(repr(String(name)))"))
    return String(text)
end

# What a search of a place takes for a filter: a text.
placevalue(name, value::AbstractString) = String(value)
placevalue(name, value::Date) = string(value)
placevalue(name, value) = throw(InvalidQuery(
    "a search of a place takes one value for $name, not $(repr(value))"))

function restriction(filter::Pair)
    name = checkfield(first(filter))
    name in PLACEFILTERS || throw(InvalidQuery(
        "a search of a place is restricted by $(join(PLACEFILTERS, ", ", " or ")) only, " *
        "not $(repr(name))"))
    return name => placevalue(name, last(filter))
end

restriction(filter) = throw(InvalidQuery("a filter is a pair of a field and what it holds"))

# How a search of fields writes what a field holds: a value, a range of two values, or a
# part of a text.
condition(name, value::AbstractString) = json((name, value))
condition(name, value::Union{Real,Date}) = json((name, value, value))
condition(name, range::Tuple{Any,Any}) = json((name, range...))
condition(name, part::Base.Fix2{typeof(startswith)}) = json((name, part.x, "startswith"))
condition(name, part::Base.Fix2{typeof(endswith)}) = json((name, part.x, "endswith"))
condition(name, part::Base.Fix2{typeof(contains)}) = json((name, part.x, "contains"))
condition(name, value) = throw(InvalidQuery(
    "a field holds a value, a (from, to) range, or startswith, endswith or contains of a " *
    "text, not $(repr(value))"))

condition(filter::Pair) = condition(checkfield(first(filter)), last(filter))
condition(filter) = throw(InvalidQuery("a filter is a pair of a field and what it holds"))

# The fields to select: the usual ones, every one of every file, or those asked for.
function selection(asked)
    asked === :usual && return collect(USUAL)
    asked === :all && return collect(CORE)
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = unique!(String[checkfield(c) for c in wanted])
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :usual or :all"))
    return chosen
end

# Queries

"""
    query(noirlab::Noirlab, name; filters, maxrec) -> AstroQuery.Result

The files that cover the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve), within 10 arcseconds. For another size, give a
`radius` with the name.
"""
function AstroQuery.queryobject(noirlab::Noirlab, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(noirlab, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(noirlab::Noirlab, target; radius, filters, maxrec) -> AstroQuery.Result

The files that cover `target`, which is an object name or coordinates. A name is resolved
with [`resolve`](@ref AstroQuery.resolve).

The archive searches a square, not a circle: it gives the files that hold the middle, and
those whose middle is in the square of side twice the `radius`. A `width` and a `height`
that are equal give the side of the square themselves; a rectangle cannot be searched.

- `filters`: the values that a file has to have, of `instrument` (such as `"decam"`),
  `telescope` (`"ct4m"`), `proc_type` (`"raw"`, `"instcal"`, `"stacked"`, ...), `prod_type`
  (`"image"`, `"dqmask"`, `"wtmap"`, ...), `obs_type` (`"object"`, `"dark"`, ...), `filter`
  or `caldat`, the date of the night, e.g., `["instrument" => "decam", "prod_type" => "image"]`.
- `maxrec`: the most rows that are asked for, 1000 unless given. A result that was cut short
  is returned with a warning, and `istruncated` is then `true`.

The columns are those of a file: `md5sum`, its name in the archive `archive_filename`,
`instrument`, `telescope`, `proc_type`, `prod_type`, `obs_type`, `filter`, `proposal`, the
middle `ra_center` and `dec_center` (degrees), `exposure` (seconds), the dates, `filesize`
(bytes), `original_filename` and the address `url`. The rows are in no useful order. A search
often takes half a minute. The archive fails for a square across right ascension 0.
"""
function AstroQuery.queryregion(noirlab::Noirlab, cone::Cone; filters = nothing,
                                maxrec = nothing)
    return placed(noirlab, cone.center, 2 * cone.radius; filters, maxrec)
end

function AstroQuery.queryregion(noirlab::Noirlab, box::Box; filters = nothing,
                                maxrec = nothing)
    box.width == box.height || throw(InvalidQuery(
        "NOIRLab searches a square: give a radius, or a width and a height that are equal"))
    return placed(noirlab, box.center, box.width; filters, maxrec)
end

function placed(noirlab::Noirlab, center, side; filters, maxrec)
    limit = rowlimit(maxrec)
    restricted = [restriction(f) for f in pairsof(filters)]
    position = @sprintf("%.8f,%.8f", rad2deg(center.ra), rad2deg(center.dec))
    wish = ["POS" => position; "SIZE" => @sprintf("%.8f", side); "VERB" => "3";
            "format" => "json"; "limit" => string(limit + 1); restricted]
    value = trymirrors(noirlab.mirrors) do mirror
        ask(Request("GET", "$mirror/api/sia/voimg"; query = wish,
                    timeout = patience(noirlab)), searched)
    end
    return tabulate(PLACED, value[2:end], "files"; maxrec = limit)
end

"""
    query(noirlab::Noirlab; filters, columns, maxrec) -> AstroQuery.Result

The files whose fields hold what the `filters` say, wherever they are in the sky.

- `filters`: what fields have to hold: a value, a `(from, to)` range of numbers or dates, or
  `startswith`, `endswith` or `contains` of a text, e.g.,
  `["instrument" => "decam", "ifilter" => startswith("r DECam"), "exposure" => (100, 1000)]`.
  [`columns`](@ref AstroQuery.columns) lists the fields. To search or select a field of the
  headers of one instrument, such as `OBJECT`, the filters have to choose an `instrument`
  and a `proc_type` as well.
- `columns`: the fields to select, a name or a list of names, `:usual`, the default, or
  `:all`, those of every file.
- `maxrec`: the most rows that are asked for, 1000 unless given. A result that was cut short
  is returned with a warning, and `istruncated` is then `true`.

```julia
query(Noirlab(); filters = ["instrument" => "decam", "proc_type" => "instcal",
                            "OBJECT" => contains("M31")],
      columns = ["OBJECT", "AIRMASS", "url"], maxrec = 10)
```

A place is better searched with a `radius`, as a field such as `ra_center` is only that of
the middle of a file.
"""
function AstroQuery.query(noirlab::Noirlab; filters = nothing, columns = :usual,
                          maxrec = nothing)
    limit = rowlimit(maxrec)
    conditions = String[condition(f) for f in pairsof(filters)]
    isempty(conditions) && maxrec === nothing && throw(InvalidQuery(
        "the archive is too large to give all of it; add filters or maxrec"))
    chosen = selection(columns)
    body = string("{\"outfields\":", json(chosen), ",\"search\":[", join(conditions, ','), "]}")
    value = trymirrors(noirlab.mirrors) do mirror
        ask(Request("POST", "$mirror/api/adv_search/find/";
                    query = ["limit" => string(limit + 1), "rectype" => "file"], body,
                    headers = ["Content-Type" => "application/json"], repeatable = true,
                    timeout = patience(noirlab)), searched)
    end
    types = first(value)["HEADER"]
    wanted = [(name, columntype(get(types, name, "str")), get(UNITS, name, "")) for name in chosen]
    return tabulate(wanted, value[2:end], "files"; maxrec = limit)
end

# The type of a column, as the answer names it.
columntype(name) = occursin("float", name) ? Float64 : occursin("int", name) ? Int64 : String

"""
    columns(noirlab::Noirlab; instrument, proc_type) -> AstroQuery.Result

The fields of the files, with their `column`, `datatype` and `description`: those of every
file, which are searched fast, or with an `instrument` and a `proc_type` those of the headers
of its files, such as of `instrument = "decam", proc_type = "instcal"`.
"""
function AstroQuery.columns(noirlab::Noirlab; instrument = nothing, proc_type = nothing)
    path = if instrument === nothing && proc_type === nothing
        "core_file_fields/"
    elseif instrument === nothing || proc_type === nothing
        throw(InvalidQuery("the fields of headers need an instrument and a proc_type"))
    else
        "aux_file_fields/$(segment(instrument))/$(segment(proc_type))/"
    end
    value = trymirrors(noirlab.mirrors) do mirror
        ask(Request("GET", "$mirror/api/adv_search/$path"; timeout = patience(noirlab)),
            listing)
    end
    isempty(value) && throw(InvalidQuery("the archive knows no such fields"))
    wanted = (("column", String, ""), ("datatype", String, ""), ("description", String, ""))
    rows = [Dict("column" => get(e, "Field", missing), "datatype" => get(e, "Type", missing),
                 "description" => get(e, "Desc", missing)) for e in value]
    return tabulate(wanted, rows, "columns"; maxrec = length(rows))
end

# A part of the path of an address.
function segment(name)
    text = strip(String(name))
    occursin(r"^[A-Za-z0-9_(][A-Za-z0-9_ ()-]*$", text) && return URIs.escapeuri(text)
    throw(InvalidQuery("not an instrument or a proc_type: $(repr(String(name)))"))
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

"""
    download(noirlab::Noirlab, url, path; kw...) -> path

Download a file of the archive, such as a `url` of a query, into `path`.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, and a download that stopped is taken up again. Mind the size, which is the
column `filesize`: an image of DECam is hundreds of megabytes. A file that is not yet public
cannot be had.
"""
Base.download(noirlab::Noirlab, url::AbstractString, path::AbstractString; kw...) =
    download(Request("GET", checkaddress(url); timeout = patience(noirlab)), path; kw...)

"""
    download(noirlab::Noirlab, data, folder; kw...) -> paths

Download the files of a result of a query into `folder`, each under the name that it has in
the archive: `data` has the columns `url` and `archive_filename`. What is listed twice is got
once, and two files of one name are refused.
"""
function Base.download(noirlab::Noirlab, data::Result, folder::AbstractString; kw...)
    :url in propertynames(data) && :archive_filename in propertynames(data) ||
        throw(InvalidQuery("the table has no columns url and archive_filename"))
    files = unique([(url, name) for (url, name) in zip(data.url, data.archive_filename)
                    if !ismissing(url) && !ismissing(name)])
    saved = [checkname(String(last(split(name, '/')))) for (_, name) in files]
    allunique(saved) || throw(InvalidQuery(
        "several have one name; download them to paths of their own"))
    return String[download(noirlab, url, joinpath(folder, name); kw...)
                  for ((url, _), name) in zip(files, saved)]
end

end # module
