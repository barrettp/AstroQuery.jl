# Queries of JPL Horizons, which computes where the bodies of the Solar System are: tables
# of what an observer sees, of state vectors and of orbital elements. The client is written
# with the public names of AstroQuery only, so that it could be a package of its own.
#
# Horizons answers in text: a long preamble, then a table with commas between the lines
# `$$SOE` and `$$EOE`, whose header is two lines above the first of them. A request that it
# refuses gets no table, but a sentence that says why, mostly with a status of 200.
module HorizonsClient

using ..AstroQuery: AstroQuery, AbstractService, InvalidQuery, Mirrors, RemoteServiceError,
    Request, ResolveError, Result, VOTable, elements, ephemeris, perform, preferred, servers,
    trymirrors, vectors
using Dates: Dates
using Printf: @sprintf
using Unitful: Unitful, @u_str

export Horizons

const MIRRORS = Tuple(row.url for row in servers("horizons"; kind = "api"))

# The most times that are asked for in one request: their list goes into the address.
const BATCH = 50

# The quantities of a table of what an observer sees, unless others are asked for, by the
# numbers of Horizons: the direction, the magnitude, the distances from the Sun and from the
# observer, and the elongation and phase angles.
const USUAL = "1,9,19,20,23,24"

"""
    Horizons(; mirrors)

[JPL Horizons](https://ssd.jpl.nasa.gov/horizons/), which computes where the planets,
moons, asteroids, comets and many spacecraft of the Solar System are.
[`ephemeris`](@ref AstroQuery.ephemeris) gives what an observer sees,
[`vectors`](@ref AstroQuery.vectors) positions and velocities, and
[`elements`](@ref AstroQuery.elements) orbital elements:

```julia
using AstroQuery, Dates, Unitful

horizons = Horizons()
ephemeris(horizons, "499"; start = Date(2027, 1, 1), stop = Date(2027, 1, 10))
vectors(horizons, "499")                    # now, from the Sun
elements(horizons, "Ceres;"; times = DateTime(2027, 1, 1))
```

A body is named as in Horizons: a number such as `"499"` for Mars or `"502"` for
Europa, a name if only one body has it, a small body with a semicolon after it such as `"Ceres;"` or `"433;"`, or a
designation such as `"DES=2000 SG344;"`. A name that matches several bodies throws a
[`ResolveError`](@ref AstroQuery.ResolveError) that lists them. A comet has a record for
each of its apparitions, and `CAP;` takes the one nearest in time: `"DES=1P;CAP;"`.

The `mirrors` are the addresses of the API, by default the one that `servers("horizons")`
lists. Set the preference `horizons` of AstroQuery to use another. JPL asks that only one
request is made at a time.
"""
struct Horizons <: AbstractService
    mirrors::Mirrors
end

Horizons(; mirrors = preferred("horizons", MIRRORS)) = Horizons(Mirrors(mirrors))

Base.show(io::IO, horizons::Horizons) =
    print(io, "Horizons(", repr(first(horizons.mirrors)), ")")

# The parts of a request

# Horizons takes a text in single quotes.
quoted(text) = "'$text'"

function checktext(text::AbstractString, what)
    clean = String(strip(text))
    (isempty(clean) || any(c -> c == '\'' || c == '"' || iscntrl(c), clean)) &&
        throw(InvalidQuery("not $what: $(repr(String(text)))"))
    return clean
end

body(target::Integer) = string(target)
body(target::AbstractString) = checktext(target, "the name of a body")
body(target) = throw(InvalidQuery("not the name of a body: $(repr(target))"))

function measure(value::Unitful.Quantity, unit)
    Unitful.dimension(value) == Unitful.dimension(unit) ||
        throw(InvalidQuery("$value is not measured in $unit"))
    return Float64(Unitful.ustrip(unit, value))
end

measure(value, unit) =
    throw(InvalidQuery("$(repr(value)) needs a unit, such as $unit"))

# Where the body is seen from: a code of Horizons, such as `"500@399"` for the middle of
# the Earth or the code of an observatory, or a place on the Earth.
place(center::AbstractString) = ["CENTER" => quoted(checktext(center, "a center"))]

