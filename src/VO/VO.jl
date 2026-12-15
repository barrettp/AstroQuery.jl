"""
    AstroQuery.VO

The Virtual Observatory protocols that many archives share: queries of a TAP service, run
while you wait or as jobs, with uploads; DataLink, which says what else belongs to a row;
what a response says of its query; the parts of ADQL that are easy to get wrong; and the
metadata of a service. Its tables are read by [`AstroQuery.VOTable`](@ref).
"""
module VO

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, FilePart, InvalidQuery,
    QueryTimeout, RemoteServiceError, Request, Response, Result, TableParseError, abort,
    checkfolder, excerpt, header, istext, iswebpage, jobs, pagemessage, parseurl, perform,
    query, redacturl, scrub, submit, unescapexml, upgraded, utf8, withconfig
using ..AstroQuery.VOTable: VOTable, Info
using Dates: DateTime, Millisecond
using EzXML: eachelement, parsexml, root, nodename, nodecontent
using SkyCoords: AbstractSkyCoords, ICRSCoords
using Tables: Tables
using URIs: URIs, URI

include("status.jl")
include("adql.jl")
include("tap.jl")
include("vosi.jl")
include("uws.jl")
include("datalink.jl")

VERSION >= v"1.11.0-DEV.469" && eval(Expr(:public, :TAPService, :availability, :capabilities,
    :literal, :identifier, :within, :shape,
    :columnname, :conditions, :QueryStatus, :failure, :Job, :phase, :status,
    :JobStatus, :links, :request, :descriptors, :Descriptor))

end
