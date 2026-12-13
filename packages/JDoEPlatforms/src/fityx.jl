# ---------------------------------------------------------------------------
# Fit Y by X — Oneway, Bivariate, Contingency, Logistic by modeling types
#
# Observed (string table, sample-table scripts): the launcher picks the
# analysis from the modeling types of Y and X ("Oneway - Distribution by
# Group", "Bivariate", "Contingency - Crosstabs of Frequencies", "Logistic -
# Probabilities fit to a regressor"); scripts `Oneway( Y( :y ), X( :x ),
# Anova( 1 ), Student's t( 1 ), Hsu MCB( 1 ), Box Plots( 1 ) )`, `Bivariate(
# Y( :y ), X( :x ), Fit Line, Fit Polynomial( 2 ), Fit Mean, Fit Spline( λ ),
# Density Ellipse( 0.95 ), Nonpar Density, Paired T Test )`, `Contingency(
# Y( :y ), X( :x ), Freq( :f ), Contingency Table( Count( 1 ), Total %( 1 ),
# Col %( 1 ), Row %( 1 ), Expected( 0 ), Deviation( 0 ), Cell Chi Square( 0 )
# ), Tests( 1 ), Agreement Statistic( 1 ) )`, `Logistic( Y( :y ), X( :x ),
# Freq( :f ), Inverse Prediction( Response( 0.5 ) ) )`. Report titles:
# "Oneway Analysis of Y By X", Oneway Anova (Summary of Fit, t Test,
# Analysis of Variance, Means for Oneway Anova), Means and Std Deviations,
# Means Comparisons (Comparisons for each pair using Student's t / for all
# pairs using Tukey-Kramer HSD / with the best using Hsu's MCB / with a
# control using Dunnett's Method; Confidence Quantile, LSD Threshold Matrix,
# Connecting Letters Report, Ordered Differences Report), Tests that the
# Variances are Equal, Wilcoxon / Kruskal-Wallis Tests (Rank Sums), Median
# Test, van der Waerden; "Bivariate Fit of Y By X", Fit Mean (Mean, Std Dev
# [RMSE], Std Error, SSE), Linear Fit, Polynomial Fit Degree=k, Summary of
# Fit (RSquare, RSquare Adj, Root Mean Square Error, Mean of Response,
# Observations (or Sum Wgts)), Lack Of Fit, Analysis of Variance, Parameter
# Estimates, Density Ellipse (Correlation, Signif. Prob); "Contingency
# Analysis of Y By X", Mosaic Plot, Contingency Table, Tests (N, DF,
# -LogLike, RSquare (U); Likelihood Ratio, Pearson), Fisher's Exact Test,
# Agreement Statistic (Kappa), Relative Risk, Odds Ratio; "Logistic Fit of
# Y By X", Whole Model Test, Lack Of Fit, Parameter Estimates, Inverse
# Prediction. Fit Spline, Nonpar Density, Fit Special / Orthogonal / Robust,
# Correspondence Analysis, Cochran-Mantel-Haenszel, Analysis of Means and
# the Equivalence Test / Power blocks are not implemented yet.
# ---------------------------------------------------------------------------

_fmt_eq(v::Real) = @sprintf("%.6g", v)

function _xy_values(dt::DataTable, y::Symbol, x::Symbol, freq::Union{Nothing,Symbol})
    yv = _col_values(dt, y, freq)
    xv = _col_values(dt, x, freq)
    return yv, xv
end

# Oneway ------------------------------------------------------------------------------
const _COMPARE_TITLES = Dict{Symbol,String}(
    :student => "Comparisons for each pair using Student's t",
    :tukey => "Comparisons for all pairs using Tukey-Kramer HSD",
    :hsu => "Comparisons with the best using Hsu's MCB",
    :dunnett => "Comparisons with a control using Dunnett's Method",
    :newman_keuls => "Comparisons for all pairs using Newman-Keuls",
    :games_howell => "Comparisons for all pairs using Games-Howell")
const _COMPARE_SCRIPT = Dict{Symbol,String}(
    :student => "Each Pair, Student's t( 1 )", :tukey => "All Pairs, Tukey HSD( 1 )",
    :hsu => "With Best, Hsu MCB( 1 )", :dunnett => "With Control, Dunnett's( 1 )",
    :newman_keuls => "Newman-Keuls( 1 )", :games_howell => "Games-Howell( 1 )")

