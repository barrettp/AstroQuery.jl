# SkyView

[SkyView](https://skyview.gsfc.nasa.gov/) of the HEASARC makes images of the sky. It holds
some 220 surveys, from gamma rays to radio waves, and cuts an image of any place and size out
of one, or out of many, resampled to the pixels that are asked for. The client,
[`SkyView`](@ref AstroQuery.SkyView), is part of AstroQuery. It lists the surveys, writes
down the addresses of the images and downloads them as FITS files.

```julia
using AstroQuery, Unitful

sky = SkyView()
```

## The surveys

[`catalogs`](@ref AstroQuery.catalogs) lists them with the group that the SkyView query form
puts them in, which says the band: `"Optical:DSS"`, `"IR: 2MASS"`, `"Radio: GHz"` and so on.
The `catalog` is the name to ask an image by. Find one by words, which have to be in the name
or the group, whatever the case, or by the group:

```julia
catalogs(sky)                              # all of them
catalogs(sky; words = "2MASS")             # 2MASS-J, 2MASS-H and 2MASS-K
catalogs(sky; group = "optical", words = "DSS")
```

The names are exactly as the form has them, with their spaces: `"IRIS  12"` has two.

## The addresses of images

[`imagelist`](@ref AstroQuery.imagelist) writes down the addresses of images, one for each
survey, and fetches nothing. The target is an object name, which is resolved, or coordinates.
The image is a rectangle around it, given by a `width` and a `height`, or a square that holds
the circle of a `radius`. Without a size it is a square of 0.2°. The pixels along a side are
300, and `pixels` sets another number. A rectangle has as many pixels along its width as along
its height, so its pixels are not square:

```julia
data = imagelist(sky, "M 51"; survey = ["DSS", "2MASS-J"], radius = 0.1u"°")
data = imagelist(sky, "M 51"; survey = "DSS2 Red", width = 0.3u"°", height = 0.2u"°", pixels = 600)
data.access_url
```

The table has the `survey`, the address as `access_url`, the `ra`, `dec`, `width` and
`height` of the image in degrees and the `pixels`. SkyView takes the position as J2000.

## Downloading them

SkyView makes the image when it is asked for it, so the server can take a while for a large
one, and the client waits up to five minutes. [`download`](@ref Base.download(::AstroQuery.SkyView, ::AbstractString, ::AbstractString))
saves one image into a path, or all of a result into a folder, each as a FITS file named for
its survey:

```julia
download(sky, data.access_url[1], "m51-dss.fits")
paths = download(sky, data, "m51")         # m51/DSS.fits, m51/2MASS-J.fits
```

Two images of one survey cannot go into one folder, as they would have one name: download them
one by one into paths of your own. Mind the size: an image of 10000 pixels on a side is 400 MB.
SkyView does not say when it has no image. For a place that a survey does not cover, and for a
name that is not a survey, it sends a FITS file of one pixel with a note in its header. The
client notices this: no file is left, and the error is a
[`RemoteServiceError`](@ref AstroQuery.RemoteServiceError). A page in place of an image is
refused in the same way.

## Settings

The address of SkyView is the one that `servers("skyview")` lists. Choose another with
`SkyView(; mirrors = ...)`, or for good with the preference `skyview`.

## Not there yet

The other things that the SkyView form does: the catalogues that it overlays on an image, the
projections, samplers and scalings, other coordinate systems, and the images in other formats
than FITS. Reading an image into an array waits for the FITS reader of AstroQuery.

## Reference

```@docs
AstroQuery.SkyView
AstroQuery.catalogs(::AstroQuery.SkyView)
AstroQuery.imagelist(::AstroQuery.SkyView, ::Any)
Base.download(::AstroQuery.SkyView, ::AbstractString, ::AbstractString)
Base.download(::AstroQuery.SkyView, ::AstroQuery.Result, ::AbstractString)
```
