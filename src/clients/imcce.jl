# Queries of two services of IMCCE, the Institut de mécanique céleste et de calcul des
# éphémérides of the Paris Observatory, which are about the bodies of the Solar System:
# Miriade computes where a body is, and SkyBoT finds the known bodies that are in a part of
# the sky at a time. The client is written with the public names of AstroQuery only, so that
# it could be a package of its own.
#
# Both answer with a VOTable, whose positions are in sexagesimal text. A query that they
# refuse gets a table that says why in its status, with HTTP status 400 or 422, and for
# SkyBoT an empty field is such a refusal too, which is turned into a table without rows.
module ImcceClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, ResolveError, Result, VO, VOTable, currenttimeout, ephemeris,
    perform, preferred, region, servers, trymirrors
using Dates: Dates
using Printf: @sprintf
using Unitful: DimensionError, Quantity, ustrip, @u_str

export Miriade, Skybot

const EPHEMERIDES = Tuple(row.url for row in servers("miriade"; kind = "api"))
const BODIES = Tuple(row.url for row in servers("skybot"; kind = "api"))

# The name that the services are told the caller has.
const CALLER = "AstroQuery.jl"

# The most dates that Miriade computes in one request, and the longest step.
const MOST = 5000
const LONGEST = 100 * 86400

# The radius around an object, in degrees, for a query of SkyBoT that names none: ten
# arcminutes.
const RADIUS = 1 / 6

# What the services call each kind of body that Miriade knows.
const TYPES = Dict("asteroid" => "Asteroid", "comet" => "Comet", "planet" => "Planet",
                   "dwarfplanet" => "Dwarf Planet", "satellite" => "Satellite")

# Both of them

# A time is asked as a text, which the services read as a date, or as a Julian date.
instant(time::Dates.DateTime) = Dates.format(time, "yyyy-mm-ddTHH:MM:SS")
instant(time::Dates.Date) = Dates.format(time, "yyyy-mm-dd")
function instant(time::Real)
    isfinite(time) || throw(InvalidQuery("not a Julian date: $time"))
    return @sprintf("%.6f", time)
end
function instant(time::AbstractString)
    isempty(strip(time)) && throw(InvalidQuery("a time cannot be empty"))
    return String(strip(time))
end
instant(time) = throw(InvalidQuery("not a time: $(repr(time))"))

now() = Dates.trunc(Dates.now(Dates.UTC), Dates.Second)

# The Julian date of a time that can be calculated with.
julian(time::Dates.DateTime) = Dates.datetime2julian(time)
julian(time::Dates.Date) = julian(Dates.DateTime(time))
julian(time::Real) = Float64(time)
julian(time) = throw(InvalidQuery(
    "give a DateTime, a Date or a Julian date, not $(repr(time)), to count the dates"))

# The observer is the code of an observatory of the IAU, as `"568"` for Mauna Kea, or a place
# that the service knows, such as `"@sun"`.
function observercode(observer::Union{AbstractString,Symbol})
    text = String(strip(String(observer)))
    occursin(r"^@?[A-Za-z0-9_.-]{1,40}$", text) ||
        throw(InvalidQuery("not the code of an observer: $(repr(observer))"))
    return text
end
observercode(observer::Integer) = observercode(lpad(string(observer), 3, '0'))
observercode(observer) = throw(InvalidQuery("not the code of an observer: $(repr(observer))"))

# The text of a message of a service without the name of its method.
function reason(message)
    text = replace(message, r"^\s*(?:Miriade|Skybot|SkyBoT)[\w. ]*->\s*" => "")
    return String(strip(replace(text, r"^\s*(?:Bad request|Error):\s*" => "")))
end

