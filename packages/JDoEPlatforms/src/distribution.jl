# ---------------------------------------------------------------------------
# Distribution platform
#
# Observed (string table, sample-table scripts): launch grammar
# `Distribution( Continuous Distribution( Column( :x ), Quantiles( 1 ),
# Summary Statistics( 1 ), Histogram( 1 ), Outlier Box Plot( 1 ), Normal
# Quantile Plot( 1 ), Fit Distribution( Normal ), … ), Nominal Distribution(
# Column( :y ), Order By( "Count Ascending" ) ), By( :g ), Freq( :f ) )`;
# report outlines Quantiles (100.0% maximum … 0.0% minimum), Summary
# Statistics (Mean, Std Dev, Std Err Mean, Upper 95% Mean, Lower 95% Mean,
# N), Fitted <Distribution> with Parameter Estimates (Type, Parameter,
# Estimate, Lower 95%, Upper 95%) and Goodness-of-Fit Test, Confidence
# Intervals (Parameter, Estimate, Lower CI, Upper CI, 1-Alpha), Test Mean
# (Hypothesized Value, Actual Estimate, DF, Std Dev; Test Statistic,
# Prob > |t|, Prob > t, Prob < t — z when the standard deviation is known;
# Signed-Rank), Test Std Dev (Test Statistic, Min PValue, Prob < ChiSq,
# Prob > ChiSq), Tolerance Interval (Proportion, Lower TI, Upper TI),
# Prediction Interval (Future N, Lower PI, Upper PI), Capability Analysis
# (Specification, Value; CP, CPK, CPL, CPU, Cpm; Z Bench, Z LSL, Z USL,
# Percent, PPM, Sigma Quality), Frequencies (Level, Count, Prob, StdErr
# Prob, Cum Prob; N Missing, Levels), Test Probabilities, and the plots
# Histogram, Outlier Box Plot, Normal Quantile Plot, CDF Plot, Mosaic Plot.
# By groups give one report per level; Freq counts replicate rows (Inferred:
# the reference's frequency semantics for integer counts); Weight is rejected.
# ---------------------------------------------------------------------------

const DISTRIBUTION_QUANTILES = JDoEStats.DEFAULT_QUANTILE_PROBS

const _DIST_FIT_NAMES = Dict{Symbol,String}(
    :normal => "Normal", :lognormal => "LogNormal", :weibull => "Weibull", :exponential => "Exponential",
    :gamma => "Gamma", :beta => "Beta", :sev => "Extreme Value", :cauchy => "Cauchy", :logistic => "Logistic",
    :loglogistic => "Loglogistic", :frechet => "Frechet", :johnson_su => "Johnson Su", :johnson_sb => "Johnson Sb",
    :johnson_sl => "Johnson Sl", :glog => "GLog", :shash => "SHASH", :weibull_threshold => "Weibull with threshold",
    :normal_mixture2 => "Normal 2 Mixture", :normal_mixture3 => "Normal 3 Mixture",
    :poisson => "Poisson", :binomial => "Binomial", :gamma_poisson => "Gamma Poisson", :beta_binomial => "Beta Binomial")

_fit_script_name(f::Symbol) = get(_DIST_FIT_NAMES, f, titlecase(String(f)))

# Replicate values by integer frequency counts.
function _expand_freq(values::AbstractVector, freq::AbstractVector)
    out = Any[]
    for (v, f) in zip(values, freq)
        (f === missing || !(f isa Real) || !isfinite(f)) && continue
        (f >= 0 && isinteger(f)) || throw(ArgumentError("Frequency counts must be non-negative integers, got $f."))
        for _ in 1:Int(f)
            push!(out, v)
        end
    end
    return out
end

_col_values(dt::DataTable, name::Symbol, freq::Union{Nothing,Symbol}) =
    freq === nothing ? column(dt, name).data : _expand_freq(column(dt, name).data, column(dt, freq).data)

_is_continuous(dt::DataTable, c::Symbol) =
    modeling_type(column(dt, c)) === :Continuous && data_type(column(dt, c)) === :Numeric

