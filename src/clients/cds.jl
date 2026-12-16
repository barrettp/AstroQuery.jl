# Two services of the CDS about the surveys of the sky in HiPS, the tiles that Aladin shows:
# hips2fits, which cuts an image of a place out of one of them, and the MocServer, which knows
# what part of the sky each of some 40,000 sets of data covers. The client is written with the
# public names of AstroQuery only, so that it could be a package of its own.
#
# hips2fits makes the image when it is asked for it by its address. So `imagelist` writes down
# those addresses and fetches nothing, and `download` fetches them. The surveys that it can cut
# are the images that the MocServer lists. The MocServer matches words only as they are
# written, and it is slow to send tens of thousands of records. So the words of a query of a
# place are looked for here, whatever their case, and those of a query of the whole sky are
# sent to the MocServer, in the cases that they are likely to be written in.
module CdsClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VOTable, currenttimeout, imagelist, perform,
    preferred, readjson, region, servers, trymirrors
using Printf: @sprintf
using Unitful: @u_str
using URIs: URIs

export Hips, MocServer

const CUTOUTS = Tuple(row.url for row in servers("hips2fits"; kind = "api"))
const REGISTRY = Tuple(row.url for row in servers("mocserver"; kind = "api"))

# The survey that is asked unless another is chosen.
const SURVEY = "CDS/P/DSS2/red"

# The side of an image that is asked for no size, in degrees.
const SIDE = 0.2

# The pixels along the longer side of an image, unless another number is chosen.
const PIXELS = 300

# The most pixels that hips2fits makes an image of.
const MOSTPIXELS = 50_000_000

# The radius around an object, in degrees, for a query that names none: ten arcseconds.
const RADIUS = 10 / 3600

# The MocServer can take a while to send many records.
const TIMEOUT = 300.0

const FORMATS = ("fits", "jpg", "png")

"""
    MocServer(; mirrors)

The [MocServer](https://alasky.cds.unistra.fr/MocServer/query) of the CDS, which knows what
part of the sky some 40,000 sets of data cover: the catalogues of VizieR, surveys of images
and cubes, and more. `query` finds those that cover a place, or those whose name or title
holds given words:

```julia
using AstroQuery, Unitful

moc = MocServer()
query(moc, "M 31"; type = "image", words = "galex")
query(moc; words = "supernova remnant", type = "catalog", maxrec = 20)
```

The `mirrors` are the addresses of the service, by default the ones that
`servers("mocserver")` lists. Set the preference `mocserver` of AstroQuery to use others.
"""
struct MocServer <: AbstractService
    mirrors::Mirrors
end

MocServer(; mirrors = preferred("mocserver", REGISTRY)) = MocServer(Mirrors(mirrors))

"""
    Hips(; mirrors, registry)

Images cut out of the surveys of the sky in [HiPS](https://aladin.cds.unistra.fr/hips/) by the
[hips2fits](https://alasky.cds.unistra.fr/hips-image-services/hips2fits) service of the CDS,
for any place and size:

```julia
using AstroQuery, Unitful

hips = Hips()
catalogs(hips; words = "2MASS")                   # the surveys that there are
data = imagelist(hips, "M 51"; survey = ["CDS/P/DSS2/red", "CDS/P/2MASS/J"], radius = 0.1u"°")
download(hips, data, "images")                    # one FITS file for each survey
```

The `mirrors` are the addresses of hips2fits, by default the ones that `servers("hips2fits")`
lists, and the `registry` those of the MocServer, which lists the surveys. Set the preferences
`hips2fits` and `mocserver` of AstroQuery to use others.
"""
struct Hips <: AbstractService
    mirrors::Mirrors
    registry::Mirrors
end

Hips(; mirrors = preferred("hips2fits", CUTOUTS), registry = preferred("mocserver", REGISTRY)) =
    Hips(Mirrors(mirrors), Mirrors(registry))

Base.show(io::IO, ::MocServer) = print(io, "MocServer()")
Base.show(io::IO, ::Hips) = print(io, "Hips()")

# The MocServer

# The list that an answer holds, or nothing if it holds none.
function listed(body)
    value = try
        readjson(String(copy(body)))
    catch err
        err isa ArgumentError || rethrow()
        return nothing
    end
    return value isa Vector && all(e -> e isa Dict, value) ? value : nothing
end

# What the MocServer says is wrong, which it says in a page.
function reason(body)
    found = match(r"Error: ([^<]*)", String(copy(body)))
    return found === nothing ? "" : String(strip(found[1]))
end

