# ---------------------------------------------------------------------------
# SQLite connector — `SQLite.jl` underneath. Observed vocabulary (string
# table): "Open SQLite Database" / "Resolve SQLite File" / "Open SQLite
# table ^TABLE_NAME" on the import side; "Create a SQLite database file
# from the data in the table" on the export side.
# ---------------------------------------------------------------------------

_sql_quote(name::AbstractString) = "\"" * replace(String(name), "\"" => "\"\"") * "\""

"""
    list_sqlite_tables(path) -> Vector{String}

Table names in a SQLite database file (the reference's "Open SQLite table"
picker).
"""
function list_sqlite_tables(path::AbstractString)
    db = SQLite.DB(String(path))
    return [String(r.name) for r in SQLite.tables(db)]
end

"""
    read_sqlite(path; table = nothing) -> DataTable

Read one table (the first by default) from a SQLite database file. NULLs
come back as `missing`.
"""
function read_sqlite(path::AbstractString; table = nothing)
    db = SQLite.DB(String(path))
    names_ = [String(r.name) for r in SQLite.tables(db)]
    isempty(names_) && throw(ArgumentError("SQLite database has no tables."))
    tn = table === nothing ? names_[1] : String(table)
    ct = Tables.columntable(DBInterface.execute(db, "SELECT * FROM " * _sql_quote(tn)))
    cols = Column[]
    for (n, v) in zip(keys(ct), values(ct))
        push!(cols, Column(String(n), v))
    end
    return DataTable(tn; columns = cols)
end

function _sqlite_type(vals)
    present = [v for v in vals if v !== missing]
    isempty(present) && return "TEXT"
    all(v -> v isa Integer || v isa Bool, present) && return "INTEGER"
    any(v -> v isa Real, present) && return "REAL"
    return "TEXT"
end

"""
    write_sqlite(table, path; table_name = "", replace = false) -> path

Create (or, with `replace = true`, refill) a SQLite database file with
`table`'s data — the reference's "Create a SQLite database file from the
data in the table". Integral data becomes `INTEGER`, other numbers `REAL`,
everything else `TEXT`; `missing` is stored as NULL.
"""
function write_sqlite(dt::DataTable, path::AbstractString;
                      table = "", replace::Bool = false)
    db = SQLite.DB(String(path))
    tn = isempty(String(table)) ? _table_name(dt) : String(table)
    if tn in [String(r.name) for r in SQLite.tables(db)]
        replace || throw(ArgumentError("Table $(tn) already exists (pass replace = true)."))
        DBInterface.execute(db, "DROP TABLE " * _sql_quote(tn))
    end
    names_ = String[String(n) for n in column_names(dt)]
    cols = [column(dt, Symbol(n)) for n in names_]
    defs = join((_sql_quote(n) * " " * _sqlite_type(c.data) for (n, c) in zip(names_, cols)), ", ")
    DBInterface.execute(db, "CREATE TABLE " * _sql_quote(tn) * " (" * defs * ")")
    nrow = isempty(cols) ? 0 : length(cols[1].data)
    nrow == 0 && return String(path)
    stmt = "INSERT INTO " * _sql_quote(tn) * " VALUES (" *
           join(fill("?", length(cols)), ", ") * ")"
    for r in 1:nrow
        DBInterface.execute(db, stmt, ntuple(i -> cols[i].data[r], length(cols)))
    end
    return String(path)
end