function _oneway_groups(yv, xv)
    pairs = [(string(xv[i]), Float64(yv[i])) for i in eachindex(yv)
             if !(xv[i] === missing) && yv[i] isa Real && isfinite(yv[i])]
    levels = unique(first.(pairs))
    levels = try sort(levels) catch; sort(levels; by = string) end
    groups = [Float64[v for (l, v) in pairs if l == lev] for lev in levels]
    return levels, groups
end

function _oneway_report(dt::DataTable, y::Symbol, x::Symbol, freq, opts::Dict{Symbol,Any}, level::Float64)
    yv, xv = _xy_values(dt, y, x, freq)
    levels, groups = _oneway_groups(yv, xv)
    length(levels) >= 2 || throw(ArgumentError("Oneway needs at least two levels of $x."))
    kids = ReportNode[PlotNode(PlotSpec(:oneway_plot; data = Dict("levels" => levels, "groups" => groups),
                                        options = Dict("y" => string(y), "x" => string(x),
                                                       "box_plots" => get(opts, :box_plots, false))))]
    pct = @sprintf("%g", 100level)
    if get(opts, :anova, true)
        a = JDoEStats.oneway_anova(groups; levels = levels, level = level)
        fitk = ReportNode[OutlineNode("Summary of Fit", TableNode(["Statistic", "Value"],
            Any[Any["Rsquare", a.rsquare], Any["Adj Rsquare", a.adj_rsquare], Any["Root Mean Square Error", a.rmse],
                Any["Mean of Response", a.mean_response], Any["Observations (or Sum Wgts)", a.n_total]]))]
        push!(fitk, OutlineNode("Analysis of Variance", TableNode(
            ["Source", "DF", "Sum of Squares", "Mean Square", "F Ratio", "Prob > F"],
            Any[Any[string(x), a.df_model, a.ss_model, a.ms_model, a.f, a.p],
                Any["Error", a.df_error, a.ss_error, a.ms_error, missing, missing],
                Any["C. Total", a.df_total, a.ss_total, missing, missing, missing]])))
        push!(fitk, OutlineNode("Means for Oneway Anova", TableNode(
            ["Level", "Number", "Mean", "Std Error", "Lower $(pct)%", "Upper $(pct)%"],
            Any[Any[a.levels[i], a.n[i], a.means[i], a.std_error[i], a.lower[i], a.upper[i]] for i in eachindex(a.levels)];
            meta = Dict("note" => "Std Error uses a pooled estimate of error variance"))))
        push!(kids, OutlineNode("Oneway Anova", fitk))
    end
    if get(opts, :means_std_dev, false)
        rows = Any[]
        for (lev, g) in zip(levels, groups)
            n = length(g); m = mean(g); s = n > 1 ? std(g) : NaN
            se = s / sqrt(n)
            t = n > 1 ? Distributions.quantile(Distributions.TDist(n - 1), 1 - (1 - level) / 2) : NaN
            push!(rows, Any[lev, n, m, s, se, m - t * se, m + t * se])
        end
        push!(kids, OutlineNode("Means and Std Deviations", TableNode(
            ["Level", "Number", "Mean", "Std Dev", "Std Err Mean", "Lower $(pct)%", "Upper $(pct)%"], rows)))
    end
    methods = get(opts, :compare_means, Symbol[])
    methods = methods isa Symbol ? [methods] : Symbol[Symbol(m) for m in methods]
    if !isempty(methods)
        comps = ReportNode[]
        for m in methods
            haskey(_COMPARE_TITLES, m) || throw(ArgumentError("Unknown Compare Means method :$m."))
            kw = m === :dunnett ? (control = get(opts, :control, levels[1]),) : NamedTuple()
            mc = JDoEStats.compare_means(groups; method = m, alpha = 1 - level, levels = levels, kw...)
            push!(comps, OutlineNode(_COMPARE_TITLES[m], _comparison_nodes(mc)))
        end
        push!(kids, OutlineNode("Means Comparisons", comps))
    end
    if get(opts, :t_test, false)
        length(levels) == 2 || throw(ArgumentError("The t Test needs exactly two levels of $x."))
        pooled = get(opts, :pooled_t, false)
        t = JDoEStats.two_sample_means(groups[1], groups[2]; pooled = pooled)
        head = pooled ? "Assuming equal variances" : "Assuming unequal variances"
        push!(kids, OutlineNode("t Test", TableNode([head, ""],
            Any[Any["Difference", t.difference], Any["Std Err Dif", t.se], Any["Upper CL Dif", t.ci_high],
                Any["Lower CL Dif", t.ci_low], Any["Confidence", t.level], Any["t Ratio", t.statistic], Any["DF", t.df],
                Any["Prob > |t|", t.p_two], Any["Prob > t", t.p_greater], Any["Prob < t", t.p_less]])))
    end
    if get(opts, :unequal_variances, false)
        uv = JDoEStats.unequal_variances(groups)
        t1 = TableNode(["Level", "Count", "Std Dev", "MeanAbsDif to Mean", "MeanAbsDif to Median"],
                       Any[Any[levels[i], uv.n[i], uv.std[i], uv.mean_abs_dif_mean[i], uv.mean_abs_dif_median[i]]
                           for i in eachindex(levels)])
        t2 = TableNode(["Test", "F Ratio", "DFNum", "DFDen", "p-Value"],
                       Any[Any[r.name, r.statistic, r.df_num, r.df_den, r.pvalue] for r in uv.tests])
        welch = OutlineNode("Welch Anova testing Means Equal, allowing Std Devs Not Equal",
                            TableNode(["t Test", "DFNum", "DFDen", "Prob > F"],
                                      Any[Any["Welch's Test", uv.welch_f, uv.welch_df_num, uv.welch_p]]))
        push!(kids, OutlineNode("Tests that the Variances are Equal", ReportNode[t1, t2, welch]))
    end
    np = get(opts, :nonparametric, nothing)
    if np !== nothing
        scores = np === true ? :wilcoxon : Symbol(np)
        scores in (:wilcoxon, :median, :van_der_waerden) || throw(ArgumentError("Unknown nonparametric test :$scores."))
        rt = JDoEStats.rank_scores_test(groups; scores = scores)
        title = scores === :wilcoxon ? "Wilcoxon / Kruskal-Wallis Tests (Rank Sums)" :
                scores === :median ? "Median Test" : "van der Waerden Test"
        tk = ReportNode[TableNode(["Level", "Count", "Score Sum", "Expected Score", "Score Mean", "(Mean-Mean0)/Std0"],
                       Any[Any[levels[i], rt.n[i], rt.score_sum[i], rt.expected_score[i], rt.score_mean[i], rt.standardized[i]]
                           for i in eachindex(levels)])]
        length(levels) == 2 && push!(tk, TableNode(["2-Sample Test, Normal Approximation", "S", "Z", "Prob>|Z|"],
                                                   Any[Any["", rt.s, rt.z, rt.p_z]]))
        push!(tk, TableNode(["1-Way Test, ChiSquare Approximation", "ChiSquare", "DF", "Prob>ChiSq"],
                            Any[Any["", rt.chisq, rt.df, rt.p_chisq]]))
        push!(kids, OutlineNode(title, tk))
    end
    if haskey(opts, :equivalence)
        length(levels) == 2 || throw(ArgumentError("The Equivalence Test needs exactly two levels of $x."))
        delta = Float64(opts[:equivalence])
        eq = JDoEStats.equivalence_test(groups[1], groups[2]; delta = delta, alpha = 1 - level)
        push!(kids, OutlineNode("Equivalence Test", TableNode(
            ["", "Difference", "Std Err Dif", "Lower CL", "Upper CL", "Prob > t"],
            Any[Any[eq.equivalent ? "Equivalent" : "Not equivalent", eq.difference, eq.se, eq.ci_low, eq.ci_high, eq.p_lower]])))
    end
    return OutlineNode("Oneway Analysis of $y By $x", kids), levels
