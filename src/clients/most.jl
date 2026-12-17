# Queries of MOST, the Moving Object Search Tool of IRSA, which finds the images of some of its
# archives that cover where a body of the Solar System was: WISE and NEOWISE, 2MASS, Spitzer,
# PTF, ZTF, SOFIA and SPHEREx. A body is asked by its name, which MOST has JPL Horizons resolve
# and gives the orbit of. The client is written with the public names of AstroQuery only, so
# that it could be a package of its own.
#
# MOST answers with a VOTable of two tables, the images that matched and the path of the body,
# as a request of `output_mode=VOTable` says. A request that it refuses gets HTTP status 400
# and a text, or a table with an error in its status.
module MostClient

using ..AstroQuery: AstroQuery, AbstractService, InvalidQuery, Mirrors, RemoteServiceError,
    Request, ResolveError, Result, VO, VOTable, catalogs, currenttimeout, ephemeris, perform,
    preferred, query, servers, trymirrors
using Dates: Dates
using Unitful: DimensionError, Quantity, ustrip, @u_str

export Most

const MIRRORS = Tuple(row.url for row in servers("most"; kind = "api"))

# The datasets that MOST searches, with what they are and the first and last day that they
# cover. It is the list of the form of MOST, which has no query for it.
const DATASETS = (
    ("2mass", "2MASS", "1997-06-07", "2001-02-16"),
    ("spitzer_bcd", "Spitzer basic calibrated data", "2003-09-01", "2020-01-01"),
    ("ptf", "Palomar Transient Factory", "2009-01-16", "2017-03-02"),
    ("sofia", "SOFIA", "2010-05-26", "2022-09-30"),
    ("spherex", "SPHEREx", "2025-03-11", "present"),
    ("wise_merge", "WISE and NEOWISE-R, all phases (not between 2011-02-02 and 2013-12-13)",
     "2010-01-07", "2024-08-02"),
    ("wise_allsky_4band", "WISE all-sky survey, four bands", "2010-01-07", "2010-08-07"),
    ("wise_allsky_3band", "WISE three-band cryo survey", "2010-08-06", "2010-09-30"),
    ("wise_allsky_2band", "WISE post-cryo survey, two bands", "2010-09-29", "2011-02-02"),
    ("wise_neowiser", "NEOWISE-R, all years", "2013-12-13", "2024-08-02"),
    [("wise_neowiser_yr$i", "NEOWISE-R, year $i", "$(2012 + i)-12-13",
      i == 11 ? "2024-08-02" : "$(2013 + i)-12-14") for i in 1:11]...,
    ("ztf", "Zwicky Transient Facility", "2017-10-15", "present"),
)

"""
    Most(; mirrors)

[MOST](https://irsa.ipac.caltech.edu/applications/MOST/), the Moving Object Search Tool of
IRSA, which finds the images of WISE and NEOWISE, 2MASS, Spitzer, PTF, ZTF, SOFIA and SPHEREx
that cover a body of the Solar System, where it was when they were taken. `query` asks it for a
body by name, and [`catalogs`](@ref) lists the datasets:

```julia
using AstroQuery, Dates

most = Most()
catalogs(most)
query(most, "Victoria"; catalog = "wise_merge", start = Date(2014, 5, 1), stop = Date(2014, 5, 30))
```

The `mirrors` are the addresses of the service, by default the one that
`servers("most"; kind = "api")` lists. Set the preference `most` of AstroQuery to use others.
"""
struct Most <: AbstractService
    mirrors::Mirrors
end

Most(; mirrors = preferred("most", MIRRORS)) = Most(Mirrors(mirrors))

Base.show(io::IO, most::Most) = print(io, "Most(", repr(first(most.mirrors)), ")")

# The parts of a query

# The name of the body, or its number. MOST has JPL Horizons resolve it, and says if there are
# several matches.
function bodyname(name::AbstractString)
    text = String(strip(name))
    (isempty(text) || length(text) > 100 || any(iscntrl, text)) &&
        throw(InvalidQuery("not the name of a body: $(repr(name))"))
    return text
