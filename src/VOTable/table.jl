# A table of a VOTable, and what describes it.

"""
    AstroQuery.VOTable.FormatError(message)

A VOTable that cannot be read, or a table that cannot be written as one.
"""
struct FormatError <: Exception
    message::String
end

Base.showerror(io::IO, e::FormatError) = print(io, "FormatError: ", e.message)

formaterror(message...) = throw(FormatError(string(message...)))

"""
    AstroQuery.VOTable.Info

An INFO element of a VOTable: its `name`, `value` and `text`.
"""
struct Info
    name::String
    value::String
    text::String
end

"""
    AstroQuery.VOTable.Field

The description of a column or of a parameter: `name`, `id`, `datatype`, `arraysize`,
`unit`, `ucd`, `utype`, `xtype`, `description` and `null`, the value that stands for a
missing one. `ref` is the ID that it refers to, and `minimum`, `maximum` and `options` are
the values that it allows. Text that a VOTable does not give is `""`, and `null` is
`nothing`.
"""
Base.@kwdef struct Field
    name::String
    id::String = ""
    datatype::String
    arraysize::String = ""
    unit::String = ""
    ucd::String = ""
    utype::String = ""
    xtype::String = ""
    description::String = ""
    null::Union{Nothing,String} = nothing
    ref::String = ""
    minimum::String = ""
    maximum::String = ""
    options::Vector{String} = String[]
end

"""
    AstroQuery.VOTable.Param

A value that holds for a whole table: its [`Field`](@ref AstroQuery.VOTable.Field) as
`field`, and its `value`.
"""
struct Param
    field::Field
    value::Any
end

"""
    AstroQuery.VOTable.Group

Parameters that a VOTable groups under a `name`, as `params`.
"""
struct Group
    name::String
    params::Vector{Param}
end

"""
    AstroQuery.VOTable.Resource

A RESOURCE that describes something beside the tables, such as a service: its `id`, `name`,
`kind`, which is its type, `utype`, `description`, and its `params` and `groups`.
"""
struct Resource
    id::String
    name::String
    kind::String
    utype::String
    description::String
    params::Vector{Param}
    groups::Vector{Group}
end

"""
    AstroQuery.VOTable.Table

A table that implements Tables.jl. A column is `table.ra`, or `table[:ra]`, and a cell
without a value is `missing`. The unit, UCD and description of a column are its column
metadata, as DataAPI.jl reads it.

See also [`AstroQuery.VOTable.fields`](@ref) and [`AstroQuery.VOTable.params`](@ref).
"""
struct Table
    name::String
    description::String
    kind::String                    # the type of the RESOURCE, e.g. "results"
    names::Vector{Symbol}
    fields::Vector{Field}
    columns::Vector{AbstractVector}
    params::Vector{Param}
end

# Tables.jl needs names that differ, which a join of two tables need not give.
function columnsymbols(fields)
    used = Set{Symbol}()
    return map(enumerate(fields)) do (i, field)
        base = !isempty(field.name) ? field.name : !isempty(field.id) ? field.id : "column$i"
        name, n = Symbol(base), 1
        while name in used
            name = Symbol(base, "_", n += 1)
        end
        push!(used, name)
        name
    end
end

Table(fields::Vector{Field}, columns; name = "", description = "", kind = "results",
      params = Param[]) =
    Table(name, description, kind, columnsymbols(fields), fields, columns, params)

"""
    AstroQuery.VOTable.fields(table) -> Vector of Field

The descriptions of the columns, in their order.
"""
fields(table::Table) = getfield(table, :fields)

"""
    AstroQuery.VOTable.params(table) -> Vector of Param

The parameters of a table and of its resource.
"""
params(table::Table) = getfield(table, :params)

resourcekind(table::Table) = getfield(table, :kind)
columnlist(table::Table) = getfield(table, :columns)

function columnindex(table::Table, name::Symbol)
    i = findfirst(==(name), getfield(table, :names))
    i === nothing && throw(ArgumentError("the table has no column $(repr(name))"))
    return i
end
columnindex(table::Table, i::Integer) = Int(i)
columnindex(table::Table, name::AbstractString) = columnindex(table, Symbol(name))

