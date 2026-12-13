# ---------------------------------------------------------------------------
# App (.jdoeapp) — application-builder source (reference `.jmpappsource`).
#
# The document is one `JMP App( ... )` call: header settings (`Set Name`,
# `Auto Launch`, ...), `Parameters`, `Tables( DataTable1 = GuiTable( Set
# Path( ... ), ... ) )`, `Thumbnail( New Image( Char To Blob( "base64" ) )
# )`, then the module tree (box assignments and `Initialize( ... )` blocks).
# Settings stay re-parseable text, the module tree is opaque text, and the
# thumbnail keeps its decoded bytes. Running apps is P8.
# ---------------------------------------------------------------------------

struct AppTable
    name::String
    kind::String
    props::Vector{Pair{String, String}}
end

Base.:(==)(a::AppTable, b::AppTable) =
    a.name == b.name && a.kind == b.kind && a.props == b.props

mutable struct AppSource
    name::String
    description::String
    settings::Vector{String}
    has_parameters::Bool
    parameters::String
    tables::Vector{AppTable}
    thumbnail::Vector{UInt8}
    body::Vector{String}
end

AppSource(; name::AbstractString = "", description::AbstractString = "",
          settings = String[], has_parameters::Bool = true,
          parameters::AbstractString = "", tables = AppTable[],
          thumbnail::AbstractVector{UInt8} = UInt8[], body = String[]) =
    AppSource(String(name), String(description), Vector{String}(settings),
              has_parameters, String(parameters), Vector{AppTable}(tables),
              Vector{UInt8}(thumbnail), Vector{String}(body))

const _APP_PROP_NAMES = Dict(:setpath => "Set Path", :setlabel => "Set Label",
                             :setlocation => "Set Location",
                             :setinvisible => "Set Invisible")

# every string leaf under `x` (resolving JSL `"a" || "b"` concatenations
# and plain argument lists); returns false on any non-string leaf
function _string_leaves(x, out::Vector{String})
    if x isa AbstractString
        push!(out, String(x))
        return true
    elseif x isa Expr && _chead(x) !== nothing
        ok = true
        for a in _cargs(x)
            ok &= _string_leaves(a, out)
        end
        return ok
    end
    return false
end

function _app_table(arg, src::String, spans)
    _chead(arg) === :assign && length(arg.args) == 3 ||
        throw(ArgumentError("App tables must be written `Name = GuiTable( ... )`."))
    name = String(arg.args[2])
    rhs = arg.args[3]
    h0 = _chead(rhs)
    kind = h0 === nothing ? "" : String(h0)
    props = Pair{String, String}[]
    for p in _cargs(rhs)
        h = _whead(p)
        h === nothing && continue
        key = haskey(_APP_PROP_NAMES, h) ? _APP_PROP_NAMES[h] : String(h)
        vals = String[_node_text(v, src, spans) for v in _cargs(p)]
        push!(props, key => join(vals, ", "))
    end
    return AppTable(name, kind, props)
end

function _app_table_text(t::AppTable)
    kind = t.kind == "guitable" ? "GuiTable" : t.kind
    return t.name * " = " * kind * "( " *
           join((k * "( " * v * " )" for (k, v) in t.props), ", ") * " )"
end

"""
    app_from_text(text) -> AppSource

Parse app document text (a reference `.jmpappsource` or a file written by
`save_app`).
"""
function app_from_text(text::AbstractString)
    root, src, spans = _parse_doc(text)
    _whead(root) === :jmpapp ||
        throw(ArgumentError("Not an app document (expected JMP App( ... ))."))
    a = AppSource()
    phase = :head
    for arg in _cargs(root)
        if arg isa Symbol
            key = _symkey(arg)
            if key === :parameters
                a.has_parameters = true
                phase = :tail
            elseif key === :tables || key === :thumbnail
                phase = :tail
            else
                phase === :head ? push!(a.settings, String(arg)) :
                                  push!(a.body, String(arg))
            end
            continue
        end
        h = _whead(arg)
        if h === :setname
            a.name = _strval(_arg_at(arg, 1))
        elseif h === :setdescription
            a.description = _strval(_arg_at(arg, 1))
        elseif h === :parameters
            a.has_parameters = true
            a.parameters = join((_node_text(v, src, spans) for v in _cargs(arg)), ", ")
            phase = :tail
        elseif h === :tables
            for t in _cargs(arg)
                push!(a.tables, _app_table(t, src, spans))
            end
            phase = :tail
        elseif h === :thumbnail
            for v in _cargs(arg)
                b = _find_call(v, :chartoblob)
                b === nothing && continue
                # the base64 may be cut into several arguments or glued
                # with the JSL string concatenation `||`
                # Char To Blob( "<data>", "base64compressed" ): only the
                # first argument is data
                leaves = String[]
                _string_leaves(_arg_at(b, 1), leaves) || continue
                isempty(leaves) && continue
                clean = filter(c -> isletter(c) || isdigit(c) || c == '+' ||
                                    c == '/' || c == '=', join(leaves))
                # the reference prefixes the base64 with one flag character
                length(clean) % 4 == 1 && (clean = chop(clean; head = 1))
                isempty(clean) || (a.thumbnail = base64decode(clean))
            end
            phase = :tail
        else
            phase === :head ? push!(a.settings, _node_text(arg, src, spans)) :
                              push!(a.body, _node_text(arg, src, spans))
        end
    end
    return a
