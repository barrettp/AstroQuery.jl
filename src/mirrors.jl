# Choosing among the mirrors of a service.

"""
    fastestmirror(probe, mirrors; check, transport) -> mirror

Make the request `probe(mirror)` to every mirror at once, and return the first mirror
whose response succeeds and passes `check(response)`. A mirror that answers but does not
serve the data is thereby rejected. Each probe has the timeout of its request. Throws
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
            check(perform(probe(mirror); transport)) ? (mirror, nothing) :
                (mirror, "answered without the expected data")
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
    (err isa RemoteServiceError && (err.status == 0 || err.status >= 500))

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
connection or a server error (status 500 or more). Any other error is thrown at once.
"""
function trymirrors(f, mirrors; failed = mirrorfailed)
    isempty(mirrors) && throw(ArgumentError("no mirrors"))
    for (i, mirror) in enumerate(mirrors)
        try
            return f(mirror)
        catch err
            i < length(mirrors) && failed(err) || rethrow()
            @warn "A mirror failed; trying the next one" mirror = redacturl(string(mirror)) error =
                brief(err)
        end
    end
end
