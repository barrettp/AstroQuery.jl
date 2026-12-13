"""
    AstroQuery.VO

The Virtual Observatory protocols that many archives share. So far: synchronous queries of a
TAP service, with uploads, what a response says of its query, the parts of ADQL that are easy
to get wrong, and the metadata of a service. Its tables are read by
[`AstroQuery.VOTable`](@ref).
"""
module VO

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, FilePart, InvalidQuery,
    QueryTimeout, RemoteServiceError, Request, Response, Result, TableParseError, checkfolder,
    excerpt, istext, parseurl, perform, redacturl, scrub
using ..AstroQuery.VOTable: VOTable, Info
using EzXML: eachelement, parsexml, root, nodename, nodecontent
using SkyCoords: AbstractSkyCoords, ICRSCoords
using Tables: Tables

include("status.jl")
include("adql.jl")
include("tap.jl")
include("vosi.jl")

end
