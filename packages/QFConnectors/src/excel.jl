# ---------------------------------------------------------------------------
# Excel (.xlsx) connector — `XLSX.jl` underneath, with a tolerance fallback:
# JMP-written workbooks may omit the `r` attribute on <row> elements
# (observed in `Samples/Import Data/Restaurant Tips.xlsx`, 158/158 rows) and
# XLSX.jl's streaming reader rejects those. We repackage the workbook in
# memory with sequential row numbers and read the copy.
#
# Observed vocabulary (string table): "Excel Open Method" (Open All Sheets /
# Select Individual Worksheets / Use Excel Wizard), "Use Excel Labels as
# Headings", and the `Create Excel Workbook` export ("Workbook Name:",
# "The worksheet name must be 31 characters or shorter", "Duplicate
# worksheet names are not permitted").
# ---------------------------------------------------------------------------

# Insert the `r` attributes XLSX.jl insists on, for every <row> and <c>
# element that lacks one (the JMP-written workbook omits both; cells are in
# document order, so columns number sequentially with the row number).
_col_letters(n::Int) = n <= 26 ? string(Char(Int('A') + n - 1)) :
                       _col_letters((n - 1) ÷ 26) * string(Char(Int('A') + (n - 1) % 26))

function _number_rows(data::Vector{UInt8})
    s = String(data)
    io = IOBuffer()
    i = firstindex(s)
    n = lastindex(s)
    row = 0
    col = 0
    while i <= n
        c = s[i]
        if c != '<'
            print(io, c)
            i = nextind(s, i)
            continue
        end
        j = nextind(s, i)
        closing = j <= n && s[j] == '/'
        closing && (j = nextind(s, j))
        namestart = j
        while j <= n && (isletter(s[j]) || isdigit(s[j]))
            j = nextind(s, j)
        end
        name = j > namestart ? s[namestart:prevind(s, j)] : ""
        gt = findnext('>', s, j)
        tagend = gt === nothing ? n : gt
        if !closing && (name == "row" || name == "c")
            m = match(r"\br=\"([^\"]*)\"", s[i:tagend])
            ref = m === nothing ? "" : m.captures[1]
            rest_from = nextind(s, i, 1 + length(name))
            if name == "row"
                row = isempty(ref) ? row + 1 : parse(Int, match(r"\d+", ref).match)
                col = 0
                print(io, "<row")
                isempty(ref) && print(io, " r=\"", row, "\"")
            elseif isempty(ref)
                col += 1
                print(io, "<c r=\"", _col_letters(col), row, "\"")
            else
                letters = match(r"^([A-Za-z]+)", ref)
                col = letters === nothing ? col + 1 : _col_index(uppercase(letters.captures[1]))
                print(io, "<c")
            end
            print(io, s[rest_from:tagend])
        else
            print(io, s[i:tagend])
        end
        i = tagend < n ? nextind(s, tagend) : n + 1
    end
    return Vector{UInt8}(String(take!(io)))
end

function _patched_xlsx(path::String)
    bytes = read(path)
    r = ZipArchives.ZipReader(bytes)
    io = IOBuffer()
    w = ZipArchives.ZipWriter(io)
    for name in collect(ZipArchives.zip_names(r))
        endswith(name, "/") && continue
        e = ZipArchives.zip_readentry(r, name)
        data = e isa Tuple ? e[1] : e
        if occursin(r"^xl/worksheets/sheet[0-9]+\.xml$", String(name))
            data = _number_rows(data)
        end
        ZipArchives.zip_newfile(w, String(name))
        write(w, data)
    end
    close(w)
    tmp = tempname() * ".xlsx"
    write(tmp, take!(io))
    return tmp
end

function _excel_retry(f, path::String)
    try
        return f(XLSX.readxlsx(path))
    catch err
        msg = sprint(showerror, err)
        (occursin("'r' attribute", msg) || occursin("not a valid CellRef", msg)) || rethrow()
        tmp = _patched_xlsx(path)
        try
            return f(XLSX.readxlsx(tmp))
        finally
            rm(tmp; force = true)
        end
    end
end

_col_index(letters::AbstractString) =
    foldl((a, c) -> a * 26 + (Int(c) - Int('A') + 1), letters; init = 0)

function _excel_cell(row, j::Int)
    try
        return row[j]
    catch
        return nothing
    end
end

_xblank(v) = v === missing || v === nothing

function _excel_column_data(vals)
    isreal(v) = v isa Real && !(v isa Bool)
    present = [v for v in vals if !_xblank(v)]
    if !isempty(present) && all(isreal, present)
        return Union{Missing, Float64}[_xblank(v) ? missing : Float64(v) for v in vals]
    end
    return Union{Missing, String}[_xblank(v) ? missing :
                                  (v isa AbstractString ? String(v) : string(v)) for v in vals]
