# Queries of the Leiden Atomic and Molecular Database (LAMDA): the energy levels, the radiative
# transitions and the rate coefficients of collisions of some sixty atoms, ions and molecules,
# as radiative transfer codes need them. The client is written with the public names of
# AstroQuery only, so that it could be a package of its own.
#
# LAMDA is a set of web pages and plain text data files, one file for each species and
# collision partner, in a format that is fixed by its place in the file, not by its labels. The
# pages that list the species, and the files of each, are read to find the names of the files.
module LamdaClient

using ..AstroQuery: AstroQuery, AbstractService, InvalidQuery, Mirrors, RemoteServiceError,
    Request, ResolveError, Result, VOTable, catalogs, collisions, currenttimeout, levels,
    perform, preferred, products, servers, trymirrors

export Lamda

const MIRRORS = Tuple(row.url for row in servers("lamda"; kind = "data"))

# The wavenumber, in cm⁻¹, of one GHz, and the temperature in K of one cm⁻¹.
const GHZ = 29.9792458
const KELVIN = 1.438776877

# The collision partners that the format has numbers for.
const PARTNERS = ("H2", "para-H2", "ortho-H2", "electrons", "H", "He", "H+")

"""
    Lamda(; mirrors)

The [Leiden Atomic and Molecular Database](https://home.strw.leidenuniv.nl/~moldata/) (LAMDA),
which gives what radiative transfer codes need to model the lines of an atom, an ion or a
molecule that is not in thermal equilibrium: its energy levels, the Einstein coefficients of
its transitions and the rate coefficients of its collisions with the likes of H₂ and electrons.
`catalogs` lists the species, `products` the data files of one, and `query`, `levels` and
`collisions` read a file:

```julia
using AstroQuery

lamda = Lamda()
catalogs(lamda)
products(lamda, "CO")
query(lamda, "co")
levels(lamda, "co")
collisions(lamda, "co"; partner = "para-H2")
```

A file is named by its name in the database without `.dat`, such as `"co"`, `"13co"` or
`"hcn@xpol"`, as `products` gives it. The files do not change often, so they are cached.

The `mirrors` are the addresses of the database, by default the one that `servers("lamda")`
lists. Set the preference `lamda` of AstroQuery to use another.
"""
struct Lamda <: AbstractService
    mirrors::Mirrors
end

Lamda(; mirrors = preferred("lamda", MIRRORS)) = Lamda(Mirrors(mirrors))

Base.show(io::IO, lamda::Lamda) = print(io, "Lamda(", repr(first(lamda.mirrors)), ")")

# Asking

unreadable(what) = throw(RemoteServiceError(what, 200,
    "the database answered with something that cannot be read"))

# The text of an answer, in which each byte is one character.
text(body) = isascii(body) ? String(copy(body)) : String(Char.(body))

# What a page or a file of the database holds, or `nothing` where it is not there. They do not
# change from one query to the next, so they are cached.
function retrieve(lamda::Lamda, path)
    return trymirrors(lamda.mirrors) do mirror
        request = Request("GET", rstrip(mirror, '/') * "/" * path; cache = "lamda",
                          timeout = max(currenttimeout(), 60), repeatable = true)
        response = perform(request; check = false, cacheif = r -> r.status == 200)
        response.status == 404 && return nothing
        response.status == 200 || throw(RemoteServiceError(string(request.url), response.status,
            "the database answered with an error"))
        return text(response.body)
    end
end

# The name of a data file, or of a species, checked: it goes into an address.
function checkname(what, name::AbstractString, pattern)
    clean = String(strip(name))
    occursin(pattern, clean) || throw(InvalidQuery("not the name of $what: $(repr(String(name)))"))
    return clean
end
checkname(what, name, pattern) = throw(InvalidQuery("not the name of $what: $(repr(name))"))

datafile(name) = replace(checkname("a data file, such as \"co\"", name,
                                   r"^[A-Za-z0-9][A-Za-z0-9_.+@-]*$"), r"\.dat$"i => "")
species(name) = checkname("a species, such as \"CO\"", name, r"^[A-Za-z0-9][A-Za-z0-9+]*$")

# The text of a piece of HTML.
function plain(html)
    stripped = replace(html, r"<[^>]*>" => "")
    stripped = replace(stripped, "&amp;" => "&", "&nbsp;" => " ", "&lt;" => "<", "&gt;" => ">")
    return String(strip(replace(stripped, r"\s+" => " ")))
end

# Species and files

