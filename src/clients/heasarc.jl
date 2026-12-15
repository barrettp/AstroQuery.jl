# Queries of HEASARC, NASA's archive of high-energy astrophysics: its catalogues, among them
# the observation logs of the missions, and the data files of their rows. The client is
# written with the public names of AstroQuery only, so that it could be a package of its own.
#
# The catalogues are asked through TAP, the files of rows are listed by a DataLink service
# beside it, and the files are in folders that the web server of the archive lists.
module HeasarcClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VO, VOTable, catalogs, columns, istruncated,
    perform, preferred, products, query, region, servers, trymirrors
using DataAPI: DataAPI
using Unitful: @u_str
using URIs: URIs

export Heasarc

const MIRRORS = Tuple(row.url for row in servers("heasarc"; kind = "tap"))

# The radius around an object, in arcminutes, for a catalogue that names none.
const RADIUS = 1.0

# How deep folders are followed.
const DEPTH = 16

"""
    Heasarc(; mirrors)

HEASARC, NASA's archive of high-energy astrophysics, with the data of Chandra, XMM-Newton,
Swift, NuSTAR, NICER, ROSAT and other missions, and about a thousand catalogues. A query
answers with rows of a catalogue, [`products`](@ref) with the data of rows, and `download`
gets them:

```julia
using AstroQuery, Unitful

heasarc = Heasarc()
found = query(heasarc, "Crab"; catalog = "numaster")
data = products(heasarc, found.__row[1:2])
download(heasarc, data.access_url[1], "data")
```

The `mirrors` are the addresses of the TAP service of HEASARC, by default the one that
`servers("heasarc"; kind = "tap")` lists. Set the preference `heasarc` of AstroQuery to use
others.

Only public data can be had, as there is no login.
"""
struct Heasarc <: AbstractService
    mirrors::Mirrors
end

Heasarc(; mirrors = preferred("heasarc", MIRRORS)) = Heasarc(Mirrors(mirrors))

