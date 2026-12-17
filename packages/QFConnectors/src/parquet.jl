# ---------------------------------------------------------------------------
# Parquet export — `Parquet2.jl` underneath.
# ---------------------------------------------------------------------------

"""
    save_parquet(table, path) -> path

Write `table` as a Parquet file (`Parquet2.jl`; export only — *Inferred*,
the reference has no Parquet support).
"""
function save_parquet(dt::DataTable, path::AbstractString)
    names_ = [Symbol(n) for n in column_names(dt)]
    cols = [column(dt, n) for n in names_]
    nt = NamedTuple{Tuple(names_)}(Tuple(c.data for c in cols))
    Parquet2.writefile(String(path), nt)
    return String(path)
end
