# Excel import-wizard reader. Keep `read_excel`'s historical defaults unchanged:
# the wizard uses explicit Excel coordinates, handles hidden/merged cells, and
# removes only columns which have neither a header nor a value in the selection.
const _EXCEL_IMPORT_DEFAULTS = Dict{String,Any}(
    "headers" => true, "header_start" => 1, "header_rows" => 1,
    "data_start" => 2, "data_column" => 1, "data_end" => 0,
    "column_end" => 0, "replicate_merged" => true,
    "skip_hidden_rows" => true, "skip_hidden_columns" => true,
    "suppress_empty_columns" => true,
)
const _EXCEL_IMPORT_MAX_CELLS = 2_000_000
const _EXCEL_IMPORT_MAX_ROWS = 1_048_576
const _EXCEL_IMPORT_MAX_COLS = 16_384

function _excel_import_settings(settings::AbstractDict)
    out = copy(_EXCEL_IMPORT_DEFAULTS)
    seen = Set{String}()
    for (key, value) in settings
        key isa Union{AbstractString,Symbol} ||
            throw(ArgumentError("Excel import setting names must be strings or symbols."))
        k = String(key)
        haskey(out, k) || throw(ArgumentError("Unknown Excel import setting: $k."))
        k in seen && throw(ArgumentError("Duplicate Excel import setting: $k."))
        push!(seen, k)
        if out[k] isa Bool
            value isa Bool || throw(ArgumentError("Excel import setting $k must be true or false."))
        else
            value isa Integer && !(value isa Bool) ||
                throw(ArgumentError("Excel import setting $k must be an integer."))
            lower = k in ("data_end", "column_end") ? 0 : 1
            upper = k in ("data_column", "column_end") ? _EXCEL_IMPORT_MAX_COLS : _EXCEL_IMPORT_MAX_ROWS
            lower <= value <= upper ||
                throw(ArgumentError("Excel import setting $k must be between $lower and $upper."))
            value = Int(value)
        end
        out[k] = value
    end
    header_end = out["header_start"] + out["header_rows"] - 1
    header_end <= _EXCEL_IMPORT_MAX_ROWS ||
        throw(ArgumentError("Excel header rows exceed the worksheet row limit."))
    out["headers"] && header_end >= out["data_start"] &&
        throw(ArgumentError("Excel header rows must end before the first data row."))
    out["data_end"] != 0 && out["data_end"] < out["data_start"] &&
        throw(ArgumentError("The last Excel data row precedes the first data row."))
    out["column_end"] != 0 && out["column_end"] < out["data_column"] &&
        throw(ArgumentError("The last Excel data column precedes the first data column."))
    return out
end

"""Return worksheet names in workbook order, without importing any table."""
function excel_sheet_names(path::AbstractString)::Vector{String}
    # Listing sheets needs only the workbook directory, not every cell/style.
    zip = ZipArchives.ZipReader(read(path))
    workbook = _excel_zip_xml(zip, "xl/workbook.xml")
    names = String[]
    for node in XLSX.XML.eachelement(workbook)
        _excel_xml_name(node) == "sheets" || continue
        for sheet in XLSX.XML.eachelement(node)
            _excel_xml_name(sheet) == "sheet" || continue
            push!(names, String(get(sheet, "name", "")))
        end
    end
    return names
end

function _excel_import_sheet_name(xf, sheet)
    names = String.(XLSX.sheetnames(xf))
    if sheet isa Integer && !(sheet isa Bool)
        1 <= sheet <= length(names) || throw(ArgumentError("Excel worksheet index is out of range."))
        return names[Int(sheet)]
    elseif sheet isa AbstractString
        String(sheet) in names || throw(ArgumentError("Excel worksheet does not exist: $sheet."))
        return String(sheet)
    end
    throw(ArgumentError("Excel worksheet must be selected by its name or a positive integer index."))
end

# XLSX 0.12 uses XML.jl. Use its already-loaded parser for the small amount of
# OOXML layout information that the public data iterator does not expose.
# Cell types, shared strings, numbers, and cached formulas still use XLSX.jl.
_excel_xml_name(node) = last(split(something(XLSX.XML.tag(node), ""), ':'))
function _excel_xml_root(bytes)
    doc = parse(String(bytes), XLSX.XML.Node)
    for node in XLSX.XML.eachelement(doc)
        return node
    end
    throw(ArgumentError("Excel XML part has no document element."))
