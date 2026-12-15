# The addresses of the data servers, from servers.toml, which says where they come from.

const SERVERFILE = joinpath(@__DIR__, "servers.toml")
include_dependency(SERVERFILE)

const SERVERS = let table = TOML.parsefile(SERVERFILE)
    [(service = service, kind = kind, url = String(url))
     for service in sort!(collect(keys(table)))
     for kind in sort!(collect(keys(table[service])))
     for url in table[service][kind]]
end

"""
    servers([service]; kind) -> rows

The addresses of the data servers that are known to the package, as a table with the columns
`service`, `kind` and `url`: all of them, or those of one `service`, or of one `kind` of
interface. Where a service has several addresses of one kind, they are mirrors, and the
first is preferred.

The kinds `tap`, `sia`, `ssa`, `conesearch`, `datalink`, `registry` and `sesame`
are protocols. An `api` is a service's own interface for programs, `lookup` its look-up of
object names, `web` a form or CGI program made for people, and `data` where files or tables
are fetched.

```julia
servers()                             # every address
servers("vizier")                     # those of one service
servers(kind = "tap")                 # every TAP service

gaia = VO.TAPService(first(servers("gaia"; kind = "tap")).url)
```

That an address is listed does not say that the package has a client for the service, or
that the server is up.
"""
function servers(service::Union{Nothing,AbstractString} = nothing;
                 kind::Union{Nothing,AbstractString} = nothing)
    service === nothing || any(row -> row.service == service, SERVERS) ||
        throw(ArgumentError("no servers are listed for \"$service\""))
    return filter(SERVERS) do row
        (service === nothing || row.service == service) && (kind === nothing || row.kind == kind)
    end
end
