# Tables written as text with commas, for the services that have no better way to answer.

# The rows of a CSV text, of which a field may be quoted, with `""` for a quote, and then
# hold commas and new lines.
function csvrows(text::AbstractString)
    rows = Vector{String}[]
    row, field = String[], IOBuffer()
    quoted, started = false, false
    chars = collect(text)
    i = 1
    endrow() = (push!(row, String(take!(field))); push!(rows, row))
    while i <= length(chars)
        c = chars[i]
        if quoted
            if c != '"'
                write(field, c)
            elseif i < length(chars) && chars[i+1] == '"'
                write(field, '"')
                i += 1
            else
                quoted = false
            end
        elseif c == '"'
            quoted = started = true
        elseif c == ','
            push!(row, String(take!(field)))
            started = true
        elseif c == '\n' || c == '\r'
            c == '\r' && i < length(chars) && chars[i+1] == '\n' && (i += 1)
            if started || !isempty(row)
                endrow()
            end
            row, started = String[], false
        else
            write(field, c)
            started = true
        end
        i += 1
    end
    (started || !isempty(row)) && endrow()
    return rows
end

const REAL = r"^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?$"

# The type that a column of text holds. A whole number that is too large for an integer
# keeps its digits, as text.
function guessed(cells)
    all(c -> tryparse(Int64, c) !== nothing, cells) && return "long"
    all(c -> occursin(REAL, c), cells) &&
        !any(c -> occursin(r"^[+-]?[0-9]{19,}$", c), cells) && return "double"
    return "char"
end

cell(::Type{String}, text) = text
cell(::Type{Bool}, text) = lowercase(text) in ("true", "1") ? true :
    lowercase(text) in ("false", "0") ? false : nothing
cell(T::Type, text) = tryparse(T, text)

const CSVTYPES = Dict("long" => Int64, "double" => Float64, "boolean" => Bool, "char" => String)

# A column of text as values of a type, or nothing if a cell is not one. An empty cell is
# missing.
function typed(::Type{T}, cells) where {T}
    values = Vector{Union{Missing,T}}(missing, length(cells))
    for (i, text) in enumerate(cells)
        isempty(text) && continue
        value = cell(T, text)
        value === nothing && return nothing
        values[i] = value
    end
    return values
end

"""
    AstroQuery.readcsv(text; name, types, units) -> VOTable.Table or nothing

The table that CSV text holds, of which the first line names the columns, or `nothing` if
the lines do not all have as many fields. `types` and `units` say what columns of a name
hold: `"long"`, `"double"`, `"boolean"` or `"char"`, and a unit. The type of another column,
or of one that does not hold what was said, is that of its cells.
"""
function readcsv(text::AbstractString; name = "result", types = Dict{String,String}(),
                 units = Dict{String,String}())
    lines = csvrows(text)
    isempty(lines) && return nothing
    names, rows = lines[1], lines[2:end]
    all(r -> length(r) == length(names), rows) || return nothing
    fields, columns = VOTable.Field[], AbstractVector[]
    for (j, column) in enumerate(names)
        cells = String[row[j] for row in rows]
        datatype = get(types, column, nothing)
        values = datatype === nothing ? nothing : typed(CSVTYPES[datatype], cells)
        if values === nothing
            datatype = guessed(filter(!isempty, cells))
            values = typed(CSVTYPES[datatype], cells)
        end
        push!(fields, VOTable.Field(; name = column, datatype,
                                    arraysize = datatype == "char" ? "*" : "",
                                    unit = get(units, column, "")))
        push!(columns, values)
    end
    return VOTable.Table(fields, columns; name)
end
