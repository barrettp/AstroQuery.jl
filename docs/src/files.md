# Downloads and mirrors

This is for writing a service client.

## Downloads to files

```@docs
Base.download(::AstroQuery.Request, ::AbstractString)
```

A download is taken up where it stopped after an error, a timeout or an interrupt. After an
interrupt, such as Ctrl-C, the block that was arriving is asked for again. Checksums are not
verified; only the size is, and that the file is not a web page sent in its place. When a
[DataLink](vo.md) row says that a product is HTML, download it with `webpage = true`.

## Mirrors

```@docs
AstroQuery.fastestmirror
AstroQuery.trymirrors
AstroQuery.readcsv
AstroQuery.readjson
AstroQuery.Mirrors
AstroQuery.preferred
```
