# Build the desktop dependency system image: the registry packages the QingFeng
# packages load plus the vendored JlrsCore bridge, at the versions of the root
# Manifest. The QingFeng packages themselves are not included, so editing their
# sources never leaves the application on old code or forces a sysimage rebuild.
#
#   julia --project=scripts/sysimage scripts/sysimage/build.jl ROOT OUTPUT.so
import Pkg
Pkg.instantiate()
using PackageCompiler, TOML

root, output = abspath(ARGS[1]), abspath(ARGS[2])
manifest = TOML.parsefile(joinpath(root, "Manifest.toml"))
project = TOML.parsefile(joinpath(root, "Project.toml"))

# Exclude QingFeng's own packages, but keep vendored JlrsCore so jlrs does not
# load or compile it on every launch.
local_names = Set{String}(keys(get(project, "sources", Dict())))
delete!(local_names, "JlrsCore")
directories = [root; filter(isdir, readdir(joinpath(root, "packages"); join = true))]
wanted = Set{String}()
for directory in directories
    file = joinpath(directory, "Project.toml")
    isfile(file) || continue
    package = TOML.parsefile(file)
    push!(local_names, package["name"])
    union!(wanted, keys(get(package, "deps", Dict())))
end
setdiff!(wanted, local_names)
# Keep Turing lazy-loaded on demand: its 130+ SciML/DynamicPPL/ForwardDiff
# transitive packages bloat the image and risk OOM during PackageCompiler linking.
delete!(wanted, "Turing")

uuids = Dict{String,String}()
for name in wanted
    entries = get(manifest["deps"], name, nothing)
    entries === nothing && error("$name is a dependency but is missing from Manifest.toml")
    uuids[name] = only(entries)["uuid"]
end

# PackageCompiler only accepts direct dependencies of the project it compiles,
# so give it a project that names them and reuses the resolved versions.
build = mktempdir(; prefix = "qingfeng-sysimage-")
for entries in values(manifest["deps"]), entry in entries
    haskey(entry, "path") && (entry["path"] = normpath(joinpath(root, entry["path"])))
end
open(io -> TOML.print(io, Dict("deps" => uuids); sorted = true), joinpath(build, "Project.toml"), "w")
open(io -> TOML.print(io, manifest; sorted = true), joinpath(build, "Manifest.toml"), "w")

packages = sort!(collect(wanted))
compress = PackageCompiler.supports_sysimage_compression()
println("System image packages (", length(packages), ", compress=", compress, "): ", join(packages, ", "))
mkpath(dirname(output))
temporary = output * ".building"
try
    # Nothing is imported into Main: the application loads what it needs.
    create_sysimage(packages; sysimage_path = temporary, project = build,
        instantiate = false, import_into_main = false, compress_sysimage = compress)
    strip_cmd = Sys.which("strip")
    if strip_cmd !== nothing && Sys.islinux()
        try
            run(`$strip_cmd --strip-debug $temporary`)
        catch err
            @warn "strip --strip-debug skipped" exception = err
        end
    end
    mv(temporary, output; force = true)
finally
    rm(temporary; force = true)
    rm(build; recursive = true, force = true)
end
println("Wrote ", output, " (", round(filesize(output) / 2^20; digits = 1), " MiB)")