end

function _oneway_script(y, x, opts, methods)
    parts = String["Y( :" * String(y) * " )", "X( :" * String(x) * " )"]
    get(opts, :anova, true) && push!(parts, "Means/Anova( 1 )")
    get(opts, :means_std_dev, false) && push!(parts, "Means and Std Dev( 1 )")
    for m in methods
        push!(parts, _COMPARE_SCRIPT[m])
    end
    get(opts, :t_test, false) && push!(parts, get(opts, :pooled_t, false) ? "Pooled t( 1 )" : "t Test( 1 )")
    get(opts, :unequal_variances, false) && push!(parts, "Unequal Variances( 1 )")
    np = get(opts, :nonparametric, nothing)
    np !== nothing && push!(parts, np === :median ? "Median Test( 1 )" :
                                     np === :van_der_waerden ? "van der Waerden Test( 1 )" : "Wilcoxon Test( 1 )")
    haskey(opts, :equivalence) && push!(parts, "Equivalence Test( " * string(opts[:equivalence]) * " )")
    get(opts, :box_plots, false) && push!(parts, "Box Plots( 1 )")
    return parts
end

# Bivariate ------------------------------------------------------------------------------
function _fit_report(title::String, res, equation::String, level::Float64)
    return OutlineNode(title, vcat(ReportNode[TextNode(equation)], _sls_core_nodes(res, level)))