function place(center::NamedTuple)
    all(k -> k in (:lon, :lat, :height), keys(center)) && haskey(center, :lon) &&
        haskey(center, :lat) || throw(InvalidQuery(
        "a place on the Earth is given as (lon = ..., lat = ..., height = ...)"))
    lon = measure(center.lon, u"°")
    lat = measure(center.lat, u"°")
    height = haskey(center, :height) ? measure(center.height, u"km") : 0.0
    return ["CENTER" => quoted("coord@399"), "COORD_TYPE" => "GEODETIC",
            "SITE_COORD" => quoted(join(map(decimal, (lon, lat, height)), ","))]
end

place(center) = throw(InvalidQuery("not a center: $(repr(center))"))

# A number as Horizons reads it, which is not with an exponent.
decimal(x::Real) = @sprintf("%.9f", x)

julian(t::Dates.DateTime) = Dates.datetime2julian(t)
julian(t::Dates.Date) = julian(Dates.DateTime(t))
julian(t::Real) = Float64(t)
julian(t) = throw(InvalidQuery("not a time: $(repr(t))"))

# The start or the end of a span of time.
instant(t::Dates.TimeType) =
    quoted(Dates.format(Dates.DateTime(t), Dates.dateformat"yyyy-mm-dd HH:MM:SS.sss"))
instant(t::Real) = quoted("JD" * decimal(t))
instant(t::AbstractString) = quoted(checktext(t, "a time"))
instant(t) = throw(InvalidQuery("not a time: $(repr(t))"))

# The step between the times of a span: a period, a number of equal intervals, or the
# words of Horizons, such as `"10 m"`.
function stepsize(n::Integer, unit = "")
    n > 0 || throw(InvalidQuery("a step has to be positive, not $n"))
    return quoted(isempty(unit) ? "$n" : "$n $unit")
end

stepsize(p::Dates.Minute) = stepsize(Dates.value(p), "m")
stepsize(p::Dates.Hour) = stepsize(Dates.value(p), "h")
stepsize(p::Dates.Day) = stepsize(Dates.value(p), "d")
stepsize(p::Dates.Week) = stepsize(7 * Dates.value(p), "d")
stepsize(p::Dates.Month) = stepsize(Dates.value(p), "mo")
stepsize(p::Dates.Year) = stepsize(Dates.value(p), "y")
stepsize(s::AbstractString) = quoted(checktext(s, "a step"))
stepsize(s) = throw(InvalidQuery(
    "not a step: $(repr(s)); give minutes, hours, days, or a number of intervals"))

# The parameters that say when, one set for each request.
function moments(start, stop, step, times)
    if times !== nothing
        start === stop === step === nothing ||
            throw(InvalidQuery("give either times, or start and stop"))
        list = times isa AbstractVector ? times : [times]
        isempty(list) && throw(InvalidQuery("there are no times"))
        return [["TLIST" => join((quoted(decimal(julian(t))) for t in batch), ",")]
                for batch in Iterators.partition(list, BATCH)]
    end
    if start === stop === nothing
        step === nothing || throw(InvalidQuery("a step needs start and stop"))
        return [["TLIST" => quoted(decimal(julian(Dates.now(Dates.UTC))))]]
    end
    (start === nothing || stop === nothing) &&
        throw(InvalidQuery("give both start and stop"))
    return [["START_TIME" => instant(start), "STOP_TIME" => instant(stop),
             "STEP_SIZE" => stepsize(step === nothing ? Dates.Day(1) : step)]]
end

# Asking

hastable(text) = occursin("\$\$SOE", text)

# What Horizons says, without the lines that name it and the lines of stars. A long list,
# such as the apparitions of a comet, is cut in its middle, as the last are the latest.
function said(text)
    lines = [rstrip(l) for l in split(text, '\n')]
    kept = filter(lines) do l
        !isempty(l) && !startswith(l, "***") && !startswith(l, "API VERSION") &&
            !startswith(l, "API SOURCE")
    end
    length(kept) > 30 && (kept = [first(kept, 12); "  ..."; last(kept, 17)])
    return join(kept, '\n')
end

# Why there is no table.
function refusal(text, target)
    occursin("No matches found", text) &&
        throw(ResolveError("Horizons knows no body $(repr(target))"))
    occursin(r"Multiple major-bodies match|Matching small-bodies", text) &&
        throw(ResolveError("$(repr(target)) does not name one body of Horizons; give its " *
                           "number, or the record number with a semicolon:\n" * said(text)))
    throw(InvalidQuery("Horizons rejected the query: " * said(text)))
