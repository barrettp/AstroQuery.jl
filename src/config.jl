const DEFAULTTIMEOUT = 60.0
const DEFAULTRETRIES = 2
const DEFAULTSPACING = 0.2

const TIMEOUT = ScopedValue{Union{Nothing,Float64}}(nothing)
const RETRIES = ScopedValue{Union{Nothing,Int}}(nothing)
const SPACING = ScopedValue{Union{Nothing,Float64}}(nothing)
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

function checkretries(retries)
    retries isa Integer && retries >= 0 ||
        throw(ArgumentError("retries is a number of attempts, not $(repr(retries))"))
    return Int(retries)
end

function checkspacing(spacing::Real)
    isfinite(spacing) && spacing >= 0 ||
        throw(ArgumentError("a spacing is a number of seconds, not $spacing"))
    return Float64(spacing)
end

function checkexpiry(expiry::Real)
    expiry > 0 || throw(ArgumentError("a cache expiry is a positive number of seconds, not $expiry"))
    return Float64(expiry)
end

"""
    withconfig(f; timeout, retries, spacing, transport, cache, expiry, cachedir)

Call `f` with other settings, for it and for the tasks that it starts.

- `timeout`: seconds allowed for each exchange with a service.
- `retries`: how often a request is made again after a failed connection or a busy server,
  see [`AstroQuery.perform`](@ref). 0 for never.
- `spacing`: the least number of seconds between two requests to one server. 0 for none.
- `transport`: how requests are sent, e.g., a [`AstroQuery.ReplayTransport`](@ref).
- `cache`: `false` to neither read nor write cached responses.
- `expiry`: seconds for which a cached response is used.
- `cachedir`: where responses are cached.

```julia
withconfig(timeout = 300) do
    # queries made here may take 5 minutes
end
```

The lasting defaults are the preferences `timeout` (60 s), `retries` (2), `spacing`
(0.2 s), `cache` (`true`), `expiry` (one week) and `cachedir` (a scratch space of the
package). Some services shut out whoever asks too often, SIMBAD above about 5 queries a
second, so think before you lower `spacing`.

```julia
using AstroQuery, Preferences
set_preferences!(AstroQuery, "timeout" => 300)
```

On Julia 1.10, do not call `Logging.with_logger` inside the block, as the settings are lost
there. Use `ScopedValues.with_logger` instead. Setting the logger outside is fine.
"""
function withconfig(f; timeout = nothing, retries = nothing, spacing = nothing,
                     transport = nothing, cache = nothing, expiry = nothing, cachedir = nothing)
    settings = Pair{<:ScopedValue}[]
    timeout === nothing || push!(settings, TIMEOUT => checktimeout(timeout))
    retries === nothing || push!(settings, RETRIES => checkretries(retries))
    spacing === nothing || push!(settings, SPACING => checkspacing(spacing))
    transport === nothing || push!(settings, TRANSPORT => transport)
    cache === nothing || push!(settings, CACHE => cache)
    expiry === nothing || push!(settings, EXPIRY => checkexpiry(expiry))
    cachedir === nothing || push!(settings, CACHEDIR => String(cachedir))
    return isempty(settings) ? f() : with(f, settings...)
end

"""
    AstroQuery.currenttimeout() -> seconds

The timeout that a request gets: that of [`withconfig`](@ref), or else of the preference
`timeout`. A client of a slow service can ask for more.
"""
function currenttimeout()
    timeout = TIMEOUT[]
    timeout === nothing || return timeout
    return checktimeout(load_preference(@__MODULE__, "timeout", DEFAULTTIMEOUT))
end

function currentretries()
    retries = RETRIES[]
    retries === nothing || return retries
    return checkretries(load_preference(@__MODULE__, "retries", DEFAULTRETRIES))
end

function currentspacing()
    spacing = SPACING[]
    spacing === nothing || return spacing
    return checkspacing(load_preference(@__MODULE__, "spacing", DEFAULTSPACING))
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
