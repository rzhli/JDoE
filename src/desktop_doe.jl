# Typed Custom Design requests. Preview state is independent of the active table.
const _DESKTOP_DESIGN = Ref{Any}(nothing)
const _DESKTOP_DESIGN_ID = Ref(0)

function _doe_number(d, key; default = nothing, optional = false)
    v = get(d, key, default)
    if optional && (v === nothing || v isa AbstractString && strip(v) in ("", "."))
        return NaN
    end
    v isa AbstractString && (v = tryparse(Float64, strip(v)))
    v isa Real && !(v isa Bool) && isfinite(v) || throw(ArgumentError("$key must be a finite number."))
    return Float64(v)
end

function _desktop_design_spec(request)
    rawf = get(request, "factors", nothing)
    rawf isa AbstractVector && 1 <= length(rawf) <= 30 || throw(ArgumentError("Specify 1–30 factors."))
    factors = JDoEStats.DOEFactor[]
    for raw in rawf
        raw isa AbstractDict || throw(ArgumentError("Each factor must be an object."))
        name = _desktop_string(raw, "name")
        kind = _desktop_string(raw, "kind")
        _desktop_string(raw, "changes"; default = "easy") == "easy" ||
            throw(ArgumentError("Hard-to-change factors require a split-plot engine and are not supported yet."))
        if kind == "continuous"
            lo = _doe_number(raw, "low"); hi = _doe_number(raw, "high")
            lo < hi || throw(ArgumentError("$name: low must be less than high."))
            push!(factors, JDoEStats.continuous_factor(name, lo, hi))
        elseif kind in ("categorical", "discrete_numeric")
            lv = _desktop_names(raw, "levels")
            2 <= length(lv) <= 20 || throw(ArgumentError("$name needs 2–20 distinct levels."))
            if kind == "categorical"
                push!(factors, JDoEStats.categorical_factor(name, lv))
            else
                values = [_doe_number(Dict("level" => s), "level") for s in lv]
                allunique(values) || throw(ArgumentError("$name has repeated numeric levels."))
                push!(factors, JDoEStats.discrete_numeric_factor(name, values))
            end
        else
            throw(ArgumentError("Unsupported factor kind '$kind'."))
        end
    end
    rawr = get(request, "responses", Any[])
    rawr isa AbstractVector && length(rawr) <= 50 || throw(ArgumentError("Specify at most 50 responses."))
    responses = JDoEStats.DOEResponse[]
    for raw in rawr
        raw isa AbstractDict || throw(ArgumentError("Each response must be an object."))
        name = _desktop_string(raw, "name")
        goal = Symbol(_desktop_string(raw, "goal"; default = "maximize"))
        lo = _doe_number(raw, "lower"; optional = true); hi = _doe_number(raw, "upper"; optional = true)
        imp = _doe_number(raw, "importance"; optional = true)
        isnan(lo) || isnan(hi) || lo < hi || throw(ArgumentError("$name: lower limit must be less than upper limit."))
        isnan(imp) || imp > 0 || throw(ArgumentError("$name: importance must be positive."))
        for key in ("detection_lower", "detection_upper")
            _doe_number(raw, key; optional = true)
        end
        push!(responses, JDoEStats.doe_response(name; goal, lower = lo, upper = hi, importance = imp))
    end
    names = vcat([f.name for f in factors], [r.name for r in responses])
    allunique(names) || throw(ArgumentError("Factor and response names must be unique."))
    any(n -> n in ("Pattern", "Run Order"), names) && throw(ArgumentError("Pattern and Run Order are reserved output column names."))
    function terms_from(key, fallback)
        rawterms = get(request, key, fallback)
        rawterms isa AbstractVector && length(rawterms) <= 100 || throw(ArgumentError("$key must contain at most 100 terms."))
        parsed_terms = JDoEStats.ModelTerm[]
        for raw in rawterms
            raw isa AbstractVector && length(raw) == length(factors) || throw(ArgumentError("Each term must have one power per factor."))
            all(v -> v isa Integer && !(v isa Bool) && 0 <= v <= 4, raw) || throw(ArgumentError("Term powers must be integers from 0 to 4."))
            idx = findall(>(0), raw)
            for i in idx
                factors[i].kind == :continuous || raw[i] == 1 || throw(ArgumentError("Only continuous factors support polynomial powers."))
            end
            term = isempty(idx) ? JDoEStats.intercept_term() : JDoEStats.ModelTerm(idx, Int.(raw[idx]))
            any(t -> t.factors == term.factors && t.powers == term.powers, parsed_terms) || push!(parsed_terms, term)
        end
        return parsed_terms
    end
    k = length(factors)
    defaults = vcat([zeros(Int, k)], [[Int(j == i) for j in 1:k] for i in 1:k])
    terms = terms_from("terms", defaults)
    isempty(terms) && throw(ArgumentError("Include at least an intercept in the model."))
    any(t -> all(==(0), t.powers), terms) || throw(ArgumentError("The model requires an intercept."))
    aliases = terms_from("alias_terms", Any[])
    parameters = sum(length(JDoEStats._term_names(t, factors)) for t in terms)
    parameters <= 100 || throw(ArgumentError("This desktop builder currently supports at most 100 model parameters."))
    return (; factors, responses, terms, aliases, parameters)
