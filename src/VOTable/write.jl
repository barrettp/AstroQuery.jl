# Writing a table as a VOTable with TABLEDATA, e.g. to upload it with a query.

const WRITTEN = Pair{Type,String}[
    Bool => "boolean", UInt8 => "unsignedByte", Union{Int8,Int16} => "short",
    Union{UInt16,Int32} => "int", Union{UInt32,Int64,UInt64} => "long",
    Union{Float16,Float32} => "float", Float64 => "double",
    Union{ComplexF16,ComplexF32} => "floatComplex", ComplexF64 => "doubleComplex"]

datatype(::Type{T}) where {T} =
    (i = findfirst(p -> T <: first(p), WRITTEN); i === nothing ? nothing : last(WRITTEN[i]))

# `write` in this module writes a VOTable.
put(io, parts::AbstractString...) = foreach(p -> Base.write(io, p), parts)

const TEXT = Union{AbstractString,AbstractChar,Symbol}

# The type that the values of a column share, leaving `missing` out.
function valuetype(column)
    T = nonmissingtype(eltype(column))
    (T === Any || T isa Union) || return T
    found = Union{}
    for value in column
        value === missing || (found = typejoin(found, typeof(value)))
    end
    return found
end

unwritable(name, what) = formaterror("column ", repr(name), " cannot be written: ", what)

# The `datatype` and `arraysize` of a column.
function columnshape(name, column)
    T = valuetype(column)
    T === Union{} && return "char", "*"            # nothing but missing
    if T <: TEXT
        ascii = all(v -> v === missing || isascii(string(v)), column)
        return ascii ? "char" : "unicodeChar", "*"
    end
    scalar = datatype(T)
    scalar === nothing || return scalar, ""
    if T <: AbstractArray
        element = datatype(nonmissingtype(eltype(T)))
        element === nothing && unwritable(name, "arrays of $(eltype(T)) have no VOTable datatype")
        sizes = unique(size(v) for v in column if v !== missing)
        all(s -> length(s) == 1, sizes) && return element, "*"
        length(sizes) == 1 && return element, join(only(sizes), "x")
        unwritable(name, "its arrays differ in shape")
    end
    hint = occursin("Quantity", string(T)) ? "; remove the unit with ustrip" : ""
    unwritable(name, "values of type $T have no VOTable datatype$hint")
end

function checktext(text)
    isvalid(text) || formaterror("a string is not valid UTF-8")
    any(c -> c < ' ' && !(c in "\t\n\r"), text) &&
        formaterror("a string holds a control character, which XML cannot")
    return text
end

# A carriage return would be read as a line feed, and in an attribute both as a space.
escapetext(text) = replace(checktext(text),
    '&' => "&amp;", '<' => "&lt;", '>' => "&gt;", '\r' => "&#13;")
escapeattribute(text) = replace(checktext(text), '&' => "&amp;", '<' => "&lt;",
    '>' => "&gt;", '"' => "&quot;", '\t' => "&#9;", '\n' => "&#10;", '\r' => "&#13;")

writevalue(io, name, ::Missing) = nothing
writevalue(io, name, value::TEXT) = put(io, escapetext(string(value)))
writevalue(io, name, value::Bool) = put(io, value ? "T" : "F")
function writevalue(io, name, value::Integer)
    typemin(Int64) <= value <= typemax(Int64) || unwritable(name, "$value does not fit a long")
    put(io, string(value))
end
function writevalue(io, name, value::AbstractFloat)
    value = value isa Float16 ? Float32(value) : value
    put(io, isnan(value) ? "NaN" : isinf(value) ? (value > 0 ? "+Inf" : "-Inf") : string(value))
end
function writevalue(io, name, value::Complex)
    writevalue(io, name, real(value))
    put(io, " ")
    writevalue(io, name, imag(value))
end
function writevalue(io, name, value::AbstractArray)
    for (i, element) in enumerate(value)
        element === missing &&
            unwritable(name, "an array holds missing, which TABLEDATA cannot say")
        i == 1 || put(io, " ")
        writevalue(io, name, element)
    end
end
writevalue(io, name, value) = unwritable(name, "a value of type $(typeof(value))")

# Column metadata that a FIELD states in an attribute.
const DESCRIBED = ("unit", "ucd", "utype", "xtype")

function columnnotes(source, name)
    DataAPI.colmetadatasupport(typeof(source)).read || return Dict{String,String}()
    return Dict{String,String}(key => string(DataAPI.colmetadata(source, name, key))
        for key in DataAPI.colmetadatakeys(source, name) if key in (DESCRIBED..., "description"))
end

function writefield(io, source, name::Symbol, column)
    type, arraysize = columnshape(name, column)
    put(io, "<FIELD name=\"", escapeattribute(string(name)), "\" datatype=\"", type, "\"")
    isempty(arraysize) || put(io, " arraysize=\"", arraysize, "\"")
    notes = columnnotes(source, name)
    for key in DESCRIBED
        haskey(notes, key) && put(io, " ", key, "=\"", escapeattribute(notes[key]), "\"")
    end
    haskey(notes, "description") || return put(io, "/>\n")
    put(io, "><DESCRIPTION>", escapetext(notes["description"]), "</DESCRIPTION></FIELD>\n")
end

"""
    AstroQuery.VOTable.write(table; name = "") -> Vector{UInt8}

`table`, which implements Tables.jl, as a VOTable with its data as TABLEDATA. The unit,
UCD and description of a column are written if the table has them as column metadata.

The elements of a column may be booleans, integers, floating point or complex numbers,
strings, or arrays of numbers. `missing` is written as a cell without a value, as is an
empty string, and either is read back as `missing`, as is a number that is NaN. Quantities with units are not taken: remove the unit with `ustrip`.
"""
function write(table; name::AbstractString = "")
    Tables.istable(table) || formaterror("a ", typeof(table), " is not a table")
    columns = Tables.columns(table)
    names = collect(Symbol, Tables.columnnames(columns))
    isempty(names) && formaterror("a table without columns cannot be written")
    values = [Tables.getcolumn(columns, n) for n in names]
    allequal(length.(values)) || formaterror("the columns differ in length")

    io = IOBuffer()
    put(io, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n",
        "<VOTABLE version=\"1.3\" xmlns=\"http://www.ivoa.net/xml/VOTable/v1.3\">\n",
        "<RESOURCE type=\"results\">\n<TABLE")
    isempty(name) || put(io, " name=\"", escapeattribute(name), "\"")
    put(io, ">\n")
    for (n, column) in zip(names, values)
        writefield(io, table, n, column)
    end
    put(io, "<DATA>\n<TABLEDATA>\n")
    for row in eachindex(first(values))
        put(io, "<TR>")
        for (n, column) in zip(names, values)
            put(io, "<TD>")
            writevalue(io, n, column[row])
            put(io, "</TD>")
        end
        put(io, "</TR>\n")
    end
    put(io, "</TABLEDATA>\n</DATA>\n</TABLE>\n</RESOURCE>\n</VOTABLE>\n")
    return take!(io)
end
