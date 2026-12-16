# Queries of two catalogues of the spectral lines of molecules and atoms: the Cologne Database
# for Molecular Spectroscopy (CDMS) and the catalogue of the Jet Propulsion Laboratory (JPL).
# The client is written with the public names of AstroQuery only, so that it could be a
# package of its own.
#
# The two write a line in nearly the same way, in columns of fixed width, and give each
# species a tag. CDMS has a search form, which answers with a page that points at a table of
# the lines of the species and frequencies that were chosen. The search form of JPL does not
# answer, so its lines are read from the file of each species, which holds all of them, and
# chosen here. Both list their species in a table, which gives the tags their names.
module LinesClient

using ..AstroQuery: AstroQuery, AbstractService, InvalidQuery, Mirrors, RemoteServiceError,
    Request, ResolveError, Result, VOTable, catalogs, currenttimeout, perform, preferred,
    servers, trymirrors
using Unitful: Unitful, ustrip, @u_str
using URIs: URIs

export Cdms, JplSpec

addresses(name, kind) = Tuple(row.url for row in servers(name; kind))

const CDMSSEARCH = addresses("cdms", "web")
const CDMSDATA = addresses("cdms", "data")
const JPLDATA = addresses("jplspec", "data")

# The speed of light in units of 10⁴ m/s, which takes cm⁻¹ to MHz.
const MHZPERWAVENUMBER = 29979.2458

# Frequencies, in GHz, that every line lies between, and a strength that every line has.
const ALLFREQUENCIES = (0.0, 1.0e6)
const ANYINTENSITY = -500.0

# A search of all species can take a while.
const TIMEOUT = 300.0

# What the two catalogues share.
abstract type LineList <: AbstractService end

"""
    Cdms(; mirrors, data)

The [Cologne Database for Molecular Spectroscopy](https://cdms.astro.uni-koeln.de/) (CDMS),
with the lines of more than a thousand species of molecules and atoms.
[`catalogs`](@ref AstroQuery.catalogs(::AstroQuery.Cdms)) lists the species and `query` their
lines:

```julia
using AstroQuery, Unitful

cdms = Cdms()
catalogs(cdms; words = "CH3OH")
query(cdms, "CO"; frequency = (100u"GHz", 400u"GHz"))
query(cdms; frequency = (115.2u"GHz", 115.3u"GHz"))      # of all species
```

The `mirrors` are the addresses of the search, by default the ones that `servers("cdms")`
lists, and `data` those of the table of species. Set the preferences `cdms` and `cdmsdata` of
AstroQuery to use others. CDMS asks that those who publish what they got from it cite it.
"""
struct Cdms <: LineList
    mirrors::Mirrors
    data::Mirrors
end

Cdms(; mirrors = preferred("cdms", CDMSSEARCH), data = preferred("cdmsdata", CDMSDATA)) =
    Cdms(Mirrors(mirrors), Mirrors(data))

"""
    JplSpec(; mirrors)

The [molecular spectroscopy catalogue of JPL](https://spec.jpl.nasa.gov/), with the lines of
some 400 species of molecules and atoms.
[`catalogs`](@ref AstroQuery.catalogs(::AstroQuery.Cdms)) lists the species and `query`
the lines of one or more of them:

```julia
using AstroQuery, Unitful

jpl = JplSpec()
catalogs(jpl; words = "CO")
query(jpl, "CO"; frequency = (100u"GHz", 400u"GHz"))
query(jpl, 28001)                                          # by its tag: all of its lines
```

A query downloads the file with all lines of each species that it asks for, and keeps it in
the cache.

The `mirrors` are the addresses of the catalogue, by default the ones that
`servers("jplspec")` lists: that of JPL, and a copy that the Internet Archive made of it,
which is older. Set the preference `jplspec` of AstroQuery to use others. JPL asks that those
who publish what they got from it cite the catalogue.
"""
struct JplSpec <: LineList
    mirrors::Mirrors
end

JplSpec(; mirrors = preferred("jplspec", JPLDATA)) = JplSpec(Mirrors(mirrors))

Base.show(io::IO, ::Cdms) = print(io, "Cdms()")
Base.show(io::IO, ::JplSpec) = print(io, "JplSpec()")

