# Queries of MAST, the archive of space telescope data at STScI: its observations, their data
# products and the files of those, the catalogues that it holds, the searches of single
# missions, which are in missions.jl, and image cutouts, which are in cutouts.jl. The client
# is written with the public names of AstroQuery only, so that it could be a package of its
# own.
#
# MAST is asked for observations through the API of its portal, which takes a request written
# in JSON and can answer with a VOTable. The catalogues are asked in ADQL, of a TAP service
# for each collection of them.
module MastClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    QueryTimeout, RemoteServiceError, Request, Result, VO, VOTable, catalogs, columns,
    currenttimeout, imagelist, istruncated, missions, perform, preferred, products, query,
    readcsv, readjson,
    region, servers, trymirrors, withconfig
using DataAPI: DataAPI
using Dates: Dates
using Unitful: @u_str
using URIs: URIs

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

The catalogues that MAST holds are asked with a `catalog`, and the records of a single
mission, such as Hubble or JWST, with a `mission`; [`missions`](@ref AstroQuery.missions)
lists those. [`imagelist`](@ref AstroQuery.imagelist) lists image cutouts, which `download`
fetches.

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
        throw(VO.failure(request, response, "cannot be read: $(err.message)"))
    end
    isempty(tables) && throw(VO.failure(request, response, "holds no table"))
    table = first(tables)
    truncated = DataAPI.nrow(table) >= limit
    truncated && @warn "MAST may have more rows than were asked for" maxrec = limit
    return Result(table; truncated, messages = VO.status(response).infos)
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

# Catalogues

# The collections of catalogues, each a TAP service of its own, with what it holds.
const COLLECTIONS = [
    "tic" => "TESS Input Catalog",
    "gaiadr3" => "Gaia data release 3",
    "ps1dr2" => "Pan-STARRS1 data release 2",
    "ps1dr1" => "Pan-STARRS1 data release 1",
    "hsc" => "Hubble Source Catalog, version 3",
    "hscv2" => "Hubble Source Catalog, version 2",
    "skymapperdr4" => "SkyMapper data release 4",
    "3dhst" => "3D-HST",
    "candels" => "CANDELS",
    "deepspace" => "DEEPSPACE",
    "goods" => "GOODS",
    "ullyses" => "ULLYSES",
    "classy" => "CLASSY",
    "mast_catalogs" => "catalogues that MAST holds in one service",
]

# The collections whose service can ask quickly whether a position is in a circle. Of the
# others, a place is asked for as ranges of right ascension and declination, and the rows
# outside of it are left out here.
const INDEXED = ("gaiadr3", "ps1dr2", "ps1dr1", "hsc", "hscv2", "skymapperdr4",
                 "mast_catalogs")

# TIC is too large for its service to search by position, but the portal finds what is in a
# circle of it, and the rows are then asked for by their identifiers. This is the service of
# the portal, and the most identifiers that are taken from it.
const TICCONE = "Mast.Catalogs.Tic.Cone"
const MOSTIDS = 10_000

# The most rows that a service gives.
const MOSTROWS = 100_000

# The table of a collection that is asked unless another is named.
const DEFAULTS = Dict("tic" => "dbo.CatalogRecord", "gaiadr3" => "dbo.gaia_source",
                      "ps1dr2" => "dbo.MeanObjectView", "ps1dr1" => "dbo.MeanObjectView",
                      "hsc" => "dbo.SumMagAper2CatView", "hscv2" => "dbo.SumMagAper2CatView",
                      "skymapperdr4" => "dr4.master")

const PS1 = (["objid", "ramean", "decmean", "ndetections", "gmeanpsfmag", "rmeanpsfmag",
              "imeanpsfmag", "zmeanpsfmag", "ymeanpsfmag"], ("ramean", "decmean"))
const HSC = (["matchid", "matchra", "matchdec", "numimages", "numvisits", "a_f606w",
              "a_f814w", "ci", "targetname"], ("matchra", "matchdec"))

