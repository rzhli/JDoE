# ---------------------------------------------------------------------------
# Project (.jdoeprj) — tables plus a window layout.
#
# Observed grammar (`Samples/Projects/Pizza.jmpprj`):
#   /* header */
#   New Project(
#       Run Script( Open( "path", Set Window ID( "uuid" ) ); ... ),
#       Set Layout( H Splitter Box( <<Set Sizes( {0.48, 0.52} ),
#           V Splitter Box( ... ), Tab Box( <<Dockable(),
#               Tab Page Box( Title( "..." ), Window ID( "..." ) ) ... ) ) )
#   )
# Tables are referenced by path (not embedded); `Run Script` statements that
# are not `Open(...)` are kept verbatim for lossless round trips.
# ---------------------------------------------------------------------------

struct ProjectTable
    name::String
    path::String
    window_id::String
end

abstract type ProjectLayout end

struct TabPageBox <: ProjectLayout
    title::String
    window_id::String
end

struct TabBox <: ProjectLayout
    pages::Vector{TabPageBox}
    dockable::Bool
end

TabBox(pages::Vector{TabPageBox}; dockable::Bool = true) = TabBox(pages, dockable)

struct SplitterBox <: ProjectLayout
    orientation::Symbol              # :horizontal (H Splitter Box) | :vertical
    sizes::Vector{Float64}
    children::Vector{ProjectLayout}
end

SplitterBox(orientation::Symbol, children::Vector{ProjectLayout}; sizes = Float64[]) =
    SplitterBox(orientation, Float64[Float64(s) for s in sizes], children)

"A layout box outside the modeled subset, kept as re-parseable text."
struct OpaqueLayout <: ProjectLayout
    text::String
end

# Structural equality: the Julia default for structs is identity-based, which
# would make a parsed project never equal the original.
Base.:(==)(a::ProjectTable, b::ProjectTable) =
    a.name == b.name && a.path == b.path && a.window_id == b.window_id
Base.:(==)(a::TabPageBox, b::TabPageBox) = a.title == b.title && a.window_id == b.window_id
Base.:(==)(a::TabBox, b::TabBox) = a.pages == b.pages && a.dockable == b.dockable
Base.:(==)(a::SplitterBox, b::SplitterBox) =
    a.orientation == b.orientation && a.sizes == b.sizes && a.children == b.children
Base.:(==)(a::OpaqueLayout, b::OpaqueLayout) = a.text == b.text

mutable struct Project
    name::String
    tables::Vector{ProjectTable}
    layout::Union{Nothing,ProjectLayout}
    extra_script::Vector{String}     # Run Script statements that are not Open(...)
    extra_project::Vector{String}    # other top-level New Project( ... ) arguments
end

Project(; name::AbstractString = "Project") =
    Project(String(name), ProjectTable[], nothing, String[], String[])

"""
    add_table!(p, path; name, window_id) -> p

Register a table reference; `window_id` defaults to a fresh UUID like the
reference's `Set Window ID( ... )`.
"""
function add_table!(p::Project, path::AbstractString;
                    name::AbstractString = _table_name(path),
                    window_id::AbstractString = string(uuid4()))
    push!(p.tables, ProjectTable(String(name), String(path), String(window_id)))
    return p
end

_table_name(path::AbstractString) = splitext(basename(String(path)))[1]

# Writer ----------------------------------------------------------------------

function _layout_text(l::TabPageBox, ind::Int)
    pad = "\t"^ind
    return "$pad Tab Page Box(\n$pad\tTitle( $(JDoEScript.script_string(l.title)) ),\n" *
           "$pad\tWindow ID( $(JDoEScript.script_string(l.window_id)) )\n$pad)"
end

function _layout_text(l::TabBox, ind::Int)
    pad = "\t"^ind
    inner = join((_layout_text(page, ind + 1) for page in l.pages), ",\n")
    head = l.dockable ? "$pad Tab Box(\n$pad\t<<Dockable(),\n" : "$pad Tab Box(\n"
    return head * inner * "\n$pad)"
end

function _layout_text(l::SplitterBox, ind::Int)
    pad = "\t"^ind
    name = l.orientation === :horizontal ? "H Splitter Box" : "V Splitter Box"
    first = isempty(l.sizes) ? "" :
        "<<Set Sizes( {" * join((string(s) for s in l.sizes), ", ") * "} ),\n"
    inner = join((_layout_text(c, ind + 1) for c in l.children), ",\n")
    return "$pad $name(\n$pad\t$first$inner\n$pad)"
end

_layout_text(l::OpaqueLayout, ind::Int) = "\t"^ind * " " * l.text

