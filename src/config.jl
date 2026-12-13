const DEFAULTTIMEOUT = 60.0

const TIMEOUT = ScopedValue{Union{Nothing,Float64}}(nothing)
const TRANSPORT = ScopedValue{Union{Nothing,AbstractTransport}}(nothing)
const CACHE = ScopedValue{Union{Nothing,Bool}}(nothing)
const EXPIRY = ScopedValue{Union{Nothing,Float64}}(nothing)
const CACHEDIR = ScopedValue{Union{Nothing,String}}(nothing)

# Made at the first request, so that a Downloads.EASY_HOOK set before then applies.
const SHAREDTRANSPORT = Ref{Union{Nothing,DownloadsTransport}}(nothing)
const TRANSPORTLOCK = ReentrantLock()

function checktimeout(timeout::Real)
    isfinite(timeout) && timeout > 0 ||
        throw(ArgumentError("a timeout is a positive number of seconds, not $timeout"))
    return Float64(timeout)
end

function checkexpiry(expiry::Real)
    expiry > 0 || throw(ArgumentError("a cache expiry is a positive number of seconds, not $expiry"))
    return Float64(expiry)
end

"""
    withconfig(f; timeout, transport, cache, expiry, cachedir)

Call `f` with other settings, for it and for the tasks that it starts.

- `timeout`: seconds allowed for each exchange with a service.
- `transport`: how requests are sent, e.g., a [`AstroQuery.ReplayTransport`](@ref).
- `cache`: `false` to neither read nor write cached responses.
- `expiry`: seconds for which a cached response is used.
- `cachedir`: where responses are cached.

```julia
withconfig(timeout = 300) do
    # queries made here may take 5 minutes
end
```

The lasting defaults are the preferences `timeout` (60 s), `cache` (`true`),
`expiry` (one week) and `cachedir` (a scratch space of the package):

```julia
using AstroQuery, Preferences
set_preferences!(AstroQuery, "timeout" => 300)
```

On Julia 1.10, do not call `Logging.with_logger` inside the block, as the settings are lost
there. Use `ScopedValues.with_logger` instead. Setting the logger outside is fine.
"""
function withconfig(f; timeout = nothing, transport = nothing, cache = nothing,
                     expiry = nothing, cachedir = nothing)
    settings = Pair{<:ScopedValue}[]
    timeout === nothing || push!(settings, TIMEOUT => checktimeout(timeout))
    transport === nothing || push!(settings, TRANSPORT => transport)
    cache === nothing || push!(settings, CACHE => cache)
    expiry === nothing || push!(settings, EXPIRY => checkexpiry(expiry))
    cachedir === nothing || push!(settings, CACHEDIR => String(cachedir))
    return isempty(settings) ? f() : with(f, settings...)
end

function currenttimeout()
    timeout = TIMEOUT[]
    timeout === nothing || return timeout
    return checktimeout(load_preference(@__MODULE__, "timeout", DEFAULTTIMEOUT))
end

function currentcache()
    cache = CACHE[]
    cache === nothing || return cache
    return load_preference(@__MODULE__, "cache", true)::Bool
end

function currentexpiry()
    expiry = EXPIRY[]
    expiry === nothing || return expiry
    return checkexpiry(load_preference(@__MODULE__, "expiry", DEFAULTEXPIRY))
end

function cachedir()
    directory = CACHEDIR[]
    directory === nothing || return directory
    directory = load_preference(@__MODULE__, "cachedir", nothing)
    directory === nothing || return String(directory)
    return @get_scratch!("responses")
end

function currenttransport()
    transport = TRANSPORT[]
    transport === nothing || return transport
    return lock(TRANSPORTLOCK) do
        shared = SHAREDTRANSPORT[]
        shared === nothing && (shared = SHAREDTRANSPORT[] = DownloadsTransport())
        shared
    end
end
