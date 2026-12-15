# Queries of the SDSS SkyServer: the photometric objects and the spectra of the Sloan Digital
# Sky Survey, and the files of its spectra. The client is written with the public names of
# AstroQuery only, so that it could be a package of its own.
#
# SkyServer is asked in SQL (the dialect of its database), by the web service of its search
# tools. It answers in CSV, which has no types, so the client reads each column as integers,
# as reals or as text, whichever it holds.
module SdssClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VO, VOTable, currenttimeout, perform, preferred,
    products, query, region, servers, trymirrors, withconfig
using DataAPI: DataAPI
using Unitful: @u_str
using URIs: URIs

export Sdss

const MIRRORS = Tuple(row.url for row in servers("sdss"; kind = "api"))

# The data release that is asked unless another is chosen.
const RELEASE = "dr19"

# The tables that a place can be searched in.
const PHOTO = "PhotoObj"
const SPECTRA = "SpecObj"

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# The most rows that a query asks for, unless `maxrec` says otherwise.
const ROWLIMIT = 100_000

# The most spectra that `products` asks for at once.
const MOST = 200

# A query can take a while.
const TIMEOUT = 300.0

# The columns that a query selects unless it asks for others.
const USUAL = Dict(
    PHOTO => ["objid", "ra", "dec", "type", "u", "g", "r", "i", "z", "run", "camcol", "field"],
    SPECTRA => ["specobjid", "plate", "mjd", "fiberid", "ra", "dec", "class", "subclass", "z",
                "zerr", "zwarning", "survey", "programname"])

"""
    Sdss(; release, mirrors)

The Sloan Digital Sky Survey, as its SkyServer gives it: the photometric objects of
`PhotoObj` and the spectra of `SpecObj`, in the data release `release`, `"dr19"` by default.
A query answers with rows of a table, [`products`](@ref) with the files of spectra, and
`download` gets them:

```julia
using AstroQuery, Unitful

sdss = Sdss()
found = query(sdss, "Mrk 421")
spectra = query(sdss, "M 101"; radius = 0.5u"°", catalog = "SpecObj")
data = products(sdss, spectra)
download(sdss, data.access_url[1], "spectrum.fits")
```

The `mirrors` are the addresses of the SkyServer, by default the ones that `servers("sdss")`
lists. Set the preference `sdss` of AstroQuery to use others.
"""
struct Sdss <: AbstractService
    mirrors::Mirrors
    release::String
end

function Sdss(; release = RELEASE, mirrors = preferred("sdss", MIRRORS))
    occursin(r"^dr[0-9]+$", String(release)) ||
        throw(InvalidQuery("not a data release of SDSS, as in \"dr19\": $(repr(release))"))
    return Sdss(Mirrors(mirrors), String(release))
end

Base.show(io::IO, sdss::Sdss) = print(io, "Sdss(", repr(sdss.release), ")")

# Reading the answer, which is CSV

# The rows of a CSV text, of which a field may be quoted, with `""` for a quote, and then
# hold commas and new lines.
function csvrows(text::AbstractString)
    rows = Vector{String}[]
    row, field = String[], IOBuffer()
    quoted, started = false, false
    chars = collect(text)
    i = 1
    endrow() = (push!(row, String(take!(field))); push!(rows, row))
    while i <= length(chars)
        c = chars[i]
        if quoted
            if c != '"'
                write(field, c)
            elseif i < length(chars) && chars[i+1] == '"'
                write(field, '"')
                i += 1
            else
                quoted = false
            end
        elseif c == '"'
            quoted = started = true
        elseif c == ','
            push!(row, String(take!(field)))
            started = true
        elseif c == '\n' || c == '\r'
            c == '\r' && i < length(chars) && chars[i+1] == '\n' && (i += 1)
            if started || !isempty(row)
                endrow()
            end
            row, started = String[], false
        else
            write(field, c)
            started = true
        end
        i += 1
    end
    (started || !isempty(row)) && endrow()
    return rows
end

const REAL = r"^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?$"

# A column of text as integers, reals or text, whichever it holds. An empty cell is missing.
# A whole number that is too large for an integer keeps its digits, as text.
function typed(cells::Vector{String})
    present = filter(!isempty, cells)
    type, datatype = if all(c -> tryparse(Int64, c) !== nothing, present)
        Int64, "long"
    elseif all(c -> occursin(REAL, c), present) &&
           !any(c -> occursin(r"^[+-]?[0-9]{19,}$", c), present)
        Float64, "double"
    else
        String, "char"
    end
    values = Union{Missing,type}[isempty(c) ? missing : type === String ? c : parse(type, c)
                                 for c in cells]
    return values, datatype