# The species of the home page, with the group that each is listed in.
function listed(page)
    ends = findfirst(r"<b>\s*Useful links"i, page)
    over = ends === nothing ? length(page) + 1 : first(ends)
    headings = [(m.match, m.offset) for m in eachmatch(r"<b>[^<]*\b(?:atoms?|ions?|molecules?)\b[^<]*</b>"i, page)
                if m.offset < over]
    # The lists are between the headings, and the links after the last one are not species.
    found = NamedTuple[]
    for (k, (heading, start)) in enumerate(headings)
        stop = k < length(headings) ? headings[k+1][2] : over
        group = plain(heading)
        for m in eachmatch(r"<a\s+href=\"([A-Za-z0-9+]+)\.html\"[^>]*>(.*?)</a>"is, SubString(page, start, prevind(page, stop)))
            # A species that two lists have is given by the first.
            any(f -> f.species == m[1], found) ||
                push!(found, (; species = String(m[1]), name = plain(m[2]), group))
        end
    end
    return found
end

# The files that a page of a species links to, with what the page calls each.
function files(page)
    found = NamedTuple[]
    for m in eachmatch(r"<a\s+href=\"[^\"]*datafiles/([^\"/]+)\.dat\"[^>]*>(.*?)</a>"is, page)
        push!(found, (; file = String(m[1]), label = plain(m[2])))
    end
    return unique(found)
end

field(name, datatype, unit = "") = VOTable.Field(; name, datatype, unit,
    arraysize = datatype == "char" ? "*" : "")

function table(name, columns)
    values = AbstractVector[last(c) for c in columns]
    return Result(VOTable.Table(VOTable.Field[first(c) for c in columns], values; name))
end

"""
    catalogs(lamda::Lamda) -> AstroQuery.Result

The species of the database, one to a row: the `species` (the name of its page, which
[`products`](@ref AstroQuery.products(::AstroQuery.Lamda, ::Any)) takes), its `name`, such as
`"O2+"` or `"H2O"`, and the `group` that it is listed in.
"""
function AstroQuery.catalogs(lamda::Lamda)
    page = retrieve(lamda, "")
    found = page === nothing ? NamedTuple[] : listed(page)
    isempty(found) && unreadable("the home page")
    return table("species", [field("species", "char") => String[s.species for s in found],
                             field("name", "char") => String[s.name for s in found],
                             field("group", "char") => String[s.group for s in found]])
end

"""
    products(lamda::Lamda, species) -> AstroQuery.Result

The data files of a species, one to a row: the `species`, the `file` (what the other verbs
take), the `label` that the page gives it, which names the isotopologue and the collision
partner, such as `"13C16O-H2"`, and its `url`. A species can have several files, for an
isotopologue, a collision partner, or a further set of rates.

```julia
products(Lamda(), "HCN")
```
"""
function AstroQuery.products(lamda::Lamda, name)
    id = species(name)
    page = retrieve(lamda, id * ".html")
    page === nothing && throw(ResolveError("the database has no species $(repr(id)); " *
                                           "catalogs lists them"))
    found = files(page)
    base = rstrip(first(lamda.mirrors), '/')
    return table("files", [
        field("species", "char") => fill(id, length(found)),
        field("file", "char") => String[f.file for f in found],
        field("label", "char") => String[f.label for f in found],
        field("url", "char") => String[base * "/datafiles/" * f.file * ".dat" for f in found]])
end

# Data files

# A data file: the name and the mass of the molecule, its levels as `(number, energy, weight,
# quantum numbers)`, its transitions as `(number, up, low, A, frequency, energy)`, where the last
# two are `missing` if the file does not give them, and its collision partners, each with the
# number that tells what it is, the note, the temperatures and the rates `(up, low, rates)`.
struct Datafile{L,T,P}
    name::String
    mass::Float64
    levels::Vector{L}
    transitions::Vector{T}
    partners::Vector{P}
end

# What a line of numbers holds, where Fortran may write the exponent with a `D`.
function number(token)
    value = tryparse(Float64, replace(token, r"[dD]" => "e"))
    value === nothing && throw(ArgumentError("not a number: $(repr(token))"))
    return value
end

function whole(token)
    value = tryparse(Int, token)
    value === nothing && throw(ArgumentError("not a whole number: $(repr(token))"))
    return value
end

# The lines of a file that are not blank or comments, which hold what a program reads. The
# format fixes what a line is by its place, not by the comment before it.
struct Lines
    lines::Vector{String}
    at::Base.RefValue{Int}
end

function Lines(text::AbstractString)
    kept = String[]
    for line in split(text, '\n')
        clean = strip(line)
        (isempty(clean) || startswith(clean, '!')) && continue
        push!(kept, String(clean))
    end
    return Lines(kept, Ref(1))
