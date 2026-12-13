# ---------------------------------------------------------------------------
# Script recorder
# ---------------------------------------------------------------------------

"""
    ScriptRecorder()

Collects script statements. One recorder belongs to one `JDoECore.Session`.
"""
mutable struct ScriptRecorder
    lines::Vector{String}
end

ScriptRecorder() = ScriptRecorder(String[])

"""
    new_recorder() -> ScriptRecorder

Alias for `ScriptRecorder()`.
"""
new_recorder() = ScriptRecorder()

"""
    record_statement!(rec, statement) -> rec

Append one already-formed statement.
"""
function record_statement!(rec::ScriptRecorder, statement::AbstractString)
    push!(rec.lines, String(statement))
    return rec
end

"""
    record_open!(rec, path; table_name = "dt") -> rec

Record opening a data table:
`dt = Open( "/path/to/file.csv" );`
"""
function record_open!(rec::ScriptRecorder, path::AbstractString;
                      table_name::AbstractString = "dt")
    stmt = string(table_name, " = Open( ", script_string(path), " );")
    return record_statement!(rec, stmt)
end

"""
    record_report!(rec, report) -> rec

Record an `AnalysisReport`'s own script statements.
"""
function record_report!(rec::ScriptRecorder, report::AnalysisReport)
    append!(rec.lines, report.script)
    return rec
end