end

# The table that CSV text holds, below the line that names it.
function readcsv(text::AbstractString; name = "result")
    lines = csvrows(replace(text, r"\A\s*#[^\n]*\n" => ""))
    isempty(lines) && return nothing
    names, rows = lines[1], lines[2:end]
    all(r -> length(r) == length(names), rows) || return nothing
    columns = [typed(String[row[j] for row in rows]) for j in eachindex(names)]
    fields = [VOTable.Field(; name = names[j], datatype = columns[j][2],
                            arraysize = columns[j][2] == "char" ? "*" : "")
              for j in eachindex(names)]
    return VOTable.Table(fields, AbstractVector[first(c) for c in columns]; name)
end

# Sending it and reading the answer

# The message of an error that the service sent as JSON.
function errormessage(text)
    said = match(r"\"ErrorMessage\"\s*:\s*\"((?:[^\"\\]|\\.)*)\"", text)
    said === nothing && return nothing
    # The database may say more than one thing, of which the first is the cause.
    cause = first(split(String(said[1]), r"\\r\\n|\\n"))
    return replace(cause, "\\\"" => "\"", "\\\\" => "\\")
end

# The text of the answer, if it is a table, and the error that it reports if it is not.
function judge(request::Request, response)
    text = String(copy(response.body))
    message = errormessage(text)
    message !== nothing && response.status >= 400 && throw(InvalidQuery(strip(message)))
    response.status >= 400 && throw(RemoteServiceError(string(request.url), response.status,
        "SkyServer answered with a status of $(response.status)"))
    # A query that is not a select comes back as a table of one column that holds the reason.
    said = match(r"\A\s*#[^\n]*\n\s*error_message\s*\n(.*)"s, text)
    said === nothing || throw(InvalidQuery(strip(String(said[1]))))
    startswith(lstrip(text), "<") && throw(RemoteServiceError(string(request.url),
        response.status, "SkyServer answered with a web page in place of a table"))
    return text
end

# Only an answer that is a table is worth keeping.
iscsv(response) = response.status == 200 && startswith(lstrip(String(copy(response.body[1:min(end, 20)]))), "#")

function ask(sdss::Sdss, sql; maxrec = nothing)
    limit = maxrec === nothing ? nothing : maxrows(maxrec)
    table = begin
        trymirrors(sdss.mirrors) do mirror
            url = rstrip(mirror, '/') * "/$(sdss.release)/SkyServerWS/SearchTools/SqlSearch"
            request = Request("GET", url; query = ["cmd" => sql, "format" => "csv"],
                              cache = "sdss", repeatable = true,
                              timeout = max(currenttimeout(), TIMEOUT))
            response = perform(request; check = false, cacheif = iscsv)
            table = readcsv(judge(request, response))
            table === nothing && throw(RemoteServiceError(string(request.url), response.status,
                "SkyServer answered with a table that cannot be read"))
            table
        end
    end
    truncated = limit !== nothing && DataAPI.nrow(table) >= limit
    truncated && @warn "SDSS may have more rows than were asked for" maxrec = limit
    return Result(table; truncated)
end

function maxrows(maxrec)
    maxrec isa Integer && maxrec >= 1 ||
        throw(InvalidQuery("maxrec is a number of rows, not $(repr(maxrec))"))
    return Int(maxrec)
end

# The parts of a query

# The name goes into the query as it is, so it is checked.
function tablename(name::Union{AbstractString,Symbol})
    table = strip(String(name))
    occursin(r"^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)?$", table) ||
        throw(InvalidQuery("not the name of a table of SDSS: $(repr(name))"))
    for known in (PHOTO, SPECTRA)
        lowercase(table) == lowercase(known) && return known
    end
    return String(table)
end

tablename(name) = throw(InvalidQuery("not the name of a table of SDSS: $(repr(name))"))

# The columns to select: the usual ones of the table, those asked for, or every one.
function selection(asked, table, everything)
    asked === :usual && return join(get(USUAL, table, [everything]), ", ")
    asked === :all && return everything
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :usual or :all"))
    return join(unique!(chosen), ", ")
