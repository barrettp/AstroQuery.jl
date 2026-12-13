# Keeping credentials and addresses out of logs, error messages and recorded responses.

const HIDDEN = "REDACTED"

const SECRET_HEADERS = ("authorization", "proxy-authorization", "cookie", "set-cookie",
    "x-api-key", "api-key", "x-auth-token", "private-token")

const SECRET_PARAMETERS = ("access_token", "api_key", "apikey", "auth", "jsessionid",
    "passwd", "password", "pwd", "secret", "session", "session_id", "sessionid", "sig",
    "signature", "token", "x-amz-credential", "x-amz-security-token", "x-amz-signature")

# `secret` holds the further names that a request declares secret, in lower case.
issecret_header(name, secret) =
    lowercase(name) in SECRET_HEADERS || lowercase(name) in secret
issecret_parameter(name, secret) =
    lowercase(name) in SECRET_PARAMETERS || lowercase(name) in secret

unescape_name(name) =
    try
        URIs.unescapeuri(name)
    catch
        String(name)
    end

"`name=value&...` with the values of the secret names hidden."
function redact_parameters(parameters::AbstractString, secret)
    redacted = map(split(parameters, '&')) do parameter
        pair = split(parameter, '='; limit = 2)
        length(pair) == 2 && issecret_parameter(unescape_name(pair[1]), secret) ?
            string(pair[1], '=', HIDDEN) : String(parameter)
    end
    return join(redacted, '&')
end

function redact_url(url::AbstractString, secret = String[])
    url = replace(String(url), r"^([^:/?#]+://)[^/?#]*@" => s"\1REDACTED@")
    url = replace(url, r";(jsessionid)=[^/?#;]*"i => s";\1=REDACTED")
    fragment = split(url, '#'; limit = 2)
    query = split(fragment[1], '?'; limit = 2)
    redacted = String(query[1])
    length(query) == 2 && (redacted *= "?" * redact_parameters(query[2], secret))
    length(fragment) == 2 && (redacted *= "#" * redact_parameters(fragment[2], secret))
    return redacted
end

redact_headers(headers, secret) =
    [name => (issecret_header(name, secret) ? HIDDEN : value) for (name, value) in headers]

"The secret strings that a request holds, longest first."
function secret_values(headers, url::AbstractString, secret_fields, secret)
    values = String[secret_fields...]
    for (name, value) in headers
        issecret_header(name, secret) || continue
        if lowercase(name) == "cookie"
            append!(values, (strip(last(split(c, '='; limit = 2))) for c in split(value, ';')))
        else
            push!(values, value)
            parts = split(value, ' '; limit = 2)   # "Bearer <token>"
            length(parts) == 2 && push!(values, parts[2])
        end
    end
    query = split(first(split(url, '#'; limit = 2)), '?'; limit = 2)
    if length(query) == 2
        for parameter in split(query[2], '&')
            pair = split(parameter, '='; limit = 2)
            length(pair) == 2 && issecret_parameter(unescape_name(pair[1]), secret) || continue
            push!(values, pair[2], unescape_name(pair[2]))
        end
    end
    filter!(v -> length(v) >= 4, values)   # shorter strings would hide ordinary text
    return sort!(unique!(values); by = length, rev = true)
end

const IPV4 = r"(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"
# Written out in full, or shortened with "::". Times such as 12:34:56 do not match.
const IPV6 = r"(?<![\w:.])(?:(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,7}:(?:(?:[0-9A-Fa-f]{1,4}:){0,5}[0-9A-Fa-f]{1,4})?|::(?:[0-9A-Fa-f]{1,4}:){1,6}[0-9A-Fa-f]{1,4})(?![\w:])"

scrub_addresses(text::AbstractString) = replace(replace(text, IPV4 => "0.0.0.0"), IPV6 => "::")

istext(bytes) = !(0x00 in bytes) && isvalid(String, bytes)
