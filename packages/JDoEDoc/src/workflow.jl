# ---------------------------------------------------------------------------
# Workflow (.jdoeflow) — a recorded step sequence (reference `.jmpflow`).
#
# The reference document is one `Workflow( ... )` call: `References(...)`
# declares the tables/columns the steps touch, `Assets(...)` embeds data
# tables as base64 `Asset_Data`, and `Steps(...)` lists step records
# (`Workflow_Step( Type("JSL"), Display_Name(...), Time_Added(...) or
# ID(...)+Time_Updated(...), JSL("\[...]\"), Event_Handlers )`), with loops
# and branches nesting under `Workflow_Group(...)`. Step bodies run through
# `run_script` (`run_workflow`); loop semantics of `Type("ForEach")` markers
# and asset materialization are *Inferred* (children of a group run once).
# ---------------------------------------------------------------------------

struct WorkflowRefColumn
    name::String
    mode::String
end

struct WorkflowRefTable
    table::String
    mode::String
    columns::Vector{WorkflowRefColumn}
end

struct WorkflowAsset
    name::String
    file_name::String
    data::Vector{UInt8}
end

"""
    WorkflowStep(; type, display_name, notes, id, source_id, time_key, time, script, extra, children)

One step of a workflow. `type` is `"JSL"` for recorded script steps (and the
reference's other markers such as `"ForEach"`); `time_key` is `"Time_Added"`,
`"Time_Updated"` or `""`; `children` holds nested steps of a group.
"""
mutable struct WorkflowStep
    type::String
    display_name::String
    notes::String
    id::String
    source_id::String
    time_key::String
    time::Int
    script::String
    extra::Vector{String}
    children::Vector{WorkflowStep}
end

WorkflowStep(; type::AbstractString = "JSL", display_name::AbstractString = "",
             notes::AbstractString = "", id::AbstractString = "",
             source_id::AbstractString = "", time_key::AbstractString = "Time_Updated",
             time::Integer = 0, script::AbstractString = "",
             extra = String[], children = WorkflowStep[]) =
    WorkflowStep(String(type), String(display_name), String(notes), String(id),
                 String(source_id), String(time_key), Int(time), String(script),
                 Vector{String}(extra), Vector{WorkflowStep}(children))

"One recorded step. A `type == \"Group\"` step carries nested steps only."
isgroup(st::WorkflowStep) = st.type == "Group"

mutable struct Workflow
    names_default_to_here::Bool
    show_action_history::Bool
    run_on_open::Bool
    allow_data_prompting::Bool
    references::Vector{WorkflowRefTable}
    assets::Vector{WorkflowAsset}
    steps::Vector{WorkflowStep}
    extra::Vector{String}
end

Workflow(; names_default_to_here::Bool = true, show_action_history::Bool = false,
         run_on_open::Bool = false, allow_data_prompting::Bool = true,
         references = WorkflowRefTable[], assets = WorkflowAsset[],
         steps = WorkflowStep[], extra = String[]) =
    Workflow(names_default_to_here, show_action_history, run_on_open,
             allow_data_prompting, Vector{WorkflowRefTable}(references),
             Vector{WorkflowAsset}(assets), Vector{WorkflowStep}(steps),
             Vector{String}(extra))

Base.:(==)(a::WorkflowRefColumn, b::WorkflowRefColumn) =
    a.name == b.name && a.mode == b.mode
Base.:(==)(a::WorkflowRefTable, b::WorkflowRefTable) =
    a.table == b.table && a.mode == b.mode && a.columns == b.columns
Base.:(==)(a::WorkflowAsset, b::WorkflowAsset) =
    a.name == b.name && a.file_name == b.file_name && a.data == b.data
Base.:(==)(a::WorkflowStep, b::WorkflowStep) =
    a.type == b.type && a.display_name == b.display_name && a.notes == b.notes &&
    a.id == b.id && a.source_id == b.source_id && a.time_key == b.time_key &&
    a.time == b.time && a.script == b.script && a.extra == b.extra &&
    a.children == b.children

"""
    workflow_steps(w) -> Vector{WorkflowStep}

All steps of a workflow (or step list), depth first, groups included.
"""
function workflow_steps(ws)
    out = WorkflowStep[]
    for st in ws
        push!(out, st)
        append!(out, workflow_steps(st.children))
    end
    return out
end
workflow_steps(w::Workflow) = workflow_steps(w.steps)

# Reader ----------------------------------------------------------------------

_strval(x) = x isa AbstractString ? String(x) : ""
_boolval(x) = x === true || (x isa Real && x != 0)

# document commands carry underscores (`Time_Added`), so compare with them
# dropped (`:timeadded`)
function _whead(x)
    h = _chead(x)
    h === nothing && return nothing
    return Symbol(replace(String(h), "_" => ""))
end