# The records of the sets of data that a request selects, with the fields that are named.
function records(mirrors::Mirrors, wish, fields; cache = nothing)
    query = [wish; "get" => "record"; "fields" => join(fields, ','); "fmt" => "json"]
    timeout = max(currenttimeout(), TIMEOUT)
    return trymirrors(mirrors) do mirror
        request = cache === nothing ? Request("GET", mirror; query, timeout) :
                  Request("GET", mirror; query, timeout, cache, repeatable = true)
        response = perform(request; check = false,
                           cacheif = r -> r.status == 200 && listed(r.body) !== nothing)
        found = response.status == 200 ? listed(response.body) : nothing
        if found === nothing
            why = reason(response.body)
            throw(RemoteServiceError(string(request.url), response.status,
                isempty(why) ? "the MocServer answered with something that cannot be read" : why))
        end
        found
    end
end

# A value of a record as a text: some fields hold a list.
value(record, name) = text(get(record, name, missing))
text(found::AbstractString) = String(found)
text(found::AbstractVector) = join(string.(found), ", ")
text(::Missing) = missing
text(found) = string(found)

number(::Type{T}, ::Missing) where {T} = missing
number(::Type{T}, found::AbstractString) where {T} = something(tryparse(T, found), missing)

datatype(::Type{Float64}) = "double"
datatype(::Type{Int64}) = "long"
datatype(::Type{String}) = "char"

field(name, T, unit = "") = VOTable.Field(; name, datatype = datatype(T),
    arraysize = T === String ? "*" : "", unit)

# A column, which holds `missing` only where there is nothing.
column(::Type{T}, cells) where {T} = any(ismissing, cells) ?
    convert(Vector{Union{T,Missing}}, cells) : convert(Vector{T}, cells)

function table(name, columns...; truncated = false)
    fields = VOTable.Field[field(c[1], c[2], c[3]) for c in columns]
    values = AbstractVector[column(c[2], c[4]) for c in columns]
    return Result(VOTable.Table(fields, values; name); truncated)
end

# The words of a query, as they are written.
spelled(::Nothing) = String[]
spelled(words::AbstractString) = String.(split(words))

function spelled(words::AbstractVector{<:AbstractString})
    all(w -> !isempty(strip(w)), words) || throw(InvalidQuery("a word cannot be empty"))
    return String[strip(w) for w in words]
end

spelled(words) = throw(InvalidQuery("words are a text or a list of words, not $(repr(words))"))

# Words, in lower case, that each have to be in a text.
wordlist(words) = lowercase.(spelled(words))

# What asks the MocServer for the sets of data with a word, in one of the ways that it is
# likely to be written. The word goes into an expression, so it is checked.
function expression(word)
    occursin(r"^[\p{L}\p{N}._+/:-]+$", word) || throw(InvalidQuery(
        "a word is made of letters, digits and . _ + / : - only: $(repr(word))"))
    cases = unique((word, lowercase(word), uppercase(word), uppercasefirst(lowercase(word))))
    forms = join(("*$w*" for w in cases), ',')
    return "(ID=$forms||obs_title=$forms||client_category=$forms)"
end

function holds(words, texts...)
    whole = lowercase(join(skipmissing(texts), ' '))
    return all(w -> occursin(w, whole), words)
end

function checktype(type)
    type === nothing && return nothing
    name = lowercase(strip(String(type)))
    occursin(r"^[a-z][a-z-]*$", name) ||
        throw(InvalidQuery("a type is one such as \"catalog\", \"image\" or \"cube\""))
    return name
end

function rowlimit(maxrec)
    maxrec === nothing && return typemax(Int)
    maxrec isa Integer && maxrec > 0 ||
        throw(InvalidQuery("maxrec is a positive number of rows, not $(repr(maxrec))"))
    return Int(maxrec)
end

const DATASET = ("ID", "obs_title", "dataproduct_type", "obs_regime", "client_category",
                 "nb_rows")

