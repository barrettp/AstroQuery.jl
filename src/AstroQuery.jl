module AstroQuery

using AstroAngles: parse_dms, parse_hms
using DataAPI: DataAPI
using Dates: DateTime, Millisecond
using Downloads: Downloads, Curl
using EzXML: parsexml, nodecontent
using Preferences: load_preference
using Scratch: @get_scratch!
using SHA: sha256
using ScopedValues: ScopedValue, with
using SkyCoords: AbstractSkyCoords, ICRSCoords
using Tables: Tables
using TOML: TOML
using Unitful: Quantity, unit, ustrip, @u_str
using URIs: URIs, URI

export VO, VOTable, query, resolve, parsecoords, images, imagelist, listcatalogs, listcolumns,
    submit, abort, listjobs, istruncated, TableList
export AstroQueryError, QueryTimeout, RemoteServiceError, InvalidQuery, TableParseError,
    ResolveError, EmptyResponse, LoginError, ReplayError, withconfig, clearcache

include("errors.jl")
include("transport/redact.jl")
include("transport/multipart.jl")
include("transport/request.jl")
include("transport/downloads.jl")
include("transport/replay.jl")
include("config.jl")
include("transport/redirect.jl")
include("cache.jl")
include("files.jl")
include("mirrors.jl")
include("coords.jl")
include("resolver.jl")
include("api.jl")
include("VOTable/VOTable.jl")
include("results.jl")
include("VO/VO.jl")

end
