# ---------------------------------------------------------------------------
# Matched Pairs platform (Analyze > Specialized Modeling > Matched Pairs)
#
# Observed in the reference: `Matched Pairs( Y( :y1, :y2, ... ), By( ... ),
# Freq( ... ) )`; compares pairs `(y_j, y_i)` via `y_j - y_i` (Tukey mean-
# difference plot, mean difference, std error, confidence limits, N,
# correlation, t-Ratio, DF, three tail p-values, Wilcoxon Signed Rank, and
# Sign Test).
# ---------------------------------------------------------------------------

function _matched_pairs_pair_node(dt::DataTable, c1::Symbol, c2::Symbol,
                                  freq::Union{Nothing,Symbol}, level::Float64)
    v1 = _col_values(dt, c1, freq)
    v2 = _col_values(dt, c2, freq)
    r = JDoEStats.matched_pairs(v1, v2; level = level)
    keep = [i for i in eachindex(v1) if v1[i] isa Real && v2[i] isa Real && isfinite(v1[i]) && isfinite(v2[i])]
    a = Float64[v1[i] for i in keep]
    b = Float64[v2[i] for i in keep]
    pct = @sprintf("%g", 100level)
    plot = PlotNode(PlotSpec(:matched_pairs;
        data = Dict("mean" => (a .+ b) ./ 2, "diff" => b .- a,
                    "mean_diff" => r.mean_difference, "ci_low" => r.ci_low, "ci_high" => r.ci_high),
        options = Dict("x" => String(c1), "y" => String(c2), "level" => level)))
    summary = TableNode(["Statistic", "Value"], Any[
        Any[string(c2), r.mean2],
        Any[string(c1), r.mean1],
        Any["Mean Difference", r.mean_difference],
        Any["Std Error", r.se],
        Any["Upper $(pct)%", r.ci_high],
        Any["Lower $(pct)%", r.ci_low],
        Any["N", r.n],
        Any["Correlation", _val(r.correlation)],
        Any["t-Ratio", _val(r.statistic)],
        Any["DF", r.df],
        Any["Prob > |t|", _val(r.p_two)],
        Any["Prob > t", _val(r.p_greater)],
        Any["Prob < t", _val(r.p_less)],
    ])
    sr = r.signed_rank
    signed_rank = OutlineNode("Wilcoxon Signed Rank", TableNode(["Statistic", "Value"], Any[
        Any["Test Statistic", _val(sr.statistic)],
        Any["Prob > |S|", _val(sr.p_two)],
        Any["Prob > S", _val(sr.p_greater)],
        Any["Prob < S", _val(sr.p_less)],
    ]))
    sign_test = OutlineNode("Sign Test", TableNode(["Statistic", "Value"], Any[
        Any["Positive", r.sign_positive],
        Any["Negative", r.sign_negative],
        Any["Prob > |M|", _val(r.sign_p_two)],
        Any["Prob > M", _val(r.sign_p_greater)],
        Any["Prob < M", _val(r.sign_p_less)],
    ]))
    return OutlineNode("Difference: $(c2) - $(c1)", ReportNode[plot, summary, signed_rank, sign_test])
end

function _run(::Val{:MatchedPairs}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    length(roles.y) >= 2 ||
        throw(ArgumentError("Matched Pairs requires at least two continuous Y columns."))
    length(roles.freq) <= 1 ||
        throw(ArgumentError("Matched Pairs takes at most one Freq column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    for y in roles.y
        _is_continuous(dt, y) ||
            throw(ArgumentError("Matched Pairs requires continuous numeric columns; '$y' is not continuous."))
    end
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    lvl = Float64(level)
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        pairs = ReportNode[]
        for i in 1:(length(roles.y) - 1), j in (i + 1):length(roles.y)
            push!(pairs, _matched_pairs_pair_node(sub, roles.y[i], roles.y[j], freq, lvl))
        end
        if isempty(suffix)
            append!(children, pairs)
        else
            push!(children, OutlineNode("Matched Pairs " * suffix, pairs))
        end
    end
    parts = roles_script(roles; include_x = false)
    lvl == 0.95 || push!(parts, "Set Alpha Level( $(_cc_num(1 - lvl)) )")
    statements = [string("Matched Pairs( ", join(parts, ", "), " );")]
    return AnalysisReport(:MatchedPairs,
                          Dict(:Y => roles.y, :By => roles.by, :Freq => roles.freq, :level => lvl),
                          OutlineNode("Matched Pairs", children);
                          script = statements)
end
