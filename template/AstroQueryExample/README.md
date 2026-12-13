# Template for a service client

Copy this folder to `lib/AstroQueryName`, where `Name` is that of your service, and then:

1. Set the name, a new UUID and the authors in `Project.toml`.
2. Rename the module and the type, and replace the address and the queries.
3. Record answers of the service for the tests, as
   [AstroQuerySimbad](../../lib/AstroQuerySimbad/test/record.jl) does.
4. Add the package to the jobs in `.github/workflows/CI.yml`, a query to `live/runtests.jl`
   and a page to `docs/src`.

The rules that a client follows are in [the documentation](../../docs/src/clients.md).