function _level_order(dt::DataTable, c::Symbol, values)
    col = column(dt, c)
    present = unique(v for v in values if v !== missing)
    if has_property(col, ValueOrder)
        order = get_property(col, ValueOrder).order
        ordered = Any[]
        for o in order, v in present
            (string(v) == o && !(v in ordered)) && push!(ordered, v)
        end
        for v in present
            v in ordered || push!(ordered, v)
        end
        return ordered
    end
    try
        return sort(present)
    catch
        return sort(present; by = string)
    end
end

_val(x::Real) = isfinite(x) ? Float64(x) : missing

# Continuous column report ---------------------------------------------------------
# The reference Capability Analysis tables (shared with the Control Chart platform).
function _capability_tables(pc)
    spec = TableNode(["Specification", "Value"], Any[Any["Lower Spec Limit", _val(pc.lsl)],
                                                    Any["Upper Spec Limit", _val(pc.usl)],
                                                    Any["Target", _val(pc.target)]])
    idx = TableNode(["Capability", "Index", "Lower CI", "Upper CI"],
                    Any[Any["CP", pc.cp, pc.cp_lower, pc.cp_upper], Any["CPK", pc.cpk, pc.cpk_lower, pc.cpk_upper],
                        Any["CPL", pc.cpl, pc.cpl_lower, pc.cpl_upper], Any["CPU", pc.cpu, pc.cpu_lower, pc.cpu_upper],
                        Any["Cpm", pc.cpm, missing, missing]])
    out = TableNode(["Portion", "Percent", "PPM", "Actual Percent"],
                    Any[Any["Below LSL", pc.pct_below, pc.ppm_below, pc.actual_pct_below],
                        Any["Above USL", pc.pct_above, pc.ppm_above, pc.actual_pct_above],
                        Any["Total Outside", pc.pct_total, pc.ppm_total, pc.actual_pct_total]])
    zs = TableNode(["", "Value"], Any[Any["Z Bench", pc.z_bench], Any["Z LSL", pc.z_lsl], Any["Z USL", pc.z_usl],
                                      Any["Sigma Quality", pc.sigma_quality]])
    return ReportNode[spec, idx, out, zs]
end