title(::Cdms) = "CDMS"
title(::JplSpec) = "JPL"

unreadable(url, status = 200) = throw(RemoteServiceError(string(url), status,
    "the catalogue answered with something that cannot be read"))

address(base, file) = rstrip(base, '/') * "/" * file

# The text of an answer, in which each byte is one character.
text(body) = isascii(body) ? String(copy(body)) : String(Char.(body))

# A file of a catalogue, read by `read`, which gives nothing for what it cannot read. It does
# not change from one query to the next, so it is cached.
function fetched(read, mirrors::Mirrors, file, folder)
    return trymirrors(mirrors) do mirror
        request = Request("GET", address(mirror, file); cache = folder,
                          timeout = max(currenttimeout(), 120))
        response = perform(request; cacheif = r -> read(text(r.body)) !== nothing)
        found = response.status == 200 ? read(text(response.body)) : nothing
        found === nothing ? unreadable(request.url, response.status) : found
    end
end

# Species

# A species: its tag and name, the number of its lines, and the logarithms of its partition
# function at the temperatures of its catalogue.
struct Species
    tag::Int
    name::String
    lines::Int
    partition::Vector{Union{Float64,Missing}}
end

# The temperatures of the partition functions, as the names of their columns.
temperatures(::Cdms) = ("lgq1000", "lgq500", "lgq300", "lgq225", "lgq150", "lgq75",
                        "lgq37", "lgq18", "lgq9", "lgq5", "lgq2")
temperatures(::JplSpec) = ("lgq300", "lgq225", "lgq150", "lgq75", "lgq37", "lgq18", "lgq9")

# The species that a table lists, or nothing if it lists none. A line that starts as one of a
# species does and cannot be read makes the whole table unreadable.
function listed(body, row, numbered, n)
    found = Species[]
    for line in eachline(IOBuffer(body))
        occursin(numbered, line) || continue
        m = match(row, line)
        m === nothing && return nothing
        # Values can run into each other, as in "2.1448-0.0891".
        cells = [c.match for c in eachmatch(r"-?\d+\.\d+|---", m[4])]
        length(cells) == n || return nothing
        partition = Union{Float64,Missing}[something(tryparse(Float64, c), missing) for c in cells]
        push!(found, Species(parse(Int, m[1]), String(strip(m[2])), parse(Int, m[3]), partition))
    end
    return isempty(found) ? nothing : found
end

# The table of CDMS: tag, name, lines and eleven values, of which some are "---".
cdmsspecies(body) = listed(body, r"^\s*(\d+)\s+(.*?)\s+(\d+)((?:\s+(?:-?\d+\.\d+|---))+)\s*$",
                           r"^\s*\d{3,6}\s", 11)

# The table of JPL: tag, name, lines, seven values and a version.
jplspecies(body) = listed(body,
    r"^\s*(\d+)\s(.{13})\s*(\d+)((?:\s*-?\d+\.\d{4}){7})\s*\d+\*?\s*$", r"^\s*\d{3,6}\s", 7)

species(cdms::Cdms) =
    fetched(cdmsspecies, cdms.data, "entries/partition_function.html", "cdms")
species(jpl::JplSpec) = fetched(jplspecies, jpl.mirrors, "catdir.cat", "jplspec")

# The words of a query, in lower case.
words(::Nothing) = String[]
words(given::AbstractString) = String.(split(lowercase(given)))
words(given::AbstractVector{<:AbstractString}) = String[lowercase(strip(w)) for w in given]
words(given) = throw(InvalidQuery("words are a text or a list of words, not $(repr(given))"))

# A name without the vibrational states that may follow it: "CO, v=0", "HCO+ v=0,1,2" and
# "H2O v2,2v2,v" are CO, HCO+ and H2O.
plain(name) = replace(name, r"(, | v\d*t?\s*=| v\d).*$" => "")

# The species that a tag or a name stands for. A name stands for the species that have it,
# with or without their vibrational states.
chosen(known, tag::Integer) = filter(s -> s.tag == tag, known)
chosen(known, name::AbstractString) =
    filter(s -> s.name == strip(name) || plain(s.name) == strip(name), known)