# Ask a mirror, and read the table that it sends.
function ask(mirrors, name, parameters; unknown = nothing, empty = nothing)
    return trymirrors(mirrors) do mirror
        request = Request("GET", mirror; query = parameters, cache = name, repeatable = true,
                          timeout = max(currenttimeout(), 60.0))
        response = perform(request; check = false,
                           cacheif = r -> r.status == 200 && VO.status(r).state === :ok)
        said = VO.status(response)
        if said.state === :error && response.status in (200, 400, 422)
            message = reason(said.message)
            empty !== nothing && occursin(empty, message) && return nothing
            unknown !== nothing && occursin(unknown, message) &&
                throw(ResolveError(message))
            throw(InvalidQuery(message))
        end
        response.status == 200 || throw(RemoteServiceError(string(request.url), response.status,
            "the service answered with a status of $(response.status)"))
        unreadable(why) = throw(VO.failure(request, response, why))
        said.state === :ok || unreadable("is not a result")
        tables = try
            VOTable.read(response.body)
        catch err
            err isa VOTable.FormatError || rethrow()
            unreadable("cannot be read")
        end
        length(tables) == 1 || unreadable("does not hold one table")
        return only(tables), request, response
    end
end

# The columns of a table, by name.
function columnsof(table)
    fields = VOTable.fields(table)
    return Dict{String,Int}(f.name => i for (i, f) in enumerate(fields)), fields
end

# The value of sexagesimal text, as in `+00 27 20.49921`, whose sign is for the whole of it:
# a number, or `missing` if there is none.
function sexagesimal(text)
    ismissing(text) && return missing
    found = match(r"^\s*([+-]?)\s*(\d+)[\s:]+(\d+)[\s:]+(\d+(?:\.\d*)?)\s*$", String(text))
    found === nothing && return nothing
    value = parse(Float64, found[2]) + parse(Float64, found[3]) / 60 +
            parse(Float64, found[4]) / 3600
    return found[1] == "-" ? -value : value
end

# Degrees from the hours or degrees of a column of sexagesimal text, or throws a `nothing`.
function degrees(texts, factor)
    values = Union{Missing,Float64}[]
    for text in texts
        found = sexagesimal(text)
        found === nothing && return nothing
        push!(values, ismissing(found) ? missing : factor * found)
    end
    return any(ismissing, values) ? values : Float64.(values)
end

field(name; datatype = "double", unit = "", ucd = "", description = "") =
    VOTable.Field(; name, datatype, unit, ucd, description)

# Miriade

"""
    Miriade(; mirrors)

[Miriade](https://ssp.imcce.fr/webservices/miriade/), the virtual observatory service of IMCCE
that computes the ephemerides of the planets, their satellites, the asteroids and the comets.
[`ephemeris`](@ref AstroQuery.ephemeris(::AstroQuery.Miriade, ::Any)) gives where a body is,
and how it looks, at a time or at a series of them:

```julia
using AstroQuery, Dates

miriade = Miriade()
ephemeris(miriade, "Ceres"; start = DateTime(2027, 1, 1), stop = DateTime(2027, 1, 10))
```

The `mirrors` are the addresses of the service, by default the one that `servers("miriade")`
lists. Set the preference `miriade` of AstroQuery to use another.
"""
struct Miriade <: AbstractService
    mirrors::Mirrors
end

Miriade(; mirrors = preferred("miriade", EPHEMERIDES)) = Miriade(Mirrors(mirrors))

Base.show(io::IO, miriade::Miriade) = print(io, "Miriade(", repr(first(miriade.mirrors)), ")")

# A name goes into the address, so it is checked: letters, digits and what the names of
# bodies are made of, such as `a:Ceres`, `1999 TC36` and `c:P/Halley`.
function bodyname(name::AbstractString)
    text = String(strip(name))
    occursin(r"^[\p{L}\p{N} :/_.'()+*-]{1,100}$", text) ||
        throw(InvalidQuery("not the name of a body: $(repr(name))"))
    return text
end
bodyname(name) = throw(InvalidQuery("not the name of a body: $(repr(name))"))

bodytype(::Nothing) = nothing

function bodytype(type::Union{AbstractString,Symbol})
    key = replace(lowercase(String(type)), r"[\s_-]" => "")
    haskey(TYPES, key) || throw(InvalidQuery(
        "the type of a body is one of $(join(repr.(sort!(collect(values(TYPES)))), ", ")), " *
        "not $(repr(type))"))
    return TYPES[key]
end
bodytype(type) = throw(InvalidQuery("not a type of body: $(repr(type))"))

