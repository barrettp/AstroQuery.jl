"""
    AstroQueryError

The supertype of the errors that AstroQuery raises.
"""
abstract type AstroQueryError <: Exception end

"""
    QueryTimeout(url, timeout)

No complete response came within `timeout` seconds.
"""
struct QueryTimeout <: AstroQueryError
    url::String
    timeout::Float64
end

"""
    RemoteServiceError(url, status, message)

A service could not be reached, answered with an error, or sent a web page in place of a
table or a file, as some do while they are down. `status` is the HTTP status, or 0 if there
was no response. `message` is what the service or libcurl said.
"""
struct RemoteServiceError <: AstroQueryError
    url::String
    status::Int
    message::String
end

"""
    InvalidQuery(message)

The service rejected the query, or it was found to be wrong before it was sent.
"""
struct InvalidQuery <: AstroQueryError
    message::String
end

"""
    TableParseError(message)

A response could not be read as a table.
"""
struct TableParseError <: AstroQueryError
    message::String
end

"""
    ResolveError(message)

A name could not be turned into coordinates.
"""
struct ResolveError <: AstroQueryError
    message::String
end

"""
    EmptyResponse(message)

A service answered with nothing where something was required. A table without rows is not
an error.
"""
struct EmptyResponse <: AstroQueryError
    message::String
end

"""
    LoginError(message)

Reserved for services that need a login.
"""
struct LoginError <: AstroQueryError
    message::String
end

"""
    ReplayError(method, url)

A [`AstroQuery.ReplayTransport`](@ref) has no recording for a request.
"""
struct ReplayError <: AstroQueryError
    method::String
    url::String
end

Base.showerror(io::IO, e::QueryTimeout) =
    print(io, "QueryTimeout: no complete response from ", e.url, " in ", e.timeout, " s")

function Base.showerror(io::IO, e::RemoteServiceError)
    print(io, "RemoteServiceError: ")
    e.status == 0 || print(io, "HTTP status ", e.status, " from ")
    print(io, e.url)
    isempty(e.message) || print(io, "\n", e.message)
end

Base.showerror(io::IO, e::Union{InvalidQuery,TableParseError,ResolveError,EmptyResponse,LoginError}) =
    print(io, nameof(typeof(e)), ": ", e.message)

Base.showerror(io::IO, e::ReplayError) =
    print(io, "ReplayError: no recorded response for ", e.method, " ", e.url)
