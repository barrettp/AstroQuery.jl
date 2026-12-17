# Queries of the images of IRSA, the NASA/IPAC Infrared Science Archive: the files of its
# imaging surveys and missions, such as 2MASS, WISE, Spitzer, Herschel, SPHEREx and Euclid, that
# cover a place. The client is written with the public names of AstroQuery only, so that it
# could be a package of its own.
#
# They are found with the IVOA protocol Simple Image Access, version 2, which IRSA answers at
# one address for all its collections with the same table of the ObsCore columns. A parameter
# that names a collection that does not exist is not refused but gives no rows, so an answer
# without rows is checked against the list of collections.
module ImagesClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VO, VOTable, collections, currenttimeout, perform,
    preferred, query, region, servers, trymirrors
using Unitful: DimensionError, NoUnits, Quantity, ustrip, @u_str
using URIs: URIs

export IrsaImages

const MIRRORS = Tuple(row.url for row in servers("irsa"; kind = "sia"))

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# A query of a wide place can take a while: the service gives up after five minutes.
const TIMEOUT = 300.0

"""
    IrsaImages(; mirrors)

The images of [IRSA](https://irsa.ipac.caltech.edu/ibe/sia.html), the NASA/IPAC Infrared
Science Archive: the files that its collections of surveys and missions, such as 2MASS, WISE,
Spitzer, Herschel, SPHEREx and Euclid, hold for a place. A query answers with a table of the
files that cover the place, [`collections`](@ref AstroQuery.collections(::AstroQuery.IrsaImages))
lists the collections, and `download` gets the files:

```julia
using AstroQuery, Unitful

images = IrsaImages()
collections(images)
found = query(images, "M 81"; collection = "wise_allwise", format = "image/fits")
download(images, found, "m81")
```

The catalogues of IRSA are those of [`Irsa`](@ref AstroQuery.Irsa).

The `mirrors` are the addresses of the Simple Image Access service of IRSA, by default the one
that `servers("irsa"; kind = "sia")` lists. Set the preference `irsa` of AstroQuery to use
others.
"""
struct IrsaImages <: AbstractService
    mirrors::Mirrors
end

IrsaImages(; mirrors = preferred("irsa", MIRRORS)) = IrsaImages(Mirrors(mirrors))

Base.show(io::IO, images::IrsaImages) = print(io, "IrsaImages(", repr(first(images.mirrors)), ")")

# What a query asks for

# A text for a parameter, which has to be one line.
function checktext(name, value)
    value isa AbstractString || throw(InvalidQuery(
        "$name is a text, not $(repr(value))"))
    clean = String(strip(value))
    (isempty(clean) || any(iscntrl, clean)) && throw(InvalidQuery(
        "$name cannot be empty, nor hold control characters: $(repr(String(value)))"))
    return clean
end

# The words of a list of texts, or one.
words(name, value::AbstractString) = [checktext(name, value)]
words(name, values::Union{Tuple,AbstractVector}) = String[checktext(name, v) for v in values]
words(name, value) = throw(InvalidQuery("$name is a text or a list of texts, not $(repr(value))"))

# The number of an edge of an interval, in `unit`.
function edge(name, unit, x::Quantity)
    value = try
        Float64(ustrip(unit, x))
    catch err
        err isa DimensionError || rethrow()
        throw(InvalidQuery("$name needs values with a unit of $(unit), not $(repr(x))"))
    end
    isnan(value) && throw(InvalidQuery("$name cannot hold NaN"))
    return value
end
function edge(name, unit, x::Real)
    unit == NoUnits || throw(InvalidQuery("$name needs values with a unit of $(unit), not $(repr(x))"))
    isnan(x) && throw(InvalidQuery("$name cannot hold NaN"))
    return Float64(x)
end
edge(name, unit, x) = throw(InvalidQuery("$name is a value or a pair, not $(repr(x))"))

# An interval as the service writes it: one value, or two, the first the lesser.
function interval(name, unit, value)
    edges = value isa Union{Tuple,AbstractVector} ? [edge(name, unit, x) for x in value] :
            [edge(name, unit, value)]
    length(edges) in (1, 2) || throw(InvalidQuery("$name is a value or a pair, not $(repr(value))"))
    length(edges) == 2 && edges[1] > edges[2] && throw(InvalidQuery(
        "$name is a pair of values, the lesser first, not $(repr(value))"))
    return join(string.(edges), " ")
end

# The place, as the service writes it, in degrees.
function place(cone::Cone)
    ra, dec = rad2deg(cone.center.ra), rad2deg(cone.center.dec)
    return "circle $ra $dec $(cone.radius)"
end

# A box is a polygon of its corners.
function place(box::Box)
    numbers = [m.match for m in eachmatch(r"-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?", VO.shape(box))]
    return "polygon " * join(numbers, " ")
end

# The calibration levels: one or several of 0 to 4, as the standard has it.
function levelsof(value)
    levels = value isa Integer ? [value] : value isa Union{Tuple,AbstractVector} ? collect(value) :
             throw(InvalidQuery("calibration is a level or a list of them, not $(repr(value))"))
    all(l -> l isa Integer && 0 <= l <= 4, levels) && !isempty(levels) || throw(InvalidQuery(
        "calibration is a level from 0 to 4, or a list of them, not $(repr(value))"))
    return string.(levels)