end

function select(columns, from, where, order, limit)
    top = limit === nothing ? "" : "TOP $(maxrows(limit)) "
    sql = "SELECT $top$columns FROM $from"
    isempty(where) || (sql *= " WHERE " * join(where, " AND "))
    return sql * order
end

# How a table is searched by place: with the functions of the database that find the
# objects near a position, which use its index of the sky, and with its columns.
abstract type Search end
struct Photometry <: Search end
struct Spectroscopy <: Search end

search(table) = table == PHOTO ? Photometry() : table == SPECTRA ? Spectroscopy() :
    throw(InvalidQuery("SDSS searches a place in $PHOTO and $SPECTRA, not in $(repr(table)); " *
                       "use filters, or write the query in SQL"))

key(::Photometry) = "objID"
key(::Spectroscopy) = "specObjID"
nearby(::Photometry) = "dbo.fGetNearbyObjEq"
nearby(::Spectroscopy) = "dbo.fGetNearbySpecObjEq"

# The degrees of the area as the database wants them, the radius in arcminutes.
centre(area) = (rad2deg(area.center.ra), rad2deg(area.center.dec))

# The distance in degrees from the middle of the area.
function distance(area)
    ra, dec = centre(area)
    return "dbo.fDistanceArcMinEq($ra, $dec, t.ra, t.dec) / 60.0"
end

# The table, and what an area adds to a query: the distance to select, and conditions.
function place(kind::Search, table, cone::Cone)
    ra, dec = centre(cone)
    near = "(SELECT $(key(kind)) AS nearid, distance FROM $(nearby(kind))($ra, $dec, " *
           "$(cone.radius * 60))) AS n"
    return "$table AS t JOIN $near ON n.nearid = t.$(key(kind))", "n.distance / 60.0", String[]
end

# The sides of a box in right ascension and declination, as SkyServer gives its rectangles.
function sides(box::Box)
    ra, dec = centre(box)
    south, north = dec - box.height / 2, dec + box.height / 2
    -90 < south && north < 90 || throw(InvalidQuery("a box cannot hold a pole of the sky"))
    half = box.width / 2 / cosd(dec)
    west, east = ra - half, ra + half
    0 <= west && east <= 360 || throw(InvalidQuery(
        "SDSS searches no box across 0° of right ascension; ask for two"))
    return west, south, east, north
end

function place(kind::Photometry, table, box::Box)
    west, south, east, north = sides(box)
    rect = "(SELECT objID AS nearid FROM dbo.fGetObjFromRectEq($west, $south, $east, $north)) AS n"
    return "$table AS t JOIN $rect ON n.nearid = t.objID", distance(box), String[]
end

function place(kind::Spectroscopy, table, box::Box)
    west, south, east, north = sides(box)
    where = ["t.ra BETWEEN $west AND $east", "t.dec BETWEEN $south AND $north"]
    return "$table AS t", distance(box), where
end

# Queries

"""
    query(sdss::Sdss, name; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a table around the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve): those within 10 arcseconds. For another radius, give
one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(sdss::Sdss, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(sdss, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(sdss::Sdss, target; radius, catalog, columns, filters, maxrec) -> AstroQuery.Result
    query(sdss::Sdss, target; width, height, catalog, kw...)

The rows of a table in a circle or a rectangle around `target`, which is an object name or
coordinates, the nearest first. A name is resolved with
[`resolve`](@ref AstroQuery.resolve). The column `dist` is the distance of each from the
middle, in degrees.

- `catalog`: `"PhotoObj"`, the default, which holds the photometric objects, the primary and
  the secondary ones, or `"SpecObj"`, which holds the spectra. Mind that `ra` and `dec` of a
  spectrum are those of its fibre. A rectangle is one in right ascension and declination, as
  SkyServer takes it, and does not cross 0° of right ascension.
- `columns`: the columns to select, a name or a list of names, `:usual`, the default, or
  `:all`. [`columns`](@ref AstroQuery.columns) lists them. The usual ones of `PhotoObj`
  are `objid`, `ra`, `dec`, `type` (3 for a galaxy, 6 for a star), the magnitudes `u`, `g`,
  `r`, `i` and `z`, and `run`, `camcol` and `field`; of `SpecObj` they are `specobjid`
  (what [`products`](@ref) asks for), `plate`, `mjd`, `fiberid`, `ra`, `dec`, `class`,
  `subclass`, `z` (the redshift), `zerr`, `zwarning`, `survey` and `programname`.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `<(20)`, e.g., `["type" => 3, "r" => (14, 18)]`.
- `maxrec`: the most rows that are asked for, 100000 by default. SkyServer does not say
  whether it had more, so a result that has `maxrec` rows is returned with a warning, and
  `istruncated` is then `true`. `nothing` asks for all.

A column or value that SkyServer cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryregion(sdss::Sdss, area::Union{Cone,Box}; catalog = PHOTO,
                                columns = :usual, filters = nothing, maxrec = ROWLIMIT)
    table = tablename(catalog)
    from, dist, where = place(search(table), table, area)
    chosen = selection(columns, table, "t.*")
    sql = select("$dist AS dist, $chosen", from, [where; VO.conditions(filters)],
                 " ORDER BY dist", maxrec)
    return ask(sdss, sql; maxrec)
end

"""
    query(sdss::Sdss; catalog, columns, filters, maxrec) -> AstroQuery.Result
    query(sdss::Sdss; sql, maxrec)