end

# Constraints are expressed in natural factor units; only the model matrix is
# coded. A null in a forbidden combination means any setting of that factor.
function _desktop_design_constraints(request, factors)
    k = length(factors)
    rawlinear = get(request, "linear_constraints", Any[])
    rawlinear isa AbstractVector && length(rawlinear) <= 50 || throw(ArgumentError("Specify at most 50 linear constraints."))
    linear = Any[]
    for raw in rawlinear
        raw isa AbstractDict || throw(ArgumentError("Each linear constraint must be an object."))
        rawc = get(raw, "coefficients", nothing)
        rawc isa AbstractVector && length(rawc) == k || throw(ArgumentError("Each linear constraint needs one coefficient per factor."))
        c = [_doe_number(Dict("constraint coefficient" => v), "constraint coefficient") for v in rawc]
        any(!iszero, c) || throw(ArgumentError("A linear constraint needs at least one nonzero coefficient."))
        for (i, f) in enumerate(factors)
            f.kind == :categorical && !iszero(c[i]) && throw(ArgumentError("$(f.name): categorical factors cannot have nonzero linear-constraint coefficients."))
        end
        relation = _desktop_string(raw, "relation"; default = "le")
        relation in ("le", "ge") || throw(ArgumentError("Constraint relation must be le or ge."))
        bound = _doe_number(raw, "bound")
        # Normalize to ≤ for feasibility and coordinate interval calculations.
        relation == "ge" && (c = -c; bound = -bound)
        scale = abs(bound) + sum(abs(c[i]) * max(abs(f.low), abs(f.high)) for (i, f) in enumerate(factors) if f.kind != :categorical)
        isfinite(scale) || throw(ArgumentError("Constraint coefficients or factor ranges are too large."))
        push!(linear, (; coefficients = c, bound, tolerance = 1e-10 * max(1.0, scale)))
    end
    rawforbidden = get(request, "disallowed_combinations", Any[])
    rawforbidden isa AbstractVector && length(rawforbidden) <= 100 || throw(ArgumentError("Specify at most 100 forbidden combinations."))
    forbidden = Vector{Union{Nothing,Float64}}[]
    for raw in rawforbidden
        raw isa AbstractDict || throw(ArgumentError("Each forbidden combination must be an object."))
        levels = get(raw, "levels", nothing)
        levels isa AbstractVector && length(levels) == k || throw(ArgumentError("Each forbidden combination needs one setting per factor; use null for any setting."))
        coded = Union{Nothing,Float64}[]
        for (i, f) in enumerate(factors)
            value = levels[i]
            if value === nothing
                push!(coded, nothing)
            elseif f.kind == :categorical
                value isa AbstractString || throw(ArgumentError("$(f.name): a forbidden categorical level must be text."))
                idx = findfirst(==(value), f.levels)
                idx === nothing && throw(ArgumentError("$(f.name): unknown forbidden level '$value'."))
                push!(coded, Float64(idx))
            else
                number = _doe_number(Dict("forbidden level" => value), "forbidden level")
                if f.kind == :continuous
                    f.low <= number <= f.high || throw(ArgumentError("$(f.name): forbidden setting is outside the factor range."))
                    push!(coded, JDoEStats._code_cont(f, number))
                else
                    idx = findfirst(==(number), parse.(Float64, f.levels))
                    idx === nothing && throw(ArgumentError("$(f.name): unknown forbidden numeric level '$value'."))
                    push!(coded, Float64(idx))
                end
            end
        end
        any(!isnothing, coded) || throw(ArgumentError("A forbidden combination must specify at least one factor setting."))
        push!(forbidden, coded)
    end
    natural(row, i) = Float64(JDoEStats._natural(factors[i], row[i]))
    total(c, row) = sum(c.coefficients[i] * natural(row, i) for i in 1:k if !iszero(c.coefficients[i]); init = 0.0)
    function feasible(row)
        all(c -> total(c, row) <= c.bound + c.tolerance, linear) || return false
        return !any(settings -> all(settings[i] === nothing || isapprox(row[i], settings[i]; atol = 1e-10, rtol = 0) for i in 1:k), forbidden)
    end
    # Adding the intersections with linear boundaries lets the optimizer choose
    # feasible boundary points that are absent from its usual five-level grid.
    function coordinate_candidates(row, i, defaults)
        f = factors[i]
        f.kind == :continuous || return defaults
        lo, hi = -1.0, 1.0
        for c in linear
            a = c.coefficients[i] * (f.high - f.low) / 2
            iszero(a) && continue
            boundary = (c.bound - total(c, row)) / a + row[i]
            a > 0 ? (hi = min(hi, boundary)) : (lo = max(lo, boundary))
        end
        lo <= hi + 1e-10 || return [row[i]]
        lo = clamp(lo, -1.0, 1.0); hi = clamp(hi, -1.0, 1.0)
        return unique(vcat(row[i], lo, hi, (lo + hi) / 2, [v for v in defaults if lo <= v <= hi]))
    end
    return (; active = !isempty(linear) || !isempty(forbidden), feasible, coordinate_candidates)