end

# The parameters of a query, in the order that they are written.
function parameters(position, collection, calibration, band, exposure, time, instrument,
                    facility, target, format, maxrec)
    asked = Pair{String,String}[]
    position === nothing || push!(asked, "POS" => place(position))
    collection === nothing || append!(asked, "COLLECTION" .=> words("collection", collection))
    calibration === nothing || append!(asked, "CALIB" .=> levelsof(calibration))
    band === nothing || push!(asked, "BAND" => interval("band", u"m", band))
    exposure === nothing || push!(asked, "EXPTIME" => interval("exposure", u"s", exposure))
    time === nothing || push!(asked, "TIME" => interval("time", NoUnits, time))
    instrument === nothing || append!(asked, "INSTRUMENT" .=> words("instrument", instrument))
    facility === nothing || append!(asked, "FACILITY" .=> words("facility", facility))
    target === nothing || append!(asked, "TARGET" .=> words("target", target))
    format === nothing || append!(asked, "FORMAT" .=> words("format", format))
    if maxrec !== nothing
        maxrec isa Integer && maxrec >= 0 || throw(InvalidQuery(
            "maxrec is a number of rows, not $(repr(maxrec))"))
        push!(asked, "MAXREC" => string(maxrec))
    end
    return asked
end

# What the service says where it refuses a query: the message without its prefix.
function reason(message)
    return String(strip(replace(message, r"^\s*UsageFault:\s*(?:BAD_REQUEST:\s*)?" => "")))
end

# Ask a mirror, and read the table of files.
function ask(images::IrsaImages, asked, maxrec)
    return trymirrors(images.mirrors) do mirror
        request = Request("GET", mirror; query = asked, cache = "irsaimages",
                          timeout = max(currenttimeout(), TIMEOUT), repeatable = true)
        response = perform(request; check = false,
                           cacheif = r -> r.status == 200 && VO.status(r).state in (:ok, :overflow))
        said = VO.status(response)
        said.state === :error && response.status in (200, 400) &&
            throw(InvalidQuery(reason(said.message)))
        response.status == 200 || throw(RemoteServiceError(string(request.url), response.status,
            "the service answered with a status of $(response.status)"))
        unreadable(why) = throw(VO.failure(request, response, why))
        said.state in (:ok, :overflow) || unreadable("is not a result")
        tables = try
            VOTable.read(response.body)
        catch err
            err isa VOTable.FormatError || rethrow()
            unreadable("cannot be read")
        end
        length(tables) == 1 || unreadable("does not hold one table")
        table = only(tables)
        truncated = said.state === :overflow && (maxrec == 0 || rows(Result(table)) > 0)
        truncated && @warn "the service cut the result short" maxrec
        return Result(table; truncated)
    end
end

# The number of rows of a table of results.
rows(found::Result) = isempty(propertynames(found)) ? 0 :
                       length(getproperty(found, first(propertynames(found))))

# The collections of the service, to be checked against where a query gave nothing.
function checkcollections(images::IrsaImages, names)
    known = Set(collections(images).collection)
    unknown = [n for n in names if !(n in known)]
    isempty(unknown) || throw(InvalidQuery(
        "no collection $(join(repr.(unknown), ", ")); collections lists them"))
    return nothing
end

function search(images::IrsaImages, position; collection = nothing, calibration = nothing,
                band = nothing, exposure = nothing, time = nothing, instrument = nothing,
                facility = nothing, target = nothing, format = nothing, maxrec = nothing)
    asked = parameters(position, collection, calibration, band, exposure, time, instrument,
                       facility, target, format, maxrec)
    found = ask(images, asked, maxrec)
    # A name that no collection has gives no rows, as does a place without images.
    if rows(found) == 0 && collection !== nothing
        checkcollections(images, words("collection", collection))
    end
    return found
end

