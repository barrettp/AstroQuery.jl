"""
    FilePart(filename, data; content_type = "application/octet-stream")

A file in the `multipart` body of an [`AstroQuery.Request`](@ref).
"""
struct FilePart
    filename::String
    data::Vector{UInt8}
    content_type::String
end

function FilePart(filename, data; content_type = "application/octet-stream")
    has_line_break(content_type) && throw(ArgumentError("line break in a content type"))
    return FilePart(String(filename), Vector{UInt8}(data), String(content_type))
end

has_line_break(s) = occursin('\r', s) || occursin('\n', s)

# As browsers write names and file names inside the quotes of a part header.
quoted(s) = replace(String(s), '"' => "%22", '\r' => "%0D", '\n' => "%0A")

function part_bytes(name, part::FilePart, secret)
    head = "Content-Disposition: form-data; name=\"$(quoted(name))\"; " *
           "filename=\"$(quoted(part.filename))\"\r\nContent-Type: $(part.content_type)\r\n\r\n"
    bytes = vcat(Vector{UInt8}(head), part.data)
    return bytes, bytes, nothing
end

function part_bytes(name, value, secret)
    head = "Content-Disposition: form-data; name=\"$(quoted(name))\"\r\n\r\n"
    bytes = Vector{UInt8}(head * string(value))
    issecret_parameter(string(name), secret) || return bytes, bytes, nothing
    return bytes, Vector{UInt8}(head * HIDDEN), string(value)
end

"""
Return the content type, the body, the body with secret values hidden, and those values.
The boundary comes from the content, so that the same parts give the same body.
"""
function encode_multipart(parts, secret)
    encoded = [part_bytes(name, value, secret) for (name, value) in parts]
    boundary = "astroquery-" * bytes2hex(sha256(reduce(vcat, map(e -> e[2], encoded); init = UInt8[])))[1:32]
    function assemble(index)
        io = IOBuffer()
        for e in encoded
            write(io, "--", boundary, "\r\n", e[index], "\r\n")
        end
        write(io, "--", boundary, "--\r\n")
        return take!(io)
    end
    values = String[e[3] for e in encoded if e[3] !== nothing]
    return "multipart/form-data; boundary=$boundary", assemble(1), assemble(2), values
end
