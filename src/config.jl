const DEFAULTTIMEOUT = 60.0

const TIMEOUT = ScopedValue{Union{Nothing,Float64}}(nothing)
const TRANSPORT = ScopedValue{Union{Nothing,AbstractTransport}}(nothing)

# Made at the first request, so that a Downloads.EASY_HOOK set before then applies.
const SHAREDTRANSPORT = Ref{Union{Nothing,DownloadsTransport}}(nothing)
const TRANSPORTLOCK = ReentrantLock()

function checktimeout(timeout::Real)
    isfinite(timeout) && timeout > 0 ||
        throw(ArgumentError("a timeout is a positive number of seconds, not $timeout"))
    return Float64(timeout)
end

"""
    withconfig(f; timeout, transport)

Call `f` with other settings, for it and for the tasks that it starts.

- `timeout`: seconds allowed for each exchange with a service.
- `transport`: how requests are sent, e.g., a [`AstroQuery.ReplayTransport`](@ref).

```julia
withconfig(timeout = 300) do
    # queries made here may take 5 minutes
end
```

The lasting default for `timeout` is the preference of that name, 60 s if it is not set:

```julia
using AstroQuery, Preferences
set_preferences!(AstroQuery, "timeout" => 300)
```
"""
function withconfig(f; timeout = nothing, transport = nothing)
    settings = Pair{<:ScopedValue}[]
    timeout === nothing || push!(settings, TIMEOUT => checktimeout(timeout))
    transport === nothing || push!(settings, TRANSPORT => transport)
    return isempty(settings) ? f() : with(f, settings...)
end

function currenttimeout()
    timeout = TIMEOUT[]
    timeout === nothing || return timeout
    return checktimeout(load_preference(@__MODULE__, "timeout", DEFAULTTIMEOUT))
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