The rows of a table wherever they are in the sky: all of them, or those that meet the
`filters`. Any table or view of SkyServer can be asked, such as `"galSpecInfo"` or
`"SpecPhoto"`, which [`catalogs`](@ref AstroQuery.catalogs) lists. The tables hold millions of
rows, so a query needs `filters`, or a `maxrec` that is not large.

```julia
query(Sdss(); catalog = "SpecObj", columns = ["specobjid", "z"],
      filters = ["class" => "QSO", "z" => (2.0, 2.1)], maxrec = 10)
```

With `sql` the query is written in the SQL of SkyServer and is sent as it is, which can use
its functions such as `dbo.fGetNearbyObjEq`:

```julia
query(Sdss(); sql = "SELECT TOP 5 objID, ra, dec FROM PhotoObj WHERE r < 14 AND type = 3")
```
"""
function AstroQuery.query(sdss::Sdss; catalog = PHOTO, columns = :usual, filters = nothing,
                          maxrec = nothing, sql = nothing)
    if sql !== nothing
        sql isa AbstractString && !isempty(strip(sql)) ||
            throw(InvalidQuery("sql is a query written in SQL, not $(repr(sql))"))
        return ask(sdss, String(sql); maxrec)
    end
    table = tablename(catalog)
    where = VO.conditions(filters)
    isempty(where) && maxrec === nothing && throw(InvalidQuery(
        "a table of SDSS is too large to give all of it; add filters or maxrec"))
    return ask(sdss, select(selection(columns, table, "*"), table, where, "", maxrec); maxrec)
end

# Tables and their columns

"""
    catalogs(sdss::Sdss; words) -> AstroQuery.Result

The tables and the views of SkyServer, with the columns `catalog`, `kind` (`U` for a table,
`V` for a view) and `title`. With `words`, those whose name or description holds all of them,
whatever their case.

```julia
catalogs(Sdss(); words = "spectra")
```
"""
function AstroQuery.catalogs(sdss::Sdss; words = nothing)
    list = wordlist(words)
    like = ["(name LIKE '%$w%' OR description LIKE '%$w%')" for w in list]
    sql = "SELECT name AS catalog, type AS kind, description AS title FROM DBObjects " *
          "WHERE type IN ('U', 'V')" * join(" AND " .* like) * " ORDER BY name"
    return ask(sdss, sql)
end

# The words that a name can be looked for by: a letter and a digit are not special to a pattern
# of the database, and so no other character is let in.
wordlist(::Nothing) = String[]
wordlist(word::Union{AbstractString,Symbol}) = wordlist(split(String(word)))

function wordlist(words::AbstractVector)
    list = [strip(String(w)) for w in words]
    filter!(!isempty, list)
    all(w -> occursin(r"^[A-Za-z0-9]+$", w), list) ||
        throw(InvalidQuery("words are made of letters and digits only: $(repr(words))"))
    return list
end

"""
    columns(sdss::Sdss, catalog = "PhotoObj") -> AstroQuery.Result

