# Images from SkyView: the sky in some 220 surveys, from gamma rays to radio, cut out and
# resampled by SkyView into an image of the place and the size that is asked for. The client
# is written with the public names of AstroQuery only, so that it could be a package of its
# own.
#
# SkyView is a form of the web, which makes the image when it is asked for it by the address
# that the form builds. So `imagelist` writes down those addresses and fetches nothing, and
# `download` fetches them. The surveys are listed by reading the form itself.
module SkyViewClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VOTable, currenttimeout, imagelist, perform,
    preferred, region, servers, trymirrors
using Unitful: @u_str
using URIs: URIs

export SkyView

const MIRRORS = Tuple(row.url for row in servers("skyview"; kind = "web"))

# The survey that is asked unless another is chosen.
const SURVEY = "DSS"

# The side of an image that is asked for no size, in degrees.
const SIDE = 0.2

# The pixels along a side of an image, unless another number is chosen.
const PIXELS = 300

# The most pixels along a side that an address may ask for.
const MOSTPIXELS = 10_000

"""
    SkyView(; mirrors)

The client of [SkyView](https://skyview.gsfc.nasa.gov/), the images of the sky in many
surveys, which it cuts out of them for any place and size.

```julia
sky = SkyView()
catalogs(sky; words = "2MASS")                    # the surveys that it has
data = imagelist(sky, "M 51"; survey = ["DSS", "2MASS-J"], radius = 0.1u"°")
download(sky, data, "images")                     # one FITS file for each survey
```

The `mirrors` are the addresses of SkyView, by default the ones that `servers("skyview")`
lists. Set the preference `skyview` of AstroQuery to use others.
"""
struct SkyView <: AbstractService
    mirrors::Mirrors
end

SkyView(; mirrors = preferred("skyview", MIRRORS)) = SkyView(Mirrors(mirrors))

Base.show(io::IO, ::SkyView) = print(io, "SkyView()")

# The surveys

# What a form holds in text, in its own words for the characters that a tag cannot hold.
function plain(text::AbstractString)
    text = replace(text, "&lt;" => "<", "&gt;" => ">", "&quot;" => "\"", "&#39;" => "'",
                   "&nbsp;" => " ", "&amp;" => "&")
    return String(strip(text))
end

# The surveys that the query form lists, each with the group that it is in.
function readsurveys(page::AbstractString)
    names, groups = String[], String[]
    for found in eachmatch(
            r"<label for='[^']*'><b>([^<]*)</b>:?</label>.*?<select[^>]*NAME='skv_survey'[^>]*>(.*?)</select>"s,
            page)
        group = plain(found[1])
        for option in eachmatch(r"<option[^>]*>([^<]*)", found[2])
            push!(names, plain(option[1]))
            push!(groups, group)
        end
    end
    return names, groups
end

# Only a page that lists surveys is worth keeping.
islist(response) = response.status == 200 && occursin("skv_survey", String(copy(response.body)))

function surveytable(sky::SkyView)
    page = trymirrors(sky.mirrors) do mirror
        request = Request("GET", rstrip(mirror, '/') * "/current/cgi/query.pl";
                          cache = "skyview", repeatable = true)
        response = perform(request; cacheif = islist)
        text = String(copy(response.body))
        occursin("skv_survey", text) || throw(RemoteServiceError(string(request.url),
            response.status, "SkyView answered without a list of surveys"))
        text
    end
    names, groups = readsurveys(page)
    isempty(names) && throw(RemoteServiceError(rstrip(first(sky.mirrors), '/'), 200,
        "SkyView answered with a form that no surveys can be read from"))
    return names, groups
end