# The usual columns of those tables, and the columns of their positions.
const USUAL = Dict(
    "tic" => (["id", "ra", "dec", "tmag", "vmag", "gaiamag", "teff", "logg", "rad", "mass",
               "d", "plx", "pmra", "pmdec", "objtype"], ("ra", "dec")),
    "gaiadr3" => (["source_id", "ra", "dec", "parallax", "pmra", "pmdec", "phot_g_mean_mag",
                   "phot_bp_mean_mag", "phot_rp_mean_mag", "radial_velocity"], ("ra", "dec")),
    "ps1dr2" => PS1, "ps1dr1" => PS1, "hsc" => HSC, "hscv2" => HSC,
    "skymapperdr4" => (["object_id", "raj2000", "dej2000", "u_psf", "v_psf", "g_psf",
                        "r_psf", "i_psf", "z_psf"], ("raj2000", "dej2000")))

# The radius around an object in a catalogue, in degrees, unless one is given.
const NEARBY = 10 / 3600

# A catalogue by its name: the collection, and the table of it.
struct Catalogue
    collection::String
    table::String
end

function Catalogue(name::Union{AbstractString,Symbol})
    text = String(strip(String(name)))
    parts = split(text, '.'; limit = 2)
    collection = lowercase(parts[1])
    any(c -> first(c) == collection, COLLECTIONS) || throw(InvalidQuery(
        "not a catalogue of MAST: $(repr(text)); `catalogs(Mast())` lists the collections"))
    table = length(parts) == 2 ? String(parts[2]) : get(DEFAULTS, collection, "")
    isempty(table) && throw(InvalidQuery(
        "name a table of $collection; " *
        "`catalogs(Mast(); collection = $(repr(collection)))` lists them"))
    occursin(r"^([A-Za-z][A-Za-z0-9_]*\.)?[A-Za-z][A-Za-z0-9_]*$", table) ||
        throw(InvalidQuery("not the name of a table: $(repr(table))"))
    occursin('.', table) || (table = "dbo." * table)
    return Catalogue(collection, table)
end

Catalogue(name) = throw(InvalidQuery("not a catalogue of MAST: $(repr(name))"))

isdefault(c::Catalogue) = lowercase(c.table) == lowercase(get(DEFAULTS, c.collection, ""))

# Whether the columns of a table are known here.
isknown(c::Catalogue) = isdefault(c) && haskey(USUAL, c.collection)

# Send ADQL to the service of a collection.
function ask(mast::Mast, collection::AbstractString, adql::AbstractString)
    return withconfig(timeout = patience(mast)) do
        trymirrors(mast.mirrors) do mirror
            url = rstrip(mirror, '/') * "/vo-tap/api/v0.1/" * collection
            query(VO.TAPService(url; name = "mast"), adql)
        end
    end
end

# The columns of the positions of a table: those of a usual table, or those that it marks.
function positions(mast::Mast, catalogue::Catalogue)
    isknown(catalogue) && return last(USUAL[catalogue.collection])
    found = ask(mast, catalogue.collection,
        "SELECT TOP 100 column_name, ucd FROM tap_schema.columns WHERE LOWER(table_name) = " *
        "$(VO.literal(lowercase(catalogue.table))) AND ucd LIKE 'pos.eq.%meta.main%'")
    marked(axis) = [String(c) for (c, u) in zip(found.column_name, found.ucd)
                    if !ismissing(u) && startswith(u, "pos.eq.$axis;meta.main")]
    ra, dec = marked("ra"), marked("dec")
    (isempty(ra) || isempty(dec)) && throw(InvalidQuery(
        "MAST marks no position in the table $(repr(catalogue.table)) to search by; " *
        "use filters, or write the query in ADQL"))
    # A table may mark several; the plain or the mean one is taken.
    best(names, wanted) = names[something(findfirst(in(wanted), lowercase.(names)), 1)]
    return (VO.columnname(best(ra, ("ra", "ramean", "matchra", "raj2000"))),
            VO.columnname(best(dec, ("dec", "decmean", "matchdec", "dej2000"))))
end

# The columns to select: every one, or a list of names.
function selection(asked, catalogue::Catalogue)
    asked === :all && return "*"
    asked === :usual && return isknown(catalogue) ? copy(first(USUAL[catalogue.collection])) : "*"
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :usual or :all"))
    return unique!(chosen)
end

selected(columns::AbstractString) = columns
selected(columns::Vector{String}) = join(columns, ", ")

