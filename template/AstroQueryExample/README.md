# Template for a service client

This is for a client that is a package of its own. Most clients are a file in `src/clients`
of AstroQuery instead, see [the documentation](../../docs/src/clients.md).

Copy this folder to `lib/AstroQueryName`, where `Name` is that of your service, and then:

1. Set the name, a new UUID and the authors in `Project.toml`.
2. Rename the module and the type, and replace the address and the queries.
3. Record answers of the service for the tests, as
   [the SIMBAD tests](../../test/clients/simbad/record.jl) do.
4. Add the package to the jobs in `.github/workflows/CI.yml`, a query to `live/runtests.jl`
   and a page to `docs/src`.
5. Name the maintainer in the table of [the documentation](../../docs/src/clients.md).

The rules that a client follows are in [the documentation](../../docs/src/clients.md).