end

function ask(horizons::Horizons, parameters, target)
    return trymirrors(horizons.mirrors) do mirror
        request = Request("GET", mirror; query = parameters)
        response = perform(request; check = false,
                           cacheif = r -> r.status == 200 && hastable(String(copy(r.body))))
        text = String(copy(response.body))
        response.status == 200 && hastable(text) && return text
        response.status >= 500 && throw(RemoteServiceError(string(request.url),
            response.status, "Horizons answered with a status of $(response.status)"))
        startswith(text, "API ") || throw(RemoteServiceError(string(request.url),
            response.status, "Horizons answered with something that cannot be read"))
        refusal(text, target)
    end
end

# Reading the table

# The names of the header that are no names for a column as they are.
const RENAMED = Dict("Date__(UT)__HR:MN" => "time", "Date__(UT)__HR:MN:SC.fff" => "time",
                     "Date_________JDUT" => "jd", "JDTDB" => "jd",
                     "Calendar Date (TDB)" => "time", "1-way_down_LT" => "lighttime",
                     "/r" => "lead")

# The names of the columns: those of Horizons with only letters and digits. The two that
# it leaves without one mark whether the Sun and the Moon light the sky.
function columnnames(header)
    names = String[]
    unnamed = 0
    for title in map(strip, header)
        name = if isempty(title)
            unnamed += 1
            get(("sun", "moon"), unnamed, "flag$unnamed")
        else
            get(RENAMED, title) do
                plain = replace(title, "_(ICRF)" => "", "(a-app)" => "app", "R.A." => "RA")
                filter(c -> isletter(c) || isdigit(c), plain)
            end
        end
        while name in names
            name *= "2"
        end
        push!(names, name)
    end
    return names
end

# The name of the body, the names of the columns and the rows of a table.
function readtable(text)
    lines = map(rstrip, split(text, '\n'))
    from = findfirst(==("\$\$SOE"), lines)
    to = findfirst(==("\$\$EOE"), lines)
    (from === nothing || to === nothing || from < 3) &&
        throw(RemoteServiceError("Horizons", 200, "the table of Horizons cannot be read"))
    cells(line) = (c = split(line, ','); isempty(last(c)) && pop!(c); c)
    names = columnnames(cells(lines[from-2]))
    rows = [String.(strip.(cells(line))) for line in lines[from+1:to-1]]
    all(row -> length(row) == length(names), rows) ||
        throw(RemoteServiceError("Horizons", 200, "the table of Horizons cannot be read"))
    found = match(r"Target body name: *(.*?) *(\{|$)"m, text)
    return found === nothing ? "" : String(found[1]), names, rows
end

const MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct",
                "Nov", "Dec")

# A date of Horizons, such as `2027-Jan-01 12:00`, as `DateTime` reads it. A date before
# the year 1 is left as it is.
function isotime(text)
    found = match(r"^(?:A\.D\. )?(\d{4})-(\w{3})-(\d{2}) (\d{2}:\d{2})(:\d{2})?(\.\d+)?$",
                  text)
    found === nothing && return String(text)
    month = findfirst(==(found[2]), MONTHS)
    month === nothing && return String(text)
    seconds = something(found[5], ":00")
    fraction = first(something(found[6], ".") * "000", 4)
    return "$(found[1])-$(lpad(month, 2, '0'))-$(found[3])T$(found[4])$seconds$fraction"
end

# The units of the columns of what an observer sees, which do not depend on the request.
const SEEN = Dict("jd" => "d", "RA" => "deg", "DEC" => "deg", "RAapp" => "deg",
                  "DECapp" => "deg", "Aziapp" => "deg", "Elevapp" => "deg",
                  "APmag" => "mag", "Tmag" => "mag", "Nmag" => "mag", "Sbrt" => "mag.arcsec-2",
                  "r" => "AU", "delta" => "AU", "rdot" => "km.s-1", "deldot" => "km.s-1",
                  "SOT" => "deg", "STO" => "deg", "lighttime" => "min", "Illu" => "%",
                  "angsep" => "arcsec", "Angdiam" => "arcsec", "dRAcosD" => "arcsec.h-1",
                  "dDECdt" => "arcsec.h-1")

