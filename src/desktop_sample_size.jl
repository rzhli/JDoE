_sse_f(x::Real, d::Int = 4) = string(round(Float64(x); digits = d))
_sse_g(x::Real) = string(round(Float64(x); sigdigits = 6))

# Desktop backend for all 27 DOE > Sample Size Explorers:
#   Power (12), Confidence Intervals (8), Reliability (5), Quality (2).
# Works without an open data table; returns inline summary rows and optionally
# publishes a full AnalysisReport to the Report window.

function _sse_num(request::AbstractDict, key::String; default::Real)
    raw = get(request, key, nothing)
    raw === nothing && return Float64(default)
    if raw isa AbstractString
        s = strip(raw)
        isempty(s) && return Float64(default)
        v = tryparse(Float64, s)
        v === nothing && throw(ArgumentError("'$key' must be a finite number."))
        raw = v
    end
    raw isa Real && !(raw isa Bool) && isfinite(raw) ||
        throw(ArgumentError("'$key' must be a finite number."))
    return Float64(raw)
end

function _sse_int(request::AbstractDict, key::String; default::Integer, min::Int = 1)
    v = _sse_num(request, key; default = default)
    (isinteger(v) && Int(v) >= min) || throw(ArgumentError("'$key' must be an integer >= $min."))
    return Int(v)
end

function _sse_vec(request::AbstractDict, key::String; default::Vector{Float64})
    raw = get(request, key, nothing)
    raw === nothing && return default
    if raw isa AbstractString
        parts = split(strip(raw), r"[,\s]+"; keepempty = false)
        isempty(parts) && return default
        vals = Float64[]
        for p in parts
            v = tryparse(Float64, p)
            (v !== nothing && isfinite(v)) || throw(ArgumentError("'$key' must be comma-separated numbers."))
            push!(vals, v)
        end
        return vals
    elseif raw isa AbstractVector
        return Float64[Float64(x) for x in raw]
    end
    throw(ArgumentError("'$key' must be a list of numbers."))
end

