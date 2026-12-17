# Queries of the Atomic Spectra Database (ASD) of the National Institute of Standards and
# Technology (NIST): the spectral lines of atoms and ions, with their wavelengths and
# transition probabilities, and their energy levels. The client is written with the public
# names of AstroQuery only, so that it could be a package of its own.
#
# The database has no programming interface, only the forms of its web pages. They answer with
# a text of tab-separated columns if asked for one, and with a web page where they refuse the
# query, whatever the status. The columns are read by their names in the first line, as the
# names change with the unit and with the medium of the wavelengths.
module NistClient

using ..AstroQuery: AstroQuery, AbstractService, InvalidQuery, Mirrors, RemoteServiceError,
    Request, Result, VOTable, currenttimeout, levels, perform, preferred, servers, trymirrors
using Unitful: DimensionError, Quantity, ustrip, @u_str

export Nist

const MIRRORS = Tuple(row.url for row in servers("nist"; kind = "web"))

"""
    Nist(; mirrors)

The [Atomic Spectra Database](https://physics.nist.gov/asd) of NIST, which holds the
wavelengths, intensities and transition probabilities of the lines of atoms and ions, from
hydrogen to einsteinium, and their energy levels. `query` finds lines, and `levels` the levels
of a spectrum:

```julia
using AstroQuery, Unitful

nist = Nist()
query(nist, "Fe II"; wavelength = (500u"nm", 510u"nm"))
levels(nist, "H I")
```

A spectrum is named by its element and its stage of ionization in roman numerals, as the
database writes it: `"H I"` is neutral hydrogen, `"Fe II"` is singly ionized iron, and `"Fe+"`
is the same. A line query takes several, as `"Fe I; Fe II"` or `"Mg I-III"`, or a whole
element, `"Ne"`.

The `mirrors` are the addresses of the programs of the database, by default the one that
`servers("nist")` lists. Set the preference `nist` of AstroQuery to use another.
"""
struct Nist <: AbstractService
    mirrors::Mirrors
end

Nist(; mirrors = preferred("nist", MIRRORS)) = Nist(Mirrors(mirrors))

Base.show(io::IO, nist::Nist) = print(io, "Nist(", repr(first(nist.mirrors)), ")")

# Asking

# The message that a page of refusal holds.
function refusal(text)
    stripped = replace(text, r"<[^>]*>" => "\n")
    stripped = replace(stripped, "&nbsp;" => " ", "&amp;" => "&")
    found = match(r"Error Message:\s*([^\n]+)", stripped)
    return found === nothing ? "the database refused the query" : String(strip(found[1]))
end

# What a program answers to `parameters`: the lines of a table, or `nothing` if it has no rows
# to give. A page that says that, and no more, is an empty table; one that says anything else
# is a refusal.
function ask(nist::Nist, program, parameters, expect)
    return trymirrors(nist.mirrors) do mirror
        request = Request("GET", rstrip(mirror, '/') * "/" * program; query = parameters,
                          cache = "nist", timeout = max(currenttimeout(), 120), repeatable = true)
        response = perform(request; check = false, cacheif = r -> r.status == 200)
        response.status == 200 || throw(RemoteServiceError(string(request.url), response.status,
            "the database answered with an error"))
        body = response.body
        text = String(copy(body))
        isvalid(text) || (text = String(Char.(body)))
        if startswith(text, expect)
            return text
        end
        why = refusal(text)
        startswith(why, "No lines are available") && return nothing
        throw(InvalidQuery(why))
    end
end

# The words of a spectrum, checked: it goes into a query.
function spectrum(name)
    name isa AbstractString || throw(InvalidQuery(
        "a spectrum is a text such as \"Fe II\", not $(repr(name))"))
    clean = String(strip(name))
    parts = split(clean, r"\s*[;,]\s*")
    all(p -> occursin(r"^[A-Za-z]{1,2}(\s+[IVXivx]+(\s*-\s*[IVXivx]+)?|\++)?$", p), parts) ||
        throw(InvalidQuery("not a spectrum, such as \"Fe II\", \"Fe+\" or \"Mg I-III\": " *
                           repr(String(name))))
    return clean
end

# The edges of a range of wavelengths, in nm, as a pair of texts.
wavelengths(::Nothing) = ("", "")
function wavelengths(range::Union{Tuple,AbstractVector})
    message = "wavelength is a pair of lengths, the shorter first, such as (500u\"nm\", 510u\"nm\")"
    length(range) == 2 && all(x -> x isa Quantity, range) || throw(InvalidQuery(message))
    edges = try
        Float64[ustrip(u"nm", x) for x in range]
    catch err
        err isa DimensionError || rethrow()
        throw(InvalidQuery(message))
    end
    all(isfinite, edges) && all(>(0), edges) && edges[1] < edges[2] || throw(InvalidQuery(message))
    return Tuple(string(round(x; sigdigits = 12)) for x in edges)