# The units of vectors and elements follow the units that were asked for.
function measured(units)
    len, time = units == "AU-D" ? ("AU", "d") : units == "KM-S" ? ("km", "s") : ("km", "d")
    speed = "$len.$time-1"
    return Dict("jd" => "d", "X" => len, "Y" => len, "Z" => len, "RG" => len,
                "VX" => speed, "VY" => speed, "VZ" => speed, "RR" => speed, "LT" => time,
                "QR" => len, "A" => len, "AD" => len, "IN" => "deg", "OM" => "deg",
                "W" => "deg", "MA" => "deg", "TA" => "deg", "Tp" => "d",
                "N" => "deg.$time-1", "PR" => time)
end

# The columns that are always text, though they may look like numbers.
const TEXTS = ("time", "sun", "moon", "vis", "lead", "Cnst")

# A column of numbers if every value of it is one, and of text otherwise.
function column(name, values)
    name == "time" && return "char", String[isotime(v) for v in values]
    name in TEXTS && return "char", String.(values)
    empty(v) = isempty(v) || v == "n.a."
    all(v -> empty(v) || tryparse(Float64, v) !== nothing, values) ||
        return "char", String.(values)
    return "double", [empty(v) ? missing : parse(Float64, v) for v in values]
end

# Ask for a table of a kind, once for each set of times, and put the answers together.
function fetchtable(horizons::Horizons, kind, target, parameters, when, units, name)
    wanted = body(target)
    common = ["format" => "text", "OBJ_DATA" => quoted("NO"), "MAKE_EPHEM" => quoted("YES"),
              "EPHEM_TYPE" => quoted(kind), "COMMAND" => quoted(wanted),
              "CSV_FORMAT" => quoted("YES")]
    called, names, rows = "", String[], Vector{String}[]
    for moment in when
        called, found, more = readtable(ask(horizons, [common; parameters; moment], wanted))
        isempty(names) && (names = found)
        found == names ||
            throw(RemoteServiceError("Horizons", 200, "the tables of Horizons differ"))
        append!(rows, more)
    end
    text(n) = VOTable.Field(; name = n, datatype = "char", arraysize = "*")
    fields = VOTable.Field[text("target")]
    values = AbstractVector[fill(called, length(rows))]
    for (i, n) in enumerate(names)
        type, cells = column(n, [row[i] for row in rows])
        push!(fields, type == "char" ? text(n) :
              VOTable.Field(; name = n, datatype = type, unit = get(units, n, "")))
        push!(values, cells)
    end
    return Result(VOTable.Table(fields, values; name))
end

# Queries

function quantitylist(quantities)
    quantities === :usual && return USUAL
    quantities === :all && return "A"
    list = quantities isa Integer ? [quantities] : quantities
    list isa AbstractString && return checktext(list, "a list of quantities")
    list isa AbstractVector{<:Integer} && !isempty(list) && return join(list, ",")
    throw(InvalidQuery("not a list of quantities: $(repr(quantities))"))
end

"""
    ephemeris(horizons::Horizons, target; center, start, stop, step, times, quantities)
        -> AstroQuery.Result

What an observer sees of a body: where it is in the sky, how bright, how far, and so on.

- `center`: where it is seen from: a code of Horizons, by default `"500@399"`, the middle
  of the Earth; the code of an observatory, such as `"568"`; or a place on the Earth, such as
  `(lon = -155.47u"°", lat = 19.82u"°", height = 4.2u"km")`, with east longitudes positive.
- `start`, `stop`, `step`: a span of time and the step through it. A time is a `DateTime`,
  a `Date`, a Julian date or a text that Horizons reads. A step is a `Minute`, `Hour`,
  `Day`, `Week`, `Month` or `Year`, by default `Day(1)`, or a number of equal intervals.
- `times`: in place of a span, one time or a vector of them. A time is a `DateTime`, a
  `Date` or a Julian date.
- With neither, the time is now.
- `quantities`: the numbers of the [quantities of
  Horizons](https://ssd.jpl.nasa.gov/horizons/manual.html#output), `:usual`, the default, or
  `:all`.

Times are in UT. The columns begin with the `target`, the `time`, the Julian date `jd`, and
the marks `sun` and `moon` of a lit sky; those of the usual quantities are `RA`, `DEC`
(degrees), `APmag` and `Sbrt` (magnitudes), `r` and `delta` (AU) with their rates `rdot` and
`deldot` (km/s), and `SOT`, `lead` and `STO` (the elongation, whether the body leads or
trails the Sun, and the phase angle). The names are those of Horizons with only letters and
digits. A value that Horizons does not have is `missing`.
"""
function AstroQuery.ephemeris(horizons::Horizons, target; center = "500@399",
                              start = nothing, stop = nothing, step = nothing,
                              times = nothing, quantities = :usual)
    parameters = [place(center); "ANG_FORMAT" => quoted("DEG");
                  "CAL_FORMAT" => quoted("BOTH"); "TIME_DIGITS" => quoted("FRACSEC");
                  "QUANTITIES" => quoted(quantitylist(quantities))]
    return fetchtable(horizons, "OBSERVER", target, parameters,
                      moments(start, stop, step, times), SEEN, "ephemeris")
