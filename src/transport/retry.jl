# Asking again when a server cannot answer, and not too soon after the last time.

# The methods of HTTP by which a request made twice does no more than made once.
const REPEATABLE = ("GET", "HEAD", "OPTIONS", "PUT", "DELETE")

# The statuses with which a server says that it cannot answer just now, or that it gave up
# waiting for a request that was sent on a connection that it had let go of.
const BUSY = (408, 429, 502, 503, 504)

const PAUSE = 1.0       # before the second attempt, and doubled before each one after
const LONGEST = 60.0    # a server that asks for longer than this is not waited for

const HTTPDATE = dateformat"e, dd u yyyy HH:MM:SS"

# The seconds that a Retry-After header asks for, given as a number or as a date.
function retryafter(value::AbstractString)
    text = String(strip(value))
    seconds = tryparse(Int, text)
    seconds === nothing || return Float64(max(seconds, 0))
    endswith(text, " GMT") || return nothing
    date = tryparse(DateTime, chop(text; tail = 4), HTTPDATE)
    date === nothing && return nothing
    return max((date - now(UTC)) / Millisecond(1000), 0.0)
end

# The seconds to wait before the attempt that follows the `n`th, given what the server said
# in Retry-After, or `nothing` if it asked for too long a wait.
function pause(after::AbstractString, n)
    seconds = retryafter(after)
    seconds === nothing && return min(PAUSE * 2.0^(n - 1), LONGEST)
    return seconds <= LONGEST ? seconds : nothing
end

# No answer at all: the connection failed, or was closed before the answer was whole.
unreachable(err) = err isa RemoteServiceError && err.status == 0

# One exchange, made again after a failed connection or a busy server if the request may be
# repeated. A timeout is not tried again, as it has taken long enough.
function persist(transport::AbstractTransport, request::Request)
    for n in 1:(request.repeatable ? currentretries() : 0)
        seconds = try
            response = send(transport, request)
            response.status in BUSY || return response
            wanted = pause(header(response.headers, "retry-after"), n)
            wanted === nothing && return response
            wanted
        catch err
            unreachable(err) || rethrow()
            pause("", n)
        end
        @debug "AstroQuery retry" url = redacturl(request) attempt = n + 1 seconds
        sleep(seconds)
    end
    return send(transport, request)
end

# When each server may next be asked, in seconds of the clock of `time_ns`.
const DUE = Dict{String,Float64}()
const DUELOCK = ReentrantLock()

# Wait until `host` may be asked, leaving `interval` seconds between one request and the
# next. Tasks that ask at once take their turns.
function space(host::AbstractString, interval = currentspacing())
    interval > 0 || return nothing
    clock() = time_ns() / 1e9
    turn = lock(DUELOCK) do
        free = max(clock(), get(DUE, host, 0.0))
        DUE[host] = free + interval
        free
    end
    delay = turn - clock()
    delay > 0 && sleep(delay)
    return nothing
end

# The blocks that continue a download are one request to the user, and are not spaced.
function continues(request::Request)
    range = header(request.headers, "range")
    return !isempty(range) && !startswith(range, "bytes=0-")
end
