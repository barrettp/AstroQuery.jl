# The verbs that the service clients share.

"""
    AstroQuery.AbstractService

The supertype of service clients. A client adds methods to
[`AstroQuery.queryobject`](@ref) and [`AstroQuery.queryregion`](@ref), and
[`query`](@ref) then works for it.
"""
abstract type AbstractService end

"""
    query(service, name; kw...)
    query(service, target; radius, kw...)
    query(service, target; width, height, kw...)

Ask a service about an object, or about a part of the sky.

The `target` is an object name or coordinates; a string is always a name, see
[`parsecoords`](@ref). A `radius`, or a `width` and a `height`, needs a unit of angle, as in
`radius = 5u"arcminute"`. Other keywords are those of the service.
"""
function query(service::AbstractService, target; radius = nothing, width = nothing,
               height = nothing, kw...)
    if radius === nothing && width === nothing && height === nothing
        target isa AbstractString ||
            throw(InvalidQuery("coordinates need a radius, or a width and a height"))
        return queryobject(service, String(target); kw...)
    end
    return queryregion(service, region(target; radius, width, height); kw...)
end

"""
    AstroQuery.queryobject(service, name::String; kw...)

What [`query`](@ref) calls for an object. A service client defines it.
"""
function queryobject end

"""
    AstroQuery.queryregion(service, region; kw...)

What [`query`](@ref) calls for a part of the sky, where `region` is an
[`AstroQuery.Cone`](@ref) or an [`AstroQuery.Box`](@ref). A service client defines it.
"""
function queryregion end

"""
    images(service, target; kw...)

The images of `target` that a service has. A service client defines it.
"""
function images end

"""
    imagelist(service, target; kw...)

The addresses of the images of `target`, without downloading them. A service client
defines it.
"""
function imagelist end

"""
    products(service, observations; kw...)

The data products of observations: the files that an archive holds for them. A service
client defines it.
"""
function products end

"""
    missions(service) -> AstroQuery.Result

The missions of a service whose own records it can search. A service client defines it.
"""
function missions end

"""
    collections(service) -> AstroQuery.Result

The collections of a service: the sets of data that it holds. A service client defines it.
"""
function collections end

"""
    ephemeris(service, target; kw...) -> AstroQuery.Result

Where a body is seen, and how, at one time or more. A service client defines it.
"""
function ephemeris end

"""
    vectors(service, target; kw...) -> AstroQuery.Result

The positions and velocities of a body. A service client defines it.
"""
function vectors end

"""
    elements(service, target; kw...) -> AstroQuery.Result

The orbital elements of a body. A service client defines it.
"""
function elements end

"""
    properties(service, target) -> AstroQuery.Result

What is known of a body itself. A service client defines it.
"""
function properties end

"""
    passbands(service; kw...) -> AstroQuery.Result

The filters that a service knows, with where each is in the spectrum and how wide it is. A
service client defines it.
"""
function passbands end

"""
    transmission(service, filter; kw...) -> AstroQuery.Result

The transmission curve of a filter. A service client defines it.
"""
function transmission end

"""
    extinction(service, target; kw...) -> AstroQuery.Result

How much the dust of the Milky Way dims what is seen towards `target`. A service client
defines it.
"""
function extinction end

"""
    observations(service, target; kw...) -> AstroQuery.Result

The measurements that were made of a body, such as the positions of an asteroid. A service
client defines it.
"""
function observations end

"""
    observatories(service; kw...) -> AstroQuery.Result

The observatories that a service knows, with where each is. A service client defines it.
"""
function observatories end

"""
    levels(service, species; kw...) -> AstroQuery.Result

The energy levels of an atom, ion or molecule. A service client defines it.
"""
function levels end

"""
    collisions(service, species; kw...) -> AstroQuery.Result

The rate coefficients of the collisions of an atom, ion or molecule with other particles. A
service client defines it.
"""
function collisions end

"""
    catalogs(service; kw...)

The catalogues of a service. A service client defines it.
"""
function catalogs end

"""
    columns(service, catalog; kw...)

The columns of a catalogue. A service client defines it.
"""
function columns end

"""
    submit(service, query; kw...)

Ask a service to run a query on its own, and return at once with a job for it, such as an
[`AstroQuery.VO.Job`](@ref). Then `wait(job)`, `fetch(job)` and `delete!(job)`.
"""
function submit end

"""
    abort(job)

Stop a job. A job that is already over is left as it is.
"""
function abort end

"""
    jobs(service)

The jobs of a service that it lets the user see.
"""
function jobs end