# The step between dates, in seconds.
seconds(step::Dates.Period) = Dates.toms(step) / 1000
seconds(step::Quantity) = try
    Float64(ustrip(u"s", step))
catch err
    err isa DimensionError || rethrow()
    throw(InvalidQuery("a step is a time, not $(repr(step))"))
end
seconds(step::Real) = Float64(step) * 86400
seconds(step) = throw(InvalidQuery("not a step: $(repr(step))"))

# The step as the service reads it: the longest unit that holds a whole number of it.
function stepsize(secs)
    (isfinite(secs) && 0 < secs <= LONGEST) || throw(InvalidQuery(
        "a step is longer than nothing and at most 100 days, not $(secs) seconds"))
    for (size, unit) in ((86400, "d"), (3600, "h"), (60, "m"))
        secs % size == 0 && return string(round(Int, secs / size), unit)
    end
    return @sprintf("%.6g", secs) * "s"
end

# The first date, how many there are, and the step between them.
function dates(start, stop, step)
    first = start === nothing ? now() : start
    if stop === nothing
        step === nothing || throw(InvalidQuery("a step needs a stop"))
        return instant(first), 1, nothing
    end
    secs = seconds(step === nothing ? Dates.Day(1) : step)
    size = stepsize(secs)
    span = (julian(stop) - julian(first)) * 86400
    isfinite(span) || throw(InvalidQuery("the start and the stop are not times"))
    span >= 0 || throw(InvalidQuery("the stop is before the start"))
    count = floor(Int, min(span / secs + 1e-6, MOST + 1)) + 1
    count <= MOST || throw(InvalidQuery(
        "that is more than $MOST dates, which is the most that Miriade gives in one query"))
    return instant(first), count, size
end

# The ephemeris as a table: the date and its Julian date, and the position in degrees.
function ephemeristable(table, request, response)
    index, fields = columnsof(table)
    for needed in ("Date", "RA", "DEC")
        haskey(index, needed) ||
            throw(VO.failure(request, response, "has no column $needed"))
    end
    ra = degrees(table[index["RA"]], 15)
    dec = degrees(table[index["DEC"]], 1)
    (ra === nothing || dec === nothing) &&
        throw(VO.failure(request, response, "has a position that cannot be read"))
    when = String[String(strip(String(t))) for t in table[index["Date"]]]
    jd = try
        Float64[Dates.datetime2julian(Dates.DateTime(t[1:min(end, 23)], Dates.dateformat"yyyy-mm-ddTHH:MM:SS.s"))
                for t in when]
    catch err
        err isa ArgumentError || rethrow()
        throw(VO.failure(request, response, "has a date that cannot be read"))
    end
    columns = VOTable.Field[VOTable.Field(; name = "time", datatype = "char", arraysize = "*"),
                            field("jd"; unit = "d")]
    values = AbstractVector[when, jd]
    for (i, f) in enumerate(fields)
        f.name == "Date" && continue
        if f.name in ("RA", "DEC")
            push!(columns, field(f.name; unit = "deg", ucd = f.ucd,
                                 description = f.description))
            push!(values, f.name == "RA" ? ra : dec)
        else
            name = replace(f.name, r"[^A-Za-z0-9_]" => "")
            push!(columns, VOTable.Field(; name, datatype = f.datatype, arraysize = f.arraysize,
                                         unit = f.unit, ucd = f.ucd, description = f.description))
            push!(values, table[i])
        end
    end
    return Result(VOTable.Table(columns, values; name = "ephemeris"))
end

