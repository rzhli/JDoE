# ---------------------------------------------------------------------------
# Add-In (.jdoeaddin) — a plugin bundle: a zip container with `addin.def`
# (`id="..."` / `name="..."`), `addin.jmpcust` (menu customisation XML whose
# actions point at `$ADDIN_HOME(id)/...`), script files and icons. Reading
# keeps every entry verbatim; `addin_commands` is a small regex view over
# the XML (*Inferred*; installing menus is P8).
# ---------------------------------------------------------------------------

"""
    AddIn(; id = "", name = "")

An add-in bundle. `files` maps every archive entry name to its bytes.
"""
mutable struct AddIn
    id::String
    name::String
    files::Dict{String, Vector{UInt8}}
end

AddIn(; id::AbstractString = "", name::AbstractString = "") =
    AddIn(String(id), String(name), Dict{String, Vector{UInt8}}())

"Entry names of `a`, sorted for stable output."
addin_files(a::AddIn) = sort!(collect(keys(a.files)))

function _addin_def(text::AbstractString)
    id = ""; name = ""
    for line in split(text, '\n')
        occursin('=', line) || continue
        k, v = split(line, '='; limit = 2)
        k = lowercase(strip(k))
        v = String(strip(v, ['"', '\r', '\n', ' ']))
        k == "id" && (id = v)
        k == "name" && (name = v)
    end
    return id, name
end

"Serialized definition text: the `id` and `name` lines."
addin_definition(a::AddIn) = "id=\"" * a.id * "\"\nname=\"" * a.name * "\""

"""
    load_addin(path) -> AddIn

Read a `.jdoeaddin` (or reference `.jmpaddin`) zip bundle.
"""
function load_addin(path::AbstractString)
    bytes = read(path)
    length(bytes) >= 2 && bytes[1] == 0x50 && bytes[2] == 0x4b ||
        throw(ArgumentError(basename(String(path)) * " is not a zip add-in bundle."))
    r = ZipArchives.ZipReader(bytes)
    files = Dict{String, Vector{UInt8}}()
    for n in collect(ZipArchives.zip_names(r))
        endswith(n, "/") && continue         # directory entries
        e = ZipArchives.zip_readentry(r, n)
        files[String(n)] = e isa Tuple ? e[1] : e
    end
    id, name = _addin_def(String(get(files, "addin.def", UInt8[])))
    return AddIn(id, name, files)
end

function _write_zip(path::AbstractString, entries)
    io = IOBuffer()
    w = ZipArchives.ZipWriter(io)
    for (name, data) in entries
        ZipArchives.zip_newfile(w, name)
        write(w, data)
    end
    close(w)
    return write(path, take!(io))
end

"""
    save_addin(addin, path) -> path

Write the add-in as a `.jdoeaddin` zip. The definition file is regenerated
from `id`/`name`; every other entry is stored verbatim.
"""
function save_addin(a::AddIn, path::AbstractString)
    entries = Pair{String, Vector{UInt8}}["addin.def" => Vector{UInt8}(addin_definition(a))]
    for n in addin_files(a)
        n == "addin.def" && continue
        push!(entries, n => a.files[n])
    end
    _write_zip(path, entries)
    return String(path)
end

"""
    addin_commands(addin) -> Vector{Tuple{String, String, String}}

Menu commands of the add-in as `(name, caption, action)` triples, read from
`addin.jmpcust` (*Inferred* view; installing the menus is P8).
"""
function addin_commands(a::AddIn)
    xml = String(get(a.files, "addin.jmpcust", UInt8[]))
    out = Tuple{String, String, String}[]
    pat = r"<jm:name>([^<]*)</jm:name>\s*<jm:caption>([^<]*)</jm:caption>\s*<jm:action[^>]*>([^<]*)</jm:action>"
    for m in eachmatch(pat, xml)
        push!(out, (String(m.captures[1]), String(m.captures[2]), String(m.captures[3])))
    end
    return out
end
