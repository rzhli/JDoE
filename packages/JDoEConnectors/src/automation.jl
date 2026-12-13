# ---------------------------------------------------------------------------
# External automation API — the object model an external program drives.
#
# The reference drives external programs through Windows COM (`IApplication`
# and the `IAuto*` family). Observed evidence in the vault: the type library
# `jmp.tlb` (strings `Application`, `OpenDocument`, `RunJSL`, `RunJSLFile`,
# `GetDataTable`, `GetNumberOfAutomationDatatables`) and the VB.NET samples
# under `Samples/Automation/`, whose sessions are always
# `myJMP = New Application` -> `doc = myJMP.OpenDocument(path)` ->
# `dt = doc.GetDataTable` -> analysis calls or `myJMP.RunJSL(text)` ->
# table-level `SetCellVal` / `NewColumn` / `SaveAs` -> `myJMP.Quit`. The COM
# transport is Windows-only and is not replicated (cross-process use would
# need the small RPC, deferred); the object model below is the same design
# in Julia: an `Application` owns the open documents and one scripting
# environment, and every operation records script so a driven session stays
# replayable.
# ---------------------------------------------------------------------------

import JDoEData: add_column!, column, column_names, n_cols, n_rows

"""
    AppDocument

One open document: a `DataTable` plus where it came from. The counterpart of
the reference's automation `Document`, whose `GetDataTable` returns the
table.
"""
struct AppDocument
    name::String
    path::String
    table::DataTable
end

Base.show(io::IO, d::AppDocument) = print(io, "AppDocument(", d.name, ")")

"""
    Application(; visible = true)

The automation root object, in place of the reference's COM `IApplication`.
Headless: `visible` is accepted for interface parity and has no effect here.
Operations act on `session` (the current document plus the recorded script)
and share one scripting environment `env` across `run_jsl` calls.
"""
mutable struct Application
    session::Session
    env::ScriptEnv
    documents::Vector{AppDocument}
    visible::Bool
end

Application(; visible::Bool = true) =
    Application(Session(), ScriptEnv(), AppDocument[], visible)

function Base.show(io::IO, a::Application)
    current = a.session.table === nothing ? "" : ", current: " * a.session.source
    print(io, "Application(", length(a.documents), " document(s)", current, ")")
end

"""
    read_document(path) -> DataTable

Pick a reader by file extension: `.xlsx` / `.xlsm` Excel, `.sqlite` /
`.sqlite3` / `.db` SQLite (first table), `.h5` / `.hdf5` HDF5 (first
dataset), everything else the `JDoEData` reader (`.jdoe` and delimited
text).
"""
function read_document(path::AbstractString)
    ext = lowercase(splitext(String(path))[2])
    if ext == ".xlsx" || ext == ".xlsm"
        return read_excel(path)
    elseif ext in (".sqlite", ".sqlite3", ".db")
        return read_sqlite(path)
    elseif ext in (".h5", ".hdf5")
        return read_hdf5(path)
    end
    return JDoEData.read_table(path)
end

"""
    open_document(application, path) -> AppDocument

Read the data file (by extension, `read_document`) and make it the current
document; the `Document.GetDataTable` counterpart. The open is recorded as
`dt = Open( "path" );` for `export_script`.
"""
function open_document(app::Application, path::AbstractString)
    p = String(path)
    dt = read_document(p)
    dt.name = basename(p)
    doc = AppDocument(basename(p), p, dt)
    push!(app.documents, doc)
    app.session.table = dt
    app.session.source = p
    record!(app.session, string("dt = Open( ", script_string(p), " );"))
    return doc
end

"""
    n_documents(application) -> Int

How many documents are open (`GetNumberOfAutomationDatatables` counterpart).
"""
n_documents(app::Application) = length(app.documents)

"""
    documents(application) -> Vector{AppDocument}

The open documents, in the order they were opened.
"""
documents(app::Application) = copy(app.documents)

"""
    get_document(application, i) -> AppDocument

The `i`-th open document.
"""
get_document(app::Application, i::Integer) = app.documents[i]

"""
    current_document(application) -> Union{Nothing, AppDocument}

The document whose table is the session's current table.
"""
function current_document(app::Application)
    t = app.session.table
    t === nothing && return nothing
    for d in app.documents
        d.table === t && return d
    end
    return nothing
end

"""
    set_current_document!(application, document) -> application

Make an open document the current one.
"""
function set_current_document!(app::Application, doc::AppDocument)
    any(d -> d === doc, app.documents) ||
        throw(ArgumentError("The document is not open in this application."))
    app.session.table = doc.table
    app.session.source = doc.path
    return app
end