end

function _desktop_constrained_region(factors, constraints)
    constraints.active || return nothing
    # Rejection sampling of the independent uniform factor region gives equal
    # density on the feasible region, including mixed nominal/numeric designs.
    # A very narrow region fails explicitly instead of evaluating the box.
    rng = JDoEStats.Random.MersenneTwister(321)
    region = Vector{Float64}[]
    attempts = 0
    while length(region) < 2048 && attempts < 500_000
        row = Float64[f.kind == :continuous ? 2rand(rng)-1 : rand(rng, 1:length(f.levels)) for f in factors]
        constraints.feasible(row) && push!(region, row)
        attempts += 1
    end
    length(region) == 2048 || throw(ArgumentError("The feasible region is empty or too narrow for the supported uniform-region sampler. Relax the constraints or use tighter factor ranges."))
    candidates = filter(constraints.feasible, JDoEStats._region_rows(factors))
    append!(candidates, deepcopy(region[1:256]))
    # Walk to each coordinate's extrema from feasible interior rows. Every
    # candidate and every subsequent coordinate-exchange step is checked.
    defaults = [JDoEStats._candidates(f) for f in factors]
    for initial in region[1:64], reversed in (false, true)
        row = copy(initial)
        indices = reversed ? reverse(eachindex(factors)) : eachindex(factors)
        for i in indices
            options = constraints.coordinate_candidates(row, i, defaults[i])
            for v in options
                candidate = copy(row); candidate[i] = v
                constraints.feasible(candidate) && push!(candidates, candidate)
            end
            boundary = copy(row); boundary[i] = reversed ? minimum(options) : maximum(options)
            constraints.feasible(boundary) && (row = boundary)
        end
    end
    unique!(candidates)
    return (; rows = region, candidates)