# The columns with those of the position among them, so that the distance can be found.
with(columns::AbstractString, position) = columns
with(columns::Vector{String}, position) = union(columns, position)

# The radius, in degrees, of a circle that holds an area.
reach(cone::Cone) = cone.radius
reach(box::Box) = atand(hypot(tand(box.width / 2), tand(box.height / 2)))

short(x) = round(x; digits = 8)

# Conditions that hold for every position in an area, as ranges of the two coordinates.
function ranges(area, ra, dec)
    alpha, delta = rad2deg(area.center.ra), rad2deg(area.center.dec)
    radius = reach(area)
    south, north = max(delta - radius, -90.0), min(delta + radius, 90.0)
    where = ["$dec BETWEEN $(short(south)) AND $(short(north))"]
    # A circle that holds a pole has every right ascension.
    abs(delta) + radius >= 90 && return where
    half = asind(min(sind(radius) / cosd(delta), 1.0))
    west, east = mod(alpha - half, 360), mod(alpha + half, 360)
    push!(where, west <= east ? "$ra BETWEEN $(short(west)) AND $(short(east))" :
                 "($ra >= $(short(west)) OR $ra <= $(short(east)))")
    return where
end

checkarea(::Cone) = nothing
checkarea(box::Box) = box.width < 180 && box.height < 180 ||
    throw(InvalidQuery("a rectangle must be less than 180° wide and high"))

# The services that can ask about a circle cannot all ask about a polygon, so a rectangle is
# asked for as the circle that holds it.
place(catalogue::Catalogue, area, ra, dec) = catalogue.collection in INDEXED ?
    [VO.within(Cone(area.center, reach(area)); ra, dec)] : ranges(area, ra, dec)

# Whether the service leaves out every row outside of an area, so that the rows asked for are
# all in it.
exact(catalogue::Catalogue, area) = area isa Cone && catalogue.collection in INDEXED

# The distance of a position from the middle of an area, in degrees.
function separation(area, ra, dec)
    alpha, delta = rad2deg(area.center.ra), rad2deg(area.center.dec)
    h = sind((dec - delta) / 2)^2 + cosd(dec) * cosd(delta) * sind((ra - alpha) / 2)^2
    return 2 * asind(min(sqrt(h), 1.0))
end

# Whether a position is in an area. A rectangle is one on the plane that touches the sky at
# its middle.
inside(cone::Cone, ra, dec) = separation(cone, ra, dec) <= cone.radius

function inside(box::Box, ra, dec)
    alpha, delta = rad2deg(box.center.ra), rad2deg(box.center.dec)
    towards = sind(delta) * sind(dec) + cosd(delta) * cosd(dec) * cosd(ra - alpha)
    towards > 0 || return false
    x = cosd(dec) * sind(ra - alpha) / towards
    y = (cosd(delta) * sind(dec) - sind(delta) * cosd(dec) * cosd(ra - alpha)) / towards
    return abs(x) <= tand(box.width / 2) && abs(y) <= tand(box.height / 2)
end

# A table of MAST as a result, with whether it was cut short.
function result(found::Result, fields, data; truncated)
    table = VOTable.Table(fields, AbstractVector[data...]; name = "catalog")
    return Result(table; truncated, messages = AstroQuery.messages(found),
                  resources = VOTable.resources(found))
end

everything(found::Result) = [found[j] for j in eachindex(VOTable.fields(found))]

# The rows of a result that are in an area, nearest first and `limit` at most, with their
# distances.
function arrange(found::Result, area, ra, dec; limit, truncated)
    fields = VOTable.fields(found)
    names = [lowercase(f.name) for f in fields]
    function column(name)
        i = findfirst(==(lowercase(name)), names)
        i === nothing && throw(InvalidQuery("the answer lacks the column $name"))
        return found[i]
    end
    east, north = column(ra), column(dec)
    rows = [i for i in eachindex(east) if !ismissing(east[i]) && !ismissing(north[i]) &&
            inside(area, east[i], north[i])]
    dist = Float64[separation(area, east[i], north[i]) for i in rows]
    order = sortperm(dist)[1:min(end, limit)]
    data = Any[dist[order]]
    append!(data, [column[rows[order]] for column in everything(found)])
    distance = VOTable.Field(; name = "dist", datatype = "double", unit = "deg",
                             description = "distance from the middle of the place")
    truncated |= length(rows) > limit
    truncated && @warn "MAST may have more rows than were asked for" maxrec = limit
    return result(found, [distance; fields], data; truncated)