"""
    catalogs(sky::SkyView; words, group) -> AstroQuery.Result

The surveys of SkyView: the table has the `catalog`, which is the name to give as `survey` to
[`imagelist`](@ref), and the `group` that the query form puts it in, such as `"Optical:DSS"`
or `"IR: 2MASS"`.

- `words`: a word, or a list of words, that each have to be in the name or the group of a
  survey, whatever the case.
- `group`: only the surveys of the groups whose name has this in it, whatever the case.
"""
function AstroQuery.catalogs(sky::SkyView; words = nothing, group = nothing)
    names, groups = surveytable(sky)
    wanted = words === nothing ? String[] : words isa AbstractString ? [words] : collect(words)
    all(w -> w isa AbstractString && !isempty(strip(w)), wanted) ||
        throw(InvalidQuery("words are a word or a list of words that are not empty"))
    group === nothing || group isa AbstractString ||
        throw(InvalidQuery("a group is a text, such as \"Optical\""))
    keep = trues(length(names))
    for i in eachindex(names)
        text = lowercase(names[i] * " " * groups[i])
        keep[i] = all(w -> occursin(lowercase(strip(w)), text), wanted) &&
                  (group === nothing || occursin(lowercase(strip(group)), lowercase(groups[i])))
    end
    fields = [VOTable.Field(; name = "catalog", datatype = "char", arraysize = "*"),
              VOTable.Field(; name = "group", datatype = "char", arraysize = "*")]
    return Result(VOTable.Table(fields, AbstractVector[names[keep], groups[keep]];
                                name = "surveys"))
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
        text = String(strip(name))
        (isempty(text) || any(c -> c == ',' || iscntrl(c), text)) && throw(InvalidQuery(
            "not the name of a survey: $(repr(String(name))); `catalogs` lists them"))
        push!(names, text)
    end
    return unique(names)
end

function checkpixels(pixels)
    pixels isa Integer && 1 <= pixels <= MOSTPIXELS ||
        throw(InvalidQuery("the pixels along a side are a whole number from 1 to " *
                           "$MOSTPIXELS: $(repr(pixels))"))
    return Int(pixels)
end

# The sides of an image of an area, in degrees: a circle is held by a square of its diameter.
sides(area::Cone) = (2 * area.radius, 2 * area.radius)
sides(area::Box) = (area.width, area.height)

# A number as the shortest text that holds it.
number(x::Real) = string(round(x; digits = 8))

function address(sky::SkyView, area, survey, pixels)
    width, height = sides(area)
    (0 < width <= 180 && 0 < height <= 180) ||
        throw(InvalidQuery("an image is up to 180° on a side, not $(width)° by $(height)°"))
    ra, dec = rad2deg(area.center.ra), rad2deg(area.center.dec)
    base = rstrip(first(sky.mirrors), '/') * "/current/cgi/runquery.pl"
    return string(URIs.URI(base; query = [
        "Position" => number(ra) * "," * number(dec), "Survey" => survey,
        "Size" => number(width) * "," * number(height), "Pixels" => string(pixels),
        "Coordinates" => "J2000", "Return" => "FITS"]))
end

"""
    imagelist(sky::SkyView, target; survey, radius, pixels) -> AstroQuery.Result
    imagelist(sky::SkyView, target; survey, width, height, pixels)

The addresses of images of SkyView, one for each survey, without fetching them: download
them with [`download`](@ref Base.download(::AstroQuery.SkyView, ::AbstractString, ::AbstractString)).

The `target` is an object name or coordinates, as for [`query`](@ref AstroQuery.query); a name is resolved with
[`resolve`](@ref AstroQuery.resolve). The image is a rectangle around it, as wide and high as
`width` and `height`, or a square that holds the circle of the `radius`. Without any of these
it is a square 0.2° on a side. A size needs a unit of angle.

- `survey`: the name of a survey, or a list of them, as [`catalogs`](@ref AstroQuery.catalogs)
  lists them. `"DSS"` is the default.
- `pixels`: the pixels along each side, 300 by default. The pixels of a rectangle that is not
  a square are not square either.

The table has a row for each survey, with its `survey`, the address as `access_url`, and the
`ra`, `dec`, `width` and `height` of the image in degrees and its `pixels`.
"""
function AstroQuery.imagelist(sky::SkyView, target; survey = SURVEY, radius = nothing,
                              width = nothing, height = nothing, pixels = PIXELS)
    checksurveys(survey)
    checkpixels(pixels)
    area = radius === nothing && width === nothing && height === nothing ?
           region(target; width = SIDE * u"°", height = SIDE * u"°") :
           region(target; radius, width, height)
    return imagelist(sky, area; survey, pixels)
