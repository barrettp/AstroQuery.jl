# Cache

A service client can have responses cached, so that a query made again is answered without
reaching the service. Nothing is cached unless the request asks for it:

```julia
AstroQuery.Request("GET", url; query, cache = "simbad")
```

`cache` names the folder of the service. An entry is used for one week by default.

A response is never cached if the request carries credentials, and is not kept if the
service reports an error.

```julia
withconfig(cache = false) do
    # neither read from the cache nor write to it
end

clearcache("simbad")   # one service
clearcache()           # all of them
```

The settings `cache`, `expiry` and `cachedir` are described under
[`withconfig`](@ref).

```@docs
clearcache
```
