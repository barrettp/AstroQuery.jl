# Queries of the Minor Planet Center (MPC): what asteroids and comets are called, their orbits,
# the observations that the orbits are fitted to, and the codes of the observatories. The
# client is written with the public names of AstroQuery only, so that it could be a package of
# its own.
#
# The programs of the MPC are asked with a GET that carries a JSON body, and answer in JSON. A
# body that they do not know is named in an answer with `found` of 0, or of 2 and more, with a
# list of the bodies, if the name is shared.
module MpcClient

using ..AstroQuery: AstroQuery, AbstractService, InvalidQuery, Mirrors, RemoteServiceError,
    Request, ResolveError, Result, VOTable, currenttimeout, elements, observations,
    observatories, perform, preferred, properties, readjson, servers, trymirrors
using Dates: Dates, Date, DateTime, Millisecond

export Mpc

const MIRRORS = Tuple(row.url for row in servers("mpcdata"; kind = "api"))

# The modified Julian date of the day 0 of the calendar of the observations.
const MJDORIGIN = Date(1858, 11, 17)

# A request for all the observations of a body can be large.
const TIMEOUT = 300.0

"""
    Mpc(; mirrors)

The [Minor Planet Center](https://minorplanetcenter.net/) (MPC), which keeps the names, the
orbits and the observations of asteroids and comets. `query` identifies a body,
[`elements`](@ref AstroQuery.elements(::AstroQuery.Mpc, ::Any)) gives its orbit,
[`properties`](@ref AstroQuery.properties(::AstroQuery.Mpc, ::Any)) what its orbit says of
the body itself, [`observations`](@ref) its observations and [`observatories`](@ref) the
places that they were made at:

```julia
using AstroQuery

mpc = Mpc()
query(mpc, "Sedna")
elements(mpc, "Sedna")
observations(mpc, "2023 FW14")
observatories(mpc; words = "haleakala")
```

A body is named by its number, its name or its designation, such as `433`, `"Eros"`,
`"1P"` or `"2003 VB12"`. A name that no body has, or that several share, throws a
[`ResolveError`](@ref AstroQuery.ResolveError).

The `mirrors` are the addresses of the programs of the MPC, by default the one that
`servers("mpcdata")` lists. Set the preference `mpcdata` of AstroQuery to use another.
"""
struct Mpc <: AbstractService
    mirrors::Mirrors
end

Mpc(; mirrors = preferred("mpcdata", MIRRORS)) = Mpc(Mirrors(mirrors))

Base.show(io::IO, mpc::Mpc) = print(io, "Mpc(", repr(first(mpc.mirrors)), ")")

# Asking

# A text as JSON.
function jsontext(text::AbstractString)
    any(iscntrl, text) && throw(InvalidQuery("not the name of a body: $(repr(String(text)))"))
    return string('"', replace(text, '\\' => "\\\\", '"' => "\\\""), '"')
end

jsonlist(texts) = string('[', join(jsontext.(texts), ", "), ']')

# The note that an answer to a refused request carries.
function reason(text)
    value = try
        readjson(text)
    catch err
        err isa ArgumentError || rethrow()
        return nothing
    end
    value isa AbstractDict && haskey(value, "message") ? String(string(value["message"])) : nothing
end

# What a program answers to `payload`, as a text. A refusal of the input is the caller's
# mistake, and another is the service's.
function ask(mpc::Mpc, program, payload; cache = nothing)
    return trymirrors(mpc.mirrors) do mirror
        request = Request("GET", rstrip(mirror, '/') * "/" * program;
                          headers = ["Content-Type" => "application/json"], body = payload,
                          timeout = max(currenttimeout(), TIMEOUT), cache)
        response = perform(request; check = false,
                           cacheif = r -> r.status == 200)
        text = String(copy(response.body))
        response.status == 200 && return text
        why = something(reason(text), "the service answered with an error")
        occursin("input_error", text) && throw(InvalidQuery(why))
        throw(RemoteServiceError(string(request.url), response.status, why))
    end
end

function readanswer(text, url)
    try
        return readjson(text)
    catch err
        err isa ArgumentError || rethrow()
        throw(RemoteServiceError(url, 200, "the answer is not JSON"))
    end
end

# Names