end

function _desktop_design_extend(res, runs, center_points, replicates, region)
    rows = reduce(vcat, [deepcopy(res.rows) for _ in 0:replicates])
    patterns = [JDoEStats._pattern(res.factors, r) for r in rows]
    script = replace(res.script, "Set Sample Size($(runs + center_points))" => "Set Sample Size($runs)")
    if center_points > 0 || replicates > 0
        script = replace(script, "Make Design, " => "Center Points($center_points), Replicates($replicates), Make Design, ")
    end
    table = JDoEStats._design_table(res.table.name, res.factors, res.responses, rows, patterns, script, res.model_script)
    info = copy(res.info)
    merge!(info, Dict(:runs => length(rows), :base_runs => runs, :center_points => center_points, :replicates => replicates))
    if region !== nothing
        info[:region_rows] = region.rows
        info[:g_region_rows] = vcat(region.rows, region.candidates)
        info[:region_method] = "uniform feasible-region sample (2048 points); G efficiency uses feasible boundary candidates too"
    end
    return JDoEStats.DesignResult(; kind = res.kind, label = res.label, factors = res.factors,
        responses = res.responses, terms = res.terms, rows, patterns, table, script,
        model_script = res.model_script, info)
end

function _desktop_design_simulate!(table, rows, saved, request)
    simulate = _desktop_boolean(request, "simulate_responses"; default = false)
    simulate || return Dict{String,Any}("simulate_responses" => false)
    res = saved.result
    isempty(res.responses) && throw(ArgumentError("Add at least one response before simulating responses."))
    X, labels = JDoEStats.model_matrix(rows, res.factors, res.terms)
    raw = get(request, "simulation_coefficients", nothing)
    raw isa AbstractVector && length(raw) == length(labels) || throw(ArgumentError("Simulation needs $(length(labels)) coefficients, in the displayed model-parameter order."))
    coefficients = [_doe_number(Dict("simulation coefficient" => v), "simulation coefficient") for v in raw]
    rmse = _doe_number(request, "simulation_rmse"; default = 1)
    rmse >= 0 || throw(ArgumentError("Simulation RMSE must be non-negative."))
    seed = _desktop_integer(request, "simulation_seed"; default = saved.seed)
    distribution = _desktop_string(request, "simulation_distribution"; default = "normal")
    distribution in ("normal", "binomial", "poisson") ||
        throw(ArgumentError("Simulation distribution must be normal, binomial or poisson."))
    trials = _desktop_integer(request, "simulation_trials"; default = 1, min = 1, max = 1_000_000)
    rng = JDoEStats.Random.MersenneTwister(seed)
    linear = X * coefficients
    all(isfinite, linear) || throw(ArgumentError("Simulation produced non-finite model values. Reduce the coefficients."))
    # Inferred: the reference's formula builder is not readable, so the
    # canonical links are used (logit for binomial, log for Poisson).
    means = distribution == "binomial" ? trials ./ (1 .+ exp.(-linear)) :
            distribution == "poisson" ? exp.(linear) : linear
    all(isfinite, means) || throw(ArgumentError("Simulation produced non-finite model values. Reduce the coefficients."))
    for response in res.responses
        values = if distribution == "binomial"
            Float64[rand(rng, JDoEStats.Distributions.Binomial(trials, m / trials)) for m in means]
        elseif distribution == "poisson"
            Float64[m == 0 ? 0.0 : rand(rng, JDoEStats.Distributions.Poisson(m)) for m in means]
        else
            means + rmse * randn(rng, length(rows))
        end
        all(isfinite, values) || throw(ArgumentError("Simulation produced non-finite responses. Reduce the coefficients or RMSE."))
        column(table, response.name).data .= values
        # Binomial counts are stored with their number of trials.
        distribution == "binomial" &&
            add_column!(table, Column(response.name * " N Trials", fill(trials, length(rows))))
    end
    return Dict{String,Any}("simulate_responses" => true, "simulation_seed" => seed,
        "simulation_coefficients" => coefficients, "simulation_rmse" => rmse,
        "simulation_terms" => labels, "simulation_coding" => "DOE effect coding",
        "simulation_distribution" => distribution, "simulation_trials" => trials,
        "simulation_expected_values" => means,
        "simulated_responses" => [r.name for r in res.responses])
