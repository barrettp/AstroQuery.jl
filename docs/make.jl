using AstroQuery
using AstroQuerySimbad
using Documenter

DocMeta.setdocmeta!(AstroQuery, :DocTestSetup, :(using AstroQuery); recursive = true)

makedocs(;
    modules = [AstroQuery, AstroQuerySimbad],
    checkdocs = :exports,
    authors = "Paul Barrett and contributors",
    sitename = "AstroQuery.jl",
    format = Documenter.HTML(; edit_link = "main"),
    pages = [
        "Home" => "index.md",
        "Services" => ["Overview" => "services.md", "Server addresses" => "servers.md",
                       "SIMBAD" => "simbad.md"],
        "Design" => "design.md",
        "Names, coordinates and queries" => "queries.md",
        "Virtual Observatory" => "vo.md",
        "Errors and settings" => "errors.md",
        "Cache" => "cache.md",
        "Developer notes" => ["Service clients" => "clients.md",
                              "Making requests" => "requests.md",
                              "Downloads and mirrors" => "files.md", "Transport" => "transport.md",
                              "Testing" => "testing.md"],
    ],
)
