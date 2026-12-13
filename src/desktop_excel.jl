# The wizard prepares a separate table. Only Import publishes it to the session.
const _DESKTOP_EXCEL_PREVIEW = Ref{Any}(nothing)
const _DESKTOP_EXCEL_SOURCE = Ref{Any}(nothing)

function _desktop_excel(request, operation)
    generation = _desktop_integer(request, "table_generation"; max=typemax(Int))
    generation == _DESKTOP_TABLE_GENERATION[] && SESSION[].table === _DESKTOP_TABLE_IDENTITY[] ||
        throw(ArgumentError("The data table has changed. Reopen the Excel Import Wizard."))
    supplied = _desktop_string(request, "path")
    path = abspath(expanduser(url_to_path(supplied)))
    lowercase(splitext(path)[2]) in (".xlsx", ".xlsm") ||
        throw(ArgumentError("Excel Import Wizard requires an .xlsx or .xlsm workbook."))
    isfile(path) || throw(ArgumentError("Excel workbook not found: $path"))
    if operation == "excel_import_source"
        _DESKTOP_EXCEL_PREVIEW[] = nothing
        _DESKTOP_EXCEL_SOURCE[] = nothing
        sheets = _optional_call(:JDoEConnectors, :excel_sheet_names, path)
        return Dict("path"=>supplied, "table_generation"=>generation, "sheets"=>sheets)
    end
    sheet = _desktop_string(request, "sheet")
    settings = get(request, "settings", nothing)
    settings isa AbstractDict || throw(ArgumentError("Excel import settings must be an object."))
    revision = _desktop_integer(request, "revision"; min=1, max=typemax(Int))
    show_all = _desktop_boolean(request, "show_all_rows"; default=true)
    key = Dict("path"=>supplied, "sheet"=>sheet, "settings"=>deepcopy(settings),
        "revision"=>revision, "table_generation"=>generation, "show_all_rows"=>show_all)
    fingerprint() = open(io -> bytes2hex(JDoEData.SHA.sha256(io)), path)
    if operation == "excel_import_preview"
        # A failed refresh must not leave an older preview eligible for import.
        previous = _DESKTOP_EXCEL_PREVIEW[]
        _DESKTOP_EXCEL_PREVIEW[] = nothing
        digest = fingerprint()
        cached = _DESKTOP_EXCEL_SOURCE[]
        if cached === nothing || cached.path != path || cached.sheet != sheet || cached.digest != digest
            _DESKTOP_EXCEL_SOURCE[] = nothing
            source = _optional_call(:JDoEConnectors, :prepare_excel_import, path; sheet)
            digest == fingerprint() || throw(ArgumentError("The Excel workbook changed while being read. Refresh the preview."))
            cached = (path=path, sheet=sheet, digest=digest, source=source)
            _DESKTOP_EXCEL_SOURCE[] = cached
        end
        # A display-only change can reuse the full prepared table too.
        table = if previous !== nothing && previous.path == path && previous.digest == digest &&
                previous.key["sheet"] == sheet && previous.key["settings"] == settings &&
                previous.key["table_generation"] == generation
            previous.table
        else
            _optional_call(:JDoEConnectors, :read_excel_import, cached.source, settings)
        end
        digest == fingerprint() || throw(ArgumentError("The Excel workbook changed while being read. Refresh the preview."))
        # Keep FFI payloads bounded; this affects the preview only, never import.
        limit = min(n_rows(table), show_all ? max(1, div(100_000, max(1,length(table.columns)))) : 50)
        page = table_page(table, 0, limit)
        data = copy(key)
        merge!(data, Dict("columns"=>page["columns"], "rows"=>page["rows"],
            "total_rows"=>n_rows(table), "total_columns"=>length(table.columns),
            "preview_truncated"=>length(page["rows"]) < n_rows(table),
            "source_rows"=>table.metadata["excel_import"]["source_rows"][1:length(page["rows"])],
            "import_settings"=>table.metadata["excel_import"]))
        table.metadata["excel_import"]["source_sha256"] = digest
        _DESKTOP_EXCEL_PREVIEW[] = (key=key, table=table, digest=digest, path=path)
        return data
    end
    preview = _DESKTOP_EXCEL_PREVIEW[]
    preview !== nothing && preview.key == key && preview.path == path ||
        throw(ArgumentError("Refresh the Excel preview with these settings before importing."))
    preview.digest == fingerprint() || begin
        _DESKTOP_EXCEL_PREVIEW[] = nothing
        throw(ArgumentError("The Excel workbook changed after preview. Refresh the preview before importing."))
    end
    # All validation and reading has succeeded; publish exactly the reviewed data.
    jdoe_add_recent(path)
    SESSION[].table = preview.table
    SESSION[].source = path
    empty!(SESSION[].script)
    record!(SESSION[], "// Excel import: " * replace(sheet, '\n'=>' ', '\r'=>' ') *
        "; settings and source coordinates are saved in table metadata.")
    _DESKTOP_OFFSET[] = 0
    _desktop_clear_report!()
    _DESKTOP_EXCEL_PREVIEW[] = nothing
    _DESKTOP_EXCEL_SOURCE[] = nothing
    return Dict("path"=>supplied, "sheet"=>sheet, "imported_rows"=>n_rows(SESSION[].table),
        "imported_columns"=>length(SESSION[].table.columns))
end