end

function next!(lines::Lines)
    lines.at[] <= length(lines.lines) || throw(ArgumentError("the file ends too soon"))
    line = lines.lines[lines.at[]]
    lines.at[] += 1
    return line
end

# The first number of the next line, such as a count.
count!(lines::Lines) = whole(first(split(next!(lines))))

# `n` numbers, taken from as many lines as they run over.
function numbers!(lines::Lines, n)
    tokens = String[]
    while length(tokens) < n
        append!(tokens, split(next!(lines)))
    end
    length(tokens) == n || throw(ArgumentError("a line holds more numbers than its header says"))
    return tokens
end

# The number of a collision partner and the reference that its line gives.
function partner!(lines::Lines)
    line = next!(lines)
    m = match(r"^(\d+)\s*(.*)$", line)
    m === nothing && throw(ArgumentError("not a collision partner: $(repr(line))"))
    # The note names the partner, and the reference follows a mark, if there is one.
    note = String(strip(m[2]))
    marked = findfirst('!', note)
    return whole(m[1]), marked === nothing ? note : String(strip(note[marked+1:end]))
end

function readfile(text::AbstractString)
    lines = Lines(text)
    name = String(strip(next!(lines)))
    mass = number(first(split(next!(lines))))
    levels = map(1:count!(lines)) do _
        parts = split(next!(lines))
        length(parts) >= 3 || throw(ArgumentError("a level has fewer than three numbers"))
        (; level = whole(parts[1]), energy = number(parts[2]), weight = number(parts[3]),
         numbers = String(strip(join(parts[4:end], ' '), ['\'', '"'])))
    end
    transitions = map(1:count!(lines)) do _
        parts = split(next!(lines))
        length(parts) >= 4 || throw(ArgumentError("a transition has fewer than four numbers"))
        optional(k) = length(parts) >= k ? number(parts[k]) : missing
        (; transition = whole(parts[1]), up = whole(parts[2]), low = whole(parts[3]),
         einsteina = number(parts[4]), frequency = optional(5), eup = optional(6))
    end
    partners = map(1:count!(lines)) do _
        id, reference = partner!(lines)
        nrows = count!(lines)
        ntemps = count!(lines)
        temperatures = number.(numbers!(lines, ntemps))
        rates = map(1:nrows) do _
            tokens = numbers!(lines, 3 + ntemps)
            (; up = whole(tokens[2]), low = whole(tokens[3]), values = number.(tokens[4:end]))
        end
        (; id, reference, temperatures, rates)
    end
    return Datafile(name, mass, levels, transitions, partners)
end

# A file of a species, read. A name that no file has is a `ResolveError`.
function datafile(lamda::Lamda, name)
    id = datafile(name)
    page = retrieve(lamda, "datafiles/" * id * ".dat")
    page === nothing && throw(ResolveError("the database has no data file $(repr(id)); " *
                                           "products lists the files of a species"))
    try
        return readfile(page)
    catch err
        err isa ArgumentError || rethrow()
        throw(RemoteServiceError("datafiles/$id.dat", 200,
            "the data file cannot be read: $(err.msg)"))
    end
end

# The level numbers of a file, to the quantum numbers that it gives them.
function numbersof(file::Datafile)
    return Dict(l.level => l.numbers for l in file.levels)
end

"""
    query(lamda::Lamda, file) -> AstroQuery.Result

The radiative transitions of a data file, one to a row: the `transition` number, the numbers
of the `up` and `low` levels, the `einsteina` coefficient of spontaneous decay (s⁻¹), the
`frequency` (GHz) and the `eup`, the energy of the upper level (K), and the quantum numbers of
the `upper` and `lower` levels, as the file writes them. A file that does not give a frequency
or an energy has them worked out from its levels.

```julia
query(Lamda(), "hcn")
```

A file that the database does not have throws a [`ResolveError`](@ref AstroQuery.ResolveError).
"""
function AstroQuery.queryobject(lamda::Lamda, name::String)
    file = datafile(lamda, name)
    energy = Dict(l.level => l.energy for l in file.levels)
    quantum = numbersof(file)
    lacking(t) = !haskey(energy, t.up) || !haskey(energy, t.low)
    any(lacking, file.transitions) && throw(RemoteServiceError("datafiles/$name.dat", 200,
        "a transition of the data file names a level that it does not have"))
    frequency(t) = ismissing(t.frequency) ? (energy[t.up] - energy[t.low]) / GHZ : t.frequency
    eup(t) = ismissing(t.eup) ? energy[t.up] * KELVIN : t.eup
    rows = file.transitions
    return table("transitions", [
        field("transition", "long") => Int64[t.transition for t in rows],
        field("up", "long") => Int64[t.up for t in rows],
        field("low", "long") => Int64[t.low for t in rows],
        field("einsteina", "double", "s-1") => Float64[t.einsteina for t in rows],
        field("frequency", "double", "GHz") => Float64[frequency(t) for t in rows],
        field("eup", "double", "K") => Float64[eup(t) for t in rows],
        field("upper", "char") => String[quantum[t.up] for t in rows],
        field("lower", "char") => String[quantum[t.low] for t in rows]])
