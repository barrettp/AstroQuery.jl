# MOST

[MOST](https://irsa.ipac.caltech.edu/applications/MOST/), the Moving Object Search Tool of
IRSA, finds the images that covered a body of the Solar System, where the body was when they
were taken. It computes the orbit of the body, with the elements that JPL Horizons gives for
the time, and searches the archives of WISE and NEOWISE, 2MASS, Spitzer, PTF, ZTF, SOFIA and
SPHEREx. It is a tool of "precovery": to find out whether a body that was discovered lately
was already on images of years ago. Its client, [`Most`](@ref AstroQuery.Most), is part of
AstroQuery.

## Which dataset

[`catalogs`](@ref) lists the datasets that MOST searches, with the first and last day that
each covers:

```julia
using AstroQuery, Dates, Unitful

most = Most()
catalogs(most)
```

The list is written in AstroQuery, from the form of MOST, which has no query for it; a name
that MOST does not know throws [`InvalidQuery`](@ref AstroQuery.InvalidQuery). WISE has
`wise_merge` for all its phases, and one dataset for each phase and year of NEOWISE-R.

## Images of a body

`query` takes the name or the number of a body, the dataset, and the times to look at. The
answer is a table of the images that covered the body, one row for each:

```julia
found = query(most, "Victoria"; catalog = "wise_merge",
              start = Date(2014, 5, 1), stop = Date(2014, 5, 30))
found.date_obs, found.dist_ctr
```

The table gives where the body was, `ra_obj` and `dec_obj` in degrees, its distance from the
Sun `sun_dist` and the Earth `geo_dist` in au, its distance `dist_ctr` from the middle of the
image in degrees, the phase angle and the magnitude `vmag`, then the metadata of each image
as the archive has it: the corners `ra1`, `dec1` to `ra4`, `dec4`, the time `mjd_obs`, and for
WISE the `band`, the `scan_id` and the `frame_num`. They are different for each dataset. A body
that no image covered gives a table without rows.

Without `start` and `stop` MOST searches all the time of the dataset, which can take long, so
give them, as `DateTime`, `Date`, Julian dates or texts such as `"2014-05-01"`, in UTC.

A name goes to JPL Horizons. When it is ambiguous, `"Ceres"` for instance, MOST says which
bodies it could be, and `query` throws a [`ResolveError`](@ref AstroQuery.ResolveError) with
that list; use the number, or a suffix: `"Europa:SAT"` or `"Europa:AST"`, or `"899:NID"` for
the body of the NAIF system with that number, which is Neptune.

MOST works from the places of the body at a `step`, a quarter of a day by default, and an
image that the body crosses in less than that can be missed. A smaller step is more exact and
takes longer. A step is a number of days, a `Day`, `Hour` or `Minute`, or a time with a unit:

```julia
query(most, "Gaspra"; catalog = "2mass", start = "2000-02-01", stop = "2000-02-28",
      step = 6u"hr")
```

## The path of the body

[`ephemeris`](@ref) gives the places that MOST worked from, as it sees the body from the
telescope of a dataset: the Julian date `JD`, the `Date`, the position `RA_obs` and `Dec_obs` in
degrees, the distances, the phase angle and the magnitude:

```julia
ephemeris(most, "Victoria"; catalog = "wise_merge", start = Date(2014, 5, 1),
          stop = Date(2014, 5, 3), step = Hour(12))
```

For the ephemeris of a body as an observer sees it, see [Miriade](imcce.md).

## Settings

Choose other addresses with `Most(mirrors = ...)`, or for good with the preference `most`.
The answers are [cached](cache.md). A search can take a minute or more over a long time, so
the timeout for it is at least two minutes.

## Not there yet

The orbital elements of a body of your own, which MOST takes in place of a name, the images
themselves, which the table gives the metadata of, and the other formats of MOST: its tables
for the display of the images of IRSA, and the tarballs of images and regions.

## Reference

```@docs
AstroQuery.Most
AstroQuery.query(::AstroQuery.Most, ::Union{AbstractString,Integer})
AstroQuery.ephemeris(::AstroQuery.Most, ::Union{AbstractString,Integer})
AstroQuery.catalogs(::AstroQuery.Most)
```
