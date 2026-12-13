# Errors and settings

No service can be queried yet. This is how the ones to come will report problems and be
configured.

## Errors

Every error that AstroQuery raises is an [`AstroQueryError`](@ref).

```@docs
AstroQueryError
QueryTimeout
RemoteServiceError
InvalidQuery
TableParseError
ResolveError
EmptyResponse
LoginError
ReplayError
```

## Settings

```@docs
with_config
```

## Logging

Set the environment variable `JULIA_DEBUG=AstroQuery` to see each request and response:
method, URL, headers, status, size and time. Bodies are not logged.

## Credentials

AstroQuery hides the values of the usual credential headers and parameters, such as
`Authorization`, `Cookie`, `token`, `api_key` and `password`, in logs, in printed requests
and in error messages. It does not send the credentials in `~/.netrc`.

It has no setting that turns off the checking of TLS certificates. Julia's own
`JULIA_SSL_NO_VERIFY_HOSTS` still applies.
