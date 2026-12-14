# Jobs of the Universal Worker Service, which run on after the request that made them.

"""
    AstroQuery.VO.Job(url)

A query that a service runs on its own, at the address `url`. [`submit`](@ref
AstroQuery.submit) makes one, and `job.url` is all that is needed to come back to it, also
in a later session.

`wait(job)` waits until it is over, `fetch(job)` returns its result, `run(job)` starts it,
[`abort`](@ref AstroQuery.abort) stops it and `delete!(job)` removes it from the service.
See also [`AstroQuery.VO.phase`](@ref) and [`AstroQuery.VO.status`](@ref).
"""
struct Job
    url::String

    function Job(url::AbstractString)
        address = String(rstrip(url, '/'))
        parseurl(address)
        return new(address)
    end
end

Base.show(io::IO, job::Job) = print(io, "VO.Job(", repr(redacturl(job.url)), ")")

const PHASES = (:pending, :queued, :executing, :completed, :error, :aborted, :unknown, :held,
                :suspended, :archived)
const OVER = (:completed, :error, :aborted, :archived)

# One exchange with a job, raising what it reports. Only a GET follows redirects: what
# follows a change to a job is a page that need not be read, or a list of jobs.
function exchange(method, url; form = nothing)
    request = Request(method, url; form)
    response = perform(request; check = false, redirect = method == "GET", upgrade = true)
    response.status >= 400 && checkresponse(request, response)
    return request, response
end

"""
    AstroQuery.VO.phase(job) -> Symbol

Where a job stands: `:pending` (not started), `:queued`, `:executing`, `:completed`,
`:error`, `:aborted`, `:held`, `:suspended`, `:archived` (its results are gone) or
`:unknown`.
"""
function phase(job::Job)
    request, response = exchange("GET", "$(job.url)/phase")
    text = istext(response.body) ? strip(String(copy(response.body))) : ""
    found = findfirst(p -> lowercase(text) == String(p), PHASES)
    found === nothing && throw(RemoteServiceError(redacturl(request), response.status,
        "the answer is not the phase of a job: $(excerpt(response, request))"))
    return PHASES[found]
end

"""
    AstroQuery.VO.JobStatus

What a service says of a job: its `id`, `phase`, `query`, the times that it was `created`,
`started` and `ended`, the time of its `destruction`, the most seconds that it may run as
`duration`, 0 meaning no limit, and for a failed job the `message` and `errortype`. Times
are `DateTime` in UTC, and what is not said is `nothing` or `""`.
"""
struct JobStatus
    id::String
    phase::Symbol
    query::String
    created::Union{Nothing,DateTime}
    started::Union{Nothing,DateTime}
    ended::Union{Nothing,DateTime}
    destruction::Union{Nothing,DateTime}
    duration::Union{Nothing,Int}
    message::String
    errortype::String
end