end

"""
    app_text(app) -> String

The app source as document text (header line + one `JMP App( ... )` call).
"""
function app_text(a::AppSource)
    items = String[]
    push!(items, "Set Name( " * JDoEScript.script_string(a.name) * " )")
    isempty(a.description) ||
        push!(items, "Set Description( " * JDoEScript.script_string(a.description) * " )")
    append!(items, a.settings)
    push!(items, a.has_parameters && !isempty(a.parameters) ?
                 "Parameters( " * a.parameters * " )" : "Parameters")
    if isempty(a.tables)
        push!(items, "Tables")
    else
        push!(items, "Tables( " * join((_app_table_text(t) for t in a.tables), ", ") * " )")
    end
    isempty(a.thumbnail) ||
        push!(items, "Thumbnail( New Image( Char To Blob( " *
                     JDoEScript.script_string(base64encode(a.thumbnail)) * " ) ) )")
    append!(items, a.body)
    return _doc_header("app") * "\n" * "JMP App(\n\t" * join(items, ",\n\t") * "\n)\n"
end

# ---------------------------------------------------------------------------
# Dashboard templates (New Dashboard). Each is a single module: a main tab
# page holding splitters whose empty cells are `Placeholder`s. The two filter
# templates wrap the page in a data-filter context; their names are Inferred
# from the reference's selection-filter vocabulary.
# ---------------------------------------------------------------------------

struct DashboardTemplate
    key::Symbol
    name::String
    allocate::Vector{String}
    organize::Vector{String}
    dockable::Vector{String}
    root::String
end

const _DASHBOARD_TEMPLATES = DashboardTemplate[
    DashboardTemplate(Symbol("2x1"), "2x1 Dashboard",
        ["MainTabPage = Tab Page Box()", "Splitter1 = H Splitter Box()"],
        ["Placeholder( Splitter1 )", "Placeholder( Splitter1 )",
         "Reparent( MainTabPage( Splitter1 ) )"],
        ["Splitter1"], "MainTabPage"),
    DashboardTemplate(Symbol("2x2"), "2x2 Dashboard",
        ["MainTabPage = Tab Page Box()", "Splitter1 = H Splitter Box()",
         "Splitter2 = V Splitter Box()", "Splitter3 = V Splitter Box()"],
        ["Placeholder( Splitter3 )", "Placeholder( Splitter3 )",
         "Reparent( Splitter1( Splitter3 ) )",
         "Placeholder( Splitter2 )", "Placeholder( Splitter2 )",
         "Reparent( Splitter1( Splitter2 ) )",
         "Reparent( MainTabPage( Splitter1 ) )"],
        ["Splitter1", "Splitter2", "Splitter3"], "MainTabPage"),
    DashboardTemplate(Symbol("3x1+1"), "3x1+1 Dashboard",
        ["MainTabPage = Tab Page Box()", "Splitter2 = V Splitter Box()",
         "Splitter1 = H Splitter Box()"],
        ["Placeholder( Splitter2 )", "Placeholder( Splitter1 )",
         "Placeholder( Splitter1 )", "Placeholder( Splitter1 )",
         "Reparent( Splitter2( Splitter1 ) )",
         "Reparent( MainTabPage( Splitter2 ) )"],
        ["Splitter1", "Splitter2"], "MainTabPage"),
    DashboardTemplate(Symbol("3x2"), "3x2 Dashboard",
        ["MainTabPage = Tab Page Box()", "Splitter1 = H Splitter Box()",
         "Splitter2 = V Splitter Box()", "Splitter3 = V Splitter Box()",
         "Splitter4 = V Splitter Box()"],
        ["Placeholder( Splitter4 )", "Placeholder( Splitter4 )",
         "Reparent( Splitter1( Splitter4 ) )",
         "Placeholder( Splitter3 )", "Placeholder( Splitter3 )",
         "Reparent( Splitter1( Splitter3 ) )",
         "Placeholder( Splitter2 )", "Placeholder( Splitter2 )",
         "Reparent( Splitter1( Splitter2 ) )",
         "Reparent( MainTabPage( Splitter1 ) )"],
        ["Splitter1", "Splitter2", "Splitter3", "Splitter4"], "MainTabPage"),
    DashboardTemplate(:selection_filter, "Selection Filter",
        ["DataFilterContext1 = Data Filter Context Box()", "MainTabPage = Tab Page Box()",
         "Splitter1 = H Splitter Box()", "DataFilterSource1 = Data Filter Source Box()"],
        ["Placeholder( Splitter1 )", "Placeholder( DataFilterSource1 )",
         "Reparent( Splitter1( DataFilterSource1 ) )",
         "Reparent( MainTabPage( Splitter1 ) )",
         "Reparent( DataFilterContext1( MainTabPage ) )"],
        ["Splitter1"], "DataFilterContext1"),
    DashboardTemplate(:hierarchical_filter, "Hierarchical Selection Filter",
        ["DataFilterContext1 = Data Filter Context Box()", "MainTabPage = Tab Page Box()",
         "Splitter1 = H Splitter Box()", "DataFilterSource1 = Data Filter Source Box()",
         "Splitter2 = V Splitter Box()", "DataFilterSource2 = Data Filter Source Box()"],
        ["Placeholder( Splitter1 )", "Placeholder( DataFilterSource2 )",
         "Reparent( Splitter2( DataFilterSource2 ) )", "Placeholder( Splitter2 )",
         "Reparent( Splitter1( DataFilterSource1 ) )",
         "Reparent( DataFilterSource1( Splitter2 ) )",
         "Reparent( MainTabPage( Splitter1 ) )",
         "Reparent( DataFilterContext1( MainTabPage ) )"],
        ["Splitter1"], "DataFilterContext1"),
    DashboardTemplate(:blank, "Blank Dashboard",
        ["MainTabPage = Tab Page Box()"], ["Placeholder( MainTabPage )"],
        String[], "MainTabPage"),
]

