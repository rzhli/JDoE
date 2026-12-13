# Easy DOE owns its design and response data independently of the active table.
# Sharing the calculation path with Custom Design does not share preview state.
const _EASY_DESIGN = Ref{Any}(nothing)
const _EASY_DESIGN_ID = Ref(0)
const _EASY_DATA = Ref{Any}(nothing)

function _easy_terms(factors, model)
    model in ("main", "partial_interactions", "interactions", "rsm") || throw(ArgumentError("Unknown Easy DOE model."))
    k = length(factors)
    terms = vcat([zeros(Int, k)], [[Int(i == j) for j in 1:k] for i in 1:k])
    if model in ("interactions", "rsm")
        for i in 1:k, j in (i + 1):k
            term = zeros(Int, k); term[i] = term[j] = 1
            push!(terms, term)
        end
    end
    if model == "rsm"
        for i in 1:k
            factors[i]["kind"] == "continuous" || continue
            term = zeros(Int, k); term[i] = 2
            push!(terms, term)
        end
    end
    return terms
end

function _easy_spec(request, model = "main")
    base = _desktop_design_spec(merge(request, Dict("terms" => _easy_terms(get(request, "factors", []), "main"), "alias_terms" => [])))
    isempty(base.responses) && throw(ArgumentError("Easy DOE needs at least one response."))
    terms = _easy_terms(request["factors"], model)
    aliases = model == "partial_interactions" ? _easy_terms(request["factors"], "interactions")[length(terms)+1:end] : []
    normalized = merge(request, Dict("terms" => terms, "alias_terms" => aliases, "model" => model))
    if model == "partial_interactions"
        normalized["interaction_method"] = Dict("version" => 1, "design" => "bayesian_d",
            "prior_precision" => 1.0, "selection" => "forward_bic", "minimum_error_df" => 2)
        # Bound the expanded (including nominal contrasts) search matrix.
        _desktop_design_spec(merge(normalized, Dict("terms" => vcat(terms, aliases))))
    end
    return _desktop_design_spec(normalized), normalized
end

function _easy_saved(request)
    id = _desktop_integer(request, "preview_id"; min = 1)
    saved = _EASY_DESIGN[]
    saved !== nothing && saved.id == id || throw(ArgumentError("The Easy DOE design has changed. Generate the design again."))
    return saved
end

function _easy_table(saved)
    current = _EASY_DATA[]
    if current === nothing || current.id != saved.id
        table = deepcopy(saved.result.table)
        table.name = "Easy DOE"
        for response in table.metadata["doe"]["responses"], key in ("lower", "upper", "importance")
            isfinite(response[key]) || (response[key] = nothing)
        end
        for factor in saved.result.factors
            factor.kind == :discrete_numeric && set_modeling_type!(table, factor.name, :Nominal)
        end
        table.metadata["easy_doe_spec"] = deepcopy(saved.request)
        _EASY_DATA[] = (id = saved.id, table, fits = Dict{String,Any}(), reports = Dict{String,Any}())
    end
    return _EASY_DATA[]
end

function _easy_data_snapshot(saved, data)
    factors = [f.name for f in saved.result.factors]
    responses = [r.name for r in saved.result.responses]
    columns = vcat(responses, factors)
    return Dict("preview_id" => saved.id, "columns" => columns,
        "rows" => [[ismissing(column(data.table, c).data[i]) ? "" : string(column(data.table, c).data[i]) for c in columns] for i in 1:n_rows(data.table)],
        "factors" => factors, "responses" => responses,
        "response_goals" => Dict(r.name => string(r.goal) for r in saved.result.responses),
        "simulation" => _easy_simulation_snapshot(saved, data),
        "simulated_responses" => [r for r in responses if "simulated" in _easy_response_sources(data, r)])
end

function _easy_effects(saved, terms = saved.result.terms)
    names = Symbol.(getfield.(saved.result.factors, :name))
    return [JDoEStats.Effect([names[i] for (i, p) in zip(term.factors, term.powers) for _ in 1:p], Symbol[], Symbol[])
            for term in terms if any(>(0), term.powers)]