end

function _excel_table(sh, sh_name::String, headers::Bool, column_names)
    dim = string(XLSX.get_dimension(sh))
    m = match(r"([A-Z]+)(\d+):([A-Z]+)(\d+)", dim)
    m === nothing && throw(ArgumentError("Excel sheet $(sh_name) has no data range."))
    nrows = parse(Int, m.captures[4]) - parse(Int, m.captures[2]) + 1
    ncols = _col_index(m.captures[3])
    rows = Vector{Any}[]
    for (i, row) in enumerate(XLSX.eachrow(sh))
        i > nrows && break
        push!(rows, Any[_excel_cell(row, j) for j in 1:ncols])
    end
    hdr = headers && !isempty(rows) ? popfirst!(rows) : nothing
    names_ = String[]
    for j in 1:ncols
        nm = column_names !== nothing ? String(column_names[j]) :
             (hdr !== nothing && !_xblank(hdr[j]) && !isempty(strip(string(hdr[j]))) ?
              string(hdr[j]) : "Column " * string(j))
        push!(names_, nm)
    end
    cols = Column[]
    for j in 1:ncols
        push!(cols, Column(names_[j], _excel_column_data([r[j] for r in rows])))
    end
    return DataTable(sh_name; columns = cols)
end

"""
    read_excel(path; sheet = 1, headers = true, column_names = nothing) -> DataTable

Read one worksheet as a data table. `sheet` selects by index or name;
`headers = true` takes the first row as column names (the reference's
"Use Excel Labels as Headings"); `column_names` overrides them. Numeric
columns come back as `Float64` (with `missing` for empty cells), everything
else as strings. Workbooks whose rows omit the `r` attribute are read
through a repackaged copy (see the file comment).
"""
function read_excel(path::AbstractString; sheet = 1, headers::Bool = true,
                    column_names = nothing)
    return _excel_retry(String(path)) do xf
        sh_name = sheet isa Integer ? String(XLSX.sheetnames(xf)[sheet]) : String(sheet)
        _excel_table(xf[sh_name], sh_name, headers, column_names)
    end
end

const _SHEET_INVALID = r"[\[\]:*?/\\]"

function _sheet_name(name::AbstractString, used::Set{String})
    s = replace(strip(String(name)), _SHEET_INVALID => "_")
    isempty(s) && (s = "Sheet")
    s = first(s, min(length(s), 31))
    base = s
    i = 2
    while s in used
        suffix = " (" * string(i) * ")"
        s = first(base, min(length(base), 31 - length(suffix))) * suffix
        i += 1
    end
    push!(used, s)
    return s
end

_table_name(dt) = hasproperty(dt, :name) && !isempty(String(dt.name)) ?
                  String(dt.name) : "Sheet1"

"""
    write_excel(table, path; sheet_name = nothing) -> path
    write_excel(path, tables; sheet_names = nothing) -> path

Write one or several tables as an Excel workbook (the reference's
`Create Excel Workbook`: one worksheet per table, named after the table
when `sheet_name`/`sheet_names` is omitted). Worksheet names are cleaned of
`[ ] : * ? / \\`, truncated to 31 characters and de-duplicated, matching
the observed dialog constraints.
"""
function write_excel(dt::DataTable, path::AbstractString; sheet_name = nothing)
    return write_excel(String(path), DataTable[dt];
                       sheet_names = sheet_name === nothing ? nothing : [String(sheet_name)])
end

function write_excel(path::AbstractString, tables::AbstractVector{DataTable};
                     sheet_names = nothing)
    used = Set{String}()
    XLSX.openxlsx(String(path), mode = "w") do w
        for (i, dt) in enumerate(tables)
            nm = _sheet_name(sheet_names === nothing ? _table_name(dt) :
                             String(sheet_names[min(i, length(sheet_names))]), used)
            sh = i == 1 ? w[1] : XLSX.addsheet!(w)
            XLSX.rename!(sh, nm)
            names_ = column_names(dt)
            cols = [column(dt, Symbol(n)) for n in names_]
            for (j, n) in enumerate(names_)
                sh[1, j] = String(n)
            end
            for r in 1:(isempty(cols) ? 0 : length(cols[1].data))
                for (j, c) in enumerate(cols)
                    v = c.data[r]
                    v === missing && continue
                    sh[r + 1, j] = v isa AbstractString ? String(v) : Float64(v)
                end
            end
        end
    end
    return String(path)
end