end
function _excel_zip_xml(zip, name)
    data = ZipArchives.zip_readentry(zip, name)
    _excel_xml_root(data isa Tuple ? first(data) : data)
end

function _excel_import_ref(ref::AbstractString)
    m = match(r"^\$?([A-Za-z]+)\$?([1-9][0-9]*)$", ref)
    m === nothing && throw(ArgumentError("Invalid Excel cell reference: $ref."))
    length(m.captures[1]) <= 3 || throw(ArgumentError("Excel column reference is outside worksheet limits: $ref."))
    col = _col_index(uppercase(m.captures[1]))
    row = tryparse(Int, m.captures[2])
    row !== nothing && 1 <= row <= _EXCEL_IMPORT_MAX_ROWS && 1 <= col <= _EXCEL_IMPORT_MAX_COLS ||
        throw(ArgumentError("Excel cell reference is outside worksheet limits: $ref."))
    return (row, col)
end
function _excel_import_range(ref::AbstractString)
    parts = split(ref, ':')
    length(parts) in (1, 2) || throw(ArgumentError("Invalid Excel cell range: $ref."))
    r1, c1 = _excel_import_ref(first(parts))
    r2, c2 = _excel_import_ref(last(parts))
    r2 >= r1 && c2 >= c1 || throw(ArgumentError("Reversed Excel cell range: $ref."))
    return (r1, c1, r2, c2)
end

function _excel_import_layout(path::String, sheet_name::String)
    zip = ZipArchives.ZipReader(read(path))
    workbook = _excel_zip_xml(zip, "xl/workbook.xml")
    relation_id = nothing
    for sheets in XLSX.XML.eachelement(workbook)
        _excel_xml_name(sheets) == "sheets" || continue
        for sheet in XLSX.XML.eachelement(sheets)
            get(sheet, "name", "") == sheet_name || continue
            for (key, value) in XLSX.XML.attributes(sheet)
                occursin(':', key) && last(split(key, ':')) == "id" && (relation_id = value)
            end
        end
    end
    relation_id === nothing && throw(ArgumentError("Excel worksheet relationship is missing."))
    part = nothing
    for relation in XLSX.XML.eachelement(_excel_zip_xml(zip, "xl/_rels/workbook.xml.rels"))
        get(relation, "Id", "") == relation_id || continue
        get(relation, "TargetMode", "") == "External" &&
            throw(ArgumentError("External worksheet relationships are not supported."))
        target = get(relation, "Target", "")
        part = replace(normpath(startswith(target, "/") ? target[2:end] : "xl/" * target), '\\' => '/')
    end
    part === nothing && throw(ArgumentError("Excel worksheet XML part is missing."))
    root = _excel_zip_xml(zip, part)
    hidden_rows, hidden_columns = BitSet(), BitSet()
    merges = NTuple{4,Int}[]
    max_row = max_col = cell_count = 0
    for node in XLSX.XML.eachelement(root)
        tag = _excel_xml_name(node)
        if tag == "dimension"
            ref = get(node, "ref", "")
            if !isempty(ref)
                _, _, r, c = _excel_import_range(ref)
                max_row, max_col = max(max_row, r), max(max_col, c)
            end
        elseif tag == "cols"
            for col in XLSX.XML.eachelement(node)
                get(col, "hidden", "0") in ("1", "true") || continue
                lo, hi = tryparse(Int, get(col, "min", "")), tryparse(Int, get(col, "max", ""))
                lo !== nothing && hi !== nothing && 1 <= lo <= hi <= _EXCEL_IMPORT_MAX_COLS ||
                    throw(ArgumentError("Invalid hidden Excel column range."))
                union!(hidden_columns, lo:hi)
            end
        elseif tag == "mergeCells"
            for merge in XLSX.XML.eachelement(node)
                _excel_xml_name(merge) == "mergeCell" || continue
                range = _excel_import_range(get(merge, "ref", ""))
                push!(merges, range)
                max_row, max_col = max(max_row, range[3]), max(max_col, range[4])
            end
        elseif tag == "sheetData"
            previous_row = 0
            for row in XLSX.XML.eachelement(node)
                _excel_xml_name(row) == "row" || continue
                r = parse(Int, get(row, "r", string(previous_row + 1)))
                1 <= r <= _EXCEL_IMPORT_MAX_ROWS || throw(ArgumentError("Invalid Excel row index."))
                previous_row = r
                max_row = max(max_row, r)
                get(row, "hidden", "0") in ("1", "true") && push!(hidden_rows, r)
                previous_col = 0
                for cell in XLSX.XML.eachelement(row)
                    _excel_xml_name(cell) == "c" || continue
                    ref = get(cell, "r", "")
                    cr, cc = isempty(ref) ? (r, previous_col + 1) : _excel_import_ref(ref)
                    cr == r || throw(ArgumentError("Excel cell $ref disagrees with its enclosing row $r."))
                    previous_col = cc
                    max_col = max(max_col, cc)
                    cell_count += 1
                    cell_count <= _EXCEL_IMPORT_MAX_CELLS ||
                        throw(ArgumentError("Excel worksheet exceeds the $(_EXCEL_IMPORT_MAX_CELLS)-cell import limit."))
                end
            end
        end
    end
    return (; hidden_rows, hidden_columns, merges, max_row, max_col)