"""
    close_document!(application, document) -> application

Close one document. When it was the current one, the most recently opened
remaining document becomes current (or the session has no table left).
"""
function close_document!(app::Application, doc::AppDocument)
    i = findfirst(d -> d === doc, app.documents)
    i === nothing &&
        throw(ArgumentError("The document is not open in this application."))
    was_current = app.session.table === doc.table
    deleteat!(app.documents, i)
    if was_current
        if isempty(app.documents)
            app.session.table = nothing
            app.session.source = ""
        else
            pick = app.documents[end]
            app.session.table = pick.table
            app.session.source = pick.path
        end
    end
    return app
end

# Data table handle (IAutoDataTable / IAutoDataColumn) ------------------------

"""
    get_data_table(document) -> DataTable
    get_data_table(application) -> DataTable

The document's table, or the current table of the application.
"""
get_data_table(doc::AppDocument) = doc.table
get_data_table(app::Application) = require_table(app.session)

column_names(doc::AppDocument) = column_names(doc.table)
n_rows(doc::AppDocument) = n_rows(doc.table)
n_cols(doc::AppDocument) = n_cols(doc.table)
column(doc::AppDocument, name::Union{Symbol,AbstractString}) = column(doc.table, name)

"""
    add_column!(document, name, values) -> document

Append a column (the `NewColumn` counterpart).
"""
function add_column!(doc::AppDocument, name::Union{Symbol,AbstractString},
                     values::AbstractVector)
    add_column!(doc.table, Column(string(name), collect(values)))
    return doc
end

"""
    get_cell(document, column_name, row) -> value
"""
get_cell(doc::AppDocument, name::Union{Symbol,AbstractString}, row::Integer) =
    column(doc.table, name).data[row]

"""
    set_cell!(document, column_name, row, value) -> document

Set one cell (the `SetCellVal` counterpart); `value` is converted to the
column's element type.
"""
function set_cell!(doc::AppDocument, name::Union{Symbol,AbstractString},
                   row::Integer, value)
    col = column(doc.table, name)
    col.data[row] = value
    return doc
end

"""
    save_as(document, path) -> path

Write the table; the format follows the extension: `.xlsx` / `.xlsm` Excel,
`.parquet`, `.csv` / `.tsv` / `.txt` delimited text, everything else the
`.jdoe` table writer.
"""
function save_as(doc::AppDocument, path::AbstractString)
    ext = lowercase(splitext(String(path))[2])
    if ext == ".xlsx" || ext == ".xlsm"
        write_excel(doc.table, path)
    elseif ext == ".parquet"
        save_parquet(doc.table, path)
    elseif ext == ".tsv"
        write_csv(doc.table, path; end_of_field = "\t")
    elseif ext == ".csv" || ext == ".txt"
        write_csv(doc.table, path)
    else
        JDoEData.save_table(doc.table, path)
    end
    return String(path)
end

# Scripting (RunJSL / RunJSLFile) ---------------------------------------------

"""
    run_jsl(application, text) -> value

Run script `text` in the application's shared environment (the `RunJSL`
counterpart) and return the value of its last statement. Reports produced
by platform commands are appended to the session script, so `export_script`
reproduces a driven session. The current document is the script's current
data table.
"""
function run_jsl(app::Application, text::AbstractString)
    vals = run_script(text; env = app.env, table = app.session.table)
    for v in vals
        v isa AnalysisReport && record!(app.session, v.script)
    end
    if app.env.table !== nothing && app.env.table !== app.session.table
        # a script ran a session command that switched the current table
        app.session.table = app.env.table
        app.session.source = "(script)"
    end
    return isempty(vals) ? nothing : vals[end]
end

"""
    run_jsl_file(application, path) -> value

`run_jsl` with the script read from a file.
"""
run_jsl_file(app::Application, path::AbstractString) =
    run_jsl(app, read(path, String))

"""
    launch_platform(application, platform::Symbol; roles = RoleSpec(),
                    options = Dict{Symbol,Any}()) -> AnalysisReport

Run one platform on the current document (the `IAutoAnalysis` counterpart;
`platform` is one of `JDoEPlatforms.platform_names()`), record the reported
script and return the report.
"""
function launch_platform(app::Application, platform::Symbol;
                         roles::RoleSpec = RoleSpec(),
                         options::AbstractDict = Dict{Symbol,Any}())
    rep = run_platform(platform, require_table(app.session), roles; options = options)
    record!(app.session, rep.script)
    return rep
end

"""
    export_script(application) -> String

The recorded session as runnable script text.
"""
export_script(app::Application) =
    to_script(ScriptRecorder(script_log(app.session)))

"""
    quit!(application) -> application

Close every document, drop the current table and clear the scripting
environment (the `Quit` counterpart; the script log stays for
`export_script`).
"""
function quit!(app::Application)
    empty!(app.documents)
    app.session.table = nothing
    app.session.source = ""
    app.env = ScriptEnv()
    app.visible = false
    return app
end