end

function _easy_selected_terms(saved, data, response)
    spec, _ = _easy_spec(saved.request, "partial_interactions")
    terms = vcat(spec.terms, spec.aliases)
    sizes = [length(JDoEStats._term_names(t, spec.factors)) for t in terms]
    ends = cumsum(sizes); groups = [ends[i]-sizes[i]+1:ends[i] for i in eachindex(terms)]
    yraw = column(data.table, response).data
    rows = [i for i in eachindex(yraw) if !data.table.row_states.excluded[i] &&
        !ismissing(yraw[i]) && yraw[i] isa Real && isfinite(yraw[i])]
    n = length(rows); p = spec.parameters
    n >= p + 2 || throw(ArgumentError("At least $(p + 2) measured, non-excluded runs are needed to estimate main effects and retain two error degrees of freedom."))
    y = Float64[yraw[i] for i in rows]
    X, _ = JDoEStats.model_matrix(saved.result.rows[rows], spec.factors, terms)
    chosen = collect(1:length(spec.terms))
    floor_variance = eps(Float64) * max(sum(abs2, y .- sum(y)/n)/n, 1.0)
    function bic(indices)
        cols = reduce(vcat, collect.(groups[indices]))
        A = X[:, cols]
        JDoEStats.LinearAlgebra.rank(A) == length(cols) || return Inf
        residual = y - A * (A \ y)
        return n * log(max(sum(abs2, residual)/n, floor_variance)) + length(cols)*log(n)
    end
    current = bic(chosen)
    isfinite(current) || throw(ArgumentError("The measured runs cannot estimate every main effect independently."))
    path = Any[Dict("term" => "Main effects", "bic" => current)]
    for _ in 1:length(spec.aliases)
        best = 0; best_score = current
        for candidate in length(spec.terms)+1:length(terms)
            candidate in chosen && continue
            sum(sizes[chosen]) + sizes[candidate] <= n-2 || continue
            score = bic(vcat(chosen, candidate))
            if score < best_score - 1e-8; best = candidate; best_score = score; end
        end
        best == 0 && break
        push!(chosen, best); current = best_score
        push!(path, Dict("term" => join(JDoEStats._term_names(terms[best], spec.factors), ", "), "bic" => current))
    end
    return terms[chosen], path
end

function _easy_analysis(saved, data, response)
    partial = get(saved.request, "model", "main") == "partial_interactions"
    terms, selection = partial ? _easy_selected_terms(saved, data, response) : (saved.result.terms, Any[])
    effects = _easy_effects(saved, terms)
    fit_table = deepcopy(data.table)
    response_column = column(fit_table, response)
    values = Union{Missing,Float64}[fit_table.row_states.excluded[i] ? missing : v for (i,v) in enumerate(response_column.data)]
    index = findfirst(c -> c.name == response, fit_table.columns)
    fit_table.columns[index] = Column(response, values)
    fit = JDoEStats.fit_model(fit_table, response, effects)
    parameters = sum(length(JDoEStats._term_names(t, saved.result.factors)) for t in terms)
    fit.rank == parameters || throw(ArgumentError("The measured runs do not estimate every model term. Enter more responses or choose a smaller model."))
    fit.df_error > 0 || throw(ArgumentError("More measured runs than model parameters are needed to estimate error."))
    children = JDoEPlatforms._sls_core_nodes(fit, 0.95; intervals = true)
    "simulated" in _easy_response_sources(data, response) && push!(children, TextNode("This response includes simulated data."))
    push!(children, OutlineNode("Effect Tests", JDoEPlatforms._effect_test_table(fit.effect_tests)))
    append!(children, TextNode.(fit.warnings))
    if partial
        push!(children, TextNode("Interactions selected by forward BIC, retaining all main effects and at least two residual degrees of freedom. Post-selection inference is exploratory."))
        append!(children, [TextNode("$(step["term"]): BIC = $(step["bic"])") for step in selection])
    end
    colref(name) = ":" * script_string(String(name)) * "n"
    effect_text = join([join(colref.(effect.terms), " * ") for effect in effects], ", ")
    script = "Fit Model( Y( $(colref(response)) ), Effects( $effect_text ), Personality( \"Standard Least Squares\" ), Run );"
    report = AnalysisReport(:FitModel, Dict(:Y => [Symbol(response)], :effects => effects),
        OutlineNode("Response $response", children); script = [script])
    data.fits[response] = fit
    data.reports[response] = report
    finite(v) = isfinite(v) ? v : nothing
    return Dict("preview_id" => saved.id, "response" => response, "report_text" => render_text(report),
        "metrics" => Dict("n" => fit.n, "rsquare" => finite(fit.rsquare), "rmse" => finite(fit.rmse)),
        "terms" => fit.terms, "estimates" => finite.(fit.estimate), "selection" => selection,
        "fitted" => finite.(fit.fitted), "residuals" => finite.(fit.residuals), "rows" => fit.rows)
