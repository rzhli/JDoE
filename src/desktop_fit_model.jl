const _DESKTOP_FIT_MODEL_RECALL = Ref{Any}(nothing)

# Optional report sections a saved script can switch on; they travel with the
# launcher setup so Relaunch and effect removal keep the same report.
const _DESKTOP_FIT_REPORT_OPTIONS = (
    (:vif, "Show VIF"), (:parameter_power, "Parameter Power"),
    (:correlation_of_estimates, "Correlation of Estimates"), (:durbin_watson, "Durbin Watson Test"),
    (:uncoded_estimates, "Uncoded Estimates"))

function _desktop_fit_report_options(raw)
    raw === nothing && return Dict{String,Any}()
    raw isa AbstractDict || throw(ArgumentError("Report options must be an object."))
    out = Dict{String,Any}()
    for (key, _) in _DESKTOP_FIT_REPORT_OPTIONS
        value = get(raw, String(key), false)
        value isa Bool || throw(ArgumentError("Report option $(key) must be true or false."))
        value && (out[String(key)] = true)
    end
    return out
end

# Restore the displayed analysis, rather than a potentially unrelated table setup.
function _desktop_fit_report_setup(request)
    report = LAST_REPORT[]
    report !== nothing && report.platform === :FitModel &&
        get(report.input,:personality,nothing) === :standard_least_squares ||
        throw(ArgumentError("The current report is not a Standard Least Squares fit."))
    ys = String.(report.input[:Y])
    response = _desktop_string(request,"response";default=first(ys))
    response in ys || throw(ArgumentError("The response is no longer in the current report."))
    input = get(get(report.input,:response_models,Dict()),response,report.input)
    parsed = JDoEStats.parse_effect.(input[:effects])
    any(e->!isempty(e.nest) || any(a->a != :rs,e.attributes),parsed) &&
        throw(ArgumentError("This model uses effect attributes not supported in this launcher."))
    opts = get(input,:options,Dict{Symbol,Any}())
    any(k->!(k in (:center_polynomials,:press,:confidence_intervals,:language,:not_drawn,:emphasis)) &&
        !(k in first.(_DESKTOP_FIT_REPORT_OPTIONS)) &&
        !(opts[k] === false || opts[k] === nothing),keys(opts)) &&
        throw(ArgumentError("This report has additional options not yet supported in the model launcher."))
    return Dict("y"=>[response],"by"=>String.(get(report.input,:By,Symbol[])),
        "effects"=>[String.(e.terms) for e in parsed],
        "effect_attributes"=>[String.(e.attributes) for e in parsed],
        "center_polynomials"=>get(opts,:center_polynomials,true),
        "emphasis"=>string(get(opts,:emphasis,:effect_leverage)),
        "press"=>get(opts,:press,false),"confidence_intervals"=>get(opts,:confidence_intervals,false),
        "level"=>get(input,:level,.95),"language"=>get(opts,:language,"en"),
        "report_options"=>Dict{String,Any}(String(k)=>true for (k,_) in _DESKTOP_FIT_REPORT_OPTIONS if get(opts,k,false) === true))
end

function _desktop_merge_fit_response(old, new, response)
    replacements = OutlineNode[]
    function collect_response(node)
        node isa OutlineNode || return
        if get(node.meta,"response",nothing) == response
            push!(replacements,node)
        else
            foreach(collect_response,node.children)
        end
    end
    collect_response(new.root)
    index = Ref(0)
    function replace_response(node)
        node isa OutlineNode || return node
        if get(node.meta,"response",nothing) == response
            index[] += 1
            return replacements[index[]]
        end
        children = replace_response.(node.children)
        all(a === b for (a,b) in zip(children,node.children)) && return node
        return OutlineNode(node.text,children;meta=node.meta)
    end
    root = replace_response(old.root)
    input = copy(old.input)
    models = copy(get(input,:response_models,Dict{String,Any}()))
    models[response] = new.input
    input[:response_models] = models
    return AnalysisReport(:FitModel,input,root;script=vcat(old.script,new.script))
end

const _DESKTOP_FIT_PERSONALITIES = Dict{String,Symbol}(
    "standard_least_squares" => :standard_least_squares,
    "stepwise" => :stepwise,
    "manova" => :manova,
    "nominal_logistic" => :nominal_logistic,
    "ordinal_logistic" => :ordinal_logistic,
    "generalized_linear_model" => :generalized_linear_model,
    "parametric_survival" => :parametric_survival,
    "proportional_hazard" => :proportional_hazard,
)

const _DESKTOP_SURVIVAL_DISTS = Set(("weibull", "lognormal", "exponential", "frechet",
                                     "loglogistic", "normal", "sev", "logistic", "lev"))
const _DESKTOP_GLM_DISTS = Set(("normal", "binomial", "poisson", "exponential"))
const _DESKTOP_GLM_LINKS = Set(("auto", "identity", "logit", "log", "probit", "reciprocal", "power", "cloglog"))

