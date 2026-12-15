# Queries of MAST, the archive of space telescope data at STScI: its observations, their data
# products and the files of those. The client is written with the public names of AstroQuery
# only, so that it could be a package of its own.
#
# MAST is asked through the API of its portal, which takes a request written in JSON and can
# answer with a VOTable.
module MastClient

using ..AstroQuery: AstroQuery, AbstractService, Cone, InvalidQuery, Mirrors, QueryTimeout,
    RemoteServiceError, Request, Result, VO, VOTable, currenttimeout, perform, preferred,
    products, query, region, servers, trymirrors
using DataAPI: DataAPI
using Unitful: @u_str

export Mast

const MIRRORS = Tuple(row.url for row in servers("mast"; kind = "api"))

# The most rows that are asked for, unless `maxrec` says otherwise.
const ROWLIMIT = 50_000

# How far around an object MAST looks, as its portal does for a name.
const RADIUS = 0.2u"°"

# MAST can take minutes over a query, so it is given at least this long, in seconds.
const TIMEOUT = 300.0

# MAST may answer that a query is still running, and is then to be asked the same again. How
# long that goes on, and how long to wait before each time, in seconds.
const WAITING = 600.0
const PAUSE = 1.0

"""
    Mast(; mirrors, timeout)

MAST, the Mikulski Archive for Space Telescopes, which holds the data of HST, JWST, TESS,
Kepler and other missions. A query answers with the observations, [`products`](@ref) with
the files of observations, and `download` gets them:

```julia
using AstroQuery, Unitful

mast = Mast()
found = query(mast, "M 101"; radius = 0.02u"°", filters = "obs_collection" => "JWST")
files = products(mast, found.obsid[1:2])
download(mast, files.dataURI[1:1], "data")
```

The `mirrors` are the addresses of MAST, by default the one that
`servers("mast"; kind = "api")` lists. Set the preference `mast` of AstroQuery to use
others.

MAST can take minutes over a query, so each one is given 300 seconds, or the configured
timeout if that is longer, see [`withconfig`](@ref AstroQuery.withconfig). A `timeout` in seconds, given here, is
used instead.

Only public data can be had, as there is no login yet.
"""
struct Mast <: AbstractService
    mirrors::Mirrors
    timeout::Union{Nothing,Float64}
end

Mast(; mirrors = preferred("mast", MIRRORS), timeout = nothing) =
    Mast(Mirrors(mirrors), timeout)

patience(mast::Mast) = something(mast.timeout, max(currenttimeout(), TIMEOUT))

Base.show(io::IO, mast::Mast) = print(io, "Mast(", repr(first(mast.mirrors)), ")")

# Writing a request

json(text::AbstractString) = string('"', replace(text, r"[\"\\\x00-\x1f]" => escaped), '"')
json(name::Symbol) = json(String(name))
json(truth::Bool) = string(truth)
json(number::Integer) = string(number)

function json(number::Real)
    isfinite(number) || throw(InvalidQuery("not a finite number: $number"))
    return string(Float64(number))
end

json(list::AbstractVector) = string('[', join(map(json, list), ','), ']')

json(object::NamedTuple) =
    string('{', join((json(k) * ":" * json(v) for (k, v) in pairs(object)), ','), '}')

json(value) = throw(InvalidQuery("MAST cannot be asked for $(repr(value))"))

function escaped(found)
    character = only(found)
    character in ('"', '\\') && return string('\\', character)
    return "\\u" * string(UInt16(character); base = 16, pad = 4)
end

# What a column may hold, as MAST reads it: one of a list of values, or a number in a range.
allowed(value) = [value]
allowed(range::Tuple{Real,Real}) = [(min = range[1], max = range[2])]
allowed(values::AbstractSet) = allowed(collect(values))

function allowed(values::AbstractVector)
    isempty(values) && throw(InvalidQuery("a filter needs a value"))
    return values
end

conditions(::Nothing) = []
conditions(filter::Pair) = conditions((filter,))
conditions(filters::NamedTuple) = conditions(pairs(filters))
conditions(filters) =
    [(paramName = String(column), values = allowed(value)) for (column, value) in filters]

function rowlimit(maxrec)
    maxrec isa Integer && maxrec >= 1 ||
        throw(InvalidQuery("maxrec is a number of rows, not $(repr(maxrec))"))
    return Int(maxrec)
end

# Sending it and reading the answer

# The start of a response, byte for byte, which says what kind of answer it is.
opening(response) = String(map(Char, @view response.body[1:min(end, 300)]))

