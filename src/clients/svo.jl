# Queries of the Filter Profile Service of the Spanish Virtual Observatory (SVO): the filters
# of telescopes and instruments, their zero points and their transmission curves. The client
# is written with the public names of AstroQuery only, so that it could be a package of its
# own.
#
# The service answers every query with a VOTable: a filter as parameters with its curve as
# the rows, and a search as a row for each filter. That nothing is found is reported as an
# error of the query.
module SvoClient

using ..AstroQuery: AstroQuery, AbstractService, InvalidQuery, Mirrors, RemoteServiceError,
    Request, ResolveError, Result, VO, VOTable, passbands, perform, preferred, servers,
    transmission, trymirrors
using Printf: @sprintf
using Unitful: Unitful, ustrip, @u_str

export Svo

const MIRRORS = Tuple(row.url for row in servers("svo"; kind = "api"))

# The columns of a search, as the service names them (the curve's included), for a search
# that finds nothing and for the row of a single filter.
const TEXTS = ("FilterProfileService", "filterID", "WavelengthUnit", "WavelengthUCD",
    "PhotSystem", "DetectorType", "Band", "Instrument", "Facility", "ProfileReference",
    "CalibrationReference", "Description", "Comments")
const LENGTHS = ("WavelengthRef", "WavelengthMean", "WavelengthEff", "WavelengthMin",
    "WavelengthMax", "WidthEff", "WavelengthCen", "WavelengthPivot", "WavelengthPeak",
    "WavelengthPhot", "FWHM")

textfield(name) = VOTable.Field(; name, datatype = "char", arraysize = "*")
numberfield(name, unit = "") = VOTable.Field(; name, datatype = "double", unit)

const COLUMNS = (map(textfield, TEXTS)...,
    map(name -> numberfield(name, "Angstrom"), LENGTHS)...,
    numberfield("Fsun", "erg/cm2/s/A"), textfield("PhotCalID"), textfield("MagSys"),
    numberfield("ZeroPoint", "Jy"), textfield("ZeroPointUnit"), numberfield("Mag0"),
    textfield("ZeroPointType"), numberfield("AsinhSoft"))
const CURVE = textfield("TrasmissionCurve")      # so spelled by the service

const SYSTEMS = ("Vega", "AB", "ST")

"""
    Svo(; mirrors)

The [Filter Profile Service](https://svo2.cab.inta-csic.es/theory/fps/) of the Spanish
Virtual Observatory, with the filters of telescopes and instruments.
[`passbands`](@ref AstroQuery.passbands) searches them, `query` gives the properties of one
and [`transmission`](@ref AstroQuery.transmission) its curve:

```julia
using AstroQuery, Unitful

svo = Svo()
passbands(svo; facility = "2MASS")
query(svo, "2MASS/2MASS.J"; magsystem = "AB")
transmission(svo, "2MASS/2MASS.J")
```

A filter is named as the service names it, `Facility/Instrument.Band`, which is the column
`filterID` of a search. A name that no filter has throws a
[`ResolveError`](@ref AstroQuery.ResolveError).

The `mirrors` are the addresses of the service, by default the one that `servers("svo")`
lists. Set the preference `svo` of AstroQuery to use another. The service asks that those who
publish what they got from it acknowledge it.
"""
struct Svo <: AbstractService
    mirrors::Mirrors
end

Svo(; mirrors = preferred("svo", MIRRORS)) = Svo(Mirrors(mirrors))

Base.show(io::IO, svo::Svo) = print(io, "Svo(", repr(first(svo.mirrors)), ")")

# Asking

# The table of the answer to a query, or nothing if no filter meets it.
function ask(svo::Svo, query)
    return trymirrors(svo.mirrors) do mirror
        request = Request("GET", mirror; query)
        response = perform(request; check = false,
                           cacheif = r -> r.status == 200 && VO.status(r).state === :ok)
        said = VO.status(response)
        response.status >= 500 && throw(RemoteServiceError(string(request.url),
            response.status, "the service answered with a status of $(response.status)"))
        if said.state === :error
            occursin(r"no filter found|filter not found"i, said.message) && return nothing
            throw(InvalidQuery("the service rejected the query: $(said.message)"))
        end
        unreadable(why) = throw(VO.failure(request, response, why))
        response.status == 200 && said.state === :ok || unreadable("is not a result")
        tables = try
            VOTable.read(response.body)
        catch err
            err isa VOTable.FormatError || rethrow()
            unreadable("cannot be read")
        end
        length(tables) == 1 || unreadable("does not hold one table")
        return only(tables)
    end
end

# What a query asks for.

function checktext(value::AbstractString)
    clean = String(strip(value))
    (isempty(clean) || any(iscntrl, clean)) &&
        throw(InvalidQuery("not a name of the service: $(repr(String(value)))"))
    return clean
end

checktext(value) = throw(InvalidQuery("not a name of the service: $(repr(value))"))

# A filter, by its name, with the magnitude system of its zero point.
function chosen(filter, magsystem)
    name = checktext(filter)
    magsystem === nothing && return ["ID" => name]
    i = findfirst(s -> lowercase(s) == lowercase(string(magsystem)), SYSTEMS)
    i === nothing && throw(InvalidQuery(
        "magsystem is $(join(SYSTEMS, ", ", " or ")), not $(repr(magsystem))"))
    return ["PhotCalID" => "$name/$(SYSTEMS[i])"]
