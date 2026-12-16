# The searches of single missions, which are services beside the portal. Each mission has
# records of its own, with columns that the observations of MAST do not have. A search
# answers in CSV; the columns of a mission and the files of its data sets are answered in
# JSON.

# A mission, with the column that names a data set of it, and the columns that are asked for
# unless others are named.
struct Mission
    name::String
    title::String
    key::String
    usual::Vector{String}
end

Mission(name, title, key, usual::AbstractString) =
    Mission(name, title, key, String.(split(usual)))

const MISSIONS = [
    Mission("hst", "Hubble Space Telescope", "sci_data_set_name",
            "sci_data_set_name sci_targname sci_hapnum sci_haspnum sci_hslanum sci_instrume
             sci_aper_1234 sci_spec_1234 sci_actual_duration sci_start_time sci_pep_id
             sci_pi_last_name sci_ra sci_dec sci_refnum sci_central_wavelength
             sci_release_date sci_stop_time sci_preview_name scp_scan_type sci_hlsp"),
    Mission("jwst", "James Webb Space Telescope", "fileSetName",
            "ArchiveFileID fileSetName productLevel targprop targ_ra targ_dec instrume
             exp_type opticalElements date_obs duration program observtn visit
             publicReleaseDate pi_name proposal_type proposal_cycle targtype access cal_ver
             s_region"),
    Mission("iue", "International Ultraviolet Explorer", "iue_data_id",
            "iue_data_id iue_go_object_name iue_target_name iue_ra2000 iue_dec2000
             iue_com_exp_time iue_disp iue_aper iue_category iue_obs_start_time
             iue_program_id"),
    Mission("roman", "Nancy Grace Roman Space Telescope", "fileSetName",
            "fileSetName dataset_category productLevel optical_element exposure_time
             visit_start_time program pass segment exposure_type program_category
             program_subcategory program_title detector origin calibration_software_version
             ArchiveFileID ra dec exposure_start_time fileType s_region"),
    Mission("ullyses", "ULLYSES, ultraviolet spectra of young stars", "observation_id",
            "observation_id target_name_ullyses target_name_hlsp target_classification
             targ_ra targ_dec host_galaxy_name spectral_type v_mag star_mass instrument
             wl_range grating filter"),
    Mission("classy", "CLASSY, ultraviolet spectra of star-forming galaxies", "Target",
            "Target z distance zneb_z_zsol zneb_log_o_h log_Mstar log_SFR log_sSFR ne_SII
             O32_log_O32 O32_log_U"),
]

function Mission(name::AbstractString)
    wanted = lowercase(strip(name))
    i = findfirst(mission -> mission.name == wanted, MISSIONS)
    i === nothing && throw(InvalidQuery("not a mission that MAST can search: " *
        "$(repr(String(name))); there are $(join((m.name for m in MISSIONS), ", "))"))
    return MISSIONS[i]
end

Mission(name) = throw(InvalidQuery("not the name of a mission: $(repr(name))"))

# The most that a search of a mission reaches around a place, in degrees.
const WIDEST = 0.5

# How far around an object a mission is searched unless a radius is given, as by MAST.
const AROUND = 0.05u"°"

# Reading JSON

# The value that a JSON text holds: a Dict, a Vector, a String, a number, a Bool or
# `missing` for null. Text that is not JSON throws an ArgumentError.
function readjson(text::AbstractString)
    value, i = jsonvalue(text, blank(text, firstindex(text)))
    blank(text, i) > lastindex(text) || throw(ArgumentError("text after the JSON value"))
    return value
end

function blank(text, i)
    while i <= lastindex(text) && text[i] in (' ', '\t', '\r', '\n')
        i += 1
    end
    return i
end

function expect(text, i, c)
    i <= lastindex(text) && text[i] == c || throw(ArgumentError("expected $c in JSON"))
    return nextind(text, i)
end

const WORDS = ("true" => true, "false" => false, "null" => missing, "NaN" => NaN)

function jsonvalue(text, i)
    i <= lastindex(text) || throw(ArgumentError("JSON ends early"))
    c = text[i]
    c == '"' && return jsonstring(text, i)
    c == '[' && return jsonlist(text, i)
    c == '{' && return jsonobject(text, i)
    for (word, value) in WORDS
        startswith(SubString(text, i), word) && return value, i + ncodeunits(word)
    end
    found = match(r"-?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?", text, i)
    found === nothing || found.offset != i && throw(ArgumentError("not a JSON value"))
    found === nothing && throw(ArgumentError("not a JSON value"))
    whole = tryparse(Int, found.match)
    return something(whole, parse(Float64, found.match)), i + ncodeunits(found.match)
end

const ESCAPES = Dict('"' => '"', '\\' => '\\', '/' => '/', 'b' => '\b', 'f' => '\f',
                     'n' => '\n', 'r' => '\r', 't' => '\t')

function hexadecimal(text, i)
    i + 3 <= ncodeunits(text) || throw(ArgumentError("a \\u of JSON ends early"))
    return parse(UInt16, SubString(text, i, i + 3); base = 16), i + 4
end

function jsonstring(text, i)
    i = expect(text, i, '"')
    out = IOBuffer()
    while i <= lastindex(text)
        c = text[i]
        c == '"' && return String(take!(out)), i + 1
        if c != '\\'
            write(out, c)
            i = nextind(text, i)
            continue
        end
        i < lastindex(text) || break
        code = text[i+1]
        i += 2
        if code == 'u'
            unit, i = hexadecimal(text, i)
            # A character beyond the first 65536 is written as two halves.
            if 0xd800 <= unit < 0xdc00 && startswith(SubString(text, i), "\\u")
                low, i = hexadecimal(text, i + 2)
                write(out, Char(0x10000 + (UInt32(unit - 0xd800) << 10) + (low - 0xdc00)))
            else
                write(out, Char(unit))
            end
        else
            haskey(ESCAPES, code) || throw(ArgumentError("a \\$code in JSON"))
            write(out, ESCAPES[code])
        end
    end
    throw(ArgumentError("a string of JSON does not end"))
end

function jsonlist(text, i)
    list = Any[]
    i = blank(text, expect(text, i, '['))
    i <= lastindex(text) && text[i] == ']' && return list, i + 1
    while true
        value, i = jsonvalue(text, i)
        push!(list, value)
        i = blank(text, i)
        i <= lastindex(text) && text[i] == ',' || return list, expect(text, i, ']')
        i = blank(text, i + 1)
    end
end

function jsonobject(text, i)
    object = Dict{String,Any}()
    i = blank(text, expect(text, i, '{'))
    i <= lastindex(text) && text[i] == '}' && return object, i + 1
    while true
        name, i = jsonstring(text, i)
        i = blank(text, expect(text, blank(text, i), ':'))
        object[name], i = jsonvalue(text, i)
        i = blank(text, i)
        i <= lastindex(text) && text[i] == ',' || return object, expect(text, i, '}')
        i = blank(text, i + 1)
    end
end

# Sending a request and reading the answer

missionurl(mirror, mission::Mission, path) =
    rstrip(mirror, '/') * "/search/$(mission.name)/api/v0.1/$path"

# Send a request to the searches of the missions, and read the answer with `read`, which
# gives nothing if it cannot. MAST says why it refuses a request in a `detail`.
function asked(read, request::Request)
    response = perform(request; check = false, cacheif = r -> wellread(read, r))
    text = String(copy(response.body))
    if response.status in (400, 422)
        said = match(r"\"detail\"\s*:\s*\"((?:[^\"\\]|\\.)*)\"", text)
        throw(InvalidQuery("MAST rejected the query: " * (said === nothing ?
            "check the names and values that it was given" : String(said[1]))))
    end
    response.status >= 400 && throw(RemoteServiceError(string(request.url), response.status,
        "MAST answered with a status of $(response.status)"))
    value = read(text)
    value === nothing && throw(RemoteServiceError(string(request.url), response.status,
        "MAST answered with something that cannot be read"))
    return value
end

# Only an answer that can be read is worth keeping.
wellread(read, response) = response.status == 200 &&
    read(String(copy(response.body))) !== nothing

# The value of a JSON answer, if it has the shape that `shaped` looks for.
function jsonanswer(shaped, text)
    value = try
        readjson(text)
    catch err
        err isa ArgumentError || rethrow()
        return nothing
    end
    return shaped(value) ? value : nothing
end

iscolumns(value) = value isa Vector && !isempty(value) &&
    all(entry -> entry isa Dict && get(entry, "column_name", nothing) isa String, value)

isproducts(value) = value isa Dict && get(value, "products", nothing) isa Vector &&
    all(entry -> entry isa Dict, value["products"])

# What MAST says of the columns of a mission.
function columnlist(mast::Mast, mission::Mission)
    return trymirrors(mast.mirrors) do mirror
        request = Request("GET", rstrip(mirror, '/') * "/search/util/api/v0.1/column_list";
                          query = ["mission" => mission.name], cache = "mast",
                          timeout = patience(mast))
        asked(text -> jsonanswer(iscolumns, text), request)
    end
end

# The columns that the answer adds itself, or that only repeat what was asked.
const ADDED = ("search_pos", "search_key", "ang_sep")

columnnames(list) = [e["column_name"] for e in list if !(e["column_name"] in ADDED)]

# The name of a column as the mission writes it.
function columnof(mission::Mission, names, name)
    wanted = lowercase(String(name))
    i = findfirst(n -> lowercase(n) == wanted, names)
    i === nothing && throw(InvalidQuery("no column $(repr(String(name))) in the records " *
        "of $(mission.name); columns(mast; mission = $(repr(mission.name))) lists them"))
    return names[i]
end

# The columns to select, of those that a mission has.
function chosencolumns(mission::Mission, names, columns::Symbol)
    columns === :usual && return mission.usual
    columns === :all && return names
    throw(InvalidQuery("columns are :usual, :all or names, not $(repr(columns))"))
end

chosencolumns(mission::Mission, names, column::AbstractString) =
    chosencolumns(mission, names, [column])

function chosencolumns(mission::Mission, names, columns)
    isempty(columns) && throw(InvalidQuery("there are no columns to select"))
    return unique!(String[columnof(mission, names, c) for c in columns])
end

# How a mission reads what a column may hold.

function term(value::AbstractString)
    (isempty(value) || occursin(',', value)) && throw(InvalidQuery(
        "a value of a filter cannot be empty or hold a comma: $(repr(String(value)))"))
    return String(value)
end

term(value::Union{Real,Dates.TimeType}) = string(value)
term(value) = throw(InvalidQuery("MAST cannot be asked for $(repr(value))"))

wanted(value) = term(value)
wanted(range::Tuple{Any,Any}) = term(range[1]) * ".." * term(range[2])
wanted(below::Base.Fix2{typeof(<)}) = "<" * term(below.x)
wanted(below::Base.Fix2{typeof(<=)}) = "<=" * term(below.x)
wanted(above::Base.Fix2{typeof(>)}) = ">" * term(above.x)
wanted(above::Base.Fix2{typeof(>=)}) = ">=" * term(above.x)

function wanted(values::Union{AbstractVector,AbstractSet})
    isempty(values) && throw(InvalidQuery("a filter needs a value"))
    return join((term(v) for v in values), ",")
end

pairsof(::Nothing) = ()
pairsof(filter::Pair) = (filter,)
pairsof(filters::NamedTuple) = pairs(filters)
pairsof(filters) = filters

function missionfilters(mission::Mission, list, filters)
    names = columnnames(e for e in list if get(e, "queryable", "yes") == "yes")
    return [NamedTuple{(Symbol(columnof(mission, names, column)),)}((wanted(value),))
            for (column, value) in pairsof(filters)]
end

# The type of a column as `readcsv` names it.
csvtype(type) = type in ("long", "int", "integer") ? "long" :
    type in ("float", "double") ? "double" :
    type in ("bool", "boolean") ? "boolean" : "char"

# A search of a mission, around a place or of all its records.
function search(mast::Mast, mission::Mission, area; columns, filters, maxrec)
    limit = rowlimit(maxrec)
    list = columnlist(mast, mission)
    names = columnnames(list)
    selected = chosencolumns(mission, names, columns)
    # The column that names a data set is needed to ask for its files.
    mission.key in selected || (selected = [mission.key; selected])
    conditions = missionfilters(mission, list, filters)
    # One row more than was asked for says whether there are more.
    wish = (; limit = limit + 1, skip_count = true, select_cols = selected, conditions)
    where = around(area)
    types = Dict{String,String}(e["column_name"] => csvtype(get(e, "datatype", "char"))
                                for e in list)
    types["ang_sep"] = "double"
    header = where === nothing ? selected : [selected; "ang_sep"]
    function readrows(text)
        # No rows are answered with nothing at all.
        isempty(strip(text)) && (text = join(header, ',') * "\n")
        startswith(lstrip(text), r"[{<\[]") && return nothing
        return readcsv(text; name = mission.name, types, units = Dict("ang_sep" => "arcmin"))
    end
    body = json(where === nothing ? wish : merge(where, wish))
    table = trymirrors(mast.mirrors) do mirror
        request = Request("POST", missionurl(mirror, mission, "search"); body,
                          headers = ["Content-Type" => "application/json",
                                     "Accept" => "text/csv"],
                          cache = "mast", repeatable = true, timeout = patience(mast))
        asked(readrows, request)
    end
    found = Result(table)
    keep = [i for (i, f) in enumerate(VOTable.fields(found))
            if !(f.name in ("search_pos", "search_key"))]
    more = DataAPI.nrow(table) > limit
    more && @warn "MAST may have more rows than were asked for" maxrec = limit
    data = everything(found)
    return result(found, VOTable.fields(found)[keep],
                  Any[data[i][1:min(end, limit)] for i in keep]; truncated = more)
end

around(::Nothing) = nothing

function around(cone::Cone)
    cone.radius <= WIDEST || throw(InvalidQuery(
        "a mission is searched within 30 arcminutes at most"))
    ra, dec = short(rad2deg(cone.center.ra)), short(rad2deg(cone.center.dec))
    return (; target = ["$ra $dec"], radius = short(60 * cone.radius),
            radius_units = "arcminutes")
end

around(::Box) = throw(InvalidQuery("a mission is searched by a circle; give a radius"))

# The listings

"""
    missions(mast::Mast) -> AstroQuery.Result

The missions whose own records MAST can search, with the columns `mission`, which the
keyword `mission` of a query takes, and `title`.
"""
function AstroQuery.missions(::Mast)
    fields = [VOTable.Field(; name, datatype = "char", arraysize = "*")
              for name in ("mission", "title")]
    data = AbstractVector[[m.name for m in MISSIONS], [m.title for m in MISSIONS]]
    return Result(VOTable.Table(fields, data; name = "missions"))
end

"""
    columns(mast::Mast; mission) -> AstroQuery.Result

The columns of the records of a mission, such as `"hst"` or `"jwst"`, with what each holds,
and whether a filter can ask about it.

```julia
columns(Mast(); mission = "hst")
```
"""
function AstroQuery.columns(mast::Mast; mission)
    list = columnlist(mast, Mission(mission))
    list = [e for e in list if !(e["column_name"] in ADDED)]
    named = ["column" => "column_name", "title" => "field_name", "datatype" => "datatype",
             "queryable" => "queryable", "description" => "description"]
    fields = [VOTable.Field(; name, datatype = "char", arraysize = "*")
              for (name, _) in named]
    data = AbstractVector[String[strip(string(get(e, key, ""))) for e in list]
                          for (_, key) in named]
    return Result(VOTable.Table(fields, data; name = "columns"))
end

# Data products

datasets(::Mission, id::AbstractString) = [String(id)]
datasets(::Mission, ids::AbstractVector{<:Union{Missing,AbstractString}}) =
    unique!(String[skipmissing(ids)...])

function datasets(mission::Mission, found::Result)
    Symbol(mission.key) in propertynames(found) || throw(InvalidQuery(
        "the table has no column $(mission.key), which names a data set of $(mission.name)"))
    return unique!(String[string(id) for id in getproperty(found, Symbol(mission.key))
                          if !ismissing(id)])
end

datasets(::Mission, other) = throw(InvalidQuery("not data sets of MAST: $(repr(other))"))

# The names that the columns of products have in the table, so that `download` takes it.
const RENAMED = ("filename" => "productFilename", "jdaviz_uri" => "dataURI")

# The values of one column of the products, as a type and a vector.
function held(values)
    present = collect(skipmissing(values))
    isempty(present) && return "char", Union{Missing,String}[missing for _ in values]
    for (type, datatype) in (Bool => "boolean", Int => "long", Real => "double")
        all(v -> v isa type && (type === Bool || !(v isa Bool)), present) || continue
        T = type === Real ? Float64 : type
        return datatype, Union{Missing,T}[values...]
    end
    return "char", Union{Missing,String}[ismissing(v) || v == "" ? missing : string(v)
                                         for v in values]
end

function producttable(products, limit)
    first_ = ["productFilename", "dataURI", "size"]
    named = Dict(last(p) => first(p) for p in RENAMED)
    others = sort!(unique!(String[k for p in products for k in keys(p)]))
    renamed = [get(Dict(RENAMED), k, k) for k in others]
    names = unique!([first_; renamed])
    kept = products[1:min(end, limit)]
    fields, data = VOTable.Field[], AbstractVector[]
    for name in names
        key = get(named, name, name)
        datatype, values = held(Any[get(p, key, missing) for p in kept])
        push!(fields, VOTable.Field(; name, datatype,
                                    arraysize = datatype == "char" ? "*" : "",
                                    unit = name == "size" ? "byte" : ""))
        push!(data, values)
    end
    truncated = length(products) > limit
    truncated && @warn "MAST has more files than were asked for" maxrec = limit
    return Result(VOTable.Table(fields, data; name = "products"); truncated)
end

# The files of data sets of a mission.
function datafiles(mast::Mast, mission::Mission, observations; maxrec)
    limit = rowlimit(maxrec)
    ids = datasets(mission, observations)
    isempty(ids) && throw(InvalidQuery("there are no data sets to list the files of"))
    body = json((; dataset_ids = ids))
    answer = trymirrors(mast.mirrors) do mirror
        request = Request("POST", missionurl(mirror, mission, "post_list_products"); body,
                          headers = ["Content-Type" => "application/json"], cache = "mast",
                          repeatable = true, timeout = patience(mast))
        asked(text -> jsonanswer(isproducts, text), request)
    end
    return producttable(answer["products"], limit)
end
