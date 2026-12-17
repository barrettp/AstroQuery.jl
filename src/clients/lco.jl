# Queries of the archive of Las Cumbres Observatory (LCO): the images and spectra that its
# network of telescopes took, and their files. The client is written with the public names of
# AstroQuery only, so that it could be a package of its own.
#
# The archive is a REST service that lists frames, with the filters of its web page. It gives
# only the public frames to those who do not log in, and there is no login here. Some of its
# answers are cut short for them: a page has at most 100 frames, and only the first ten
# thousand of a list can be had. Its count of a list that is cut by place is a guess, so a
# list is read to its end, not by its count. The address of a file is signed by the archive and
# runs out in two days, so a file is downloaded with a fresh address, which is asked for first.
module LcoClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VOTable, currenttimeout, perform, preferred, readjson,
    resolve, servers, trymirrors
using Dates: Dates, Date, DateTime

export Lco

const MIRRORS = Tuple(row.url for row in servers("lco"; kind = "api"))

# The most frames of a page, and of a list, that the archive gives to someone who has not
# logged in.
const PAGE = 100
const LARGEST = 10_000

const TIMEOUT = 120.0

# The number of corners of the polygon that stands for a circle.
const CORNERS = 32

"""
    Lco(; mirrors)

The archive of [Las Cumbres Observatory](https://lco.global/) (LCO), which keeps the frames of
its network of telescopes, 0.4 m to 2 m, at seven sites. `query` finds frames by the place
that they cover, the time, the telescope and the instrument; `download` gets their files:

```julia
using AstroQuery, Unitful

lco = Lco()
frames = query(lco, "M 31"; level = 91, calibrations = false)
download(lco, frames.id[1:2], "lco")
```

Only public frames can be had, as there is no login: those that are older than the
proprietary period of their proposal, a year in most cases, and all calibrations. A file is
a FITS file, compressed in tiles (`.fits.fz`).

The `mirrors` are the addresses of the archive, by default the one that `servers("lco")`
lists. Set the preference `lco` of AstroQuery to use another.
"""
struct Lco <: AbstractService
    mirrors::Mirrors
end

Lco(; mirrors = preferred("lco", MIRRORS)) = Lco(Mirrors(mirrors))

Base.show(io::IO, lco::Lco) = print(io, "Lco(", repr(first(lco.mirrors)), ")")

# Asking

# What the archive answered, as a text, or the error that its status means.
function ask(lco::Lco, path, parameters = Pair{String,String}[])
    return trymirrors(lco.mirrors) do mirror
        request = Request("GET", rstrip(mirror, '/') * "/" * path; query = parameters,
                          headers = ["Accept" => "application/json"],
                          timeout = max(currenttimeout(), TIMEOUT), repeatable = true)
        response = perform(request; check = false)
        text = String(copy(response.body))
        response.status == 200 && return text
        why = reason(text)
        response.status == 404 && throw(InvalidQuery("the archive has no $path"))
        response.status == 400 && throw(InvalidQuery(why))
        throw(RemoteServiceError(string(request.url), response.status, why))
    end
end

# The note that a refusal carries: a text, a list of texts, or a text for each parameter.
function reason(text)
    value = try
        readjson(text)
    catch err
        err isa ArgumentError || rethrow()
        return "the archive answered with an error"
    end
    parts(v::AbstractString) = [String(v)]
    parts(v::AbstractVector) = reduce(vcat, parts.(v); init = String[])
    parts(v::AbstractDict) = reduce(vcat, [map(s -> "$k: $s", parts(x)) for (k, x) in v];
                                    init = String[])
    parts(v) = String[]
    said = parts(value)
    return isempty(said) ? "the archive answered with an error" : join(said, "; ")
end

function document(text, what)
    try
        return readjson(text)
    catch err
        err isa ArgumentError || rethrow()
        throw(RemoteServiceError(what, 200, "the archive answered with something unreadable"))
    end
end

# The parts of a query

function word(what, value)
    value isa Union{AbstractString,Symbol} || throw(InvalidQuery(
        "$what is a text, not $(repr(value))"))
    text = strip(String(value))
    (isempty(text) || any(iscntrl, text)) && throw(InvalidQuery(
        "$what cannot be empty or hold control characters"))
    return text
end

