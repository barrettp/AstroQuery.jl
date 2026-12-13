"""
    AstroQuery.VOTable

Read and write VOTable, the table format of the Virtual Observatory: see
[`AstroQuery.VOTable.read`](@ref) and [`AstroQuery.VOTable.write`](@ref). It knows nothing
of services or queries.
"""
module VOTable

using Base64: base64decode
using DataAPI: DataAPI
using EzXML: eachelement, nodecontent, nodename, parsexml, root
using Tables: Tables

include("table.jl")
include("read.jl")
include("binary.jl")
include("write.jl")

end
