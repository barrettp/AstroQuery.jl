"""
Queries of [VizieR](https://vizier.cds.unistra.fr/), the collection of astronomical
catalogues of CDS. It is written with the public names of AstroQuery only.
"""
module AstroQueryVizier

using AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, QueryTimeout,
    RemoteServiceError, Request, Result, TableList, TableParseError, VO, VOTable,
    listcatalogs, listcolumns, perform, query, region, servers, trymirrors
using DataAPI: DataAPI
using Preferences: load_preference
using Printf: @sprintf
using UnitfulAngles: arcminute

export Vizier

const MIRRORS = Tuple(row.url for row in servers("vizier"; kind = "web"))

# The most rows of a table that are asked for, unless `maxrec` says otherwise.
const ROWLIMIT = 50_000

# How far around an object VizieR looks, as it does itself for a name.
const RADIUS = 2arcminute

function defaultmirrors()
    mirrors = load_preference(@__MODULE__, "mirrors", MIRRORS)
    return mirrors isa AbstractString ? [String(mirrors)] : String[m for m in mirrors]
end

"""
    Vizier(; mirrors)

The VizieR collection of catalogues. A query names a catalogue, such as `"II/246"`, or one
of its tables, such as `"I/239/hip_main"`, and answers with a [`TableList`](@ref) of the
tables that hold a row:

```julia
using AstroQuery, AstroQueryVizier, Unitful, UnitfulAngles

vizier = Vizier()
query(vizier, "Vega"; catalog = "I/239/hip_main")               # at an object
query(vizier, "M 31"; radius = 1u"arcminute", catalog = "II/246")
```

The `mirrors` are the addresses of VizieR, by default those that
`servers("vizier"; kind = "web")` lists. Set the preference `mirrors` of AstroQueryVizier to
use others. If one fails, the next is asked, and the one that answered is asked first from
then on.
"""
struct Vizier <: AbstractService
    mirrors::Vector{String}
    answered::Base.RefValue{Int}
end

function Vizier(; mirrors = defaultmirrors())
    list = mirrors isa AbstractString ? [String(mirrors)] : String[m for m in mirrors]
    isempty(list) && throw(ArgumentError("VizieR needs a mirror"))
    return Vizier(list, Ref(1))
end

Base.show(io::IO, vizier::Vizier) =
    print(io, "Vizier(", repr(vizier.mirrors[vizier.answered[]]), ")")

# Sending a request

# A query that VizieR rejects is wrong at every mirror; anything else may not be.
failed(err) = err isa Union{QueryTimeout,RemoteServiceError,TableParseError}

# Only a response that arrived to its end is worth keeping.
function iswhole(response)
    tail = @view response.body[max(1, end - 199):end]
    return occursin("</VOTABLE>", String(map(Char, tail)))
end

# What VizieR says in INFO elements of what went wrong, as it answers with status 200 all the
# same. Returns whether it cut a table short.
function judge(url, infos)
    values(name) = [String(strip(i.value)) for i in infos if i.name == name]
    overflow = "OVERFLOW" in values("QUERY_STATUS")
    errors = filter!(!isempty, values("Error"))
    # Cutting a table short can also be reported as an interrupted request.
    interrupted = any(contains("Request has been interrupted"), errors)
    filter!(!contains("Request has been interrupted"), errors)
    isempty(errors) || throw(InvalidQuery("VizieR: " * first(errors)))
    interrupted && !overflow &&
        throw(RemoteServiceError(url, 200, "VizieR interrupted the request"))
    if !overflow && !interrupted
        text = [i.text for i in infos if i.name == "QUERY_STATUS" && i.value == "ERROR"]
        isempty(text) || throw(InvalidQuery("VizieR: " * first(text)))
    end
    return overflow
end

# Send a form to the first mirror that answers, and read its answer with `parse`.
function ask(parse, vizier::Vizier, form)
    mirrors = circshift(vizier.mirrors, 1 - vizier.answered[])
    return trymirrors(mirrors; failed) do mirror
        url = rstrip(mirror, '/') * "/votable"
        request = Request("POST", url; form, cache = "vizier")
        response = perform(request; cacheif = iswhole)
        # The status is read first, and without parsing the whole, as VizieR may quote a
        # condition that it rejects in a way that is not XML.
        infos = VO.querystatus(response.body).infos
        overflow = judge(url, infos)
        answer = try
            parse(response.body)
        catch err
            err isa VOTable.FormatError || rethrow()
            throw(VO.readfailure(request, response, "cannot be read: $(err.message)"))
        end
        vizier.answered[] = findfirst(==(mirror), vizier.mirrors)
        (answer, infos, overflow)
    end