end

function _bivariate_report(dt::DataTable, y::Symbol, x::Symbol, freq, opts::Dict{Symbol,Any}, level::Float64)
    yv, xv = _xy_values(dt, y, x, freq)
    pairs = [(Float64(xv[i]), Float64(yv[i])) for i in eachindex(yv)
             if xv[i] isa Real && yv[i] isa Real && isfinite(xv[i]) && isfinite(yv[i])]
    length(pairs) >= 2 || throw(ArgumentError("Bivariate needs at least two complete rows."))
    xs = first.(pairs); ys = last.(pairs)
    kids = ReportNode[PlotNode(PlotSpec(:scatter; data = Dict("x" => xs, "y" => ys),
                                        options = Dict("y" => string(y), "x" => string(x))))]
    work = freq === nothing ? dt : DataTable("expanded"; columns = [Column(String(x), xs), Column(String(y), ys)])
    freq === nothing || (set_modeling_type!(work, x, :Continuous); set_modeling_type!(work, y, :Continuous))
    if get(opts, :fit_mean, false)
        n = length(ys); m = mean(ys); s = std(ys)
        push!(kids, OutlineNode("Fit Mean", TableNode(["Statistic", "Value"],
            Any[Any["Mean", m], Any["Std Dev [RMSE]", s], Any["Std Error", s / sqrt(n)], Any["SSE", sum((ys .- m) .^ 2)]])))
    end
    if get(opts, :fit_line, false)
        res = JDoEStats.fit_model(work, y, [String(x)]; level = level)
        eq = string(y, " = ", _fmt_eq(res.estimate[1]), (res.estimate[2] < 0 ? " - " : " + "), _fmt_eq(abs(res.estimate[2])), " * ", x)
        push!(kids, _fit_report("Linear Fit", res, eq, level))
    end
    degs = get(opts, :fit_polynomial, Int[])
    degs = degs isa Integer ? [Int(degs)] : Int[Int(d) for d in degs]
    for d in degs
        d >= 2 || throw(ArgumentError("Fit Polynomial needs a degree of at least 2 (use Fit Line for degree 1)."))
        effects = String[join(fill(String(x), k), "*") for k in 1:d]
        res = JDoEStats.fit_model(work, y, effects; level = level, center_polynomials = get(opts, :centered_polynomial, true))
        push!(kids, _fit_report("Polynomial Fit Degree=$d", res, "$y = " * join(("$(_fmt_eq(res.estimate[i])) * $(res.terms[i])" for i in 2:length(res.terms)), " + ") * " + $(_fmt_eq(res.estimate[1]))", level))
    end
    if haskey(opts, :density_ellipse)
        p = Float64(opts[:density_ellipse])
        n = length(xs)
        r = n > 2 ? Statistics.cor(xs, ys) : NaN
        tstat = abs(r) < 1 ? r * sqrt((n - 2) / (1 - r^2)) : Inf
        pv = n > 2 ? 2 * Distributions.ccdf(Distributions.TDist(n - 2), abs(tstat)) : NaN
        push!(kids, OutlineNode("Bivariate Normal Ellipse P=$p", TableNode(
            ["Variable", "Mean", "Std Dev", "Correlation", "Signif. Prob", "Number"],
            Any[Any[string(x), mean(xs), std(xs), r, pv, n], Any[string(y), mean(ys), std(ys), r, pv, n]])))
        push!(kids, PlotNode(PlotSpec(:density_ellipse; data = Dict("x" => xs, "y" => ys), options = Dict("probability" => p))))
    end
    if get(opts, :paired_t, false)
        mp = JDoEStats.matched_pairs(xs, ys; level = level)
        pct = @sprintf("%g", 100level)
        push!(kids, OutlineNode("Paired t test", TableNode(["Statistic", "Value"],
            Any[Any["$y - $x", mp.mean_difference], Any["Mean Difference", mp.mean_difference], Any["Std Error", mp.se],
                Any["Upper $(pct)%", mp.ci_high], Any["Lower $(pct)%", mp.ci_low], Any["N", mp.n], Any["Correlation", mp.correlation],
                Any["t Ratio", mp.statistic], Any["DF", mp.df], Any["Prob > |t|", mp.p_two], Any["Prob > t", mp.p_greater],
                Any["Prob < t", mp.p_less]])))
    end
    for unsupported in (:fit_spline, :nonpar_density, :fit_special, :fit_orthogonal, :fit_robust)
        get(opts, unsupported, false) && throw(ArgumentError("Bivariate option $unsupported is not implemented yet."))
    end
    return OutlineNode("Bivariate Fit of $y By $x", kids)