name(id::AbstractString) = begin
    clean = String(strip(id))
    isempty(clean) && throw(InvalidQuery("the name of a body cannot be empty"))
    return clean
end
name(number::Integer) = string(number)
name(other) = throw(InvalidQuery("not the name of a body: $(repr(other))"))

listed(id::Union{AbstractString,Integer}) = [name(id)]
listed(ids::AbstractVector) = isempty(ids) ?
    throw(InvalidQuery("name at least one body")) : unique!(String[name(id) for id in ids])
listed(other) = throw(InvalidQuery("not the name of a body: $(repr(other))"))

text(value) = ismissing(value) ? missing : String(string(value))

# The bodies that the MPC says each name is of, in the order of the names.
function identify(mpc::Mpc, ids::Vector{String})
    answer = ask(mpc, "query-identifier", "{\"ids\": $(jsonlist(ids))}")
    value = readanswer(answer, "query-identifier")
    value isa AbstractDict || throw(RemoteServiceError("query-identifier", 200,
        "the answer is not a list of bodies"))
    found = Dict{String,Any}[]
    for id in ids
        entry = get(value, id, nothing)
        entry isa AbstractDict || throw(RemoteServiceError("query-identifier", 200,
            "the answer has nothing for $(repr(id))"))
        count = get(entry, "found", 0)
        count == 1 || throw(ResolveError(refused(id, entry, count)))
        push!(found, entry)
    end
    return found
end

function refused(id, entry, count)
    count == 0 && return "the Minor Planet Center knows no body $(repr(id))"
    listed = get(entry, "disambiguation_list", missing)
    names = listed isa AbstractVector ?
        join(("$(get(b, "permid", "?")) ($(get(b, "group", "")))" for b in listed if b isa AbstractDict), ", ") : ""
    return "several bodies are called $(repr(id)): $names; name one by its number"
end

# What the other programs are asked for: the number of a body, or its designation.
function designation(entry)
    permid = get(entry, "permid", missing)
    ismissing(permid) || return String(permid)
    return String(entry["unpacked_primary_provisional_designation"])
end

one(mpc::Mpc, id) = only(identify(mpc, listed(id)))

# Tables

field(name, datatype, unit = "") = VOTable.Field(; name, datatype, unit,
    arraysize = datatype == "char" ? "*" : "")

function table(name, columns)
    values = AbstractVector[last(c) for c in columns]
    return Result(VOTable.Table(VOTable.Field[first(c) for c in columns], values; name))
end

# A column that has `missing` only if it needs it.
tight(values::AbstractVector) = any(ismissing, values) ? values : collect(nonmissingtype(eltype(values)), values)

# Identification

"""
    query(mpc::Mpc, body) -> AstroQuery.Result
    query(mpc::Mpc, bodies) -> AstroQuery.Result

Identify bodies: one or a list, each a number, a name or a designation. A row for each
body has the `id` that was asked, its `name`, `permid` (its number, or the number and `P` of
a periodic comet; `missing` if it has none), the primary provisional `designation`, its
`iau` designation, its `type` (`"Minor Planet"` or `"Comet"`), the `packed` form of its
designation, and the `citation` of its name, if it has one.

```julia
query(Mpc(), ["Sedna", 433, "2004 MN4"])
```

A name that no body has, or that bodies of several kinds share, such as `"Halley"`, throws
a [`ResolveError`](@ref AstroQuery.ResolveError); the bodies are told apart by their
numbers.
"""
function AstroQuery.query(mpc::Mpc, bodies::Union{AbstractString,Integer,AbstractVector};
                          radius = nothing)
    radius === nothing || throw(InvalidQuery("the Minor Planet Center names bodies, it does " *
                                             "not search a place"))
    ids = listed(bodies)
    found = identify(mpc, ids)
    column(key) = Union{Missing,String}[text(get(e, key, missing)) for e in found]
    citation = Union{Missing,String}[
        ismissing(c) || c == "\\N" ? missing : strip(replace(c, "<br>" => " ")) for c in column("citation")]
    type = Union{Missing,String}[
        (t = get(e, "object_type", missing); t isa AbstractVector ? text(first(t)) : missing)
        for e in found]
    return table("bodies", [
        field("id", "char") => ids,
        field("name", "char") => tight(column("name")),
        field("permid", "char") => tight(column("permid")),
        field("designation", "char") => tight(column("unpacked_primary_provisional_designation")),
        field("iau", "char") => tight(column("iau_designation")),
        field("type", "char") => tight(type),
        field("packed", "char") => tight(column("packed_primary_provisional_designation")),
        field("citation", "char") => tight(citation)])