"""
    project_script(p) -> String

The project as document text, in the observed
`New Project( Run Script( ... ), Set Layout( ... ) )` shape.
"""
function project_script(p::Project)
    openlines = ["\t\tOpen( $(JDoEScript.script_string(t.path)), Set Window ID( $(JDoEScript.script_string(t.window_id)) ) );"
                 for t in p.tables]
    append!(openlines, ("\t\t" * s for s in p.extra_script))
    script = isempty(openlines) ? "\t\t\n" : join(openlines, "\n") * "\n"
    layout = p.layout === nothing ? "\t\t" : _layout_text(p.layout, 2)
    extras = join(("\t" * s * ",\n" for s in p.extra_project), "")
    return _doc_header("project") * "\nNew Project(\n\tRun Script(\n" * script *
           "\t),\n" * extras * "\tSet Layout(\n" * layout * "\n\t)\n)\n"
end

"""
    save_project(p, path) -> path

Write the project as `.jdoeprj` text.
"""
function save_project(p::Project, path::AbstractString)
    open(path, "w") do io
        print(io, project_script(p))
    end
    return String(path)
end

# Reader ----------------------------------------------------------------------

function _project_sizes(call)
    for a in _cargs(call)
        m = a isa Expr && a.head === :message ? a.args[1] : nothing
        m === nothing || _chead(m) === :setsizes || continue
        lst = _arg_at(m, 1)
        lst isa Expr && lst.head === :list || continue
        out = Float64[]
        for v in lst.args
            v isa Real && push!(out, Float64(v))
        end
        return out
    end
    return Float64[]
end

function _project_layout(call, src::String, spans)::ProjectLayout
    h = _chead(call)
    if h === :hsplitterbox || h === :vsplitterbox
        sizes = _project_sizes(call)
        children = ProjectLayout[_project_layout(a, src, spans)
                                 for a in _cargs(call)
                                 if !(a isa Expr && a.head === :message) && _chead(a) !== :size]
        return SplitterBox(h === :hsplitterbox ? :horizontal : :vertical, sizes, children)
    elseif h === :tabbox
        pages = TabPageBox[]
        dockable = false
        for a in _cargs(call)
            if a isa Expr && a.head === :message
                _chead(a.args[1]) === :dockable && (dockable = true)
            elseif _chead(a) === :tabpagebox
                push!(pages, _tab_page(a))
            else
                throw(ArgumentError("Tab Box holds an unmodeled child: $(_node_text(a, src, spans))"))
            end
        end
        return TabBox(pages, dockable)
    elseif h === :tabpagebox
        return _tab_page(call)
    end
    return OpaqueLayout(_node_text(call, src, spans))
end

function _tab_page(call)
    title = ""
    wid = ""
    for a in _cargs(call)
        ch = _chead(a)
        ch === :title && (v = _arg_at(a, 1); v isa AbstractString && (title = String(v)))
        ch === :windowid && (v = _arg_at(a, 1); v isa AbstractString && (wid = String(v)))
    end
    return TabPageBox(title, wid)
end

"""
    project_from_text(text; name) -> Project

Parse project document text (the reference `.jmpprj` shape or a file written
by `save_project`).
"""
function project_from_text(text::AbstractString; name::AbstractString = "Project")
    root, src, spans = _parse_doc(text)
    _chead(root) === :newproject ||
        throw(ArgumentError("Not a project document (expected New Project( ... ))."))
    args = _cargs(root)
    p = Project(name = String(name))
    run = _first_call(args, :runscript)
    if run !== nothing
        for one in _cargs(run)
            for stmt in _stmt_list(one)
                if _chead(stmt) === :open
                    path = _arg_at(stmt, 1)
                    path isa AbstractString ||
                        throw(ArgumentError("Project Open( ... ) needs a path string."))
                    wid = ""
                    s = _first_call(_cargs(stmt), :setwindowid)
                    s !== nothing && (v = _arg_at(s, 1); v isa AbstractString && (wid = String(v)))
                    push!(p.tables, ProjectTable(_table_name(path), String(path), wid))
                else
                    push!(p.extra_script, _node_text(stmt, src, spans))
                end
            end
        end
    end
    lay = _first_call(args, :setlayout)
    if lay !== nothing
        kids = _cargs(lay)
        isempty(kids) || (p.layout = _project_layout(kids[1], src, spans))
    end
    for a in args
        h = _chead(a)
        (h === :runscript || h === :setlayout) && continue
        push!(p.extra_project, _node_text(a, src, spans))
    end
    return p
end

"""
    load_project(path; name) -> Project

Read a `.jdoeprj` file (or a reference `.jmpprj` project text).
"""
function load_project(path::AbstractString; name::AbstractString = _table_name(path))
    return project_from_text(_read_doc_text(path; zip_entry = "project.jsl"); name = name)
end