function _continuous_report(dt::DataTable, name::Symbol, values, opts::Dict{Symbol,Any},
                            level::Float64)
    children = ReportNode[]
    numeric = Float64[Float64(v) for v in values if v isa Real && isfinite(v)]
    nmiss = count(v -> !(v isa Real && isfinite(v)), values)
    isempty(numeric) && return OutlineNode(string(name), ReportNode[TextNode("No non-missing numeric values.")])
    get(opts, :histogram, true) && push!(children, PlotNode(PlotSpec(:histogram; data = Dict("values" => numeric),
                                                                       options = Dict("column" => string(name)))))
    get(opts, :outlier_box_plot, true) && push!(children, PlotNode(PlotSpec(:outlier_box_plot;
        data = Dict("values" => numeric), options = Dict("column" => string(name)))))
    get(opts, :normal_quantile_plot, false) && push!(children, PlotNode(PlotSpec(:normal_quantile_plot;
        data = Dict("values" => sort(numeric)), options = Dict("column" => string(name)))))
    get(opts, :cdf_plot, false) && push!(children, PlotNode(PlotSpec(:cdf_plot; data = Dict("values" => sort(numeric)),
                                                                      options = Dict("column" => string(name)))))
    if get(opts, :quantiles, true)
        qr = JDoEStats.quantiles(numeric; probs = get(opts, :quantile_probs, DISTRIBUTION_QUANTILES))
        rows = Any[Any[strip(qr.labels[i] * " " * qr.names[i]), qr.values[i]] for i in eachindex(qr.probs)]
        push!(children, OutlineNode("Quantiles", TableNode(["Quantile", "Value"], rows;
                                                           meta = Dict("probs" => qr.probs))))
    end
    if get(opts, :summary_statistics, true)
        m = JDoEStats.moments(numeric; level = level)
        pct = @sprintf("%g", 100level)
        rows = Any[Any["Mean", m.mean], Any["Std Dev", m.std], Any["Std Err Mean", m.se_mean],
                   Any["Upper $(pct)% Mean", m.ci_high], Any["Lower $(pct)% Mean", m.ci_low], Any["N", m.n]]
        if get(opts, :customize_summary_statistics, false)
            append!(rows, Any[Any["Sum", m.sum], Any["Variance", m.variance], Any["Skewness", m.skewness],
                              Any["Kurtosis", m.kurtosis], Any["CV", m.cv], Any["N Missing", nmiss],
                              Any["N Zero", m.n_zero], Any["N Unique", m.n_unique], Any["Uncorrected SS", m.uncorrected_ss],
                              Any["Corrected SS", m.corrected_ss], Any["Autocorrelation", m.autocorrelation],
                              Any["Minimum", m.min], Any["Maximum", m.max], Any["Median", m.median], Any["Mode", m.mode],
                              Any["Trimmed Mean", m.trimmed_mean], Any["Geometric Mean", m.geometric_mean],
                              Any["Range", m.range], Any["Interquartile Range", m.iqr],
                              Any["Median Absolute Deviation", m.mad], Any["Sum Wgt", m.sum_wgt]])
        end
        push!(children, OutlineNode("Summary Statistics", TableNode(["Statistic", "Value"], rows)))
    end
    for fam in get(opts, :fit, Symbol[])
        fit = JDoEStats.fit_distribution(numeric; family = fam, level = level)
        pct = @sprintf("%g", 100level)
        est = TableNode(["Type", "Parameter", "Estimate", "Lower $(pct)%", "Upper $(pct)%"],
                        Any[Any[fit.types[i], fit.parameters[i], fit.estimates[i], fit.ci_low[i], fit.ci_high[i]]
                            for i in eachindex(fit.parameters)])
        fitkids = ReportNode[OutlineNode("Parameter Estimates", ReportNode[est,
            TextNode(@sprintf("-2log(Likelihood) = %.6g   AICc = %.6g   BIC = %.6g", fit.neg2loglik, fit.aicc, fit.bic))])]
        gof = get(opts, :goodness_of_fit, true)
        if gof
            try
                g = JDoEStats.goodness_of_fit(numeric, fit; rng = Random.MersenneTwister(get(opts, :seed, 1)))
                plabel = g.test === :shapiro_wilk ? "Prob<W" : g.test === :cramer_von_mises ? "Prob>W^2" :
                         g.test in (:kolmogorov, :ksl) ? "Prob>D" : g.test === :pearson ? "Prob>X2" : "Prob"
                push!(fitkids, OutlineNode("Goodness-of-Fit Test", TableNode(
                    [g.label, g.statistic_name, plabel],
                    Any[Any["", g.statistic, g.pvalue]];
                    meta = Dict("test" => g.test, "pvalue_method" => g.pvalue_method))))
            catch err
                err isa ArgumentError || rethrow()
                push!(fitkids, TextNode("Goodness-of-fit test not available: " * err.msg))
            end
        end
        cx = collect(range(minimum(numeric), maximum(numeric); length = 200))
        cy = Float64[try Distributions.pdf(fit.dist, x) catch; NaN end for x in cx]
        push!(fitkids, PlotNode(PlotSpec(:fitted_density; data = Dict("values" => numeric, "curve_x" => cx, "curve_y" => cy),
                                         options = Dict("family" => String(fam), "label" => fit.label))))
        push!(children, OutlineNode("Fitted " * fit.label, fitkids))
    end
    if haskey(opts, :confidence_intervals)
        ci = JDoEStats.confidence_intervals(numeric; level = level, sigma = get(opts, :sigma, nothing))
        push!(children, OutlineNode("Confidence Intervals", TableNode(
            ["Parameter", "Estimate", "Lower CI", "Upper CI", "1-Alpha"],
            Any[Any["Mean", ci.mean, ci.mean_low, ci.mean_high, level],
                Any["Std Dev", ci.std, ci.std_low, ci.std_high, level]])))
    end
    if haskey(opts, :test_mean)
        mu0 = Float64(opts[:test_mean])
        sigma = get(opts, :sigma, nothing)
        t = JDoEStats.test_mean(numeric; mu0 = mu0, sigma = sigma, level = level)
        stat = sigma === nothing ? "t Test" : "z Test"
        head = TableNode(["Hypothesized Value", "Actual Estimate", "DF", "Std Dev"],
                         Any[Any[mu0, t.estimate, t.df, t.std]])
        tests = TableNode(["", stat], Any[Any["Test Statistic", t.statistic],
                                           Any[sigma === nothing ? "Prob > |t|" : "Prob > |z|", t.p_two],
                                           Any[sigma === nothing ? "Prob > t" : "Prob > z", t.p_greater],
                                           Any[sigma === nothing ? "Prob < t" : "Prob < z", t.p_less]])
        kids = ReportNode[head, tests]
        if get(opts, :signed_rank, false)
            sr = JDoEStats.signed_rank_test(numeric; mu0 = mu0)
            push!(kids, TableNode(["", "Signed-Rank"], Any[Any["Test Statistic", sr.statistic],
                                                            Any["Prob > |S|", sr.p_two],
                                                            Any["Prob > S", sr.p_greater], Any["Prob < S", sr.p_less]]))
        end
        push!(children, OutlineNode("Test Mean", kids))
    end
    if haskey(opts, :test_std_dev)
        s0 = Float64(opts[:test_std_dev])
        t = JDoEStats.test_std_dev(numeric; sigma0 = s0)
        push!(children, OutlineNode("Test Std Dev", ReportNode[
            TableNode(["Hypothesized Value", "Actual Estimate", "DF"], Any[Any[s0, t.estimate, t.df]]),
            TableNode(["", "ChiSquare"], Any[Any["Test Statistic", t.statistic], Any["Min PValue", t.p_two],
                                             Any["Prob < ChiSq", t.p_less], Any["Prob > ChiSq", t.p_greater]])]))
    end
    if haskey(opts, :tolerance_interval)
        to = opts[:tolerance_interval]
        prop = to isa Real ? Float64(to) : Float64(get(to, :proportion, 0.9))
        sides = to isa Real ? 2 : Int(get(to, :sides, 2))
        ti = JDoEStats.tolerance_interval(numeric; proportion = prop, level = level, sides = sides)
        push!(children, OutlineNode(sides == 2 ? "Tolerance Interval" : "One-Sided Tolerance Interval", TableNode(
            ["Proportion", "Lower TI", "Upper TI", "1-Alpha"], Any[Any[prop, ti.lower, ti.upper, level]])))
    end
    if haskey(opts, :prediction_interval)
        pr = opts[:prediction_interval]
        m = pr isa Integer ? Int(pr) : Int(get(pr, :future_n, 1))
        sides = pr isa Integer ? 2 : Int(get(pr, :sides, 2))
        pi_ = JDoEStats.prediction_interval(numeric; future_n = m, level = level, sides = sides)
        rows = Any[Any[m == 1 ? "Individual" : "Mean", m, pi_.lower, pi_.upper]]
        m >= 2 && push!(rows, Any["Std Dev", m, pi_.std_lower, pi_.std_upper])
        push!(children, OutlineNode(sides == 2 ? "Prediction Interval" : "One-Sided Prediction Interval", TableNode(
            ["", "Future N", "Lower PI", "Upper PI"], rows)))
    end
    if haskey(opts, :capability)
        cap = opts[:capability]
        pc = JDoEStats.process_capability(numeric; lsl = get(cap, :lsl, nothing), usl = get(cap, :usl, nothing),
                                          target = get(cap, :target, nothing), sigma = get(cap, :sigma, nothing),
                                          level = level)
        pct = @sprintf("%g", 100level)
        push!(children, OutlineNode("Capability Analysis", _capability_tables(pc)))
    end
    return OutlineNode(string(name), children)
