# ---------------------------------------------------------------------------
# Notebook (.jdoenb) — a linear script/text/report notebook. The reference
# install ships no `.jmpnb` sample, so this format is *Inferred*: one
# `Notebook( "title", Block( kind, "source", "output" ), ... )` call.
# Script blocks run through `run_script` in one shared environment
# (`run_all!`); report blocks hold a frozen rendered output.
# ---------------------------------------------------------------------------

"""
    NotebookBlock(kind, source, output)

One notebook block. `kind` is `:script`, `:text` or `:report`.
"""
mutable struct NotebookBlock
    kind::Symbol
    source::String
    output::String
end

Base.:(==)(a::NotebookBlock, b::NotebookBlock) =
    a.kind == b.kind && a.source == b.source && a.output == b.output

mutable struct Notebook
    title::String
    blocks::Vector{NotebookBlock}
end

Notebook(; title::AbstractString = "Notebook") =
    Notebook(String(title), NotebookBlock[])

"""
    add_block!(notebook, kind, source = ""; output = "") -> notebook

Append a block (`:script`, `:text` or `:report`).
"""
function add_block!(nb::Notebook, kind::Symbol, source::AbstractString = "";
                    output::AbstractString = "")
    push!(nb.blocks, NotebookBlock(kind, String(source), String(output)))
    return nb
end

"""
    run_all!(notebook; env = ScriptEnv(), table = nothing) -> notebook

Run every `:script` block through `run_script` in one shared `env` and store
each block's rendered output (values are rendered with `render_text` for
reports and `string` otherwise).
"""
function run_all!(nb::Notebook; env::ScriptEnv = ScriptEnv(), table = nothing)
    for b in nb.blocks
        b.kind === :script || continue
        vals = table === nothing ? run_script(b.source; env = env) :
                                   run_script(b.source; env = env, table = table)
        io = IOBuffer()
        for v in vals
            v === nothing && continue
            println(io, v isa AnalysisReport ? render_text(v) : string(v))
        end
        b.output = strip(String(take!(io)))
    end
    return nb
end

"""
    notebook_script(notebook) -> String

The concatenated `:script` blocks, as one runnable script.
"""
function notebook_script(nb::Notebook)
    io = IOBuffer()
    println(io, _doc_header("notebook script"))
    for b in nb.blocks
        b.kind === :script || continue
        println(io, b.source)
    end
    return String(take!(io))
end

"""
    notebook_text(notebook) -> String

The notebook as document text (header line + one `Notebook( ... )` call).
"""
function notebook_text(nb::Notebook)
    io = IOBuffer()
    println(io, _doc_header("notebook"))
    print(io, "Notebook( ", JDoEScript.script_string(nb.title))
    for b in nb.blocks
        print(io, ",\n\tBlock( ", String(b.kind), ", ", JDoEScript.script_string(b.source))
        isempty(b.output) || print(io, ", ", JDoEScript.script_string(b.output))
        print(io, " )")
    end
    print(io, "\n)\n")
    return String(take!(io))
end

"""
    notebook_from_text(text) -> Notebook

Parse notebook document text (a file written by `save_notebook`).
"""
function notebook_from_text(text::AbstractString)
    root, src, spans = _parse_doc(text)
    _whead(root) === :notebook ||
        throw(ArgumentError("Not a notebook document (expected Notebook( ... ))."))
    args = _cargs(root)
    isempty(args) && throw(ArgumentError("Notebook( ... ) needs a title."))
    nb = Notebook(; title = _strval(args[1]))
    for a in args[2:end]
        _whead(a) === :block || continue
        add_block!(nb, _nbkind(_arg_at(a, 1)), _strval(_arg_at(a, 2));
                   output = _strval(_arg_at(a, 3)))
    end
    return nb
end

function _nbkind(x)
    x isa Symbol && return _symkey(x)
    x isa AbstractString || return :text
    k = lowercase(strip(String(x)))
    return Symbol(k in ("script", "text", "report") ? k : "text")
end

"""
    save_notebook(notebook, path) -> path

Write the notebook as `.jdoenb` text.
"""
function save_notebook(nb::Notebook, path::AbstractString)
    open(path, "w") do io
        print(io, notebook_text(nb))
    end
    return String(path)
end

"""
    load_notebook(path) -> Notebook

Read a `.jdoenb` file.
"""
load_notebook(path::AbstractString) = notebook_from_text(_read_doc_text(path))