end

# Definition files use native table metadata and do not replace the active table.
function _easy_validate_part(definition, part)
    values = get(definition, part, nothing)
    values isa AbstractVector && !isempty(values) || throw(ArgumentError("The $part definition is empty."))
    if part == "factors"
        _desktop_design_spec(Dict("factors" => values, "responses" => []))
    else
        name = "Template factor"
        while any(v -> v isa AbstractDict && get(v, "name", "") == name, values); name *= "_"; end
        _desktop_design_spec(Dict("responses" => values,
            "factors" => [Dict("name" => name, "kind" => "continuous", "low" => -1, "high" => 1)]))
    end
    return values
end

function _easy_definition_file(request, operation)
    part = _desktop_string(request, "part")
    part in ("responses", "factors") || throw(ArgumentError("Unknown definition type."))
    path = abspath(_desktop_string(request, "path"))
    if operation == "easy_doe_definition_save"
        values = _easy_validate_part(request, part)
        table = DataTable("Easy DOE " * part; columns = [Column("Name", String[v["name"] for v in values])])
        table.metadata["easy_doe_template"] = Dict("version" => 1, "kind" => part, part => deepcopy(values))
        isempty(splitext(path)[2]) && (path *= ".jdoe")
        mktempdir(dirname(path)) do temporary
            source = save_table(table, joinpath(temporary, "definition.jdoe"))
            mv(source, path; force = true)
        end
        return Dict("path" => path, "part" => part)
    end
    table = load_table(path)
    definition = get(table.metadata, "easy_doe_template", get(table.metadata, "easy_doe_spec", nothing))
    definition isa AbstractDict || throw(ArgumentError("This file has no Easy DOE definitions."))
    if haskey(definition, "kind")
        get(definition, "version", 0) == 1 || throw(ArgumentError("Unsupported Easy DOE definition version."))
        definition["kind"] == part || throw(ArgumentError("Choose a $part definition file."))
    end
    values = _easy_validate_part(definition, part)
    other = part == "responses" ? "factors" : "responses"
    names = String[v["name"] for v in values]
    for value in get(request, other, [])
        get(value, "name", "") in names && throw(ArgumentError("Factor and response names must be unique."))
    end
    return Dict("part" => part, part => deepcopy(values))
end