function _desktop_fit_model_script(setup)
    colref(name) = ":" * script_string(name) * "n"
    personality = get(setup, "personality", "standard_least_squares")
    pname = get(JDoEPlatforms._PERSONALITIES, Symbol(personality), "Standard Least Squares")
    parts = ["Y( " * join(colref.(setup["y"]),", ") * " )",
        "Effects( " * join([join(colref.(terms)," * ") *
            ("rs" in get(setup,"effect_attributes",[String[] for _ in setup["effects"]])[i] ? " & RS" : "")
            for (i,terms) in enumerate(setup["effects"])],", ") * " )",
        "Personality( \"" * pname * "\" )"]
    if personality == "standard_least_squares"
        push!(parts, "Center Polynomials( " * (setup["center_polynomials"] ? "1" : "0") * " )")
        push!(parts, "Set Alpha Level( " * string(1-setup["level"]) * " )")
    else
        censor = get(setup, "censor", "")
        isempty(censor) || push!(parts, "Censor( " * colref(censor) * " )")
        if personality == "parametric_survival"
            dist = get(JDoEPlatforms._SURVIVAL_NAMES, Symbol(get(setup, "distribution", "weibull")), "Weibull")
            push!(parts, "Distribution( " * dist * " )")
        elseif personality == "generalized_linear_model"
            gdist = get(JDoEPlatforms._GLM_NAMES, Symbol(get(setup, "glm_distribution", "normal")), "Normal")
            push!(parts, "GLM Distribution( \"" * gdist * "\" )")
            lnk = get(setup, "link", "auto")
            lnk == "auto" || push!(parts, "Link Function( \"" * get(JDoEPlatforms._LINK_NAMES, Symbol(lnk), lnk) * "\" )")
        end
        freq = get(setup, "freq", String[])
        isempty(freq) || push!(parts, "Freq( " * join(colref.(freq), ", ") * " )")
        get(setup, "center_polynomials", true) || push!(parts, "Center Polynomials( 0 )")
        push!(parts, "Set Alpha Level( " * string(1-setup["level"]) * " )")
    end
    isempty(setup["by"]) || push!(parts,"By( " * join(colref.(setup["by"]),", ") * " )")
    if personality == "standard_least_squares"
        extra = get(setup,"report_options",Dict{String,Any}())
        sections = [name * "( 1 )" for (k,name) in _DESKTOP_FIT_REPORT_OPTIONS if get(extra,String(k),false) === true]
        push!(parts,"Run( Press( " * (setup["press"] ? "1" : "0") * " ), Confidence Intervals( " * (setup["confidence_intervals"] ? "1" : "0") * " )" *
            (isempty(sections) ? "" : ", " * colref(first(setup["y"])) * " << { " * join(sections,", ") * " }") * " )")
    else
        runopts = String[]
        get(setup, "wald_tests", false) && push!(runopts, "Wald Tests( 1 )")
        get(setup, "likelihood_ratio_tests", true) || push!(runopts, "Likelihood Ratio Tests( 0 )")
        push!(parts, isempty(runopts) ? "Run" : "Run( " * join(runopts, ", ") * " )")
    end
    "Fit Model( " * join(parts,", ") * " );"
end

# Structured effects keep column names separate from model-expression syntax.
# Compute the entire report before publishing settings or recording a script.
# Helpers for interactive SLS Profiler, Contour Profiler, Optimization & Save Columns
function _desktop_active_sls_fits(table::DataTable)
    report = LAST_REPORT[]
    report !== nothing && report.platform === :FitModel &&
        get(report.input, :personality, nothing) === :standard_least_squares ||
        throw(ArgumentError("The current report is not a Standard Least Squares fit."))
    ys = Symbol.(report.input[:Y])
    fits = JDoEStats.FitModelResult[]
    for y in ys
        rinput = get(get(report.input, :response_models, Dict()), String(y), report.input)
        opts = get(rinput, :options, Dict{Symbol,Any}())
        effs = String.(rinput[:effects])
        lvl = Float64(get(rinput, :level, 0.95))
        push!(fits, JDoEStats.fit_model(table, y, effs; level = lvl,
                                        center_polynomials = get(opts, :center_polynomials, true)))
    end
    return fits
end

function _default_response_limit(table::DataTable, fit::JDoEStats.FitModelResult)
    col = column(table, fit.response)
    rl = get_property(col, ResponseLimits)
    vals = fit.fitted .+ fit.residuals
    lo_d, hi_d = isempty(vals) ? (0.0, 1.0) : extrema(vals)
    lo_d == hi_d && (hi_d = lo_d + 1.0)
    if rl !== nothing
        gs = replace(lowercase(strip(rl.goal)), " " => "_")
        g = gs == "minimize" ? :minimize : gs == "match_target" ? :match_target : gs == "none" ? :none : :maximize
        lo = rl.lower === nothing ? lo_d : Float64(rl.lower)
        hi = rl.upper === nothing ? hi_d : Float64(rl.upper)
        lo >= hi && (hi = lo + 1.0)
        mid = rl.middle === nothing ? (lo + hi) / 2 : Float64(rl.middle)
        imp = rl.importance === nothing ? 1.0 : Float64(rl.importance)
        ld = rl.low_d === nothing ? 0.0183 : Float64(rl.low_d)
        md = rl.mid_d === nothing ? 0.5 : Float64(rl.mid_d)
        hd = rl.high_d === nothing ? 0.9819 : Float64(rl.high_d)
        return (goal = g, lower = lo, middle = mid, upper = hi, importance = imp,
                low_d = ld, mid_d = md, high_d = hd)
    end
    return (goal = :maximize, lower = lo_d, middle = (lo_d + hi_d) / 2, upper = hi_d, importance = 1.0,
            low_d = 0.0183, mid_d = 0.5, high_d = 0.9819)
end