end

# Orbits

# The orbit that the MPC holds of a body, or an error.
function orbit(mpc::Mpc, id)
    entry = one(mpc, id)
    answer = ask(mpc, "get-orb", "{\"desig\": $(jsontext(designation(entry)))}")
    value = readanswer(answer, "get-orb")
    held = value isa AbstractVector && !isempty(value) && value[1] isa AbstractDict ?
           get(value[1], "mpc_orb", Any[]) : nothing
    held isa AbstractVector || throw(RemoteServiceError("get-orb", 200,
        "the answer holds no orbits"))
    isempty(held) && throw(ResolveError(
        "the Minor Planet Center holds no orbit of $(repr(String(string(id))))"))
    return first(held), entry
end

# The elements, in the order that they are given: the name of each in the answer, a name
# for the table, its unit and what it is.
const ELEMENTS = (
    ("a", "a", "au", "semi-major axis"),
    ("e", "e", "", "eccentricity"),
    ("i", "i", "deg", "inclination"),
    ("node", "node", "deg", "longitude of the ascending node"),
    ("argperi", "argperi", "deg", "argument of perihelion"),
    ("mean_anomaly", "meananomaly", "deg", "mean anomaly at the epoch"),
    ("q", "q", "au", "perihelion distance"),
    ("peri_time", "peritime", "MJD", "time of perihelion, as a modified Julian date (TDT)"))

number(value) = value isa Real ? Float64(value) : missing

"""
    elements(mpc::Mpc, body) -> AstroQuery.Result

The elements of the orbit of a body, one to a row, with the columns `name`, `value`,
`sigma` (the uncertainty), `units` and `title`. The names are `a`, `e`, `i`, `node`,
`argperi`, `meananomaly`, `q` and `peritime`, of which an orbit that is not an ellipse has
no `a` and `meananomaly`. The last row, `epoch`, is the modified Julian date (TDT) that the
elements are of.

```julia
orbit = elements(Mpc(), "Eros")
orbit.value[findfirst(==("e"), orbit.name)]      # the eccentricity
```
"""
function AstroQuery.elements(mpc::Mpc, body)
    held, _ = orbit(mpc, body)
    given = Dict{String,Tuple{Any,Any}}()
    for system in ("KEP", "COM")
        part = get(held, system, nothing)
        part isa AbstractDict || continue
        for (n, v, s) in zip(part["coefficient_names"], part["coefficient_values"],
                             part["coefficient_uncertainties"])
            get!(given, n, (v, s))
        end
    end
    kept = [e for e in ELEMENTS if haskey(given, e[1])]
    names = String[e[2] for e in kept]
    values = Union{Missing,Float64}[number(given[e[1]][1]) for e in kept]
    sigmas = Union{Missing,Float64}[number(given[e[1]][2]) for e in kept]
    units = String[e[3] for e in kept]
    titles = String[e[4] for e in kept]
    epoch = get(held, "epoch_data", Dict{String,Any}())
    push!(names, "epoch")
    push!(values, number(get(epoch, "epoch", missing)))
    push!(sigmas, missing)
    push!(units, "MJD")
    push!(titles, "epoch of the elements, as a modified Julian date (TDT)")
    return table("elements", [field("name", "char") => names,
                              field("value", "double") => values,
                              field("sigma", "double") => sigmas,
                              field("units", "char") => units,
                              field("title", "char") => titles])
end

# What an orbit says of the body: the place in the answer, the name, the unit and what it is.
const PROPERTIES = (
    ("magnitude_data", "H", "H", "mag", "absolute magnitude"),
    ("magnitude_data", "G", "G", "", "slope parameter"),
    ("categorization", "object_type_str", "type", "", "kind of body"),
    ("categorization", "orbit_type_str", "orbit", "", "kind of orbit"),
    ("orbit_fit_statistics", "orbit_quality", "quality", "", "quality of the orbit"),
    ("orbit_fit_statistics", "period", "period", "d", "orbital period"),
    ("orbit_fit_statistics", "arc_length_total", "arc", "yr", "years that are observed"),
    ("orbit_fit_statistics", "nobs_total", "nobs", "", "number of observations"),
    ("orbit_fit_statistics", "normalized_RMS", "rms", "", "normalized root mean square of the fit"),
    ("moid_data", "Earth", "moid", "au", "least distance of the orbit from that of the Earth"))

