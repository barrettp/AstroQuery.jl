using AstroQuery
using Documenter

DocMeta.setdocmeta!(AstroQuery, :DocTestSetup, :(using AstroQuery); recursive = true)

makedocs(;
    modules = [AstroQuery],
    checkdocs = :exports,
    authors = "Paul Barrett and contributors",
    sitename = "AstroQuery.jl",
    format = Documenter.HTML(; edit_link = "main",
                             canonical = "https://barrettp.github.io/AstroQuery.jl"),
    pages = [
        "Home" => "index.md",
        "Services" => ["Overview" => "services.md", "Server addresses" => "servers.md",
                       "SIMBAD" => "simbad.md", "VizieR" => "vizier.md",
                       "MAST" => "mast.md", "HEASARC" => "heasarc.md", "Gaia" => "gaia.md",
                       "NED" => "ned.md", "IRSA" => "irsa.md", "NRAO" => "nrao.md",
                       "CASDA" => "casda.md", "ALMA" => "alma.md", "ESO" => "eso.md", "SDSS" => "sdss.md", "Exoplanet Archive" => "exoplanets.md", "ESA" => "esa.md", "SkyView" => "skyview.md", "CADC" => "cadc.md", "JPL Horizons" => "horizons.md", "JPL SBDB" => "sbdb.md", "SVO filters" => "svo.md", "NOIRLab" => "noirlab.md", "CDS" => "cds.md", "Dust maps" => "dust.md", "Spectral lines" => "lines.md", "Keck" => "keck.md", "Minor Planet Center" => "mpc.md", "Las Cumbres" => "lco.md", "LAMDA" => "lamda.md", "NIST" => "nist.md", "IRSA images" => "images.md", "ESASky" => "esasky.md", "IMCCE" => "imcce.md", "Data Lab" => "datalab.md", "MOST" => "most.md"],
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

# Publishes to the gh-pages branch, from a push to main or a release tag. It does nothing
# for a pull request or a local build.
deploydocs(; repo = "github.com/barrettp/AstroQuery.jl", devbranch = "main")
