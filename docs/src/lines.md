# Spectral lines

To tell which molecule a line in a spectrum belongs to, or where to look for one, the two
standard catalogues of radio and submillimetre astronomy are the
[Cologne Database for Molecular Spectroscopy](https://cdms.astro.uni-koeln.de/) (CDMS) and the
[catalogue of JPL](https://spec.jpl.nasa.gov/). Their clients,
[`Cdms`](@ref AstroQuery.Cdms) and [`JplSpec`](@ref AstroQuery.JplSpec), are part of
AstroQuery and are used in the same way.

## The species

`catalogs` lists the species of a catalogue, or those whose name holds some words:

```julia
using AstroQuery, Unitful

catalogs(Cdms(); words = "CH3OH")
catalogs(JplSpec(); words = "CO")
```

Each has its `molecule`, the `tag` that the catalogue knows it by, the number of its `lines`
and the base 10 logarithm of its partition function at several temperatures, such as `lgq300`
at 300 K. The two catalogues name and number species in their own ways: methanol is tag 32504
in CDMS and 32003 in JPL.

## The lines

`query` gives the lines of a molecule, in order of frequency, between two frequencies if they
are given:

```julia
found = query(Cdms(), "CO"; frequency = (100u"GHz", 400u"GHz"))
found = query(JplSpec(), "CO"; frequency = (100u"GHz", 400u"GHz"))
found = query(Cdms(), ["CO", "CH3OH"]; frequency = (96u"GHz", 116u"GHz"), minintensity = -5)
```

A molecule is a name or a tag. A name without its vibrational states stands for all the
species so named: in CDMS, `"CO"` is both `"CO, v=0"` and `"CO, v=1-3"`. Isotopologues are
species of their own, such as `"CO-18"` in CDMS and `"CO-18"` or `"C-13-O"` in JPL.

CDMS can also be asked for the lines of all species between two frequencies, which answers
the question of what a line may be. Keep the range small:

```julia
query(Cdms(); frequency = (115.2u"GHz", 115.3u"GHz"), minintensity = -6)
```

The columns of a table of lines are:

- `molecule` and `tag`;
- `frequency` and `uncertainty`, in MHz;
- `intensity`: the base 10 logarithm of the integrated intensity at 300 K, in nm² MHz;
- `dof`: the degrees of freedom of rotation, 0 for atoms, 2 for linear molecules and 3 for
  the others;
- `lowerenergy`: the energy of the lower state, in cm⁻¹;
- `degeneracy`: that of the upper state;
- `measured`: whether the frequency was measured in a laboratory, and not only computed;
- `qnfmt`, `upper` and `lower`: the quantum numbers of the two states, as the catalogue
  writes them, and the number of their format.

The [description of the format](https://cdms.astro.uni-koeln.de/classic/predictions/description.html)
tells how to read the quantum numbers.

## The two differ

CDMS searches for the lines on its server. The search form of JPL no longer answers, so the
client reads the file of each species that is asked for, which holds all of its lines, and
chooses among them on your computer. It keeps the files in the [cache](cache.md). For the
same reason `JplSpec` cannot be asked for all species at once.

## Settings

The addresses are those of `servers("cdms")` and `servers("jplspec")`. For JPL there is a
second one, a copy of the catalogue in the Internet Archive, which is older. Choose others
with `Cdms(mirrors = ..., data = ...)` and `JplSpec(mirrors = ...)`, or for good with the
preferences `cdms`, `cdmsdata` and `jplspec`.

Cite the catalogue that you use, as its web pages ask.

## Not there yet

The other choices of the search form of CDMS, such as temperatures other than 300 K, and
limits on quantum numbers or on the energy of a state.

## Reference

```@docs
AstroQuery.Cdms
AstroQuery.JplSpec
AstroQuery.catalogs(::AstroQuery.Cdms)
AstroQuery.query(::AstroQuery.Cdms, ::Any)
```