end

"""
    levels(lamda::Lamda, file) -> AstroQuery.Result

The energy levels of a data file, in order of energy: the `level` number, the `energy`
(cm⁻¹), the statistical `weight` and the quantum `numbers` as the file writes them, which can
be empty.
"""
function AstroQuery.levels(lamda::Lamda, name)
    rows = datafile(lamda, name).levels
    return table("levels", [
        field("level", "long") => Int64[l.level for l in rows],
        field("energy", "double", "cm-1") => Float64[l.energy for l in rows],
        field("weight", "double") => Float64[l.weight for l in rows],
        field("numbers", "char") => String[l.numbers for l in rows]])
end

# The number of a collision partner, from a number or a name, or `nothing` for any.
partnerid(::Nothing) = nothing
# A file may number a partner beyond those that the format names.
function partnerid(id::Integer)
    id >= 1 || throw(InvalidQuery(
        "not a collision partner: $id; they are numbered from 1, " *
        join(("$k for $p" for (k, p) in enumerate(PARTNERS)), ", ")))
    return Int(id)
end
function partnerid(name::Union{AbstractString,Symbol})
    wanted = lowercase(replace(String(name), r"[\s_]" => ""))
    aliases = Dict("h2" => 1, "parah2" => 2, "p-h2" => 2, "ph2" => 2, "orthoh2" => 3,
                   "ortho-h2" => 3, "o-h2" => 3, "oh2" => 3, "para-h2" => 2, "e" => 4, "e-" => 4,
                   "electron" => 4, "electrons" => 4, "h" => 5, "he" => 6, "h+" => 7)
    haskey(aliases, wanted) || throw(InvalidQuery("not a collision partner: $(repr(String(name))); " *
        "they are " * join(PARTNERS, ", ")))
    return aliases[wanted]
end
partnerid(other) = throw(InvalidQuery("a collision partner is a number or a name, not $(repr(other))"))

partnername(id) = 1 <= id <= length(PARTNERS) ? PARTNERS[id] : "partner $id"

"""
    collisions(lamda::Lamda, file; partner) -> AstroQuery.Result

The rate coefficients of collisions of a data file, one to a row, for each transition and
temperature: the `partner` number and `name` (`"H2"`, `"para-H2"`, `"ortho-H2"`, `"electrons"`,
`"H"`, `"He"` or `"H+"`), the `reference` that the file gives for it, the numbers of the `up` and
`low` levels, the `temperature` (K) and the `rate` of de-excitation (cm³ s⁻¹).

```julia
collisions(Lamda(), "hcl"; partner = "para-H2")
```

`partner` is a number or a name, and limits the result to that partner; by default there are
all of them, which can be many rows. A file that does not list the partner throws a
[`ResolveError`](@ref AstroQuery.ResolveError).
"""
function AstroQuery.collisions(lamda::Lamda, name; partner = nothing)
    wanted = partnerid(partner)
    file = datafile(lamda, name)
    kept = [p for p in file.partners if wanted === nothing || p.id == wanted]
    wanted === nothing || !isempty(kept) || throw(ResolveError(
        "the data file has no rates for $(partnername(wanted))"))
    ids, names, references = Int64[], String[], String[]
    up, low = Int64[], Int64[]
    temperature, rate = Float64[], Float64[]
    for p in kept, r in p.rates, (t, k) in zip(p.temperatures, r.values)
        push!(ids, p.id); push!(names, partnername(p.id)); push!(references, p.reference)
        push!(up, r.up); push!(low, r.low); push!(temperature, t); push!(rate, k)
    end
    return table("collisions", [
        field("partner", "long") => ids,
        field("name", "char") => names,
        field("reference", "char") => references,
        field("up", "long") => up,
        field("low", "long") => low,
        field("temperature", "double", "K") => temperature,
        field("rate", "double", "cm3 s-1") => rate])
end

end # module