function _op_sample_size_explorer(request::DesktopObject, ::String)
    calc = lowercase(strip(_desktop_string(request, "calculator")))
    solve_for = lowercase(strip(_desktop_string(request, "solve_for"; default = "metric")))
    solve_n = solve_for == "n"
    open_report = _desktop_boolean(request, "open_report"; default = false)

    alpha = _sse_num(request, "alpha"; default = 0.05)
    sides = _sse_int(request, "sides"; default = 2, min = 1)
    target_power = _sse_num(request, "target_power"; default = 0.80)
    level = 1.0 - alpha

    title = ""
    headline = ""
    rows = Vector{Any}[]

    # ---- Power (12) ------------------------------------------------------------------
    if calc == "power_one_mean"
        title = "Power for One Sample Mean"
        delta = _sse_num(request, "delta"; default = 1.0)
        sigma = _sse_num(request, "sigma"; default = 2.0)
        method = Symbol(lowercase(strip(_desktop_string(request, "method"; default = "t"))))
        n = solve_n ? sample_size(m -> power_one_mean(m; delta, sigma, alpha, sides, method).power; power = target_power) :
                      _sse_int(request, "n"; default = 30, min = 2)
        res = power_one_mean(n; delta, sigma, alpha, sides, method)
        headline = "n = $(n), Power = $(_sse_f(res.power))"
        rows = Any[Any["Sample Size (n)", n], Any["Power", res.power], Any["Delta", delta],
                   Any["Sigma", sigma], Any["Alpha", alpha], Any["Sides", sides], Any["Method", String(method)]]

    elseif calc == "power_one_proportion"
        title = "Power for One Sample Proportion"
        p0 = _sse_num(request, "p0"; default = 0.5)
        p1 = _sse_num(request, "p1"; default = 0.65)
        method = Symbol(lowercase(strip(_desktop_string(request, "method"; default = "exact"))))
        n = solve_n ? sample_size(m -> power_one_proportion(m; p0, p1, alpha, sides, method).power; power = target_power, lo = 1) :
                      _sse_int(request, "n"; default = 80, min = 1)
        res = power_one_proportion(n; p0, p1, alpha, sides, method)
        headline = "n = $(n), Power = $(_sse_f(res.power))"
        rows = Any[Any["Sample Size (n)", n], Any["Power", res.power], Any["Null Proportion (p0)", p0],
                   Any["Alternative Proportion (p1)", p1], Any["Alpha", alpha], Any["Sides", sides]]

    elseif calc == "power_one_variance"
        title = "Power for One Sample Variance"
        s0 = _sse_num(request, "sigma0"; default = 1.0)
        s1 = _sse_num(request, "sigma1"; default = 1.5)
        n = solve_n ? sample_size(m -> power_one_variance(m; sigma0 = s0, sigma1 = s1, alpha, sides).power; power = target_power) :
                      _sse_int(request, "n"; default = 30, min = 2)
        res = power_one_variance(n; sigma0 = s0, sigma1 = s1, alpha, sides)
        headline = "n = $(n), Power = $(_sse_f(res.power))"
        rows = Any[Any["Sample Size (n)", n], Any["Power", res.power], Any["Null Sigma", s0],
                   Any["Alternative Sigma", s1], Any["Alpha", alpha], Any["Sides", sides]]

    elseif calc == "power_equivalence_one_mean"
        title = "Power for One Sample Equivalence of Means"
        delta = _sse_num(request, "delta"; default = 0.0)
        sigma = _sse_num(request, "sigma"; default = 1.0)
        margin = _sse_num(request, "margin"; default = 0.5)
        n = solve_n ? sample_size(m -> power_equivalence_one_mean(m; delta, sigma, margin, alpha).power; power = target_power) :
                      _sse_int(request, "n"; default = 40, min = 2)
        res = power_equivalence_one_mean(n; delta, sigma, margin, alpha)
        headline = "n = $(n), Power = $(_sse_f(res.power))"
        rows = Any[Any["Sample Size (n)", n], Any["Power", res.power], Any["Assumed Difference", delta],
                   Any["Sigma", sigma], Any["Equivalence Margin (±)", margin], Any["Alpha", alpha]]

    elseif calc == "power_counts_per_unit"
        title = "Power for One Sample Counts Per Unit"
        l0 = _sse_num(request, "lambda0"; default = 2.0)
        l1 = _sse_num(request, "lambda1"; default = 3.0)
        n = solve_n ? sample_size(m -> power_counts_per_unit(m; lambda0 = l0, lambda1 = l1, alpha, sides).power; power = target_power, lo = 1) :
                      _sse_int(request, "n"; default = 20, min = 1)
        res = power_counts_per_unit(n; lambda0 = l0, lambda1 = l1, alpha, sides)
        headline = "n = $(n), Power = $(_sse_f(res.power))"
        rows = Any[Any["Sample Size (n)", n], Any["Power", res.power], Any["Null Rate (λ0)", l0],
                   Any["Alternative Rate (λ1)", l1], Any["Alpha", alpha], Any["Sides", sides]]

    elseif calc == "power_two_means"
        title = "Power for Two Independent Sample Means"
        delta = _sse_num(request, "delta"; default = 1.0)
        s1 = _sse_num(request, "sigma1"; default = 2.0)
        s2 = _sse_num(request, "sigma2"; default = s1)
        if solve_n
            n1 = sample_size(m -> power_two_means(m, m; delta, sigma1 = s1, sigma2 = s2, alpha, sides).power; power = target_power)
            n2 = n1
        else
            n1 = _sse_int(request, "n1"; default = 30, min = 2)
            n2 = _sse_int(request, "n2"; default = n1, min = 2)
        end
        res = power_two_means(n1, n2; delta, sigma1 = s1, sigma2 = s2, alpha, sides)
        headline = "n1 = $(n1), n2 = $(n2) (Total = $(n1 + n2)), Power = $(_sse_f(res.power))"
        rows = Any[Any["Group 1 Size (n1)", n1], Any["Group 2 Size (n2)", n2], Any["Total N", n1 + n2],
                   Any["Power", res.power], Any["Delta", delta], Any["Sigma 1", s1], Any["Sigma 2", s2], Any["Alpha", alpha]]

    elseif calc == "power_two_proportions"
        title = "Power for Two Independent Sample Proportions"
        p1 = _sse_num(request, "p1"; default = 0.5)
        p2 = _sse_num(request, "p2"; default = 0.65)
        if solve_n
            n1 = sample_size(m -> power_two_proportions(m, m; p1, p2, alpha, sides).power; power = target_power, lo = 1)
            n2 = n1
        else
            n1 = _sse_int(request, "n1"; default = 100, min = 1)
            n2 = _sse_int(request, "n2"; default = n1, min = 1)
        end
        res = power_two_proportions(n1, n2; p1, p2, alpha, sides)
        headline = "n1 = $(n1), n2 = $(n2) (Total = $(n1 + n2)), Power = $(_sse_f(res.power))"
        rows = Any[Any["Group 1 Size (n1)", n1], Any["Group 2 Size (n2)", n2], Any["Total N", n1 + n2],
                   Any["Power", res.power], Any["Proportion 1", p1], Any["Proportion 2", p2], Any["Alpha", alpha]]

    elseif calc == "power_two_variances"
        title = "Power for Two Independent Sample Variances"
        ratio = _sse_num(request, "ratio"; default = 2.0)
        if solve_n
            n1 = sample_size(m -> power_two_variances(m, m; ratio, alpha, sides).power; power = target_power)
            n2 = n1
        else
            n1 = _sse_int(request, "n1"; default = 30, min = 2)
            n2 = _sse_int(request, "n2"; default = n1, min = 2)
        end
        res = power_two_variances(n1, n2; ratio, alpha, sides)
        headline = "n1 = $(n1), n2 = $(n2) (Total = $(n1 + n2)), Power = $(_sse_f(res.power))"
        rows = Any[Any["Group 1 Size (n1)", n1], Any["Group 2 Size (n2)", n2], Any["Total N", n1 + n2],
                   Any["Power", res.power], Any["Variance Ratio", ratio], Any["Alpha", alpha]]

    elseif calc == "power_equivalence_two_means"
        title = "Power for Two Independent Sample Equivalence"
        delta = _sse_num(request, "delta"; default = 0.0)
        s1 = _sse_num(request, "sigma1"; default = 1.0)
        s2 = _sse_num(request, "sigma2"; default = s1)
        margin = _sse_num(request, "margin"; default = 0.5)
        if solve_n
            n1 = sample_size(m -> power_equivalence_two_means(m, m; delta, sigma1 = s1, sigma2 = s2, margin, alpha).power; power = target_power)
            n2 = n1
        else
            n1 = _sse_int(request, "n1"; default = 40, min = 2)
            n2 = _sse_int(request, "n2"; default = n1, min = 2)
        end
        res = power_equivalence_two_means(n1, n2; delta, sigma1 = s1, sigma2 = s2, margin, alpha)
        headline = "n1 = $(n1), n2 = $(n2) (Total = $(n1 + n2)), Power = $(_sse_f(res.power))"
        rows = Any[Any["Group 1 Size (n1)", n1], Any["Group 2 Size (n2)", n2], Any["Total N", n1 + n2],
                   Any["Power", res.power], Any["Margin (±)", margin], Any["Sigma 1", s1], Any["Alpha", alpha]]

    elseif calc == "power_two_counts_per_unit"
        title = "Power for Two Independent Sample Counts Per Unit"
        l1 = _sse_num(request, "lambda1"; default = 2.0)
        l2 = _sse_num(request, "lambda2"; default = 3.0)
        if solve_n
            n1 = sample_size(m -> power_two_counts_per_unit(m, m; lambda1 = l1, lambda2 = l2, alpha, sides).power; power = target_power, lo = 1)
            n2 = n1
        else
            n1 = _sse_int(request, "n1"; default = 25, min = 1)
            n2 = _sse_int(request, "n2"; default = n1, min = 1)
        end
        res = power_two_counts_per_unit(n1, n2; lambda1 = l1, lambda2 = l2, alpha, sides)
        headline = "n1 = $(n1), n2 = $(n2) (Total = $(n1 + n2)), Power = $(_sse_f(res.power))"
        rows = Any[Any["Group 1 Size (n1)", n1], Any["Group 2 Size (n2)", n2], Any["Power", res.power],
                   Any["Rate 1 (λ1)", l1], Any["Rate 2 (λ2)", l2], Any["Alpha", alpha]]

    elseif calc == "power_paired_means"
        title = "Power for Two Correlated Sample Means"
        delta = _sse_num(request, "delta"; default = 1.0)
        s1 = _sse_num(request, "sigma1"; default = 2.0)
        s2 = _sse_num(request, "sigma2"; default = s1)
        rho = _sse_num(request, "rho"; default = 0.5)
        n = solve_n ? sample_size(m -> power_paired_means(m; delta, sigma1 = s1, sigma2 = s2, rho, alpha, sides).power; power = target_power) :
                      _sse_int(request, "n"; default = 25, min = 2)
        res = power_paired_means(n; delta, sigma1 = s1, sigma2 = s2, rho, alpha, sides)
        headline = "Pairs n = $(n), Power = $(_sse_f(res.power))"
        rows = Any[Any["Pairs (n)", n], Any["Power", res.power], Any["Delta", delta],
                   Any["Sigma 1", s1], Any["Sigma 2", s2], Any["Correlation (ρ)", rho], Any["Alpha", alpha]]

    elseif calc == "power_anova"
        title = "Power for ANOVA"
        means = _sse_vec(request, "means"; default = [10.0, 11.0, 12.5])
        sigma = _sse_num(request, "sigma"; default = 2.0)
        n = solve_n ? sample_size(m -> power_anova(m; means, sigma, alpha).power; power = target_power) :
                      _sse_int(request, "n"; default = 15, min = 2)
        res = power_anova(n; means, sigma, alpha)
        headline = "Per-group n = $(n) (Total = $(n * length(means))), Power = $(_sse_f(res.power))"
        rows = Any[Any["Per-Group Size (n)", n], Any["Groups (k)", length(means)],
                   Any["Total N", n * length(means)], Any["Power", res.power], Any["Sigma", sigma], Any["Alpha", alpha]]

    # ---- Confidence Intervals (8) ----------------------------------------------------
    elseif calc == "ci_one_mean"
        title = "Confidence Interval for One Sample Mean"
        sigma = _sse_num(request, "sigma"; default = 1.0)
        margin = _sse_num(request, "margin"; default = 0.25)
        n = solve_n ? sample_size_for_margin_one_mean(margin; sigma, level) :
                      _sse_int(request, "n"; default = 30, min = 2)
        res = margin_of_error_one_mean(n; sigma, level, method = :z)
        headline = "n = $(n), Margin of Error = $(_sse_f(res.value))"
        rows = Any[Any["Sample Size (n)", n], Any["Margin of Error", res.value], Any["CI Width", 2 * res.value],
                   Any["Sigma", sigma], Any["Confidence Level", level]]

    elseif calc == "ci_one_proportion"
        title = "Confidence Interval for One Sample Proportion"
        p = _sse_num(request, "p"; default = 0.5)
        margin = _sse_num(request, "margin"; default = 0.05)
        n = solve_n ? sample_size_for_margin_one_proportion(margin; p, level) :
                      _sse_int(request, "n"; default = 100, min = 1)
        res = margin_of_error_one_proportion(n; p, level)
        headline = "n = $(n), Margin of Error = $(_sse_f(res.value))"
        rows = Any[Any["Sample Size (n)", n], Any["Margin of Error", res.value], Any["Proportion (p)", p],
                   Any["Confidence Level", level]]

    elseif calc == "ci_one_variance"
        title = "Confidence Interval for One Sample Variance"
        sigma = _sse_num(request, "sigma"; default = 1.0)
        margin = _sse_num(request, "margin"; default = 0.5)
        n = solve_n ? sample_size(m -> (ci_width_one_variance(m; sigma, level).value <= margin ? 1.0 : 0.0); power = 0.5, lo = 2) :
                      _sse_int(request, "n"; default = 30, min = 2)
        res = ci_width_one_variance(n; sigma, level)
        headline = "n = $(n), CI Width (σ) = $(_sse_f(res.value))"
        rows = Any[Any["Sample Size (n)", n], Any["CI Width (Std Dev)", res.value], Any["Sigma", sigma],
                   Any["Confidence Level", level]]

    elseif calc == "ci_one_counts"
        title = "Confidence Interval for One Sample Counts per Unit"
        lam = _sse_num(request, "lambda"; default = 2.0)
        margin = _sse_num(request, "margin"; default = 1.0)
        n = solve_n ? sample_size(m -> (ci_width_counts_per_unit(m; lambda = lam, level).value <= margin ? 1.0 : 0.0); power = 0.5, lo = 1) :
                      _sse_int(request, "n"; default = 20, min = 1)
        res = ci_width_counts_per_unit(n; lambda = lam, level)
        headline = "n = $(n), CI Width = $(_sse_f(res.value))"
        rows = Any[Any["Sample Size (n)", n], Any["CI Width", res.value], Any["Rate (λ)", lam],
                   Any["Confidence Level", level]]

    elseif calc == "ci_two_means"
        title = "Confidence Interval for Two Independent Sample Means"
        s1 = _sse_num(request, "sigma1"; default = 1.0)
        s2 = _sse_num(request, "sigma2"; default = s1)
        margin = _sse_num(request, "margin"; default = 0.5)
        if solve_n
            n1 = sample_size(m -> (margin_of_error_two_means(m, m; sigma1 = s1, sigma2 = s2, level).value <= margin ? 1.0 : 0.0); power = 0.5, lo = 2)
            n2 = n1
        else
            n1 = _sse_int(request, "n1"; default = 30, min = 2)
            n2 = _sse_int(request, "n2"; default = n1, min = 2)
        end
        res = margin_of_error_two_means(n1, n2; sigma1 = s1, sigma2 = s2, level)
        headline = "n1 = $(n1), n2 = $(n2), Margin of Error = $(_sse_f(res.value))"
        rows = Any[Any["Group 1 Size (n1)", n1], Any["Group 2 Size (n2)", n2], Any["Margin of Error", res.value],
                   Any["Sigma 1", s1], Any["Sigma 2", s2], Any["Confidence Level", level]]

    elseif calc == "ci_two_proportions"
        title = "Confidence Interval for Two Independent Sample Proportions"
        p1 = _sse_num(request, "p1"; default = 0.5)
        p2 = _sse_num(request, "p2"; default = 0.5)
        margin = _sse_num(request, "margin"; default = 0.1)
        if solve_n
            n1 = sample_size(m -> (margin_of_error_two_proportions(m, m; p1, p2, level).value <= margin ? 1.0 : 0.0); power = 0.5, lo = 1)
            n2 = n1
        else
            n1 = _sse_int(request, "n1"; default = 100, min = 1)
            n2 = _sse_int(request, "n2"; default = n1, min = 1)
        end
        res = margin_of_error_two_proportions(n1, n2; p1, p2, level)
        headline = "n1 = $(n1), n2 = $(n2), Margin of Error = $(_sse_f(res.value))"
        rows = Any[Any["Group 1 Size (n1)", n1], Any["Group 2 Size (n2)", n2], Any["Margin of Error", res.value],
                   Any["Proportion 1", p1], Any["Proportion 2", p2], Any["Confidence Level", level]]

    elseif calc == "ci_two_variances"
        title = "Confidence Interval for Two Independent Sample Variances"
        ratio = _sse_num(request, "ratio"; default = 1.0)
        margin = _sse_num(request, "margin"; default = 1.0)
        if solve_n
            n1 = sample_size(m -> (ci_width_two_variances(m, m; ratio, level).value <= margin ? 1.0 : 0.0); power = 0.5, lo = 2)
            n2 = n1
        else
            n1 = _sse_int(request, "n1"; default = 30, min = 2)
            n2 = _sse_int(request, "n2"; default = n1, min = 2)
        end
        res = ci_width_two_variances(n1, n2; ratio, level)
        headline = "n1 = $(n1), n2 = $(n2), CI Width = $(_sse_f(res.value))"
        rows = Any[Any["Group 1 Size (n1)", n1], Any["Group 2 Size (n2)", n2], Any["CI Width (Ratio)", res.value],
                   Any["Variance Ratio", ratio], Any["Confidence Level", level]]

    elseif calc == "ci_two_counts"
        title = "Confidence Interval for Two Independent Sample Counts per Unit"
        l1 = _sse_num(request, "lambda1"; default = 2.0)
        l2 = _sse_num(request, "lambda2"; default = 2.0)
        margin = _sse_num(request, "margin"; default = 0.5)
        if solve_n
            n1 = sample_size(m -> (margin_of_error_two_counts_per_unit(m, m; lambda1 = l1, lambda2 = l2, level).value <= margin ? 1.0 : 0.0); power = 0.5, lo = 1)
            n2 = n1
        else
            n1 = _sse_int(request, "n1"; default = 30, min = 1)
            n2 = _sse_int(request, "n2"; default = n1, min = 1)
        end
        res = margin_of_error_two_counts_per_unit(n1, n2; lambda1 = l1, lambda2 = l2, level)
        headline = "n1 = $(n1), n2 = $(n2), Margin of Error = $(_sse_f(res.value))"
        rows = Any[Any["Group 1 Size (n1)", n1], Any["Group 2 Size (n2)", n2], Any["Margin of Error", res.value],
                   Any["Rate 1", l1], Any["Rate 2", l2], Any["Confidence Level", level]]

    # ---- Reliability (5) -------------------------------------------------------------
    elseif calc == "rel_param_demo" || calc == "rel_nonparam_demo"
        is_param = calc == "rel_param_demo"
        title = is_param ? "Parametric Reliability Demonstration" : "Nonparametric Reliability Demonstration"
        failures = _sse_int(request, "failures"; default = 0, min = 0)
        rel = _sse_num(request, "reliability"; default = 0.90)
        demo_time = _sse_num(request, "demo_time"; default = 1000.0)
        shape = is_param ? _sse_num(request, "shape"; default = 2.0) : nothing
        n = if solve_n
            if is_param
                reliability_demonstration_sample_size(; reliability = rel, failures, alpha,
                                                      test_time = demo_time, demo_time = demo_time,
                                                      distribution = :weibull, shape = shape)
            else
                reliability_demonstration_sample_size(; reliability = rel, failures, alpha)
            end
        else
            _sse_int(request, "n"; default = 22, min = max(2, failures + 1))
        end
        res = if is_param
            reliability_demonstration(n; failures, alpha, reliability = rel, demo_time,
                                      distribution = :weibull, shape = shape)
        else
            reliability_demonstration(n; failures, alpha)
        end
        headline = is_param ?
            "n = $(n), Required Test Time = $(_sse_f(res.test_time, 2)), R = $(_sse_f(res.reliability))" :
            "n = $(n), Demonstrated Reliability = $(_sse_f(res.reliability))"
        rows = Any[Any["Sample Size (n)", n], Any["Max Failures", failures],
                   Any["Demonstrated Reliability", res.reliability], Any["Confidence Level", 1 - alpha]]
        if is_param
            push!(rows, Any["Demo Time", demo_time])
            push!(rows, Any["Weibull Shape (β)", shape])
            push!(rows, Any["Required Test Time", res.test_time])
        end

    elseif calc == "rel_life_test"
        title = "Reliability Life Testing"
        censor_time = _sse_num(request, "censor_time"; default = 1000.0)
        prob = _sse_num(request, "probability"; default = 0.10)
        loc = _sse_num(request, "location"; default = 7.5)
        sc = _sse_num(request, "scale"; default = 0.5)
        target_prec = _sse_num(request, "target_precision"; default = 2.0)
        n = solve_n ? reliability_test_plan_sample_size(target_prec; distribution = :weibull,
                                                        location = loc, scale = sc,
                                                        censor_time = censor_time, probability = prob, level = level) :
                      _sse_int(request, "n"; default = 50, min = 2)
        res = reliability_test_plan(n; distribution = :weibull, location = loc, scale = sc,
                                    censor_time = censor_time, probability = prob, level = level)
        headline = "n = $(n), Precision Ratio = $(_sse_f(res.precision))"
        rows = Any[Any["Sample Size (n)", n], Any["Precision (Ratio)", res.precision],
                   Any["Censor Time", censor_time], Any["Quantile Probability", prob], Any["Confidence Level", level]]

    elseif calc == "rel_param_ti"
        title = "Parametric Tolerance Intervals"
        prop = _sse_num(request, "proportion"; default = 0.90)
        n = _sse_int(request, "n"; default = 30, min = 2)
        # Normal two-sided/one-sided k-factor via tolerance_interval on unit standard sample.
        unit = collect(range(-1.0, 1.0; length = n))
        um = sum(unit) / n
        us = sqrt(sum((x - um)^2 for x in unit) / (n - 1))
        unit .= (unit .- um) ./ us
        ti = tolerance_interval(unit; proportion = prop, level = level, sides = sides)
        k_factor = (ti.upper - ti.lower) / (sides == 2 ? 2.0 : 1.0)
        headline = "n = $(n), Tolerance k-factor = $(_sse_f(k_factor))"
        rows = Any[Any["Sample Size (n)", n], Any["Coverage Proportion", prop],
                   Any["Confidence Level", level], Any["Sides", sides], Any["Normal k-Factor", k_factor]]

    elseif calc == "rel_nonparam_ti"
        title = "Nonparametric Tolerance Intervals"
        prop = _sse_num(request, "proportion"; default = 0.90)
        n = solve_n ? nonparametric_tolerance_sample_size(prop; level, sides) :
                      _sse_int(request, "n"; default = 46, min = sides)
        cov = sides == 1 ? 1.0 - prop^n : 1.0 - prop^n - n * (1.0 - prop) * prop^(n - 1)
        headline = "n = $(n), Achieved Confidence = $(_sse_f(cov))"
        rows = Any[Any["Sample Size (n)", n], Any["Coverage Proportion", prop],
                   Any["Target Confidence", level], Any["Achieved Confidence", cov], Any["Sides", sides]]

    # ---- Quality (2) -----------------------------------------------------------------
    elseif calc == "qual_accept_single"
        title = "Acceptance Single Sampling Plan"
        aql = _sse_num(request, "aql"; default = 0.01)
        rql = _sse_num(request, "rql"; default = 0.05)
        beta = _sse_num(request, "beta"; default = 0.10)
        plan = acceptance_single_sampling_plan(; aql, rql, alpha, beta)
        headline = "Sample Size n = $(plan.n), Accept Number c = $(plan.c)"
        rows = Any[Any["Sample Size (n)", plan.n], Any["Acceptance Number (c)", plan.c],
                   Any["AQL", aql], Any["Producer's Risk (α actual)", plan.producer_risk],
                   Any["RQL (LTPD)", rql], Any["Consumer's Risk (β actual)", plan.consumer_risk]]

    elseif calc == "qual_sigma_level"
        title = "Sigma Quality Level"
        n = _sse_int(request, "n"; default = 1000, min = 1)
        defects = _sse_int(request, "defects"; default = 3, min = 0)
        sql = sigma_quality_level(n, defects)
        dpmo = 1_000_000.0 * defects / n
        headline = "Sigma Quality Level = $(_sse_f(sql)) (DPMO = $(_sse_f(dpmo, 1)))"
        rows = Any[Any["Opportunities / Units (n)", n], Any["Defects", defects],
                   Any["Defect Rate", defects / n], Any["DPMO", dpmo], Any["Sigma Quality Level", sql]]

    else
        throw(ArgumentError("Unknown Sample Size Explorer '$calc'."))
    end

    summary = [Dict{String,Any}("label" => string(r[1]),
                                "value" => r[2] isa AbstractFloat ? _sse_g(r[2]) : string(r[2]))
               for r in rows]
    if open_report
        report = AnalysisReport(:SampleSizeExplorer,
            Dict(:calculator => calc, :solve_for => solve_for),
            OutlineNode(title, ReportNode[
                TextNode(headline),
                TableNode(["Parameter", "Value"], rows),
            ]);
            script = ["// Sample Size Explorer: $(title) — $(headline)"])
        _record_report!(SESSION[], report)
    end
    return Dict{String,Any}(
        "title" => title,
        "headline" => headline,
        "summary" => summary,
        "report_opened" => open_report,
    )
end