# bare-name arguments (`Parameters`, `Block( script, ... )`)
_symkey(x) = Symbol(lowercase(replace(String(x), " " => "", "_" => "")))

function _workflow_ref_table(call)
    name = ""; mode = ""; cols = WorkflowRefColumn[]
    for a in _cargs(call)
        h = _whead(a)
        if h === :reftablename
            name = _strval(_arg_at(a, 1))
        elseif h === :refmode
            mode = _strval(_arg_at(a, 1))
        elseif h === :refcolumns
            for c in _cargs(a)
                _whead(c) === :refcolumn || continue
                cname = ""; cmode = ""
                for ca in _cargs(c)
                    ch = _whead(ca)
                    if ch === :refcolumnname
                        cname = _strval(_arg_at(ca, 1))
                    elseif ch === :refmode
                        cmode = _strval(_arg_at(ca, 1))
                    end
                end
                push!(cols, WorkflowRefColumn(cname, cmode))
            end
        end
    end
    return WorkflowRefTable(name, mode, cols)
end

function _workflow_asset(call)
    name = ""; fn = ""; data = UInt8[]
    for a in _cargs(call)
        h = _whead(a)
        if h === :assetname
            name = _strval(_arg_at(a, 1))
        elseif h === :assetfilename
            fn = _strval(_arg_at(a, 1))
        elseif h === :assetdata
            s = _strval(_arg_at(a, 1))
            isempty(s) || (data = base64decode(s))
        end
    end
    return WorkflowAsset(name, fn, data)
end

function _workflow_step(call, src::String, spans)
    type = "JSL"; disp = ""; notes = ""; id = ""; sid = ""
    tkey = ""; time = 0; script = ""
    extra = String[]
    for a in _cargs(call)
        h = _whead(a)
        if h === :type
            type = _strval(_arg_at(a, 1))
        elseif h === :displayname
            disp = _strval(_arg_at(a, 1))
        elseif h === :notes
            notes = _strval(_arg_at(a, 1))
        elseif h === :id
            id = _strval(_arg_at(a, 1))
        elseif h === :sourceid
            sid = _strval(_arg_at(a, 1))
        elseif h === :timeadded || h === :timeupdated
            tkey = h === :timeadded ? "Time_Added" : "Time_Updated"
            v = _arg_at(a, 1)
            time = v isa Real ? Int(v) : 0
        elseif h === :jsl
            script = _strval(_arg_at(a, 1))
        elseif h === :eventhandlers
            # the reference usually writes the bare symbol; keep call forms
            a isa Symbol || push!(extra, _node_text(a, src, spans))
        else
            push!(extra, _node_text(a, src, spans))
        end
    end
    return WorkflowStep(type, disp, notes, id, sid, tkey, time, script, extra,
                        WorkflowStep[])
end

function _workflow_steps(steps_call, src::String, spans)
    out = WorkflowStep[]
    for a in _cargs(steps_call)
        h = _whead(a)
        if h === :workflowstep
            push!(out, _workflow_step(a, src, spans))
        elseif h === :workflowgroup
            kids = WorkflowStep[]
            for c in _cargs(a)
                _whead(c) === :workflowstep && push!(kids, _workflow_step(c, src, spans))
            end
            push!(out, WorkflowStep("Group", "", "", "", "", "", 0, "", String[], kids))
        end
    end
    return out
end

"""
    workflow_from_text(text) -> Workflow

Parse workflow document text (the reference `.jmpflow` shape or a file
written by `save_workflow`).
"""
function workflow_from_text(text::AbstractString)
    root, src, spans = _parse_doc(text)
    _whead(root) === :workflow ||
        throw(ArgumentError("Not a workflow document (expected Workflow( ... ))."))
    w = Workflow()
    for a in _cargs(root)
        h = _whead(a)
        if h === :namesdefaulttohere
            w.names_default_to_here = _boolval(_arg_at(a, 1))
        elseif h === :showactionhistory
            w.show_action_history = _boolval(_arg_at(a, 1))
        elseif h === :runonopen
            w.run_on_open = _boolval(_arg_at(a, 1))
        elseif h === :allowdataprompting
            w.allow_data_prompting = _boolval(_arg_at(a, 1))
        elseif h === :references
            for t in _cargs(a)
                _whead(t) === :reftable && push!(w.references, _workflow_ref_table(t))
            end
        elseif h === :assets
            for t in _cargs(a)
                _whead(t) === :asset && push!(w.assets, _workflow_asset(t))
            end
        elseif h === :steps
            append!(w.steps, _workflow_steps(a, src, spans))
        else
            push!(w.extra, _node_text(a, src, spans))
        end
    end
    return w
end

# Writer ----------------------------------------------------------------------