"""
    ephemeris(miriade::Miriade, target; type, observer, start, stop, step) -> AstroQuery.Result

Where a body is in the sky, and how it looks, as an observer sees it.

- `target`: the name of the body, as Miriade reads it: the name of a planet, a satellite,
  an asteroid or a comet, such as `"Mars"`, `"Io"`, `"Ceres"`, `"1999 TC36"` or `"1P"`, or
  that with its kind before a colon, as in `"a:Ceres"`, `"p:Mars"`, `"c:P/Halley"`. A body that
  Miriade does not know throws a [`ResolveError`](@ref AstroQuery.ResolveError).
- `type`: the kind of body, `:asteroid`, `:comet`, `:planet`, `:dwarfplanet` or `:satellite`,
  to tell bodies of one name apart.
- `observer`: the code of the IAU for an observatory, such as `"568"`, or `"500"` for the
  middle of the Earth, the default, or a place such as `"@sun"`.
- `start`, `stop`, `step`: the first date, the last and the step between them. A time is a
  `DateTime`, a `Date`, a Julian date or a text that Miriade reads, but a `stop` is not a
  text. The step is a `Day`, `Hour`, `Minute` or `Second`, or a time with a unit, by default
  one day, but at most 100 days, and a query holds at most 5000 dates. The start is now by
  default; without a stop there is that one date.

The times are in UTC. The columns are the `time` of each row and its Julian date `jd`, the
position `RA` and `DEC` in degrees, as seen from the observer, with their motion `dRAcosDEC`
and `dDEC` (arcseconds a minute), the distance of the observer `Dobs` (au), the magnitude
`VMag`, the phase angle `Phase` and the elongation from the Sun `Elong` (degrees), and the
radial velocity `RV` (km/s), as far as Miriade gives them for the body.
"""
function AstroQuery.ephemeris(miriade::Miriade, target; type = nothing, observer = "500",
                              start = nothing, stop = nothing, step = nothing)
    name = bodyname(target)
    kind = bodytype(type)
    from, count, size = dates(start, stop, step)
    asked = ["-name" => name, "-ep" => from, "-nbd" => string(count),
             "-observer" => observercode(observer), "-mime" => "votable", "-from" => CALLER]
    kind === nothing || push!(asked, "-type" => kind)
    size === nothing || push!(asked, "-step" => size)
    table, request, response = ask(miriade.mirrors, "miriade", asked;
                                   unknown = r"not found in the database|unknown (target|object|body)"i)
    return ephemeristable(table, request, response)
end

# SkyBoT

"""
    Skybot(; mirrors)

[SkyBoT](https://ssp.imcce.fr/webservices/skybot/), the service of IMCCE that finds the known
bodies of the Solar System, asteroids, planets, their satellites and comets, that are in a
part of the sky at a time. It answers
`query` for coordinates or the name of an object, with a `radius`, or a `width` and a
`height`:

```julia
using AstroQuery, Dates, Unitful

query(Skybot(), "M 31"; radius = 0.5u"°", epoch = DateTime(2027, 1, 1))
```

The `mirrors` are the addresses of the service, by default the one that `servers("skybot")`
lists. Set the preference `skybot` of AstroQuery to use another.
"""
struct Skybot <: AbstractService
    mirrors::Mirrors
end

Skybot(; mirrors = preferred("skybot", BODIES)) = Skybot(Mirrors(mirrors))

Base.show(io::IO, skybot::Skybot) = print(io, "Skybot(", repr(first(skybot.mirrors)), ")")

# The columns that each level of output adds to those before it, as SkyBoT names them, with
# their datatype and unit.
const LEVELS = (
    object = [("Num", "int", ""), ("Name", "char", ""), ("RA", "double", "deg"),
              ("DEC", "double", "deg"), ("Class", "char", ""), ("Mv", "float", "mag"),
              ("ErrPos", "float", "arcsec"), ("d", "float", "arcsec")],
    basic = [("dRAcosDec", "double", "arcsec/h"), ("dDEC", "double", "arcsec/h"),
             ("Dgeo", "double", "AU"), ("Dhelio", "double", "AU")],
    obs = [("Phase", "double", "deg"), ("SolElong", "double", "deg")],
    all = [("Px", "double", "AU"), ("Py", "double", "AU"), ("Pz", "double", "AU"),
           ("Vx", "double", "AU/d"), ("Vy", "double", "AU/d"), ("Vz", "double", "AU/d"),
           ("JDRef", "double", "d")],
)

# The columns of each output, in the order of SkyBoT, whose link comes last.
function outputcolumns(level::Symbol)
    names = Symbol[:object, :basic, :obs, :all]
    chosen = names[1:findfirst(==(level), names)]
    return vcat((collect(getproperty(LEVELS, l)) for l in chosen)..., [("ExternalLink", "char", "")])