end

function _desktop_custom_design(request, operation; state = _DESKTOP_DESIGN, idref = _DESKTOP_DESIGN_ID)
    if operation == "custom_design_table"
        id = _desktop_integer(request, "preview_id"; min = 1)
        saved = state[]
        saved !== nothing && saved.id == id || throw(ArgumentError("The design preview has changed; make the design again."))
        order = Symbol(_desktop_string(request, "run_order"; default = "randomize"))
        save_x = _desktop_boolean(request, "save_x"; default = false)
        include_order = _desktop_boolean(request, "include_order"; default = false)
        res = saved.result
        rows, patterns = JDoEStats._run_order!(res.rows, res.patterns, order, saved.seed)
        script = replace(res.script, "Set Run Order(Keep the Same)" => "Set Run Order($(JDoEStats._order_name(order)))")
        table = JDoEStats._design_table(res.table.name, res.factors, res.responses, rows, patterns, script, res.model_script)
        # Kernel responses use NaN for unspecified limits; native metadata is
        # strict JSON. Preserve absence as null so the generated table saves.
        for response in table.metadata["doe"]["responses"], key in ("lower", "upper", "importance")
            isfinite(response[key]) || (response[key] = nothing)
        end
        for f in res.factors
            f.kind == :discrete_numeric && set_modeling_type!(table, f.name, :Nominal)
        end
        if save_x
            X, labels = JDoEStats.model_matrix(rows, res.factors, res.terms)
            for j in eachindex(labels)
                base = "X Matrix: " * labels[j]; name = base; suffix = 2
                while has_column(table, name)
                    name = "$base ($suffix)"; suffix += 1
                end
                add_column!(table, Column(name, X[:, j]))
            end
        end
        include_order && add_column!(table, Column("Run Order", collect(1:length(rows))))
        table.metadata["custom_design_spec"] = deepcopy(saved.request)
        simulation = _desktop_design_simulate!(table, rows, saved, request)
        table.metadata["custom_design_output"] = merge(Dict{String,Any}("run_order" => string(order), "save_x" => save_x,
            "include_order" => include_order, "base_runs" => get(res.info, :base_runs, length(rows)),
            "center_points" => get(res.info, :center_points, 0), "replicates" => get(res.info, :replicates, 0),
            "total_runs" => length(rows)), simulation)
        SESSION[] = Session(table, table.name, [script])
        _DESKTOP_OFFSET[] = 0
        _desktop_clear_report!()
        return "Created Custom Design: $(n_rows(table)) runs."
    end
    evaluating = operation == "custom_design_evaluate"
    expected_supplied = haskey(request, "expected_responses")
    raw_expected = get(request, "expected_responses", nothing)
    expected_supplied && !evaluating && throw(ArgumentError("Expected responses can only be edited for an existing design preview."))
    expected_supplied && (haskey(request, "coefficients") || haskey(request, "coefficient")) &&
        throw(ArgumentError("Update either anticipated coefficients or expected responses in one request, not both."))
    previous = state[]
    if evaluating
        id = _desktop_integer(request, "preview_id"; min = 1)
        previous !== nothing && previous.id == id || throw(ArgumentError("The design preview has changed."))
        updates = Dict{String,Any}(key => request[key] for key in ("coefficient", "coefficients", "rmse", "alpha", "profile_values") if haskey(request, key))
        # Retain per-parameter edits for profile-only updates while preserving
        # the original scalar command's explicit "set every coefficient" role.
        haskey(request, "coefficient") && !haskey(request, "coefficients") && (updates["coefficients"] = nothing)
        request = merge(previous.request, updates)
    end
    spec = _desktop_design_spec(request)
    constraints = _desktop_design_constraints(request, spec.factors)
    center_points = _desktop_integer(request, "center_points"; default = 0, min = 0, max = 2000)
    replicates = _desktop_integer(request, "replicates"; default = 0, min = 0, max = 1999)
    if center_points > 0
        all(f -> f.kind == :continuous, spec.factors) || throw(ArgumentError("Center points currently require all factors to be continuous."))
        constraints.feasible(zeros(length(spec.factors))) || throw(ArgumentError("The factor midpoints violate a constraint; center points cannot be added."))
    end
    if operation == "custom_design_spec"
        return Dict("parameters" => spec.parameters, "minimum_runs" => spec.parameters,
            "recommended_runs" => max(spec.parameters + 2, 2 * length(spec.factors) + 2))
    end
    runs = _desktop_integer(request, "runs"; min = spec.parameters, max = 2000)
    (runs + center_points) * (replicates + 1) <= 2000 || throw(ArgumentError("The total (base runs + center points) × (extra replicates + 1) must not exceed 2000."))
    starts = _desktop_integer(request, "starts"; default = 10, min = 1, max = 50)
    seed = _desktop_integer(request, "seed"; default = 12345)
    criterion = Symbol(_desktop_string(request, "criterion"; default = "d"))
    coefficient = _doe_number(request, "coefficient"; default = 1)
    rawcoefficients = get(request, "coefficients", nothing)
    coefficients = if rawcoefficients === nothing
        fill(coefficient, spec.parameters)
    else
        rawcoefficients isa AbstractVector && length(rawcoefficients) == spec.parameters || throw(ArgumentError("Power analysis needs one coefficient per expanded model parameter."))
        [_doe_number(Dict("anticipated coefficient" => v), "anticipated coefficient") for v in rawcoefficients]
    end
    rmse = _doe_number(request, "rmse"; default = 1)
    alpha = _doe_number(request, "alpha"; default = 0.05)
    rmse > 0 && 0 < alpha < 1 || throw(ArgumentError("RMSE must be positive and significance level must be between 0 and 1."))
    started = time()
    res = if evaluating
        previous.result
    else
        region = _desktop_constrained_region(spec.factors, constraints)
        base = JDoEStats.custom_design(spec.factors, spec.terms; runs = runs + center_points, responses = spec.responses,
            criterion, starts, seed, alias_terms = spec.aliases, run_order = :keep_the_same,
            fixed_rows = [zeros(length(spec.factors)) for _ in 1:center_points],
            candidate_rows = region === nothing ? nothing : region.candidates,
            region_rows = region === nothing ? nothing : region.rows,
            feasible = constraints.active ? constraints.feasible : nothing,
            coordinate_candidates = constraints.active ? constraints.coordinate_candidates : nothing)
        _desktop_design_extend(base, runs, center_points, replicates, region)
    end
    X, _ = JDoEStats.model_matrix(res.rows, res.factors, res.terms)
    if expected_supplied
        raw_expected isa AbstractVector && length(raw_expected) == length(res.rows) ||
            throw(ArgumentError("Supply one expected response per design run ($(length(res.rows)) values)."))
        expected = [_doe_number(Dict("expected response" => value), "expected response") for value in raw_expected]
        # The design remains fixed. Responses outside the model's column space
        # are projected onto it by ordinary least squares, in DOE effect coding.
        coefficients = X \ expected
        all(isfinite, coefficients) || throw(ArgumentError("Expected responses produced non-finite coefficients. Reduce their magnitude."))
    end
    expected_responses = X * coefficients
    all(isfinite, expected_responses) || throw(ArgumentError("The anticipated model produced non-finite expected responses. Reduce the coefficients."))
    ev = JDoEStats.evaluate_design(res; alias_terms = spec.aliases, coefficient, coefficients, rmse, alpha)
    variance = _desktop_design_variance(res; feasible = constraints.active ? constraints.feasible : nothing,
        coordinate_candidates = constraints.active ? constraints.coordinate_candidates : nothing,
        profile_values = get(request, "profile_values", nothing))
    evaluating || (idref[] += 1)
    seconds = evaluating ? previous.seconds : time() - started
    saved_request = merge(request, Dict{String,Any}("coefficients" => copy(coefficients)))
    state[] = (id = idref[], result = res, seed, seconds, request = deepcopy(saved_request))
    preview = _desktop_design_preview(res, idref[], seconds, ev, variance)
    preview["coefficients"] = coefficients
    preview["expected_responses"] = expected_responses
    return preview