end
bodyname(number::Integer) = number > 0 ? string(number) : throw(InvalidQuery(
    "not the number of a body: $number"))
bodyname(name) = throw(InvalidQuery("not the name of a body: $(repr(name))"))

# The dataset, in lower case.
function datasetname(::Nothing)
    throw(InvalidQuery("name the dataset, as in catalog = \"wise_merge\"; `catalogs` lists them"))
end

function datasetname(name::Union{AbstractString,Symbol})
    dataset = lowercase(strip(String(name)))
    occursin(r"^[a-z0-9][a-z0-9_]{0,40}$", dataset) ||
        throw(InvalidQuery("not the name of a dataset: $(repr(name))"))
    return dataset
end

datasetname(name) = throw(InvalidQuery("not the name of a dataset: $(repr(name))"))

# A time as MOST reads it, in UTC.
instant(time::Dates.DateTime) = Dates.format(time, "yyyy mm dd HH:MM:SS")
instant(time::Dates.Date) = instant(Dates.DateTime(time))
function instant(time::Real)
    (isfinite(time) && 1721060 < time < 5373484) ||
        throw(InvalidQuery("not a Julian date: $time"))
    return instant(Dates.julian2datetime(time))
end
function instant(time::AbstractString)
    text = String(strip(time))
    parsed = tryparse(Dates.DateTime, text)
    parsed === nothing && (parsed = tryparse(Dates.DateTime, replace(text, ' ' => 'T')))
    parsed === nothing && (date = tryparse(Dates.Date, text); parsed = date === nothing ?
                           nothing : Dates.DateTime(date))
    parsed === nothing && throw(InvalidQuery("not a time: $(repr(time))"))
    return instant(parsed)
end
instant(time) = throw(InvalidQuery("not a time: $(repr(time))"))

# The step between the places of the body, in days.
days(step::Dates.Period) = Dates.toms(step) / 86_400_000
days(step::Quantity) = try
    Float64(ustrip(u"d", step))
catch err
    err isa DimensionError || rethrow()
    throw(InvalidQuery("a step is a time, not $(repr(step))"))
end
days(step::Real) = Float64(step)
days(step) = throw(InvalidQuery("not a step: $(repr(step))"))

function stepsize(step)
    size = days(step)
    (isfinite(size) && size > 0) ||
        throw(InvalidQuery("a step is longer than nothing, not $(repr(step))"))
    return string(size)
end

# What MOST says without its own words.
function reason(message)
    page = match(r"<p>(.*?)</p>"s, message)
    text = page === nothing ? replace(message, r"<[^>]*>" => " ") : page[1]
    text = replace(text, r"^\s*(?:MOST:\s*)?(?:Bad Request\s*-\s*)?" => "")
    text = replace(text, r"\*\*\* \w+: error:\s*" => "")
    text = replace(text, r"\n*Workspace URL:[^\n]*" => "")      # a folder that is temporary
    return String(strip(replace(text, r"\n{2,}" => "\n")))
end

# Ask a mirror, and read the two tables that it sends.
function ask(most::Most, name, dataset, start, stop, step)
    asked = ["catalog" => dataset, "input_type" => "name_input", "obj_name" => name,
             "output_mode" => "VOTable"]
    start === nothing || push!(asked, "obs_begin" => instant(start))
    stop === nothing || push!(asked, "obs_end" => instant(stop))
    step === nothing || push!(asked, "ephem_step" => stepsize(step))
    return trymirrors(most.mirrors) do mirror
        request = Request("GET", mirror; query = asked, cache = "most", repeatable = true,
                          timeout = max(currenttimeout(), 120.0))
        whole(r) = r.status == 200 && occursin("</VOTABLE>", String(copy(r.body[max(1, end - 99):end])))
        response = perform(request; check = false, cacheif = whole)
        text = String(copy(response.body))
        if response.status == 400
            message = reason(text)
            startswith(strip(text), "Object Name Error") && throw(ResolveError(message))
            throw(InvalidQuery(message))
        end
        response.status == 200 || throw(RemoteServiceError(string(request.url), response.status,
            "the service answered with a status of $(response.status)"))
        said = VO.status(response)
        said.state === :error && throw(InvalidQuery(reason(said.message)))
        unreadable(why) = throw(VO.failure(request, response, why))
        occursin("<VOTABLE", text) || unreadable("is not a table: " * first(reason(text), 200))
        tables = try
            VOTable.read(response.body)
        catch err
            err isa VOTable.FormatError || rethrow()
            unreadable("cannot be read")
        end
        length(tables) == 2 || unreadable("does not hold two tables")
        path = findfirst(t -> any(f -> f.name == "JD", VOTable.fields(t)), tables)
        path === nothing && unreadable("has no path of the body")
        return tables[3 - path], tables[path]
    end