end

function _bivariate_script(y, x, opts)
    parts = String["Y( :" * String(y) * " )", "X( :" * String(x) * " )"]
    get(opts, :fit_mean, false) && push!(parts, "Fit Mean")
    get(opts, :fit_line, false) && push!(parts, "Fit Line")
    degs = get(opts, :fit_polynomial, Int[])
    for d in (degs isa Integer ? [Int(degs)] : Int[Int(v) for v in degs])
        push!(parts, "Fit Polynomial( $d )")
    end
    haskey(opts, :density_ellipse) && push!(parts, "Density Ellipse( $(opts[:density_ellipse]) )")
    get(opts, :paired_t, false) && push!(parts, "Paired T Test")
    return parts
end

# Contingency ---------------------------------------------------------------------------------
function _crosstab(yv, xv, freq_counts)
    rows = [(string(xv[i]), string(yv[i]), freq_counts === nothing ? 1 : freq_counts[i]) for i in eachindex(yv)
            if !(xv[i] === missing) && !(yv[i] === missing)]
    xl = unique(first.(rows)); yl = unique(getindex.(rows, 2))
    xl = try sort(xl) catch; sort(xl; by = string) end
    yl = try sort(yl) catch; sort(yl; by = string) end
    tab = zeros(Int, length(xl), length(yl))
    for (a, b, c) in rows
        tab[findfirst(==(a), xl), findfirst(==(b), yl)] += Int(c)
    end
    return xl, yl, tab
end

