# NIST Atomic Spectra Database

The [Atomic Spectra Database](https://physics.nist.gov/asd) (ASD) of the National Institute of
Standards and Technology holds the wavelengths, intensities and transition probabilities of
the spectral lines of the atoms and ions of the elements from hydrogen to einsteinium, and the
energy levels from which the lines come. It is the reference for the identification of the
lines of a laboratory or stellar spectrum, and a good complement of the molecular line
catalogues of [CDMS and JPL](lines.md) and of the collision data of [LAMDA](lamda.md). Its
client, [`Nist`](@ref AstroQuery.Nist), is part of AstroQuery.

The database has no programming interface, only the forms of its web pages. The client fills
them, asks for the answer as a text of columns, and reads the columns by their names.

## Lines

`query` finds the lines of one or several spectra, limited to a range of wavelengths:

```julia
using AstroQuery, Unitful

nist = Nist()
query(nist, "Fe II"; wavelength = (500u"nm", 510u"nm"))
query(nist, "Fe I; Fe II"; wavelength = (500u"nm", 500.5u"nm"))
```

A spectrum is named by its element and its stage of ionization in roman numerals, as the
database writes it: `"H I"` is neutral hydrogen, `"Fe II"` singly ionized iron, and `"Fe+"` is
the same. Several are separated by `;` or `,`, a range of stages is written `"Mg I-III"`, and
the name of an element alone, `"Ne"`, stands for all its stages. Without a `wavelength`, the
table holds all the lines, which for an element such as iron is many thousands, so give a range.

The table has a row for each line, in order of wavelength, and for each, the `spectrum` and the
`medium` of its wavelengths, the wavelength `observed` and the wavelength `ritz` (nm), the
relative `intensity`, the transition probability `aki` (s⁻¹) and its `accuracy`, the energy
(cm⁻¹), the configuration, the term and the J of the `lower` and the `upper` level, and the
`type` of the transition and the codes of its `transition` and `reference` in the
bibliography of the database.

A few things to know about the numbers:

- The wavelengths are in air from 200 nm to 2000 nm, and in vacuum outside that range, as the
  database gives them. The `medium` column says which.
- The `ritz` wavelength is worked out from the energy levels, and is the more exact. A line
  that was not seen in a laboratory, as the forbidden lines of the table often are, has no
  `observed` wavelength, and that is `missing`. So is the `aki` of a line that has none.
- The `intensity` is a text, as the database adds codes to it that say how the line looks, such
  as `"27bl(Fe I)"` for a line that is blended with one of Fe I.
- The `accuracy` of `aki` is a class: `"AAA"` is within 0.3 %, `"B"` within 10 %, `"D"` within
  50 %, `"E"` worse than that, and an empty text means that it is not known.
- The `type` is empty for an allowed line (an electric dipole), and `"M1"`, `"E2"` and the
  like for the forbidden ones. `allowed = false` or `forbidden = false` leaves out the lines of
  that kind.

A spectrum that has no lines in the range gives a table without rows; one that the database
does not know, or a range that is not one, throws an [`InvalidQuery`](@ref AstroQuery.InvalidQuery)
that says why.

## Levels

`levels` gives the energy levels of one spectrum:

```julia
levels(nist, "H I")
```

The columns are the `configuration`, the `term` and the `j` of the level, as texts, its `energy`
and `uncertainty` (cm⁻¹), the Landé factor `g`, which many levels lack, the leading
`percentages` of the components that make it, and the `reference`. The `flag` has the marks that
the database writes round an energy: `"[]"` where the level was worked out, `"()"` where it was
interpolated or extrapolated, and `"?"` where it is doubtful. The limit of a series has
`"Limit"` for its term and `"---"` for its J. The database gives the levels of one spectrum at
a time.

## Settings

The address is that of `servers("nist")`. Choose another with `Nist(mirrors = ...)`, or for good
with the preference `nist`. The answers do not change often, so they are [cached](cache.md).

NIST asks that those who use the data cite the database and its version, and the sources of
the data that they use, which the codes of the `transition` and `reference` columns point to. The pages of the
[database](https://physics.nist.gov/asd) say how.

## Not there yet

The other forms of the database: the lines by their strength, the selection by the energy of
the levels, the Grotrian diagrams and the plots of the spectra.

## Reference

```@docs
AstroQuery.Nist
AstroQuery.queryobject(::AstroQuery.Nist, ::String)
AstroQuery.levels(::AstroQuery.Nist, ::Any)
```
