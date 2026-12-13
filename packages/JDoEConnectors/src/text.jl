# ---------------------------------------------------------------------------
# Text / CSV export — the write side of the text import that lives in
# `JDoEData`. Settings mirror the reference's export preferences
# (`Export Settings( End Of Field( ... ), Export Table Headers( ... ) )`).
# ---------------------------------------------------------------------------

function _csv_cell(v, end_of_field::String, missing_text::String)
    v === missing && return missing_text
    if v isa AbstractString
        s = String(v)
        quote_it = occursin(end_of_field, s) || occursin('"', s) ||
                   occursin('\n', s) || occursin('\r', s) ||
                   (!isempty(s) && (isspace(first(s)) || isspace(last(s))))
        quote_it || return s
        return "\"" * replace(s, "\"" => "\"\"") * "\""
    end
    return string(v)
end

"""
    write_csv(table, path; end_of_field = ",", headers = true,
              end_of_line = "\\n", missing = "") -> path

Write `table` as delimited text (the reference's export side; the settings
mirror `Export Settings( End Of Field( ... ), Export Table Headers( ... ) )
`). Character values are quoted when they contain the delimiter, a double
quote or a line break; `missing` values are written as `missing` (the empty
field by default). Returns `path`.
"""
function write_csv(dt::DataTable, path::AbstractString;
                   end_of_field::AbstractString = ",",
                   headers::Bool = true,
                   end_of_line::AbstractString = "\n",
                   missing::AbstractString = "")
    sep = String(end_of_field)
    eol = String(end_of_line)
    miss = String(missing)
    names_ = String[String(n) for n in column_names(dt)]
    cols = [column(dt, Symbol(n)).data for n in names_]
    open(path, "w") do io
        headers && (print(io, join((_csv_cell(name, sep, miss) for name in names_), sep)); print(io, eol))
        nrow = isempty(cols) ? 0 : length(cols[1])
        for i in 1:nrow
            print(io, join((_csv_cell(c[i], sep, miss) for c in cols), sep))
            print(io, eol)
        end
    end
    return String(path)
end