end

# Nominal / ordinal column report ----------------------------------------------------
function _nominal_report(dt::DataTable, name::Symbol, values, opts::Dict{Symbol,Any})
    levels = _level_order(dt, name, values)
    nmiss = count(ismissing, values)
    counts = Int[count(v -> isequal(v, l), values) for l in levels]
    N = sum(counts)
    children = ReportNode[]
    get(opts, :histogram, true) && push!(children, PlotNode(PlotSpec(:bar_chart;
        data = Dict("levels" => string.(levels), "counts" => counts), options = Dict("column" => string(name)))))
    get(opts, :mosaic_plot, false) && push!(children, PlotNode(PlotSpec(:mosaic_plot;
        data = Dict("levels" => string.(levels), "counts" => counts), options = Dict("column" => string(name)))))
    if get(opts, :frequencies, true)
        rows = Any[]
        cum = 0.0
        for (l, c) in zip(levels, counts)
            p = N > 0 ? c / N : NaN
            cum += p
            push!(rows, Any[string(l), c, p, N > 0 ? sqrt(p * (1 - p) / N) : NaN, cum])
        end
        push!(rows, Any["Total", N, 1.0, missing, missing])
        push!(rows, Any["N Missing", nmiss, missing, missing, missing])
        push!(children, OutlineNode("Frequencies", TableNode(["Level", "Count", "Prob", "StdErr Prob", "Cum Prob"], rows;
                                                              meta = Dict("levels" => length(levels)))))
    end
    if haskey(opts, :test_probabilities) && length(levels) >= 2
        tp = opts[:test_probabilities]
        probs = tp isa AbstractDict ? Float64[Float64(get(tp, l, get(tp, string(l), NaN))) for l in levels] :
                Float64[Float64(v) for v in tp]
        any(isnan, probs) && throw(ArgumentError("Test Probabilities needs a probability for every level of $name."))
        t = JDoEStats.test_probabilities(counts; probs = probs)
        rows = Any[Any[string(levels[i]), probs[i], counts[i], t.expected[i]] for i in eachindex(levels)]
        tests = Any[Any["Likelihood Ratio", t.lr_chisq, t.df, t.p_lr], Any["Pearson", t.pearson_chisq, t.df, t.p_pearson]]
        push!(children, OutlineNode("Test Probabilities", ReportNode[
            TableNode(["Level", "Hypoth Prob", "Count", "Expected"], rows),
            TableNode(["Test", "ChiSquare", "DF", "Prob>Chisq"], tests)]))
    end
    return OutlineNode(string(name), children)