function _parse_response_limits(request, table::DataTable, fits::Vector{JDoEStats.FitModelResult})
    raw = get(request, "response_limits", nothing)
    out = NamedTuple{(:goal, :lower, :middle, :upper, :importance, :low_d, :mid_d, :high_d),
                     Tuple{Symbol,Float64,Float64,Float64,Float64,Float64,Float64,Float64}}[]
    for (i, fit) in enumerate(fits)
        def = _default_response_limit(table, fit)
        if raw isa AbstractVector && i <= length(raw) && raw[i] isa AbstractDict
            it = raw[i]
            g = Symbol(lowercase(strip(string(get(it, "goal", string(def.goal))))))
            g in (:maximize, :minimize, :match_target, :none) || (g = def.goal)
            lo = Float64(get(it, "lower", def.lower))
            hi = Float64(get(it, "upper", def.upper))
            lo < hi || (hi = lo + 1e-6)
            mid = clamp(Float64(get(it, "middle", (lo + hi) / 2)), lo, hi)
            imp = max(0.0, Float64(get(it, "importance", def.importance)))
            ld = clamp(Float64(get(it, "low_d", def.low_d)), 0.0, 1.0)
            md = clamp(Float64(get(it, "mid_d", def.mid_d)), 0.0, 1.0)
            hd = clamp(Float64(get(it, "high_d", def.high_d)), 0.0, 1.0)
            push!(out, (goal = g, lower = lo, middle = mid, upper = hi, importance = imp,
                        low_d = ld, mid_d = md, high_d = hd))
        else
            push!(out, def)
        end
    end
    return out
end

function _build_sls_profile_payload(table::DataTable, fits::Vector{JDoEStats.FitModelResult},
                                    cur::Dict{Symbol,Any}, limits,
                                    x_factor_name::AbstractString, y_factor_name::AbstractString;
                                    feasible::Bool = true,
                                    factor_ranges::Dict{Symbol,Tuple{Float64,Float64}} = Dict{Symbol,Tuple{Float64,Float64}}(),
                                    x_range::Union{Nothing,Tuple{Float64,Float64}} = nothing,
                                    y_range::Union{Nothing,Tuple{Float64,Float64}} = nothing,
                                    include_importance::Bool = false)
    factors = JDoEStats.profile_factors(fits; dt = table)
    for f in factors
        if !haskey(cur, f.name)
            cur[f.name] = f.continuous ? f.mean : f.levels[1]
        elseif f.continuous
            cur[f.name] = Float64(cur[f.name])
        else
            s = string(cur[f.name])
            cur[f.name] = s in f.levels ? s : f.levels[1]
        end
    end
    f_out = Dict{String,Any}[]
    for f in factors
        push!(f_out, Dict{String,Any}(
            "name" => String(f.name),
            "continuous" => f.continuous,
            "low" => f.continuous ? f.low : 0.0,
            "high" => f.continuous ? f.high : 0.0,
            "current" => f.continuous ? Float64(cur[f.name]) : string(cur[f.name]),
            "levels" => f.levels,
        ))
    end

    r_out = Dict{String,Any}[]
    ds = Float64[]
    for (i, fit) in enumerate(fits)
        pred, se = JDoEStats.predict_at(fit, cur; dt = table)
        q = fit.df_error > 0 ? JDoEStats.Distributions.quantile(JDoEStats.Distributions.TDist(fit.df_error), 1 - (1 - fit.level) / 2) : NaN
        half = (isfinite(q) && isfinite(se)) ? q * se : 0.0
        lim = limits[i]
        dval = JDoEStats.desirability(pred, lim.goal; lower = lim.lower, middle = lim.middle, upper = lim.upper,
                                      low_d = lim.low_d, mid_d = lim.mid_d, high_d = lim.high_d)
        push!(ds, dval)
        col = column(table, fit.response)
        uprop = get_property(col, Units)
        units = uprop !== nothing ? uprop.text : ""
        rlprop = get_property(col, ResponseLimits)
        spec_lo = (rlprop !== nothing && rlprop.lower !== nothing && isfinite(Float64(rlprop.lower))) ? Float64(rlprop.lower) : nothing
        spec_hi = (rlprop !== nothing && rlprop.upper !== nothing && isfinite(Float64(rlprop.upper))) ? Float64(rlprop.upper) : nothing
        push!(r_out, Dict{String,Any}(
            "name" => String(fit.response),
            "units" => units,
            "current_y" => isfinite(pred) ? pred : 0.0,
            "se" => isfinite(se) ? se : 0.0,
            "ci_low" => isfinite(pred) ? pred - half : 0.0,
            "ci_high" => isfinite(pred) ? pred + half : 0.0,
            "goal" => String(lim.goal),
            "lower" => lim.lower,
            "middle" => lim.middle,
            "upper" => lim.upper,
            "low_d" => lim.low_d,
            "mid_d" => lim.mid_d,
            "high_d" => lim.high_d,
            "spec_lower" => spec_lo,
            "spec_upper" => spec_hi,
            "importance" => lim.importance,
            "desirability" => isfinite(dval) ? dval : 0.0,
        ))
    end
    overall = JDoEStats.overall_desirability(ds, Float64[l.importance for l in limits])

    # Prediction Profiler curves: responses × factors (21 pts per continuous factor)
    curves = Vector{Any}()
    trial = copy(cur)
    for fit in fits
        q = fit.df_error > 0 ? JDoEStats.Distributions.quantile(JDoEStats.Distributions.TDist(fit.df_error), 1 - (1 - fit.level) / 2) : NaN
        rcurves = Dict{String,Any}[]
        for f in factors
            orig_val = trial[f.name]
            if f.continuous
                rlo, rhi = get(factor_ranges, f.name, (f.low, f.high))
                (isfinite(rlo) && isfinite(rhi) && rhi > rlo) || ((rlo, rhi) = (f.low, f.high))
                xs = collect(range(rlo, rhi; length = 21))
                ys = Vector{Float64}(undef, 21)
                lo = Vector{Float64}(undef, 21)
                hi = Vector{Float64}(undef, 21)
                for (k, xv) in enumerate(xs)
                    trial[f.name] = xv
                    pr, se = JDoEStats.predict_at(fit, trial; dt = table)
                    h = (isfinite(q) && isfinite(se)) ? q * se : 0.0
                    p = isfinite(pr) ? pr : 0.0
                    ys[k] = p; lo[k] = p - h; hi[k] = p + h
                end
                push!(rcurves, Dict{String,Any}("xs" => xs, "ys" => ys, "ci_low" => lo, "ci_high" => hi))
            else
                xs = collect(1.0:length(f.levels))
                ys = Float64[]; lo = Float64[]; hi = Float64[]
                for lv in f.levels
                    trial[f.name] = lv
                    pr, se = JDoEStats.predict_at(fit, trial; dt = table)
                    h = (isfinite(q) && isfinite(se)) ? q * se : 0.0
                    p = isfinite(pr) ? pr : 0.0
                    push!(ys, p); push!(lo, p - h); push!(hi, p + h)
                end
                push!(rcurves, Dict{String,Any}("xs" => xs, "ys" => ys, "ci_low" => lo, "ci_high" => hi))
            end
            trial[f.name] = orig_val
        end
        push!(curves, rcurves)
    end

    # Contour Profiler 2D grid (29×29) across selected two continuous factors
    cont_factors = [f for f in factors if f.continuous]
    contour_payload = Dict{String,Any}("available" => false)
    if length(cont_factors) >= 2
        xf = let idx = findfirst(f -> String(f.name) == x_factor_name, cont_factors)
            idx === nothing ? cont_factors[1] : cont_factors[idx]
        end
        yf = let idx = findfirst(f -> String(f.name) == y_factor_name && f.name != xf.name, cont_factors)
            idx === nothing ? first(f for f in cont_factors if f.name != xf.name) : cont_factors[idx]
        end
        xlo, xhi = x_range === nothing ? (xf.low, xf.high) : x_range
        (isfinite(xlo) && isfinite(xhi) && xhi > xlo) || ((xlo, xhi) = (xf.low, xf.high))
        ylo, yhi = y_range === nothing ? (yf.low, yf.high) : y_range
        (isfinite(ylo) && isfinite(yhi) && yhi > ylo) || ((ylo, yhi) = (yf.low, yf.high))
        n_grid = 29
        gxs = collect(range(xlo, xhi; length = n_grid))
        gys = collect(range(ylo, yhi; length = n_grid))
        grids = Vector{Vector{Float64}}()
        ox, oy = trial[xf.name], trial[yf.name]
        for fit in fits
            vals = Vector{Float64}(undef, n_grid * n_grid)
            k = 1
            for yv in gys
                trial[yf.name] = yv
                for xv in gxs
                    trial[xf.name] = xv
                    pr, _ = JDoEStats.predict_at(fit, trial; dt = table)
                    vals[k] = isfinite(pr) ? pr : 0.0
                    k += 1
                end
            end
            push!(grids, vals)
        end
        trial[xf.name] = ox; trial[yf.name] = oy
        contour_payload = Dict{String,Any}(
            "available" => true,
            "x_factor" => String(xf.name),
            "y_factor" => String(yf.name),
            "nx" => n_grid,
            "ny" => n_grid,
            "xs" => gxs,
            "ys" => gys,
            "grids" => grids,
        )
    end

    out = Dict{String,Any}(
        "factors" => f_out,
        "responses" => r_out,
        "overall_desirability" => isfinite(overall) ? overall : 0.0,
        "feasible" => feasible,
        "curves" => curves,
        "contour" => contour_payload,
    )
    if include_importance
        vi = JDoEStats.variable_importance(fits; dt = table, n_samples = 2048)
        out["variable_importance"] = Dict{String,Any}(
            "factors" => String.(vi.factors),
            "responses" => String.(vi.responses),
            "overall_main" => vi.overall_main,
            "overall_total" => vi.overall_total,
            "main" => [vec(vi.main[r, :]) for r in 1:length(vi.responses)],
            "total" => [vec(vi.total[r, :]) for r in 1:length(vi.responses)],
        )
    end
    return out