# Only a response that arrived to its end is worth keeping.
function iswhole(response)
    tail = @view response.body[max(1, end - 199):end]
    return occursin("</VOTABLE>", String(map(Char, tail)))
end

isrunning(response) = occursin(r"\"status\"\s*:\s*\"EXECUTING\"", opening(response))

function answer(request::Request)
    start = time()
    while true
        response = perform(request; cacheif = iswhole)
        isrunning(response) || return response
        time() - start < WAITING || throw(QueryTimeout(string(request.url), WAITING))
        sleep(PAUSE)
    end
end

# MAST answers with status 200 also when it cannot do what was asked.
function judge(request, response)
    text = opening(response)
    # A request that it cannot make sense of, such as one with an unknown column.
    strip(text) in ("{}", "null") && throw(InvalidQuery(
        "MAST rejected the query; check the names and values that it was given"))
    if occursin(r"\"status\"\s*:\s*\"ERROR\"", text)
        said = match(r"\"msg\"\s*:\s*\"((?:[^\"\\]|\\.)*)\"", text)
        throw(RemoteServiceError(string(request.url), response.status,
                                 said === nothing ? "MAST reported an error" : said[1]))
    end
end

function readtable(request, response, limit)
    judge(request, response)
    tables = try
        VOTable.read(response.body)
    catch err
        err isa VOTable.FormatError || rethrow()
        throw(VO.readfailure(request, response, "cannot be read: $(err.message)"))
    end
    isempty(tables) && throw(VO.readfailure(request, response, "holds no table"))
    table = first(tables)
    truncated = DataAPI.nrow(table) >= limit
    truncated && @warn "MAST may have more rows than were asked for" maxrec = limit
    return Result(table; truncated, messages = VO.querystatus(response.body).infos)
end

# Call a service of the portal.
function ask(mast::Mast, service, params; maxrec = ROWLIMIT)
    limit = rowlimit(maxrec)
    text = json((; service, params, format = "votable", pagesize = limit, page = 1))
    return trymirrors(mast.mirrors) do mirror
        url = rstrip(mirror, '/') * "/api/v0/invoke"
        request = Request("POST", url; form = ["request" => text], cache = "mast",
                          repeatable = true, timeout = patience(mast))
        readtable(request, answer(request), limit)
    end
end

# Observations

"""
    query(mast::Mast, name; filters, maxrec) -> AstroQuery.Result

The observations within 0.2° of the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve). Give a smaller `radius` for a quicker answer.

- `filters`: conditions that an observation has to meet, each a column and what it may
  hold: a value, a list of values, or a `(from, to)` pair of numbers for a range, e.g.,
  `"obs_collection" => "JWST"` or
  `["instrument_name" => ["NIRCAM/IMAGE", "MIRI/IMAGE"], "t_exptime" => (1000, 5000)]`.
- `maxrec`: the most rows that are asked for, 50 000 by default. A result with that many is
  returned with a warning, and `istruncated` is then `true`.

Among the columns are `obsid`, by which [`products`](@ref) asks for files, `obs_collection`,
`obs_id`, `instrument_name`, `filters`, `dataproduct_type`, `calib_level`, `t_min` and
`t_max` (MJD), `t_exptime`, `target_name`, `proposal_id`, `dataRights`, `s_ra` and `s_dec`.

A column or value that MAST cannot read throws [`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function AstroQuery.queryobject(mast::Mast, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(mast, region(object; radius = RADIUS); kw...)
end

"""
    query(mast::Mast, target; radius, filters, maxrec) -> AstroQuery.Result

The observations that reach into a circle around `target`, which is an object name or
coordinates. The other keywords are those of a query by name. A column `distance` says how
far each observation is from the target, in arcseconds. MAST has no search of a rectangle.
"""
function AstroQuery.queryregion(mast::Mast, cone::Cone; filters = nothing, maxrec = ROWLIMIT)
    ra = round(rad2deg(cone.center.ra); digits = 8)
    dec = round(rad2deg(cone.center.dec); digits = 8)
    radius = round(cone.radius; digits = 10)
    wanted = conditions(filters)
    isempty(wanted) &&
        return ask(mast, "Mast.Caom.Cone", (; ra, dec, radius); maxrec)
    position = "$ra, $dec, $radius"
    return ask(mast, "Mast.Caom.Filtered.Position",
               (; columns = "*", filters = wanted, position); maxrec)
end

"""
    query(mast::Mast; filters, maxrec) -> AstroQuery.Result

The observations that meet the `filters`, wherever they are in the sky.