end

# Script ----------------------------------------------------------------------------
function _column_script(kind::String, name::Symbol, opts::Dict{Symbol,Any})
    parts = String["Column( :" * String(name) * " )"]
    if kind == "Continuous"
        get(opts, :quantiles, true) || push!(parts, "Quantiles( 0 )")
        get(opts, :summary_statistics, true) || push!(parts, "Summary Statistics( 0 )")
        get(opts, :customize_summary_statistics, false) && push!(parts, "Customize Summary Statistics( 1 )")
        get(opts, :histogram, true) || push!(parts, "Histogram( 0 )")
        get(opts, :outlier_box_plot, true) || push!(parts, "Outlier Box Plot( 0 )")
        get(opts, :normal_quantile_plot, false) && push!(parts, "Normal Quantile Plot( 1 )")
        get(opts, :cdf_plot, false) && push!(parts, "CDF Plot( 1 )")
        for fam in get(opts, :fit, Symbol[])
            push!(parts, "Fit Distribution( " * _fit_script_name(fam) * " )")
        end
        haskey(opts, :confidence_intervals) && push!(parts, "Confidence Interval( " * string(opts[:confidence_intervals]) * " )")
        haskey(opts, :test_mean) && push!(parts, "Test Mean( " * string(opts[:test_mean]) *
                                                 (haskey(opts, :sigma) ? ", " * string(opts[:sigma]) : "") * " )")
        haskey(opts, :test_std_dev) && push!(parts, "Test Std Dev( " * string(opts[:test_std_dev]) * " )")
        if haskey(opts, :tolerance_interval)
            to = opts[:tolerance_interval]
            push!(parts, "Tolerance Interval( " * string(to isa Real ? to : get(to, :proportion, 0.9)) * " )")
        end
        if haskey(opts, :prediction_interval)
            pr = opts[:prediction_interval]
            push!(parts, "Prediction Interval( " * string(pr isa Integer ? pr : get(pr, :future_n, 1)) * " )")
        end
        if haskey(opts, :capability)
            cap = opts[:capability]
            spec = String[]
            haskey(cap, :lsl) && push!(spec, "LSL( " * string(cap[:lsl]) * " )")
            haskey(cap, :usl) && push!(spec, "USL( " * string(cap[:usl]) * " )")
            haskey(cap, :target) && push!(spec, "Target( " * string(cap[:target]) * " )")
            push!(parts, "Capability Analysis( " * join(spec, ", ") * " )")
        end
    else
        get(opts, :frequencies, true) || push!(parts, "Frequencies( 0 )")
        get(opts, :histogram, true) || push!(parts, "Histogram( 0 )")
        get(opts, :mosaic_plot, false) && push!(parts, "Mosaic Plot( 1 )")
        haskey(opts, :test_probabilities) && push!(parts, "Test Probabilities( 1 )")
    end
    return kind * " Distribution( " * join(parts, ", ") * " )"
