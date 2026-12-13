using AstroQuery
using Documenter

DocMeta.setdocmeta!(AstroQuery, :DocTestSetup, :(using AstroQuery); recursive = true)

makedocs(;
    modules = [AstroQuery],
    authors = "Paul Barrett and contributors",
    sitename = "AstroQuery.jl",
    format = Documenter.HTML(; edit_link = "main"),
    pages = [
        "Home" => "index.md",
        "Services" => "services.md",
        "Design" => "design.md",
        "Developer notes" => ["Transport" => "transport.md", "Testing" => "testing.md"],
    ],
)