Base.show(io::IO, heasarc::Heasarc) = print(io, "Heasarc(", repr(first(heasarc.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "heasarc")

ask(heasarc::Heasarc, adql; maxrec = nothing) =
    trymirrors(mirror -> query(tap(mirror), adql; maxrec), heasarc.mirrors)

# The parts of a query

catalogname(::Nothing) =
    throw(InvalidQuery("name the catalogue, as in catalog = \"numaster\""))

# The name goes into the query and into an address as it is, so it is checked.
function catalogname(name::Union{AbstractString,Symbol})
    catalog = lowercase(strip(String(name)))
    occursin(r"^[a-z][a-z0-9_]*$", catalog) ||
        throw(InvalidQuery("not the name of a catalogue: $(repr(name))"))
    return String(catalog)
end

catalogname(name) = throw(InvalidQuery("not the name of a catalogue: $(repr(name))"))

# A column name goes into the query as it is, so it is checked. It is not put in quotes, as
# HEASARC cannot read some names that are, such as "filter".
function columnname(name)
    column = lowercase(strip(String(name)))
    occursin(r"^[a-z_][a-z0-9_]*$", column) ||
        throw(InvalidQuery("not the name of a column: $(repr(name))"))
    return String(column)
end

columnnames(column::Union{AbstractString,Symbol}) = [columnname(column)]
columnnames(columns) = String[columnname(c) for c in columns]

# What a column may hold: a value, one of several, a number in a range or one beyond a limit.
const COMPARISONS = Union{Base.Fix2{typeof(<)},Base.Fix2{typeof(>)},Base.Fix2{typeof(<=)},
                          Base.Fix2{typeof(>=)},Base.Fix2{typeof(!=)}}

operator(::typeof(<)) = "<"
operator(::typeof(>)) = ">"
operator(::typeof(<=)) = "<="
operator(::typeof(>=)) = ">="
operator(::typeof(!=)) = "<>"

condition(column, value) = "$column = $(VO.literal(value))"
condition(column, compared::COMPARISONS) =
    "$column $(operator(compared.f)) $(VO.literal(compared.x))"
condition(column, range::Tuple{Real,Real}) =
    "$column BETWEEN $(VO.literal(range[1])) AND $(VO.literal(range[2]))"

function condition(column, values::Union{AbstractVector,AbstractSet})
    isempty(values) && throw(InvalidQuery("a filter needs a value"))
    return "$column IN ($(join((VO.literal(v) for v in values), ", ")))"
end

conditions(::Nothing) = String[]
conditions(filter::Pair) = conditions((filter,))
conditions(filters::NamedTuple) = conditions(pairs(filters))
conditions(filters) =
    String[condition(columnname(column), value) for (column, value) in filters]

# What HEASARC says of a catalogue: the radius to search around an object, in arcminutes,
# and the columns that it shows unless others are asked for, in their order.
function settings(heasarc::Heasarc, catalog)
    found = ask(heasarc, "SELECT name, relation, value FROM metainfo WHERE " *
        "(relation = 'defaultSearchRadius' AND name = $(VO.literal(catalog))) OR " *
        "(type = 'parameter' AND relation = 'order' AND name LIKE $(VO.literal(catalog * ".%")))")
    radius = RADIUS
    ordered = Pair{Float64,String}[]
    for (name, relation, value) in zip(found.name, found.relation, found.value)
        number = ismissing(value) ? nothing : tryparse(Float64, String(value))
        (ismissing(name) || number === nothing || number <= 0) && continue
        if relation == "defaultSearchRadius"
            radius = number
        elseif startswith(name, catalog * ".")
            push!(ordered, number => String(chopprefix(name, catalog * ".")))
        end
    end
    return (; radius, columns = String[column for (_, column) in sort!(ordered)])
end

# The columns to select: the usual ones, those asked for and the number of the row, by
# which its data are found.
function selection(heasarc, catalog, asked)
    asked === :all && return "*"
    wanted = columnnames(asked)     # checked before HEASARC is asked anything
    usual = settings(heasarc, catalog).columns
    isempty(usual) && return "*"
    return join(unique!([usual; wanted; "__row"]), ", ")
end

# The result, with the name of its catalogue as the name of the table.
function named(result::Result, catalog)
    fields = VOTable.fields(result)
    table = VOTable.Table(fields, AbstractVector[result[i] for i in eachindex(fields)];
                          name = catalog)
    return Result(table; truncated = istruncated(result),
                  messages = AstroQuery.messages(result), resources = VOTable.resources(result))
end

function select(heasarc::Heasarc, catalog, asked, where; maxrec)
    adql = "SELECT $(selection(heasarc, catalog, asked)) FROM $catalog"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return named(ask(heasarc, adql; maxrec), catalog)
end

# Queries

"""
    query(heasarc::Heasarc, name; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a catalogue around the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve). The radius is the one that HEASARC gives for the
catalogue, such as 12 arcminutes for `numaster`, or 1 arcminute if it gives none.

- `catalog`: the name of a catalogue, which [`catalogs`](@ref) finds. It is needed.
- `columns`: columns to add to those that HEASARC shows by default, or `:all` for every one.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(1000)`, e.g.,
  `["observation_mode" => "SCIENCE", "exposure_a" => >(10_000)]`.
- `maxrec`: the most rows that are asked for. HEASARC gives no more than 100 000. A result
  that was cut short is returned with a warning, and `istruncated` is then `true`.

The column `__row` is the number of a row, by which [`products`](@ref) finds its data.
Times are MJD in most catalogues.

A catalogue, column or value that HEASARC cannot read throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryobject(heasarc::Heasarc, name::String; catalog = nothing, kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    table = catalogname(catalog)
    radius = settings(heasarc, table).radius / 60 * u"°"
    return AstroQuery.queryregion(heasarc, region(object; radius); catalog = table, kw...)
end

"""
    query(heasarc::Heasarc, target; radius, catalog, kw...) -> AstroQuery.Result
    query(heasarc::Heasarc, target; width, height, catalog, kw...)

The rows of a catalogue in a circle or a rectangle around `target`, which is an object name
or coordinates. The other keywords are those of a query by name.
"""
function AstroQuery.queryregion(heasarc::Heasarc, area::Union{Cone,Box}; catalog = nothing,
                                columns = (), filters = nothing, maxrec = nothing)
    where = [VO.within(area); conditions(filters)]
    return select(heasarc, catalogname(catalog), columns, where; maxrec)
end

"""
    query(heasarc::Heasarc; catalog, columns, filters, maxrec) -> AstroQuery.Result

The rows of a catalogue wherever they are in the sky: all of them, or those that meet the
`filters`.

```julia
query(Heasarc(); catalog = "numaster", filters = "obsid" => "10013038008")
```
"""
function AstroQuery.query(heasarc::Heasarc; catalog = nothing, columns = (), filters = nothing,
                          maxrec = nothing)
    return select(heasarc, catalogname(catalog), columns, conditions(filters); maxrec)
end

# Catalogues and their columns

text(value) = ismissing(value) ? "" : String(value)

# A table made here, of text columns in which an empty string is a missing value.
function texttable(name, columns::Pair...)
    fields = [VOTable.Field(; name = String(first(c)), datatype = "char", arraysize = "*")
              for c in columns]
    values = AbstractVector[Union{Missing,String}[
        ismissing(v) || isempty(v) ? missing : String(v) for v in last(c)] for c in columns]
    return Result(VOTable.Table(fields, values; name))
end

"""
    catalogs(heasarc::Heasarc; words, master) -> AstroQuery.Result

The catalogues of HEASARC, with the columns `catalog` and `title`. With `words`, those whose
name or title holds all of them, whatever their case. With `master = true`, only the master
catalogues, which list the observations of a mission.

```julia
catalogs(Heasarc(); words = "nustar", master = true)
```
"""
function AstroQuery.catalogs(heasarc::Heasarc; words = nothing, master::Bool = false)
    # HEASARC's document of its tables holds their columns too, 10 MB of them, so the
    # schema is queried for the names alone.
    listed = ask(heasarc, "SELECT table_name, description FROM TAP_SCHEMA.tables")
    wanted = words === nothing ? String[] : String.(split(lowercase(words)))
    kept = [(String(name), text(title))
            for (name, title) in zip(listed.table_name, listed.description)
            # A name with a dot is not of a catalogue, but of the service's own tables.
            if !occursin('.', name) && (!master || occursin("mast", name)) &&
               all(w -> occursin(w, lowercase(name * " " * text(title))), wanted)]
    return texttable("catalogs", :catalog => first.(kept), :title => last.(kept))
end

"""
    columns(heasarc::Heasarc, catalog) -> AstroQuery.Result

The columns of a catalogue, with the columns `table`, `column`, `unit`, `ucd`, `datatype` and
`description`.

```julia
columns(Heasarc(), "numaster")
```
"""
function AstroQuery.columns(heasarc::Heasarc, catalog::Union{AbstractString,Symbol})
    table = catalogname(catalog)
    listed = ask(heasarc, "SELECT column_name, datatype, unit, ucd, description " *
        "FROM TAP_SCHEMA.columns WHERE table_name = $(VO.literal(table))")
    isempty(listed.column_name) &&
        throw(InvalidQuery("HEASARC has no catalogue $(repr(table))"))
    return texttable("columns", :table => fill(table, length(listed.column_name)),
        # A name that ADQL reserves, such as "time", is listed in quotes.
        :column => [String(strip(c, '"')) for c in listed.column_name],
        :unit => listed.unit, :ucd => listed.ucd, :datatype => listed.datatype,
        :description => listed.description)
end

# Data products

checkrow(id::Integer) = string(id)

function checkrow(id::AbstractString)
    occursin(r"^[0-9]+$", id) || throw(InvalidQuery("not the number of a row: $(repr(id))"))
    return String(id)
end

checkrow(id) = throw(InvalidQuery("not the number of a row: $(repr(id))"))

rownumbers(id::Union{Integer,AbstractString}) = [checkrow(id)]
rownumbers(ids::AbstractVector) = unique!(String[checkrow(id) for id in skipmissing(ids)])

function rownumbers(found::Result)
    :__row in propertynames(found) ||
        throw(InvalidQuery("the table has no column __row, the numbers of its rows"))
    return rownumbers(found[:__row])
end

rownumbers(other) = throw(InvalidQuery("not rows of a catalogue: $(repr(other))"))

# The catalogue that rows are from, if they say.
function origin(found::Result)
    name = DataAPI.metadata(found, "name", "")
    return isempty(name) ? nothing : name
end
origin(rows) = nothing

# Only an answer that arrived to its end is worth keeping.
function iswhole(response)
    tail = @view response.body[max(1, end - 199):end]
    return occursin("</VOTABLE>", String(map(Char, tail)))
end

# The DataLink service of a catalogue stands beside the TAP service.
linksurl(mirror, catalog) =
    replace(rstrip(mirror, '/'), r"/tap$" => "") * "/datalink/" * catalog

function links(heasarc::Heasarc, catalog, ids)
    return trymirrors(heasarc.mirrors) do mirror
        request = Request("POST", linksurl(mirror, catalog); form = ["ID" => id for id in ids],
                          cache = "heasarc", repeatable = true)
        response = perform(request; cacheif = iswhole)
        # HEASARC says what it cannot do in the name of an INFO, with status 200.
        for info in VO.status(response).infos
            startswith(info.name, "Failure") &&
                throw(InvalidQuery("HEASARC: $(info.name): $(strip(info.text))"))
        end
        tables = try
            VOTable.read(response.body)
        catch err
            err isa VOTable.FormatError || rethrow()
            throw(VO.failure(request, response, "cannot be read: $(err.message)"))
        end
        isempty(tables) && throw(VO.failure(request, response, "holds no table"))
        first(tables)
    end
end

# Where the same data are in the open bucket of HEASARC at Amazon, if the row says.
function s3address(access)
    bucket = match(r"\"bucket_name\"\s*:\s*\"([^\"]+)\"", text(access))
    key = match(r"\"key\"\s*:\s*\"([^\"]+)\"", text(access))
    return bucket === nothing || key === nothing ? missing : "s3://$(bucket[1])/$(key[1])"
end

# The number of the row that an identifier of DataLink ends with.
rowof(id) = String(last(split(text(id), '?')))

# Links to other DataLink documents and to web pages are not data.
isdata(url, kind) =
    !ismissing(url) && !occursin("datalink", text(kind)) && text(kind) != "text/html"

"""
    products(heasarc::Heasarc, rows; catalog) -> AstroQuery.Result

The data of rows of a catalogue: a result of a query, a `__row` or a vector of them. The
`catalog` is that of the result, and is needed with numbers.

Each row of a mission's master catalogue usually has a folder, and some have single files
too. The columns are `__row`, `access_url`, `content_type` (`"directory"` for a folder),
`description`, `content_length` (in bytes), `aws`, the address of the same data in the open
Amazon bucket of HEASARC, and `ID`.

A row of which HEASARC has no data is left out. If it says why, there is a warning.

```julia
data = products(heasarc, found)
sum(skipmissing(data.content_length)) / 1e9      # gigabytes
```
"""
function AstroQuery.products(heasarc::Heasarc, rows; catalog = origin(rows))
    ids = rownumbers(rows)
    isempty(ids) && throw(InvalidQuery("there are no rows to list the data of"))
    table = links(heasarc, catalogname(catalog), ids)

    failed = findall(!isempty ∘ text, table.error_message)
    isempty(failed) || @warn "HEASARC could not list the data of some rows" rows =
        unique(rowof.(table.ID[failed])) why = text(table.error_message[first(failed)])
    kept = [i for i in eachindex(table.access_url)
            if isdata(table.access_url[i], table.content_type[i]) && !(i in failed)]

    given = Dict(f.name => f for f in VOTable.fields(table))
    made(name) = VOTable.Field(; name, datatype = "char", arraysize = "*")
    copied = ["access_url", "content_type", "description", "content_length"]
    fields = [made("__row"); [given[name] for name in copied]; made("aws"); given["ID"]]
    values = AbstractVector[String[rowof(table.ID[i]) for i in kept]]
    append!(values, AbstractVector[table[name][kept] for name in copied])
    push!(values, Union{Missing,String}[s3address(table.cloud_access[i]) for i in kept])
    push!(values, table.ID[kept])
    return Result(VOTable.Table(fields, values; name = "products"))
end

# Files

checkaddress(uri) = occursin(r"^https?://"i, uri) ? String(uri) :
    throw(InvalidQuery("not the address of data of HEASARC: $(repr(String(uri)))"))

isfolder(url) = endswith(url, '/')

# A name in a folder. It is the word of the server, so it must not lead out of the folder,
# nor be one that a file cannot have.
function checkname(name)
    bad(c) = c in ('/', '\\', ':', '*', '?', '"', '<', '>', '|') || iscntrl(c)
    (isempty(name) || name in (".", "..") || any(bad, name)) && throw(InvalidQuery(
        "not a name for a file: $(repr(String(name))); download it to a path of your own"))
    return String(name)
end

# The name under which data are saved. A tar file that is made when asked for is named by
# the observation.
function savedname(url)
    observation = match(r"Tar\.pl\?obsid=([^&]+)", url)
    observation === nothing || return checkname(URIs.unescapeuri(observation[1]) * ".tar")
    return checkname(URIs.unescapeuri(last(split(url, '/'; keepempty = false))))
end

# The files below a folder of the archive, each with its path within it, from the lists
# that the web server makes of folders.
function listing(url, within = String[], found = Pair{String,Vector{String}}[])
    length(within) < DEPTH || throw(RemoteServiceError(url, 0, "the folders are nested too deep"))
    response = perform(Request("GET", url))
    page = String(map(Char, response.body))
    occursin("<title>Index of ", page) && occursin("</html>", page) || throw(RemoteServiceError(
        url, response.status, "the server sent no list of the files of the folder"))
    # The links of a list to itself, to sort it, and to the folder above are left out.
    for link in eachmatch(r"<a href=\"([^\"?/][^\"]*)\">", page)
        href = chopprefix(replace(link[1], "&amp;" => "&"), "./")
        occursin("://", href) && continue
        path = [within; checkname(URIs.unescapeuri(chopsuffix(href, "/")))]
        if isfolder(href)
            listing(url * href, path, found)
        else
            push!(found, url * href => path)
        end
    end
    return found
end

# A web page that is listed as a file is wanted.
getfile(url, path; kw...) =
    download(Request("GET", url), path; webpage = occursin(r"\.html?$"i, path), kw...)

"""
    download(heasarc::Heasarc, url, path; kw...) -> path

Download data of HEASARC, such as an `access_url` of [`products`](@ref), into `path`. An
address that ends in `/` is a folder, and every file below it is downloaded into the folder
`path`, in the folders that it has at HEASARC. Give the address of a part, such as
`url * "event_cl/"`, to get only that.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, and a download that stopped is taken up again, so calling this again finishes
what is missing.
"""
function Base.download(heasarc::Heasarc, url::AbstractString, path::AbstractString; kw...)
    address = checkaddress(url)
    isfolder(address) || return getfile(address, path; kw...)
    files = listing(address)
    mkpath(path)
    for (file, parts) in files
        getfile(file, joinpath(path, parts...); kw...)
    end
    return String(path)
end

"""
    download(heasarc::Heasarc, data, folder; kw...) -> paths

Download several into `folder`, each under its own name: `data` is a vector of addresses, or
a result of [`products`](@ref), of which everything is got. The folder of an observation is
named by it. What is listed twice is got once, and two of one name are refused.

Observations can hold gigabytes, so look at `content_length` first.
"""
function Base.download(heasarc::Heasarc, urls::AbstractVector{<:AbstractString},
                       folder::AbstractString; kw...)
    addresses = unique(map(checkaddress, urls))
    saved = map(savedname, addresses)
    allunique(saved) || throw(InvalidQuery(
        "several have one name; download them to folders or paths of their own"))
    return String[download(heasarc, url, joinpath(folder, name); kw...)
                  for (url, name) in zip(addresses, saved)]
end

function Base.download(heasarc::Heasarc, data::Result, folder::AbstractString; kw...)
    :access_url in propertynames(data) ||
        throw(InvalidQuery("the table is not one of products"))
    return download(heasarc, String[url for url in data.access_url if !ismissing(url)], folder;
                    kw...)
end

end
