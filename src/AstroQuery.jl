module AstroQuery

using Downloads: Downloads, Curl
using Preferences: load_preference
using Scratch: @get_scratch!
using SHA: sha256
using ScopedValues: ScopedValue, with
using TOML: TOML
using URIs: URIs, URI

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

end