```julia
query(Mast(); filters = ["obs_collection" => "JWST", "t_min" => (59800, 59801)])
```
"""
function AstroQuery.query(mast::Mast; filters = nothing, maxrec = ROWLIMIT)
    wanted = conditions(filters)
    isempty(wanted) && throw(InvalidQuery(
        "say what to look for, as in filters = \"obs_collection\" => \"JWST\""))
    return ask(mast, "Mast.Caom.Filtered", (; columns = "*", filters = wanted); maxrec)
end

# Data products

obsids(id::Integer) = [Int(id)]
obsids(list::AbstractVector{<:Union{Missing,Integer}}) = unique!(Int[skipmissing(list)...])

function obsids(observations::Result)
    :obsid in propertynames(observations) ||
        throw(InvalidQuery("the table has no column obsid of observations"))
    return obsids(observations.obsid)
end

obsids(other) = throw(InvalidQuery("not observations of MAST: $(repr(other))"))

"""
    products(mast::Mast, observations; maxrec) -> AstroQuery.Result

The files of one or several observations: a result of a query, an `obsid` or a vector of
them. MAST takes long over many, so choose the observations first.

Files that several observations share are listed too, so that `parent_obsid` is the
observation that was asked for, and `obsID` the one that a file belongs to.

Among the columns are `productFilename`, `dataURI`, by which `download` gets a
file, `size` (in bytes), `productType` (such as `"SCIENCE"` or `"PREVIEW"`),
`productSubGroupDescription`, `calib_level` and `dataRights`. Pick rows as of any table:

```julia
files = products(mast, found)
science = files.dataURI[isequal.(files.productType, "SCIENCE")]
```
"""
function AstroQuery.products(mast::Mast, observations; maxrec = ROWLIMIT)
    ids = obsids(observations)
    isempty(ids) && throw(InvalidQuery("there are no observations to list the files of"))
    return ask(mast, "Mast.Caom.Products", (; obsid = join(ids, ",")); maxrec)
end

# Files

# The request for a file, which MAST names by a URI of its own or by a web address.
function filerequest(mirror, uri)
    startswith(uri, "mast:") && return Request(
        "GET", rstrip(mirror, '/') * "/api/v0.1/Download/file"; query = (; uri))
    occursin(r"^https?://"i, uri) && return Request("GET", uri)
    throw(InvalidQuery("not the address of a file of MAST: $(repr(uri))"))
end

"""
    download(mast::Mast, uri, path; kw...) -> path

Download the file that MAST calls `uri`, such as a `dataURI` of [`products`](@ref), into
`path`. The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, and a download that stopped is taken up again.
"""
function Base.download(mast::Mast, uri::AbstractString, path::AbstractString; kw...)
    return trymirrors(mast.mirrors) do mirror
        download(filerequest(mirror, String(uri)), path; kw...)
    end
end

# The name of a file in a folder. It is the word of the server, so it must not lead out of
# the folder, nor be one that a file cannot have.
function checkname(name)
    bad(c) = c in ('/', '\\', ':', '*', '?', '"', '<', '>', '|') || iscntrl(c)
    (isempty(name) || name in (".", "..") || any(bad, name)) && throw(InvalidQuery(
        "not a name for a file: $(repr(String(name))); download it to a path of your own"))
    return String(name)
end

# Every name is checked before anything is downloaded.
function downloadall(mast::Mast, files, folder; kw...)
    files = unique(files)
    names = [checkname(name) for (_, name) in files]
    allunique(names) || throw(InvalidQuery(
        "several files have one name; download them to folders or paths of their own"))
    return String[download(mast, uri, joinpath(folder, name); kw...)
                  for ((uri, _), name) in zip(files, names)]
end

basenameof(uri) = String(last(split(uri, '/')))

"""
    download(mast::Mast, files, folder; kw...) -> paths

Download several files into `folder`, under their own names: `files` is a vector of URIs, or
a result of [`products`](@ref), of which every file is got. A file that is listed twice is
got once. Two different files of one name are refused.
"""
Base.download(mast::Mast, uris::AbstractVector{<:AbstractString}, folder::AbstractString; kw...) =
    downloadall(mast, [String(uri) => basenameof(uri) for uri in uris], folder; kw...)

function Base.download(mast::Mast, files::Result, folder::AbstractString; kw...)
    all(in(propertynames(files)), (:dataURI, :productFilename)) ||
        throw(InvalidQuery("the table is not one of products"))
    listed = [String(uri) => String(coalesce(name, basenameof(uri)))
              for (uri, name) in zip(files.dataURI, files.productFilename) if !ismissing(uri)]
    return downloadall(mast, listed, folder; kw...)
end

end