end

# The parts of a query

sources(::Nothing) =
    throw(InvalidQuery("name the catalogue to query, as in catalog = \"II/246\""))
sources(catalog::Union{AbstractString,Symbol}) = sources((catalog,))
function sources(catalogs)
    list = String[String(strip(String(c))) for c in catalogs]
    isempty(list) && sources(nothing)
    all(c -> !isempty(c) && !occursin(',', c), list) ||
        throw(InvalidQuery("not the name of a catalogue: $(repr(catalogs))"))
    return join(list, ",")
end

# A column name must not pass for an option of VizieR, which begins with a hyphen.
function columnname(name)
    column = String(strip(String(name)))
    isempty(column) || startswith(column, '-') || occursin(',', column) ||
        return column
    throw(InvalidQuery("not the name of a column: $(repr(name))"))
end

columnnames(column::Union{AbstractString,Symbol}) = [columnname(column)]
columnnames(columns) = String[columnname(c) for c in columns]

# `columns` adds to those that a table shows by default, which VizieR calls "*"; "**" is
# every column, which `:all` asks for. (VizieR breaks off its answer to an unknown column
# that is given as `-out.add`.)
function columnoptions(columns)
    columns === :all && return ["-out" => "**"]
    chosen = columnnames(columns)
    return isempty(chosen) ? Pair{String,String}[] : ["-out" => join(["*"; chosen], ",")]
end

filteroptions(filter::Pair) = filteroptions((filter,))
filteroptions(filters::NamedTuple) = filteroptions(pairs(filters))
filteroptions(filters) =
    Pair{String,String}[columnname(column) => String(constraint)
                        for (column, constraint) in filters]

# A leading hyphen sorts downward.
function sortoptions(column)
    column === nothing && return Pair{String,String}[]
    name = String(column)
    downward = startswith(name, '-')
    checked = columnname(downward ? SubString(name, 2) : name)
    return ["-sort" => (downward ? "-" : "") * checked]
end

function rowlimit(maxrec)
    maxrec isa Integer && maxrec >= 1 ||
        throw(InvalidQuery("maxrec is a number of rows, not $(repr(maxrec))"))
    return Int(maxrec)
end

position(center) = @sprintf("%.8f %+.8f", rad2deg(center.ra), rad2deg(center.dec))

areaoptions(cone::Cone) =
    ["-c" => position(cone.center), "-c.rd" => @sprintf("%.10f", cone.radius)]
areaoptions(box::Box) =
    ["-c" => position(box.center), "-c.bd" => @sprintf("%.10fx%.10f", box.width, box.height)]

# Data

tablename(table) = DataAPI.metadata(table, "name", "")

function fetchtables(vizier::Vizier, area; catalog = nothing, columns = (), filters = (),
                     sort = nothing, maxrec = ROWLIMIT)
    limit = rowlimit(maxrec)
    form = Pair{String,String}["-source" => sources(catalog), area..., "-oc.form" => "d",
                               "-out.max" => string(limit), columnoptions(columns)...,
                               sortoptions(sort)..., filteroptions(filters)...]
    tables, infos, overflow = ask(VOTable.read, vizier, form)
    checkwarnings(infos, tables)
    full = [DataAPI.nrow(t) >= limit for t in tables]
    # If no table is full, the service has a limit of its own, and any may have been cut.
    cut = [overflow && (f || !any(full)) for f in full]
    any(cut) && @warn "VizieR cut the result short" maxrec = limit tables =
        join(tablename.(tables[cut]), ", ")
    return TableList(Pair{String,Result}[
        tablename(table) => Result(table; truncated, messages = infos)
        for (table, truncated) in zip(tables, cut)])
end

# VizieR leaves out what it does not know, with no more than a warning, which would give
# other rows or columns than those asked for.
function checkwarnings(infos, tables)
    for info in infos
        info.name == "Warning" || continue
        warning = info.value
        (startswith(warning, "Bad col/cst") ||
         startswith(warning, "can't find table or catalogue")) &&
            throw(InvalidQuery("VizieR: $warning"))
        unknown = match(r"^Column '(.*)' unknown in", warning)
        unknown === nothing || isempty(tables) ||
            any(t -> Symbol(unknown[1]) in propertynames(t), tables) ||
            throw(InvalidQuery("VizieR: $warning"))
    end
end

