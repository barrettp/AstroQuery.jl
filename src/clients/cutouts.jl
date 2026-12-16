# Image cutouts, which three services of MAST make: TESSCut of the full-frame images of
# TESS, HAPcut of the mosaics of Hubble, and zcut of deep fields. Each answers with a zip
# file of FITS files, which are stored without compression, or with JSON that has no results
# where it has no data.

# The services, by the name that `survey` takes, with the path of each.
const CUTTERS = ("tess" => "tesscut", "hst" => "hapcut", "deep" => "zcut")

function cutter(survey::AbstractString)
    wanted = lowercase(strip(survey))
    for (name, path) in CUTTERS
        name == wanted && return name, path
    end
    throw(InvalidQuery("not images that MAST cuts out: $(repr(String(survey))); " *
                       "there are \"tess\", \"hst\" and \"deep\""))
end

cutter(::Nothing) = throw(InvalidQuery("say which images: survey = \"tess\", \"hst\" or \"deep\""))
cutter(survey) = throw(InvalidQuery("not the name of a survey: $(repr(survey))"))

cutterurl(mast::Mast, path, request) =
    rstrip(first(mast.mirrors), '/') * "/$path/api/v0.1/$request"

# The size of a cutout, as the words of a request: in pixels, or in degrees of a place.
pixelsize(n::Integer) = pixelsize((n, n))

function pixelsize(sides::Tuple{Integer,Integer})
    all(>=(1), sides) || throw(InvalidQuery("a cutout is at least one pixel wide and high"))
    return (; x = string(sides[1]), y = string(sides[2]), units = "px")
end

pixelsize(other) = throw(InvalidQuery("pixels is a number or (width, height), not $(repr(other))"))

anglesize(cone::Cone) = anglesize(2 * cone.radius, 2 * cone.radius)
anglesize(box::Box) = anglesize(box.width, box.height)

function anglesize(width, height)
    (0 < width <= 90 && 0 < height <= 90) ||
        throw(InvalidQuery("a cutout is more than 0° and at most 90° wide and high"))
    return (; x = string(short(width)), y = string(short(height)), units = "d")
end

# The sectors of TESS that saw a place.
sectors(mast::Mast, center, numbers::Integer) = sectors(mast, center, [numbers])

function sectors(mast::Mast, center, numbers::AbstractVector{<:Integer})
    all(>=(1), numbers) || throw(InvalidQuery("sectors of TESS are numbered from 1"))
    return unique(Int.(numbers))
end

issectors(value) = value isa Dict && get(value, "results", nothing) isa Vector &&
    all(entry -> entry isa Dict && tryparse(Int, string(get(entry, "sector", ""))) !== nothing,
        value["results"])

function sectors(mast::Mast, center, ::Nothing)
    ra, dec = short(rad2deg(center.ra)), short(rad2deg(center.dec))
    answer = trymirrors(mast.mirrors) do mirror
        url = rstrip(mirror, '/') * "/tesscut/api/v0.1/sector"
        request = Request("GET", url; query = ["ra" => string(ra), "dec" => string(dec)],
                          cache = "mast", timeout = patience(mast))
        asked(text -> jsonanswer(issectors, text), request)
    end
    return sort!(unique!(Int[parse(Int, string(e["sector"])) for e in answer["results"]]))
end

sectors(mast::Mast, center, other) =
    throw(InvalidQuery("sector is a number or a vector of them, not $(repr(other))"))

"""
    imagelist(mast::Mast, target; survey, radius, sector, field) -> AstroQuery.Result
    imagelist(mast::Mast, target; survey, width, height, sector, field)
    imagelist(mast::Mast, target; survey, pixels, sector, field)

The addresses of cutouts of images around `target`, which is an object name or coordinates.
Nothing is cut until `download` asks for it.

- `survey`: `"tess"`, the full-frame images of TESS, with one row for each sector that saw
  the place; `"hst"`, the mosaics of Hubble, of every filter; or `"deep"`, the images of deep
  fields.
- The size: `radius`, for a square that holds the circle; `width` and `height`; or `pixels`,
  a number or `(width, height)`. A pixel of TESS is 21 arcseconds wide.
- `sector`: with `"tess"`, the sector or sectors to cut from, rather than all.
- `field`: with `"deep"`, the name of a field as MAST knows it, such as
  `"candels_gn_60mas"`, rather than all that hold the place.

```julia
cutouts = imagelist(Mast(), "TOI-700"; survey = "tess", pixels = 5, sector = 1)
download(Mast(), cutouts, "images")
```

The columns are `survey`, `sector`, `access_url`, and `ra` and `dec` of the middle.
"""
function AstroQuery.imagelist(mast::Mast, target; survey = nothing, radius = nothing,
                              width = nothing, height = nothing, pixels = nothing,
                              sector = nothing, field = nothing)
    name, path = cutter(survey)
    (sector === nothing || name == "tess") ||
        throw(InvalidQuery("only images of TESS are of sectors"))
    (field === nothing || name == "deep") ||
        throw(InvalidQuery("only images of deep fields are of a field"))
    center, size = frame(target, pixels, radius, width, height)
    ra, dec = short(rad2deg(center.ra)), short(rad2deg(center.dec))
    words = ["ra" => string(ra), "dec" => string(dec), "y" => size.y, "x" => size.x,
             "units" => size.units]
    field === nothing || push!(words, "survey" => String(field))
    numbers = name == "tess" ? sectors(mast, center, sector) : [missing]
    urls = String[cutterurl(mast, path, "astrocut") * '?' *
                  URIs.escapeuri(ismissing(n) ? words : [words; "sector" => string(n)])
                  for n in numbers]
    count = length(urls)
    fields = [VOTable.Field(; name = "survey", datatype = "char", arraysize = "*"),
              VOTable.Field(; name = "sector", datatype = "long"),
              VOTable.Field(; name = "access_url", datatype = "char", arraysize = "*"),
              VOTable.Field(; name = "ra", datatype = "double", unit = "deg"),
              VOTable.Field(; name = "dec", datatype = "double", unit = "deg")]
    data = AbstractVector[fill(name, count), Union{Missing,Int64}[numbers...], urls,
                          fill(Float64(ra), count), fill(Float64(dec), count)]
    return Result(VOTable.Table(fields, data; name = "images"))
