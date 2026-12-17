# The clients use no name of AstroQuery that AstroQuery does not offer, so that any of them
# could be a package of its own.

# The names of AstroQuery that a source file uses, with the module of each.
function usednames(path)
    used = Tuple{Module,Symbol}[]
    modules = Dict(:AstroQuery => AstroQuery, :VO => AstroQuery.VO,
                   :VOTable => AstroQuery.VOTable)
    function visit(e::Expr)
        if e.head === :. && length(e.args) == 2 && haskey(modules, e.args[1]) &&
                e.args[2] isa QuoteNode
            push!(used, (modules[e.args[1]], e.args[2].value))
        elseif e.head === :using && e.args[1] isa Expr && e.args[1].head === :(:)
            from, names... = e.args[1].args
            last(from.args) === :AstroQuery &&
                append!(used, [(AstroQuery, only(n.args)) for n in names])
        end
        foreach(visit, e.args)
    end
    visit(_) = nothing
    visit(Meta.parseall(read(path, String)))
    return used
end

if isdefined(Base, :ispublic)
    @testset "$client" for client in ("simbad.jl", "vizier.jl", "mast.jl",
                                      "heasarc.jl", "gaia.jl", "ned.jl", "irsa.jl", "nrao.jl",
                                      "casda.jl", "alma.jl", "eso.jl", "sdss.jl", "exoplanets.jl", "esa.jl", "skyview.jl", "cadc.jl", "horizons.jl",
                                      "sbdb.jl", "svo.jl", "noirlab.jl", "cds.jl", "dust.jl",
                                      "lines.jl", "keck.jl", "mpc.jl", "lco.jl", "lamda.jl", "nist.jl", "images.jl", "imcce.jl",
                                      "esasky.jl", "datalab.jl", "most.jl")
        # A client may be in several files.
        files = client == "mast.jl" ? [client, "missions.jl", "cutouts.jl"] : [client]
        used = mapreduce(vcat, files) do file
            usednames(joinpath(@__DIR__, "..", "..", "src", "clients", file))
        end
        @test length(used) > 10
        @test [name for (m, name) in used if !Base.ispublic(m, name)] == []
    end
end