"""
    properties(mpc::Mpc, body) -> AstroQuery.Result

What the orbit of a body says of it, one to a row, with the columns `name`, `value`, `units`
and `title`, and a value that is a text. The names are `H` and `G` (absolute magnitude and
slope parameter), `type`, `orbit` (the kind, such as `"Main Belt"`), `quality`, `period` (in
days), `arc` (the years that are observed), `nobs` (the number of observations), `rms` and
`moid` (the least distance from the orbit of the Earth, in au). What the MPC does not say of
a body is left out.
"""
function AstroQuery.properties(mpc::Mpc, body)
    held, _ = orbit(mpc, body)
    names, values, units, titles = String[], String[], String[], String[]
    for (group, key, label, unit, title) in PROPERTIES
        part = get(held, group, nothing)
        part isa AbstractDict || continue
        value = get(part, key, missing)
        ismissing(value) && continue
        push!(names, label)
        push!(values, string(value))
        push!(units, unit)
        push!(titles, title)
    end
    return table("properties", [field("name", "char") => names, field("value", "char") => values,
                                field("units", "char") => units, field("title", "char") => titles])
end

# Observations

# The degrees that hours, minutes and seconds, or degrees, minutes and seconds, are, or
# `nothing` for what is not one of them.
function sexagesimal(text)
    parts = [tryparse(Float64, p) for p in split(text)]
    (2 <= length(parts) <= 3 && !any(isnothing, parts)) || return nothing
    return sum(parts[k] / 60.0^(k - 1) for k in eachindex(parts))
end

# The observation that a line of the 80-column format holds, as a tuple. A line is nothing
# for what is not an observation of a position, such as the second line of one that was made
# from a satellite, or of radar.
function observation(line)
    isascii(line) && ncodeunits(line) >= 77 || return missing
    line[15] in ('s', 'v', 'R', 'r') && return nothing
    when = match(r"^(\d{4}) (\d{2}) (\d{2})\.(\d+)\s*$", line[16:32])
    when === nothing && return missing
    day = try
        Date(parse(Int, when[1]), parse(Int, when[2]), parse(Int, when[3]))
    catch err
        err isa ArgumentError || rethrow()
        return missing
    end
    fraction = parse(Float64, "0." * when[4])
    hours = sexagesimal(line[33:44])
    sign = line[45] == '-' ? -1 : line[45] == '+' ? 1 : 0
    degrees = sexagesimal(line[46:56])
    (hours === nothing || degrees === nothing || sign == 0) && return missing
    moment = DateTime(day) + Millisecond(round(Int, fraction * 86_400_000))
    magnitude = tryparse(Float64, strip(line[66:70]))
    padded = rpad(line, 80)
    return (time = Dates.format(moment, "yyyy-mm-dd\\THH:MM:SS.sss"),
            mjd = Dates.value(day - MJDORIGIN) + fraction, ra = 15 * hours,
            dec = sign * degrees, mag = something(magnitude, missing),
            band = String(strip(string(line[71]))), catalog = String(strip(string(line[72]))),
            ref = String(strip(line[73:77])), obscode = String(strip(padded[78:80])),
            discovery = line[13] == '*', note = String(strip(string(line[14]))),
            technique = String(strip(string(line[15]))))
end