function datetime(text)
    found = match(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?(?:Z|\+00:?00)?$", text)
    found === nothing && return nothing
    time = DateTime(found[1])
    found[2] === nothing && return time
    return time + Millisecond(floor(Int, 1000 * parse(Float64, found[2])))
end

"""
    AstroQuery.VO.status(job) -> AstroQuery.VO.JobStatus

Ask the service about a job.
"""
function status(job::Job)
    request, response = exchange("GET", job.url)
    top = xmlroot(response, "job")
    top === nothing && throw(RemoteServiceError(redacturl(request), response.status,
        "the answer is not the description of a job"))
    # Only the query is taken from the parameters, which may hold the address of the user.
    query = ""
    parameters = element(top, "parameters")
    if parameters !== nothing
        for parameter in elements(parameters, "parameter")
            haskey(parameter, "id") && lowercase(parameter["id"]) == "query" &&
                (query = String(nodecontent(parameter)))
        end
    end
    summary = element(top, "errorSummary")
    current = Symbol(lowercase(textof(top, "phase")))
    return JobStatus(textof(top, "jobId"), current in PHASES ? current : :unknown, query,
        datetime(textof(top, "creationTime")), datetime(textof(top, "startTime")),
        datetime(textof(top, "endTime")), datetime(textof(top, "destruction")),
        tryparse(Int, textof(top, "executionDuration")),
        summary === nothing ? "" : textof(summary, "message"),
        summary === nothing || !haskey(summary, "type") ? "" : String(summary["type"]))
end

# The address of the job that a request made, from where the service sends the client on to.
function jobaddress(service::TAPService, request::Request, response::Response)
    location = header(response.headers, "location")
    if response.status in (201, 301, 302, 303) && !isempty(location)
        url = upgraded(request.url, URIs.resolvereference(request.url, URI(location)))
        lowercase(request.url.scheme) == "https" && lowercase(url.scheme) == "http" &&
            throw(RemoteServiceError(redacturl(request), response.status,
                "the job is at an HTTP address of another server, which is refused"))
        rstrip(url.path, '/') == rstrip(request.url.path, '/') &&
            throw(RemoteServiceError(redacturl(request), response.status,
                "the service has moved, to $(redacturl(string(url)))"))
        return string(url)
    end
    # Some services describe the new job at once instead.
    top = 200 <= response.status < 300 ? xmlroot(response, "job") : nothing
    id = top === nothing ? "" : textof(top, "jobId")
    isempty(id) && throw(RemoteServiceError(redacturl(request), response.status,
        "the service did not say where the job is: $(excerpt(response, request))"))
    return "$(service.url)/async/$id"
end

"""
    submit(service::VO.TAPService, adql; maxrec, upload, run = true) -> AstroQuery.VO.Job

Ask a TAP service to run the ADQL query `adql` as a job, and return without waiting for it.
`maxrec` and `upload` are as for [`query`](@ref). With `run = false` the job is made but not
started, until `run(job)`.

A job runs for as long as the service allows, which may be longer than a query that is
waited for. Jobs and their results are not cached.

```julia
job = submit(tap, "SELECT main_id, ra, dec FROM basic WHERE otype = 'QSO'")
wait(job; timeout = 600)
r = fetch(job)
delete!(job)
```
"""
function AstroQuery.submit(service::TAPService, adql::AbstractString; maxrec = nothing,
                           upload = nothing, run = true)
    request = queryrequest(service, "async", adql; maxrec, upload)
    response = perform(request; check = false, redirect = false)
    (response.status >= 400 || querystatus(response.body).state === :error) &&
        checkresponse(request, response)
    job = Job(jobaddress(service, request, response))
    if run
        try
            Base.run(job)
        catch
            # The caller does not get the job, so it cannot remove it.
            try
                delete!(job)
            catch err
                err isa InterruptException && rethrow()
            end
            rethrow()
        end
    end
    return job
end

function Base.run(job::Job)
    exchange("POST", "$(job.url)/phase"; form = ["PHASE" => "RUN"])
    return job
end

function AstroQuery.abort(job::Job)
    phase(job) in OVER && return job
    try
        exchange("POST", "$(job.url)/phase"; form = ["PHASE" => "ABORT"])
    catch err
        # Services refuse to abort a job that has just ended.
        err isa RemoteServiceError && phase(job) in OVER || rethrow()
    end
    return job
end

function Base.delete!(job::Job)
    request = Request("DELETE", job.url)
    response = perform(request; check = false, redirect = false, upgrade = true)
    # A job that is not there is as good as removed.
    response.status >= 400 && response.status != 404 && checkresponse(request, response)
    return nothing
end

# A failure to ask that may well not happen again.
transient(err) = err isa QueryTimeout ||
    err isa RemoteServiceError && err.status in (0, 500, 502, 503, 504)

const RETRIES = 3

"""
    wait(job::VO.Job; timeout = Inf, interval = 0.5, longest = 10)

Wait until a job is over, whether it succeeded or not. The service is asked after
`interval` seconds, and then less and less often, at least every `longest` seconds.

A wait of more than `timeout` seconds throws [`QueryTimeout`](@ref
AstroQuery.QueryTimeout), and leaves the job running. A job that was never started, or that
the service holds back, throws [`InvalidQuery`](@ref AstroQuery.InvalidQuery).
"""
function Base.wait(job::Job; timeout = Inf, interval = 0.5, longest = 10)
    timeout > 0 && interval > 0 && longest > 0 ||
        throw(ArgumentError("a timeout and an interval are positive numbers of seconds"))
    deadline = time() + timeout
    pause = min(interval, longest)
    failures = idle = 0
    while true
        current = try
            withconfig(() -> phase(job); retries = 0)   # failures are counted here
        catch err
            transient(err) && (failures += 1) <= RETRIES || rethrow()
            nothing
        end
        if current !== nothing
            failures = 0
            current in OVER && return job
            # A job may say that it is pending for a moment after it was started.
            idle = current in (:pending, :held) ? idle + 1 : 0
            idle > RETRIES && throw(InvalidQuery(current === :held ?
                "the service holds the job back; run(job) asks for it to be run" :
                "the job has not been started; call run(job)"))
        end
        left = deadline - time()
        left > 0 || throw(QueryTimeout(redacturl(job.url), Float64(timeout)))
        sleep(min(pause, left))
        pause = min(1.5 * pause, longest)
    end
end

# Why a job failed, as the error that the same query would have raised at once.
function failure(job::Job)
    said = status(job)
    message = said.message
    if isempty(message)
        request = Request("GET", "$(job.url)/error")
        response = perform(request; check = false, upgrade = true)
        message = querystatus(response.body).message
        isempty(message) && (message = excerpt(response, request))
    end
    said.errortype == "transient" &&
        return RemoteServiceError(redacturl(job.url), 200, message)
    return InvalidQuery(message)
end

"""
    fetch(job::VO.Job; timeout = Inf, interval = 0.5, longest = 10) -> AstroQuery.Result

Wait for a job, as `wait` does with the same keywords, and return its result. A job whose
query was rejected throws [`InvalidQuery`](@ref AstroQuery.InvalidQuery) with the message of
the service, and a job that was aborted or whose results are gone throws
[`RemoteServiceError`](@ref AstroQuery.RemoteServiceError).
"""
function Base.fetch(job::Job; kw...)
    wait(job; kw...)
    current = phase(job)
    if current === :completed
        request = Request("GET", "$(job.url)/results/result")
        response = perform(request; check = false, upgrade = true)
        return resultof(request, response)
    end
    current === :error && throw(failure(job))
    throw(RemoteServiceError(redacturl(job.url), 0, current === :aborted ?
        "the job was aborted, by you or by the service, e.g., for running too long" :
        "the job is $current and has no result"))
end

"""
    listjobs(service::VO.TAPService) -> Vector of (; job, phase, created)

The jobs of a TAP service that it lets you see. A service may show the jobs of others who
did not log in, or none at all.
"""
function AstroQuery.listjobs(service::TAPService)
    top = document(service, "async", "jobs"; cache = nothing)
    return [(job = Job("$(service.url)/async/$(node["id"])"),
             phase = Symbol(lowercase(textof(node, "phase"))),
             created = datetime(textof(node, "creationTime")))
            for node in elements(top, "jobref") if haskey(node, "id")]
end