end

function level(columns)
    key = columns isa Union{AbstractString,Symbol} ? Symbol(lowercase(String(columns))) : nothing
    key in (:object, :basic, :obs, :all) || throw(InvalidQuery(
        "the columns are one of :object, :basic, :obs and :all, not $(repr(columns))"))
    return key
end

# A table that has none of the bodies.
function nobodies(columns)
    fields = VOTable.Field[]
    values = AbstractVector[]
    for (name, type, unit) in outputcolumns(columns)
        push!(fields, VOTable.Field(; name, datatype = type, unit,
                                    arraysize = type == "char" ? "*" : ""))
        push!(values, type == "char" ? String[] : type == "int" ? Union{Missing,Int}[] :
                      type == "float" ? Union{Missing,Float32}[] : Union{Missing,Float64}[])
    end
    return VOTable.Table(fields, values; name = "skybot")
end

# The number of a body, or `missing` for the bodies that have none.
function number(texts)
    numbers = Union{Missing,Int}[]
    for text in texts
        ismissing(text) && (push!(numbers, missing); continue)
        t = strip(String(text))
        (isempty(t) || t == "-") && (push!(numbers, missing); continue)
        value = tryparse(Int, t)
        value === nothing && return nothing
        push!(numbers, value)
    end
    return numbers
end

# The table of bodies: the position is in degrees, as the service gives it besides its
# sexagesimal text, and the number of a body is a number.
function bodiestable(table, request, response, keep)
    index, fields = columnsof(table)
    for needed in ("Name", "_RAJ2000", "_DECJ2000")
        haskey(index, needed) || throw(VO.failure(request, response, "has no column $needed"))
    end
    columns = VOTable.Field[]
    values = AbstractVector[]
    for (i, f) in enumerate(fields)
        f.name in ("DEC", "_RAJ2000", "_DECJ2000") && continue
        data = table[i]
        if f.name == "Num"
            numbers = number(data)
            numbers === nothing &&
                throw(VO.failure(request, response, "has a number that cannot be read"))
            push!(columns, field("Num"; datatype = "int", description = f.description))
            push!(values, numbers)
        elseif f.name == "RA"
            push!(columns, field("RA"; unit = "deg", ucd = "pos.eq.ra;meta.main",
                                 description = "Astrometric J2000 right ascension"))
            push!(values, table[index["_RAJ2000"]])
            push!(columns, field("DEC"; unit = "deg", ucd = "pos.eq.dec;meta.main",
                                 description = "Astrometric J2000 declination"))
            push!(values, table[index["_DECJ2000"]])
        else
            push!(columns, f)
            push!(values, data)
        end
    end
    keep === nothing || (values = AbstractVector[v[1:keep] for v in values])
    return VOTable.Table(columns, values; name = "skybot")
end

# What to look for: the codes of the kinds of body, as one text of three digits.
function bodycode(bodies)
    list = bodies isa Union{AbstractString,Symbol} ? (bodies,) : bodies
    kinds = Symbol[Symbol(lowercase(String(b))) for b in list]
    all(in((:asteroids, :planets, :comets)), kinds) && !isempty(kinds) ||
        throw(InvalidQuery("the bodies are among :asteroids, :planets and :comets, " *
                           "not $(repr(bodies))"))
    return join((k in kinds ? '1' : '0' for k in (:asteroids, :planets, :comets)))
end

# An error of position, in arcseconds.
function limit(error::Real)
    error >= 0 || throw(InvalidQuery("a limit of the error is not negative, not $(error)"))
    return string(error)
end
function limit(error::Quantity)
    angle = try
        ustrip(u"°", error) * 3600
    catch err
        err isa DimensionError || rethrow()
        throw(InvalidQuery("the limit of the error is an angle, not $(repr(error))"))
    end
    return limit(angle)
end
limit(error) = throw(InvalidQuery("not a limit of the error: $(repr(error))"))