# A moment as the archive reads it.
moment(what, ::Nothing) = nothing
moment(what, day::Date) = Dates.format(day, "yyyy-mm-dd")
moment(what, time::DateTime) = Dates.format(time, "yyyy-mm-dd\\THH:MM:SS.sss") * "Z"
function moment(what, text::AbstractString)
    clean = strip(text)
    occursin(r"^\d{4}-\d\d-\d\d(T\d\d:\d\d(:\d\d(\.\d+)?)?Z?)?$", clean) ||
        throw(InvalidQuery("$what is a Date, a DateTime or a text such as " *
                           "\"2026-12-01\" or \"2026-12-01T06:30:00Z\", not $(repr(text))"))
    return String(clean)
end
moment(what, other) = throw(InvalidQuery("$what is a Date, a DateTime or a text, not $(repr(other))"))

function selection(; start, stop, instrument, site, telescope, proposal, target, filter, type,
                   level, calibrations)
    pairs = Pair{String,String}[]
    add(name, value) = value === nothing || push!(pairs, name => value)
    add("start", moment("start", start))
    add("end", moment("stop", stop))
    for (name, what, value) in (("instrument_id", "instrument", instrument),
                                ("site_id", "site", site),
                                ("telescope_id", "telescope", telescope),
                                ("proposal_id", "proposal", proposal),
                                ("target_name", "target", target),
                                ("primary_optical_element", "filter", filter),
                                ("configuration_type", "type", type))
        value === nothing || add(name, word(what, value))
    end
    if level !== nothing
        level isa Integer && level >= 0 || throw(InvalidQuery(
            "level is a whole number such as 0 or 91, not $(repr(level))"))
        add("reduction_level", string(level))
    end
    calibrations isa Bool || throw(InvalidQuery(
        "calibrations is true or false, not $(repr(calibrations))"))
    calibrations || add("exclude_calibrations", "true")
    return pairs
end

# The geometry of a region, as the archive reads it.

degrees(x) = rad2deg(x)

# A longitude in degrees, from -180 to 180, as the archive keeps its footprints.
function longitude(ra)
    x = mod(degrees(ra), 360)
    return x > 180 ? x - 360 : x
end

# The corners of a polygon, as a text. A region has to be on one side of the longitude 180° and
# short of the poles, as the archive reads a polygon as a flat shape.
function polygon(corners)
    lons = [longitude(ra) for (ra, _) in corners]
    lats = [degrees(dec) for (_, dec) in corners]
    maximum(lons) - minimum(lons) < 180 || throw(InvalidQuery(
        "the region reaches across the right ascension of 12 hours, or a pole; ask for it in pieces"))
    all(abs.(lats) .< 90) || throw(InvalidQuery("the region reaches a pole; ask for it in pieces"))
    ring = [corners; corners[1:1]]
    return "POLYGON((" * join(("$(round(longitude(ra); digits = 6)) $(round(degrees(dec); digits = 6))"
                               for (ra, dec) in ring), ", ") * "))"
end

# The point at the angle `bearing` from north and the distance `far` from (ra, dec), in radians.
function offset(ra, dec, far, bearing)
    sd, cd = sincos(dec)
    sf, cf = sincos(far)
    sb, cb = sincos(bearing)
    dec2 = asin(sd * cf + cd * sf * cb)
    ra2 = ra + atan(sb * sf * cd, cf - sd * sin(dec2))
    return ra2, dec2
end

function geometry(area::Cone)
    ra, dec, far = area.center.ra, area.center.dec, deg2rad(area.radius)
    return polygon([offset(ra, dec, far, 2π * (k - 1) / CORNERS) for k in 1:CORNERS])
end

function geometry(area::Box)
    area.width < 180 && area.height < 180 || throw(InvalidQuery(
        "a box must be less than 180° wide and high"))
    ra, dec = area.center.ra, area.center.dec
    s, c = sincos(dec)
    x, y = tand(area.width / 2), tand(area.height / 2)
    corner(east, north) = begin
        along = c - north * y * s
        return ra + atan(east * x, along), atan(s + north * y * c, hypot(east * x, along))
    end
    return polygon([corner(1, -1), corner(-1, -1), corner(-1, 1), corner(1, 1)])
end

geometry(coords) = "POINT($(round(mod(degrees(coords.ra), 360); digits = 6)) " *
                   "$(round(degrees(coords.dec); digits = 6)))"

# Frames

