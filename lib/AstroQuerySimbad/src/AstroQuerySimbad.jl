"""
Queries of [SIMBAD](https://simbad.cds.unistra.fr/simbad/), the database of astronomical
objects of CDS. It is written with the public names of AstroQuery only.
"""
module AstroQuerySimbad

using AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, QueryTimeout,
    RemoteServiceError, TableParseError, VO, query, trymirrors
using Preferences: load_preference

export Simbad

const MIRRORS = ("https://simbad.cds.unistra.fr/simbad/sim-tap",
                 "https://simbad.cfa.harvard.edu/simbad/sim-tap")

# The columns that every answer has, those of astroquery.
const COLUMNS = ("main_id", "ra", "dec", "coo_err_maj", "coo_err_min", "coo_err_angle",
                 "coo_wavelength", "coo_bibcode")

function defaultmirrors()
    mirrors = load_preference(@__MODULE__, "mirrors", MIRRORS)
    return mirrors isa AbstractString ? [String(mirrors)] : String[m for m in mirrors]
end

"""
    Simbad(; mirrors)

The SIMBAD database, to be asked about objects with `query`:

```julia
using AstroQuery, AstroQuerySimbad, Unitful

simbad = Simbad()
query(simbad, "M 31")                       # one object
query(simbad, "M 31"; radius = 0.1u"°")     # those around it
```

The `mirrors` are the addresses of the TAP service of SIMBAD, at CDS and at the CfA by
default. Set the preference `mirrors` of AstroQuerySimbad to use others. If one fails, the
next is asked, and the one that answered is asked first from then on.
"""
struct Simbad <: AbstractService
    mirrors::Vector{String}
    answered::Base.RefValue{Int}
end

function Simbad(; mirrors = defaultmirrors())
    list = mirrors isa AbstractString ? [String(mirrors)] : String[m for m in mirrors]
    isempty(list) && throw(ArgumentError("SIMBAD needs a mirror"))
    return Simbad(list, Ref(1))
end

Base.show(io::IO, simbad::Simbad) =
    print(io, "Simbad(", repr(simbad.mirrors[simbad.answered[]]), ")")

# A query that SIMBAD rejects is wrong at every mirror; anything else may not be.
failed(err) = err isa Union{QueryTimeout,RemoteServiceError,TableParseError}

# Run a query at the first mirror that answers.
function ask(simbad::Simbad, adql; maxrec)
    mirrors = circshift(simbad.mirrors, 1 - simbad.answered[])
    return trymirrors(mirrors; failed) do mirror
        result = query(VO.TAPService(mirror; name = "simbad"), adql; maxrec)
        simbad.answered[] = findfirst(==(mirror), simbad.mirrors)
        result
    end
end

names(column::Union{AbstractString,Symbol}) = (String(column),)
names(columns) = map(String, columns)

# The columns of `basic` to select: those of every answer, and then the ones asked for.
function selection(columns)
    chosen = unique!(String[COLUMNS..., map(lowercase, collect(names(columns)))...])
    return join(("basic." * VO.identifier(c) for c in chosen), ", ")
end

"""
    query(simbad::Simbad, name; columns, maxrec) -> AstroQuery.Result

The object called `name`, by any of the identifiers that SIMBAD knows it by. An object that
SIMBAD does not know gives a result without rows.

The result has the columns `main_id`, `ra` and `dec`, in degrees of ICRS, the errors of the
position `coo_err_maj`, `coo_err_min` and `coo_err_angle`, and its `coo_wavelength` and
`coo_bibcode`. Name further columns of the SIMBAD table `basic` in `columns`, such as
`"otype"`, `"sp_type"` or `"plx_value"`; `listcolumns` of its TAP service lists them.
"""
function AstroQuery.queryobject(simbad::Simbad, name::String; columns = (), maxrec = nothing)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    adql = "SELECT $(selection(columns)) FROM basic " *
           "JOIN ident ON basic.oid = ident.oidref WHERE ident.id = $(VO.literal(object))"
    return ask(simbad, adql; maxrec)
end

"""
    query(simbad::Simbad, target; radius, columns, maxrec) -> AstroQuery.Result
    query(simbad::Simbad, target; width, height, columns, maxrec)

The objects in a circle or a rectangle around `target`, which is an object name or
coordinates. The columns are those of a query by name.

SIMBAD returns no more than `maxrec` rows, 50 000 by default. A result that it cut short is
returned with a warning, and `istruncated` is then `true`.
"""
function AstroQuery.queryregion(simbad::Simbad, region::Union{Cone,Box}; columns = (),
                                maxrec = nothing)
    where = VO.within(region; ra = "basic.ra", dec = "basic.dec")
    return ask(simbad, "SELECT $(selection(columns)) FROM basic WHERE $where"; maxrec)
end

end