end

function _desktop_design_preview(res, id, seconds, ev, variance)
    finite(v) = isfinite(v) ? v : nothing
    return Dict("preview_id" => id, "parameters" => ev.parameters, "runs" => length(res.rows),
        "base_runs" => get(res.info, :base_runs, length(res.rows)),
        "center_points" => get(res.info, :center_points, 0), "replicates" => get(res.info, :replicates, 0),
        "region_method" => get(res.info, :region_method, "exact independent uniform-region moments"),
        "columns" => [f.name for f in res.factors],
        "rows" => [[string(JDoEStats._natural(f, row[j])) for (j,f) in enumerate(res.factors)] for row in res.rows],
        "diagnostics" => Dict("d_efficiency" => ev.d_efficiency, "a_efficiency" => ev.a_efficiency,
            "g_efficiency" => ev.g_efficiency, "average_variance" => variance["average"],
            "seconds" => seconds),
        "variance_profiles" => variance["profiles"], "fds" => variance["fds"],
        "profile_values" => variance["profile_values"], "profile_variance" => variance["profile_variance"],
        "terms" => ev.term_names, "power" => finite.(ev.power), "relative_std_error" => ev.relative_std_error,
        "fractional_ci_increase" => ev.fractional_ci_increase, "correlation_names" => ev.correlation_names,
        "correlation" => [collect(row) for row in eachrow(ev.correlation)],
        "alias_names" => ev.alias_names, "alias_matrix" => [collect(row) for row in eachrow(ev.alias_matrix)])