"""
    query(skybot::Skybot, name; epoch, observer, bodies, uncertainty, columns, maxrec)
        -> AstroQuery.Result

The known bodies of the Solar System around the object called `name`, which is resolved
with [`resolve`](@ref AstroQuery.resolve). The radius is 10 arcminutes. For another radius,
give one with the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(skybot::Skybot, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(skybot, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(skybot::Skybot, target; radius, epoch, observer, bodies, uncertainty, columns, maxrec)
        -> AstroQuery.Result
    query(skybot::Skybot, target; width, height, epoch, ...)

The known bodies of the Solar System that are in a circle or a rectangle around `target`, which
is an object name or coordinates, at a time. A name is resolved with
[`resolve`](@ref AstroQuery.resolve).

- `epoch`: the time, a `DateTime`, a `Date`, a Julian date or a text that SkyBoT reads, by
  default now. SkyBoT has the bodies from 1889 to 2060.
- `observer`: the code of the IAU for an observatory, `"500"` for the middle of the Earth,
  the default.
- `bodies`: the kinds of body to look for, any of `:asteroids`, `:planets` and `:comets`,
  by default all of them.
- `uncertainty`: the largest error of the position that is let through, in arcseconds or an
  angle, or 0 for any. The default is that of SkyBoT, 120 arcseconds.
- `columns`: how much is given of each body: `:object`, `:basic`, the default, `:obs` or
  `:all`.
- `maxrec`: the most rows that are asked for. A result that was cut short is returned with a
  warning, and `istruncated` is then `true`.

The columns include the `Num`ber of a body, which is `missing` if it has none, its `Name`, the
position `RA` and `DEC` in degrees, its `Class`, its magnitude `Mv`, the error of its position
`ErrPos` and its distance `d` from the middle (arcseconds); `:basic` adds its motion `dRAcosDec`
and `dDEC` (arcseconds an hour) and its distances `Dgeo` and `Dhelio` (au), `:obs` its `Phase`
and `SolElong`, and `:all` its heliocentric position `Px`, `Py` and `Pz`, velocity `Vx`, `Vy` and
`Vz` and the date `JDRef` of both. The last is the `ExternalLink` to its card. A rectangle is
given to SkyBoT as the sizes along the right ascension and the declination, in degrees. Nothing
in the field is a table without rows.

```julia
query(Skybot(), parsecoords("10.68 41.27"); radius = 0.5u"°", epoch = DateTime(2027, 1, 1))
```
"""
function AstroQuery.queryregion(skybot::Skybot, area::Union{Cone,Box}; epoch = nothing,
                                observer = "500", bodies = (:asteroids, :planets, :comets),
                                uncertainty = nothing, columns = :basic, maxrec = nothing)
    output = level(columns)
    asked = Pair{String,String}["-ep" => instant(epoch === nothing ? now() : epoch),
        "-ra" => @sprintf("%.9f", mod(round(rad2deg(area.center.ra); digits = 9), 360)),
        "-dec" => @sprintf("%.9f", rad2deg(area.center.dec))]
    if area isa Cone
        push!(asked, "-rd" => @sprintf("%.9f", area.radius))
    else
        push!(asked, "-bd" => @sprintf("%.9fx%.9f", area.width, area.height))
    end
    append!(asked, ["-mime" => "votable", "-output" => String(output),
                    "-observer" => observercode(observer), "-objFilter" => bodycode(bodies),
                    "-from" => CALLER])
    uncertainty === nothing || push!(asked, "-filter" => limit(uncertainty))
    if maxrec !== nothing
        maxrec isa Integer && maxrec >= 0 || throw(InvalidQuery(
            "maxrec is a number of rows, not $(repr(maxrec))"))
        # One more than is wanted tells whether there is more.
        push!(asked, "MAXREC" => string(maxrec + 1))
    end
    found = ask(skybot.mirrors, "skybot", asked; empty = r"No solar system object was found"i)
    found === nothing && return Result(nobodies(output))
    table, request, response = found
    count = length(table[1])
    cut = maxrec !== nothing && count > maxrec
    cut && @warn "the service cut the result short" maxrec
    return Result(bodiestable(table, request, response, cut ? maxrec : nothing); truncated = cut)
end

end # module
