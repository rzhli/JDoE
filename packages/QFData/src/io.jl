# ---------------------------------------------------------------------------
# Reading delimited text into a DataTable
# ---------------------------------------------------------------------------

"""
    read_table(path) -> DataTable
    read_table(path, opts::TextImportOptions) -> DataTable

Read a delimited text file, or a supported JMP table with [`read_jmp`](@ref)
when the extension is `.jmp`. With no options the delimiter is detected, the
first line holds the column names and names are normalized to valid Julia
identifiers; pass a [`TextImportOptions`](@ref) for headerless files, custom
delimiters or record separators, footers and the like. The table is named
after the file (without its extension) and modeling types are inferred from
column types.

Throws `ArgumentError` for an empty or non-existent path.
"""
read_table(path::AbstractString) = lowercase(splitext(path)[2]) == ".jmp" ?
    read_jmp(path) : read_table(path, TextImportOptions())

"""
    sample_table() -> DataTable

Small built-in dataset used by the GUI and in examples.
"""
function sample_table()
    return DataTable("Sample Data";
        columns = [
            Column("Temperature", [30.0, 32, 34, 36, 38, 40, 42, 44]),
            Column("Yield", [41.2, 43.1, 45.8, 48.0, 50.7, 52.1, 55.0, 56.8]),
            Column("Replicate", collect(1:8)),
        ])
end
