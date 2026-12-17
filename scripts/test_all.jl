# Run every package's test suite from the root environment.
#
# Julia >= 1.11 resolves the sibling packages through the `[sources]` table
# in Project.toml, so we only `Pkg.develop` when that table is unavailable
# (Julia 1.10). Calling `develop` unconditionally rewrites `[sources]` with
# absolute paths, which breaks the project on any other machine.
#
# `Pkg.resolve()` runs first: when a sibling package gains a dependency in
# its own Project.toml, the root Manifest keeps the old dependency list and
# `using QingFeng` fails at the root even though every per-package `Pkg.test`
# (which builds its own sandbox) stays green. The smoke load below turns
# that otherwise silent precompile failure into a hard error.
using Pkg

root = normpath(joinpath(@__DIR__, ".."))
Pkg.activate(root)

const SIBLINGS = ("QFCore", "QFData", "QFStats", "QFPlatforms", "QFGraph", "QFScript", "QFDoc", "QFConnectors")

if VERSION < v"1.11"
    for pkg in SIBLINGS
        Pkg.develop(path = joinpath(root, "packages", pkg))
    end
end
Pkg.resolve()
Pkg.instantiate()

println("\n=== root smoke load ===")
run(`$(Base.julia_cmd()) --project=$root -e 'using QingFeng; println("root environment loads QingFeng")'`)
println("\n=== fresh-process desktop startup ===")
run(`$(Base.julia_cmd()) --startup-file=no --project=$root $(joinpath(root, "test", "startup.jl"))`)

failed = String[]
for pkg in (SIBLINGS..., "QingFeng")
    println("\n=== testing ", pkg, " ===")
    try
        Pkg.test(pkg)
    catch err
        push!(failed, pkg)
        println("FAILED: ", sprint(showerror, err))
    end
end

isempty(failed) || error("Failed test suites: $(join(failed, ", "))")
println("\nAll package suites passed.")