Base.getproperty(table::Table, name::Symbol) = columnlist(table)[columnindex(table, name)]
Base.getindex(table::Table, column::Union{Symbol,Integer,AbstractString}) =
    columnlist(table)[columnindex(table, column)]
Base.propertynames(table::Table, private::Bool = false) = Tuple(getfield(table, :names))

Tables.istable(::Type{Table}) = true
Tables.columnaccess(::Type{Table}) = true
Tables.columns(table::Table) = table
Tables.columnnames(table::Table) = getfield(table, :names)
Tables.getcolumn(table::Table, i::Int) = columnlist(table)[i]
Tables.getcolumn(table::Table, name::Symbol) = table[name]
Tables.schema(table::Table) =
    Tables.Schema(getfield(table, :names), Type[eltype(c) for c in columnlist(table)])

DataAPI.ncol(table::Table) = length(columnlist(table))
DataAPI.nrow(table::Table) = isempty(columnlist(table)) ? 0 : length(first(columnlist(table)))

# Metadata, of the table and of its columns.

present(pairs) = [key => value for (key, value) in pairs if !isempty(value)]

tablemetadata(table::Table) =
    present(["name" => getfield(table, :name), "description" => getfield(table, :description)])

function columnmetadata(table::Table, column)
    field = fields(table)[columnindex(table, column)]
    return present(["unit" => field.unit, "ucd" => field.ucd, "utype" => field.utype,
                    "xtype" => field.xtype, "description" => field.description])
end

styled(value, style) = style ? (value, :note) : value

function lookup(entries, key, style)
    for (k, v) in entries
        k == key && return styled(v, style)
    end
    throw(ArgumentError("no metadata $(repr(String(key)))"))
end

function lookup(entries, key, default, style)
    for (k, v) in entries
        k == key && return styled(v, style)
    end
    return styled(default, style)
end

DataAPI.metadatasupport(::Type{Table}) = (read = true, write = false)
DataAPI.colmetadatasupport(::Type{Table}) = (read = true, write = false)

DataAPI.metadatakeys(table::Table) = first.(tablemetadata(table))
DataAPI.metadata(table::Table, key::AbstractString; style::Bool = false) =
    lookup(tablemetadata(table), key, style)
DataAPI.metadata(table::Table, key::AbstractString, default; style::Bool = false) =
    lookup(tablemetadata(table), key, default, style)

DataAPI.colmetadatakeys(table::Table, column) = first.(columnmetadata(table, column))
DataAPI.colmetadatakeys(table::Table) =
    (name => DataAPI.colmetadatakeys(table, name)
     for name in Tables.columnnames(table) if !isempty(columnmetadata(table, name)))
DataAPI.colmetadata(table::Table, column, key::AbstractString; style::Bool = false) =
    lookup(columnmetadata(table, column), key, style)
DataAPI.colmetadata(table::Table, column, key::AbstractString, default; style::Bool = false) =
    lookup(columnmetadata(table, column), key, default, style)

# Printing

typelabel(column) = replace(string(eltype(column)), "Union{Missing, " => "Union{Missing,")

function showcolumns(io::IO, table::Table)
    names = string.(Tables.columnnames(table))
    types = typelabel.(columnlist(table))
    units = [f.unit for f in fields(table)]
    width(list) = maximum(length, list; init = 0)
    limit = get(io, :limit, false)::Bool
    shown = limit ? min(length(names), 20) : length(names)
    for i in 1:shown
        line = string(" ", rpad(names[i], width(names)), "  ", rpad(types[i], width(types)),
                      "  ", rpad(units[i], width(units)), "  ", fields(table)[i].ucd)
        print(io, "\n", rstrip(line))
    end
    shown < length(names) && print(io, "\n and ", length(names) - shown, " more")
end

counted(n, what) = string(n, " ", what, n == 1 ? "" : "s")

shape(table::Table) =
    string(counted(DataAPI.nrow(table), "row"), " and ", counted(DataAPI.ncol(table), "column"))

Base.show(io::IO, table::Table) = print(io, "VOTable.Table with ", shape(table))

function Base.show(io::IO, ::MIME"text/plain", table::Table)
    show(io, table)
    showcolumns(io, table)
end