end

_excel_import_blank(v) = _xblank(v) || (v isa AbstractString && isempty(strip(v)))

function _excel_import_value(values, merges, r, c)
    value = get(values, (r, c), missing)
    _excel_import_blank(value) || return value
    for (r1, c1, r2, c2) in merges
        r1 <= r <= r2 && c1 <= c <= c2 || continue
        return get(values, (r1, c1), missing)
    end
    return value
end

function _excel_import_unique_names(headers, columns)
    used, names = Set{String}(), String[]
    for (header, c) in zip(headers, columns)
        base = isempty(header) ? "Column $c" : header
        name, suffix = base, 2
        while name in used
            name = "$base ($suffix)"
            suffix += 1
        end
        push!(used, name)
        push!(names, name)
    end
    return names
end

"""Parsed worksheet, reusable while editing import settings. Treat as read-only."""
struct ExcelImportSource{L}
    path::String
    name::String
    layout::L
    values::Dict{Tuple{Int,Int},Any}
end

"""Read cell values and layout once. Call `read_excel_import` to apply settings."""
function prepare_excel_import(path::AbstractString; sheet=1)
    _excel_retry(String(path)) do xf
        name = _excel_import_sheet_name(xf, sheet)
        layout = _excel_import_layout(String(path), name)
        values = Dict{Tuple{Int,Int},Any}()
        for row in XLSX.eachrow(xf[name])
            r = XLSX.row_number(row)
            for c in keys(row.rowcells)
                cell = XLSX.getcell(row, c)
                value = XLSX.iserror(cell) ? XLSX.geterror(cell) : row[c]
                _xblank(value) || (values[(r, c)] = value)
            end
        end
        return ExcelImportSource(abspath(path), name, layout, values)
    end
end

"""
    read_excel_import(path, settings::AbstractDict; sheet = 1) -> DataTable

Import one worksheet with Excel-wizard settings. All coordinates are 1-based
Excel coordinates, including omitted XML rows. `data_end=0` ends at the last
selected nonblank value (including an explicit merged range); `column_end=0`
uses the sheet extent. Hidden rows/columns are skipped by default. Empty
interior rows are preserved. Suppression removes a column only when both its
selected headers and selected values are blank, retaining unmeasured responses
with a header. Merged values are replicated only inside explicit merge ranges.

Multiple header rows are joined with `" / "`; duplicate names get `" (2)"`
suffixes. Numeric Excel cells stay numeric and strings stay strings. Formulas
use the workbook's cached values and are not recalculated. The full settings
and original row/column coordinates are stored in `metadata["excel_import"]`.
`read_excel` remains the legacy importer with unchanged defaults.
"""
function read_excel_import(path::AbstractString, settings::AbstractDict; sheet = 1)::DataTable
    setup = _excel_import_settings(settings)
    return _excel_import_table(prepare_excel_import(path; sheet), setup)
end

read_excel_import(source::ExcelImportSource, settings::AbstractDict)::DataTable =
    _excel_import_table(source, _excel_import_settings(settings))

