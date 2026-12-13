using AstroQuery
using Documenter

DocMeta.setdocmeta!(AstroQuery, :DocTestSetup, :(using AstroQuery); recursive = true)

makedocs(;
    modules = [AstroQuery],
    checkdocs = :exports,
    authors = "Paul Barrett and contributors",
    sitename = "AstroQuery.jl",
    format = Documenter.HTML(; edit_link = "main"),
    pages = [
        "Home" => "index.md",
        "Services" => "services.md",
        "Design" => "design.md",
        "Errors and settings" => "errors.md",
        "Cache" => "cache.md",
        "Developer notes" => ["Making requests" => "requests.md",
                              "Downloads and mirrors" => "files.md", "Transport" => "transport.md",
                              "Testing" => "testing.md"],
    ],
)
