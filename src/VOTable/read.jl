# Reading a VOTable, and the cells of TABLEDATA.

const DATATYPES = Dict{String,DataType}(
    "boolean" => Bool, "bit" => Bool, "unsignedByte" => UInt8, "short" => Int16,
    "int" => Int32, "long" => Int64, "char" => String, "unicodeChar" => String,
    "float" => Float32, "double" => Float64, "floatComplex" => ComplexF32,
    "doubleComplex" => ComplexF64)

# What one cell of a column holds. `dims` are the fixed dimensions of an array, and
# `variable` says that a further, last dimension has a length of its own in each cell. A
# string is a value of its own: its length is `width`, and is not among `dims`. A `width` of
# 0 is a single string of any length.
struct Cell
    name::String
    datatype::String
    element::DataType
    dims::Vector{Int}
    variable::Bool
    width::Int                       # characters of each string in an array of strings
    null::Any                        # the value that stands for a missing one
end

isstring(cell::Cell) = cell.element === String
isarray(cell::Cell) = cell.variable || !isempty(cell.dims)

function Cell(field::Field)
    haskey(DATATYPES, field.datatype) ||
        formaterror("column ", repr(field.name), " has an unknown datatype ", repr(field.datatype))
    element = DATATYPES[field.datatype]
    parts = isempty(field.arraysize) ? SubString{String}[] : split(strip(field.arraysize), 'x')
    variable = !isempty(parts) && endswith(last(parts), '*')
    variable && pop!(parts)
    dims = map(parts) do part
        n = tryparse(Int, part)
        n === nothing || n < 0 ? formaterror("column ", repr(field.name), " has an arraysize ",
            repr(field.arraysize), " that cannot be read") : n
    end
    width = 0
    if element === String
        # The first dimension counts the characters of a string.
        if !isempty(dims)
            width = popfirst!(dims)
        elseif variable
            variable = false          # one string, of any length
        else
            width = 1                 # without an arraysize, one character
        end
    end
    null = field.null
    if null !== nothing && element !== String
        null = element <: Number && !(element <: Bool) && !(element <: Complex) ?
               tryparse(element, strip(null)) : nothing
    end
    return Cell(field.name, field.datatype, element, dims, variable, width, null)
end

# The type of a column, before it is narrowed.
function celltype(cell::Cell)
    isarray(cell) || return cell.element
    n = length(cell.dims) + cell.variable
    element = cell.element === String || cell.element <: AbstractFloat ||
              cell.element <: Complex ? cell.element : Union{Missing,cell.element}
    return Array{element,n}
end

newcolumn(cell::Cell) = Union{Missing,celltype(cell)}[]

# Give a column the narrowest type that holds what it has.
function narrow(cell::Cell, column::Vector)
    if isarray(cell) && Missing <: eltype(celltype(cell))
        if !any(a -> a !== missing && any(ismissing, a), column)
            n = length(cell.dims) + cell.variable
            T = Array{cell.element,n}
            column = Union{Missing,T}[a === missing ? missing : convert(T, a) for a in column]
        end
    end
    any(ismissing, column) && return column
    return convert(Vector{nonmissingtype(eltype(column))}, column)
end

# A list of values as the array of a cell.
function shaped(cell::Cell, values::Vector)
    size = prod(cell.dims; init = 1)
    if cell.variable
        length(values) % max(size, 1) == 0 || wrongcount(cell, length(values))
        return reshape(values, cell.dims..., size == 0 ? 0 : length(values) ÷ size)
    end
    length(values) == size || wrongcount(cell, length(values))
    return reshape(values, cell.dims...)
end

wrongcount(cell, n) = formaterror("column ", repr(cell.name), " has a value of ", n,
    " elements, which does not fit its arraysize")

isnull(cell::Cell, value) = cell.null !== nothing && isequal(value, cell.null)

function parseboolean(cell, text)
    text in ("T", "t", "1") && return true
    text in ("F", "f", "0") && return false
    text in ("", "?") && return missing
    lowercase(text) == "true" && return true
    lowercase(text) == "false" && return false
    badvalue(cell, text)
end

badvalue(cell, text) = formaterror("column ", repr(cell.name), " has the value ",
    repr(String(text)), ", which is not of the datatype ", cell.datatype)

function parsenumber(cell, text)
    value = tryparse(cell.element, text)
    value === nothing && badvalue(cell, text)
    return isnull(cell, value) ? missing : value
end

# The numbers of a cell of TABLEDATA, separated by spaces.
function parselist(cell, text)
    tokens = split(text)
    T = cell.element
    if T <: Complex
        iseven(length(tokens)) || badvalue(cell, text)
        F = real(T)
        return T[complex(something(tryparse(F, tokens[i]), Some(nothing)),
                         something(tryparse(F, tokens[i+1]), Some(nothing)))
                 for i in 1:2:length(tokens)]
    elseif cell.datatype == "bit"
        bits = filter(!isspace, text)
        all(c -> c in "01", bits) || badvalue(cell, text)
        return Bool[c == '1' for c in bits]
    elseif T === Bool
        return Union{Missing,Bool}[parseboolean(cell, t) for t in tokens]
    elseif T <: AbstractFloat
        return T[isnull(cell, v) ? T(NaN) : v for v in (something(tryparse(T, t), Some(nothing))
                 for t in tokens) if v !== nothing || badvalue(cell, text)]
    end
    return Union{Missing,T}[parsenumber(cell, t) for t in tokens]