end

"""
    _run(::Val{:Distribution}, dt, roles; level = 0.95, options = Dict(), column_options = Dict()) -> AnalysisReport

The reference Distribution platform. Continuous Y columns get Quantiles,
Summary Statistics and the Histogram / Outlier Box Plot specs; nominal and
ordinal columns get Frequencies and a bar chart. `options` applies to every
column and `column_options[name]` to one column (both `Dict{Symbol,Any}`):
`:quantiles`, `:summary_statistics`, `:customize_summary_statistics`,
`:histogram`, `:outlier_box_plot`, `:normal_quantile_plot`, `:cdf_plot`,
`:fit` (a family or vector of families of `distribution_families()`),
`:goodness_of_fit`, `:confidence_intervals` (level), `:test_mean` (μ₀, with
`:sigma` for a known standard deviation and `:signed_rank`), `:test_std_dev`
(σ₀), `:tolerance_interval` (proportion or `Dict(:proportion, :sides)`),
`:prediction_interval` (future n or `Dict(:future_n, :sides)`), `:capability`
(`Dict(:lsl, :usl, :target, :sigma)`), `:frequencies`, `:mosaic_plot`,
`:test_probabilities` (vector or `Dict(level => probability)`). `By` columns
give one report per group; `Freq` replicates rows by integer counts.
"""
function _run(::Val{:Distribution}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}(), column_options::AbstractDict = Dict{Symbol,Any}(),
              quantiles = nothing)
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    length(roles.freq) <= 1 || throw(ArgumentError("Distribution takes at most one Freq column."))
    ys = isempty(roles.y) ? vcat(JDoEData.numeric_columns(dt), JDoEData.categorical_columns(dt)) : roles.y
    isempty(ys) && throw(ArgumentError("Distribution needs at least one Y column."))
    base = Dict{Symbol,Any}(options)
    quantiles === nothing || (base[:quantile_probs] = Float64[Float64(p) for p in quantiles])
    function colopts(c)
        o = copy(base)
        for (k, v) in get(column_options, c, get(column_options, String(c), Dict{Symbol,Any}()))
            o[Symbol(k)] = v
        end
        fit = get(o, :fit, Symbol[])
        o[:fit] = fit isa Symbol ? [fit] : Symbol[Symbol(f) for f in fit]
        return o
    end
    fname = isempty(roles.freq) ? nothing : roles.freq[1]
    level = Float64(level)
    function group_report(sub::DataTable, title::String)
        kids = ReportNode[]
        for c in ys
            opts = colopts(c)
            vals = _col_values(sub, c, fname)
            push!(kids, _is_continuous(sub, c) ? _continuous_report(sub, c, vals, opts, level) :
                                                _nominal_report(sub, c, vals, opts))
        end
        return OutlineNode(title, kids)
    end
    children = ReportNode[]
    if isempty(roles.by)
        push!(children, group_report(dt, "Distributions"))
    else
        bycols = roles.by
        keys_ = unique([Tuple(column(dt, b).data[i] for b in bycols) for i in 1:JDoEData.n_rows(dt)])
        keys_ = try sort(keys_) catch; sort(keys_; by = string) end
        for key in keys_
            rows = Int[i for i in 1:JDoEData.n_rows(dt) if all(isequal(column(dt, bycols[j]).data[i], key[j]) for j in eachindex(bycols))]
            sub = subset_table(dt; rows = rows)
            title = "Distributions " * join((String(bycols[j]) * "=" * string(key[j]) for j in eachindex(bycols)), ", ")
            push!(children, group_report(sub, title))
        end
    end
    parts = String[_column_script(_is_continuous(dt, c) ? "Continuous" : "Nominal", c, colopts(c)) for c in ys]
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    statements = [string("Distribution( ", join(parts, ", "), " );")]
    return AnalysisReport(:Distribution, Dict(:Y => ys, :By => roles.by, :Freq => roles.freq),
                          OutlineNode("Distribution", children); script = statements)
end
