# Choosing among the mirrors of a service.

"""
    preferred(name, default) -> Vector{String}

The addresses that the preference `name` of AstroQuery gives, as one string or several, and
those of `default` if it is not set.

```julia
AstroQuery.preferred("simbad", ["https://simbad.cfa.harvard.edu/simbad/sim-tap"])
```
"""
preferred(name, default) = addresses(load_preference(@__MODULE__, name, default))

addresses(url::AbstractString) = [String(url)]
addresses(urls) = String[url for url in urls]

"""
    Mirrors(urls)

The addresses of one service, one or several, in the order in which they are to be asked. It
is a vector of strings. [`trymirrors`](@ref AstroQuery.trymirrors) asks them in turn and
remembers the one that answered, which comes first from then on.
"""
struct Mirrors <: AbstractVector{String}
    urls::Vector{String}          # as given
    first::Base.RefValue{Int}     # where in `urls` to begin

    function Mirrors(urls)
        list = addresses(urls)
        isempty(list) && throw(ArgumentError("no mirrors"))
        return new(list, Ref(1))
    end
end

Base.size(mirrors::Mirrors) = size(mirrors.urls)

function Base.getindex(mirrors::Mirrors, i::Int)
    @boundscheck checkbounds(mirrors, i)
    return mirrors.urls[mod1(mirrors.first[] + i - 1, length(mirrors.urls))]
end

"""
    fastestmirror(probe, mirrors; check, transport) -> mirror

Make the request `probe(mirror)` to every mirror at once, and return the first mirror
whose response succeeds and passes `check(response)`. A mirror that answers but does not
serve the data is thereby rejected. Each probe is made once, with the timeout of its
request. Throws
[`RemoteServiceError`](@ref) if no mirror passes.

```julia
mirror = AstroQuery.fastestmirror(mirrors; check = r -> occursin("Vega", String(copy(r.body)))) do base
    AstroQuery.Request("GET", base * "/resolve"; query = (name = "Vega",), timeout = 10)
end
```
"""
function fastestmirror(probe, mirrors; check = response -> true,
                        transport::AbstractTransport = currenttransport())
    isempty(mirrors) && throw(ArgumentError("no mirrors"))
    results = Channel{Any}(length(mirrors))   # room for all, so that no probe waits
    for mirror in mirrors
        @async put!(results, try
            response = withconfig(() -> perform(probe(mirror); transport); retries = 0)
            check(response) ? (mirror, nothing) : (mirror, "answered without the expected data")
        catch err
            (mirror, sprint(showerror, err))
        end)
    end
    failures = String[]
    for _ in mirrors
        mirror, why = take!(results)
        why === nothing && return mirror
        push!(failures, "$(redacturl(string(mirror))): $why")
    end
    throw(RemoteServiceError(join((redacturl(string(m)) for m in mirrors), ", "), 0,
                             join(failures, "\n")))
end

# Another mirror may do better if this one cannot be reached or is failing, but not if it
# says that the request is wrong.
mirrorfailed(err) = err isa QueryTimeout ||
    (err isa RemoteServiceError &&
     (err.status == 0 || err.status == 429 || err.status >= 500))

# A service is sent queries that its client has made, and a client throws `InvalidQuery` for
# one that the service rejects. Any other failure of a service may be that of the mirror.
servicefailed(err) = err isa Union{QueryTimeout,RemoteServiceError,TableParseError}

# The start of an error, as a warning need not hold the whole page that a server sent.
function brief(err)
    lines = Iterators.take(eachsplit(sprint(showerror, err), '\n'), 2)
    text = join(lines, ": ")
    return length(text) > 200 ? first(text, 200) * "…" : text
end

"""
    trymirrors(f, mirrors; failed)

Return `f(mirror)` for the first mirror, in the given order, that does not fail. The next
one is tried after an error for which `failed(err)` is true: by default a timeout, a failed
connection, a server that is too busy (status 429) or a server error (status 500 or more).
Any other error is thrown at once.

While there is another mirror to turn to, `f` is called without retries, see
[`withconfig`](@ref AstroQuery.withconfig): only the last one is asked again.

With [`Mirrors`](@ref AstroQuery.Mirrors), the one that answered is tried first the next
time. These are the mirrors of a service, so by default the next one is also tried after any
other [`RemoteServiceError`](@ref), such as status 404, and after an answer that cannot be
read, a [`TableParseError`](@ref).
"""
function trymirrors(f, mirrors; failed = mirrorfailed)
    isempty(mirrors) && throw(ArgumentError("no mirrors"))
    for (i, mirror) in enumerate(mirrors)
        try
            return i < length(mirrors) ? withconfig(() -> f(mirror); retries = 0) : f(mirror)
        catch err
            i < length(mirrors) && failed(err) || rethrow()
            @warn "A mirror failed; trying the next one" mirror = redacturl(string(mirror)) error =
                brief(err)
        end
    end
end

function trymirrors(f, mirrors::Mirrors; failed = servicefailed)
    # A copy, as another task may change which one is first meanwhile.
    return trymirrors(collect(mirrors); failed) do url
        answer = f(url)
        mirrors.first[] = findfirst(==(url), mirrors.urls)
        answer
    end
end
