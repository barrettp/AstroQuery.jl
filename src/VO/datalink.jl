# DataLink: the links that belong to a dataset, and the service descriptors of a response,
# which say how to call another service with the values of a row.

"""
    AstroQuery.VO.Descriptor

A service that a response describes: its `id`, `name`, `description`, `accessurl`,
`standardid`, `resourceidentifier`, `contenttype`, and the `inputs` that it takes, each an
[`AstroQuery.VOTable.Param`](@ref). See [`AstroQuery.VO.descriptors`](@ref).
"""
struct Descriptor
    id::String
    name::String
    description::String
    accessurl::String
    standardid::String
    resourceidentifier::String
    contenttype::String
    inputs::Vector{VOTable.Param}
end

Base.show(io::IO, d::Descriptor) = print(io, "VO.Descriptor(",
    repr(isempty(d.id) ? d.name : d.id), ", ", repr(redacturl(d.accessurl)), ")")

"""
    AstroQuery.VO.descriptors(result) -> Vector of AstroQuery.VO.Descriptor

The services that a result describes, of a query or of a links table.
"""
function descriptors(result::Result)
    found = Descriptor[]
    for resource in VOTable.resources(result)
        lowercase(resource.utype) == "adhoc:service" || continue
        function value(name)
            i = findfirst(p -> lowercase(p.field.name) == lowercase(name), resource.params)
            i === nothing && return ""
            said = resource.params[i].value
            return said === missing ? "" : String(string(said))
        end
        address = value("accessURL")
        isempty(address) && continue
        inputs = VOTable.Param[p for group in resource.groups
                               if lowercase(group.name) == "inputparams" for p in group.params]
        push!(found, Descriptor(resource.id, resource.name, resource.description, address,
            value("standardID"), value("resourceIdentifier"), value("contentType"), inputs))
    end
    return found
end

isdatalink(d::Descriptor) = startswith(lowercase(d.standardid), "ivo://ivoa.net/std/datalink#links")

# The descriptor that `service` names, or the only one.
function choose(result::Result, service, wanted = d -> true)
    service isa Descriptor && return service
    all = descriptors(result)
    matching = service === nothing ? filter(wanted, all) :
               filter(d -> d.id == service || d.name == service, all)
    length(matching) == 1 && return only(matching)
    names = join((repr(isempty(d.id) ? d.name : d.id) for d in all), ", ")
    isempty(all) && throw(InvalidQuery("the table describes no service"))
    throw(InvalidQuery(service === nothing ?
        "say which service is meant with `service`: the table describes $names" :
        "the table describes no service $(repr(service)), but $names"))
end

# The cell of a column that may not be there.
function cell(result::Result, name::Symbol, row)
    name in propertynames(result) || return missing
    value = result[name][row]
    return value === missing || value == "" ? missing : value
end

parametertext(value::AbstractArray) = join(value, " ")
parametertext(value) = string(value)

"""
    AstroQuery.VO.request(descriptor, result, row; kw...) -> AstroQuery.Request

The request that calls the service of a descriptor for a row of `result`. The inputs that
refer to a column take their values from that row, and the others keep the values that the
descriptor gives. Give any input a value of your own as a keyword of its name.
"""
function request(descriptor::Descriptor, result::Result, row::Integer; kw...)
    given = Dict{String,Any}(String(name) => value for (name, value) in kw)
    parameters = Pair{String,String}[]
    for input in descriptor.inputs
        name, ref = input.field.name, input.field.ref
        value = if haskey(given, name)
            pop!(given, name)
        elseif !isempty(ref)
            fields = VOTable.fields(result)
            i = something(findfirst(f -> f.id == ref, fields),
                          findfirst(f -> f.name == ref, fields), Some(nothing))
            i === nothing && throw(TableParseError(
                "the service takes $name from a column $ref, which the table does not have"))
            result[i][row]
        else
            input.value
        end
        value === missing || value === nothing || push!(parameters, name => parametertext(value))
    end
    if !isempty(given)
        takes = join((p.field.name for p in descriptor.inputs), ", ")
        throw(InvalidQuery("the service takes no input $(join(keys(given), ", ")), but $takes"))
    end
    return Request("GET", descriptor.accessurl; query = parameters)
end

"""
    AstroQuery.VO.request(result, row; service, kw...) -> AstroQuery.Request

The request for what a row leads to. For a row of a links table that is its `access_url`,
or else the call of the service that its `service_def` names; a row that only holds an
`error_message` throws it as [`InvalidQuery`](@ref AstroQuery.InvalidQuery).

For other tables, `service` names one of [`AstroQuery.VO.descriptors`](@ref), and can be
left out if there is only one. Keywords are further parameters of the request.

```julia
links = VO.links(tap_result, 1)
download(VO.request(links, 1), "data.fits")
```
"""
function request(result::Result, row::Integer; service = nothing, kw...)
    if service === nothing
        message = cell(result, :error_message, row)
        message === missing || throw(InvalidQuery(String(message)))
        address = cell(result, :access_url, row)
        address === missing ||
            return Request("GET", String(address); query = [String(k) => v for (k, v) in kw])
        named = cell(result, :service_def, row)
        named === missing || (service = String(named))
    end
    return request(choose(result, service), result, row; kw...)
end

# The links table that answers a request. It is not cached, as its addresses may not last.
function fetchlinks(asked::Request)
    response = perform(asked; check = false, upgrade = true)
    result = resultof(asked, response)
    if :error_message in propertynames(result)
        failed = count(m -> !(m === missing || m == ""), result.error_message)
        failed == 0 || @warn "the service could not give some links" rows = failed
    end
    return result
end

"""
    AstroQuery.VO.links(url, ids...) -> AstroQuery.Result
    AstroQuery.VO.links(result, row; service) -> AstroQuery.Result

Ask a DataLink service what belongs to a dataset: its files, previews and further services,
a row for each, with the columns `ID`, `access_url`, `service_def`, `error_message`,
`semantics`, `content_type`, `content_length` and others.

`url` is the address of the service, to be asked about the identifiers `ids`, or an address
that already names its dataset, such as an `access_url` of an ObsCore table. From a `result`
that describes a DataLink service, as some services add to their answers, the identifier is
taken from the row.

A row for which the service has an error holds it in `error_message`, and a warning is
logged.

```julia
r = query(tap, "SELECT TOP 1 source_id, designation FROM gaiadr3.gaia_source")
links = VO.links(r, 1)
```
"""
function links(url::AbstractString, ids::AbstractString...)
    parameters = ["ID" => String(id) for id in ids]
    asked = length(parameters) <= 1 ? Request("GET", url; query = parameters) :
            Request("POST", url; form = parameters, repeatable = true)
    return fetchlinks(asked)
end

links(result::Result, row::Integer; service = nothing) =
    fetchlinks(request(choose(result, service, isdatalink), result, row))