function _contingency_report(dt::DataTable, y::Symbol, x::Symbol, freq, opts::Dict{Symbol,Any}, level::Float64)
    yv = column(dt, y).data; xv = column(dt, x).data
    fc = freq === nothing ? nothing : column(dt, freq).data
    xl, yl, tab = _crosstab(yv, xv, fc)
    (length(xl) >= 2 && length(yl) >= 2) || throw(ArgumentError("Contingency needs at least two levels of both $y and $x."))
    N = sum(tab)
    kids = ReportNode[PlotNode(PlotSpec(:mosaic; data = Dict("x_levels" => xl, "y_levels" => yl, "counts" => tab),
                                        options = Dict("y" => string(y), "x" => string(x))))]
    ct = JDoEStats.contingency_tests(tab)
    show = get(opts, :contingency_table, Dict(:count => true, :total_pct => true, :col_pct => true, :row_pct => true))
    stats = Tuple{Symbol,String}[]
    get(show, :count, true) && push!(stats, (:count, "Count"))
    get(show, :total_pct, true) && push!(stats, (:total_pct, "Total %"))
    get(show, :col_pct, true) && push!(stats, (:col_pct, "Col %"))
    get(show, :row_pct, true) && push!(stats, (:row_pct, "Row %"))
    get(show, :expected, false) && push!(stats, (:expected, "Expected"))
    get(show, :deviation, false) && push!(stats, (:deviation, "Deviation"))
    get(show, :cell_chisq, false) && push!(stats, (:cell_chisq, "Cell Chi Square"))
    rowsum = vec(sum(tab; dims = 2)); colsum = vec(sum(tab; dims = 1))
    trows = Any[]
    for i in eachindex(xl), (key, lab) in stats
        cells = Any[]
        for j in eachindex(yl)
            v = key === :count ? tab[i, j] : key === :total_pct ? 100 * tab[i, j] / N :
                key === :col_pct ? 100 * tab[i, j] / colsum[j] : key === :row_pct ? 100 * tab[i, j] / rowsum[i] :
                key === :expected ? ct.expected[i, j] : key === :deviation ? tab[i, j] - ct.expected[i, j] :
                (tab[i, j] - ct.expected[i, j])^2 / ct.expected[i, j]
            push!(cells, v)
        end
        total = key === :count ? rowsum[i] : key === :total_pct ? 100 * rowsum[i] / N : key === :row_pct ? 100.0 : missing
        push!(trows, vcat(Any[xl[i], lab], cells, Any[total]))
    end
    for (key, lab) in stats
        key in (:count, :total_pct) || continue
        cells = Any[key === :count ? colsum[j] : 100 * colsum[j] / N for j in eachindex(yl)]
        push!(trows, vcat(Any["Total", lab], cells, Any[key === :count ? N : 100.0]))
    end
    push!(kids, OutlineNode("Contingency Table", TableNode(vcat([string(x), ""], yl, ["Total"]), trows;
                                                             meta = Dict("x_levels" => xl, "y_levels" => yl, "counts" => tab))))
    if get(opts, :tests, true)
        ent = -sum(c > 0 ? c * log(c / N) : 0.0 for c in colsum)            # -LogLike of the Y margins (reduced model)
        negll_diff = ct.lr_chisq / 2
        rsq_u = ent > 0 ? negll_diff / ent : NaN
        tk = ReportNode[TableNode(["N", "DF", "-LogLike", "RSquare (U)"], Any[Any[N, ct.df, negll_diff, rsq_u]]),
                        TableNode(["Test", "ChiSquare", "Prob>ChiSq"],
                                  Any[Any["Likelihood Ratio", ct.lr_chisq, ct.p_lr], Any["Pearson", ct.pearson_chisq, ct.p_pearson]])]
        small = count(<(5), ct.expected) / length(ct.expected)
        small >= 0.2 && push!(tk, TextNode(@sprintf("Warning: %.0f%% of cells have expected count less than 5, ChiSquare suspect.", 100small)))
        if size(tab) == (2, 2)
            push!(tk, OutlineNode("Fisher's Exact Test", TableNode(["", "Prob", "Alternative Hypothesis"],
                Any[Any["Left", ct.fisher_left, "Prob($y=$(yl[1])) is greater for $x=$(xl[1]) than $(xl[2])"],
                    Any["Right", ct.fisher_right, "Prob($y=$(yl[1])) is greater for $x=$(xl[2]) than $(xl[1])"],
                    Any["2-Tail", ct.fisher_two, "Prob($y=$(yl[1])) is different across $x"]])))
        end
        push!(kids, OutlineNode("Tests", tk))
    end
    if get(opts, :agreement, false)
        size(tab, 1) == size(tab, 2) || throw(ArgumentError("The Agreement Statistic needs a square table."))
        k = size(tab, 1)
        po = sum(tab[i, i] for i in 1:k) / N
        pe = sum(rowsum[i] * colsum[i] for i in 1:k) / N^2
        kappa = (po - pe) / (1 - pe)
        # Fleiss, Cohen & Everitt (1969) standard error of kappa
        pi_ = rowsum ./ N; pj = colsum ./ N
        a = sum((tab[i, i] / N) * (1 - (pi_[i] + pj[i]) * (1 - kappa))^2 for i in 1:k)
        b = (1 - kappa)^2 * sum(i != j ? (tab[i, j] / N) * (pj[i] + pi_[j])^2 : 0.0 for i in 1:k, j in 1:k)
        c = (kappa - pe * (1 - kappa))^2
        se = sqrt(max(a + b - c, 0.0) / N) / (1 - pe)
        z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
        pct = @sprintf("%g", 100level)
        push!(kids, OutlineNode("Agreement Statistic", TableNode(["Kappa", "Std Err", "Lower $(pct)%", "Upper $(pct)%"],
            Any[Any[kappa, se, kappa - z * se, kappa + z * se]])))
    end
    if (get(opts, :relative_risk, false) || get(opts, :odds_ratio, false))
        size(tab) == (2, 2) || throw(ArgumentError("Relative Risk and Odds Ratio need a 2x2 table."))
        z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
        pct = @sprintf("%g", 100level)
        a_, b_, c_, d_ = tab[1, 1], tab[1, 2], tab[2, 1], tab[2, 2]
        if get(opts, :relative_risk, false)
            p1 = a_ / (a_ + b_); p2 = c_ / (c_ + d_)
            rr = p1 / p2
            lse = sqrt(max(1 / a_ - 1 / (a_ + b_) + 1 / c_ - 1 / (c_ + d_), 0.0))
            push!(kids, OutlineNode("Relative Risk", TableNode(["Description", "Relative Risk", "Lower $(pct)%", "Upper $(pct)%"],
                Any[Any["P($y=$(yl[1])|$x=$(xl[1]))/P($y=$(yl[1])|$x=$(xl[2]))", rr, rr * exp(-z * lse), rr * exp(z * lse)]])))
        end
        if get(opts, :odds_ratio, false)
            or = (a_ * d_) / (b_ * c_)
            lse = sqrt(1 / a_ + 1 / b_ + 1 / c_ + 1 / d_)
            push!(kids, OutlineNode("Odds Ratio", TableNode(["Odds Ratio", "Lower $(pct)%", "Upper $(pct)%"],
                Any[Any[or, or * exp(-z * lse), or * exp(z * lse)]])))
        end
    end
    return OutlineNode("Contingency Analysis of $y By $x", kids)
