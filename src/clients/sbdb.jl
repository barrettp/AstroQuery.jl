# Queries of the Small-Body Database of JPL: what is known of an asteroid or a comet, its
# orbit and its physical properties. The client is written with the public names of
# AstroQuery only, so that it could be a package of its own.
#
# The database answers in JSON, with numbers as texts. A name that it does not know gets an
# object with a `message`, and one that several bodies share a list of them.
module SbdbClient

using ..AstroQuery: AstroQuery, AbstractService, InvalidQuery, Mirrors, RemoteServiceError,
    Request, ResolveError, Result, VOTable, elements, perform, preferred, properties,
    readjson, servers, trymirrors

export Sbdb

const MIRRORS = Tuple(row.url for row in servers("sbdb"; kind = "api"))

"""
    Sbdb(; mirrors)

The [Small-Body Database](https://ssd.jpl.nasa.gov/tools/sbdb_lookup.html) of JPL, with the
asteroids and comets that are known. `query` identifies a body,
[`elements`](@ref AstroQuery.elements) gives its orbit and
[`properties`](@ref AstroQuery.properties) what is known of the body itself:

```julia
using AstroQuery

sbdb = Sbdb()
query(sbdb, "Eros")
elements(sbdb, "Eros")
properties(sbdb, "1P")
```

A body is named by its number, its name or its designation, such as `433`, `"Eros"`,
`"1P"` or `"2000 SG344"`. A name that no body has, or that several share, throws a
[`ResolveError`](@ref AstroQuery.ResolveError).

The `mirrors` are the addresses of the API, by default the one that `servers("sbdb")` lists.
Set the preference `sbdb` of AstroQuery to use another. JPL asks that only one request is
made at a time.
"""
struct Sbdb <: AbstractService
    mirrors::Mirrors
end

Sbdb(; mirrors = preferred("sbdb", MIRRORS)) = Sbdb(Mirrors(mirrors))

Base.show(io::IO, sbdb::Sbdb) = print(io, "Sbdb(", repr(first(sbdb.mirrors)), ")")

# Asking

function checkname(name::AbstractString)
    clean = String(strip(name))
    (isempty(clean) || any(iscntrl, clean)) &&
        throw(InvalidQuery("not the name of a body: $(repr(String(name)))"))
    return clean
end

checkname(number::Integer) = string(number)
checkname(name) = throw(InvalidQuery("not the name of a body: $(repr(name))"))

# The object that a text of JSON holds, or nothing if it holds none.
function object(text)
    value = try
        readjson(text)
    catch err
        err isa ArgumentError || rethrow()
        return nothing
    end
    return value isa Dict ? value : nothing
end

isrecord(value) = value !== nothing && get(value, "object", nothing) isa Dict

# What the database says of a body.
function record(sbdb::Sbdb, name, more = Pair{String,String}[])
    wanted = checkname(name)
    return trymirrors(sbdb.mirrors) do mirror
        request = Request("GET", mirror; query = ["sstr" => wanted; "full-prec" => "true"; more])
        response = perform(request; check = false, cacheif = r ->
                           r.status == 200 && isrecord(object(String(copy(r.body)))))
        value = object(String(copy(response.body)))
        failed(why) = throw(RemoteServiceError(string(request.url), response.status, why))
        response.status >= 500 &&
            failed("the database answered with a status of $(response.status)")
        value === nothing && failed("the database answered with something that cannot be read")
        response.status == 200 && isrecord(value) && return value
        message = string(get(value, "message", "no reason was given"))
        if get(value, "list", nothing) isa Vector
            others = join(("$(e["pdes"]) ($(e["name"]))" for e in value["list"]), ", ")
            throw(ResolveError("$(repr(wanted)) names several bodies: $others"))
        end
        occursin("not found", message) &&
            throw(ResolveError("the database knows no body $(repr(wanted))"))
        throw(InvalidQuery("the database rejected the query: $message"))
    end
end

# Tables

textfield(name) = VOTable.Field(; name, datatype = "char", arraysize = "*")
numberfield(name; unit = "") = VOTable.Field(; name, datatype = "double", unit)

text(value) = value === nothing || ismissing(value) ? "" : string(value)

function number(value)
    (value === nothing || ismissing(value)) && return missing
    value isa Real && return Float64(value)
    parsed = tryparse(Float64, string(value))
    return parsed === nothing ? missing : parsed
end

part(value, key) = get(value, key, missing)

