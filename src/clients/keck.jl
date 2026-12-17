# Queries of the Keck Observatory Archive (KOA): the raw data of the instruments of the two
# Keck telescopes, and their files. The client is written with the public names of AstroQuery
# only, so that it could be a package of its own.
#
# The observations are asked through the TAP service of the archive, which has a table for
# each instrument, and a file is got from a program of its own by the path that a row holds.
# The service answers with public data only. There is no login, so what is still proprietary
# cannot be had.
module KeckClient

using ..AstroQuery: AstroQuery, AbstractService, Box, Cone, InvalidQuery, Mirrors,
    RemoteServiceError, Request, Result, VO, columns, currenttimeout, preferred, query, region,
    servers, trymirrors, withconfig
using Dates: Dates, Date, Day
using Unitful: @u_str

export Keck

const MIRRORS = Tuple(row.url for row in servers("keck"; kind = "tap"))
const FILES = Tuple(row.url for row in servers("keck"; kind = "data"))

# The instruments that have a table, which is named `koa_` and the instrument.
const INSTRUMENTS = ("deimos", "esi", "guider", "hires", "kcwi", "kpf", "lris", "lws",
                     "mosfire", "nirc", "nirc2", "nires", "nirspec", "osiris")

# The columns that a query selects unless it asks for others, and those of them that the
# tables of some instruments do not have.
const USUAL = ["koaid", "instrume", "targname", "koaimtyp", "ra", "dec", "utdatetime",
               "elaptime", "progpi", "progtitl", "semid", "propint", "filehand",
               "filesize_mb"]
const LACKING = Dict("guider" => ["instrume"], "lws" => ["filesize_mb"],
                     "nirc" => ["filesize_mb"])

# The radius around an object, in degrees, for a query that names none: one arcminute. The
# position of a file is where the telescope pointed.
const RADIUS = 1 / 60

# A query of a wide place, or of a large table, can take a while.
const TIMEOUT = 300.0

"""
    Keck(; mirrors, files)

The [Keck Observatory Archive](https://koa.ipac.caltech.edu/) (KOA), with the raw data of the
instruments of the two Keck telescopes. A query answers with a row for each file of one
instrument, and `download` gets the files:

```julia
using AstroQuery, Unitful

keck = Keck()
found = query(keck, "M 31"; instrument = "hires", radius = 0.1u"°")
download(keck, found.filehand[1], "data.fits")
```

The `mirrors` are the addresses of the TAP service of the archive, and `files` those that
files are got from, by default the ones that `servers("keck")` lists. Set the preferences
`keck` and `keckfiles` of AstroQuery to use others.

Only public data can be had, as there is no login. KOA asks that those who publish what they
got from it acknowledge it.
"""
struct Keck <: AbstractService
    mirrors::Mirrors
    files::Mirrors
end

Keck(; mirrors = preferred("keck", MIRRORS), files = preferred("keckfiles", FILES)) =
    Keck(Mirrors(mirrors), Mirrors(files))

Base.show(io::IO, keck::Keck) = print(io, "Keck(", repr(first(keck.mirrors)), ")")

# The TAP service at a mirror.
tap(mirror) = VO.TAPService(mirror; name = "keck")

"""
    AstroQuery.VO.TAPService(keck::Keck)

The TAP service of the archive, to be asked in ADQL with `query`:

```julia
query(VO.TAPService(Keck()), "SELECT TOP 10 koaid, targname FROM koa_hires")
```

The service takes the rows of `TOP` before `ORDER BY` puts them in order; for the first rows
of an order, give `maxrec` to `query` in its place.
"""
VO.TAPService(keck::Keck) = tap(first(keck.mirrors))

function ask(keck::Keck, adql; maxrec = nothing)
    return withconfig(timeout = max(currenttimeout(), TIMEOUT)) do
        trymirrors(mirror -> query(tap(mirror), adql; maxrec), keck.mirrors)
    end
end

# The parts of a query

function instrumentname(name::Union{AbstractString,Symbol})
    instrument = lowercase(strip(String(name)))
    instrument = startswith(instrument, "koa_") ? instrument[5:end] : instrument
    instrument in INSTRUMENTS && return String(instrument)
    throw(InvalidQuery("not an instrument of the Keck archive: $(repr(String(name))); " *
                       "they are $(join(INSTRUMENTS, ", "))"))
end

instrumentname(::Nothing) = throw(InvalidQuery(
    "name an instrument, as in instrument = \"hires\": $(join(INSTRUMENTS, ", "))"))
instrumentname(name) = throw(InvalidQuery("not the name of an instrument: $(repr(name))"))

# The columns to select: the usual ones of the instrument, those asked for, or every one.
function selection(asked, instrument)
    asked === :usual && return join(setdiff(USUAL, get(LACKING, instrument, String[])), ", ")
    asked === :all && return "*"
    wanted = asked isa Union{AbstractString,Symbol} ? (asked,) : asked
    chosen = String[VO.columnname(c) for c in wanted]
    isempty(chosen) && throw(InvalidQuery("name the columns, or ask for :usual or :all"))
    return join(unique!(chosen), ", ")
