const _AUGMENT_SOURCE = Ref{Any}(nothing)
const _AUGMENT_PREVIEW = Ref{Any}(nothing)
const _AUGMENT_SOURCE_ID = Ref(0)
const _AUGMENT_PREVIEW_ID = Ref(0)

function _augment_columns(table)
    stored = get(table.metadata, "augment_design_spec", get(table.metadata, "easy_doe_spec",
        get(table.metadata, "custom_design_spec", get(table.metadata, "doe", Dict()))))
    fs = get(stored, "factors", [])
    rs = get(stored, "responses", [])
    columns = Any[]
    for c in table.columns
        numeric = c.data_type == :Numeric
        values = [v for v in c.data if !ismissing(v) && (numeric ? v isa Real && isfinite(v) : v isa AbstractString)]
        unique_values = unique(values)
        low = numeric && !isempty(values) ? string(minimum(values)) : ""
        high = numeric && !isempty(values) ? string(maximum(values)) : ""
        kind = numeric ? (c.modeling_type == :Continuous ? "continuous" : "discrete_numeric") : "categorical"
        factor = findfirst(f -> get(f, "name", "") == c.name, fs)
        response = any(r -> get(r, "name", "") == c.name, rs)
        data = Dict{String,Any}("name" => c.name, "numeric" => numeric, "role" => response ? "response" : "none",
            "kind" => kind, "low" => low, "high" => high, "levels" => string.(unique_values[1:min(end, 21)]))
        if factor !== nothing
            merge!(data, Dict(k => v for (k,v) in fs[factor] if k in ("kind", "low", "high", "levels")))
            data["role"] = "factor"
        end
        push!(columns, data)
    end
    # Saved powers follow the saved factor order, not the table's column order.
    order = [f["name"] for f in fs]
    terms = get(stored, "terms", nothing)
    table_order = [c["name"] for c in columns if c["role"] == "factor"]
    if terms isa AbstractVector && Set(order) == Set(table_order) && all(t -> t isa AbstractVector && length(t) == length(order), terms)
        terms = [[t[findfirst(==(name), order)] for name in table_order] for t in terms]
    else
        terms = nothing
    end
    return columns, terms
end

function _augment_metrics(rows, factors, terms)
    X, _ = JDoEStats.model_matrix(rows, factors, terms)
    rank = JDoEStats.LinearAlgebra.rank(X)
    data = Dict{String,Any}("runs" => length(rows), "parameters" => size(X, 2), "rank" => rank,
        "d_efficiency" => nothing, "average_variance" => nothing)
    if rank == size(X, 2)
        ev = JDoEStats.evaluate_design(rows, factors, terms)
        data["d_efficiency"] = ev.d_efficiency
        data["average_variance"] = ev.average_variance / length(rows)
    end
    return data
end

function _desktop_augment(request, operation)
    if operation == "augment_design_open"
        path = url_to_path(_desktop_string(request, "path"))
        table = read_document(path)
        n_rows(table) > 0 || throw(ArgumentError("Choose a table with existing experimental runs."))
        columns, terms = _augment_columns(table)
        source = deepcopy(table)
        jdoe_add_recent(path)
        _AUGMENT_SOURCE_ID[] += 1
        _AUGMENT_SOURCE[] = (id = _AUGMENT_SOURCE_ID[], table = source, path)
        _AUGMENT_PREVIEW[] = nothing
        SESSION[] = Session(table, path, ["Open( $(script_string(path)) );"])
        _DESKTOP_OFFSET[] = 0
        _desktop_clear_report!()
        return Dict("source_id" => _AUGMENT_SOURCE_ID[], "path" => path, "title" => table.name,
            "runs" => n_rows(table), "excluded" => count(table.row_states.excluded),
            "columns" => columns, "saved_terms" => terms,
            "warnings" => get(table.metadata, "import_warnings", String[]))
    end
    source = _AUGMENT_SOURCE[]
    id = _desktop_integer(request, "source_id"; min = 1)
    source !== nothing && source.id == id || throw(ArgumentError("The source table changed. Open the design file again."))
    if operation == "augment_design_table"
        preview = _AUGMENT_PREVIEW[]
        pid = _desktop_integer(request, "preview_id"; min = 1)
        preview !== nothing && preview.id == pid && preview.source_id == id || throw(ArgumentError("Generate a current augmentation preview first."))
        table = deepcopy(preview.result.table)
        SESSION[] = Session(table, table.name, ["Open( $(script_string(source.path)) );", preview.result.script])
        _DESKTOP_OFFSET[] = 0
        _desktop_clear_report!()
        return "Created Augmented Design: $(n_rows(table)) runs."
    end
    model = _desktop_string(request, "model"; default = "main")
    terms = model == "saved" ? get(request, "terms", nothing) : _easy_terms(get(request, "factors", []), model)
    normalized = merge(request, Dict("terms" => terms, "alias_terms" => []))
    spec = _desktop_design_spec(normalized)
    for r in spec.responses
        has_column(source.table, r.name) && column(source.table, r.name).data_type == :Numeric ||
            throw(ArgumentError("Choose a numeric source column as response $(r.name)."))
    end
    runs = _desktop_integer(request, "added_runs"; min = 1, max = max(0, 2000 - n_rows(source.table)))
    starts = _desktop_integer(request, "starts"; default = 10, min = 1, max = 50)
    seed = _desktop_integer(request, "seed"; default = 12345)
    criterion = Symbol(_desktop_string(request, "criterion"; default = "d"))
    order = Symbol(_desktop_string(request, "run_order"; default = "randomize"))
    result = JDoEStats.augment_design(source.table, spec.factors, spec.terms; runs, responses = spec.responses,
        criterion, starts, seed, run_order = order)
    before = _augment_metrics(JDoEStats._augmentation_rows(source.table, spec.factors), spec.factors, spec.terms)
    after = _augment_metrics(result.rows, spec.factors, spec.terms)
    result.table.metadata["augment_design_spec"] = deepcopy(normalized)
    result.table.metadata["augmentation"]["source_path"] = source.path
    _AUGMENT_PREVIEW_ID[] += 1
    _AUGMENT_PREVIEW[] = (id = _AUGMENT_PREVIEW_ID[], source_id = id, result)
    columns = vcat(getfield.(spec.factors, :name), getfield.(spec.responses, :name))
    display(v) = ismissing(v) ? "" : string(v)
    return Dict("preview_id" => _AUGMENT_PREVIEW_ID[], "source_id" => id,
        "original_runs" => n_rows(source.table), "added_runs" => runs, "total_runs" => n_rows(result.table),
        "columns" => columns, "rows" => [[display(column(result.table, c).data[r]) for c in columns] for r in 1:n_rows(result.table)],
        "excluded_rows" => findall(result.table.row_states.excluded), "before" => before, "after" => after)
end
