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
