# Server addresses

The package knows the addresses of the data servers of many services. Most are those that
[astroquery](https://github.com/astropy/astroquery) uses.

```julia
using AstroQuery

servers("vizier")                     # the addresses of one service
servers(kind = "tap")                 # every TAP service

gaia = VO.TAPService(first(servers("gaia"; kind = "tap")).url)
query(gaia, "SELECT TOP 10 source_id, ra, dec FROM gaiadr3.gaia_source")
```

```@docs
servers
```

## The list

An address being listed does not say that the package has a client for the service, or that
the server is up. A `tap` address can be given to `VO.TAPService`, though some services ask
for a login.

```@eval
using AstroQuery, Markdown
rows = ["| `$(row.service)` | $(row.kind) | `$(row.url)` |" for row in servers()]
Markdown.parse(join(["| Service | Kind | Address |"; "|:--|:--|:--|"; rows], '\n'))
```