function _easy_load_design(request)
    table = load_table(_desktop_string(request, "path"))
    definition = get(table.metadata, "easy_doe_spec", nothing)
    definition isa AbstractDict || throw(ArgumentError("Choose a saved Easy DOE design table."))
    model = _desktop_string(definition, "model"; default = "main")
    spec, normalized = _easy_spec(definition, model)
    n = n_rows(table)
    minimum = spec.parameters + (model == "partial_interactions" ? 2 : 1)
    minimum <= n <= 2000 || throw(ArgumentError("The saved design needs $(minimum)–2000 runs."))
    rows = [Float64[] for _ in 1:n]
    for factor in spec.factors
        has_column(table, factor.name) || throw(ArgumentError("Missing factor $(factor.name)."))
        for (i, value) in enumerate(column(table, factor.name).data)
            if factor.kind == :continuous
                value isa Real && !(value isa Bool) && isfinite(value) && factor.low <= value <= factor.high ||
                    throw(ArgumentError("Invalid value for $(factor.name), run $i."))
                push!(rows[i], JDoEStats._code_cont(factor, value))
            else
                levels = factor.kind == :discrete_numeric ? parse.(Float64, factor.levels) : factor.levels
                index = findfirst(level -> isequal(value, level), levels)
                index === nothing && throw(ArgumentError("Unknown level for $(factor.name), run $i."))
                push!(rows[i], Float64(index))
            end
        end
        set_modeling_type!(table, factor.name, factor.kind == :continuous ? :Continuous : :Nominal)
    end
    for response in spec.responses
        has_column(table, response.name) || throw(ArgumentError("Missing response $(response.name)."))
        raw = column(table, response.name).data
        all(v -> ismissing(v) || v isa Real && !(v isa Bool) && isfinite(v), raw) ||
            throw(ArgumentError("Response $(response.name) must contain finite numbers or missing values."))
        index = findfirst(c -> c.name == response.name, table.columns)
        table.columns[index] = Column(response.name, Union{Missing,Float64}[v for v in raw])
    end
    normalized["runs"] = n
    normalized["criterion"] = model == "partial_interactions" ? "bayesian_d" : model == "rsm" ? "i" : "d"
    script_index = findfirst(s -> s.name == "DOE Dialog", table.table_scripts)
    script = script_index === nothing ? "" : table.table_scripts[script_index].source
    result = JDoEStats.DesignResult(; kind = :custom, label = "Easy DOE", factors = spec.factors,
        responses = spec.responses, terms = spec.terms, rows, patterns = [JDoEStats._pattern(spec.factors, r) for r in rows],
        table, script, model_script = JDoEStats.model_script(spec.factors, spec.terms, spec.responses), info = Dict{Symbol,Any}())
    id = _EASY_DESIGN_ID[] + 1
    saved = (id, result, seed = get(normalized, "seed", 12345), seconds = 0.0, request = normalized)
    table.metadata["easy_doe_spec"] = deepcopy(normalized)
    data = (id, table, fits = Dict{String,Any}(), reports = Dict{String,Any}())
    answer = Dict("definition" => normalized, "specification" => _desktop_easy_doe(normalized, "easy_doe_spec"),
        "preview" => _easy_edited_preview(saved), "data" => _easy_data_snapshot(saved, data))
    # Commit only after all validation and diagnostics succeed.
    _EASY_DESIGN_ID[] = id; _EASY_DESIGN[] = saved; _EASY_DATA[] = data
    return answer
end

function _easy_edited_preview(saved)
    result = saved.result
    X, _ = JDoEStats.model_matrix(result.rows, result.factors, result.terms)
    rank = JDoEStats.LinearAlgebra.rank(X)
    parameters = size(X, 2)
    # Individual edits may temporarily make a design singular. Keep it editable,
    # but never display diagnostics computed for the previous factor settings.
    if rank < parameters
        return Dict("preview_id" => saved.id, "parameters" => parameters, "rank" => rank,
            "runs" => length(result.rows), "estimable" => false, "diagnostics" => Dict(),
            "columns" => getfield.(result.factors, :name),
            "rows" => [[string(JDoEStats._natural(f, row[j])) for (j, f) in enumerate(result.factors)] for row in result.rows])
    end
    spec, _ = _easy_spec(saved.request, get(saved.request, "model", "main"))
    ev = JDoEStats.evaluate_design(result; alias_terms = spec.aliases)
    preview = _desktop_design_preview(result, saved.id, saved.seconds, ev, _desktop_design_variance(result))
    preview["rank"] = rank
    preview["estimable"] = true
    return preview