end
wavelengths(other) = throw(InvalidQuery(
    "wavelength is a pair of lengths, such as (500u\"nm\", 510u\"nm\"), not $(repr(other))"))

# Tables

# The rows of a tab-separated text, as the fields of each, with the quotes of a field taken off.
function rows(text)
    found = Vector{Vector{String}}()
    for line in split(text, '\n')
        isempty(strip(line)) && continue
        fields = split(rstrip(line, ['\r', '\n']), '\t')
        # Each line ends with a tab.
        !isempty(fields) && isempty(last(fields)) && pop!(fields)
        push!(found, String[strip(f, '"') for f in fields])
    end
    return found
end

# A number, which the database writes in brackets or parentheses where it is not a measurement,
# or `missing`.
function number(text)
    clean = replace(strip(text), r"^[\[\(]|[\]\)]$" => "", r"^\+" => "")
    isempty(clean) && return missing
    value = tryparse(Float64, clean)
    return value === nothing ? missing : value
end

text(value) = String(strip(value))

field(name, datatype, unit = "") = VOTable.Field(; name, datatype, unit,
    arraysize = datatype == "char" ? "*" : "")

# A column that has `missing` only if it needs it.
present(values::AbstractVector) =
    any(ismissing, values) ? values : collect(nonmissingtype(eltype(values)), values)

function table(name, columns)
    values = AbstractVector[last(c) for c in columns]
    return Result(VOTable.Table(VOTable.Field[first(c) for c in columns], values; name))
end