end

function _desktop_fit_model(request, operation)
    table = _desktop_current_table(request)
    generation = _DESKTOP_TABLE_GENERATION[]
    if operation == "fit_model_profile" || operation == "fit_model_optimize"
        fits = _desktop_active_sls_fits(table)
        limits = _parse_response_limits(request, table, fits)
        cur = Dict{Symbol,Any}()
        raw_cur = get(request, "current_x", nothing)
        if raw_cur isa AbstractDict
            for (k, v) in raw_cur
                cur[Symbol(k)] = v
            end
        end
        xf = strip(_desktop_string(request, "x_factor"; default = "", empty = true))
        yf = strip(_desktop_string(request, "y_factor"; default = "", empty = true))
        factor_ranges = Dict{Symbol,Tuple{Float64,Float64}}()
        raw_fr = get(request, "factor_ranges", nothing)
        if raw_fr isa AbstractDict
            for (k, v) in raw_fr
                if v isa AbstractVector && length(v) == 2
                    lo, hi = Float64(v[1]), Float64(v[2])
                    (isfinite(lo) && isfinite(hi) && hi > lo) && (factor_ranges[Symbol(k)] = (lo, hi))
                end
            end
        end
        function _opt_range(key::String)
            v = get(request, key, nothing)
            if v isa AbstractVector && length(v) == 2
                lo, hi = Float64(v[1]), Float64(v[2])
                (isfinite(lo) && isfinite(hi) && hi > lo) && return (lo, hi)
            end
            return nothing
        end
        x_range = _opt_range("x_range")
        y_range = _opt_range("y_range")
        if operation == "fit_model_optimize"
            bounds = Dict{Symbol,Tuple{Float64,Float64}}()
            raw_b = get(request, "bounds", nothing)
            if raw_b isa AbstractDict
                for (k, v) in raw_b
                    if v isa AbstractVector && length(v) == 2
                        lo, hi = Float64(v[1]), Float64(v[2])
                        lo <= hi && (bounds[Symbol(k)] = (lo, hi))
                    end
                end
            end
            locked = Set{Symbol}()
            raw_l = get(request, "locked", nothing)
            if raw_l isa AbstractVector
                for k in raw_l; push!(locked, Symbol(k)); end
            end
            lcons = Tuple{Dict{Symbol,Float64},Float64}[]
            raw_c = get(request, "linear_constraints", nothing)
            if raw_c isa AbstractVector
                for item in raw_c
                    item isa AbstractDict || continue
                    coeffs = Dict{Symbol,Float64}()
                    rc = get(item, "coeffs", nothing)
                    if rc isa AbstractDict
                        for (k, v) in rc
                            coeffs[Symbol(k)] = Float64(v)
                        end
                    end
                    rhs = Float64(get(item, "rhs", 0.0))
                    isempty(coeffs) || push!(lcons, (coeffs, rhs))
                end
            end
            trips = _desktop_integer(request, "trips"; default = 20, min = 1, max = 200)
            max_iter = _desktop_integer(request, "max_iter"; default = 250, min = 10, max = 5000)
            tol = _doe_number(request, "tol"; default = 1e-5)
            opt = JDoEStats.maximize_desirability(fits, limits;
                start = isempty(cur) ? nothing : cur, dt = table,
                bounds = isempty(bounds) ? nothing : bounds,
                locked = locked, linear_constraints = lcons,
                trips = trips, max_iter = max_iter, tol = tol)
            include_imp = _desktop_boolean(request, "include_importance"; default = false)
            return _build_sls_profile_payload(table, fits, copy(opt.settings), limits, xf, yf;
                feasible = opt.feasible, factor_ranges = factor_ranges, x_range = x_range, y_range = y_range,
                include_importance = include_imp)
        else
            include_imp = _desktop_boolean(request, "include_importance"; default = false)
            return _build_sls_profile_payload(table, fits, cur, limits, xf, yf;
                factor_ranges = factor_ranges, x_range = x_range, y_range = y_range,
                include_importance = include_imp)
        end
    end

    if operation == "fit_model_save_column"
        fits = _desktop_active_sls_fits(table)
        resp_name = strip(_desktop_string(request, "response"; default = "", empty = true))
        kind = lowercase(strip(_desktop_string(request, "kind")))
        targets = isempty(resp_name) ? fits : filter(f -> String(f.response) == resp_name, fits)
        isempty(targets) && throw(ArgumentError("Response '$resp_name' not found in current fit."))
        get(table.metadata, "locked", false) && throw(ArgumentError("The data table is locked."))
        created = String[]
        nr = n_rows(table)
        function unique_col(base::String)
            nm = base; k = 2
            while has_column(table, nm); nm = "$(base) $(k)"; k += 1; end
            return nm
        end
        for fit in targets
            rname = String(fit.response)
            if kind == "prediction_formula"
                fsrc = JDoEStats.prediction_formula(fit, table)
                cname = unique_col("Pred Formula $(rname)")
                col = Column(cname, Vector{Union{Missing,Float64}}(missing, nr);
                             data_type = :Numeric, modeling_type = :Continuous,
                             properties = ColumnProperty[Formula(fsrc)])
                add_column!(table, col)
                push!(created, cname)
            elseif kind in ("residuals", "studentized_residuals", "hats", "cooks_d")
                vals = Vector{Union{Missing,Float64}}(missing, nr)
                src_v = kind == "residuals" ? fit.residuals :
                        kind == "studentized_residuals" ? (isempty(fit.externally_studentized) ? fit.studentized : fit.externally_studentized) :
                        kind == "hats" ? fit.leverage : fit.cooks_d
                for (k, ri) in enumerate(fit.rows)
                    k <= length(src_v) && isfinite(src_v[k]) && (vals[ri] = src_v[k])
                end
                prefix = kind == "residuals" ? "Residual" :
                         kind == "studentized_residuals" ? "Studentized Resid" :
                         kind == "hats" ? "Hats" : "Cook's D Influence"
                cname = unique_col("$(prefix) $(rname)")
                add_column!(table, Column(cname, vals; data_type = :Numeric, modeling_type = :Continuous))
                push!(created, cname)
            elseif kind in ("mean_ci", "indiv_ci", "pred_var")
                q = fit.df_error > 0 ? JDoEStats.Distributions.quantile(JDoEStats.Distributions.TDist(fit.df_error), 1 - (1 - fit.level) / 2) : NaN
                lo_v = Vector{Union{Missing,Float64}}(missing, nr)
                hi_v = Vector{Union{Missing,Float64}}(missing, nr)
                pv_v = Vector{Union{Missing,Float64}}(missing, nr)
                for (k, ri) in enumerate(fit.rows)
                    h_i = fit.leverage[k]
                    var_mean = isfinite(fit.ms_error) ? fit.ms_error * max(h_i, 0.0) : NaN
                    var_ind = isfinite(fit.ms_error) ? fit.ms_error * (1.0 + max(h_i, 0.0)) : NaN
                    isfinite(var_mean) && (pv_v[ri] = var_mean)
                    if isfinite(q)
                        se_use = kind == "mean_ci" ? sqrt(max(var_mean, 0.0)) : sqrt(max(var_ind, 0.0))
                        lo_v[ri] = fit.fitted[k] - q * se_use
                        hi_v[ri] = fit.fitted[k] + q * se_use
                    end
                end
                if kind == "pred_var"
                    cname = unique_col("Pred Var $(rname)")
                    add_column!(table, Column(cname, pv_v; data_type = :Numeric, modeling_type = :Continuous))
                    push!(created, cname)
                else
                    tag = kind == "mean_ci" ? "Mean" : "Indiv"
                    c1 = unique_col("Lower 95% $(tag) $(rname)")
                    c2 = unique_col("Upper 95% $(tag) $(rname)")
                    add_column!(table, Column(c1, lo_v; data_type = :Numeric, modeling_type = :Continuous))
                    add_column!(table, Column(c2, hi_v; data_type = :Numeric, modeling_type = :Continuous))
                    push!(created, c1, c2)
                end
            else
                throw(ArgumentError("Unsupported Save Columns kind '$kind'."))
            end
        end
        kind == "prediction_formula" && refresh_formulas!(table)
        return Dict{String,Any}("saved_columns" => created, "count" => length(created))
    end

    if operation == "fit_model_edit_effects"
        previous = LAST_REPORT[]
        previous !== nothing && previous.platform === :FitModel &&
            get(previous.input, :personality, nothing) === :standard_least_squares ||
            throw(ArgumentError("The current report is not a Standard Least Squares fit."))
        resp = String(strip(_desktop_string(request, "response"; default = "", empty = true)))
        raw_effs = get(request, "effects", nothing)
        raw_effs isa AbstractVector && !isempty(raw_effs) ||
            throw(ArgumentError("Model needs at least one effect."))
        if isempty(resp)
            setup = _desktop_fit_report_setup(Dict("response" => String(first(previous.input[:Y]))))
            setup["y"] = String.(previous.input[:Y])
            setup["effects"] = [String.(e) for e in raw_effs]
            setup["effect_attributes"] = [String[] for _ in raw_effs]
            setup["table_generation"] = generation
            setup["save_setup"] = false
            return _desktop_fit_model(setup, "fit_model_run")
        else
            setup = _desktop_fit_report_setup(Dict("response" => resp))
            setup["effects"] = [String.(e) for e in raw_effs]
            setup["effect_attributes"] = [String[] for _ in raw_effs]
            setup["table_generation"] = generation
            setup["save_setup"] = false
            res = _desktop_fit_model(setup, "fit_model_run")
            if length(previous.input[:Y]) > 1
                LAST_REPORT[] = _desktop_merge_fit_response(previous, LAST_REPORT[], resp)
            end
            return res
        end
    end

    if operation == "fit_model_delete"
        previous = LAST_REPORT[]
        resp = String(strip(_desktop_string(request, "response"; default = "", empty = true)))
        if isempty(resp) && previous !== nothing && length(get(previous.input, :Y, Symbol[])) > 1
            setup = _desktop_fit_report_setup(Dict("response" => String(first(previous.input[:Y]))))
            indices = get(request, "effect_indices", nothing)
            indices isa AbstractVector && !isempty(indices) && all(i -> i isa Integer && !(i isa Bool) &&
                1 <= i <= length(setup["effects"]), indices) || throw(ArgumentError("Choose existing effects in the current report."))
            setup["y"] = String.(previous.input[:Y])
            setup["effect_attributes"] = [a for (i, a) in enumerate(setup["effect_attributes"]) if !(i in indices)]
            setup["effects"] = [e for (i, e) in enumerate(setup["effects"]) if !(i in indices)]
            isempty(setup["effects"]) && throw(ArgumentError("Keep at least one model effect."))
            setup["table_generation"] = generation
            setup["save_setup"] = false
            return _desktop_fit_model(setup, "fit_model_run")
        end
        setup = _desktop_fit_report_setup(request)
        indices = get(request,"effect_indices",nothing)
        indices isa AbstractVector && !isempty(indices) && all(i->i isa Integer && !(i isa Bool) &&
            1<=i<=length(setup["effects"]),indices) || throw(ArgumentError("Choose existing effects in the current report."))
        setup["effect_attributes"] = [a for (i,a) in enumerate(setup["effect_attributes"]) if !(i in indices)]
        setup["effects"] = [e for (i,e) in enumerate(setup["effects"]) if !(i in indices)]
        isempty(setup["effects"]) && throw(ArgumentError("Keep at least one model effect."))
        setup["table_generation"] = generation
        setup["save_setup"] = false
        result = _desktop_fit_model(setup,"fit_model_run")
        if length(previous.input[:Y])>1
            LAST_REPORT[] = _desktop_merge_fit_response(previous,LAST_REPORT[],only(setup["y"]))
        end
        return result
    end
    if operation == "fit_model_source"
        recall = _DESKTOP_FIT_MODEL_RECALL[]
        recalled = recall !== nothing && recall[1] === table ? recall[2] : nothing
        if recalled !== nothing
            needed = vcat(recalled["y"], recalled["by"], get(recalled, "freq", String[]),
                          reduce(vcat, recalled["effects"]; init = String[]))
            censor_name = get(recalled, "censor", "")
            isempty(censor_name) || push!(needed, censor_name)
            all(name -> has_column(table, name), needed) || (recalled = nothing)
        end
        return Dict("table_generation"=>generation,
            "columns"=>[Dict("name"=>c.name, "continuous"=>c.data_type === :Numeric && c.modeling_type === :Continuous,
                "numeric"=>c.data_type === :Numeric,
                "formula"=>has_property(c,Formula))
                for c in table.columns if !get(get(get(table.metadata,"desktop_columns",Dict()),c.name,Dict()),"excluded",false)],
            "locked"=>get(table.metadata,"locked",false),
            "recall_setup"=>recalled,
            "saved_setup"=>get(request,"from_report",false) === true ? _desktop_fit_report_setup(request) :
                get(table.metadata,"desktop_fit_model",nothing))
    end
    personality_str = lowercase(strip(_desktop_string(request, "personality"; default = "standard_least_squares")))
    haskey(_DESKTOP_FIT_PERSONALITIES, personality_str) ||
        throw(ArgumentError("Unsupported Fit Model personality '$personality_str'."))
    personality = _DESKTOP_FIT_PERSONALITIES[personality_str]
    ys = _desktop_names(request,"y")
    isempty(ys) && throw(ArgumentError("Choose at least one response column."))
    by = _desktop_names(request,"by";default=String[])
    freq = _desktop_names(request,"freq";default=String[])
    length(freq) <= 1 || throw(ArgumentError("Fit Model accepts at most one Freq column."))
    censor = strip(_desktop_string(request,"censor";default="",empty=true))
    foreach(name->column(table,name),vcat(ys,by,freq))
    isempty(censor) || column(table,censor)
    if personality in (:standard_least_squares, :manova)
        all(name->column(table,name).data_type === :Numeric && column(table,name).modeling_type === :Continuous,ys) ||
            throw(ArgumentError("$(JDoEPlatforms._PERSONALITIES[personality]) requires continuous numeric responses."))
        personality === :manova && length(ys) < 2 &&
            throw(ArgumentError("Manova requires at least two continuous response columns."))
        isempty(freq) || throw(ArgumentError("$(JDoEPlatforms._PERSONALITIES[personality]) does not accept a Freq column."))
    else
        length(ys) == 1 || throw(ArgumentError("$(JDoEPlatforms._PERSONALITIES[personality]) accepts exactly one response column."))
        ycol = column(table, first(ys))
        if personality in (:parametric_survival, :proportional_hazard, :stepwise)
            ycol.data_type === :Numeric && ycol.modeling_type === :Continuous ||
                throw(ArgumentError("$(JDoEPlatforms._PERSONALITIES[personality]) requires a continuous numeric response."))
        elseif personality === :generalized_linear_model
            ycol.data_type === :Numeric ||
                throw(ArgumentError("Generalized Linear Model requires a numeric response."))
        end
    end
    isempty(freq) || column(table, first(freq)).data_type === :Numeric ||
        throw(ArgumentError("Freq requires a numeric column."))
    raw = get(request,"effects",nothing)
    raw isa AbstractVector && 1 <= length(raw) <= 256 || throw(ArgumentError("Choose 1–256 model effects."))
    order = Dict(c.name=>i for (i,c) in enumerate(table.columns))
    effects = Vector{String}[]
    attributes = Vector{String}[]
    rawattrs = get(request,"effect_attributes",[String[] for _ in raw])
    rawattrs isa AbstractVector && length(rawattrs)==length(raw) || throw(ArgumentError("Effect attributes must match effects."))
    for (index,effect) in enumerate(raw)
        effect isa AbstractVector && 1 <= length(effect) <= 10 && all(x->x isa AbstractString,effect) ||
            throw(ArgumentError("Each effect must contain one to ten column names."))
        terms = String.(effect)
        foreach(name->column(table,name),terms)
        any(name->name in ys,terms) && throw(ArgumentError("A response cannot also be a model effect."))
        for name in unique(terms)
            if count(==(name),terms)>1
                c = column(table,name)
                c.data_type === :Numeric && c.modeling_type === :Continuous ||
                    throw(ArgumentError("Polynomial terms require continuous numeric columns."))
            end
        end
        sort!(terms;by=name->order[name])
        attrs = rawattrs[index]
        attrs isa AbstractVector && all(==("rs"),attrs) || throw(ArgumentError("Only response-surface attributes are supported."))
        if !(terms in effects)
            push!(effects,terms); push!(attributes,String.(unique(attrs)))
        end
    end
    any(name->name in by,ys) && throw(ArgumentError("A response cannot also be a By column."))
    any(name->name in by,Iterators.flatten(effects)) &&
        throw(ArgumentError("A By column cannot also be a model effect."))
    center = _desktop_boolean(request,"center_polynomials";default=true)
    press = _desktop_boolean(request,"press";default=true)
    intervals = _desktop_boolean(request,"confidence_intervals";default=true)
    level = _doe_number(request,"level";default=.95)
    isfinite(level) && 0 < level < 1 || throw(ArgumentError("Confidence level must be between zero and one."))
    save_setup = operation == "fit_model_save" || _desktop_boolean(request,"save_setup";default=true)
    save_setup && get(table.metadata,"locked",false) &&
        throw(ArgumentError("The data table is locked. Turn off Save Setup to analyze it."))
    # Always quote column names, including names containing *, [, commas or quotes.
    strings = [join([":" * script_string(name) * "n" for name in terms]," * ") *
        ("rs" in attributes[i] ? " & RS" : "") for (i,terms) in enumerate(effects)]
    language = _desktop_string(request,"language";default="en")
    language in ("en","zh-CN") || throw(ArgumentError("Unsupported report language."))
    options = Dict{Symbol,Any}(:center_polynomials=>center,:confidence_intervals=>intervals,:language=>language)
    setup = Dict{String,Any}("y"=>ys,"by"=>by,"effects"=>effects,"center_polynomials"=>center,
        "press"=>press,"confidence_intervals"=>intervals,"level"=>level,"effect_attributes"=>attributes)
    if personality === :standard_least_squares
        options[:press] = press
        emphasis = lowercase(strip(_desktop_string(request, "emphasis"; default = "effect_leverage")))
        emphasis in ("effect_leverage", "effect_screening", "minimal_report") ||
            throw(ArgumentError("Emphasis must be effect_leverage, effect_screening, or minimal_report."))
        options[:emphasis] = Symbol(emphasis)
        setup["emphasis"] = emphasis
        extra = _desktop_fit_report_options(get(request,"report_options",nothing))
        foreach(k->options[Symbol(k)] = true,keys(extra))
        isempty(extra) || (setup["report_options"] = extra)
    else
        setup["personality"] = personality_str
        isempty(freq) || (setup["freq"] = freq)
        lr_tests = _desktop_boolean(request,"likelihood_ratio_tests";default=true)
        wald_tests = _desktop_boolean(request,"wald_tests";default=false)
        options[:likelihood_ratio_tests] = lr_tests
        options[:wald_tests] = wald_tests
        setup["likelihood_ratio_tests"] = lr_tests
        setup["wald_tests"] = wald_tests
        if personality in (:parametric_survival, :proportional_hazard)
            if !isempty(censor)
                options[:censor] = Symbol(censor)
                setup["censor"] = censor
            end
            raw_cc = get(request, "censor_code", 1)
            if raw_cc isa AbstractString
                s = strip(raw_cc)
                if !isempty(s)
                    parsed = tryparse(Int, s)
                    censor_code = parsed !== nothing ? parsed : (tryparse(Float64, s) !== nothing ? parse(Float64, s) : s)
                else
                    censor_code = 1
                end
            else
                censor_code = raw_cc
            end
            options[:censor_code] = censor_code
            setup["censor_code"] = censor_code
            if personality === :parametric_survival
                dist = lowercase(strip(_desktop_string(request,"distribution";default="weibull")))
                dist in _DESKTOP_SURVIVAL_DISTS || throw(ArgumentError("Unknown survival distribution '$dist'."))
                options[:distribution] = Symbol(dist)
                setup["distribution"] = dist
            else
                ties = lowercase(strip(_desktop_string(request,"ties";default="breslow")))
                ties in ("breslow", "efron") || throw(ArgumentError("Ties method must be 'breslow' or 'efron'."))
                options[:ties] = Symbol(ties)
                setup["ties"] = ties
                rr = _desktop_boolean(request,"risk_ratios";default=true)
                bs = _desktop_boolean(request,"baseline_survival";default=false)
                options[:risk_ratios] = rr
                options[:baseline_survival] = bs
                setup["risk_ratios"] = rr
                setup["baseline_survival"] = bs
            end
        elseif personality in (:nominal_logistic, :ordinal_logistic)
            or_flag = _desktop_boolean(request,"odds_ratios";default=true)
            options[:odds_ratios] = or_flag
            setup["odds_ratios"] = or_flag
        elseif personality === :stepwise
            dir = lowercase(strip(_desktop_string(request, "direction"; default = "forward")))
            dir in ("forward", "backward", "mixed") || throw(ArgumentError("Stepwise direction must be forward, backward or mixed."))
            crit = lowercase(strip(_desktop_string(request, "criterion"; default = "pvalue")))
            crit in ("pvalue", "aicc", "bic") || throw(ArgumentError("Stepwise criterion must be pvalue, aicc or bic."))
            pe = _doe_number(request, "p_enter"; default = 0.25)
            pl = _doe_number(request, "p_leave"; default = 0.10)
            options[:direction] = Symbol(dir); options[:criterion] = Symbol(crit)
            options[:p_enter] = pe; options[:p_leave] = pl
            setup["direction"] = dir; setup["criterion"] = crit
            setup["p_enter"] = pe; setup["p_leave"] = pl
        elseif personality === :generalized_linear_model
            gdist = lowercase(strip(_desktop_string(request,"glm_distribution";default="normal")))
            gdist in _DESKTOP_GLM_DISTS || throw(ArgumentError("Unknown GLM distribution '$gdist'."))
            lnk = lowercase(strip(_desktop_string(request,"link";default="auto")))
            lnk in _DESKTOP_GLM_LINKS || throw(ArgumentError("Unknown GLM link '$lnk'."))
            od = _desktop_boolean(request,"overdispersion";default=false)
            options[:glm_distribution] = Symbol(gdist)
            options[:link] = Symbol(lnk)
            options[:overdispersion] = od
            setup["glm_distribution"] = gdist
            setup["link"] = lnk
            setup["overdispersion"] = od
        end
    end
    # Save a model specification without fitting; a failed fit never publishes a setup.
    report = operation == "fit_model_save" ? nothing : run_platform(:FitModel,table,
        RoleSpec(y=Symbol.(ys),by=Symbol.(by),freq=Symbol.(freq)); effects=strings,
        personality=personality,level,options)
    script = _desktop_fit_model_script(setup)
    index = findfirst(s->s.name=="Model",table.table_scripts)
    changed = save_setup && (get(table.metadata,"desktop_fit_model",nothing) != setup ||
        index === nothing || table.table_scripts[index].source != script)
    if changed
        table.metadata["desktop_fit_model"] = setup
        model = TableScript("Model",script)
        index === nothing ? push!(table.table_scripts,model) : (table.table_scripts[index]=model)
    end
    if report !== nothing
        # Keep replay options identical to the interactive report.
        report = AnalysisReport(report.platform,report.input,report.root;script=personality === :standard_least_squares ? [script] : report.script)
        _record_report!(SESSION[],report)
        _DESKTOP_FIT_MODEL_RECALL[] = (table,deepcopy(setup))
    end
    return Dict("table_generation"=>generation,"setup_saved"=>changed,"changed"=>changed,"effects"=>effects)
end