end

function _easy_set_design_cell(saved, data, request)
    row = _desktop_integer(request, "row"; min = 1, max = length(saved.result.rows))
    name = _desktop_string(request, "column")
    index = findfirst(f -> f.name == name, saved.result.factors)
    index === nothing && throw(ArgumentError("Only factor cells can be edited in the design table."))
    factor = saved.result.factors[index]
    raw = _desktop_string(request, "value"; empty = true)
    if factor.kind == :continuous
        value = _doe_number(Dict("value" => raw), "value")
        factor.low <= value <= factor.high || throw(ArgumentError("$(factor.name) must be between $(factor.low) and $(factor.high)."))
        coded = JDoEStats._code_cont(factor, value)
    else
        levels = factor.kind == :discrete_numeric ? parse.(Float64, factor.levels) : factor.levels
        value = factor.kind == :discrete_numeric ? _doe_number(Dict("value" => raw), "value") : raw
        level = findfirst(==(value), levels)
        level === nothing && throw(ArgumentError("$(factor.name) must use one of these levels: $(join(levels, ", "))."))
        coded = Float64(level)
    end
    result = deepcopy(saved.result)
    result.rows[row][index] = coded
    result.patterns[row] = JDoEStats._pattern(result.factors, result.rows[row])
    column(result.table, name).data[row] = value
    has_column(result.table, "Pattern") && (column(result.table, "Pattern").data[row] = result.patterns[row])
    updated = merge(saved, (; result))
    table = deepcopy(data.table)
    column(table, name).data[row] = value
    has_column(table, "Pattern") && (column(table, "Pattern").data[row] = result.patterns[row])
    edited = (id = saved.id, table, fits = Dict{String,Any}(), reports = Dict{String,Any}())
    answer = Dict("preview_id" => saved.id, "preview" => _easy_edited_preview(updated),
        "data" => _easy_data_snapshot(updated, edited))
    # Preserve measurements and commit both representations only after validation.
    _EASY_DESIGN[] = updated
    _EASY_DATA[] = edited
    return answer
end

function _easy_simulation_terms(saved)
    spec, _ = _easy_spec(saved.request, get(saved.request, "model", "main"))
    return vcat(spec.terms, spec.aliases)
end

function _easy_simulation_snapshot(saved, data)
    labels = reduce(vcat, [JDoEStats._term_names(t, saved.result.factors) for t in _easy_simulation_terms(saved)])
    previous = get(data.table.metadata, "easy_doe_simulation_settings", Dict())
    coefficients = get(previous, "coefficients", Dict())
    return Dict("terms" => labels, "coefficients" => Dict(r.name => get(coefficients, r.name, zeros(length(labels))) for r in saved.result.responses),
        "sigma" => get(previous, "sigma", 1.0), "seed" => get(previous, "seed", saved.seed))
end

function _easy_response_sources(data, name)
    sources = get!(data.table.metadata, "easy_doe_response_sources", Dict{String,Any}())
    return get!(sources, name) do
        [ismissing(v) ? "missing" : "measured" for v in column(data.table, name).data]
    end
end