"""
    query(vizier::Vizier, name; catalog, columns, filters, sort, maxrec) -> TableList

The rows of a catalogue within 2 arcminutes of the object called `name`, which is resolved
with [`resolve`](@ref AstroQuery.resolve).

- `catalog`: the name of a catalogue or of a table, or several of them.
- `columns`: columns to add to those that a table shows by default, e.g., `"_r"`, the
  distance from the target, or `:all` for every column.
- `filters`: conditions on columns, as VizieR writes them, e.g., `"Jmag" => "<14"` or
  `["Jmag" => "10..12", "Qflg" => "AAA"]`.
- `sort`: a column to order the rows by; `"-Jmag"` orders them downward.
- `maxrec`: the most rows of each table, 50 000 by default.

The result is a [`TableList`](@ref) of [`AstroQuery.Result`](@ref)s, by the names of the
tables. VizieR may leave a table with no row out of its answer. A table that was cut short at
`maxrec` is returned with a warning, and `istruncated` is then `true`.

A catalogue, column or condition that VizieR does not know throws
[`InvalidQuery`](@ref AstroQuery.InvalidQuery), for a condition also if only one of several
tables lacks its column.
"""
function AstroQuery.queryobject(vizier::Vizier, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(vizier, region(object; radius = RADIUS); kw...)
end

"""
    query(vizier::Vizier, target; radius, catalog, kw...) -> TableList
    query(vizier::Vizier, target; width, height, catalog, kw...)

The rows of a catalogue in a circle or a rectangle around `target`, which is an object name
or coordinates. The other keywords are those of a query by name.
"""
AstroQuery.queryregion(vizier::Vizier, area::Union{Cone,Box}; kw...) =
    fetchtables(vizier, areaoptions(area); kw...)

"""
    query(vizier::Vizier; catalog, columns, filters, sort, maxrec) -> TableList

The rows of a catalogue wherever they are in the sky: all of them, up to `maxrec`, or those
that meet the `filters`.

```julia
query(Vizier(); catalog = "I/239/hip_main", filters = "Vmag" => "<1")
```
"""
AstroQuery.query(vizier::Vizier; kw...) = fetchtables(vizier, (); kw...)

# Catalogues and their columns

# A table made here, of text columns in which an empty string is a missing value.
function texttable(name, columns::Pair...)
    fields = [VOTable.Field(; name = String(first(c)), datatype = "char", arraysize = "*")
              for c in columns]
    values = AbstractVector[
        [isempty(v) ? missing : String(v) for v in last(c)] for c in columns]
    return Result(VOTable.Table(fields, values; name))
end

"""
    listcatalogs(vizier::Vizier; words, maxrec) -> AstroQuery.Result

The catalogues that VizieR finds for `words`, such as an author, a mission or a subject, with
the columns `catalog` and `title`. No more than `maxrec` are asked for, 50 by default.

```julia
listcatalogs(Vizier(); words = "Hipparcos")
```
"""
function AstroQuery.listcatalogs(vizier::Vizier; words = nothing, maxrec = 50)
    text = words === nothing ? "" : join(split(words), " ")
    isempty(text) &&
        throw(InvalidQuery("say what to search for, as in words = \"Hipparcos\""))
    form = ["-words" => text, "-meta" => "", "-meta.max" => string(rowlimit(maxrec))]
    found, = ask(VOTable.resources, vizier, form)
    catalogs = filter(r -> !isempty(r.name), found)
    return texttable("catalogs", :catalog => [r.name for r in catalogs],
                     :title => [r.description for r in catalogs])
end

"""
    listcolumns(vizier::Vizier, catalog) -> AstroQuery.Result

The columns of the tables of a catalogue, or of one table, with the columns `table`,
`column`, `unit`, `ucd`, `datatype` and `description`.

```julia
listcolumns(Vizier(), "II/246")
```
"""
function AstroQuery.listcolumns(vizier::Vizier, catalog::Union{AbstractString,Symbol})
    form = ["-source" => sources(catalog), "-meta.all" => ""]
    tables, = ask(VOTable.read, vizier, form)
    isempty(tables) && throw(InvalidQuery("VizieR has no catalogue $(repr(String(catalog)))"))
    rows = [(tablename(t), f) for t in tables for f in VOTable.fields(t)]
    return texttable("columns", :table => [t for (t, _) in rows],
        :column => [f.name for (_, f) in rows], :unit => [f.unit for (_, f) in rows],
        :ucd => [f.ucd for (_, f) in rows], :datatype => [f.datatype for (_, f) in rows],
        :description => [f.description for (_, f) in rows])
end

end
