# Queries of the dust maps of IRSA: the reddening, the emission and the temperature of the
# dust of the Milky Way at a place, after Schlegel, Finkbeiner & Davis (1998), and the
# extinction that this causes in the bands of many filters. The client is written with the
# public names of AstroQuery only, so that it could be a package of its own.
#
# The service answers about one place with XML: for each of three maps, the statistics of its
# pixels near the place and the address of a cutout of it, and, with the first, the address of
# a table of the extinction. The files that it names are made for the answer and are removed
# after a while, so only the answer to `query`, which gives no address, is cached.
module DustClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VOTable, currenttimeout, extinction, imagelist,
    perform, preferred, region, resolve, servers, trymirrors
using EzXML: EzXML, nodecontent, parsexml, root, nodename
using Printf: @sprintf
using Unitful: @u_str

export Dust

const MIRRORS = Tuple(row.url for row in servers("dust"; kind = "api"))

# The side of the cutouts, in degrees: the narrowest and widest that the service makes, and
# the one that is asked for unless another is chosen.
const NARROWEST, WIDEST, SIDE = 2.0, 37.5, 5.0

# The maps, by a word of what the service calls them, and what AstroQuery calls them.
const MAPS = ("Reddening" => "reddening", "Emission" => "emission",
              "Temperature" => "temperature")

# The columns of the statistics: the name, unit, map and the end of the service's names.
const VALUES = (("reddening", "mag", "reddening", "SandF"),
                ("reddeningsfd", "mag", "reddening", "SFD"),
                ("emission", "MJy/sr", "emission", ""),
                ("temperature", "K", "temperature", ""))

# The statistics, and how the service starts to name each.
const STATISTICS = ("mean" => "meanValue", "std" => "std", "min" => "minValue",
                    "max" => "maxValue", "pixel" => "refPixelValue")

# The columns of the table of extinction: its name here, in the service's table, and its unit.
const BANDS = (("filter", "Filter_name", ""), ("wavelength", "LamEff", "um"),
               ("ratio", "A_over_E_B_V_SandF", ""), ("extinction", "A_SandF", "mag"),
               ("ratiosfd", "A_over_E_B_V_SFD", ""), ("extinctionsfd", "A_SFD", "mag"))

"""
    Dust(; mirrors)

The [dust maps of IRSA](https://irsa.ipac.caltech.edu/applications/DUST/): the reddening,
the emission at 100 μm and the temperature of the dust of the Milky Way. `query` gives their
values at a place, [`extinction`](@ref AstroQuery.extinction) the extinction in the bands of
many filters, and [`imagelist`](@ref AstroQuery.imagelist(::AstroQuery.Dust, ::Any))
cutouts of the maps:

```julia
using AstroQuery, Unitful

dust = Dust()
query(dust, "M 81")                              # E(B-V), emission and temperature
extinction(dust, "M 81")                         # A in each band
download(dust, imagelist(dust, "M 81"; width = 3u"°"), "maps")
```

A place is an object name or coordinates.

The `mirrors` are the addresses of the service, by default the one that `servers("dust")`
lists. Set the preference `dust` of AstroQuery to use another.
"""
struct Dust <: AbstractService
    mirrors::Mirrors
end

Dust(; mirrors = preferred("dust", MIRRORS)) = Dust(Mirrors(mirrors))

Base.show(io::IO, ::Dust) = print(io, "Dust()")

# Asking

# The root of an answer, or nothing if it is not one of the service.
function document(body)
    text = String(copy(body))
    # An answer declares nothing, and a declaration could name entities.
    (occursin("<results", text) && !occursin("<!", text)) || return nothing
    element = try
        root(parsexml(text))
    catch err
        err isa EzXML.XMLError || rethrow()
        return nothing
    end
    return nodename(element) == "results" && haskey(element, "status") ? element : nothing
end

# The text of the first element at `path` under `node`, or nothing.
function textat(node, path)
    found = findfirst(path, node)
    return found === nothing ? nothing : String(strip(nodecontent(found)))
end

# What the service answers about `place`, with the address that was asked.
function ask(dust::Dust, place, asked; cache = nothing)
    at = resolve(place)
    wish = ["locstr" => @sprintf("%.6f %.6f equ j2000", rad2deg(at.ra), rad2deg(at.dec));
            asked]
    return trymirrors(dust.mirrors) do mirror
        request = Request("GET", mirror; query = wish, timeout = currenttimeout(), cache,
                          repeatable = true)
        accepted(r) = r.status == 200 && (d = document(r.body)) !== nothing && d["status"] == "ok"
        response = perform(request; check = false, cacheif = accepted)
        answer = document(response.body)
        if answer !== nothing && answer["status"] == "error"
            why = something(textat(answer, "message"), "")
            throw(InvalidQuery("the service rejected the query: $why"))
        end
        answer !== nothing && response.status == 200 ||
            unreadable(string(request.url), response.status)
        (; answer, at, url = string(request.url))
    end