function _excel_import_table(source::ExcelImportSource, setup)::DataTable
    path, name, layout, values = source.path, source.name, source.layout, source.values
    first_row, first_col = setup["data_start"], setup["data_column"]
    last_col = setup["column_end"] == 0 ? layout.max_col : setup["column_end"]
    first_col <= last_col <= layout.max_col || throw(ArgumentError("Excel data columns are outside the worksheet extent."))
    first_row <= layout.max_row || throw(ArgumentError("Excel data starts after the worksheet extent."))
    setup["data_end"] <= layout.max_row || throw(ArgumentError("Excel data ends after the worksheet extent."))
    header_rows = setup["headers"] ? collect(setup["header_start"]:(setup["header_start"] + setup["header_rows"] - 1)) : Int[]
    !isempty(header_rows) && last(header_rows) > layout.max_row &&
        throw(ArgumentError("Excel headers are outside the worksheet extent."))
    setup["skip_hidden_rows"] && filter!(r -> r ∉ layout.hidden_rows, header_rows)
    cols = [c for c in first_col:last_col if !setup["skip_hidden_columns"] || c ∉ layout.hidden_columns]
    isempty(cols) && throw(ArgumentError("No visible Excel columns remain in the selected range."))
    merges = setup["replicate_merged"] ? layout.merges : NTuple{4,Int}[]
    last_row = setup["data_end"]
    if last_row == 0
        selected = Set(cols)
        for ((r, c), v) in values
            !_excel_import_blank(v) && c in selected && r >= first_row && (!setup["skip_hidden_rows"] || r ∉ layout.hidden_rows) &&
                (last_row = max(last_row, r))
        end
        for (r1, c1, r2, c2) in merges
            r2 >= first_row && any(c -> c1 <= c <= c2, cols) || continue
            _excel_import_blank(get(values, (r1, c1), missing)) && continue
            r = r2
            while setup["skip_hidden_rows"] && r in layout.hidden_rows && r >= max(r1, first_row)
                r -= 1
            end
            r >= max(r1, first_row) && (last_row = max(last_row, r))
        end
    end
    last_row >= first_row || throw(ArgumentError("The selected Excel range has no data values."))
    rows = [r for r in first_row:last_row if !setup["skip_hidden_rows"] || r ∉ layout.hidden_rows]
    isempty(rows) && throw(ArgumentError("No visible Excel rows remain in the selected range."))
    # Bound the work before looking up every cell. This also limits sparse
    # worksheets with a distant accidental value and very large selections.
    (length(rows) + length(header_rows)) * length(cols) <= _EXCEL_IMPORT_MAX_CELLS ||
        throw(ArgumentError("Selected Excel range exceeds the $(_EXCEL_IMPORT_MAX_CELLS)-cell import limit; choose a smaller range."))
    value_at(r, c) = _excel_import_value(values, merges, r, c)
    source_headers = String[]
    for c in cols
        parts = String[]
        for r in header_rows
            v = value_at(r, c)
            _excel_import_blank(v) && continue
            label = string(v)
            (isempty(parts) || last(parts) != label) && push!(parts, label)
        end
        push!(source_headers, join(parts, " / "))
    end
    keep = [!setup["suppress_empty_columns"] || !isempty(source_headers[i]) ||
            any(r -> !_excel_import_blank(value_at(r, c)), rows) for (i, c) in enumerate(cols)]
    suppressed = cols[.!keep]
    cols, source_headers = cols[keep], source_headers[keep]
    isempty(cols) && throw(ArgumentError("The selected Excel range has no nonempty columns."))
    any(!_excel_import_blank(value_at(r, c)) for r in rows for c in cols) ||
        throw(ArgumentError("The selected Excel range has no data values."))
    names = _excel_import_unique_names(source_headers, cols)
    columns = Column[Column(nm, _excel_column_data([value_at(r, c) for r in rows]))
                     for (nm, c) in zip(names, cols)]
    metadata = Dict{String,Any}("excel_import" => Dict{String,Any}(
        "path" => abspath(path), "sheet" => name, "settings" => setup,
        "source_rows" => rows, "source_columns" => cols,
        "source_column_letters" => _col_letters.(cols), "source_headers" => source_headers,
        "header_rows" => header_rows, "range" => "$(_col_letters(first_col))$first_row:$(_col_letters(last_col))$last_row",
        "skipped_hidden_rows" => setup["skip_hidden_rows"] ? [r for r in first_row:last_row if r in layout.hidden_rows] : Int[],
        "skipped_hidden_columns" => setup["skip_hidden_columns"] ? [c for c in first_col:last_col if c in layout.hidden_columns] : Int[],
        "suppressed_empty_columns" => suppressed,
    ))
    return DataTable(name; columns, metadata)
end