end

function _contingency_script(y, x, opts)
    parts = String["Y( :" * String(y) * " )", "X( :" * String(x) * " )"]
    show = get(opts, :contingency_table, nothing)
    if show !== nothing
        flags = String[]
        for (key, lab) in ((:count, "Count"), (:total_pct, "Total %"), (:col_pct, "Col %"), (:row_pct, "Row %"),
                           (:expected, "Expected"), (:deviation, "Deviation"), (:cell_chisq, "Cell Chi Square"))
            push!(flags, lab * "( " * (get(show, key, key in (:count, :total_pct, :col_pct, :row_pct)) ? "1" : "0") * " )")
        end
        push!(parts, "Contingency Table( " * join(flags, ", ") * " )")
    end
    get(opts, :tests, true) || push!(parts, "Tests( 0 )")
    get(opts, :agreement, false) && push!(parts, "Agreement Statistic( 1 )")
    get(opts, :relative_risk, false) && push!(parts, "Relative Risk( 1 )")
    get(opts, :odds_ratio, false) && push!(parts, "Odds Ratio( 1 )")
    return parts
end

# Logistic -------------------------------------------------------------------------------------
function _logistic_report(dt::DataTable, y::Symbol, x::Symbol, freq, opts::Dict{Symbol,Any}, level::Float64)
    res = JDoEStats.fit_logistic(dt, y, [String(x)]; freq = freq, level = level)
    kids = ReportNode[PlotNode(PlotSpec(:logistic_plot;
        data = Dict("x" => string(x), "levels" => res.levels,
                    "x_values" => Float64[Float64(column(dt, x).data[r]) for r in res.rows],
                    "actual" => String[string(column(dt, y).data[r]) for r in res.rows],
                    "probabilities" => res.probabilities),
        options = Dict("y" => string(y))))]
    whole = ReportNode[TableNode(["Model", "-LogLikelihood", "DF", "ChiSquare", "Prob>ChiSq"],
        Any[Any["Difference", res.neg_ll_reduced - res.neg_ll_full, res.df, res.chisq, res.p],
            Any["Full", res.neg_ll_full, missing, missing, missing],
            Any["Reduced", res.neg_ll_reduced, missing, missing, missing]]),
        TableNode(["Statistic", "Value"], Any[Any["RSquare (U)", res.rsquare_u], Any["AICc", res.aicc], Any["BIC", res.bic],
                                              Any["Observations (or Sum Wgts)", res.n]])]
    push!(kids, OutlineNode("Whole Model Test", whole))
    if res.lack_of_fit !== nothing
        l = res.lack_of_fit
        push!(kids, OutlineNode("Lack Of Fit", TableNode(["Source", "DF", "-LogLikelihood", "ChiSquare", "Prob>ChiSq"],
            Any[Any["Lack Of Fit", l.df, l.neg_ll_lof, l.chisq, l.p], Any["Saturated", missing, l.neg_ll_saturated, missing, missing],
                Any["Fitted", missing, l.neg_ll_fitted, missing, missing]])))
    end
    push!(kids, OutlineNode("Parameter Estimates", TableNode(["Term", "Estimate", "Std Error", "ChiSquare", "Prob>ChiSq"],
        Any[Any[(isempty(p.block) ? "" : p.block * ": ") * p.term, p.estimate, p.stderr, p.chisq, p.pvalue] for p in res.parameters])))
    if haskey(opts, :inverse_prediction)
        length(res.levels) == 2 || throw(ArgumentError("Inverse Prediction can only handle responses with 2 levels."))
        probs = opts[:inverse_prediction]
        probs = probs isa Real ? [Float64(probs)] : Float64[Float64(p) for p in probs]
        b0, b1 = res.parameters[1].estimate, res.parameters[2].estimate
        rows = Any[Any[p, (log(p / (1 - p)) - b0) / b1] for p in probs]
        push!(kids, OutlineNode("Inverse Prediction", TableNode(["Probability", string(x)], rows;
                                                                meta = Dict("response_level" => res.levels[1]))))
    end
    append!(kids, ReportNode[TextNode("Warning: " * w) for w in res.warnings])
    return OutlineNode("Logistic Fit of $y By $x", kids)
