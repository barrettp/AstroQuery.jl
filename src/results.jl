# What queries return.

"""
    TableList(name => table, ...)
    TableList(pairs)

Several tables, each with a name, kept in order. It is a dictionary by name that can also
be indexed by position:

```jldoctest
julia> tables = TableList("stars" => [1, 2], "galaxies" => [3]);

julia> tables["galaxies"] == tables[2]
true

julia> collect(keys(tables))
2-element Vector{String}:
 "stars"
 "galaxies"
```
"""
struct TableList{T} <: AbstractDict{String,T}
    names::Vector{String}
    tables::Vector{T}
end

function TableList(entries)
    list = collect(entries)
    names = String[first(entry) for entry in list]
    allunique(names) || throw(ArgumentError("two tables have the same name"))
    return TableList(names, [last(entry) for entry in list])
end
TableList(entries::Pair...) = TableList(entries)

Base.length(list::TableList) = length(list.names)
Base.iterate(list::TableList, i = 1) =
    i > length(list) ? nothing : (list.names[i] => list.tables[i], i + 1)

function Base.get(list::TableList, name::AbstractString, default)
    i = findfirst(==(name), list.names)
    return i === nothing ? default : list.tables[i]
end
Base.getindex(list::TableList, i::Integer) = list.tables[i]

Base.show(io::IO, list::TableList) =
    print(io, "TableList(", join((repr(name) for name in list.names), ", "), ")")

function Base.show(io::IO, ::MIME"text/plain", list::TableList)
    print(io, "TableList of ", length(list), length(list) == 1 ? " table" : " tables")
    for (i, name) in enumerate(list.names)
        print(io, "\n ", i, ": ", name)
    end
end

"""
    AstroQuery.Result

The table that a query returns. It implements Tables.jl, a column is `result.ra` or
`result[:ra]`, and the unit, UCD and description of a column are its column metadata, as
DataAPI.jl reads it. A cell without a value is `missing`. The columns are those of an
[`AstroQuery.VOTable.Table`](@ref).

[`istruncated`](@ref) says whether the service cut the table short, and
[`AstroQuery.messages`](@ref) what else it said.
"""
struct Result
    table::VOTable.Table
    truncated::Bool
    messages::Vector{VOTable.Info}
    resources::Vector{VOTable.Resource}   # what the response says beside its tables
end

"""
    AstroQuery.Result(table; truncated = false, messages, resources) -> AstroQuery.Result

The result of a query that answered with `table`, an
[`AstroQuery.VOTable.Table`](@ref). A service client makes one from what it has read.
"""
Result(table::VOTable.Table; truncated::Bool = false, messages = VOTable.Info[],
       resources = VOTable.Resource[]) = Result(table, truncated, messages, resources)

resulttable(result::Result) = getfield(result, :table)

"""
    istruncated(result)

Whether the service returned only a part of the answer, as it had more rows than it gives at
once or than `maxrec` allowed.
"""
istruncated(result::Result) = getfield(result, :truncated)

"""
    AstroQuery.messages(result) -> Vector of AstroQuery.VOTable.Info

What the service said of the query, as it sent it.
"""
messages(result::Result) = getfield(result, :messages)

VOTable.fields(result::Result) = VOTable.fields(resulttable(result))
VOTable.params(result::Result) = VOTable.params(resulttable(result))
VOTable.resources(result::Result) = getfield(result, :resources)

Base.getproperty(result::Result, name::Symbol) = resulttable(result)[name]
Base.getindex(result::Result, column::Union{Symbol,Integer,AbstractString}) =
    resulttable(result)[column]
Base.propertynames(result::Result, private::Bool = false) = propertynames(resulttable(result))

Tables.istable(::Type{Result}) = true
Tables.columnaccess(::Type{Result}) = true
Tables.columns(result::Result) = resulttable(result)

DataAPI.nrow(result::Result) = DataAPI.nrow(resulttable(result))
DataAPI.ncol(result::Result) = DataAPI.ncol(resulttable(result))
DataAPI.metadatasupport(::Type{Result}) = (read = true, write = false)
DataAPI.colmetadatasupport(::Type{Result}) = (read = true, write = false)
DataAPI.metadatakeys(result::Result) = DataAPI.metadatakeys(resulttable(result))
DataAPI.metadata(result::Result, key::AbstractString, default...; style::Bool = false) =
    DataAPI.metadata(resulttable(result), key, default...; style)
DataAPI.colmetadatakeys(result::Result, column...) =
    DataAPI.colmetadatakeys(resulttable(result), column...)
DataAPI.colmetadata(result::Result, column, key::AbstractString, default...; style::Bool = false) =
    DataAPI.colmetadata(resulttable(result), column, key, default...; style)

function Base.show(io::IO, result::Result)
    print(io, "Result with ", VOTable.shape(resulttable(result)))
    istruncated(result) && print(io, ", cut short")
end

function Base.show(io::IO, ::MIME"text/plain", result::Result)
    show(io, result)
    VOTable.showcolumns(io, resulttable(result))
end