"""
    query(sbdb::Sbdb, name) -> AstroQuery.Result

The body called `name`, in one row: its `fullname`, designation `des`, `spkid`, `kind`
(`"an"` or `"au"` for a numbered or unnumbered asteroid, `"cn"` or `"cu"` for a comet), the
code of its orbit `class`, whether it is a near-Earth object `neo` and potentially hazardous
`pha`, the least distance of its orbit from that of the Earth `moid` (AU), and the
observations that its orbit is fitted to: `n_obs_used`, `data_arc` (days), `first_obs`,
`last_obs` and the `condition_code`, from 0 for a well-known orbit to 9.
"""
function AstroQuery.queryobject(sbdb::Sbdb, name::String)
    value = record(sbdb, name)
    body = value["object"]
    orbit = get(value, "orbit", Dict{String,Any}())
    class = get(body, "orbit_class", Dict{String,Any}())
    fields = VOTable.Field[]
    values = AbstractVector[]
    add!(field, cell) = (push!(fields, field); push!(values, [cell]))
    for key in ("fullname", "des", "spkid", "kind")
        add!(textfield(key), text(part(body, key)))
    end
    add!(textfield("class"), text(part(class, "code")))
    for key in ("neo", "pha")
        flag = part(body, key)
        add!(VOTable.Field(; name = key, datatype = "boolean"), flag isa Bool ? flag : missing)
    end
    add!(numberfield("moid"; unit = "AU"), number(part(orbit, "moid")))
    add!(numberfield("n_obs_used"), number(part(orbit, "n_obs_used")))
    add!(numberfield("data_arc"; unit = "d"), number(part(orbit, "data_arc")))
    for key in ("first_obs", "last_obs", "condition_code")
        add!(textfield(key), text(part(orbit, key)))
    end
    return Result(VOTable.Table(fields, values; name = "object"))
end

"""
    elements(sbdb::Sbdb, name) -> AstroQuery.Result

The elements of the orbit of a body, one to a row, with the columns `name`, `value`,
`sigma` (the uncertainty), `units` and `title`. The names are those of the database, such as
`e`, `a`, `q`, `i`, `om` (the node), `w` (the argument of perihelion), `ma`, `tp` and `per`.
The last row, `epoch`, is the Julian date (TDB) that the elements are of.

```julia
orbit = elements(Sbdb(), "Eros")
orbit.value[findfirst(==("e"), orbit.name)]      # the eccentricity
```
"""
function AstroQuery.elements(sbdb::Sbdb, name)
    value = record(sbdb, name)
    orbit = get(value, "orbit", Dict{String,Any}())
    entries = get(orbit, "elements", Any[])
    names = String[text(part(e, "name")) for e in entries]
    values = Union{Missing,Float64}[number(part(e, "value")) for e in entries]
    sigmas = Union{Missing,Float64}[number(part(e, "sigma")) for e in entries]
    units = String[text(part(e, "units")) for e in entries]
    titles = String[text(part(e, "title")) for e in entries]
    push!(names, "epoch")
    push!(values, number(part(orbit, "epoch")))
    push!(sigmas, missing)
    push!(units, "TDB")
    push!(titles, "epoch of the elements, as a Julian date")
    fields = [textfield("name"), numberfield("value"), numberfield("sigma"),
              textfield("units"), textfield("title")]
    return Result(VOTable.Table(fields, AbstractVector[names, values, sigmas, units, titles];
                                name = "elements"))
end

"""
    properties(sbdb::Sbdb, name) -> AstroQuery.Result

What is known of a body itself, such as its magnitude `H`, `diameter`, `albedo` and
rotation period `rot_per`, one to a row, with the columns `name`, `value`, `sigma`, `units`,
`title` and `ref` (where it is from). A value is a text, as some are not one number, e.g.,
the axes of an `extent`. A body of which nothing is known gives no rows.
"""
function AstroQuery.properties(sbdb::Sbdb, name)
    value = record(sbdb, name, ["phys-par" => "1"])
    entries = get(value, "phys_par", Any[])
    keys = ("name", "value", "sigma", "units", "title", "ref")
    fields = [key == "sigma" ? numberfield(key) : textfield(key) for key in keys]
    values = AbstractVector[
        key == "sigma" ? Union{Missing,Float64}[number(part(e, key)) for e in entries] :
                         String[text(part(e, key)) for e in entries] for key in keys]
    return Result(VOTable.Table(fields, values; name = "properties"))
end

end # module
