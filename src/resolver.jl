# Object names to coordinates, with the Sesame service of CDS and its mirrors.

const SESAME = ("https://cds.unistra.fr/cgi-bin/nph-sesame",
    "https://vizier.cfa.harvard.edu/viz-bin/nph-sesame",
    "https://vizier.idia.ac.za/viz-bin/nph-sesame")

# A mirror that hangs must not hold up the others for long.
const SESAMETIMEOUT = 15.0

function sesamemirrors()
    mirrors = load_preference(@__MODULE__, "sesame", SESAME)
    return mirrors isa AbstractString ? [String(mirrors)] : String[m for m in mirrors]
end

# What a response says: the position, `nothing` if no object of that name is known, or
# `missing` if it is not an answer from Sesame, e.g., the page of a server that is down.
function sesameanswer(response::Response)
    istext(response.body) || return missing
    text = String(copy(response.body))
    occursin("<Sesame", text) || return missing
    document = try
        parsexml(text)
    catch err
        err isa InterruptException && rethrow()
        return missing
    end
    resolver = findfirst("/Sesame/Target/Resolver[jradeg and jdedeg]", document)
    if resolver !== nothing
        number(tag) = tryparse(Float64, strip(nodecontent(findfirst(tag, resolver))))
        ra, dec = number("jradeg"), number("jdedeg")
        ra === nothing || dec === nothing || !isfinite(ra) || !(abs(dec) <= 90) ||
            return ICRSCoords(deg2rad(ra), deg2rad(dec))
        return missing
    end
    # A known object without a position, or no object at all.
    findfirst("/Sesame/Target/Resolver/oname", document) === nothing || return nothing
    infos = findall("/Sesame/Target//INFO", document)
    return any(i -> occursin(r"nothing found"i, nodecontent(i)), infos) ? nothing : missing
end

"""
    resolve(name; mirrors, timeout) -> ICRSCoords
    resolve(coordinates) -> ICRSCoords

Find the ICRS position of the object `name` with the Sesame name resolver, which asks
SIMBAD, NED and VizieR. Coordinates of any system are converted to ICRS without a request.

The `mirrors` are tried in order. The next one is asked if a mirror cannot be reached,
takes more than `timeout` seconds (at most 15 by default) or does not answer as Sesame
does. Positions that were found are cached. Set the preference `sesame` to use other
mirrors.

Throws [`ResolveError`](@ref) if no object of that name is known.
"""
function resolve(name::AbstractString; mirrors = sesamemirrors(),
                 timeout = min(currenttimeout(), SESAMETIMEOUT))
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("a name to resolve cannot be empty"))
    any(iscntrl, object) && throw(InvalidQuery("a name cannot hold control characters"))
    escaped = URIs.escapeuri(object)

    # A name cannot be a wrong request, so whatever a mirror fails with, ask the next.
    failed(err) = err isa Union{QueryTimeout,RemoteServiceError}
    return trymirrors(mirrors; failed) do mirror
        request = Request("GET", string(rstrip(mirror, '/'), "/-oxp/SNV?", escaped);
                          timeout, cache = "sesame")
        response = perform(request; cacheif = r -> sesameanswer(r) isa ICRSCoords)
        answer = sesameanswer(response)
        answer === missing && throw(RemoteServiceError(redacturl(request), response.status,
            "the answer is not from the Sesame name resolver"))
        answer === nothing &&
            throw(ResolveError("no position is known for $(repr(object))"))
        return answer
    end
end

resolve(coordinates::AbstractSkyCoords) = convert(ICRSCoords{Float64}, coordinates)
