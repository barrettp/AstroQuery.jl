# Testing

## Tests

From the root of the repository:

```bash
julia --project -e 'using Pkg; Pkg.test()'
```

The tests send nothing to the internet. They talk to a small server on `127.0.0.1`
(`test/transport/loopback.jl`), or to a pretend transport. They take under a minute, most of
it waiting to see what happens when that server is slow.

`test/transport/downloads.jl` checks both what AstroQuery changes in `Downloads` and how
`Downloads` behaves on its own. A failure of a test marked "default" means that
`Downloads` or libcurl has changed.

## Documentation

With Julia 1.11 or later, from the root of the repository:

```bash
julia --project=docs -e 'using Pkg; Pkg.instantiate()'
```

```bash
julia --project=docs docs/make.jl
```

The pages are written to `docs/build/`.

## Continuous integration

GitHub Actions runs the tests on Linux with the oldest supported Julia, 1.10, the current
release and the next pre-release, and on Windows with the current release. It also builds
the documentation. macOS is not tested there for now, because its runners are often not
available, so run the tests on a Mac after a change that could depend on the platform.