"""
    query(images::IrsaImages, target; radius, collection, calibration, band, exposure, time,
          instrument, facility, target, format, maxrec) -> AstroQuery.Result
    query(images::IrsaImages, target; width, height, kw...)

The files that cover a circle or a rectangle around `target`, which is an object name or
coordinates. A name is resolved with [`resolve`](@ref AstroQuery.resolve), and, without a
`radius`, the circle is of 10 arcseconds. The files are all the products of the collections:
calibrated images, their masks, coverage and uncertainty maps, and tables.

The columns are those of the ObsCore standard, the same for all collections. Those to look
at are `obs_collection`, `facility_name`, `instrument_name`, `energy_bandpassname`,
`dataproduct_subtype`, `calib_level`, `access_url` and `access_format`, the energy range
`em_min` and `em_max` (m), the times `t_min` and `t_max` (MJD), the exposure `t_exptime` (s),
the footprint `s_region`, and `access_estsize` (kB).

The keywords limit the files:

- `collection`: a collection or a list of them, as [`collections`](@ref) lists. A query of
  a place of the whole sky without one takes a long time.
- `calibration`: a calibration level or a list of them, from 0 (raw) to 4.
- `band`: the wavelength, a length or a `(from, to)` pair of lengths: the files that cover it.
- `exposure`: the exposure time, a time or a pair of times.
- `time`: when it was observed, an MJD or a `(from, to)` pair of them.
- `instrument`, `facility`, `target`: the name, or a list of names, as the table gives them.
- `format`: the type of the file, such as `"image/fits"`.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

```julia
query(IrsaImages(), "M 81"; collection = ["wise_allwise", "twomass_allsky"],
      band = (2e-6u"m", 5e-6u"m"), format = "image/fits")
```

A collection that does not exist throws an [`InvalidQuery`](@ref AstroQuery.InvalidQuery), as
does a value that the service cannot read.
"""
function AstroQuery.queryobject(images::IrsaImages, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(images, region(object; radius = RADIUS * u"°"); kw...)
end

function AstroQuery.queryregion(images::IrsaImages, area::Union{Cone,Box}; kw...)
    return search(images, area; kw...)
end

"""
    query(images::IrsaImages; collection, calibration, band, exposure, time, instrument,
          facility, target, format, maxrec) -> AstroQuery.Result

The files that meet the limits, wherever they are in the sky. A query needs at least one
limit, and the archive holds nearly a billion records, so give a `collection`, or a `maxrec`
that is not large.
"""
function AstroQuery.query(images::IrsaImages; kw...)
    any(!isnothing, (get(kw, k, nothing) for k in (:collection, :instrument, :facility, :target,
                                                   :time, :calibration, :band, :exposure))) ||
        throw(InvalidQuery("a query without a place needs a limit, such as a collection"))
    return search(images, nothing; kw...)
end

"""
    collections(images::IrsaImages) -> AstroQuery.Result

The collections of images that IRSA holds, with the columns `collection`, which the keyword
`collection` of a query takes, a `description` and the address of its `documentation`.
"""
function AstroQuery.collections(images::IrsaImages)
    found = trymirrors(images.mirrors) do mirror
        address = string(URIs.URI(URIs.URI(mirror); path = "/include/SIA2_collection_info.tsv",
                                  query = ""))
        request = Request("GET", address; cache = "irsaimages", repeatable = true,
                          timeout = max(currenttimeout(), 60.0))
        response = perform(request; check = false, cacheif = r -> r.status == 200)
        response.status == 200 || throw(RemoteServiceError(address, response.status,
            "the service answered with a status of $(response.status)"))
        return String(copy(response.body))
    end
    lines = [split(rstrip(line, '\r'), '\t') for line in split(found, '\n') if !isempty(strip(line))]
    (isempty(lines) || length(lines[1]) < 3 || !startswith(lines[1][1], "SIA2")) &&
        throw(RemoteServiceError(first(images.mirrors), 200, "the list of collections cannot be read"))
    cells = [length(l) >= 3 ? l : [l; fill("", 3 - length(l))] for l in lines[2:end]]
    names = String[String(strip(c[1])) for c in cells]
    fields = [VOTable.Field(; name = n, datatype = "char", arraysize = "*") for n in
              ("collection", "description", "documentation")]
    values = AbstractVector[names, String[String(strip(c[2])) for c in cells],
                            String[String(strip(c[3])) for c in cells]]
    return Result(VOTable.Table(fields, values; name = "collections"))
end

# Files

checkaddress(url) = occursin(r"^https?://"i, url) ? String(url) :
    throw(InvalidQuery("not the address of a file of IRSA: $(repr(String(url)))"))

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
    download(images::IrsaImages, url, path; kw...) -> path

Download a file of IRSA, such as an `access_url` of a query, into `path`.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, and a download that stopped is taken up again.
"""
Base.download(images::IrsaImages, url::AbstractString, path::AbstractString; kw...) =
    download(Request("GET", checkaddress(url); timeout = max(currenttimeout(), TIMEOUT)), path;
             kw...)

"""
    download(images::IrsaImages, data, folder; kw...) -> paths

Download several files into `folder`, each under its own name: `data` is a vector of
addresses, or a result of a query, of which everything is got, so limit it first, as by the
`format`; the files of a mosaic can be large, and `access_estsize` (kB) says how much. What
is listed twice is got once, and two files of one name are refused.
"""
function Base.download(images::IrsaImages, urls::AbstractVector{<:AbstractString},
                       folder::AbstractString; kw...)
    addresses = unique(map(checkaddress, urls))
    saved = map(savedname, addresses)
    allunique(saved) || throw(InvalidQuery(
        "several have one name; download them to paths of their own"))
    return String[download(images, url, joinpath(folder, name); kw...)
                  for (url, name) in zip(addresses, saved)]
end

function Base.download(images::IrsaImages, data::Result, folder::AbstractString; kw...)
    :access_url in propertynames(data) ||
        throw(InvalidQuery("the table is not one of files of IRSA"))
    return download(images, String[url for url in data.access_url if !ismissing(url)], folder;
                    kw...)
end

end # module
