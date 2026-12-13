# ---------------------------------------------------------------------------
# Session: the active table plus the script log. A front end owns exactly one.
# The table is stored as `Any` so JDoECore stays a dependency leaf; JDoEData
# supplies the concrete `DataTable`.
# ---------------------------------------------------------------------------

"""
    Session()

Holds the active table, where it came from, and the recorded script
statements. `table` is deliberately untyped so this package does not depend on
JDoEData.
"""
mutable struct Session
    table::Any
    source::String
    script::Vector{String}
end

Session() = Session(nothing, "", String[])

"""
    require_table(session)

Return the active table or throw an `ArgumentError` when nothing is loaded.
"""
function require_table(s::Session)
    s.table === nothing &&
        throw(ArgumentError("No data loaded. Open a file or load the sample data first."))
    return s.table
end

"""
    record!(session, line) -> session

Append one script statement (or comment) to the session log.
"""
record!(s::Session, line::AbstractString) = (push!(s.script, String(line)); s)
record!(s::Session, lines::AbstractVector{<:AbstractString}) =
    (append!(s.script, String.(lines)); s)

"""
    script_log(session) -> Vector{String}

The recorded script statements, in order.
"""
script_log(s::Session) = copy(s.script)