# The centre of the footprint of a frame, in degrees, or `missing` for a frame that has none.
function centre(area)
    ring = area isa AbstractDict ? get(area, "coordinates", nothing) : nothing
    ring isa AbstractVector && !isempty(ring) && ring[1] isa AbstractVector || return missing, missing
    points = [p for p in ring[1] if p isa AbstractVector && length(p) >= 2 &&
              p[1] isa Real && p[2] isa Real]
    length(points) > 1 || return missing, missing
    # The last corner is the first again.
    points = points[1:end-1]
    x = sum(cosd(p[2]) * cosd(p[1]) for p in points)
    y = sum(cosd(p[2]) * sind(p[1]) for p in points)
    z = sum(sind(p[2]) for p in points)
    return mod(rad2deg(atan(y, x)), 360), rad2deg(atan(z, hypot(x, y)))
end

text(value) = value isa AbstractString ? String(value) : missing
number(value) = value isa Real ? Float64(value) : missing
whole(value) = value isa Integer ? Int(value) : missing

# The UTC time of a frame, as a text with milliseconds, and as a modified Julian date.
function moments(value)
    value isa AbstractString || return missing, missing
    m = match(r"^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.(\d+))?", value)
    m === nothing && return missing, missing
    milli = m[7] === nothing ? 0 : parse(Int, rpad(m[7], 3, '0')[1:3])
    time = try
        DateTime(parse.(Int, m.captures[1:6])..., milli)
    catch err
        err isa ArgumentError || rethrow()
        return missing, missing
    end
    return Dates.format(time, "yyyy-mm-dd\\THH:MM:SS.sss"), Dates.datetime2julian(time) - 2400000.5
end

function frames(rows)
    n = length(rows)
    column(f, T) = T[f(r) for r in rows]
    field(key) = [get(r, key, missing) for r in rows]
    when = [moments(get(r, "observation_date", missing)) for r in rows]
    place = [centre(get(r, "area", missing)) for r in rows]
    # The day that a frame became public, whatever the time of day.
    public = [(d = get(r, "public_date", missing); d isa AbstractString && length(d) >= 10 ?
               String(d[1:10]) : missing) for r in rows]
    present(values) = any(ismissing, values) ? values : collect(nonmissingtype(eltype(values)), values)
    return [
        ("id", "long", "") => Int[r["id"] for r in rows],
        ("basename", "char", "") => String[string(r["basename"]) for r in rows],
        ("time", "char", "") => present(Union{Missing,String}[w[1] for w in when]),
        ("mjd", "double", "d") => present(Union{Missing,Float64}[w[2] for w in when]),
        ("ra", "double", "deg") => present(Union{Missing,Float64}[w[1] for w in place]),
        ("dec", "double", "deg") => present(Union{Missing,Float64}[w[2] for w in place]),
        ("target", "char", "") => present(Union{Missing,String}[text(v) for v in field("target_name")]),
        ("instrument", "char", "") => present(Union{Missing,String}[text(v) for v in field("instrument_id")]),
        ("site", "char", "") => present(Union{Missing,String}[text(v) for v in field("site_id")]),
        ("telescope", "char", "") => present(Union{Missing,String}[text(v) for v in field("telescope_id")]),
        ("filter", "char", "") => present(Union{Missing,String}[text(v) for v in field("primary_optical_element")]),
        ("type", "char", "") => present(Union{Missing,String}[text(v) for v in field("configuration_type")]),
        ("exposure", "double", "s") => present(Union{Missing,Float64}[number(v) for v in field("exposure_time")]),
        ("level", "int", "") => present(Union{Missing,Int}[whole(v) for v in field("reduction_level")]),
        ("proposal", "char", "") => present(Union{Missing,String}[text(v) for v in field("proposal_id")]),
        ("public", "char", "") => present(Union{Missing,String}[p for p in public]),
        ("observation", "long", "") => present(Union{Missing,Int}[whole(v) for v in field("observation_id")]),
        ("request", "long", "") => present(Union{Missing,Int}[whole(v) for v in field("request_id")]),
        ("filename", "char", "") => present(Union{Missing,String}[text(v) for v in field("filename")]),
        ("url", "char", "") => present(Union{Missing,String}[text(v) for v in field("url")])]
end

function table(rows)
    columns = frames(rows)
    fields = VOTable.Field[VOTable.Field(; name, datatype, unit,
                                         arraysize = datatype == "char" ? "*" : "")
                           for ((name, datatype, unit), _) in columns]
    return VOTable.Table(fields, AbstractVector[last(c) for c in columns]; name = "frames")
