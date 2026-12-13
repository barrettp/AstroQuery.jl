"""
A client of a service that does not exist, to copy for one that does.
"""
module AstroQueryExample

using AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, VO, query

export Example

"""
    Example(; url)

The service at `url`, whose table `objects` has the columns `name`, `ra` and `dec`.
"""
struct Example <: AbstractService
    tap::VO.TAPService
end

Example(; url = "https://example.org/tap") = Example(VO.TAPService(url; name = "example"))

# What `query(service, name)` calls.
function AstroQuery.queryobject(service::Example, name::String; maxrec = nothing)
    isempty(strip(name)) && throw(InvalidQuery("the name of an object cannot be empty"))
    # Put every value into a query with `VO.literal`, never by pasting it in.
    adql = "SELECT name, ra, dec FROM objects WHERE name = $(VO.literal(name))"
    return query(service.tap, adql; maxrec)
end

# What `query(service, target; radius)` and `query(service, target; width, height)` call.
# The core has read the target and the sizes: the region is in degrees of ICRS.
function AstroQuery.queryregion(service::Example, region::Union{Cone,Box}; maxrec = nothing)
    adql = "SELECT name, ra, dec FROM objects WHERE $(VO.within(service.tap, region))"
    return query(service.tap, adql; maxrec)
end

end