chosen(known, given) =
    throw(InvalidQuery("a molecule is a name or a tag, not $(repr(given))"))

function selected(service, known, molecule)
    found = chosen(known, molecule)
    isempty(found) && throw(ResolveError(
        "$(title(service)) knows no molecule $(repr(molecule)); search the names with " *
        "catalogs($(nameof(typeof(service)))(); words = ...)"))
    return found
end

selected(service, known, molecules::AbstractVector) = isempty(molecules) ?
    throw(InvalidQuery("name at least one molecule")) :
    unique(s -> s.tag, reduce(vcat, [selected(service, known, m) for m in molecules]))

# Lines

# Where each value of a line stands. The two differ in the width of the errors and strengths.
columns(::Cdms) = (frequency = 1:13, uncertainty = 14:24, intensity = 25:35, dof = 36:37,
                   lowerenergy = 38:47, degeneracy = 48:50, tag = 51:57, qnfmt = 58:61,
                   upper = 62:73, lower = 74:85)
columns(::JplSpec) = (frequency = 1:13, uncertainty = 14:21, intensity = 22:29, dof = 30:31,
                      lowerenergy = 32:41, degeneracy = 42:44, tag = 45:51, qnfmt = 52:55,
                      upper = 56:67, lower = 68:79)

struct Line
    frequency::Float64
    uncertainty::Float64
    intensity::Float64
    dof::Int
    lowerenergy::Float64
    degeneracy::Int
    tag::Int
    measured::Bool
    qnfmt::Int
    upper::String
    lower::String
end

# A whole number that may be too wide for its column: a first letter then stands for the
# digits before the last two, A for 10, B for 11 and so on.
function large(cell)
    (isempty(cell) || !isuppercase(first(cell))) && return tryparse(Int, cell)
    rest = tryparse(Int, SubString(cell, 2))
    return rest === nothing ? nothing : (first(cell) - 'A' + 10) * 100 + rest
end

# The frequency and its error in MHz. CDMS gives both in cm⁻¹ where the error is negative.
inmegahertz(::Cdms, frequency, error) = signbit(error) ?
    (frequency * MHZPERWAVENUMBER, -error * MHZPERWAVENUMBER) : (frequency, error)
inmegahertz(::JplSpec, frequency, error) = (frequency, error)

# The line that a row of a table holds, or nothing if it is not one.
function parsed(service, row)
    at = columns(service)
    isascii(row) && ncodeunits(row) >= first(at.qnfmt) || return nothing
    cell(range) = first(range) > ncodeunits(row) ? "" :
                  String(strip(SubString(row, first(range), min(last(range), ncodeunits(row)))))
    given = tryparse(Float64, cell(at.frequency))
    error = tryparse(Float64, cell(at.uncertainty))
    intensity = tryparse(Float64, cell(at.intensity))
    energy = tryparse(Float64, cell(at.lowerenergy))
    dof = tryparse(Int, cell(at.dof))
    degeneracy = large(cell(at.degeneracy))
    tag = tryparse(Int, cell(at.tag))
    qnfmt = tryparse(Int, cell(at.qnfmt))
    any(isnothing, (given, error, intensity, energy, dof, degeneracy, tag, qnfmt)) &&
        return nothing
    frequency, uncertainty = inmegahertz(service, given, error)
    # A negative tag says that the frequency was measured.
    return Line(frequency, uncertainty, intensity, dof, energy, degeneracy, abs(tag), tag < 0,
                qnfmt, cell(at.upper), cell(at.lower))
end

# The lines of the rows of a table, or nothing if one of them cannot be read.
function parsedlines(service, body)
    found = Line[]
    for row in eachline(IOBuffer(body))
        isempty(strip(row)) && continue
        line = parsed(service, row)
        line === nothing && return nothing
        push!(found, line)
    end
    return found
end

# The frequencies of a query, in GHz.
gigahertz(f::Unitful.Frequency) = Float64(ustrip(u"GHz", f))
gigahertz(value) =
    throw(InvalidQuery("a frequency needs a unit of frequency, such as u\"GHz\", not $value"))