end

# The frames that the archive lists for `parameters`, up to `maxrec`. The archive's count of
# a list that is cut by place is a guess, and its link to the next page is then missing, so a
# list ends with a page that is not full.
function list(lco::Lco, parameters, maxrec)
    maxrec === nothing && (maxrec = 1000)
    maxrec isa Integer && 0 < maxrec <= LARGEST || throw(InvalidQuery(
        "maxrec is a whole number from 1 to $LARGEST, as the archive gives no more to those " *
        "who have not logged in; not $(repr(maxrec))"))
    rows = Dict{String,Any}[]
    more = false
    while length(rows) < maxrec
        page = document(ask(lco, "frames/", [parameters; "limit" => string(PAGE);
                                             "offset" => string(length(rows))]), "frames/")
        results = page isa AbstractDict ? get(page, "results", nothing) : nothing
        results isa AbstractVector || throw(RemoteServiceError("frames/", 200,
            "the archive answered with something that is not a list of frames"))
        for r in results
            r isa AbstractDict && haskey(r, "id") && haskey(r, "basename") ||
                throw(RemoteServiceError("frames/", 200, "the archive listed something that " *
                                                          "is not a frame"))
        end
        room = maxrec - length(rows)
        append!(rows, results[1:min(length(results), room)])
        # A page that is not full ends the list. Where the page is full and has what was
        # asked for, the archive says if there is more, or guesses so.
        full = length(results) == PAGE
        if length(rows) >= maxrec
            more = length(results) > room || (full &&
                   (get(page, "next", nothing) isa AbstractString ||
                    get(page, "count_estimated", false) === true))
        end
        full || break
    end
    result = Result(table(rows); truncated = more)
    more && @warn "the result was cut short at maxrec; ask for more, or narrow the query" maxrec
    return result
end