end

function angstrom(length::Unitful.Length)
    value = Float64(ustrip(u"angstrom", length))
    isfinite(value) && value >= 0 ||
        throw(InvalidQuery("not a length in the spectrum: $length"))
    return value
end

angstrom(value) =
    throw(InvalidQuery("a wavelength needs a unit of length, such as u\"nm\", not $value"))

# The two ends of a range, as the parameters of the service.
function limits(key, range::Union{Tuple{Any,Any},AbstractVector})
    length(range) == 2 || throw(InvalidQuery("a range has two ends, not $(length(range))"))
    low, high = angstrom(first(range)), angstrom(last(range))
    low <= high || throw(InvalidQuery("a range goes from the lower to the higher value"))
    # Plain decimals, as not every service reads an exponent.
    return ["$(key)_min" => @sprintf("%.6f", low), "$(key)_max" => @sprintf("%.6f", high)]
end

limits(key, range) = throw(InvalidQuery("a range has two ends, such as (1u\"μm\", 2u\"μm\")"))

# Verbs

"""
    passbands(svo::Svo; facility, instrument, system, wavelength, width) -> AstroQuery.Result

The filters that meet all the conditions given, of which there is at least one: the
`facility` (such as `"2MASS"` or `"JWST"`), the `instrument` (`"NIRCam"`), the photometric
`system` (`"Johnson"`), and the range of the effective `wavelength` and of the effective
`width`, each as two lengths:

```julia
passbands(Svo(); facility = "JWST", instrument = "NIRCam")
passbands(Svo(); wavelength = (1.2u"μm", 1.3u"μm"), width = (0u"nm", 50u"nm"))
```

There is a row for each filter, with its name `filterID`, where it is in the spectrum
(`WavelengthEff`, `WavelengthMin`, `WavelengthMax`, ...), how wide it is (`WidthEff`,
`FWHM`), the flux of the Sun `Fsun`, and its `ZeroPoint` in the system `MagSys`, with the
units in the columns. If no filter meets the conditions there are no rows.
"""
function AstroQuery.passbands(svo::Svo; facility = nothing, instrument = nothing,
                              system = nothing, wavelength = nothing, width = nothing)
    query = Pair{String,String}[]
    for (key, value) in ("Facility" => facility, "Instrument" => instrument,
                         "PhotSystem" => system)
        value === nothing || push!(query, key => checktext(value))
    end
    wavelength === nothing || append!(query, limits("WavelengthEff", wavelength))
    width === nothing || append!(query, limits("WidthEff", width))
    isempty(query) && throw(InvalidQuery(
        "choose by facility, instrument, system, wavelength or width"))
    table = ask(svo, query)
    table === nothing || return Result(table)
    fields = VOTable.Field[COLUMNS..., CURVE]
    values = AbstractVector[field.datatype == "double" ? Float64[] : String[]
                            for field in fields]
    return Result(VOTable.Table(fields, values; name = "passbands"))
end

nofilter(name) = throw(ResolveError("the service knows no filter $(repr(String(name)))"))

"""
    query(svo::Svo, filter; magsystem) -> AstroQuery.Result

The properties of the filter named `filter`, in one row, with the columns of
[`passbands`](@ref AstroQuery.passbands) except the address of the curve; one that the
service does not say is `missing`. The `magsystem` of the `ZeroPoint` is `"Vega"`, `"AB"` or
`"ST"`; without one it is that of the service, which is Vega.

```julia
band = query(Svo(), "2MASS/2MASS.J"; magsystem = "AB")
only(band.ZeroPoint)                 # in Jy
```
"""
function AstroQuery.queryobject(svo::Svo, filter::String; magsystem = nothing)
    # VERB=0 asks for the properties without the curve.
    table = ask(svo, [chosen(filter, magsystem); "VERB" => "0"])
    table === nothing && nofilter(filter)
    given = Dict{String,VOTable.Param}()
    order = String[]
    for param in VOTable.params(table)
        haskey(given, param.field.name) && continue
        given[param.field.name] = param
        push!(order, param.field.name)
    end
    fields = VOTable.Field[]
    values = AbstractVector[]
    for column in COLUMNS
        param = get(given, column.name, nothing)
        T = column.datatype == "double" ? Float64 : String
        value = param === nothing || param.value == "" ? missing : param.value
        push!(fields, param === nothing ? column : param.field)
        push!(values, Union{T,Missing}[value])
    end
    for name in setdiff(order, [column.name for column in COLUMNS])
        push!(fields, given[name].field)
        push!(values, [given[name].value])
    end
    return Result(VOTable.Table(fields, values; name = "filter"))
end

"""
    transmission(svo::Svo, filter; magsystem) -> AstroQuery.Result

The transmission curve of the filter named `filter`: the columns `Wavelength` (in Å) and
`Transmission`. The properties of the filter are the parameters of the table, and `magsystem`
chooses the zero point among them, as for [`query`](@ref AstroQuery.queryobject(::AstroQuery.Svo, ::String)).

```julia
curve = transmission(Svo(), "2MASS/2MASS.J")
curve.Wavelength, curve.Transmission
AstroQuery.VOTable.params(curve)
```
"""
function AstroQuery.transmission(svo::Svo, filter; magsystem = nothing)
    table = ask(svo, chosen(filter, magsystem))
    table === nothing && nofilter(filter)
    return Result(table)
end

end # module