limits(::Nothing) = nothing
function limits(range::Union{Tuple{Any,Any},AbstractVector})
    length(range) == 2 || throw(InvalidQuery("a range has two ends, not $(length(range))"))
    low, high = gigahertz(first(range)), gigahertz(last(range))
    0 <= low <= high < Inf ||
        throw(InvalidQuery("a range goes from the lower to the higher frequency"))
    return (low, high)
end
limits(range) = throw(InvalidQuery("a range has two ends, such as (100u\"GHz\", 200u\"GHz\")"))

strength(::Nothing) = ANYINTENSITY
strength(value::Real) = isfinite(value) ? Float64(value) :
    throw(InvalidQuery("an intensity is a number, not $value"))
strength(value) = throw(InvalidQuery(
    "minintensity is the logarithm of an intensity in nm² MHz, not $(repr(value))"))

# The lines that CDMS finds, of the species `found`, or of all if it is nothing.
function search(cdms::Cdms, found, range, weakest)
    low, high = range
    choice = found === nothing ? ["Moleculesgrp" => "all species"] :
             ["Molecules" => lpad(s.tag, 6, '0') for s in found]
    form = ["MinNu" => string(low), "MaxNu" => string(high), "UnitNu" => "GHz",
            "StrLim" => string(weakest), "temp" => "300", "logscale" => "yes",
            "mol_sort_query" => "tag", "sort" => "frequency", "output" => "text",
            "but_action" => "Submit", choice...]
    timeout = max(currenttimeout(), TIMEOUT)
    return trymirrors(cdms.mirrors) do mirror
        request = Request("POST", mirror; form, timeout, repeatable = true)
        answer = text(perform(request).body)
        link = match(r"href=\"([^\"]*cdmstab\d+\.html)\"", answer)
        link === nothing && unreadable(request.url)
        # The table is on the server that was asked, under a name that does not last.
        table = string(URIs.resolvereference(URIs.URI(mirror), URIs.URI(link[1])))
        page = text(perform(Request("GET", table; timeout)).body)
        held = match(r"<pre>(.*?)</pre>"s, page)
        held === nothing && unreadable(table)
        occursin("No lines found", held[1]) && return Line[]
        lines = parsedlines(cdms, String(held[1]))
        lines === nothing ? unreadable(table) : lines
    end
end

# The lines of the species `found` in the files of JPL, in order of frequency.
function search(jpl::JplSpec, found, range, weakest)
    low, high = 1000 .* range
    lines = Line[]
    for s in found
        file = "c" * lpad(s.tag, 6, '0') * ".cat"
        read(body) = startswith(lstrip(body), '<') ? nothing : parsedlines(jpl, body)
        for line in fetched(read, jpl.mirrors, file, "jplspec")
            low <= line.frequency <= high && line.intensity >= weakest && push!(lines, line)
        end
    end
    return sort!(lines; by = line -> line.frequency)
end

# Tables

field(name, datatype, unit = "") = VOTable.Field(; name, datatype, unit,
    arraysize = datatype == "char" ? "*" : "")

table(name, columns) = Result(VOTable.Table(
    VOTable.Field[first(c) for c in columns], AbstractVector[last(c) for c in columns]; name))

function linetable(lines::Vector{Line}, names)
    of(name, T) = T[getfield(line, name) for line in lines]
    return table("lines", [
        field("molecule", "char") => String[get(names, line.tag, "") for line in lines],
        field("tag", "long") => of(:tag, Int64),
        field("frequency", "double", "MHz") => of(:frequency, Float64),
        field("uncertainty", "double", "MHz") => of(:uncertainty, Float64),
        field("intensity", "double") => of(:intensity, Float64),
        field("dof", "long") => of(:dof, Int64),
        field("lowerenergy", "double", "cm-1") => of(:lowerenergy, Float64),
        field("degeneracy", "long") => of(:degeneracy, Int64),
        field("measured", "boolean") => of(:measured, Bool),
        field("qnfmt", "long") => of(:qnfmt, Int64),
        field("upper", "char") => of(:upper, String),
        field("lower", "char") => of(:lower, String)])
end

# Verbs

