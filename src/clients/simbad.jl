# Queries of SIMBAD, the database of astronomical objects of CDS. The client is written with
# the public names of AstroQuery only, so that it could be a package of its own.
module SimbadClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors, VO,
    preferred, query, servers, trymirrors

export Simbad

const MIRRORS = Tuple(row.url for row in servers("simbad"; kind = "tap"))

# The columns that every answer has, those of astroquery.
const COLUMNS = ("main_id", "ra", "dec", "coo_err_maj", "coo_err_min", "coo_err_angle",
                 "coo_wavelength", "coo_bibcode")

"""
    Simbad(; mirrors)

The SIMBAD database, to be asked about objects with `query`:

```julia
using AstroQuery, Unitful

simbad = Simbad()
query(simbad, "M 31")                       # one object
query(simbad, "M 31"; radius = 0.1u"°")     # those around it
```

The `mirrors` are the addresses of the TAP service of SIMBAD, by default those that
`servers("simbad")` lists: at CDS, at the CfA and at IDIA. Set the preference `simbad` of
AstroQuery to use others. If one fails, the next is asked, and the one that answered is
asked first from then on.
"""
struct Simbad <: AbstractService
    mirrors::Mirrors
end

Simbad(; mirrors = preferred("simbad", MIRRORS)) = Simbad(Mirrors(mirrors))

Base.show(io::IO, simbad::Simbad) = print(io, "Simbad(", repr(first(simbad.mirrors)), ")")

# Run a query at the first mirror that answers.
function ask(simbad::Simbad, adql; maxrec)
    return trymirrors(simbad.mirrors) do mirror
        query(VO.TAPService(mirror; name = "simbad"), adql; maxrec)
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
