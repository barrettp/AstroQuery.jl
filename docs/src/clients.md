# Service clients

A client is a subtype of [`AstroQuery.AbstractService`](@ref) with methods for what
[`query`](@ref) calls. The core reads the target and the sizes, so a client does not.

```julia
struct MyService <: AstroQuery.AbstractService end

function AstroQuery.queryobject(service::MyService, name::String; limit = 100)
    request = AstroQuery.Request("GET", url; query = (object = name, limit), cache = "myservice")
    response = AstroQuery.perform(request)
    # ...
end

function AstroQuery.queryregion(service::MyService, cone::AstroQuery.Cone; limit = 100)
    ra, dec = rad2deg(cone.center.ra), rad2deg(cone.center.dec)
    # ... cone.radius is in degrees
end
```

A client that does not do rectangles defines no method for [`AstroQuery.Box`](@ref). The
other verbs, such as [`images`](@ref), are defined by adding methods to them.

```@docs
AstroQuery.AbstractService
AstroQuery.queryobject
AstroQuery.queryregion
AstroQuery.region
AstroQuery.Cone
AstroQuery.Box
```

See [Making requests](requests.md) and [Downloads and mirrors](files.md) for what a client
builds on.