function _easy_simulate(saved, data, request; random_coefficients = false)
    terms = _easy_simulation_terms(saved)
    X, labels = JDoEStats.model_matrix(saved.result.rows, saved.result.factors, terms)
    seed = _desktop_integer(request, "seed"; default = saved.seed)
    rng = JDoEStats.Random.MersenneTwister(seed)
    if random_coefficients
        return Dict("preview_id" => saved.id, "coefficients" => Dict(r.name => randn(rng, length(labels)) for r in saved.result.responses))
    end
    sigma = _doe_number(request, "sigma"; default = 1.0)
    sigma >= 0 || throw(ArgumentError("Error standard deviation must be non-negative."))
    raw = get(request, "coefficients", nothing)
    raw isa AbstractDict || throw(ArgumentError("Supply coefficients for each response."))
    coefficients = Dict{String,Vector{Float64}}()
    values = Dict{String,Vector{Float64}}()
    overwrite = _desktop_boolean(request, "overwrite"; default = false)
    for response in saved.result.responses
        name = response.name
        c = get(raw, name, nothing)
        c isa AbstractVector && length(c) == length(labels) || throw(ArgumentError("$name needs $(length(labels)) coefficients."))
        coefficients[name] = [_doe_number(Dict("coefficient" => v), "coefficient") for v in c]
        if !overwrite && any(!ismissing, column(data.table, name).data)
            throw(ArgumentError("Simulating will replace existing responses. Confirm replacement first."))
        end
        values[name] = X * coefficients[name] + sigma * randn(rng, size(X, 1))
        all(isfinite, values[name]) || throw(ArgumentError("Simulation produced non-finite values. Reduce the coefficients or error."))
    end
    # Validate and calculate every response before changing any of them.
    for (name, values) in values
        column(data.table, name).data .= values
        _easy_response_sources(data, name) .= "simulated"
    end
    data.table.metadata["easy_doe_simulation_settings"] = Dict("coefficients" => coefficients, "sigma" => sigma,
        "seed" => seed, "distribution" => "normal", "terms" => labels, "coding" => "DOE effect coding")
    empty!(data.fits); empty!(data.reports)
    return _easy_data_snapshot(saved, data)
end