# The table of the sets of data that a request selects, of which those without the words in
# `wanted` are left out.
function datasets(moc::MocServer, wish; maxrec, wanted = String[])
    limit = rowlimit(maxrec)
    # Words that are looked for here need every record; otherwise the server can stop early.
    isempty(wanted) && limit < typemax(Int) && push!(wish, "MAXREC" => string(limit + 1))
    found = records(moc.mirrors, wish, DATASET)
    isempty(wanted) || filter!(found) do r
        holds(wanted, value(r, "ID"), value(r, "obs_title"), value(r, "client_category"))
    end
    sort!(found; by = r -> coalesce(value(r, "ID"), ""))
    truncated = length(found) > limit
    truncated && @warn "the MocServer has more sets of data than were asked for" maxrec = limit
    truncated && resize!(found, limit)
    texts(name) = [value(r, name) for r in found]
    return table("datasets", ("id", String, "", texts("ID")),
                 ("title", String, "", texts("obs_title")),
                 ("type", String, "", texts("dataproduct_type")),
                 ("regime", String, "", texts("obs_regime")),
                 ("category", String, "", texts("client_category")),
                 ("rows", Int64, "", [number(Int64, value(r, "nb_rows")) for r in found]);
                 truncated)
end

"""
    query(moc::MocServer, name; type, words, intersect, maxrec) -> AstroQuery.Result

The sets of data that cover the object called `name`, which is resolved with
[`resolve`](@ref AstroQuery.resolve), within 10 arcseconds. For another size, give a
`radius` with the name.
"""
function AstroQuery.queryobject(moc::MocServer, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(moc, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(moc::MocServer, target; radius, type, words, intersect, maxrec) -> AstroQuery.Result

The sets of data that cover a circle around `target`, which is an object name or coordinates.
A name is resolved with [`resolve`](@ref AstroQuery.resolve). A rectangle cannot be searched.

- `intersect`: `:overlaps`, the default, for the data that have something in the circle,
  `:covers` for those that have all of it, or `:enclosed` for those that lie within it.
- `type`: only the data of one type, such as `"catalog"`, `"image"` or `"cube"`.
- `words`: a text, or a list of words, that each have to be in the identifier, the title or
  the category, whatever the case.
- `maxrec`: the most rows that are wanted. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

The table has the `id`, `title`, `type`, `regime` (of the spectrum), `category` and, for a
catalogue, the number of `rows` of each, in the order of the `id`. Those of VizieR, such as
`CDS/I/355/gaiadr3`, hold their catalogue in the `id` after `CDS/`.
"""
function AstroQuery.queryregion(moc::MocServer, cone::Cone; type = nothing, words = nothing,
                                intersect = :overlaps, maxrec = nothing)
    how = String(intersect)
    how in ("overlaps", "covers", "enclosed") || throw(InvalidQuery(
        "intersect is :overlaps, :covers or :enclosed, not $(repr(intersect))"))
    wish = ["RA" => @sprintf("%.8f", rad2deg(cone.center.ra)),
            "DEC" => @sprintf("%.8f", rad2deg(cone.center.dec)),
            "SR" => @sprintf("%.8f", cone.radius), "intersect" => how]
    kind = checktype(type)
    kind === nothing || push!(wish, "expr" => "dataproduct_type=$kind")
    return datasets(moc, wish; maxrec, wanted = wordlist(words))
end

AstroQuery.queryregion(::MocServer, ::Box; kw...) =
    throw(InvalidQuery("the MocServer is searched in a circle: give a radius"))

"""
    query(moc::MocServer; type, words, maxrec) -> AstroQuery.Result

The sets of data of a type, or with given words, wherever they are in the sky. The keywords
and the table are those of a query of a place. One of them has to be given.

Here the MocServer looks for the words itself, and only as they are written, in lower case, in
capitals or capitalized: `"galex"` finds `GALEX`, but `"panstarrs"` does not find
`PanSTARRS`.
"""
function AstroQuery.query(moc::MocServer; type = nothing, words = nothing, maxrec = nothing)
    clauses = String[expression(w) for w in spelled(words)]
    kind = checktype(type)
    kind === nothing || push!(clauses, "dataproduct_type=$kind")
    isempty(clauses) && maxrec === nothing && throw(InvalidQuery(
        "there are too many sets of data to list them all; give a type, words or maxrec"))
    expr = isempty(clauses) ? "ID=*" : join(clauses, " && ")
    return datasets(moc, ["expr" => expr]; maxrec)
end

# The surveys

const SURVEYFIELDS = ("ID", "obs_title", "obs_regime", "moc_sky_fraction",
                      "hips_pixel_scale", "em_min", "em_max")

"""
    catalogs(hips::Hips; words, regime) -> AstroQuery.Result

The surveys that images can be cut out of: the `catalog`, which is the name to give as
`survey` to [`imagelist`](@ref), its `title`, the `regime` of the spectrum, the fraction of
the sky that it covers, `coverage`, the `pixelscale` of its finest pixels in degrees, and the
shortest and longest wavelength, `wavemin` and `wavemax`, in metres.

- `words`: a text, or a list of words, that each have to be in the name or the title of a
  survey, whatever the case.
- `regime`: only the surveys of a part of the spectrum, such as `"Optical"`, `"Infrared"`,
  `"UV"`, `"Radio"`, `"X-ray"` or `"Gamma-ray"`.
"""
function AstroQuery.catalogs(hips::Hips; words = nothing, regime = nothing)
    wanted = wordlist(words)
    regime === nothing || regime isa AbstractString ||
        throw(InvalidQuery("a regime is a text, such as \"Optical\""))
    found = records(hips.registry,
                    ["expr" => "dataproduct_type=image && hips_service_url=*"], SURVEYFIELDS;
                    cache = "mocserver")
    filter!(found) do r
        holds(wanted, value(r, "ID"), value(r, "obs_title")) && (regime === nothing ||
            lowercase(coalesce(value(r, "obs_regime"), "")) == lowercase(strip(regime)))
    end
    sort!(found; by = r -> coalesce(value(r, "ID"), ""))
    texts(name) = [value(r, name) for r in found]
    numbers(name) = [number(Float64, value(r, name)) for r in found]
    return table("surveys", ("catalog", String, "", texts("ID")),
                 ("title", String, "", texts("obs_title")),
                 ("regime", String, "", texts("obs_regime")),
                 ("coverage", Float64, "", numbers("moc_sky_fraction")),
                 ("pixelscale", Float64, "deg", numbers("hips_pixel_scale")),
                 ("wavemin", Float64, "m", numbers("em_min")),
                 ("wavemax", Float64, "m", numbers("em_max")))
end

# The addresses of images

function checksurveys(survey)
    surveys = survey isa AbstractString ? [survey] :
              survey isa AbstractVector ? collect(survey) :
              throw(InvalidQuery("a survey is a name, or a list of names: $(repr(survey))"))
    isempty(surveys) && throw(InvalidQuery("give at least one survey"))
    names = String[]
    for name in surveys
        name isa AbstractString || throw(InvalidQuery("a survey is a name: $(repr(name))"))
        found = String(strip(name))
        (isempty(found) || any(iscntrl, found)) && throw(InvalidQuery(
            "not the name of a survey: $(repr(String(name))); `catalogs` lists them"))
        push!(names, found)
    end
    return unique(names)
end

function checkformat(format)
    name = lowercase(String(format))
    name in FORMATS ||
        throw(InvalidQuery("a format is \"fits\", \"jpg\" or \"png\", not $(repr(format))"))
    return name
end

function checkprojection(projection)
    name = uppercase(String(projection))
    occursin(r"^[A-Z]{3}$", name) || throw(InvalidQuery(
        "a projection is the three letters of one of WCS, such as \"TAN\" or \"AIT\""))
    return name
end

# The sides of an image of an area, in degrees: a circle is held by a square of its diameter.
sides(area::Cone) = (2 * area.radius, 2 * area.radius)
sides(area::Box) = (area.width, area.height)

# The pixels across and down of an image whose longer side has `pixels`, so that they are
# square on the sky.
function shape(area, pixels)
    pixels isa Integer && pixels >= 1 ||
        throw(InvalidQuery("the pixels of the longer side are a whole number: $(repr(pixels))"))
    width, height = sides(area)
    longer = max(width, height)
    across, down = (max(1, round(Int, pixels * side / longer)) for side in (width, height))
    widen(across) * down <= MOSTPIXELS || throw(InvalidQuery(
        "an image has $MOSTPIXELS pixels at most, not $across by $down"))
    return across, down
end

function checksize(area, projection)
    width, height = sides(area)
    longer = max(width, height)
    (width > 0 && height > 0 && longer <= 360) ||
        throw(InvalidQuery("an image is up to 360° on a side, not $(width)° by $(height)°"))
    projection == "TAN" && longer >= 180 && throw(InvalidQuery(
        "the TAN projection holds less than 180°; choose another, such as \"AIT\""))
    return longer
end

function address(hips::Hips, area, survey, across, down, format, projection)
    return string(URIs.URI(first(hips.mirrors); query = [
        "hips" => survey,
        "ra" => @sprintf("%.8f", rad2deg(area.center.ra)),
        "dec" => @sprintf("%.8f", rad2deg(area.center.dec)),
        "fov" => @sprintf("%.8f", checksize(area, projection)),
        "width" => string(across), "height" => string(down),
        "projection" => projection, "coordsys" => "icrs", "format" => format]))
end

"""
    imagelist(hips::Hips, target; survey, radius, pixels, format, projection) -> AstroQuery.Result
    imagelist(hips::Hips, target; survey, width, height, pixels, format, projection)

The addresses of images, one for each survey, without fetching them: download them with
[`download`](@ref Base.download(::AstroQuery.Hips, ::AbstractString, ::AbstractString)).

The `target` is an object name or coordinates, as for [`query`](@ref AstroQuery.query); a
name is resolved with [`resolve`](@ref AstroQuery.resolve). The image is a rectangle around
it, as wide and high as `width` and `height`, or a square that holds the circle of the
`radius`. Without any of these it is a square 0.2° on a side. A size needs a unit of angle.

- `survey`: the name of a survey, or a list of them, as
  [`catalogs`](@ref AstroQuery.catalogs) lists them. `"CDS/P/DSS2/red"` is the default.
- `pixels`: the pixels along the longer side, 300 by default. The pixels are square.
- `format`: `"fits"`, the default, or `"jpg"` or `"png"`, which show a color survey in color.
- `projection`: the projection of WCS, `"TAN"` by default, which holds less than 180°; for
  the whole sky choose one such as `"AIT"`.

The table has a row for each survey, with its `survey`, the address as `access_url`, the
`ra`, `dec`, `width` and `height` of the image in degrees, its pixels as `columns` and `rows`,
and its `format`.
"""
function AstroQuery.imagelist(hips::Hips, target; radius = nothing, width = nothing,
                              height = nothing, survey = SURVEY, kw...)
    checksurveys(survey)
    area = radius === nothing && width === nothing && height === nothing ?
           region(target; width = SIDE * u"°", height = SIDE * u"°") :
           region(target; radius, width, height)
    return imagelist(hips, area; survey, kw...)
end

function AstroQuery.imagelist(hips::Hips, area::Union{Cone,Box}; survey = SURVEY,
                              pixels = PIXELS, format = "fits", projection = "TAN")
    surveys = checksurveys(survey)
    kind, plane = checkformat(format), checkprojection(projection)
    across, down = shape(area, pixels)
    urls = [address(hips, area, name, across, down, kind, plane) for name in surveys]
    width, height = sides(area)
    n = length(surveys)
    return table("images", ("survey", String, "", surveys), ("access_url", String, "", urls),
                 ("ra", Float64, "deg", fill(rad2deg(area.center.ra), n)),
                 ("dec", Float64, "deg", fill(rad2deg(area.center.dec), n)),
                 ("width", Float64, "deg", fill(width, n)),
                 ("height", Float64, "deg", fill(height, n)),
                 ("columns", Int64, "", fill(across, n)), ("rows", Int64, "", fill(down, n)),
                 ("format", String, "", fill(kind, n)))
end

# Files

checkaddress(url) = occursin(r"^https?://"i, url) ? String(url) :
    throw(InvalidQuery("not the address of an image: $(repr(String(url)))"))

# The name of the file of a survey: its letters and digits, and `-` in place of the rest.
function savedname(survey::AbstractString, format::AbstractString)
    name = strip(replace(survey, r"[^A-Za-z0-9.+]+" => "-"), ['-', '.'])
    isempty(name) && throw(InvalidQuery("not a name for a file: $(repr(String(survey)))"))
    return name * "." * checkformat(format)
end

"""
    download(hips::Hips, url, path; kw...) -> path

Download an image, an `access_url` of [`imagelist`](@ref), into `path`. It is made when it is
asked for, which can take a while for a large one. A place that the survey does not cover
gives an empty image, and a name that is not a survey an error.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)).
"""
Base.download(hips::Hips, url::AbstractString, path::AbstractString; kw...) =
    download(Request("GET", checkaddress(url); timeout = max(currenttimeout(), 300)), path; kw...)

"""
    download(hips::Hips, images, folder; kw...) -> paths

Download the images of a result of [`imagelist`](@ref) into `folder`, each in a file named
for its survey, such as `CDS-P-DSS2-red.fits`. Two images of one name are refused: download
them to paths of their own.
"""
function Base.download(hips::Hips, images::Result, folder::AbstractString; kw...)
    all(in(propertynames(images)), (:survey, :access_url, :format)) ||
        throw(InvalidQuery("the table is not one of images"))
    found = [(savedname(s, f), checkaddress(u))
             for (s, u, f) in zip(images.survey, images.access_url, images.format)]
    allunique(first.(found)) || throw(InvalidQuery(
        "several images have one name; download them to paths of their own"))
    return String[download(hips, url, joinpath(folder, name); kw...) for (name, url) in found]
end

end # module
