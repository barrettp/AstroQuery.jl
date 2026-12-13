# Services of the Table Access Protocol.

"""
    AstroQuery.VO.TAPService(url; name, system = "ICRS")

A service of the Table Access Protocol at `url`. `name` is the folder for its cached
responses, the host of the URL by default. `system` is what its queries call ICRS
coordinates, see [`AstroQuery.VO.within`](@ref).
"""
struct TAPService <: AbstractService
    url::String
    name::String
    system::Union{Nothing,String}
end

function TAPService(url::AbstractString; name = nothing, system = "ICRS")
    base = String(rstrip(url, '/'))
    host = parseurl(base).host
    if name === nothing
        # A folder name starts with a letter or a digit, which an IPv6 address may not.
        name = lstrip(replace(host, r"[^A-Za-z0-9._-]+" => "-"), ['.', '_', '-'])
        isempty(name) && (name = "tap")
    end
    return TAPService(base, checkfolder(String(name)), system === nothing ? nothing : String(system))
end

Base.show(io::IO, service::TAPService) = print(io, "TAPService(", repr(redacturl(service.url)), ")")

within(service::TAPService, region; kw...) = within(region; system = service.system, kw...)

# Queries

uploadlist(::Nothing) = Pair[]
uploadlist(upload::Pair) = Pair[upload]
function uploadlist(upload)
    list = collect(upload)
    all(u -> u isa Pair, list) ||
        throw(ArgumentError("give an upload as name => table, or several of them"))
    return Vector{Pair}(list)
end

# The VOTables of an upload, as parts of the request, and the UPLOAD parameter for them.
function uploadparts(upload)
    named = Pair{String,Any}[]
    references = String[]
    for (i, (name, table)) in enumerate(uploadlist(upload))
        name = String(string(name))
        occursin(r"^[A-Za-z][A-Za-z0-9_]*$", name) || throw(InvalidQuery(
            "$(repr(name)) is not a name for an uploaded table: use letters, digits and _"))
        data = try
            VOTable.write(table; name)
        catch err
            err isa VOTable.FormatError || rethrow()
            throw(InvalidQuery("cannot upload $name: $(err.message)"))
        end
        part = "table$i"
        push!(named, part => FilePart("$name.xml", data; contenttype = "application/x-votable+xml"))
        push!(references, "$name,param:$part")
    end
    allunique(lowercase(first(split(r, ','))) for r in references) ||
        throw(InvalidQuery("two uploaded tables have the same name"))
    return named, join(references, ";")
end

function syncrequest(service::TAPService, adql; maxrec, upload)
    parameters = Pair{String,Any}["REQUEST" => "doQuery", "LANG" => "ADQL",
                                  "QUERY" => String(adql)]
    if maxrec !== nothing
        maxrec isa Integer && maxrec >= 0 ||
            throw(InvalidQuery("maxrec is a number of rows, not $(repr(maxrec))"))
        push!(parameters, "MAXREC" => maxrec)
    end
    url = "$(service.url)/sync"
    parts, references = uploadparts(upload)
    isempty(parts) && return Request("POST", url; form = parameters, cache = service.name)
    push!(parameters, "UPLOAD" => references)
    return Request("POST", url; multipart = vcat(parameters, parts), cache = service.name)
end

# Only a response that arrived to its end is worth keeping.
function iswhole(response::Response)
    tail = @view response.body[max(1, end - 199):end]
    return occursin("VOTABLE>", String(map(Char, tail)))
end

# The table that holds the result, among those of a response.
function readresult(request::Request, response::Response)
    tables = try
        VOTable.read(response.body)
    catch err
        err isa VOTable.FormatError || rethrow()
        throw(TableParseError("the answer of $(redacturl(request)) cannot be read: $(err.message)"))
    end
    isempty(tables) &&
        throw(TableParseError("the answer of $(redacturl(request)) holds no table"))
    i = findfirst(t -> VOTable.resourcekind(t) == "results", tables)
    return tables[something(i, 1)]
end

"""
    query(service::VO.TAPService, adql; maxrec, upload) -> AstroQuery.Result

Run the ADQL query `adql` and wait for its result.

- `maxrec`: the most rows to return. The default, and the largest possible, are the
  service's, see [`AstroQuery.VO.capabilities`](@ref).
- `upload`: a table to use in the query, as `name => table`, or several of them. The table
  is any Tables.jl table, and the query calls it `TAP_UPLOAD.name`. See
  [`AstroQuery.VOTable.write`](@ref) for what its columns may hold.

The request waits for the configured timeout, 60 s by default, see
[`withconfig`](@ref AstroQuery.withconfig). A result is cached, for a week by default, and
the same query is then answered without asking the service again, see
[`clearcache`](@ref AstroQuery.clearcache).

A result that the service cut short is returned, with a warning, and
[`istruncated`](@ref AstroQuery.istruncated) is then `true`. A `TOP` in the query is not such a cut.

A query that the service rejects throws [`InvalidQuery`](@ref AstroQuery.InvalidQuery) with
the message of the service.

```julia
tap = VO.TAPService("https://simbad.cfa.harvard.edu/simbad/sim-tap")
r = query(tap, "SELECT TOP 10 main_id, ra, dec FROM basic")
```
"""
function AstroQuery.query(service::TAPService, adql::AbstractString; maxrec = nothing,
                          upload = nothing)
    request = syncrequest(service, adql; maxrec, upload)
    response = perform(request; check = false, cacheif = iswhole)
    status = checkresponse(request, response)
    table = readresult(request, response)
    truncated = status.state === :overflow
    truncated && @warn "the service cut the result short" rows = AstroQuery.DataAPI.nrow(table) maxrec
    return Result(table, truncated, status.infos)
end