"""
    dashboard_templates() -> Vector{Pair{Symbol,String}}

The New Dashboard templates, as `key => display name`, in menu order.
"""
dashboard_templates() = [t.key => t.name for t in _DASHBOARD_TEMPLATES]

"""
    dashboard_cells(key) -> Int

How many empty cells the template offers.
"""
function dashboard_cells(key::Symbol)
    t = _dashboard_template(key)
    return count(startswith("Placeholder"), t.organize)
end

function _dashboard_template(key::Symbol)
    i = findfirst(t -> t.key === key, _DASHBOARD_TEMPLATES)
    i === nothing && throw(ArgumentError("Unknown dashboard template '$key'."))
    return _DASHBOARD_TEMPLATES[i]
end

"""
    new_dashboard(key; name = "Dashboard", description = "", title = name) -> AppSource

An empty dashboard laid out by one of [`dashboard_templates`](@ref). The cells
are placeholders; `title` labels the main tab page.
"""
function new_dashboard(key::Symbol; name::AbstractString = "Dashboard",
                       description::AbstractString = "", title::AbstractString = name)
    t = _dashboard_template(key)
    lines(items) = join(("\t\t\t\t" * item * ";" for item in items), "\n")
    initialize = vcat(["MainTabPage << Title( " * JDoEScript.script_string(String(title)) * " )"],
                      [box * " << Dockable( 1 )" for box in t.dockable])
    body = "Allocate(\n\t\tModule1 = Plan(\n" *
           "\t\t\tScript(JSL Quote(thisModuleInstance << Create Objects;" *
           " Try( MainTabPage << Set Scriptable Object( thisApplication ) );)),\n" *
           "\t\t\tAllocate(\n" * lines(t.allocate) * "\n\t\t\t),\n" *
           "\t\t\tOrganize(\n" *
           lines(vcat(t.organize, ["Relocate( " * t.root * "( 0, 0 ) )"])) * "\n\t\t\t),\n" *
           "\t\t\tInitialize(\n" * lines(initialize) * "\n\t\t\t)\n\t\t)\n\t)"
    return AppSource(; name, description,
        settings = ["Single Window Mode( 1 )", "Show Boxes( \"Dashboard\" )",
                    "Platform View( \"Thumbnail\" )", "Layout Mode( \"Dock\" )",
                    "Show Properties( 0 )", "Group By Category( 0 )"],
        has_parameters = false, body = [body])
end

"""
    save_app(app, path) -> path

Write the app source as `.jdoeapp` text.
"""
function save_app(a::AppSource, path::AbstractString)
    open(path, "w") do io
        print(io, app_text(a))
    end
    return String(path)
end

"""
    load_app(path) -> AppSource

Read a `.jdoeapp` file (or a reference `.jmpappsource` document).
"""
load_app(path::AbstractString) = app_from_text(_read_doc_text(path))