function _desktop_easy_doe(request, operation)
    if operation in ("easy_doe_definition_save", "easy_doe_definition_load")
        return _easy_definition_file(request, operation)
    elseif operation == "easy_doe_load_design"
        return _easy_load_design(request)
    elseif operation == "easy_doe_spec"
        _easy_spec(request)
        models = Any[]
        for model in ("main", "partial_interactions", "interactions", "rsm")
            try
                spec, _ = _easy_spec(request, model)
                # A transparent recommendation, not JMP's proprietary design selection.
                recommended = max(spec.parameters + 2, 2spec.parameters)
                push!(models, Dict("key" => model, "parameters" => spec.parameters,
                    "minimum_runs" => spec.parameters + (model == "partial_interactions" ? 2 : 1), "recommended_runs" => recommended))
            catch err
                err isa ArgumentError || rethrow()
            end
        end
        return Dict("models" => models)
    elseif operation == "easy_doe_preview"
        model = _desktop_string(request, "model"; default = "main")
        spec, normalized = _easy_spec(request, model)
        _desktop_integer(request, "runs"; min = spec.parameters + (model == "partial_interactions" ? 2 : 1), max = 2000)
        normalized["criterion"] = model == "partial_interactions" ? "bayesian_d" : model == "rsm" ? "i" : "d"
        preview = _desktop_custom_design(normalized, "custom_design_preview"; state = _EASY_DESIGN, idref = _EASY_DESIGN_ID)
        _EASY_DATA[] = nothing
        return preview
    end
    saved = _easy_saved(request)
    data = _easy_table(saved)
    if operation == "easy_doe_set_design_cell"
        return _easy_set_design_cell(saved, data, request)
    elseif operation in ("easy_doe_simulate", "easy_doe_random_coefficients")
        return _easy_simulate(saved, data, request; random_coefficients = operation == "easy_doe_random_coefficients")
    elseif operation == "easy_doe_data"
        return _easy_data_snapshot(saved, data)
    elseif operation == "easy_doe_load_responses"
        source = require_table(SESSION[])
        n_rows(source) == n_rows(data.table) || throw(ArgumentError("The active table must have the same number of runs."))
        for factor in saved.result.factors
            has_column(source, factor.name) || throw(ArgumentError("The active table is missing factor $(factor.name)."))
            left = column(source, factor.name).data
            right = column(data.table, factor.name).data
            same(a, b) = !ismissing(a) && !ismissing(b) && (factor.kind == :categorical ? string(a) == string(b) : a isa Real && a == b)
            all(same(a, b) for (a,b) in zip(left, right)) || throw(ArgumentError("Factor $(factor.name) does not match the design's run order. Align runs before loading responses."))
        end
        values = Dict{String,Vector{Union{Missing,Float64}}}()
        for response in saved.result.responses
            has_column(source, response.name) || throw(ArgumentError("The active table is missing response $(response.name)."))
            raw = column(source, response.name).data
            all(v -> ismissing(v) || v isa Real && !(v isa Bool) && isfinite(v), raw) || throw(ArgumentError("Response $(response.name) must contain finite numbers or missing values."))
            values[response.name] = Union{Missing,Float64}[v for v in raw]
        end
        for (name, column_values) in values
            column(data.table, name).data .= column_values
            _easy_response_sources(data, name) .= [ismissing(v) ? "missing" : "measured" for v in column_values]
        end
        empty!(data.fits); empty!(data.reports)
        return _easy_data_snapshot(saved, data)
    elseif operation == "easy_doe_set_cell"
        row = _desktop_integer(request, "row"; min = 1, max = n_rows(data.table))
        name = _desktop_string(request, "column")
        name in getfield.(saved.result.responses, :name) || throw(ArgumentError("Only response cells can be edited in Easy DOE."))
        raw = _desktop_string(request, "value"; empty = true)
        value = strip(raw) in ("", ".") ? missing : _doe_number(Dict("value" => raw), "value")
        column(data.table, name).data[row] = value
        _easy_response_sources(data, name)[row] = ismissing(value) ? "missing" : "measured"
        delete!(data.fits, name); delete!(data.reports, name)
        return _easy_data_snapshot(saved, data)
    elseif operation in ("easy_doe_analyze", "easy_doe_predict")
        response = _desktop_string(request, "response")
        response in getfield.(saved.result.responses, :name) || throw(ArgumentError("Unknown Easy DOE response."))
        operation == "easy_doe_analyze" && return _easy_analysis(saved, data, response)
        haskey(data.fits, response) || throw(ArgumentError("Analyze this response before predicting."))
        raw = get(request, "settings", nothing)
        raw isa AbstractDict || throw(ArgumentError("Prediction settings must be an object."))
        settings = Dict{Symbol,Any}()
        for factor in saved.result.factors
            if factor.kind == :continuous
                value = _doe_number(raw, factor.name)
                factor.low <= value <= factor.high || throw(ArgumentError("$(factor.name) is outside the design range."))
            elseif factor.kind == :discrete_numeric
                value = _doe_number(raw, factor.name)
                value in parse.(Float64, factor.levels) || throw(ArgumentError("Unknown level for $(factor.name)."))
            else
                value = _desktop_string(raw, factor.name)
                value in factor.levels || throw(ArgumentError("Unknown level for $(factor.name)."))
            end
            settings[Symbol(factor.name)] = value
        end
        fit = data.fits[response]
        predicted, se = JDoEStats.predict_at(fit, settings)
        isfinite(predicted) && isfinite(se) || throw(ArgumentError("These settings cannot be predicted from the measured runs."))
        q = JDoEStats.Distributions.quantile(JDoEStats.Distributions.TDist(fit.df_error), 0.975)
        return Dict("preview_id" => saved.id, "response" => response, "prediction" => predicted, "se" => se,
            "lower" => predicted - q * se, "upper" => predicted + q * se, "settings" => raw)
    elseif operation == "easy_doe_export"
        table = deepcopy(data.table)
        for response in sort!(collect(keys(data.reports)))
            report = data.reports[response]
            push!(table.table_scripts, TableScript("Fit " * response, join(report.script, "\n")))
        end
        table.metadata["easy_doe_reports"] = Dict(name => render_text(report) for (name, report) in data.reports)
        SESSION[] = Session(table, table.name, [saved.result.script])
        _DESKTOP_OFFSET[] = 0
        _desktop_clear_report!()
        return "Created Easy DOE table: $(n_rows(table)) runs. Save the table to keep the design and responses."
    end
    throw(ArgumentError("Unknown Easy DOE operation."))
end