end

# The strings of an array of strings, `width` characters each.
function splitstrings(cell, text::AbstractString)
    characters = collect(text)
    width = max(cell.width, 1)
    return String[String(rstrip(c -> c == ' ' || c == '\0',
                                String(characters[i:min(i + width - 1, end)])))
                  for i in 1:width:length(characters)]
end

function arraycell(cell, values)
    isempty(values) && cell.variable && return missing
    return shaped(cell, values)
end

function stringarray(cell, strings)
    isempty(strings) && return missing
    # A service may leave off the padding of the last strings of a fixed array. An arraysize
    # that is far larger than the data is not believed, as it would take memory.
    size = prod(cell.dims; init = 1)
    cell.variable || !(0 < size - length(strings) <= 1000) ||
        append!(strings, fill("", size - length(strings)))
    return shaped(cell, strings)
end

# The value of a TD element.
function parsecell(cell::Cell, text::String)
    if isstring(cell)
        isarray(cell) && return stringarray(cell, splitstrings(cell, text))
        return isempty(text) || text == cell.null ? missing : text
    end
    stripped = strip(text)
    isempty(stripped) && return missing
    isarray(cell) && return arraycell(cell, parselist(cell, stripped))
    cell.element === Bool && cell.datatype == "boolean" && return parseboolean(cell, stripped)
    cell.datatype == "bit" && return only(parselist(cell, stripped))
    value = cell.element <: Complex ? only(parselist(cell, stripped)) :
            parsenumber(cell, stripped)
    # NaN is the other way that a number is said to be missing.
    return allnan(value) ? missing : value
end

allnan(value::AbstractFloat) = isnan(value)
allnan(value::Complex) = isnan(real(value)) && isnan(imag(value))
allnan(value) = false

# The document

attribute(node, name) = haskey(node, name) ? String(node[name]) : ""
description(node) = String(strip(nodecontent(node)))

function readfield(node)
    text = minimum = maximum = ""
    null = nothing
    options = String[]
    for child in eachelement(node)
        if nodename(child) == "DESCRIPTION"
            text = description(child)
        elseif nodename(child) == "VALUES"
            haskey(child, "null") && (null = String(child["null"]))
            for value in eachelement(child)
                element = nodename(value)
                element == "MIN" && (minimum = attribute(value, "value"))
                element == "MAX" && (maximum = attribute(value, "value"))
                element == "OPTION" && push!(options, attribute(value, "value"))
            end
        end
    end
    haskey(node, "datatype") ||
        formaterror("column ", repr(attribute(node, "name")), " has no datatype")
    return Field(; name = attribute(node, "name"), id = attribute(node, "ID"),
        datatype = attribute(node, "datatype"), arraysize = attribute(node, "arraysize"),
        unit = attribute(node, "unit"), ucd = attribute(node, "ucd"),
        utype = attribute(node, "utype"), xtype = attribute(node, "xtype"),
        description = text, null, ref = attribute(node, "ref"), minimum, maximum, options)
end

function readparam(node)
    field = readfield(node)
    text = attribute(node, "value")
    # A parameter that cannot be read is kept as its text, as it is not the data.
    value = try
        parsecell(Cell(field), text)
    catch err
        err isa FormatError || rethrow()
        text
    end
    return Param(field, value)
end

function readrows(node, cells, columns)
    for row in eachelement(node)
        nodename(row) == "TR" || continue
        i = 0
        for data in eachelement(row)
            nodename(data) == "TD" || continue
            i += 1
            i > length(cells) && break
            haskey(data, "encoding") && formaterror("a cell of TABLEDATA is encoded")
            push!(columns[i], parsecell(cells[i], String(nodecontent(data))))
        end
        i == length(cells) ||
            formaterror("a row does not have one cell for each of the ", length(cells), " columns")
    end
end

function readtable(node, kind, resourceparams, streams)
    name = attribute(node, "name")
    text = ""
    fields = Field[]
    params = copy(resourceparams)
    data = nothing
    for child in eachelement(node)
        element = nodename(child)
        element == "DESCRIPTION" && (text = description(child))
        element == "FIELD" && push!(fields, readfield(child))
        element == "PARAM" && push!(params, readparam(child))
        element == "DATA" && (data = child)
    end
    cells = Cell[Cell(f) for f in fields]
    columns = [newcolumn(c) for c in cells]
    if data !== nothing
        for child in eachelement(data)
            element = nodename(child)
            if element == "TABLEDATA"
                readrows(child, cells, columns)
            elseif element == "BINARY" || element == "BINARY2"
                readbinary(streamdata(child, streams), cells, columns, element == "BINARY2")
            elseif element == "FITS"
                formaterror("data held as FITS is not read")
            end
        end
    end
    narrowed = AbstractVector[narrow(c, col) for (c, col) in zip(cells, columns)]
    return Table(fields, narrowed; name, description = text, kind, params)
