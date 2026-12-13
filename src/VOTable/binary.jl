# The cells of BINARY and BINARY2: big-endian numbers, row after row. A cell of variable
# length starts with its number of elements in four bytes. A row of BINARY2 starts with one
# bit for each column, set if the column has no value.

mutable struct Cursor
    const data::Vector{UInt8}
    position::Int
end

remaining(cursor::Cursor) = length(cursor.data) - cursor.position + 1

# Step over `n` bytes and return where they start.
function advance!(cursor::Cursor, n::Integer)
    0 <= n <= remaining(cursor) || formaterror("the binary data ends within a row")
    start = cursor.position
    cursor.position += n
    return start
end

# A big-endian unsigned integer.
function unsigned(::Type{U}, data, i) where {U}
    value = zero(U)
    for k in 0:sizeof(U)-1
        value = (value << 8) | U(data[i+k])
    end
    return value
end

bits(::Type{UInt8}) = UInt8
bits(::Type{Int16}) = UInt16
bits(::Type{Int32}) = UInt32
bits(::Type{Int64}) = UInt64
bits(::Type{Float32}) = UInt32
bits(::Type{Float64}) = UInt64

number(::Type{T}, data, i) where {T<:Real} = reinterpret(T, unsigned(bits(T), data, i))
number(::Type{Complex{T}}, data, i) where {T} =
    complex(number(T, data, i), number(T, data, i + sizeof(T)))

function booleanbyte(cell, byte)
    byte in (UInt8('T'), UInt8('t'), UInt8('1')) && return true
    byte in (UInt8('F'), UInt8('f'), UInt8('0')) && return false
    byte in (0x00, UInt8(' '), UInt8('?')) && return missing
    formaterror("column ", repr(cell.name), " has a byte that is not a boolean")
end

# Text up to the first zero byte. A service may send other than ASCII in a char column.
function chartext(data)
    stop = findfirst(==(0x00), data)
    bytes = data[1:(stop === nothing ? end : stop - 1)]
    isvalid(String, bytes) && return String(bytes)
    return String(map(Char, bytes))
end

function unicodetext(data)
    units = UInt16[unsigned(UInt16, data, i) for i in 1:2:length(data)-1]
    stop = findfirst(==(0x0000), units)
    return transcode(String, units[1:(stop === nothing ? end : stop - 1)])
end

function readvalue(cursor::Cursor, cell::Cell, lengthgiven::Bool, strict::Bool)
    T = cell.element
    data = cursor.data
    count = lengthgiven ? Int(unsigned(UInt32, data, advance!(cursor, 4))) :
            isstring(cell) ? max(cell.width, 1) * prod(cell.dims; init = 1) :
            prod(cell.dims; init = 1)
    if isstring(cell)
        unit = cell.datatype == "unicodeChar" ? 2 : 1
        start = advance!(cursor, count * unit)
        bytes = @view data[start:start+count*unit-1]
        decode = unit == 2 ? unicodetext : chartext
        if !isarray(cell)
            text = decode(bytes)
            return isempty(text) || text == cell.null ? missing : text
        end
        width = max(cell.width, 1) * unit
        strings = String[String(rstrip(decode(@view bytes[i:min(i + width - 1, end)])))
                         for i in 1:width:length(bytes)]
        return stringarray(cell, strings)
    elseif cell.datatype == "bit"
        start = advance!(cursor, cld(count, 8))
        values = Bool[(data[start+(i-1)÷8] >> (7 - (i - 1) % 8)) & 0x01 == 0x01 for i in 1:count]
        return isarray(cell) ? arraycell(cell, values) : only(values)
    elseif T === Bool
        start = advance!(cursor, count)
        values = Union{Missing,Bool}[booleanbyte(cell, data[start+i]) for i in 0:count-1]
        return isarray(cell) ? arraycell(cell, values) : only(values)
    end
    size = sizeof(T)
    count <= remaining(cursor) ÷ size || formaterror("the binary data ends within a row")
    start = advance!(cursor, count * size)
    if !isarray(cell)
        value = number(T, data, start)
        # Without the null bits of BINARY2, NaN is all that says a number is missing.
        strict && allnan(value) && return missing
        return isnull(cell, value) ? missing : value
    end
    values = T[number(T, data, start + (i - 1) * size) for i in 1:count]
    if T <: AbstractFloat
        cell.null === nothing || replace!(values, cell.null => T(NaN))
        return arraycell(cell, values)
    elseif T <: Complex
        return arraycell(cell, values)
    end
    return arraycell(cell, Union{Missing,T}[isnull(cell, v) ? missing : v for v in values])
end

# Whether the number of elements of a cell is written before it.
lengthgiven(cell::Cell) = cell.variable || (isstring(cell) && cell.width == 0)

function readbinary(data::Vector{UInt8}, cells, columns, nulls::Bool)
    isempty(cells) && return
    cursor = Cursor(data, 1)
    flags = nulls ? cld(length(cells), 8) : 0
    given = map(lengthgiven, cells)
    while remaining(cursor) > 0
        row = cursor.position
        advance!(cursor, flags)
        for (i, cell) in enumerate(cells)
            value = readvalue(cursor, cell, given[i], !nulls)
            if nulls && (data[row+(i-1)÷8] >> (7 - (i - 1) % 8)) & 0x01 == 0x01
                value = missing
            end
            push!(columns[i], value)
        end
        cursor.position > row || return   # columns that take no bytes have no rows
    end
end