end

day(date::Date) = date
function day(text::AbstractString)
    occursin(r"^\d{4}-\d{2}-\d{2}$", text) && return try
        Date(text)
    catch err
        err isa ArgumentError || rethrow()
        throw(InvalidQuery("there is no day $(repr(String(text)))"))
    end
    throw(InvalidQuery("a day is a Date or a text such as \"2020-01-31\", not $(repr(String(text)))"))
end
day(other) = throw(InvalidQuery("a day is a Date, not $(repr(other))"))

# The conditions on the time of a file: the days from the first to the last, in UT.
daterange(::Nothing) = String[]
daterange(date::Union{Date,AbstractString}) = daterange((date, date))
function daterange(range::Union{Tuple{Any,Any},AbstractVector})
    length(range) == 2 || throw(InvalidQuery("a range of days has two ends, not $(length(range))"))
    first_, last_ = day(range[1]), day(range[2])
    first_ <= last_ || throw(InvalidQuery("a range of days goes from the earlier to the later"))
    stamp(date) = "to_date($(VO.literal(Dates.format(date, "yyyy-mm-dd"))), 'yyyy-mm-dd')"
    return ["utdatetime >= $(stamp(first_))", "utdatetime < $(stamp(last_ + Day(1)))"]
end
daterange(other) = throw(InvalidQuery("not a day or a range of days: $(repr(other))"))

function select(asked, instrument, extra, where)
    columns = selection(asked, instrument)
    # `*` cannot stand with another column unless it says of which table it is.
    columns = isempty(extra) ? columns :
              columns == "*" ? "$extra, koa_$instrument.*" : "$extra, $columns"
    adql = "SELECT $columns FROM koa_$instrument"
    isempty(where) || (adql *= " WHERE " * join(where, " AND "))
    return adql
end

# Queries

"""
    query(keck::Keck, name; instrument, columns, filters, dates, maxrec) -> AstroQuery.Result

The files of an instrument whose position is within an arcminute of the object called `name`,
which is resolved with [`resolve`](@ref AstroQuery.resolve). For another radius, give one with
the name.

The other keywords are those of a query of a place.
"""
function AstroQuery.queryobject(keck::Keck, name::String; kw...)
    object = String(strip(name))
    isempty(object) && throw(InvalidQuery("the name of an object cannot be empty"))
    return AstroQuery.queryregion(keck, region(object; radius = RADIUS * u"°"); kw...)
end

"""
    query(keck::Keck, target; radius, instrument, columns, filters, dates, maxrec) -> AstroQuery.Result
    query(keck::Keck, target; width, height, instrument, kw...)

The files of an instrument whose position is in a circle or a rectangle around `target`, which
is an object name or coordinates, nearest first, with the column `dist`, the distance in
degrees from the middle of the place. The position of a file is where the telescope pointed,
not the whole of what the instrument saw.

- `instrument`: one of `"deimos"`, `"esi"`, `"guider"`, `"hires"`, `"kcwi"`, `"kpf"`,
  `"lris"`, `"lws"`, `"mosfire"`, `"nirc"`, `"nirc2"`, `"nires"`, `"nirspec"` and `"osiris"`.
  A query is of one instrument, so it has to be given.
- `columns`: the columns to select, a name or a list of names, `:usual`, the default, or
  `:all`, several hundred for most instruments. [`columns`](@ref AstroQuery.columns) lists
  them. The usual ones are `koaid`, `instrume`, `targname`, `koaimtyp` (`"object"` for what
  is not a calibration), `ra`, `dec`, `utdatetime` (UT), `elaptime` (seconds), `progpi`,
  `progtitl`, `semid`, `propint` (the months that the data are proprietary), `filehand`
  (what `download` asks for) and `filesize_mb`; `guider` has no `instrume`, and `lws` and
  `nirc` have no `filesize_mb`.
- `filters`: conditions that a row has to meet, each a column and what it may hold: a value,
  a list of values, a `(from, to)` pair of numbers for a range, or a comparison such as
  `>(600)`, e.g., `["koaimtyp" => "object", "elaptime" => >(600)]`.
- `dates`: a day, or the first and the last of a range of days, in UT, each a `Date` or a
  text such as `"2020-01-31"`.
- `maxrec`: the most rows that are asked for, the nearest ones. A result that was cut short
  is returned with a warning, and `istruncated` is then `true`.

```julia
query(Keck(), "M 31"; instrument = "hires", filters = "koaimtyp" => "object",
      dates = ("2000-01-01", "2010-12-31"))
```
"""
function AstroQuery.queryregion(keck::Keck, area::Union{Cone,Box}; instrument = nothing,
                                columns = :usual, filters = nothing, dates = nothing,
                                maxrec = nothing)
    name = instrumentname(instrument)
    centre = "$(rad2deg(area.center.ra)), $(rad2deg(area.center.dec))"
    distance = "DISTANCE(POINT('ICRS', ra, dec), POINT('ICRS', $centre)) AS dist"
    where = [VO.within(area); daterange(dates); VO.conditions(filters)]
    return ask(keck, select(columns, name, distance, where) * " ORDER BY dist"; maxrec)
