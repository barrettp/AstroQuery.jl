# Downloads and mirrors

This is for writing a service client.

## Downloads to files

```@docs
Base.download(::AstroQuery.Request, ::AbstractString)
```

A download is taken up where it stopped after an error, a timeout or an interrupt. After an
interrupt, such as Ctrl-C, the block that was arriving is asked for again. Checksums are not
verified; only the size is.

## Mirrors

```@docs
AstroQuery.fastestmirror
AstroQuery.trymirrors
```
