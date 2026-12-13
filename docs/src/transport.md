# Transport

A transport exchanges one request for one response. [`AstroQuery.perform`](@ref) adds
redirects, cookies and errors on top, so a transport can be replaced, e.g., in tests.

```@docs
AstroQuery.AbstractTransport
AstroQuery.send
AstroQuery.DownloadsTransport
```

## Testing without the network

Record the responses of a service once, and answer from the files after that:

```julia
using AstroQuery

request = AstroQuery.Request("GET", "https://example.org/tap/capabilities")

# Once, with the network.
with_config(transport = AstroQuery.RecordTransport("fixtures")) do
    AstroQuery.perform(request)
end

# In the tests.
with_config(transport = AstroQuery.ReplayTransport("fixtures")) do
    AstroQuery.perform(request)
end
```

```@docs
AstroQuery.RecordTransport
AstroQuery.ReplayTransport
```

Recorded text has anything that looks like an IP address replaced, which can also change
data that looks like one. A request that gets different answers over time, such as the
polling of an asynchronous job, cannot be replayed yet.

## The `Downloads` standard library

The behavior of `Downloads` on the points that matter here is checked by
`test/transport/downloads.jl`.

```@docs
AstroQuery.downloader
```

HTTPS, certificate checks, HTTP/2 and proxies are not tested.