end

"""
    query(keck::Keck; instrument, columns, filters, dates, maxrec) -> AstroQuery.Result

The files of an instrument wherever they are in the sky: all of them, or those that the
`filters` and `dates` allow, in no particular order. An instrument can have millions of
files, so a query needs `filters`, `dates`, or a `maxrec` that is not large.

```julia
query(Keck(); instrument = "hires", dates = "2020-01-31", filters = "koaimtyp" => "object")
```
"""
function AstroQuery.query(keck::Keck; instrument = nothing, columns = :usual, filters = nothing,
                          dates = nothing, maxrec = nothing)
    name = instrumentname(instrument)
    where = [daterange(dates); VO.conditions(filters)]
    isempty(where) && maxrec === nothing && throw(InvalidQuery(
        "the archive is too large to give all of an instrument; add filters, dates or maxrec"))
    return ask(keck, select(columns, name, "", where); maxrec)
end

"""
    columns(keck::Keck, instrument) -> AstroQuery.Result

The columns of the table of an instrument, with their `column`, `unit`, `ucd`, `datatype`
and `description`. Most of them are keywords of the headers of the files.
"""
function AstroQuery.columns(keck::Keck, instrument)
    name = instrumentname(instrument)
    adql = "SELECT column_name AS \"column\", unit AS \"unit\", ucd AS \"ucd\", " *
           "datatype AS \"datatype\", description AS \"description\" FROM TAP_SCHEMA.columns " *
           "WHERE table_name = $(VO.literal("koa_" * name)) ORDER BY column_index"
    return ask(keck, adql)
end

# Files

# The path of a file in the archive. It is the word of a server, or of the caller, so it is
# checked.
function checkfile(path::AbstractString)
    occursin(r"^(/[A-Za-z0-9_][A-Za-z0-9_.-]*)+\.fits(\.gz)?$", path) ||
        throw(InvalidQuery("not the path of a file of the Keck archive, such as the " *
                           "filehand of a result: $(repr(String(path)))"))
    return String(path)
end

checkfile(path) = throw(InvalidQuery("not the path of a file of the Keck archive: $(repr(path))"))

# The program answers with a short web page, or a note in JSON, and a status of success where
# it has no file to give. A FITS file starts with neither.
function refusal(path)
    head = String(map(Char, open(io -> read(io, 4096), path)))
    startswith(lstrip(head), ['<', '{']) || return nothing
    said = match(r"<b>Error:</b>\s*([^<]*)|\"msg\"\s*:\s*\"([^\"]*)\"", head)
    said === nothing && return "it sent something else"
    return String(strip(something(said[1], said[2])))
end

"""
    download(keck::Keck, filehand, path; overwrite, kw...) -> path

Download the file of the archive that a `filehand` of a result names into `path`. A file that
the archive does not give, such as one that is still proprietary, throws a
[`RemoteServiceError`](@ref AstroQuery.RemoteServiceError) with its reason, and nothing is
saved.

The other keywords are those of
[`download`](@ref Base.download(::AstroQuery.Request, ::AbstractString)): a file that is
there is kept, unless `overwrite` is true.
"""
function Base.download(keck::Keck, filehand::AbstractString, path::AbstractString;
                       overwrite::Bool = false, kw...)
    name = checkfile(filehand)
    path = String(path)
    !overwrite && isfile(path) && return path
    # What comes is looked at before it takes the place of a file.
    fresh = path * ".new"
    trymirrors(keck.files) do mirror
        request = Request("GET", mirror; query = ["filehand" => name])
        # The refusal is looked at here, to say why.
        download(request, fresh; kw..., overwrite = true, webpage = true)
        why = refusal(fresh)
        why === nothing && return
        rm(fresh)
        throw(RemoteServiceError(string(request.url), 200, "the archive gave no file: $why"))
    end
    mv(fresh, path; force = true)
    return path
end

"""
    download(keck::Keck, data, folder; kw...) -> paths

Download several files into `folder`, each under its own name: `data` is a result of a query
that has the column `filehand`, or a vector of such paths. What is listed twice is got once,
and two of one name are refused.
"""
function Base.download(keck::Keck, filehands::AbstractVector{<:AbstractString},
                       folder::AbstractString; kw...)
    wanted = unique(String[checkfile(f) for f in filehands])
    names = String[basename(f) for f in wanted]
    allunique(names) || throw(InvalidQuery(
        "several have one name; download them to paths of their own"))
    return String[download(keck, file, joinpath(folder, name); kw...)
                  for (file, name) in zip(wanted, names)]
end

function Base.download(keck::Keck, data::Result, folder::AbstractString; kw...)
    :filehand in propertynames(data) || throw(InvalidQuery(
        "the table has no column filehand, the paths of the files of the archive"))
    return download(keck, String[f for f in data.filehand if !ismissing(f)], folder; kw...)
end

end # module
