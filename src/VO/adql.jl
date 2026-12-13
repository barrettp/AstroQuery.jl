# The parts of ADQL that are easy to get wrong: quoting and positions.

"""
    AstroQuery.VO.literal(value) -> String

Write a value as it stands in ADQL: a string in quotes, a number as it is, and `missing` or
`nothing` as `NULL`. Use it for every value that goes into a query.

```jldoctest
julia> AstroQuery.VO.literal("Barnard's Star")
"'Barnard''s Star'"
```
"""
function literal(value::AbstractString)
    '\0' in value && throw(InvalidQuery("a string in a query cannot hold a NUL"))
    return string('\'', replace(value, "'" => "''"), '\'')
end
literal(value::Bool) = throw(InvalidQuery("ADQL has no truth values; use 1 or 0"))
literal(value::Integer) = string(value)
function literal(value::AbstractFloat)
    isfinite(value) || throw(InvalidQuery("ADQL cannot say $value"))
    return string(Float64(value))
end
literal(::Union{Missing,Nothing}) = "NULL"

"""
    AstroQuery.VO.identifier(parts...) -> String

Quote the name of a table or a column, such as one with a `/` or a space in it. Several
parts are joined with dots. A quoted name must be written with the right case.

```jldoctest
julia> AstroQuery.VO.identifier("I/355/gaiadr3")
"\\"I/355/gaiadr3\\""
```
"""
function identifier(parts::AbstractString...)
    isempty(parts) && throw(InvalidQuery("there is no name to quote"))
    quoted = map(parts) do part
        !isempty(part) && !any(iscntrl, part) ||
            throw(InvalidQuery("not a name of a table or a column: $(repr(part))"))
        string('"', replace(part, "\"" => "\"\""), '"')
    end
    return join(quoted, '.')
end

frame(system) = system === nothing ? "" : string(literal(system), ", ")

position(c::ICRSCoords) = string(rad2deg(c.ra), ", ", rad2deg(c.dec))

contains(shape, ra, dec, system) =
    "1 = CONTAINS(POINT($(frame(system))$ra, $dec), $shape)"

"""
    AstroQuery.VO.within(cone; ra = "ra", dec = "dec", system = "ICRS") -> String
    AstroQuery.VO.within(box; ...)
    AstroQuery.VO.within(corners; ...)
    AstroQuery.VO.within(service, region; ...)

The condition of an ADQL `WHERE` clause that a position is in a part of the sky: a
[`AstroQuery.Cone`](@ref), an [`AstroQuery.Box`](@ref) or the polygon with these corners.

`ra` and `dec` name the columns of the position, and go into the query as they are. The
coordinates of the region are ICRS. `system` is what the query calls that, and `nothing`
leaves it out, as ADQL 2.1 prefers; with a service, it is the service's own.

A box becomes a polygon, so its sides are great circles and each size must be less
than 180°.
"""
function within(cone::Cone; ra = "ra", dec = "dec", system = "ICRS")
    circle = "CIRCLE($(frame(system))$(position(cone.center)), $(cone.radius))"
    return contains(circle, ra, dec, system)
end

function within(corners::AbstractVector{<:AbstractSkyCoords}; ra = "ra", dec = "dec",
                system = "ICRS")
    length(corners) >= 3 || throw(InvalidQuery("a polygon needs three corners or more"))
    points = join((position(convert(ICRSCoords{Float64}, c)) for c in corners), ", ")
    return contains("POLYGON($(frame(system))$points)", ra, dec, system)
end

within(box::Box; kw...) = within(boxcorners(box); kw...)

# The point of the sky at (x, y) on the plane that touches it at `center`, x to the east.
# Straight lines on that plane are great circles on the sky.
function deproject(center::ICRSCoords, x, y)
    s, c = sincos(center.dec)
    along = c - y * s
    return ICRSCoords(center.ra + atan(x, along), atan(s + y * c, hypot(x, along)))
end

function boxcorners(box::Box)
    box.width < 180 && box.height < 180 ||
        throw(InvalidQuery("a box as a polygon must be less than 180° wide and high"))
    x, y = tand(box.width / 2), tand(box.height / 2)
    # Counter-clockwise as seen from the Earth.
    return [deproject(box.center, east * x, north * y)
            for (east, north) in ((1, -1), (-1, -1), (-1, 1), (1, 1))]
end