end

readparams(node) = Param[readparam(c) for c in eachelement(node) if nodename(c) == "PARAM"]

# A resource that describes rather than holds: its parameters and groups of them.
function readdescribing(node, params)
    text = ""
    groups = Group[]
    for child in eachelement(node)
        element = nodename(child)
        element == "DESCRIPTION" && (text = description(child))
        element == "GROUP" && push!(groups, Group(attribute(child, "name"), readparams(child)))
    end
    return Resource(attribute(node, "ID"), attribute(node, "name"), attribute(node, "type"),
                    attribute(node, "utype"), text, params, groups)
end

function readresource!(tables, resources, node, streams)
    kind = attribute(node, "type")
    isempty(kind) && (kind = "results")
    params = readparams(node)
    (kind == "meta" || haskey(node, "utype")) && push!(resources, readdescribing(node, params))
    for child in eachelement(node)
        element = nodename(child)
        element == "RESOURCE" && readresource!(tables, resources, child, streams)
        element == "TABLE" && push!(tables, readtable(child, kind, params, streams))
    end
end

# The data of a binary table may be longer than the XML parser takes in one piece, and is
# large in any case. It is taken out of the document before the document is parsed, and a
# mark is left in its place.
const STREAMTAG = r"""<(?:[\w.-]+:)?STREAM(?=[\s/>])(?:[^>"']|"[^"]*"|'[^']*')*>"""
const MARK = '@'

function takestreams(text::String)
    streams = SubString{String}[]
    pieces = IOBuffer()
    kept = 1
    for found in eachmatch(STREAMTAG, text)
        endswith(found.match, "/>") && continue
        start = found.offset + ncodeunits(found.match)
        stop = findnext('<', text, start)
        (stop === nothing || stop < kept || !startswith(SubString(text, stop), "</")) && continue
        push!(streams, SubString(text, start, prevind(text, stop)))
        put(pieces, SubString(text, kept, prevind(text, start)))
        put(pieces, string(MARK, length(streams)))
        kept = stop
    end
    isempty(streams) && return text, streams
    put(pieces, SubString(text, kept))
    return String(take!(pieces)), streams
end

function streamdata(node, streams)
    found = [c for c in eachelement(node) if nodename(c) == "STREAM"]
    length(found) == 1 || formaterror("binary data without a STREAM")
    stream = only(found)
    haskey(stream, "href") && formaterror("data held in another file is not read")
    encoding = attribute(stream, "encoding")
    encoding in ("", "base64") || formaterror("a STREAM encoded as ", repr(encoding), " is not read")
    text = String(nodecontent(stream))
    if startswith(text, MARK)
        i = tryparse(Int, SubString(text, 2))
        i !== nothing && i in eachindex(streams) && (text = streams[i])
    end
    try
        return base64decode(String(text))
    catch err
        err isa InterruptException && rethrow()
        formaterror("the data of a STREAM is not base64")
    end
end

function parsedocument(bytes::AbstractVector{UInt8})
    isempty(bytes) && formaterror("the document is empty")
    length(bytes) >= 2 && bytes[1] == 0x1f && bytes[2] == 0x8b &&
        formaterror("the document is compressed with gzip")
    text = String(copy(bytes))
    streams = SubString{String}[]
    # A VOTable declares no entities, and entities can be made to exhaust memory.
    occursin("<!ENTITY", text) && formaterror("the document declares XML entities")
    isvalid(text) && ((text, streams) = takestreams(text))
    document = try
        parsexml(text)
    catch err
        err isa InterruptException && rethrow()
        formaterror("not well-formed XML: ", first(sprint(showerror, err), 200))
    end
    return document, streams
end

"""
    AstroQuery.VOTable.read(bytes) -> Vector of Table

The tables of a VOTable, in the order of the document. The data may be held as TABLEDATA,
BINARY or BINARY2, but not as FITS or in another file.

The columns have the types of the VOTable: `short` is `Int16`, `double` is `Float64`, `char`
is `String`, and an array is an array. A column with a cell that has no value also holds
`missing`. An empty string has no value, as most ways of writing a VOTable cannot tell the
two apart. In TABLEDATA and BINARY a number that is NaN has no value either; BINARY2, which
marks the missing values, keeps it. Within an array, NaN stays.
"""
read(bytes::AbstractVector{UInt8}) = first(readall(bytes))

"""
    AstroQuery.VOTable.resources(bytes) -> Vector of Resource

The resources of a VOTable that describe something, such as a service.
"""
resources(bytes::AbstractVector{UInt8}) = last(readall(bytes))

# The tables of a document and its describing resources, from one parse.
function readall(bytes::AbstractVector{UInt8})
    document, streams = parsedocument(bytes)
    top = root(document)
    nodename(top) == "VOTABLE" ||
        formaterror("not a VOTable: the document is a ", nodename(top))
    tables, found = Table[], Resource[]
    for child in eachelement(top)
        nodename(child) == "RESOURCE" && readresource!(tables, found, child, streams)
    end
    return tables, found
end
