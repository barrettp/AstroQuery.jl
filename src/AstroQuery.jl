module AstroQuery

using AstroAngles: parse_dms, parse_hms
using DataAPI: DataAPI
using Dates: DateTime, Millisecond, UTC, now, @dateformat_str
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

export VO, VOTable, query, resolve, parsecoords, images, imagelist, catalogs, columns,
    products, missions, collections,
    ephemeris, vectors, elements, properties, passbands, transmission, extinction, observations, observatories, levels, collisions, submit, abort, jobs, istruncated, TableList, servers, Simbad, Vizier, Mast,
    Heasarc, Gaia, Ned, Irsa, Nrao, Casda, Alma, Eso, Sdss, Exoplanets, Esa, SkyView, Cadc, Horizons, Sbdb,
    Svo, Noirlab, Hips, MocServer, Dust,
    Cdms, JplSpec, Keck, Mpc, Lco, Lamda, Nist, IrsaImages, Esasky, Miriade, Skybot, Datalab, Most
export AstroQueryError, QueryTimeout, RemoteServiceError, InvalidQuery, TableParseError,
    ResolveError, EmptyResponse, LoginError, ReplayError, withconfig, clearcache

include("errors.jl")
include("transport/redact.jl")
include("transport/multipart.jl")
include("transport/request.jl")
include("transport/retry.jl")
include("transport/downloads.jl")
include("transport/replay.jl")
include("config.jl")
include("transport/redirect.jl")
include("cache.jl")
include("webpage.jl")
include("files.jl")
include("servers.jl")
include("mirrors.jl")
include("coords.jl")
include("resolver.jl")
include("api.jl")
include("VOTable/VOTable.jl")
include("results.jl")
include("delimited.jl")
include("json.jl")
include("VO/VO.jl")

# The service clients, each in a module of its own.
include("clients/simbad.jl")
include("clients/vizier.jl")
include("clients/mast.jl")
include("clients/heasarc.jl")
include("clients/gaia.jl")
include("clients/ned.jl")
include("clients/irsa.jl")
include("clients/nrao.jl")
include("clients/casda.jl")
include("clients/alma.jl")
include("clients/eso.jl")
include("clients/sdss.jl")
include("clients/exoplanets.jl")
include("clients/esa.jl")
include("clients/skyview.jl")
include("clients/cadc.jl")
include("clients/horizons.jl")
include("clients/sbdb.jl")
include("clients/svo.jl")
include("clients/noirlab.jl")
include("clients/cds.jl")
include("clients/dust.jl")
include("clients/lines.jl")
include("clients/keck.jl")
include("clients/mpc.jl")
include("clients/lco.jl")
include("clients/lamda.jl")
include("clients/nist.jl")
include("clients/images.jl")
include("clients/esasky.jl")
include("clients/imcce.jl")
include("clients/datalab.jl")
include("clients/most.jl")
using .SimbadClient: Simbad
using .VizierClient: Vizier
using .MastClient: Mast
using .HeasarcClient: Heasarc
using .GaiaClient: Gaia
using .NedClient: Ned
using .IrsaClient: Irsa
using .NraoClient: Nrao
using .CasdaClient: Casda
using .AlmaClient: Alma
using .EsoClient: Eso
using .SdssClient: Sdss
using .ExoplanetsClient: Exoplanets
using .EsaClient: Esa
using .SkyViewClient: SkyView
using .CadcClient: Cadc
using .HorizonsClient: Horizons
using .SbdbClient: Sbdb
using .SvoClient: Svo
using .NoirlabClient: Noirlab
using .CdsClient: Hips, MocServer
using .DustClient: Dust
using .LinesClient: Cdms, JplSpec
using .KeckClient: Keck
using .MpcClient: Mpc
using .LcoClient: Lco
using .LamdaClient: Lamda
using .NistClient: Nist
using .ImagesClient: IrsaImages
using .EsaskyClient: Esasky
using .ImcceClient: Miriade, Skybot
using .DatalabClient: Datalab
using .MostClient: Most

# The names that code may use beside the exported ones, such as a service client. Julia
# 1.10 has no `public`.
VERSION >= v"1.11.0-DEV.469" && eval(Expr(:public, :AbstractService, :queryobject, :queryregion,
    :region, :Cone, :Box, :Request, :Response, :FilePart, :perform, :header, :trymirrors,
    :fastestmirror, :Mirrors, :preferred, :Result, :messages, :AbstractTransport, :send,
    :DownloadsTransport, :RecordTransport, :ReplayTransport, :downloader, :currenttimeout,
    :readcsv, :readjson))

end