"""
    catalogs(cdms::Cdms; words) -> AstroQuery.Result
    catalogs(jpl::JplSpec; words) -> AstroQuery.Result

The species of the catalogue, or those whose name holds all the `words`, whatever their case.
A row has the `molecule`, its `tag`, the number of its `lines`, and the base 10 logarithm of
its partition function at several temperatures: `lgq300` at 300 K, and `lgq225`, `lgq150`,
`lgq75`, `lgq37` (37.5 K), `lgq18` (18.75 K) and `lgq9` (9.375 K). CDMS adds `lgq1000`,
`lgq500`, `lgq5` and `lgq2` (2.725 K), and some of its values are `missing`.
"""
AstroQuery.catalogs(cdms::Cdms; words = nothing) = speciestable(cdms, words)
AstroQuery.catalogs(jpl::JplSpec; words = nothing) = speciestable(jpl, words)

function speciestable(service, given)
    wanted = words(given)
    found = filter(s -> all(w -> occursin(w, lowercase(s.name)), wanted), species(service))
    columns = Pair{VOTable.Field,AbstractVector}[
        field("molecule", "char") => String[s.name for s in found],
        field("tag", "long") => Int64[s.tag for s in found],
        field("lines", "long") => Int64[s.lines for s in found]]
    for (i, name) in enumerate(temperatures(service))
        values = Union{Float64,Missing}[s.partition[i] for s in found]
        push!(columns, field(name, "double") =>
              (any(ismissing, values) ? values : convert(Vector{Float64}, values)))
    end
    return table("species", columns)
end

"""
    query(cdms::Cdms, molecule; frequency, minintensity) -> AstroQuery.Result
    query(cdms::Cdms; frequency, minintensity)
    query(jpl::JplSpec, molecule; frequency, minintensity)

The lines of a `molecule`, in order of frequency. It is a name, such as `"CO"` or
`"CH3OH, vt=0-2"`, or a tag, or a list of these. A name without its vibrational states stands
for all the species so named: in CDMS, `"CO"` is `CO, v=0` and `CO, v=1-3`. CDMS can be asked without a
molecule for the lines of all species between two frequencies.

- `frequency`: the lowest and the highest, each with a unit, such as
  `(100u"GHz", 200u"GHz")`. Without it, all lines of the molecule.
- `minintensity`: only the lines whose `intensity` is at least this.

A row has the `molecule` and its `tag`; the `frequency` and its `uncertainty`, in MHz;
`intensity`, the base 10 logarithm of the integrated intensity at 300 K in nm² MHz; `dof`,
the degrees of freedom of rotation; `lowerenergy`, the energy of the lower state in cm⁻¹; the
`degeneracy` of the upper state; whether the frequency was `measured`, and not only computed;
and the quantum numbers of the `upper` and `lower` states, as the catalogue writes them in
the format `qnfmt`.

```julia
found = query(Cdms(), "CO"; frequency = (100u"GHz", 400u"GHz"))
found.frequency                                          # in MHz
```
"""
AstroQuery.query(cdms::Cdms, molecule = nothing; frequency = nothing, minintensity = nothing) =
    lines(cdms, molecule, limits(frequency), strength(minintensity))

AstroQuery.query(jpl::JplSpec, molecule = nothing; frequency = nothing, minintensity = nothing) =
    lines(jpl, molecule, limits(frequency), strength(minintensity))

function lines(cdms::Cdms, molecule, range, weakest)
    molecule === nothing && range === nothing &&
        throw(InvalidQuery("name a molecule, or the frequencies to search in all of them"))
    known = species(cdms)
    found = molecule === nothing ? nothing : selected(cdms, known, molecule)
    return linetable(search(cdms, found, something(range, ALLFREQUENCIES), weakest),
                     Dict(s.tag => s.name for s in known))
end

function lines(jpl::JplSpec, molecule, range, weakest)
    molecule === nothing && throw(InvalidQuery(
        "JPL is read a species at a time: name a molecule, or ask Cdms() for all of them"))
    found = selected(jpl, species(jpl), molecule)
    return linetable(search(jpl, found, something(range, ALLFREQUENCIES), weakest),
                     Dict(s.tag => s.name for s in found))
end

end # module