end

unreadable(url, status = 200) = throw(RemoteServiceError(url, status,
    "the dust service answered with something that cannot be read"))

# The part of an answer for each map, by the name of the map here.
function maps(found)
    parts = Dict{String,EzXML.Node}()
    for part in findall("result", found.answer)
        title = something(textat(part, "desc"), "")
        for (word, name) in MAPS
            occursin(word, title) && (parts[name] = part)
        end
    end
    all(name -> haskey(parts, last(name)), MAPS) || unreadable(found.url)
    return parts
end

# A value, which is written with its unit after it, such as "0.0802 (mag)".
function measured(part, tag, url)
    text = textat(part, "statistics/$tag")
    value = text === nothing ? nothing : tryparse(Float64, first(split(text * " ")))
    return value === nothing ? unreadable(url) : value
end

# The address of a file that an answer names.
function named(part, tag, url)
    address = textat(part, "data/$tag")
    return address !== nothing && occursin(r"^https?://"i, address) ? address : unreadable(url)
end

# Tables

field(name, unit, datatype) = VOTable.Field(; name, unit, datatype,
    arraysize = datatype == "char" ? "*" : "")

table(name, fields, values) =
    Result(VOTable.Table(VOTable.Field[fields...], AbstractVector[values...]; name))

# Verbs

"""
    query(dust::Dust, target) -> AstroQuery.Result

The dust at `target`, an object name or coordinates. There is a row for each `statistic` of
the pixels of the maps within 5′ of the place (`"mean"`, `"std"`, `"min"`, `"max"`), and one
for the `"pixel"` at the place itself. The columns are the `reddening` E(B-V) as recalibrated
by Schlafly & Finkbeiner (2011), `reddeningsfd` as Schlegel et al. (1998) gave it, both in
mag, the `emission` at 100 μm, and the `temperature` of the dust:

```julia
found = query(Dust(), "M 81")
first(found.reddening)               # the mean E(B-V), in mag
```
"""
function AstroQuery.query(dust::Dust, target; radius = nothing, width = nothing, height = nothing)
    radius === nothing && width === nothing && height === nothing || throw(InvalidQuery(
        "the statistics are of the 5′ around a place, so query takes no size"))
    found = ask(dust, target, Pair{String,String}[]; cache = "dust")
    parts = maps(found)
    statistics = String[first(s) for s in STATISTICS]
    values = map(VALUES) do (_, _, map, calibration)
        Float64[measured(parts[map], last(s) * calibration, found.url) for s in STATISTICS]
    end
    return table("dust", (field("statistic", "", "char"),
                          (field(name, unit, "double") for (name, unit) in VALUES)...),
                 (statistics, values...))
end

"""
    extinction(dust::Dust, target) -> AstroQuery.Result

The extinction by the dust of the Milky Way towards `target`, an object name or coordinates,
in the bands of many filters. There is a row for each `filter`, with its effective
`wavelength`, the `ratio` of its extinction to E(B-V) and the `extinction` in mag, after
Schlafly & Finkbeiner (2011), and `ratiosfd` and `extinctionsfd` after Schlegel et al.
(1998):

```julia
bands = extinction(Dust(), "M 81")
only(bands.extinction[bands.filter .== "SDSS g"])
```
"""
function AstroQuery.extinction(dust::Dust, target)
    # The table comes with the answer whatever the cutouts, so they are asked for small.
    found = ask(dust, target, ["regSize" => string(NARROWEST)])
    address = named(maps(found)["reddening"], "table", found.url)
    text = String(perform(Request("GET", address; timeout = currenttimeout())).body)
    columns = fixedwidth(text, [name for (_, name) in BANDS], address)
    values = map(enumerate(BANDS)) do (i, (name, _, _))
        name == "filter" && return columns[i]
        numbers = tryparse.(Float64, columns[i])
        any(isnothing, numbers) && unreadable(address)
        convert(Vector{Float64}, numbers)
    end
    return table("extinction",
                 (field(name, unit, name == "filter" ? "char" : "double")
                  for (name, _, unit) in BANDS), values)
end