end

# Queries

"""
    query(most::Most, body; catalog, start, stop, step) -> AstroQuery.Result

The images of a dataset that cover a body of the Solar System, where it was when they were
taken, one row for each. The table has the position of the body, `ra_obj` and `dec_obj`,
its distances from the Sun `sun_dist` and the Earth `geo_dist` (au), its distance from the
middle of the image `dist_ctr` (degrees), the phase angle, the magnitude `vmag`, and the
metadata of the image of that dataset, such as the corners `ra1`, `dec1` to `ra4`, `dec4`, the
time `mjd_obs`, and for WISE the `band`, the `scan_id` and the `frame_num`. A body that no image
covers gives a table without rows.

- `body`: the name or the number of the body, as JPL Horizons reads them: `"Victoria"`, `12`,
  `"29P"`, `"C/2010 N1"`. Ambiguous names, such as `"Ceres"`, which is also a number of
  things, throw a [`ResolveError`](@ref AstroQuery.ResolveError) that lists the matches.
  Add `":AST"` or `":SAT"` for an asteroid or a satellite, or `":NID"` after its number in
  the NAIF system, as `"899:NID"` for Neptune.
- `catalog`: the dataset, as in [`catalogs`](@ref). It is needed.
- `start`, `stop`: the earliest time and the latest to look at, a `DateTime`, a `Date`, a
  Julian date or a text such as `"2014-05-01"`, in UTC. Without them the whole time of the
  dataset is searched, which can take long, so give them.
- `step`: the time between the places of the body that MOST works from, a `Day`, `Hour` or
  `Minute`, a time with a unit, or a number of days. It is a quarter of a day by default, and
  an image that is seen in less than this can be missed.

```julia
query(Most(), "Victoria"; catalog = "wise_merge", start = Date(2014, 5, 1), stop = Date(2014, 5, 30))
```
"""
function AstroQuery.query(most::Most, body::Union{AbstractString,Integer};
                          catalog = nothing, start = nothing, stop = nothing, step = nothing)
    matched, _ = ask(most, bodyname(body), datasetname(catalog), start, stop, step)
    return Result(matched)
end

"""
    ephemeris(most::Most, body; catalog, start, stop, step) -> AstroQuery.Result

The places of a body that MOST works from, as it sees the body from the telescope of a
dataset: the Julian date `JD` and the `Date`, the position `RA_obs` and `Dec_obs` in degrees,
the distances `ObsDist`, `GeoDist` and `HelioDist`, the phase angle `Phase` and the magnitude
`Vmag`. The arguments are those of `query`.
"""
function AstroQuery.ephemeris(most::Most, body::Union{AbstractString,Integer};
                              catalog = nothing, start = nothing, stop = nothing, step = nothing)
    _, path = ask(most, bodyname(body), datasetname(catalog), start, stop, step)
    return Result(path)
end

"""
    catalogs(most::Most) -> AstroQuery.Result

The datasets that MOST searches, as columns of `catalog` (the name to give to `query`), `title`,
and the first and last day that it covers, `first` and `last`, as `"present"` for a dataset that
goes on. The list is written in AstroQuery, from the form of MOST, which has none to ask.
"""
function AstroQuery.catalogs(::Most)
    names = ("catalog", "title", "first", "last")
    fields = [VOTable.Field(; name, datatype = "char", arraysize = "*") for name in names]
    values = AbstractVector[String[row[i] for row in DATASETS] for i in 1:4]
    return Result(VOTable.Table(fields, values; name = "datasets"))
end

end # module
