# ---------------------------------------------------------------------------
# Parquet export — `Parquet2.jl` underneath. The reference (JMP 16/17) has
# no Parquet vocabulary at all, so this is an export-only extension beyond
# the reference-only scope (*Inferred*, user decision 2026-11-03; P1 already
# demoted Parquet to a P7 export format).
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
