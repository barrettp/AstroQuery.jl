# What a service says of itself: VOSI, the VO Support Interfaces.

# The root element of a response, if it is the XML document that was asked for.
function xmlroot(response::Response, expected)
    istext(response.body) || return nothing
    document = try
        parsexml(String(copy(response.body)))
    catch err
        err isa InterruptException && rethrow()
        return nothing
    end
    element = root(document)
    return nodename(element) == expected ? element : nothing
end

function document(service::TAPService, endpoint, expected; cache = service.name)
    request = Request("GET", "$(service.url)/$endpoint"; cache)
    response = perform(request; cacheif = r -> xmlroot(r, expected) !== nothing,
                       upgrade = true)
    element = xmlroot(response, expected)
    element === nothing && throw(RemoteServiceError(redacturl(request), response.status,
        "the answer is not the $expected document that was asked for"))
    return element
end

# Elements are found by their names whatever their namespace, as services differ there.
elements(node, name) = [child for child in eachelement(node) if nodename(child) == name]

# The elements of a name at any depth.
function descendants!(found, node, name)
    for child in eachelement(node)
        nodename(child) == name ? push!(found, child) : descendants!(found, child, name)
    end
    return found
end
function element(node, name)
    found = elements(node, name)
    return isempty(found) ? nothing : first(found)
end
function textof(node, name)
    found = element(node, name)
    return found === nothing ? "" : String(strip(nodecontent(found)))
end

"""
    AstroQuery.VO.availability(service) -> (; available, note)

Ask whether a service is working.
"""
function availability(service::TAPService)
    top = document(service, "availability", "availability"; cache = nothing)
    return (available = lowercase(textof(top, "available")) == "true", note = textof(top, "note"))
end

# A limit on the rows of a result or on an upload, or `nothing` if none is given.
function limit(capability, name)
    node = element(capability, name)
    node === nothing && return nothing
    number(tag) = tryparse(Int, textof(node, tag))
    unit = ""
    for tag in ("hard", "default")
        child = element(node, tag)
        child !== nothing && haskey(child, "unit") && (unit = child["unit"])
    end
    return (default = number("default"), hard = number("hard"), unit = String(unit))
end

"""
    AstroQuery.VO.capabilities(service) -> (; languages, formats, uploads, outputlimit, uploadlimit)

What a service can do: the query languages such as `"ADQL-2.0"`, the MIME types of its
results, the ways it takes an upload, and its limits on rows and on uploads. A limit is
`(; default, hard, unit)`, or `nothing` if the service does not say.
"""
function capabilities(service::TAPService)
    top = document(service, "capabilities", "capabilities")
    found = filter(elements(top, "capability")) do node
        haskey(node, "standardID") && lowercase(node["standardID"]) == "ivo://ivoa.net/std/tap"
    end
    isempty(found) && throw(RemoteServiceError(redacturl(service.url), 200,
        "the service does not say that it is a TAP service"))
    tap = first(found)
    languages = [string(textof(language, "name"), "-", strip(nodecontent(version)))
                 for language in elements(tap, "language")
                 for version in elements(language, "version")]
    formats = unique([textof(f, "mime") for f in elements(tap, "outputFormat")])
    uploads = [String(last(split(u["ivo-id"], '#'))) for u in elements(tap, "uploadMethod")
               if haskey(u, "ivo-id")]
    return (; languages, formats, uploads, outputlimit = limit(tap, "outputLimit"),
            uploadlimit = limit(tap, "uploadLimit"))
end

# The table elements of the `tables` document, which may group them by schema, or `nothing`
# if the service does not give the document: a list of very many tables is too large for some.
function publishedtables(service::TAPService)
    top = try
        document(service, "tables", "tableset")
    catch err
        err isa Union{RemoteServiceError,QueryTimeout} || rethrow()
        @debug "AstroQuery asks TAP_SCHEMA, as the tables document failed" exception = err
        return nothing
    end
    found = descendants!(typeof(top)[], top, "table")
    return isempty(found) ? nothing : found
end

# More rows than any service has tables or a table has columns; the service's limit holds.
const SCHEMAROWS = 1_000_000

# The rows of a query of TAP_SCHEMA, as text.
function schemarows(service::TAPService, adql)
    result = AstroQuery.query(service, adql; maxrec = SCHEMAROWS)
    columns = [Tables.getcolumn(Tables.columns(result), i)
               for i in 1:length(propertynames(result))]
    text(value) = value === missing ? "" : String(strip(string(value)))
    return [map(c -> text(c[row]), columns) for row in eachindex(first(columns))]
end

"""
    listcatalogs(service::VO.TAPService) -> Vector of (; name, description)

The tables of a TAP service, from its `tables` document, or else from `TAP_SCHEMA.tables`.
"""
function AstroQuery.listcatalogs(service::TAPService)
    tables = publishedtables(service)
    tables === nothing || return [(name = textof(t, "name"),
        description = textof(t, "description")) for t in tables]
    rows = schemarows(service,
        "SELECT table_name, description FROM TAP_SCHEMA.tables ORDER BY table_name")
    return [(name = r[1], description = r[2]) for r in rows]
end

"""
    listcolumns(service::VO.TAPService, table) -> Vector of (; name, datatype, unit, ucd, description)

The columns of a table of a TAP service, from its `tables` document, or else from
`TAP_SCHEMA.columns`.
"""
function AstroQuery.listcolumns(service::TAPService, table::AbstractString)
    tables = publishedtables(service)
    if tables !== nothing
        names = [textof(t, "name") for t in tables]
        i = something(findfirst(==(table), names),
                      findfirst(n -> lowercase(n) == lowercase(table), names), Some(nothing))
        columns = i === nothing ? [] : elements(tables[i], "column")
        isempty(columns) || return [(name = textof(c, "name"), datatype = textof(c, "dataType"),
            unit = textof(c, "unit"), ucd = textof(c, "ucd"),
            description = textof(c, "description")) for c in columns]
    end
    rows = schemarows(service, "SELECT column_name, datatype, unit, ucd, description " *
        "FROM TAP_SCHEMA.columns WHERE table_name = " * literal(String(table)))
    isempty(rows) && throw(InvalidQuery("the service has no table named $(repr(String(table)))"))
    return [(name = r[1], datatype = r[2], unit = r[3], ucd = r[4], description = r[5])
            for r in rows]
end