_wf_col(c) = "Ref_Column( Ref_Column_Name( " * JDoEScript.script_string(c.name) *
            " ), Ref_Mode( " * JDoEScript.script_string(c.mode) * " ) )"

function _wf_ref_table(t)
    s = "Ref_Table( Ref_Table_Name( " * JDoEScript.script_string(t.table) *
        " ), Ref_Mode( " * JDoEScript.script_string(t.mode) * " )"
    isempty(t.columns) ||
        (s *= ", Ref_Columns( " * join((_wf_col(c) for c in t.columns), ", ") * " )")
    return s * " )"
end

_wf_asset(a) = "Asset( Asset_Name( " * JDoEScript.script_string(a.name) *
    " ), Asset_FileName( " * JDoEScript.script_string(a.file_name) *
    " ), Asset_Data( " * JDoEScript.script_string(base64encode(a.data)) * " ) )"

# A `\[ ... ]\` literal when the body cannot break it; otherwise the normal
# escaped string.
function _jsl_literal(s::AbstractString)
    occursin("]\\", s) && return JDoEScript.script_string(s)
    return "\"\\[" * s * "]\\\""
end

function _wf_step(st::WorkflowStep)
    isgroup(st) &&
        return "Workflow_Group( " * join((_wf_step(c) for c in st.children), ", ") * " )"
    parts = ["Type( " * JDoEScript.script_string(st.type) * " )",
             "Display_Name( " * JDoEScript.script_string(st.display_name) * " )"]
    isempty(st.id) || push!(parts, "ID( " * JDoEScript.script_string(st.id) * " )")
    isempty(st.notes) || push!(parts, "Notes( " * JDoEScript.script_string(st.notes) * " )")
    isempty(st.source_id) ||
        push!(parts, "Source_ID( " * JDoEScript.script_string(st.source_id) * " )")
    isempty(st.time_key) || push!(parts, st.time_key * "( " * string(st.time) * " )")
    isempty(st.script) || push!(parts, "JSL( " * _jsl_literal(st.script) * " )")
    append!(parts, st.extra)
    any(e -> startswith(lowercase(e), "event_handlers"), st.extra) ||
        push!(parts, "Event_Handlers")
    return "Workflow_Step( " * join(parts, ", ") * " )"
end

"""
    workflow_text(workflow) -> String

The workflow as document text (header line + one `Workflow( ... )` call).
"""
function workflow_text(w::Workflow)
    io = IOBuffer()
    println(io, _doc_header("workflow"))
    print(io, "Workflow(\n\tNames Default To Here( ", w.names_default_to_here ? 1 : 0, " ),")
    println(io, "\n\tShow_Action_History( ", w.show_action_history ? 1 : 0, " ),")
    println(io, "\tRun_On_Open( ", w.run_on_open ? 1 : 0, " ),")
    print(io, "\tAllow_Data_Prompting( ", w.allow_data_prompting ? 1 : 0, " )")
    if !isempty(w.references)
        print(io, ",\n\tReferences( ",
              join((_wf_ref_table(t) for t in w.references), ", "), " )")
    end
    if !isempty(w.assets)
        print(io, ",\n\tAssets( ", join((_wf_asset(a) for a in w.assets), ", "), " )")
    end
    for e in w.extra
        print(io, ",\n\t", e)
    end
    print(io, ",\n\tSteps( ", join((_wf_step(st) for st in w.steps), ", "), " )")
    print(io, "\n)\n")
    return String(take!(io))
end

"""
    save_workflow(workflow, path) -> path

Write the workflow as `.jdoeflow` text.
"""
function save_workflow(w::Workflow, path::AbstractString)
    open(path, "w") do io
        print(io, workflow_text(w))
    end
    return String(path)
end

"""
    load_workflow(path) -> Workflow

Read a `.jdoeflow` file (or a reference `.jmpflow` document).
"""
load_workflow(path::AbstractString) = workflow_from_text(_read_doc_text(path))

"""
    run_workflow(workflow; env = ScriptEnv(), table = nothing) -> Vector

Run each `"JSL"` step through `run_script` in one shared `env` (so later
steps see earlier definitions). Groups run their children once and other
step types are skipped; `Assets` are not materialized (*Inferred*). Returns
one `(step, values)` pair per executed step.
"""
function run_workflow(w::Workflow; env::ScriptEnv = ScriptEnv(), table = nothing)
    out = Tuple{WorkflowStep, Any}[]
    _run_steps!(out, w.steps, env, table)
    return out
end

function _run_steps!(out, steps, env::ScriptEnv, table)
    for st in steps
        if !isempty(st.children)
            _run_steps!(out, st.children, env, table)
        elseif st.type == "JSL" && !isempty(st.script)
            vals = table === nothing ? run_script(st.script; env = env) :
                                       run_script(st.script; env = env, table = table)
            push!(out, (st, vals))
        end
    end
end