# The columns named `wanted` of a table in the format of IPAC: comments that start with `\`,
# headers between `|`, and rows whose cells stand under the headers.
function fixedwidth(text, wanted, url)
    isascii(text) || unreadable(url)
    lines = [rstrip(l) for l in eachline(IOBuffer(text)) if !startswith(l, '\\')]
    heading = findfirst(startswith('|'), lines)
    heading === nothing && unreadable(url)
    bars = findall('|', lines[heading])
    spans = [bars[i]:bars[i+1]-1 for i in 1:length(bars)-1]
    cell(line, span) = String(strip(line[first(span):min(last(span), lastindex(line))], [' ', '|']))
    names = [cell(lines[heading], span) for span in spans]
    rows = [l for l in lines[heading+1:end] if !isempty(l) && !startswith(l, '|')]
    return map(wanted) do name
        i = findfirst(==(name), names)
        i === nothing && unreadable(url)
        String[cell(row, spans[i]) for row in rows]
    end
end

# The side of the cutouts that a region asks for, in degrees.
side(area::Cone) = 2 * area.radius
side(area::Box) = area.width == area.height ? area.width :
    throw(InvalidQuery("the cutouts of the dust maps are squares"))

"""
    imagelist(dust::Dust, target; width) -> AstroQuery.Result
    imagelist(dust::Dust, target; radius)

The addresses of cutouts of the three dust maps around `target`, an object name or
coordinates, without fetching them: download them with
[`download`](@ref Base.download(::AstroQuery.Dust, ::AbstractString, ::AbstractString)).
A cutout is a square `width` on a side, or one that holds the circle of the `radius`, from 2°
to 37.5°, and 5° unless one of these is given. A size needs a unit of angle.

The table has a row for each `map` (`"reddening"`, `"emission"` and `"temperature"`), with
the address as `access_url`, the `ra` and `dec` of the middle and the `width` in degrees, and
the `format`. The reddening in the cutout is that of Schlegel et al. (1998), the
`reddeningsfd` of `query`. The files are made when they are listed and removed after a while, so download
them soon.
"""
function AstroQuery.imagelist(dust::Dust, target; radius = nothing, width = nothing,
                              height = width)
    area = if radius === nothing
        wide = something(width, SIDE * u"°")
        region(target; width = wide, height = something(height, wide))
    else
        region(target; radius, width, height)
    end
    degrees = side(area)
    NARROWEST <= degrees <= WIDEST || throw(InvalidQuery(
        "the cutouts are from $(NARROWEST)° to $(WIDEST)° on a side, not $(degrees)°"))
    found = ask(dust, area.center, ["regSize" => @sprintf("%.4f", degrees)])
    parts = maps(found)
    names = String[last(m) for m in MAPS]
    urls = String[named(parts[name], "image", found.url) for name in names]
    n = length(names)
    return table("images",
                 (field("map", "", "char"), field("access_url", "", "char"),
                  field("ra", "deg", "double"), field("dec", "deg", "double"),
                  field("width", "deg", "double"), field("format", "", "char")),
                 (names, urls, fill(rad2deg(found.at.ra), n), fill(rad2deg(found.at.dec), n),
                  fill(degrees, n), fill("fits", n)))
end

# Files

checkaddress(url) = occursin(r"^https?://"i, url) ? String(url) :
    throw(InvalidQuery("not the address of a cutout: $(repr(String(url)))"))

"""
    download(dust::Dust, url, path; kw...) -> path

Download a cutout, an `access_url` of
[`imagelist`](@ref AstroQuery.imagelist(::AstroQuery.Dust, ::Any)), into `path`.

The keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)).
"""
Base.download(dust::Dust, url::AbstractString, path::AbstractString; kw...) =
    download(Request("GET", checkaddress(url); timeout = currenttimeout()), path; kw...)

"""
    download(dust::Dust, images, folder; kw...) -> paths

Download the cutouts of a result of
[`imagelist`](@ref AstroQuery.imagelist(::AstroQuery.Dust, ::Any)) into `folder`, as
`reddening.fits`, `emission.fits` and `temperature.fits`. A file that is already there is
kept unless `overwrite = true`, so give each place a folder of its own.
"""
function Base.download(dust::Dust, images::Result, folder::AbstractString; kw...)
    all(in(propertynames(images)), (:map, :access_url)) ||
        throw(InvalidQuery("the table is not one of cutouts of the dust maps"))
    wanted = map(zip(images.map, images.access_url)) do (name, url)
        any(==(name) ∘ last, MAPS) || throw(InvalidQuery("not a dust map: $(repr(name))"))
        (name * ".fits", checkaddress(url))
    end
    allunique(first.(wanted)) || throw(InvalidQuery(
        "several cutouts have one name; download them to paths of their own"))
    return String[download(dust, url, joinpath(folder, name); kw...) for (name, url) in wanted]
end

end # module
