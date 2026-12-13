# Independent preview state; fitting always reads the current active table.
const _DSD_PREVIEW = Ref{Any}(nothing)
const _DSD_PREVIEW_ID = Ref(0)
const _DSD_FIT_SOURCE = Ref{Any}(nothing)
const _DSD_FIT_SOURCE_ID = Ref(0)

function _dsd_spec(request)
    spec = _desktop_design_spec(merge(request, Dict("terms" => _easy_terms(get(request, "factors", []), "main"), "alias_terms" => [])))
    2 <= length(spec.factors) <= 30 || throw(ArgumentError("Specify 2–30 continuous factors."))
    all(f -> f.kind == :continuous, spec.factors) || throw(ArgumentError("This definitive screening builder supports continuous factors. Use Custom Design for categorical factors."))
    # Only exact constructions are offered by this desktop workflow.
    orders = [n for n in 2:2:40 if n >= length(spec.factors) && (n == 2 || JDoEStats._paley_conference(n) !== nothing)]
    return spec, orders
end

function _desktop_screening(request, operation)
    if operation == "dsd_fit_source"
        table = require_table(SESSION[])
        _DSD_FIT_SOURCE_ID[] += 1
        _DSD_FIT_SOURCE[] = (id = _DSD_FIT_SOURCE_ID[], table)
        stored = get(table.metadata, "definitive_screening_spec", get(table.metadata, "doe", Dict()))
        return Dict("source_id" => _DSD_FIT_SOURCE_ID[], "title" => table.name,
            "columns" => [Dict("name" => c.name, "continuous" => c.modeling_type == :Continuous) for c in table.columns if c.data_type == :Numeric],
            "factors" => [f["name"] for f in get(stored, "factors", [])],
            "responses" => [r["name"] for r in get(stored, "responses", [])])
    elseif operation == "dsd_fit"
        source = _DSD_FIT_SOURCE[]
        id = _desktop_integer(request, "source_id"; min = 1)
        table = require_table(SESSION[])
        source !== nothing && source.id == id && source.table === table || throw(ArgumentError("The active table changed. Reload columns before fitting."))
        response = _desktop_string(request, "response")
        names = _desktop_names(request, "factors")
        method = Symbol(_desktop_string(request, "method"; default = "main"))
        max_added = _desktop_integer(request, "max_added"; default = 4, min = 0, max = 20)
        result = JDoEStats.fit_definitive_screening(table, response, names; method, max_added)
        fit = result.fit
        children = JDoEPlatforms._sls_core_nodes(fit, 0.95; intervals = true)
        push!(children, OutlineNode("Effect Tests", JDoEPlatforms._effect_test_table(fit.effect_tests)))
        append!(children, TextNode.(fit.warnings))
        method == :bic && push!(children, TextNode("Forward BIC selection retains all main effects and at least two residual degrees of freedom. Post-selection p-values and confidence intervals are exploratory."))
        report = AnalysisReport(:FitModel, Dict(:Y => [Symbol(response)], :effects => fit.effects), OutlineNode("Screening fit: $response", children))
        finite(v) = isfinite(v) ? v : nothing
        return Dict("source_id" => id, "response" => response, "method" => string(method),
            "report_text" => render_text(report), "n" => fit.n, "omitted" => result.omitted,
            "rank" => fit.rank, "df_error" => fit.df_error, "rsquare" => finite(fit.rsquare),
            "rmse" => finite(fit.rmse), "bic" => result.bic,
            "selection" => [Dict("term" => p.term, "bic" => p.bic) for p in result.path],
            "terms" => fit.terms, "estimates" => finite.(fit.estimate), "pvalues" => finite.(fit.pvalue),
            "rows" => fit.rows, "fitted" => finite.(fit.fitted), "residuals" => finite.(fit.residuals))
    elseif operation == "dsd_table"
        saved = _DSD_PREVIEW[]
        id = _desktop_integer(request, "preview_id"; min = 1)
        saved !== nothing && saved.id == id || throw(ArgumentError("Generate a current definitive screening preview first."))
        table = deepcopy(saved.table)
        SESSION[] = Session(table, table.name, [saved.script])
        _DESKTOP_OFFSET[] = 0
        _desktop_clear_report!()
        return "Created Definitive Screening Design: $(n_rows(table)) runs."
    end
    spec, orders = _dsd_spec(request)
    operation == "dsd_spec" && return Dict("orders" => orders, "runs" => [2n+1 for n in orders])
    order = _desktop_integer(request, "order"; default = first(orders), min = 2, max = 40)
    order in orders || throw(ArgumentError("Choose one of the available exact conference orders."))
    seed = _desktop_integer(request, "seed"; default = 12345)
    run_order = Symbol(_desktop_string(request, "run_order"; default = "randomize"))
    result = JDoEStats.definitive_screening_design(spec.factors; responses = spec.responses,
        extra_runs = order - length(spec.factors), seed, run_order)
    table = deepcopy(result.table)
    for response in table.metadata["doe"]["responses"], key in ("lower", "upper", "importance")
        isfinite(response[key]) || (response[key] = nothing)
    end
    # Keep response goals/detection limits and factor units in the saved setup,
    # and attach units to columns for downstream analysis/display.
    table.metadata["definitive_screening_spec"] = deepcopy(request)
    table.metadata["definitive_screening"] = Dict("order" => order, "orthogonal" => result.info[:orthogonal], "seed" => seed)
    for raw in vcat(get(request, "factors", []), get(request, "responses", []))
        units = get(raw, "units", "")
        units isa AbstractString && !isempty(strip(units)) && push!(column(table, raw["name"]).properties, Units(units))
    end
    # A minimal DSD is often saturated for all squares; save an estimable main
    # model as the directly executable script. The fit window selects curvature.
    ms = JDoEStats.model_script(spec.factors, JDoEStats.main_effects_model(length(spec.factors)), spec.responses)
    table.table_scripts = [s for s in table.table_scripts if s.name != "Model"]
    if !isempty(spec.responses)
        ms = chop(ms) * ", Run());"
        push!(table.table_scripts, TableScript("Model", ms))
    end
    X, _ = JDoEStats.model_matrix(result.rows, spec.factors, JDoEStats.main_effects_model(length(spec.factors)))
    _DSD_PREVIEW_ID[] += 1
    _DSD_PREVIEW[] = (id = _DSD_PREVIEW_ID[], table, script = result.script)
    return Dict("preview_id" => _DSD_PREVIEW_ID[], "runs" => n_rows(table), "order" => order,
        "orthogonal" => result.info[:orthogonal], "rank" => JDoEStats.LinearAlgebra.rank(X),
        "parameters" => length(spec.factors) + 1, "columns" => [f.name for f in spec.factors],
        "rows" => [[string(column(table, f.name).data[i]) for f in spec.factors] for i in 1:n_rows(table)])
end