end

function _logistic_script(y, x, opts)
    parts = String["Y( :" * String(y) * " )", "X( :" * String(x) * " )"]
    if haskey(opts, :inverse_prediction)
        probs = opts[:inverse_prediction]
        for p in (probs isa Real ? [probs] : probs)
            push!(parts, "Inverse Prediction( Response( $p ) )")
        end
    end
    return parts
end

"""
    _run(::Val{:FitYbyX}, dt, roles; level = 0.95, options = Dict()) -> AnalysisReport

Fit Y by X: the analysis follows the modeling types of the single Y and X —
continuous Y by nominal X is Oneway, continuous by continuous is Bivariate,
nominal by nominal is Contingency, nominal by continuous is Logistic. Options
(`Dict{Symbol,Any}`): Oneway `:anova`, `:means_std_dev`, `:compare_means`
(`:student`, `:tukey`, `:hsu`, `:dunnett` with `:control`, `:newman_keuls`,
`:games_howell`), `:box_plots`; Bivariate `:fit_mean`, `:fit_line`,
`:fit_polynomial` (degree or degrees), `:centered_polynomial`,
`:density_ellipse` (probability), `:paired_t`; Contingency
`:contingency_table` (`Dict` of `:count`, `:total_pct`, `:col_pct`,
`:row_pct`, `:expected`, `:deviation`, `:cell_chisq`), `:tests`,
`:agreement`, `:relative_risk`, `:odds_ratio`; Logistic
`:inverse_prediction` (probability or probabilities). `By` gives one report
per group; `Freq` replicates rows (Oneway, Bivariate) or weights counts
(Contingency, Logistic).
"""
function _run(::Val{:FitYbyX}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    (length(roles.y) == 1 && length(roles.x) == 1) || throw(ArgumentError(
        "Fit Y by X needs exactly one Y and one X column (got $(length(roles.y)) and $(length(roles.x)))."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    length(roles.freq) <= 1 || throw(ArgumentError("Fit Y by X takes at most one Freq column."))
    y, x = roles.y[1], roles.x[1]
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    ycont = _is_continuous(dt, y); xcont = _is_continuous(dt, x)
    kind = ycont && !xcont ? :Oneway : ycont && xcont ? :Bivariate : !ycont && !xcont ? :Contingency : :Logistic
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    lvl = Float64(level)
    children = ReportNode[]
    methods = Symbol[]
    for (suffix, sub) in by_groups(dt, roles.by)
        node = if kind === :Oneway
            n, levels = _oneway_report(sub, y, x, freq, opts, lvl)
            m = get(opts, :compare_means, Symbol[])
            methods = m isa Symbol ? [m] : Symbol[Symbol(v) for v in m]
            n
        elseif kind === :Bivariate
            _bivariate_report(sub, y, x, freq, opts, lvl)
        elseif kind === :Contingency
            _contingency_report(sub, y, x, freq, opts, lvl)
        else
            _logistic_report(sub, y, x, freq, opts, lvl)
        end
        isempty(suffix) || (node = OutlineNode(node.text * " " * suffix, node.children))
        push!(children, node)
    end
    parts = kind === :Oneway ? _oneway_script(y, x, opts, methods) :
            kind === :Bivariate ? _bivariate_script(y, x, opts) :
            kind === :Contingency ? _contingency_script(y, x, opts) : _logistic_script(y, x, opts)
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    statements = [string(kind, "( ", join(parts, ", "), " );")]
    return AnalysisReport(:FitYbyX, Dict(:Y => roles.y, :X => roles.x, :By => roles.by, :Freq => roles.freq,
                                         :analysis => kind),
                          OutlineNode("Fit Y by X", children); script = statements)
end