end

# The middle of a cutout and its size, from a size in pixels or from that of a place.
function frame(target, pixels::Nothing, radius, width, height)
    area = region(target; radius, width, height)
    return area.center, anglesize(area)
end

function frame(target, pixels, radius, width, height)
    all(isnothing, (radius, width, height)) ||
        throw(InvalidQuery("give a size in pixels or in angles, not both"))
    # Only the middle of the place is wanted.
    return region(target; radius = 1u"°").center, pixelsize(pixels)
end

# Zip files

function crc32(crc::UInt32, bytes)
    for byte in bytes
        crc = CRCTABLE[(crc ⊻ byte) & 0xff + 1] ⊻ (crc >> 8)
    end
    return crc
end

const CRCTABLE = map(UInt32(0):UInt32(255)) do n
    for _ in 1:8
        n = isodd(n) ? 0xedb88320 ⊻ (n >> 1) : n >> 1
    end
    n
end

badzip(why) = throw(ArgumentError("not a zip file that can be unpacked: $why"))

number(io, T) = ltoh(read(io, T))

# The files of a zip file, as its central directory lists them: the name, the checksum, the
# size and where the header of each is.
function entries(io::IO)
    total = filesize(io)
    # The end of the directory is in the last 22 bytes, and a comment may follow it.
    seek(io, max(0, total - 22 - 0xffff))
    tail = read(io)
    found = findlast(UInt8[0x50, 0x4b, 0x05, 0x06], tail)
    (found === nothing || first(found) + 21 > length(tail)) && badzip("it has no directory")
    seek(io, total - length(tail) + first(found) - 1 + 10)
    count = number(io, UInt16)
    number(io, UInt32)
    seek(io, number(io, UInt32))
    return map(1:count) do _
        number(io, UInt32) == 0x02014b50 || badzip("its directory is damaged")
        skip(io, 6)
        method = number(io, UInt16)
        skip(io, 4)
        checksum, packed, size = number(io, UInt32), number(io, UInt32), number(io, UInt32)
        namelength, extra, comment = number(io, UInt16), number(io, UInt16), number(io, UInt16)
        skip(io, 8)
        offset = number(io, UInt32)
        name = String(read(io, namelength))
        skip(io, Int(extra) + Int(comment))
        (method == 0 && packed == size) || badzip("$name is compressed")
        (size == typemax(UInt32) || offset == typemax(UInt32)) && badzip("$name is too large")
        (; name, checksum, size, offset)
    end
end

function copyentry(io::IO, entry, path)
    seek(io, entry.offset)
    number(io, UInt32) == 0x04034b50 || badzip("the header of $(entry.name) is damaged")
    skip(io, 22)
    namelength, extra = number(io, UInt16), number(io, UInt16)
    skip(io, Int(namelength) + Int(extra))
    part = path * ".part"
    checksum, left = 0xffffffff, Int(entry.size)
    buffer = Vector{UInt8}(undef, 1 << 16)
    open(part, "w") do out
        while left > 0
            n = readbytes!(io, buffer, min(left, length(buffer)))
            n == 0 && break
            checksum = crc32(checksum, view(buffer, 1:n))
            write(out, view(buffer, 1:n))
            left -= n
        end
    end
    if left != 0 || checksum ⊻ 0xffffffff != entry.checksum
        rm(part; force = true)
        badzip("$(entry.name) is damaged")
    end
    mv(part, path; force = true)
    return path
end

# Unpack a zip file into a folder, keeping a file that is there, and give the paths.
function unpack(archive, folder)
    return open(archive) do io
        files = entries(io)
        # The names are the words of the server, so they are checked before any is written.
        names = [checkname(entry.name) for entry in files]
        allunique(names) || badzip("several files have one name")
        mkpath(folder)
        String[isfile(joinpath(folder, name)) ? joinpath(folder, name) :
               copyentry(io, entry, joinpath(folder, name))
               for (entry, name) in zip(files, names)]
    end
end

# Fetch the cutouts of a result of `imagelist`, and unpack them.
function downloadcutouts(mast::Mast, images::Result, folder; kw...)
    urls = String[url for url in images.access_url if !ismissing(url)]
    foreach(urls) do url
        occursin(r"^https?://"i, url) ||
            throw(InvalidQuery("not the address of a cutout of MAST: $(repr(url))"))
    end
    paths = String[]
    mktempdir() do temporary
        for (i, url) in enumerate(urls)
            saved = download(mast, url, joinpath(temporary, "$i.zip"); kw...)
            if open(io -> read(io, 2), saved) != b"PK"
                throw(RemoteServiceError(url, 200, "MAST has no image there to cut out"))
            end
            append!(paths, try
                unpack(saved, folder)
            catch err
                err isa ArgumentError || rethrow()
                throw(RemoteServiceError(url, 200, err.msg))
            end)
        end
    end
    return unique!(paths)
end