end

# The identifiers of the stars of TIC in a circle that holds an area, and whether there may
# be more than were taken.
function identifiers(mast::Mast, area)
    ra, dec = short(rad2deg(area.center.ra)), short(rad2deg(area.center.dec))
    found = ask(mast, TICCONE, (; ra, dec, radius = short(reach(area))); maxrec = MOSTIDS)
    isempty(found[1]) && return Int[], false
    return Int[v isa Integer ? v : parse(Int, v) for v in found.ID if !ismissing(v)],
           istruncated(found)
end

# A query of a catalogue, of an area or of the whole table.
function search(mast::Mast, catalogue::Catalogue, area; columns, filters, maxrec)
    limit = rowlimit(maxrec)
    chosen = selection(columns, catalogue)
    where = VO.conditions(filters)
    # The rows asked of the service: those wanted, or, when it cannot tell which are in the
    # area, all that it has near it.
    asked, more, ra, dec = limit, false, "", ""
    if area !== nothing
        checkarea(area)
        ra, dec = positions(mast, catalogue)
        chosen = with(chosen, [ra, dec])
        if catalogue.collection == "tic"
            ids, more = identifiers(mast, area)
            pushfirst!(where, "id IN ($(isempty(ids) ? "-1" : join(ids, ", ")))")
            asked = MOSTROWS
        else
            prepend!(where, place(catalogue, area, ra, dec))
            exact(catalogue, area) || (asked = MOSTROWS)
        end
    end
    # A service says that there is more whenever no number of rows is asked, so it always is.
    adql = "SELECT TOP $asked $(selected(chosen)) FROM $(catalogue.table)"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    found = ask(mast, catalogue.collection, adql)
    full = length(found[1]) >= asked
    area === nothing || return arrange(found, area, ra, dec; limit, truncated = more || full)
    full && @warn "MAST may have more rows than were asked for" maxrec = limit
    return result(found, VOTable.fields(found), everything(found); truncated = full)
end

checkwords(::Nothing) = String[]
checkwords(word::AbstractString) = checkwords([word])
function checkwords(words)
    words isa AbstractVector && all(w -> w isa AbstractString && !isempty(strip(w)), words) ||
        throw(InvalidQuery("words are a word or a list of words that are not empty"))
    return String[lowercase(strip(w)) for w in words]
end

"""
    catalogs(mast::Mast; collection, words) -> AstroQuery.Result

The catalogues of MAST, with the columns `catalog` and `title`. Without a `collection`, those
are the collections, such as `"tic"` or `"ps1dr2"`. With one, its tables, under the names
that `catalog` takes, such as `"ps1dr2.dbo.StackObjectView"`.

- `words`: a word, or a list of words, that each have to be in the name or the title of a
  catalogue, whatever the case.

```julia
catalogs(Mast())
catalogs(Mast(); collection = "ps1dr2", words = "stack")
```
"""
function AstroQuery.catalogs(mast::Mast; collection = nothing, words = nothing)
    wanted = checkwords(words)
    names, titles = if collection === nothing
        String[first(c) for c in COLLECTIONS], Union{Missing,String}[last(c) for c in COLLECTIONS]
    else
        name = lowercase(strip(String(collection)))
        any(c -> first(c) == name, COLLECTIONS) || throw(InvalidQuery(
            "not a collection of catalogues of MAST: $(repr(String(collection)))"))
        found = ask(mast, name, "SELECT TOP 1000 table_name, description " *
                    "FROM tap_schema.tables ORDER BY table_name")
        rows = [i for (i, t) in enumerate(found.table_name)
                if !startswith(lowercase(t), "tap_schema.")]
        String["$name.$(found.table_name[i])" for i in rows],
        Union{Missing,String}[found.description[i] for i in rows]
    end
    keep = [all(w -> occursin(w, lowercase("$n $(coalesce(t, ""))")), wanted)
            for (n, t) in zip(names, titles)]
    fields = [VOTable.Field(; name = "catalog", datatype = "char", arraysize = "*"),
              VOTable.Field(; name = "title", datatype = "char", arraysize = "*")]
    return Result(VOTable.Table(fields, AbstractVector[names[keep], titles[keep]];
                                name = "catalogs"))
