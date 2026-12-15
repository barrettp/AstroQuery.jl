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
function within(area::Union{Cone,Box,AbstractVector{<:AbstractSkyCoords}}; ra = "ra",
                dec = "dec", system = "ICRS")
    return contains(shape(area; system), ra, dec, system)
end

"""
    AstroQuery.VO.shape(cone; system = "ICRS") -> String
    AstroQuery.VO.shape(box; closed = false, ...)
    AstroQuery.VO.shape(corners; closed = false, ...)

The ADQL shape, a `CIRCLE` or a `POLYGON`, of a part of the sky, for a condition of another
kind than [`within`](@ref AstroQuery.VO.within), such as one that the region of an observation
meets it: `"1 = INTERSECTS(\$(VO.shape(cone)), s_region)"`. The arguments are those of `within`.
Some services take a polygon only if it is closed, its first corner given again as the
last: say `closed = true`.
"""
shape(cone::Cone; system = "ICRS", closed = false) =
    "CIRCLE($(frame(system))$(position(cone.center)), $(cone.radius))"

function shape(corners::AbstractVector{<:AbstractSkyCoords}; system = "ICRS", closed = false)
    length(corners) >= 3 || throw(InvalidQuery("a polygon needs three corners or more"))
    ring = closed ? [corners; corners[1]] : corners
    points = join((position(convert(ICRSCoords{Float64}, c)) for c in ring), ", ")
    return "POLYGON($(frame(system))$points)"
end

shape(box::Box; kw...) = shape(boxcorners(box); kw...)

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

# Conditions

"""
    AstroQuery.VO.columnname(name) -> String

The name of a column, in lower case and checked, so that it can go into a query as it is. Only
letters, digits and `_` pass. Some services cannot read a name in quotes, such as those that
[`AstroQuery.VO.identifier`](@ref) writes, when it is also a word of ADQL.
"""
function columnname(name::Union{AbstractString,Symbol})
    column = lowercase(strip(String(name)))
    occursin(r"^[a-z_][a-z0-9_]*$", column) ||
        throw(InvalidQuery("not the name of a column: $(repr(name))"))
    return String(column)
end

columnname(name) = throw(InvalidQuery("not the name of a column: $(repr(name))"))

# What a column may hold: a value, one of several, a number in a range or one beyond a limit.
const Comparison = Union{Base.Fix2{typeof(<)},Base.Fix2{typeof(>)},Base.Fix2{typeof(<=)},
                         Base.Fix2{typeof(>=)},Base.Fix2{typeof(!=)}}

operator(::typeof(<)) = "<"
operator(::typeof(>)) = ">"
operator(::typeof(<=)) = "<="
operator(::typeof(>=)) = ">="
operator(::typeof(!=)) = "<>"

condition(column, value, say) = "$column = $(say(value))"
condition(column, compared::Comparison, say) =
    "$column $(operator(compared.f)) $(say(compared.x))"
condition(column, range::Tuple{Real,Real}, say) =
    "$column BETWEEN $(say(range[1])) AND $(say(range[2]))"

function condition(column, values::Union{AbstractVector,AbstractSet}, say)
    isempty(values) && throw(InvalidQuery("a filter needs a value"))
    return "$column IN ($(join((say(v) for v in values), ", ")))"
end

"""
    AstroQuery.VO.conditions(filters; literal = VO.literal) -> Vector of String

The conditions of an ADQL `WHERE` clause that `filters` stand for: pairs of a column and what
it may hold, as a pair, several of them or a named tuple. A column may hold a value, one of a
vector or set of values, a `(from, to)` pair of numbers for a range, or what a comparison
such as `>(1000)` allows. `literal` writes each value.

```jldoctest
julia> AstroQuery.VO.conditions(["ra" => (10, 20), "name" => "M 1"])
2-element Vector{String}:
 "ra BETWEEN 10 AND 20"
 "name = 'M 1'"
```
"""
conditions(::Nothing; literal = VO.literal) = String[]
conditions(filter::Pair; literal = VO.literal) = conditions((filter,); literal)
conditions(filters::NamedTuple; literal = VO.literal) = conditions(pairs(filters); literal)
conditions(filters; literal = VO.literal) =
    String[condition(columnname(column), value, literal) for (column, value) in filters]
