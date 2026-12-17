# Leiden Atomic and Molecular Database

To model the lines of a gas that is not in thermal equilibrium, as the gas of interstellar
clouds and of the envelopes of stars is, a radiative transfer code needs more than the
frequencies of the lines: the energy levels of the atom, ion or molecule, the Einstein
coefficients of its transitions, and the rate coefficients of its collisions with the likes of
H₂ and electrons. The [Leiden Atomic and Molecular Database](https://home.strw.leidenuniv.nl/~moldata/)
(LAMDA) collects them, for some sixty species, in the files that RADEX and RATRAN read. Its client,
[`Lamda`](@ref AstroQuery.Lamda), is part of AstroQuery, and complements the line catalogues of
[CDMS and JPL](lines.md), which give the lines themselves.

## The species and their files

`catalogs` lists the species, and `products` the data files of one:

```julia
using AstroQuery

lamda = Lamda()
catalogs(lamda)
products(lamda, "CO")
```

A species can have several files: for each isotopologue, and for each set of collision rates, as
`"hcn"`, `"hcn@xpol"` and `"hcn@hfs"` are for HCN, and `"ph2o@daniel"` and `"oh2o@daniel"` for
para- and ortho-water. The `label` of a file says which it is. The other verbs take the `file`.

## Transitions, levels and collisions

`query` gives the radiative transitions of a file, `levels` its energy levels, and `collisions`
the rate coefficients:

```julia
query(lamda, "hcl")
levels(lamda, "hcl")
collisions(lamda, "hcl"; partner = "para-H2")
```

The transitions have the numbers of their `up` and `low` levels, the Einstein coefficient
`einsteina` (s⁻¹), the `frequency` (GHz) and the energy `eup` of the upper level (K), and the
quantum numbers of both levels as the file writes them, which differ from file to file: a `J`,
a `J` and `F`, `1_1_0`. A file that leaves out the frequency or the energy has them worked out
from its levels.

The rate coefficients are given for each collision `partner`, transition and temperature, one
to a row, as a long table that can be pivoted or grouped as needed. A partner is one of
`"H2"`, `"para-H2"`, `"ortho-H2"`, `"electrons"`, `"H"`, `"He"` and `"H+"` (or its number, 1 to 7),
and limits the table to it; a file that does not list the partner throws a
[`ResolveError`](@ref AstroQuery.ResolveError). A molecule has several rows per transition,
one for each of its temperatures, so a table for a molecule with many levels can have a hundred
thousand rows.

## Settings

The address is that of `servers("lamda")`. Choose another with `Lamda(mirrors = ...)`, or for
good with the preference `lamda`. The pages and the files do not change often, so they are
[cached](cache.md).

LAMDA asks that those who use its data cite
[Schöier et al. (2005)](https://ui.adsabs.harvard.edu/abs/2005A&A...432..369S), say when they
got it, and cite the sources of the data of each molecule, which the pages of the species give.

## Not there yet

The data of the species with files in other formats, and the files themselves, as they are, for
RADEX: the data are in the tables, and can be written from them.

## Reference

```@docs
AstroQuery.Lamda
AstroQuery.catalogs(::AstroQuery.Lamda)
AstroQuery.products(::AstroQuery.Lamda, ::Any)
AstroQuery.queryobject(::AstroQuery.Lamda, ::String)
AstroQuery.levels(::AstroQuery.Lamda, ::Any)
AstroQuery.collisions(::AstroQuery.Lamda, ::Any)
```
