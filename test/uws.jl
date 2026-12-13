# Jobs, answered with documents like those of SIMBAD and Gaia.

using AstroQuery: VO
using Dates: DateTime

const JOBS = "https://example.org/sim-tap/async"
const JOBURL = "$JOBS/17"

# The answers of a service that sends the client on, as SIMBAD does, to its HTTP address.
sentto(path) = (303, ["location" => "http://example.org/sim-tap/$path"])
inphase(name) = (200, [], name)

jobxml(phase; error = "", type = "fatal") = """<?xml version="1.0" encoding="UTF-8"?>
<uws:job version="1.1" xmlns:uws="http://www.ivoa.net/xml/UWS/v1.0"
    xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <uws:jobId>17</uws:jobId><uws:ownerId>anonymous</uws:ownerId><uws:phase>$phase</uws:phase>
  <uws:quote xsi:nil="true"/>
  <uws:creationTime>2026-12-13T20:19:04.675Z</uws:creationTime>
  <uws:startTime>2026-12-13T20:19:06Z</uws:startTime><uws:endTime xsi:nil="true"/>
  <uws:executionDuration>60</uws:executionDuration>
  <uws:destruction>2026-12-15T08:19:04+00:00</uws:destruction>
  <uws:parameters>
    <uws:parameter id="ip">10.1.2.3</uws:parameter>
    <uws:parameter id="QUERY"><![CDATA[SELECT ra FROM basic]]></uws:parameter>
  </uws:parameters>
  <uws:results/>
  $(isempty(error) ? "" : """<uws:errorSummary type="$type" hasDetail="true">
      <uws:message>$error</uws:message></uws:errorSummary>""")
</uws:job>"""

