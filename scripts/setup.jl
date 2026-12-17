# One-time setup for the QingFeng environment.
#
# Julia >= 1.11 resolves the sibling packages automatically through the
# `[sources]` table in Project.toml. On Julia 1.10 (which ignores that table)
# this script registers them with `Pkg.develop` instead. Either way it then
# instantiates and precompiles the full dependency set.
using Pkg
root = normpath(joinpath(@__DIR__, ".."))
Pkg.activate(root)
if VERSION < v"1.11"
    for pkg in ("QFCore", "QFData", "QFStats", "QFPlatforms", "QFScript")
        Pkg.develop(path = joinpath(root, "packages", pkg))
    end
end
Pkg.instantiate()
Pkg.precompile()
println("\nSetup complete. Start QingFeng with:  julia scripts/run.jl")
