# Positions and sizes on the sky.

# The units that measure an angle. Unitful counts an angle as a plain number, so the
# dimension of a quantity does not say whether it is one.
const ANGLEUNITS = (:Degree, :Radian, :Arcminute, :Arcsecond, :Milliarcsecond,
    :Microarcsecond, :HourAngle, :Turn, :Gradian)

function isangle(value::Quantity)
    parts = typeof(unit(value)).parameters[1]
    return length(parts) == 1 && only(parts).power == 1 &&
           typeof(only(parts)).parameters[1] in ANGLEUNITS
end
isangle(value) = false

# The size in degrees, if it is an angle greater than zero and no more than `largest`.
function indegrees(value, what, largest)
    isangle(value) ||
        throw(InvalidQuery("the $what needs a unit of angle, as in 0.5u\"°\"; got $value"))
    degrees = Float64(ustrip(u"°", value))
    0 < degrees <= largest ||
        throw(InvalidQuery("the $what must be more than 0° and at most $(largest)°, not $value"))
    return degrees
end

"""
    AstroQuery.Cone(center, radius)

A circle on the sky: the `center` in ICRS and the `radius` in degrees.
"""
struct Cone
    center::ICRSCoords{Float64}
    radius::Float64
end

"""
    AstroQuery.Box(center, width, height)

A rectangle on the sky: the `center` in ICRS, the `width` along right ascension and the
`height` along declination, both in degrees.
"""
struct Box
    center::ICRSCoords{Float64}
    width::Float64
    height::Float64
end

"""
    region(target; radius) -> AstroQuery.Cone
    region(target; width, height) -> AstroQuery.Box

The part of the sky around `target`, which is an object name or coordinates. A size needs a
unit of angle. The sizes are checked before the name is resolved.
"""
function region(target; radius = nothing, width = nothing, height = nothing)
    if radius !== nothing
        width === nothing && height === nothing ||
            throw(InvalidQuery("give a radius, or a width and a height, not both"))
        size = indegrees(radius, "radius", 180)
        return Cone(resolve(target), size)
    end
    width === nothing || height === nothing &&
        throw(InvalidQuery("a width needs a height"))
    width === nothing && throw(InvalidQuery("give a radius, or a width and a height"))
    wide, high = indegrees(width, "width", 360), indegrees(height, "height", 180)
    return Box(resolve(target), wide, high)
end

# One of the two coordinates, as degrees. `hours` says what sexagesimal values without a
# unit are.
function parseangle(text::AbstractString, what; hours)
    wrong(why) = throw(InvalidQuery("cannot read the $what $(repr(String(text))): $why"))
    plain = match(r"^([+-]?(?:\d+(?:\.\d*)?|\.\d+))[°d]?$", text)
    plain === nothing || return parse(Float64, plain[1])

    degrees = !hours || occursin(r"[d°]", text)
    degrees && occursin('h', text) && wrong("it is in hours")
    first, minutes, seconds = try
        degrees ? parse_dms(text) : parse_hms(text)
    catch err
        err isa ArgumentError || rethrow()
        wrong("it is not a number or a sexagesimal value")
    end
    minutes < 60 && seconds < 60 || wrong("minutes and seconds must be less than 60")
    size = abs(first) + minutes / 60 + seconds / 3600
    negative = signbit(first)
    return (negative ? -size : size) * (degrees ? 1 : 15)
end

"""
    parsecoords(text) -> ICRSCoords

Read ICRS coordinates written as text: the right ascension and then the declination.

- A single number is in degrees: `"10.6847 +41.2687"` or `"10.6847, 41.2687"`.
- Sexagesimal values are hours for the right ascension and degrees for the declination:
  `"00:42:44.3 +41:16:09"`, `"00h42m44.3s +41d16m09s"` or `"00 42 44.3 +41 16 09"`.
- A right ascension marked with `d` or `°` is in degrees: `"10d41m05s +41d16m09s"`.

A string given to [`query`](@ref) is always an object name, so coordinates written as text
must be read with this first. Throws [`InvalidQuery`](@ref) if the text cannot be read.
"""
function parsecoords(text::AbstractString)
    wrong(why) = throw(InvalidQuery("cannot read the coordinates $(repr(String(text))): $why"))
    full = strip(replace(text, '−' => '-'))
    length(full) > 1 || wrong("there should be two values")
    # The sign of the declination parts the two. Without one, a comma or the spaces do.
    sign = findnext(c -> c in ('+', '-'), full, nextind(full, 0, 2))
    if sign !== nothing
        parts = [full[1:prevind(full, sign)], full[sign:end]]
    else
        parts = split(full, ',')
        if length(parts) == 1
            words = split(full)
            length(words) in (2, 6) || wrong("cannot tell where the declination begins")
            half = length(words) ÷ 2
            parts = [join(words[1:half], ' '), join(words[half+1:end], ' ')]
        end
    end
    length(parts) == 2 || wrong("there should be two values")
    # "00h 42m" is read as "00h42m".
    ra, dec = (replace(strip(p, [' ', ',', '\t']), r"([hdms°'′\"″:])\s+" => s"\1") for p in parts)
    isempty(ra) || isempty(dec) ? wrong("there should be two values") : nothing

    longitude = parseangle(ra, "right ascension"; hours = true)
    latitude = parseangle(dec, "declination"; hours = false)
    !signbit(longitude) && longitude < 360 || wrong("the right ascension is out of range")
    abs(latitude) <= 90 || wrong("the declination is out of range")
    return ICRSCoords(deg2rad(longitude), deg2rad(latitude))
end