"""
    observations(mpc::Mpc, body) -> AstroQuery.Result

The observations of the position of a body, in order of time, from the 80-column lines that
the MPC keeps. The columns are the `time` (UTC, as a text), `mjd` (the same, as a modified
Julian date), `ra` and `dec` (degrees), `mag` (`missing` if none was measured), `band`, the
`catalog` that the position is reduced to, the `ref` that the observation was published in,
the `obscode` of the observatory ([`observatories`](@ref) tells where it is), whether it is
the `discovery`, a `note` and the `technique`, as the format gives them (`"C"` for a CCD,
`"B"` for a CMOS).

The measurements of radar, and the positions of satellites from which an observation was made,
are not in it. An asteroid that is known long can have hundreds of thousands of observations;
a comet or a near Earth object, many.

```julia
found = observations(Mpc(), "2023 FW14")
found.mjd[end] - found.mjd[1]       # the days that it was seen for
```
"""
function AstroQuery.observations(mpc::Mpc, body)
    entry = one(mpc, body)
    answer = ask(mpc, "get-obs",
                 "{\"desigs\": [$(jsontext(designation(entry)))], \"output_format\": [\"OBS80\"]}")
    value = readanswer(answer, "get-obs")
    lines = value isa AbstractVector && !isempty(value) && value[1] isa AbstractDict ?
            get(value[1], "OBS80", nothing) : nothing
    lines isa AbstractString || throw(RemoteServiceError("get-obs", 200,
        "the answer holds no observations"))
    found = NamedTuple[]
    for line in eachline(IOBuffer(lines))
        isempty(strip(line)) && continue
        seen = observation(line)
        seen === missing && throw(RemoteServiceError("get-obs", 200,
            "an observation cannot be read: $(repr(line))"))
        seen === nothing || push!(found, seen)
    end
    sort!(found; by = o -> o.mjd)
    column(key, T) = T[getfield(o, key) for o in found]
    return table("observations", [
        field("time", "char") => column(:time, String),
        field("mjd", "double", "d") => column(:mjd, Float64),
        field("ra", "double", "deg") => column(:ra, Float64),
        field("dec", "double", "deg") => column(:dec, Float64),
        field("mag", "double", "mag") => tight(column(:mag, Union{Missing,Float64})),
        field("band", "char") => column(:band, String),
        field("catalog", "char") => column(:catalog, String),
        field("ref", "char") => column(:ref, String),
        field("obscode", "char") => column(:obscode, String),
        field("discovery", "boolean") => column(:discovery, Bool),
        field("note", "char") => column(:note, String),
        field("technique", "char") => column(:technique, String)])
end

# Observatories

"""
    observatories(mpc::Mpc; words) -> AstroQuery.Result

The observatories that have a code, or those whose code or name holds all the `words`,
whatever their case. A row has the `code`, the `name`, the `longitude` (degrees east) and the
parallax constants `rhocosphi` and `rhosinphi` of a place on the ground, which are `missing`
for what is not, the `type` of what it observes (`"optical"`, `"radar"`, `"satellite"`,
`"roving"` or `"occultation"`) and the dates it `first` and `last` observed, as texts.

```julia
observatories(Mpc(); words = "mauna kea")
```
"""
function AstroQuery.observatories(mpc::Mpc; words = nothing)
    value = readanswer(ask(mpc, "obscodes", "{}"; cache = "mpc"), "obscodes")
    value isa AbstractDict || throw(RemoteServiceError("obscodes", 200,
        "the answer is not a list of observatories"))
    needed = wordlist(words)
    rows = [value[code] for code in sort!(collect(keys(value)))
            if value[code] isa AbstractDict]
    held(r) = lowercase(string(get(r, "obscode", ""), " ", get(r, "name_utf8", get(r, "name", ""))))
    rows = [r for r in rows if all(w -> occursin(w, held(r)), needed)]
    textcolumn(key) = tight(Union{Missing,String}[text(get(r, key, missing)) for r in rows])
    numbercolumn(key) = tight(Union{Missing,Float64}[
        (x = get(r, key, missing); x isa Real ? Float64(x) :
         x isa AbstractString ? something(tryparse(Float64, x), missing) : missing)
        for r in rows])
    return table("observatories", [
        field("code", "char") => textcolumn("obscode"),
        field("name", "char") => textcolumn("name_utf8"),
        field("longitude", "double", "deg") => numbercolumn("longitude"),
        field("rhocosphi", "double") => numbercolumn("rhocosphi"),
        field("rhosinphi", "double") => numbercolumn("rhosinphi"),
        field("type", "char") => textcolumn("observations_type"),
        field("first", "char") => textcolumn("firstdate"),
        field("last", "char") => textcolumn("lastdate")])
end

wordlist(::Nothing) = String[]
wordlist(word::AbstractString) = String.(split(lowercase(word)))
wordlist(words::AbstractVector{<:AbstractString}) = String[lowercase(strip(w)) for w in words]
wordlist(words) = throw(InvalidQuery("words are a text or a list of words, not $(repr(words))"))

end # module