"""
    query(lco::Lco, name; level, calibrations, start, stop, instrument, site, telescope,
          proposal, target, filter, type, oldest, maxrec) -> AstroQuery.Result

The frames that cover an object, which `name` is the name of and is resolved with
[`resolve`](@ref AstroQuery.resolve), the newest first. A frame is the whole field of a
camera, often a degree across, so the object is somewhere in it; `ra` and `dec` are the
middle of the field.

```julia
query(Lco(), "M 31"; level = 91, calibrations = false, start = "2024-01-01")
```

The keywords, which all narrow what is found, are:

- `level`: how much the frame was processed: `0` for raw frames, `91` for those that the
  pipeline calibrated, and `11` and `92` for some instruments. All, by default.
- `calibrations`: `false` leaves out bias, dark, flat and arc frames, and those that the
  telescope took for its focus and guiding. Not by default.
- `start`, `stop`: when the frame was taken (UTC), each a `Date`, a `DateTime` or a text such as
  `"2026-12-01"` or `"2026-12-01T06:30:00Z"`. A day is the start of that day.
- `instrument` (such as `"sq30"`), `site` (`"ogg"`, `"coj"`, `"lsc"`, `"cpt"`, `"elp"`,
  `"tfn"` or `"tlv"`), `telescope` (`"0m4b"`, `"1m0a"`, `"2m0a"`), `proposal`, `filter` (the
  optical element, such as `"V"` or `"rp"`) and `type` (what the frame is for: `"EXPOSE"`,
  `"SKYFLAT"`, `"BIAS"`, `"GUIDE"`, ...): the archive keeps the case of these, and lists them
  in lower case or capitals as the example says.
- `target`: the name that the observer gave the target, as it is in the header, whatever its
  case.
- `oldest`: the oldest first, if `true`.
- `maxrec`: the most frames to give, from 1 to $LARGEST, 1000 by default. A result that was
  cut short is returned with a warning, and `istruncated` is then `true`.

The archive does not say how many frames match, so none is told. The `url` of a frame is
signed and runs out in two days; `download` asks for a new one.
"""
function AstroQuery.queryobject(lco::Lco, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return covering(lco, "covers" => geometry(resolve(object)); kw...)
end

function covering(lco::Lco, area; start = nothing, stop = nothing, instrument = nothing,
                  site = nothing, telescope = nothing, proposal = nothing, target = nothing,
                  filter = nothing, type = nothing, level = nothing, calibrations = true,
                  oldest = false, maxrec = nothing)
    parameters = selection(; start, stop, instrument, site, telescope, proposal, target,
                           filter, type, level, calibrations)
    area === nothing || push!(parameters, area)
    oldest isa Bool || throw(InvalidQuery("oldest is true or false, not $(repr(oldest))"))
    oldest && push!(parameters, "ordering" => "observation_date")
    return list(lco, parameters, maxrec)
end

"""
    query(lco::Lco, target; radius, kw...) -> AstroQuery.Result
    query(lco::Lco, target; width, height, kw...)

The frames that overlap a circle or a rectangle around `target`, an object name or
coordinates. The circle is read as a polygon of 32 corners. A region has to be less than
180° across, to be short of the poles and not to reach across the right ascension of 12
hours. The other keywords are those of a query of an object.

```julia
query(Lco(), "47 Tuc"; radius = 0.5u"°", site = "cpt", level = 91)
```
"""
function AstroQuery.queryregion(lco::Lco, area::Union{Cone,Box}; kw...)
    return covering(lco, "intersects" => geometry(area); kw...)
end

"""
    query(lco::Lco; kw...) -> AstroQuery.Result

The frames wherever they are in the sky, newest first: all of them, or those that the
keywords of a query of an object allow. The archive has tens of millions of frames, so a query
needs one of them, or a `maxrec`.

```julia
query(Lco(); site = "ogg", instrument = "en06", level = 91, start = "2026-12-01", maxrec = 50)
```
"""
function AstroQuery.query(lco::Lco; kw...)
    wanted = (:start, :stop, :instrument, :site, :telescope, :proposal, :target, :filter, :type,
              :level, :maxrec)
    any(k -> k in wanted && kw[k] !== nothing, keys(kw)) || throw(InvalidQuery(
        "the archive is too large to give all of its frames; add a keyword such as start, " *
        "instrument or maxrec"))
    return covering(lco, nothing; kw...)
end

# Files

# The address and the name of the file of a frame, from the archive, with a fresh signature.
function record(lco::Lco, id::Integer)
    id > 0 || throw(InvalidQuery("not the id of a frame: $id"))
    value = document(ask(lco, "frames/$id/"), "frames/$id/")
    url = value isa AbstractDict ? get(value, "url", nothing) : nothing
    name = value isa AbstractDict ? get(value, "filename", nothing) : nothing
    url isa AbstractString && name isa AbstractString || throw(RemoteServiceError(
        "frames/$id/", 200, "the archive gave no file for the frame $id"))
    occursin(r"^[A-Za-z0-9_][A-Za-z0-9_.-]*$", name) || throw(RemoteServiceError(
        "frames/$id/", 200, "the archive gave an odd file name: $(repr(name))"))
    startswith(url, "https://") || throw(RemoteServiceError(
        "frames/$id/", 200, "the archive gave an address that is not https"))
    return String(url), String(name)
end

"""
    download(lco::Lco, id::Integer, path; overwrite, kw...) -> path

Download the file of the frame with this `id` into `path`. The address of the file is asked
for first, as one that a query gave may have run out.

The other keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, unless `overwrite` is true.
"""
function Base.download(lco::Lco, id::Integer, path::AbstractString; overwrite::Bool = false, kw...)
    path = String(path)
    !overwrite && isfile(path) && return path
    url, _ = record(lco, id)
    download(Request("GET", url), path; kw..., overwrite)
    return path
end

"""
    download(lco::Lco, frames, folder; kw...) -> paths

Download several files into `folder`, each under its own name: `frames` is a result of a query,
or a vector of ids. What is listed twice is got once.
"""
function Base.download(lco::Lco, ids::AbstractVector{<:Integer}, folder::AbstractString; kw...)
    wanted = unique(Int[i for i in ids])
    isempty(wanted) && return String[]
    mkpath(folder)
    paths = String[]
    for id in wanted
        _, name = record(lco, id)
        push!(paths, download(lco, id, joinpath(folder, name); kw...))
    end
    return paths
end

function Base.download(lco::Lco, data::Result, folder::AbstractString; kw...)
    :id in propertynames(data) || throw(InvalidQuery(
        "the table has no column id, the ids of the frames of the archive"))
    return download(lco, Int[i for i in data.id if !ismissing(i)], folder; kw...)
end

end # module