# The roman numerals of the stage of ionization of a spectrum, from its number.
function roman(n::Integer)
    out = ""
    for (value, digits) in ((10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I"))
        while n >= value
            out *= digits
            n -= value
        end
    end
    return out
end

# Lines

const LINES = (
    ("observed", "obs_wl", "double"), ("ritz", "ritz_wl", "double"),
    ("intensity", "intens", "char"), ("aki", "Aki", "double"), ("accuracy", "Acc", "char"),
    ("lowerenergy", "Ei", "double"), ("upperenergy", "Ek", "double"),
    ("lowerconf", "conf_i", "char"), ("lowerterm", "term_i", "char"), ("lowerj", "J_i", "char"),
    ("upperconf", "conf_k", "char"), ("upperterm", "term_k", "char"), ("upperj", "J_k", "char"),
    ("type", "Type", "char"), ("transition", "tp_ref", "char"), ("reference", "line_ref", "char"))

# The column of a header that starts with `name`, followed by `(` or the end, or `nothing`.
function locate(header, name)
    return findfirst(h -> h == name || startswith(h, name * "(") || startswith(h, name * "_"),
                     header)
end

"""
    query(nist::Nist, spectra; wavelength, allowed, forbidden) -> AstroQuery.Result

The lines of one or several spectra, in order of wavelength. `wavelength` is a pair of lengths
that limits the lines, as `(500u"nm", 510u"nm")`; without it, all the lines are given, and an
element such as iron has many thousands. `allowed` and `forbidden`, both `true` by default,
leave out the lines of those kinds when `false`.

The columns are the `spectrum`; the wavelengths `observed` and `ritz` (nm), the second
worked out from the energy levels, which is all there is for a line that was not seen in the
lab; the `medium` of the wavelengths, `"air"` from 200 nm to 2000 nm and `"vac"` elsewhere,
as the database gives them; the relative `intensity`, as a text, as it carries codes that
say how the line looks; the transition probability `aki` (s⁻¹) and its `accuracy` class
(`"AAA"` is within 0.3 %, `"D"` within 50 %, `"E"` worse); the energies of the `lower` and `upper` levels
(cm⁻¹) with their configuration, term and J; the `type` (blank for an electric dipole,
`"M1"`, `"E2"`, ...) and the `transition` and `reference` of the data, as the codes of the
database's bibliography.

```julia
query(Nist(), "H I"; wavelength = (100u"nm", 130u"nm"))
```

A spectrum that has no lines in the range gives a table without rows. A spectrum that the
database does not know, or a range that is not one, throws an
[`InvalidQuery`](@ref AstroQuery.InvalidQuery) that says why.
"""
function AstroQuery.queryobject(nist::Nist, name::String; wavelength = nothing,
                                allowed = true, forbidden = true)
    spectra = spectrum(name)
    low, high = wavelengths(wavelength)
    allowed isa Bool && forbidden isa Bool || throw(InvalidQuery(
        "allowed and forbidden are true or false"))
    allowed || forbidden || throw(InvalidQuery("allowed and forbidden cannot both be false"))
    parameters = ["spectra" => spectra, "low_w" => low, "upp_w" => high, "unit" => "1",
                  "format" => "3", "line_out" => "0", "en_unit" => "0", "output" => "0",
                  "bibrefs" => "1", "show_obs_wl" => "1", "show_calc_wl" => "1",
                  "order_out" => "0", "show_av" => "2", "A_out" => "0", "intens_out" => "on",
                  "conf_out" => "on", "term_out" => "on", "enrg_out" => "on", "J_out" => "on",
                  "remove_js" => "on", "submit" => "Retrieve Data"]
    # A box that is not ticked is not sent.
    allowed && push!(parameters, "allowed_out" => "1")
    forbidden && push!(parameters, "forbid_out" => "1")
    answer = ask(nist, "lines1.pl", parameters, r"^(element\t|obs_wl|ritz_wl)")
    found = answer === nothing ? Vector{Vector{String}}() : rows(answer)
    header = isempty(found) ? String[] : popfirst!(found)
    return lines(header, found, spectra)
end

# The result of a lines query, from the columns of the answer by their names.
function lines(header, found, asked)
    for row in found
        append!(row, fill("", length(header) - length(row)))
    end
    index(name) = locate(header, name)
    cell(row, i) = i === nothing ? "" : row[i]
    wl = findfirst(h -> startswith(h, "obs_wl_"), header)
    medium = wl === nothing ? "" : header[wl][8:end-4]
    element, stage = index("element"), index("sp_num")
    names = String[element === nothing || stage === nothing ? asked :
                   string(cell(row, element), " ", roman(something(tryparse(Int, cell(row, stage)), 0)))
                   for row in found]
    columns = Pair[field("spectrum", "char") => names,
                   field("medium", "char") => fill(medium, length(found))]
    for (label, name, datatype) in LINES
        values = [cell(row, index(name)) for row in found]
        push!(columns, if datatype == "double"
            unit = label in ("observed", "ritz") ? "nm" : label == "aki" ? "s-1" : "cm-1"
            field(label, "double", unit) => present(Union{Missing,Float64}[number(v) for v in values])
        else
            field(label, "char") => String[text(v) for v in values]
        end)
    end
    return table("lines", columns)
end

# Levels

"""
    levels(nist::Nist, spectrum) -> AstroQuery.Result

The energy levels of one spectrum, with the columns `configuration`, `term`, `j` (as a text,
and `"---"` for a limit), `energy` (cm⁻¹), `uncertainty` (cm⁻¹), `flag`, `g` (the Landé factor),
`percentages` (the leading components of the level, as a text) and `reference`.

The `flag` has the marks that the database puts round an energy: `"[]"` for a level that was
worked out, `"()"` for one that was interpolated or extrapolated, and `"?"` for one that is
doubtful. A level that is the limit of a series has `"Limit"` for its `term`.

```julia
levels(Nist(), "H I")
```

The database gives the levels of one spectrum at a time.
"""
function AstroQuery.levels(nist::Nist, name)
    spectra = spectrum(name)
    occursin(r"[;,]", spectra) && throw(InvalidQuery(
        "the levels of one spectrum at a time, not $(repr(spectra))"))
    parameters = ["spectrum" => spectra, "units" => "0", "format" => "3", "output" => "0",
                  "multiplet_ordered" => "0", "conf_out" => "on", "term_out" => "on",
                  "level_out" => "on", "unc_out" => "1", "j_out" => "on", "lande_out" => "on",
                  "perc_out" => "on", "biblio" => "on", "submit" => "Retrieve Data"]
    answer = ask(nist, "energy1.pl", parameters, "Configuration\t")
    found = answer === nothing ? Vector{Vector{String}}() : rows(answer)
    header = isempty(found) ? String[] : popfirst!(found)
    index(name) = findfirst(h -> startswith(h, name), header)
    cell(row, i) = i === nothing || i > length(row) ? "" : row[i]
    column(name) = [cell(row, index(name)) for row in found]
    prefix, suffix = column("Prefix"), column("Suffix")
    return table("levels", [
        field("configuration", "char") => String[text(v) for v in column("Configuration")],
        field("term", "char") => String[text(v) for v in column("Term")],
        field("j", "char") => String[text(v) for v in column("J")],
        field("energy", "double", "cm-1") => present(Union{Missing,Float64}[number(v) for v in column("Level")]),
        field("uncertainty", "double", "cm-1") => present(Union{Missing,Float64}[number(v) for v in column("Uncertainty")]),
        field("flag", "char") => String[text(a * b) for (a, b) in zip(prefix, suffix)],
        field("g", "double") => present(Union{Missing,Float64}[number(v) for v in column("Lande")]),
        field("percentages", "char") => String[text(v) for v in column("Leading")],
        field("reference", "char") => String[text(v) for v in column("Reference")]])
end

end # module