The columns of a table or a view of SkyServer, with their `column`, `unit`, `ucd` and
`description`.
"""
function AstroQuery.columns(sdss::Sdss, catalog = PHOTO)
    table = tablename(catalog)
    # A view has the columns of the table that it is made of.
    parents = ask(sdss, "SELECT parent FROM DBViewCols WHERE viewname = " *
                        "$(VO.literal(table)) AND name = '*'")
    names = isempty(parents[1]) ? [table] : unique(String[strip(p) for p in parents[:parent]])
    sql = "SELECT name AS \"column\", unit, ucd, description FROM DBColumns WHERE tablename IN " *
          "($(join(VO.literal.(names), ", ")))"
    found = ask(sdss, sql)
    isempty(found[1]) && throw(InvalidQuery(
        "SDSS has no table $(repr(table)); `catalogs` lists them"))
    return found
end

# The files of spectra

# The identifier of a spectrum: a whole number, or its digits.
function specid(id::Integer)
    id > 0 || throw(InvalidQuery("not the identifier of a spectrum: $id"))
    return Int64(id)
end

function specid(id::AbstractString)
    number = occursin(r"^[0-9]+$", id) ? tryparse(Int64, id) : nothing
    number === nothing && throw(InvalidQuery("not the identifier of a spectrum: $(repr(String(id)))"))
    return number
end

specid(id) = throw(InvalidQuery("not the identifier of a spectrum: $(repr(id))"))

spectra(id::Union{Integer,AbstractString}) = [specid(id)]
spectra(ids::AbstractVector) = unique!(Int64[specid(id) for id in skipmissing(ids)])

function spectra(found::Result)
    :specobjid in propertynames(found) || throw(InvalidQuery(
        "the table has no column specobjid, the identifiers of spectra"))
    return spectra(found[:specobjid])
end

spectra(other) = throw(InvalidQuery("not spectra of SDSS: $(repr(other))"))

"""
    products(sdss::Sdss, spectra) -> AstroQuery.Result

The files of spectra: a result of a query of `SpecObj` that has the column `specobjid`, one
identifier, or a vector of them. The columns are `specobjid`, `plate`, `mjd`, `fiberid` and
`access_url`, the address of the FITS file of the spectrum. A spectrum that SkyServer does
not know is left out.

```julia
found = query(Sdss(), "M 101"; radius = 0.5u"°", catalog = "SpecObj", maxrec = 5)
data = products(Sdss(), found)
```
"""
function AstroQuery.products(sdss::Sdss, found)
    ids = spectra(found)
    isempty(ids) && throw(InvalidQuery("there are no spectra to list the files of"))
    length(ids) <= MOST || throw(InvalidQuery(
        "ask for $MOST spectra at most at a time, not $(length(ids))"))
    sql = "SELECT specobjid, plate, mjd, fiberid, dbo.fGetUrlFitsSpectrum(specObjID) AS " *
          "access_url FROM SpecObj WHERE specObjID IN ($(join(ids, ", ")))"
    return ask(sdss, sql)
end

# Files

checkaddress(url) = occursin(r"^https?://"i, url) ? String(url) :
    throw(InvalidQuery("not the address of a file of SDSS: $(repr(String(url)))"))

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
    download(sdss::Sdss, url, path; kw...) -> path

Download a file of SDSS, such as an `access_url` of [`products`](@ref), into `path`.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, and a download that stopped is taken up again, so calling this again finishes
what is missing.
"""
Base.download(sdss::Sdss, url::AbstractString, path::AbstractString; kw...) =
    download(Request("GET", checkaddress(url)), path; kw...)

"""
    download(sdss::Sdss, data, folder; kw...) -> paths

Download several files into `folder`, each under its own name: `data` is a vector of
addresses, or a result of [`products`](@ref), of which everything is got. What is listed
twice is got once, and two of one name are refused.
"""
function Base.download(sdss::Sdss, urls::AbstractVector{<:AbstractString},
                       folder::AbstractString; kw...)
    addresses = unique(map(checkaddress, urls))
    saved = map(savedname, addresses)
    allunique(saved) || throw(InvalidQuery(
        "several have one name; download them to paths of their own"))
    return String[download(sdss, url, joinpath(folder, name); kw...)
                  for (url, name) in zip(addresses, saved)]
end

function Base.download(sdss::Sdss, data::Result, folder::AbstractString; kw...)
    :access_url in propertynames(data) ||
        throw(InvalidQuery("the table is not one of products"))
    return download(sdss, String[url for url in data.access_url if !ismissing(url)], folder;
                    kw...)
end

end # module