@testset "jobs" begin
    tap = VO.TAPService("https://example.org/sim-tap")
    job = VO.Job("$JOBURL/")
    function serving(f, responses...; cache = false)
        t = scripted(responses...)
        mktempdir(d -> withconfig(f, transport = t, cachedir = d, cache = cache))
        return t
    end
    asked(t) = [(r.method, replace(string(r.url), JOBS => "")) for r in t.sent]
    body(t, i) = String(copy(something(t.sent[i].body, UInt8[])))
    quickly = (interval = 0.001, longest = 0.002)

    @test job.url == JOBURL && repr(job) == "VO.Job(\"$JOBURL\")"
    @test job == VO.Job(JOBURL) && hash(job) == hash(VO.Job(JOBURL))
    @test_throws ArgumentError VO.Job("file:///etc/hosts")
    @test VO.submit === submit && VO.query === query

    # The job is made, and then started.
    t = serving(sentto("async/17"), sentto("async/17/phase")) do
        @test submit(tap, "SELECT ra FROM basic"; maxrec = 5) == job
    end
    @test asked(t) == [("POST", ""), ("POST", "/17/phase")]
    @test body(t, 1) == "REQUEST=doQuery&LANG=ADQL&QUERY=SELECT%20ra%20FROM%20basic&MAXREC=5"
    @test body(t, 2) == "PHASE=RUN"

    t = serving((303, ["location" => "async/17"])) do
        @test submit(tap, "SELECT 1"; upload = "a" => (x = [1],), run = false) == job
    end
    @test length(t.sent) == 1
    @test occursin("name=\"UPLOAD\"\r\n\r\na,param:table1", body(t, 1))
    # A service that describes the job at once, without sending the client on.
    serving((200, [], jobxml("PENDING"))) do
        @test submit(tap, "SELECT 1"; run = false) == job
    end

    # A query that is refused when the job is made, or a service that does not say where it is.
    for code in (400, 200)
        serving((code, [], BADQUERY)) do
            @test_throws InvalidQuery submit(tap, "SELECT nosuch")
        end
    end
    for (response, reason) in (((200, [], "<html/>"), "where the job is"),
            ((303, ["location" => "http://other.example.net/async/1"]), "HTTP address"),
            ((301, ["location" => JOBS]), "moved"), ((500, [], "broken"), "broken"))
        serving(response) do
            err = thrown(() -> submit(tap, "SELECT 1"))
            @test err isa RemoteServiceError && occursin(reason, err.message)
        end
    end
    # A job that cannot be started is removed, as the caller never gets it.
    t = serving(sentto("async/17"), (500, [], "no"), sentto("async")) do
        @test_throws RemoteServiceError submit(tap, "SELECT 1")
    end
    @test asked(t) == [("POST", ""), ("POST", "/17/phase"), ("DELETE", "/17")]

    for name in ("PENDING", "QUEUED", "EXECUTING", "completed\n", "HELD", "ARCHIVED")
        serving(inphase(name)) do
            @test VO.phase(job) === Symbol(lowercase(strip(name)))
        end
    end
    for response in (inphase("<html/>"), inphase("DONE"), (404, [], "no such job"))
        serving(response) do
            @test_throws RemoteServiceError VO.phase(job)
        end
    end
    # A redirect to the HTTP address of the same server is made over HTTPS.
    t = serving(sentto("async/17/phase2"), inphase("QUEUED")) do
        @test VO.phase(job) === :queued
    end
    @test string(t.sent[2].url) == "$JOBURL/phase2"

    serving((200, [], jobxml("ERROR"; error = "Unknown column"))) do
        s = VO.status(job)
        @test s.id == "17" && s.phase === :error && s.query == "SELECT ra FROM basic"
        @test s.created == DateTime(2026, 12, 13, 20, 19, 4, 675)
        @test s.started == DateTime(2026, 12, 13, 20, 19, 6) && s.ended === nothing
        @test s.destruction == DateTime(2026, 12, 15, 8, 19, 4) && s.duration == 60
        @test s.message == "Unknown column" && s.errortype == "fatal"
        @test !occursin("10.1.2.3", repr(s))
    end
    serving((200, [], "<html/>")) do
        @test_throws RemoteServiceError VO.status(job)
    end

    t = serving(inphase("QUEUED"), inphase("EXECUTING"), (503, [], "busy"), inphase("COMPLETED")) do
        @test wait(job; quickly...) == job
    end
    @test length(t.sent) == 4
    for response in ((503, [], "busy"), (500, [], "broken"))
        t = serving(response) do
            @test_throws RemoteServiceError wait(job; quickly...)
        end
        @test length(t.sent) == 4                  # tried again three times
    end
    t = serving((404, [], "no such job")) do
        @test_throws RemoteServiceError wait(job; quickly...)
    end
    @test length(t.sent) == 1
    for (name, hint) in (("PENDING", "run(job)"), ("HELD", "holds"))
        t = serving(inphase(name)) do
            err = thrown(() -> wait(job; quickly...))
            @test err isa InvalidQuery && occursin(hint, err.message)
        end
        @test length(t.sent) == 4
    end
    serving(inphase("EXECUTING")) do
        err = thrown(() -> wait(job; timeout = 0.02, quickly...))
        @test err isa QueryTimeout && err.url == JOBURL && err.timeout == 0.02
    end
    @test_throws ArgumentError wait(job; timeout = 0)

    result = votable("""<TABLE><FIELD name="ra" datatype="double"/>
        <DATA><TABLEDATA><TR><TD>1.5</TD></TR></TABLEDATA></DATA></TABLE>$OVERFLOW""")
    # On Julia 1.10 the settings are lost under `@test_logs`, so it goes outside.
    t = @test_logs (:warn, r"cut the result short") match_mode = :any serving(
            inphase("COMPLETED"), inphase("COMPLETED"), (200, [], result); cache = true) do
        r = fetch(job; quickly...)
        @test r.ra == [1.5] && istruncated(r)
    end
    @test asked(t)[end] == ("GET", "/17/results/result")

    # A failed job raises what the query would have, with the message of the service.
    serving(inphase("ERROR"), inphase("ERROR"), (200, [], jobxml("ERROR"; error = "Unknown column"))) do
        err = thrown(() -> fetch(job; quickly...))
        @test err isa InvalidQuery && err.message == "Unknown column"
    end
    serving(inphase("ERROR"), inphase("ERROR"),
            (200, [], jobxml("ERROR"; error = "Out of memory", type = "transient"))) do
        err = thrown(() -> fetch(job; quickly...))
        @test err isa RemoteServiceError && err.message == "Out of memory"
    end
    t = serving(inphase("ERROR"), inphase("ERROR"), (200, [], jobxml("ERROR")),
                sentto("async/17/error/details"), (200, [], BADQUERY)) do
        err = thrown(() -> fetch(job; quickly...))
        @test err isa InvalidQuery && startswith(err.message, "Unknown column")
    end
    @test asked(t)[end] == ("GET", "/17/error/details")
    for (name, reason) in (("ABORTED", "aborted"), ("ARCHIVED", "no result"))
        serving(inphase(name)) do
            err = thrown(() -> fetch(job; quickly...))
            @test err isa RemoteServiceError && occursin(reason, err.message)
        end
    end

    t = serving(inphase("EXECUTING"), sentto("async/17")) do
        @test abort(job) == job
    end
    @test asked(t) == [("GET", "/17/phase"), ("POST", "/17/phase")] && body(t, 2) == "PHASE=ABORT"
    t = serving(inphase("COMPLETED")) do
        abort(job)
    end
    @test length(t.sent) == 1
    # Services refuse to abort a job that has just ended.
    t = serving(inphase("EXECUTING"), (500, [], "too late"), inphase("COMPLETED")) do
        @test abort(job) == job
    end
    @test length(t.sent) == 3
    serving(inphase("EXECUTING"), (403, [], "not yours"), inphase("EXECUTING")) do
        @test_throws RemoteServiceError abort(job)
    end

    # Removing a job does not fetch the list of jobs that the service sends on to.
    t = serving(sentto("async")) do
        @test delete!(job) === nothing
    end
    @test asked(t) == [("DELETE", "/17")]
    serving((404, [], "gone")) do
        @test delete!(job) === nothing
    end
    serving((403, [], "not yours")) do
        @test_throws RemoteServiceError delete!(job)
    end

    list = """<uws:jobs xmlns:uws="http://www.ivoa.net/xml/UWS/v1.0"
        xmlns:xlink="http://www.w3.org/1999/xlink">
      <uws:jobref id="17" xlink:href="http://example.org/sim-tap/async/17">
        <uws:phase>COMPLETED</uws:phase><uws:creationTime>2026-12-13T20:19:39Z</uws:creationTime>
      </uws:jobref>
      <uws:jobref id="18"><uws:phase>PENDING</uws:phase></uws:jobref></uws:jobs>"""
    t = serving((200, [], list), (200, [], list); cache = true) do
        jobs = listjobs(tap)
        @test [j.job.url for j in jobs] == [JOBURL, "$JOBS/18"]
        @test [j.phase for j in jobs] == [:completed, :pending]
        @test jobs[1].created == DateTime(2026, 12, 13, 20, 19, 39) && jobs[2].created === nothing
        listjobs(tap)
    end
    @test length(t.sent) == 2                      # not cached
end
