# ---------------------------------------------------------------------------
# DOE > Design Diagnostics > Compare Designs
#   Compares the active design table against either a second design file
#   (second_path) or a freshly generated reference D-Optimal design with the
#   same factor bounds and run count. Records an AnalysisReport with FDS curves,
#   relative efficiency ratios, and term-by-term power comparison.
# ---------------------------------------------------------------------------

function _op_compare_designs(request::DesktopObject, ::String)
    dt1 = require_table(SESSION[])
    second_path = _desktop_string(request, "second_path"; default = "", empty = true)
    model_str = lowercase(_desktop_string(request, "model"; default = "main"))
    model = model_str == "rsm" ? :rsm : model_str == "interactions" ? :interactions : :main
    raw_factors = get(request, "factors", nothing)
    dt2 = isempty(strip(second_path)) ? nothing : read_document(url_to_path(strip(second_path)))

    # Select continuous candidate columns (prefer non-Response design columns when auto-picking)
    c1 = Set(c.name for c in dt1.columns if c.data_type == :Numeric)
    eligible = if raw_factors isa AbstractVector && !isempty(raw_factors)
        String.(raw_factors)
    elseif dt2 !== nothing
        c2 = Set(c.name for c in dt2.columns if c.data_type == :Numeric)
        shared = [c.name for c in dt1.columns if c.name in c1 && c.name in c2]
        non_resp = [n for n in shared if !JDoEData.has_property(column(dt1, n), JDoEData.ResponseLimits) &&
                    !(lowercase(n) in ("y", "yield", "response", "resp"))]
        isempty(non_resp) ? shared : non_resp
    else
        # Exclude columns explicitly marked Response or ResponseLimits, or trailing response-named column when others exist
        non_resp = [c.name for c in dt1.columns if c.name in c1 &&
                    !JDoEData.has_property(c, JDoEData.ResponseLimits) &&
                    !(lowercase(c.name) in ("y", "yield", "response", "resp"))]
        isempty(non_resp) ? [c.name for c in dt1.columns if c.name in c1] : non_resp
    end
    length(eligible) >= 1 || throw(ArgumentError("Compare Designs requires at least one shared continuous factor column."))
    # Keep only columns with non-degenerate numeric bounds in dt1 (and dt2 if provided)
    factors = JDoEStats.DOEFactor[]
    for name in eligible
        has_column(dt1, name) || throw(ArgumentError("Factor '$name' is not in the active table."))
        v1 = Float64[Float64(v) for v in column(dt1, name).data if v isa Real && !(v isa Bool) && isfinite(v)]
        isempty(v1) && continue
        lo, hi = extrema(v1)
        if dt2 !== nothing
            has_column(dt2, name) || throw(ArgumentError("Factor '$name' is not in the reference table."))
            v2 = Float64[Float64(v) for v in column(dt2, name).data if v isa Real && !(v isa Bool) && isfinite(v)]
            isempty(v2) && continue
            lo2, hi2 = extrema(v2)
            lo = min(lo, lo2); hi = max(hi, hi2)
        end
        lo < hi && push!(factors, continuous_factor(name, lo, hi))
    end
    !isempty(factors) || throw(ArgumentError("Compare Designs needs at least one continuous factor with finite low < high."))

    e1 = JDoEStats.evaluate_existing_design(dt1, factors; model = model)
    name1 = isempty(dt1.name) ? "Design 1 (Active)" : dt1.name
    if dt2 === nothing
        ref_res = JDoEStats.custom_design(factors, e1.terms; runs = e1.n, criterion = :d, starts = 6, seed = 42)
        dt2 = ref_res.table
        name2 = "Reference D-Optimal ($(e1.n) runs)"
    else
        name2 = isempty(dt2.name) ? basename(second_path) : dt2.name
    end
    e2 = JDoEStats.evaluate_existing_design(dt2, factors; model = model)

    eff_rows = Any[
        Any["Runs (N)", e1.n, e2.n, e2.n > 0 ? e1.n / e2.n : NaN],
        Any["Parameters (p)", e1.parameters, e2.parameters, e2.parameters > 0 ? e1.parameters / e2.parameters : NaN],
        Any["Error DF", e1.df_error, e2.df_error, e2.df_error > 0 ? e1.df_error / e2.df_error : NaN],
        Any["D-Efficiency (%)", e1.d_efficiency, e2.d_efficiency, e2.d_efficiency > 0 ? e1.d_efficiency / e2.d_efficiency : NaN],
        Any["A-Efficiency (%)", e1.a_efficiency, e2.a_efficiency, e2.a_efficiency > 0 ? e1.a_efficiency / e2.a_efficiency : NaN],
        Any["Average Variance of Prediction", e1.average_variance, e2.average_variance, e1.average_variance > 0 ? e2.average_variance / e1.average_variance : NaN],
        Any["80% FDS Prediction Variance", e1.variance_at_80, e2.variance_at_80, e1.variance_at_80 > 0 ? e2.variance_at_80 / e1.variance_at_80 : NaN],
        Any["Max Sampled Variance", e1.sampled_maximum_variance, e2.sampled_maximum_variance, e1.sampled_maximum_variance > 0 ? e2.sampled_maximum_variance / e1.sampled_maximum_variance : NaN],
    ]
    power_rows = Any[Any[e1.term_names[j],
                         isfinite(e1.power[j]) ? e1.power[j] : "",
                         isfinite(e2.power[j]) ? e2.power[j] : "",
                         e1.relative_std_error[j], e2.relative_std_error[j]]
                     for j in 2:min(length(e1.term_names), length(e2.term_names))]
    fds_plot = PlotNode(PlotSpec(:fit_curve_plot;
        data = Dict("x" => Float64[], "y" => Float64[], "gx" => Float64.(e1.fds_fractions),
                    "curve_names" => String[name1, name2],
                    "curves" => Vector{Float64}[Float64.(e1.fds_variance), Float64.(e2.fds_variance)]),
        options = Dict("xlabel" => "Fraction of Design Space", "ylabel" => "Relative Prediction Variance",
                       "title" => "Fraction of Design Space Comparison ($(model_str))")))
    report = AnalysisReport(:CompareDesigns, Dict(:Model => model, :Factors => [f.name for f in factors]),
        OutlineNode("Compare Designs: $name1 vs $name2", ReportNode[
            fds_plot,
            OutlineNode("Relative Efficiency Comparison",
                TableNode(["Metric", name1, name2, "Ratio (D1 / D2)"], eff_rows)),
            OutlineNode("Power & Relative Std Error",
                TableNode(["Term", "$name1 Power", "$name2 Power", "$name1 Rel SE", "$name2 Rel SE"], power_rows)),
        ]);
        script = ["Compare Designs( Model( \"$model_str\" ) );"])
    _record_report!(SESSION[], report)
    return "Compared '$name1' ($(e1.n) runs, D=$(round(e1.d_efficiency; digits=1))%) vs '$name2' ($(e2.n) runs, D=$(round(e2.d_efficiency; digits=1))%)."
end