end

"""
    columns(mast::Mast, catalog) -> AstroQuery.Result

The columns of a catalogue of MAST, such as `"tic"` or `"ps1dr2.dbo.StackObjectView"`, with
their `column`, `unit`, `ucd`, `datatype` and `description`.
"""
function AstroQuery.columns(mast::Mast, catalog)
    catalogue = Catalogue(catalog)
    found = ask(mast, catalogue.collection,
        "SELECT TOP 2000 column_name, unit, ucd, datatype, description " *
        "FROM tap_schema.columns WHERE LOWER(table_name) = " *
        VO.literal(lowercase(catalogue.table)))
    isempty(found[1]) && throw(InvalidQuery(
        "MAST has no table $(repr(catalogue.table)) in $(catalogue.collection)"))
    fields = copy(VOTable.fields(found))
    fields[1] = VOTable.Field(; name = "column", datatype = "char", arraysize = "*")
    return result(found, fields, everything(found); truncated = false)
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
function AstroQuery.queryobject(mast::Mast, name::String; catalog = nothing, mission = nothing,
                                kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    radius = catalog !== nothing ? NEARBY * u"°" : mission !== nothing ? AROUND : RADIUS
    return AstroQuery.queryregion(mast, region(object; radius); catalog, mission, kw...)
end

"""
    query(mast::Mast, target; radius, filters, maxrec) -> AstroQuery.Result

The observations that reach into a circle around `target`, which is an object name or
coordinates. The other keywords are those of a query by name. A column `distance` says how
far each observation is from the target, in arcseconds. MAST has no search of a rectangle of
observations. With a `catalog`, the rows of a catalogue are asked instead, and with a
`mission`, the records of that mission, within 30 arcminutes at most; the column `ang_sep`
then says how far each is, in arcminutes.
"""
function AstroQuery.queryregion(mast::Mast, cone::Cone; catalog = nothing, mission = nothing,
                                columns = :usual, filters = nothing, maxrec = ROWLIMIT)
    checksource(catalog, mission)
    mission === nothing ||
        return search(mast, Mission(mission), cone; columns, filters, maxrec)
    catalog === nothing ||
        return search(mast, Catalogue(catalog), cone; columns, filters, maxrec)
    columns === :usual || throw(InvalidQuery(
        "columns are chosen of a catalogue; a query of observations gives all of them"))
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
    query(mast::Mast, target; radius, catalog, columns, filters, maxrec) -> AstroQuery.Result
    query(mast::Mast, target; width, height, catalog, kw...)

With a `catalog`, the rows of a catalogue in a circle or a rectangle around `target`, which
is an object name or coordinates, the nearest first. A name alone finds those within
10 arcseconds. The column `dist` is the distance of each row from the middle of the place, in
degrees.

```julia
query(Mast(), "M 101"; catalog = "ps1dr2", radius = 0.01u"°", maxrec = 100)
```

- `catalog`: a collection, such as `"tic"`, `"gaiadr3"`, `"ps1dr2"`, `"hsc"` or
  `"skymapperdr4"`, or a table of one, such as `"ps1dr2.dbo.StackObjectView"`, as
  [`catalogs`](@ref AstroQuery.catalogs) lists them.
- `columns`: the columns to select, a name or a list of names, `:usual`, the default, or
  `:all`. The columns of the position are selected besides, as the distance is found from
  them.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers, or a comparison such as `<(16)`.
- `maxrec`: the most rows that are asked for, 50 000 by default. A result with that many is
  returned with a warning, and `istruncated` is then `true`. The service does not sort by
  distance, so these are not necessarily the nearest ones.
"""
function AstroQuery.queryregion(mast::Mast, box::Box; catalog = nothing, mission = nothing,
                                columns = :usual, filters = nothing, maxrec = ROWLIMIT)
    mission === nothing ||
        throw(InvalidQuery("a mission is searched by a circle; give a radius"))
    catalog === nothing &&
        throw(InvalidQuery("MAST has no search of a rectangle of observations; give a radius"))
    return search(mast, Catalogue(catalog), box; columns, filters, maxrec)
end

"""
    query(mast::Mast; filters, maxrec) -> AstroQuery.Result

The observations that meet the `filters`, wherever they are in the sky.

```julia
query(Mast(); filters = ["obs_collection" => "JWST", "t_min" => (59800, 59801)])
```

With a `catalog`, the rows of a catalogue that meet the `filters`, or the first `maxrec` of
them, with the `columns` asked for. With a `mission`, those of the records of a mission.
"""
function AstroQuery.query(mast::Mast; catalog = nothing, mission = nothing, columns = :usual,
                          filters = nothing, maxrec = ROWLIMIT)
    checksource(catalog, mission)
    if mission !== nothing
        isempty(pairsof(filters)) && maxrec == ROWLIMIT && throw(InvalidQuery(
            "a mission has too many records to give all of them; add filters or maxrec"))
        return search(mast, Mission(mission), nothing; columns, filters, maxrec)
    end
    if catalog !== nothing
        isempty(VO.conditions(filters)) && maxrec == ROWLIMIT && throw(InvalidQuery(
            "a catalogue is too large to give all of it; add filters or maxrec"))
        return search(mast, Catalogue(catalog), nothing; columns, filters, maxrec)
    end
    columns === :usual || throw(InvalidQuery(
        "columns are chosen of a catalogue; a query of observations gives all of them"))
    wanted = conditions(filters)
    isempty(wanted) && throw(InvalidQuery(
        "say what to look for, as in filters = \"obs_collection\" => \"JWST\""))
    return ask(mast, "Mast.Caom.Filtered", (; columns = "*", filters = wanted); maxrec)
end

checksource(catalog, mission) = catalog === nothing || mission === nothing ||
    throw(InvalidQuery("ask a catalogue or a mission, not both"))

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

With a `mission`, the files of data sets of that mission are listed: `observations` is then a
result of a query of it, the name of a data set or a vector of them.

Among the columns are `productFilename`, `dataURI`, by which `download` gets a
file, `size` (in bytes), `productType` (such as `"SCIENCE"` or `"PREVIEW"`),
`productSubGroupDescription`, `calib_level` and `dataRights`. Pick rows as of any table:

```julia
files = products(mast, found)
science = files.dataURI[isequal.(files.productType, "SCIENCE")]
```
"""
function AstroQuery.products(mast::Mast, observations; mission = nothing, maxrec = ROWLIMIT)
    mission === nothing ||
        return datafiles(mast, Mission(mission), observations; maxrec)
    ids = obsids(observations)
    isempty(ids) && throw(InvalidQuery("there are no observations to list the files of"))
    return ask(mast, "Mast.Caom.Products", (; obsid = join(ids, ",")); maxrec)
end

# Files

# The request for a file, which MAST names by a URI of its own or by a web address.
function filerequest(mirror, uri, timeout)
    startswith(uri, "mast:") && return Request(
        "GET", rstrip(mirror, '/') * "/api/v0.1/Download/file"; query = (; uri))
    occursin(r"^https?://"i, uri) && return Request("GET", uri; timeout)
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
        download(filerequest(mirror, String(uri), patience(mast)), path; kw...)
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

Of a result of [`imagelist`](@ref AstroQuery.imagelist), each cutout is cut and fetched, and
the FITS files of it are unpacked into `folder`. A file that is there is kept.
"""
Base.download(mast::Mast, uris::AbstractVector{<:AbstractString}, folder::AbstractString; kw...) =
    downloadall(mast, [String(uri) => basenameof(uri) for uri in uris], folder; kw...)

function Base.download(mast::Mast, files::Result, folder::AbstractString; kw...)
    :access_url in propertynames(files) && return downloadcutouts(mast, files, folder; kw...)
    all(in(propertynames(files)), (:dataURI, :productFilename)) ||
        throw(InvalidQuery("the table is not one of products"))
    listed = [String(uri) => String(coalesce(name, basenameof(uri)))
              for (uri, name) in zip(files.dataURI, files.productFilename) if !ismissing(uri)]
    return downloadall(mast, listed, folder; kw...)
end

include("missions.jl")
include("cutouts.jl")

end