end

const PLANES = (ecliptic = "ECLIPTIC", frame = "FRAME", equator = "BODY EQUATOR")

# The parameters that vectors and elements share.
function geometry(center, units, plane)
    units in ("AU-D", "KM-S", "KM-D") || throw(InvalidQuery(
        "not the units of Horizons: $(repr(units)); use \"AU-D\", \"KM-S\" or \"KM-D\""))
    haskey(PLANES, plane) || throw(InvalidQuery(
        "not a plane: $(repr(plane)); use :ecliptic, :frame or :equator"))
    return [place(center); "OUT_UNITS" => quoted(units);
            "REF_PLANE" => quoted(PLANES[plane])]
end

"""
    vectors(horizons::Horizons, target; center, start, stop, step, times, units, plane)
        -> AstroQuery.Result

The position and velocity of a body.

- `center`: what they are measured from, by default `"500@10"`, the middle of the Sun;
  `"500@0"` is the barycentre of the Solar System and `"500@399"` the middle of the Earth.
- `start`, `stop`, `step`, `times`: when, as for
  [`ephemeris`](@ref AstroQuery.ephemeris(::AstroQuery.Horizons, ::Any)).
- `units`: `"AU-D"`, the default, `"KM-S"` or `"KM-D"`.
- `plane`: the plane of `X` and `Y`: `:ecliptic`, the default, that of the year 2000;
  `:frame`, the equator of the reference frame (ICRF); or `:equator`, that of the center.

Times are in TDB. The columns are the `target`, the Julian date `jd`, the `time`, the
position `X`, `Y`, `Z`, the velocity `VX`, `VY`, `VZ`, the light time `LT`, the distance
`RG` and its rate `RR`.
"""
function AstroQuery.vectors(horizons::Horizons, target; center = "500@10", start = nothing,
                            stop = nothing, step = nothing, times = nothing,
                            units = "AU-D", plane = :ecliptic)
    return fetchtable(horizons, "VECTORS", target, geometry(center, units, plane),
                      moments(start, stop, step, times), measured(units), "vectors")
end

"""
    elements(horizons::Horizons, target; center, start, stop, step, times, units, plane)
        -> AstroQuery.Result

The orbital elements of a body at each of the times: those of the two-body orbit that has
its position and velocity then.

The keywords are those of
[`vectors`](@ref AstroQuery.vectors(::AstroQuery.Horizons, ::Any)). The columns are the
`target`, the Julian date `jd`, the `time`, and those of Horizons: the eccentricity `EC`,
periapsis distance `QR`, inclination `IN`, longitude of the node `OM`, argument of periapsis
`W`, time of periapsis `Tp`, mean motion `N`, mean anomaly `MA`, true anomaly `TA`,
semi-major axis `A`, apoapsis distance `AD` and period `PR`. Angles are in degrees.
"""
function AstroQuery.elements(horizons::Horizons, target; center = "500@10", start = nothing,
                             stop = nothing, step = nothing, times = nothing,
                             units = "AU-D", plane = :ecliptic)
    return fetchtable(horizons, "ELEMENTS", target, geometry(center, units, plane),
                      moments(start, stop, step, times), measured(units), "elements")
end

end # module