end

function AstroQuery.imagelist(sky::SkyView, area::Union{Cone,Box}; survey = SURVEY,
                              pixels = PIXELS)
    surveys = checksurveys(survey)
    count = checkpixels(pixels)
    width, height = sides(area)
    urls = [address(sky, area, name, count) for name in surveys]
    n = length(surveys)
    fields = [VOTable.Field(; name = "survey", datatype = "char", arraysize = "*"),
              VOTable.Field(; name = "access_url", datatype = "char", arraysize = "*"),
              VOTable.Field(; name = "ra", datatype = "double", unit = "deg"),
              VOTable.Field(; name = "dec", datatype = "double", unit = "deg"),
              VOTable.Field(; name = "width", datatype = "double", unit = "deg"),
              VOTable.Field(; name = "height", datatype = "double", unit = "deg"),
              VOTable.Field(; name = "pixels", datatype = "long")]
    return Result(VOTable.Table(fields, AbstractVector[
        surveys, urls, fill(rad2deg(area.center.ra), n), fill(rad2deg(area.center.dec), n),
        fill(width, n), fill(height, n), fill(Int64(count), n)]; name = "images"))
end

# Files

checkaddress(url) = occursin(r"^https?://"i, url) ? String(url) :
    throw(InvalidQuery("not the address of an image of SkyView: $(repr(String(url)))"))

# SkyView answers a place that it has no image of, and a survey that it does not know, with a
# file that is a FITS file and has no image: it says so in its header.
const NODATA = "No data found for SkyView request"

function nodata(path)
    head = open(io -> read(io, 2880), path)
    return startswith(String(copy(head)), "SIMPLE") && occursin(NODATA, String(copy(head)))
end

# The name of the file of a survey: its letters and digits, and `-` in place of the rest.
function savedname(survey::AbstractString)
    name = strip(replace(survey, r"[^A-Za-z0-9.+]+" => "-"), ['-', '.'])
    isempty(name) && throw(InvalidQuery("not a name for a file: $(repr(String(survey)))"))
    return name * ".fits"
end

"""
    download(sky::SkyView, url, path; kw...) -> path

Download an image of SkyView, an `access_url` of [`imagelist`](@ref), into `path`. SkyView
makes the image when it is asked for it, which can take a while for a large one. A place
that the survey does not cover, or a name that is not a survey, is answered with a file that
holds no image: it is removed, and the error is a [`RemoteServiceError`](@ref AstroQuery.RemoteServiceError).

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)).
"""
function Base.download(sky::SkyView, url::AbstractString, path::AbstractString; kw...)
    address = checkaddress(url)
    saved = download(Request("GET", address; timeout = max(currenttimeout(), 300)), path; kw...)
    if filesize(saved) <= 2880 * 4 && nodata(saved)
        rm(saved; force = true)
        throw(RemoteServiceError(address, 200,
            "SkyView has no image there: the survey has no data at that place, or it is not " *
            "the name of a survey"))
    end
    return saved
end

"""
    download(sky::SkyView, images::Result, folder; kw...) -> paths

Download the images of a result of [`imagelist`](@ref) into `folder`, each as a FITS file named
for its survey, such as `DSS2-Red.fits` or `2MASS-J.fits`. Two images of one survey are
refused: download them to paths of their own.
"""
function Base.download(sky::SkyView, images::Result, folder::AbstractString; kw...)
    names = propertynames(images)
    (:survey in names && :access_url in names) ||
        throw(InvalidQuery("the table is not one of images"))
    pairs = [(String(s), String(u)) for (s, u) in zip(images.survey, images.access_url)
             if !ismissing(s) && !ismissing(u)]
    files = [savedname(s) for (s, _) in pairs]
    allunique(files) || throw(InvalidQuery(
        "several images have the name of one survey; download them to paths of their own"))
    foreach(((_, u),) -> checkaddress(u), pairs)
    return String[download(sky, u, joinpath(folder, file); kw...)
                  for ((_, u), file) in zip(pairs, files)]
end

end # module