end

# Exact uniform-region moment matrix for supported independent factors. This
# avoids displaying the kernel's grid-scaled average as JMP's unscaled average.
function _desktop_design_variance(res; feasible = nothing, profile_values = nothing, coordinate_candidates = nothing)
    factors = res.factors; k = length(factors)
    bases = Vector{Int}[]
    for term in res.terms
        expanded = [zeros(Int, k)]
        for (fi, power) in zip(term.factors, term.powers)
            power == 0 && continue
            if factors[fi].kind == :continuous
                for b in expanded; b[fi] = power; end
            else
                expanded = [vcat(b[1:fi-1], level, b[fi+1:end]) for b in expanded for level in 1:length(factors[fi].levels)-1]
            end
        end
        append!(bases, expanded)
    end
    p = length(bases)
    moments = ones(p, p)
    for a in 1:p, b in 1:p, i in 1:k
        x = bases[a][i]; y = bases[b][i]
        moment = if factors[i].kind == :continuous
            isodd(x+y) ? 0.0 : 1/(x+y+1)
        elseif x == 0 && y == 0
            1.0
        elseif x == 0 || y == 0
            0.0
        else
            (x == y ? 2.0 : 1.0) / length(factors[i].levels)
        end
        moments[a,b] *= moment
    end
    X, _ = JDoEStats.model_matrix(res.rows, factors, res.terms)
    V = JDoEStats.LinearAlgebra.inv(JDoEStats.LinearAlgebra.Symmetric(X'X))
    variance(row) = begin
        x = reduce(vcat, (JDoEStats._term_value(term, factors, row) for term in res.terms))
        JDoEStats.LinearAlgebra.dot(x,V*x)
    end
    region = get(res.info, :region_rows, nothing)
    center = Float64[f.kind == :continuous ? 0 : 1 for f in factors]
    if profile_values !== nothing
        profile_values isa AbstractVector && length(profile_values) == k || throw(ArgumentError("The variance profiler needs one setting per factor."))
        for (i, f) in enumerate(factors)
            raw = profile_values[i]
            if f.kind == :categorical
                raw isa AbstractString || throw(ArgumentError("$(f.name): choose a categorical profile level."))
                idx = findfirst(==(raw), f.levels)
                idx === nothing && throw(ArgumentError("$(f.name): unknown profile level '$raw'."))
                center[i] = Float64(idx)
            else
                number = _doe_number(Dict("profile value" => raw), "profile value")
                if f.kind == :continuous
                    f.low <= number <= f.high || throw(ArgumentError("$(f.name): profile value is outside the factor range."))
                    center[i] = JDoEStats._code_cont(f, number)
                else
                    idx = findfirst(==(number), parse.(Float64, f.levels))
                    idx === nothing && throw(ArgumentError("$(f.name): unknown numeric profile level '$raw'."))
                    center[i] = Float64(idx)
                end
            end
        end
        feasible === nothing || feasible(center) || throw(ArgumentError("The variance-profiler settings violate a factor constraint."))
    elseif feasible !== nothing && !feasible(center)
        center = copy(region[argmin([sum(abs2, row .- center) for row in region])])
    end
    profiles = Any[]
    for (i,f) in enumerate(factors)
        f.kind == :continuous || continue
        coded = collect(range(-1.0,1.0; length=101))
        if feasible !== nothing
            if coordinate_candidates !== nothing
                bounds = coordinate_candidates(center, i, [-1.0, 1.0])
                coded = collect(range(minimum(bounds), maximum(bounds); length = 101))
            end
            coded = sort!(unique(vcat(coded, center[i])))
            filter!(v -> feasible([j == i ? v : center[j] for j in 1:k]), coded)
        end
        isempty(coded) && continue
        values = [variance([j == i ? v : center[j] for j in 1:k]) for v in coded]
        push!(profiles, Dict("name"=>f.name, "x"=>JDoEStats._decode_cont.(Ref(f),coded), "y"=>values,
            "fixed_settings" => [string(JDoEStats._natural(f, center[j])) for (j,f) in enumerate(factors)]))
    end
    # Reproducible FDS sample. It describes the continuous region rather than
    # over-weighting its boundary with a coarse equally spaced grid.
    rng = JDoEStats.Random.MersenneTwister(321)
    if region === nothing
        region = [Float64[f.kind == :continuous ? 2rand(rng)-1 : rand(rng,1:length(f.levels)) for f in factors] for _ in 1:2048]
    end
    quantiles = sort!(variance.(region))
    keep = unique(round.(Int,range(1,length(quantiles);length=101)))
    average = feasible === nothing ? JDoEStats.LinearAlgebra.tr(V*moments) : sum(quantiles) / length(quantiles)
    return Dict("average"=>average,"profiles"=>profiles,
        "profile_values" => [string(JDoEStats._natural(f, center[i])) for (i,f) in enumerate(factors)],
        "profile_variance" => variance(center),
        "fds"=>Dict("x"=>(keep.-1)./(length(quantiles)-1),"y"=>quantiles[keep]))
end
