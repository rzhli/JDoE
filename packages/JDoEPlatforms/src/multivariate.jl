# ---------------------------------------------------------------------------
# Multivariate family (P3 §4)
#
# Observed (reference string table and sample tables): Multivariate( Y( … ),
# Estimation Method( "Row-wise" | "Pairwise" ), Correlations Multivariate,
# Correlation Probability, CI of Correlation, Covariance Matrix, Inverse /
# Partial / Pairwise Correlations, Simple Statistics (Univariate /
# Multivariate), Nonparametric: Spearman's ρ / Kendall's τ / Hoeffding's D,
# Cronbach's α (+ standardized), Outlier Analysis (Mahalanobis Distances,
# Jackknife Distances, T Square), Hotelling's T Square Test, Scatterplot
# Matrix( Density Ellipses )); "Principal Components: on Correlations | on
# Covariances | on Unscaled" with Eigenvalues, Eigenvectors, Loading Matrix,
# Scree Plot; Factor Analysis (Factoring Method, Number of Factors, Rotation
# Method, Final Communality Estimates, Variance Explained by Each Factor,
# Unrotated / Rotated Factor Loading); Discriminant( X( :group ), Y( … ) )
# with Discriminant Method "Linear, Common Covariance" | "Quadratic,
# Different Covariances" | "Regularized, Compromise Method", Canonical
# Details, Score Summaries, Discriminant Scores; Hierarchical Cluster(
# Method( "Ward" … ), Standardize Data( 1 ), Number of Clusters( k ),
# Label( :l ), Dendrogram Scale( "Distance Scale" ) ) with Clustering History
# (Number of Clusters, Distance, Leader, Joiner); K Means Cluster(
# Number of Clusters( k ), Standardize Data( 1 ) ) with Cluster Summary /
# Cluster Means / Cluster Standard Deviations; Partial Least Squares(
# Y( … ), X( … ), Validation Method( KFold( n ) ), Fit( Method( NIPALS ),
# Number of Factors( k ) ) ) with Model Comparison Summary, Percent
# Variation Explained, Root Mean PRESS, VIP, loadings and scores. Where the
# installed tree is silent the grammar follows the menu names (Inferred).
# ---------------------------------------------------------------------------

# Helpers ---------------------------------------------------------------------

# Percent label for CI columns: 0.95 -> "95", 0.975 -> "97.5".
_mv_pct(level::Real) = (v = round(100 * level; digits = 6); isinteger(v) ? string(Int(v)) : string(v))

# Accept `true` (all), `false` (none), one symbol, or a vector of them.
function _mv_set(v, all::Vector{Symbol})
    v === true && return copy(all)
    v === false && return Symbol[]
    v isa Union{Symbol,AbstractString} && return Symbol[Symbol(v)]
    return Symbol[Symbol(x) for x in v]
end

# Replicate rows by an integer Freq column (Inferred: the reference's frequency semantics).
function _replicate_rows(dt::DataTable, freq::Symbol)
    f = column(dt, freq).data
    idx = Int[]
    for i in 1:JDoEData.n_rows(dt)
        v = f[i]
        (v === missing || !(v isa Real) || !isfinite(v)) && continue
        (v >= 0 && isinteger(v)) || throw(ArgumentError("Frequency counts must be non-negative integers, got $v."))
        for _ in 1:Int(v)
            push!(idx, i)
        end
    end
    isempty(idx) && throw(ArgumentError("The Freq column leaves no rows to analyse."))
    return subset_table(dt; rows = idx)
end

# A variable-by-variable matrix, JMP style: "Variable" + one column per variable.
_mv_matrix_rows(names::Vector{Symbol}, M::AbstractMatrix) =
    Any[Any[String(names[i]); Any[_val(M[i, j]) for j in 1:size(M, 2)]] for i in 1:size(M, 1)]

_mv_matrix_table(names::Vector{Symbol}, M::AbstractMatrix) =
    TableNode(vcat(["Variable"], String.(names)), _mv_matrix_rows(names, M);
              meta = Dict("matrix" => Matrix{Float64}(M)))

_mv_matrix_table(names::Vector{Symbol}, M::AbstractMatrix, headers::Vector{String}) =
    TableNode(vcat(["Variable"], headers), _mv_matrix_rows(names, M))

# One row per pair below the diagonal, later variable first (Inferred).
function _mv_pair_rows(names::Vector{Symbol}, getcell::Function)
    rows = Vector{Any}[]
    for j in 2:length(names), i in 1:(j - 1)
        push!(rows, Any[String(names[j]), String(names[i]), getcell(i, j)...])
    end
    return rows
end

# One sub-report per By combination ("Multivariate g=a"), or the report alone.
function _mv_by_root(title::String, dt::DataTable, roles::RoleSpec, build::Function)
    groups = by_groups(dt, roles.by)
    isempty(roles.by) && return OutlineNode(title, build(groups[1][2]))
    return OutlineNode(title, ReportNode[OutlineNode(title * " " * suffix, build(sub))
                                        for (suffix, sub) in groups])
end

_roles_head(count::Int, what::String) =
    count >= 1 || throw(ArgumentError("$what needs at least one column."))

# Multivariate (correlations) -------------------------------------------------

const _MV_ESTIMATION = Dict(:rowwise => "Row-wise", :pairwise => "Pairwise")

function _multivariate_kids(dt::DataTable, ys::Vector{Symbol}, opts::Dict{Symbol,Any},
                            level::Float64, nonpar::Vector{Symbol}, outl::Vector{Symbol})
    method = get(opts, :estimation_method, :rowwise)
    haskey(_MV_ESTIMATION, method) ||
        throw(ArgumentError("estimation_method must be :rowwise or :pairwise (REML is not implemented)."))
    m = JDoEStats.multivariate(dt, ys; method = method, nonparametric = !isempty(nonpar), level = level)
    names = m.names
    pct = _mv_pct(level)
    kids = ReportNode[]
    if get(opts, :correlations, true)
        push!(kids, OutlineNode("Correlations", _mv_matrix_table(names, m.correlation)))
        if get(opts, :scatterplot_matrix, true)
            push!(kids, PlotNode(PlotSpec(:scatterplot_matrix;
                data = Dict("columns" => String.(names)),
                options = Dict("density_ellipses" => get(opts, :density_ellipses, false),
                               "level" => level, "matrix_format" => get(opts, :matrix_format, "Square")))))
        end
    end
    get(opts, :correlation_probability, false) &&
        push!(kids, OutlineNode("Correlation Probability", _mv_matrix_table(names, m.probability)))
    if get(opts, :ci_of_correlation, false)
        push!(kids, OutlineNode("CI of Correlation",
            TableNode(["Variable", "by Variable", "Correlation", "Lower $pct%", "Upper $pct%"],
                      _mv_pair_rows(names, (i, j) -> Any[m.correlation[i, j], _val(m.lower[i, j]),
                                                         _val(m.upper[i, j])]))))
    end
    get(opts, :inverse_correlations, false) &&
        push!(kids, OutlineNode("Inverse Correlations", _mv_matrix_table(names, m.inverse_correlation)))
    get(opts, :partial_correlations, false) &&
        push!(kids, OutlineNode("Partial Correlations", _mv_matrix_table(names, m.partial_correlation)))
    get(opts, :covariance_matrix, false) &&
        push!(kids, OutlineNode("Covariance Matrix", _mv_matrix_table(names, m.covariance)))
    if get(opts, :pairwise_correlations, false)
        push!(kids, OutlineNode("Pairwise Correlations",
            TableNode(["Variable", "by Variable", "Correlation", "Count", "Lower $pct%", "Upper $pct%", "Signif Prob"],
                      _mv_pair_rows(names, (i, j) -> Any[m.correlation[i, j], m.counts[i, j], _val(m.lower[i, j]),
                                                         _val(m.upper[i, j]), _val(m.probability[i, j])]))))
    end
    if get(opts, :simple_statistics, false)
        uni = Vector{Any}[]
        for nm in names
            v = Float64[x for x in column(dt, nm).data if x isa Real && isfinite(x)]
            push!(uni, Any[String(nm), mean(v), length(v) > 1 ? std(v) : missing, length(v), minimum(v), maximum(v)])
        end
        mv = JDoEStats.multivariate(dt, ys; method = :rowwise)
        multi = Vector{Any}[Any[String(mv.names[j]), mv.mean[j], _val(mv.std[j]), mv.n[j]] for j in eachindex(names)]
        push!(kids, OutlineNode("Simple Statistics", ReportNode[
            OutlineNode("Univariate Simple Statistics",
                        TableNode(["Column", "Mean", "Std Dev", "N", "Minimum", "Maximum"], uni)),
            OutlineNode("Multivariate Simple Statistics",
                        TableNode(["Column", "Mean", "Std Dev", "N"], multi))]))
    end
    for np in nonpar
        if np === :spearman
            push!(kids, OutlineNode("Nonparametric: Spearman's ρ",
                TableNode(["Variable", "by Variable", "Spearman ρ", "Prob>|ρ|"],
                          _mv_pair_rows(names, (i, j) -> Any[m.spearman[i, j], _val(m.spearman_p[i, j])]))))
        elseif np === :kendall
            push!(kids, OutlineNode("Nonparametric: Kendall's τ",
                TableNode(["Variable", "by Variable", "Kendall τ", "Prob>|τ|"],
                          _mv_pair_rows(names, (i, j) -> Any[m.kendall[i, j], _val(m.kendall_p[i, j])]))))
        elseif np === :hoeffding
            push!(kids, OutlineNode("Nonparametric: Hoeffding's D",
                TableNode(["Variable", "by Variable", "Hoeffding D", "Prob>D"],
                          _mv_pair_rows(names, (i, j) -> Any[_val(m.hoeffding[i, j]), missing]))))
        else
            throw(ArgumentError("nonparametric takes :spearman, :kendall and :hoeffding."))
        end
    end
    if get(opts, :cronbach_alpha, false)
        ca = JDoEStats.cronbach_alpha(dt, ys)
        first_tab = get(opts, :standardized_alpha, false) ?
            TableNode(["", "α", "Standardized α"], Any[Any["Entire set", ca.alpha, ca.standardized_alpha]]) :
            TableNode(["", "α"], Any[Any["Entire set", ca.alpha]])
        excl = TableNode(["Excluded Col", "α"],
                         Any[Any[String(ca.names[j]), ca.alpha_excluding[j]] for j in eachindex(ca.names)])
        push!(kids, OutlineNode("Cronbach's α", ReportNode[first_tab, excl]))
    end
    if !isempty(outl)
        alpha = get(opts, :outlier_alpha, 0.05)
        od = JDoEStats.outlier_distances(dt, ys; alpha = alpha)
        oa = ReportNode[]
        for s in outl
            title, values, ucl = s === :mahalanobis ? ("Mahalanobis Distances", od.mahalanobis, od.mahalanobis_ucl) :
                                s === :jackknife ? ("Jackknife Distances", od.jackknife, NaN) :
                                s === :t2 ? ("T Square", od.t2, od.t2_ucl) :
                                throw(ArgumentError("outlier_analysis takes :mahalanobis, :jackknife and :t2."))
            tab = TableNode(["Row", "Distance"], Any[Any[od.rows[r], values[r]] for r in eachindex(od.rows)];
                            meta = Dict("ucl" => ucl, "rows" => od.rows, "distances" => values))
            node = OutlineNode(title, ReportNode[
                PlotNode(PlotSpec(:outlier_distances; data = Dict("rows" => od.rows, "distances" => values),
                                  options = Dict("ucl" => ucl))), tab])
            isfinite(ucl) && push!(node.children,
                                   TextNode("UCL = $(round(ucl; digits = 6)) (Alpha = $alpha)"))
            push!(oa, node)
        end
        push!(kids, OutlineNode("Outlier Analysis", oa))
    end
    if haskey(opts, :hotelling)
        mu0 = opts[:hotelling] === true ? zeros(length(ys)) : Float64.(collect(opts[:hotelling]))
        ht = JDoEStats.hotelling_t2(dt, ys; mu0 = mu0)
        hm = TableNode(["Variable", "Hypothesized Mean", "Mean"],
                       Any[Any[String(names[j]), ht.mu0[j], ht.mean[j]] for j in eachindex(names)])
        hs = TableNode(["T Square", "F Ratio", "NumDF", "DenDF", "Prob>F"],
                       Any[Any[ht.t2, ht.f, ht.df1, ht.df2, ht.pvalue]])
        push!(kids, OutlineNode("Hotelling's T² Test", ReportNode[hm, hs]))
    end
    return kids
end

function _multivariate_parts(ys, roles, opts, level, nonpar, outl)
    parts = String[_role_call(:Y, ys),
                   "Estimation Method( \"$(_MV_ESTIMATION[get(opts, :estimation_method, :rowwise)])\" )"]
    get(opts, :correlations, true) || push!(parts, "Correlations Multivariate( 0 )")
    for (key, label) in ((:correlation_probability, "Correlation Probability"),
                         (:ci_of_correlation, "CI of Correlation"),
                         (:inverse_correlations, "Inverse Correlations"),
                         (:partial_correlations, "Partial Correlations"),
                         (:covariance_matrix, "Covariance Matrix"),
                         (:pairwise_correlations, "Pairwise Correlations"),
                         (:simple_statistics, "Simple Statistics"),
                         (:cronbach_alpha, "Cronbach's Alpha"))
        get(opts, key, false) && push!(parts, "$label( 1 )")
    end
    get(opts, :standardized_alpha, false) && push!(parts, "Standardized Alpha( 1 )")
    :spearman in nonpar && push!(parts, "Spearman's Rho( 1 )")
    :kendall in nonpar && push!(parts, "Kendall's Tau( 1 )")
    :hoeffding in nonpar && push!(parts, "Hoeffding's D( 1 )")
    :mahalanobis in outl && push!(parts, "Mahalanobis Distances( 1 )")
    :jackknife in outl && push!(parts, "Jackknife Distances( 1 )")
    :t2 in outl && push!(parts, "T Square( 1 )")
    if haskey(opts, :hotelling)
        mu0 = opts[:hotelling] === true ? zeros(length(ys)) : opts[:hotelling]
        push!(parts, "Hotelling's T Square Test( " * join(mu0, ", ") * " )")
    end
    if get(opts, :correlations, true)
        get(opts, :scatterplot_matrix, true) ?
            push!(parts, "Scatterplot Matrix( Density Ellipses( $(get(opts, :density_ellipses, false) ? 1 : 0) ) )") :
            push!(parts, "Scatterplot Matrix( 0 )")
    end
    level != 0.95 && push!(parts, "Set Alpha Level( $(round(1 - level; digits = 6)) )")
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

function _run(::Val{:Multivariate}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    length(roles.freq) <= 1 || throw(ArgumentError("Multivariate takes at most one Freq column."))
    ys = isempty(roles.y) ? JDoEData.numeric_columns(dt) : roles.y
    length(ys) >= 2 || throw(ArgumentError("Multivariate needs at least two continuous Y columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    nonpar = _mv_set(get(opts, :nonparametric, Symbol[]), [:spearman, :kendall, :hoeffding])
    outl = _mv_set(get(opts, :outlier_analysis, Symbol[]), [:mahalanobis, :jackknife, :t2])
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    lvl = Float64(level)
    root = _mv_by_root("Multivariate", dt, roles, sub -> begin
        d = freq === nothing ? sub : _replicate_rows(sub, freq)
        _multivariate_kids(d, ys, opts, lvl, nonpar, outl)
    end)
    statements = [string("Multivariate( ",
                         join(_multivariate_parts(ys, roles, opts, lvl, nonpar, outl), ", "), " );")]
    return AnalysisReport(:Multivariate, Dict(:Y => ys, :By => roles.by, :Freq => roles.freq),
                          root; script = statements)
end

# Principal Components ---------------------------------------------------------

const _PCA_ON = Dict(:correlations => "on Correlations", :covariances => "on Covariances",
                     :unscaled => "on Unscaled")

function _pca_kids(dt::DataTable, ys::Vector{Symbol}, opts::Dict{Symbol,Any})
    on = get(opts, :on, :correlations)
    haskey(_PCA_ON, on) || throw(ArgumentError("on must be :correlations, :covariances or :unscaled."))
    pc = JDoEStats.principal_components(dt, ys; on = on)
    k = length(pc.eigenvalues)
    prin = ["Prin$j" for j in 1:k]
    two = min(2, k)
    kids = ReportNode[]
    push!(kids, OutlineNode("Summary Plots", ReportNode[
        PlotNode(PlotSpec(:score_plot; data = Dict("scores" => pc.scores[:, 1:two], "rows" => pc.rows),
                          options = Dict("columns" => prin[1:two]))),
        PlotNode(PlotSpec(:loading_plot; data = Dict("loadings" => pc.loadings[:, 1:two]),
                          options = Dict("variables" => String.(pc.names), "columns" => prin[1:two])))]))
    if get(opts, :eigenvalues, true)
        rows = Any[Any[j, pc.eigenvalues[j], pc.percent[j], pc.cum_percent[j]] for j in 1:k]
        push!(kids, OutlineNode("Eigenvalues",
            TableNode(["Number", "Eigenvalue", "Percent", "Cum Percent"], rows;
                      meta = Dict("eigenvalues" => pc.eigenvalues))))
    end
    get(opts, :eigenvectors, true) && push!(kids, OutlineNode("Eigenvectors",
        _mv_matrix_table(pc.names, pc.eigenvectors, prin)))
    get(opts, :loading_matrix, false) && push!(kids, OutlineNode("Loading Matrix",
        _mv_matrix_table(pc.names, pc.loadings, prin)))
    get(opts, :scree_plot, false) && push!(kids, PlotNode(PlotSpec(:scree_plot;
        data = Dict("eigenvalues" => pc.eigenvalues, "numbers" => collect(1:k)))))
    return kids
end

function _pca_parts(ys, roles, opts)
    on = get(opts, :on, :correlations)
    parts = String[_role_call(:Y, ys), "Estimation Method( \"Default\" )", "\"$(_PCA_ON[on])\""]
    get(opts, :eigenvalues, true) || push!(parts, "Eigenvalues( 0 )")
    get(opts, :eigenvectors, true) || push!(parts, "Eigenvectors( 0 )")
    get(opts, :loading_matrix, false) && push!(parts, "Loading Matrix( 1 )")
    get(opts, :scree_plot, false) && push!(parts, "Scree Plot( 1 )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

function _run(::Val{:PrincipalComponents}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    ys = isempty(roles.y) ? JDoEData.numeric_columns(dt) : roles.y
    length(ys) >= 2 || throw(ArgumentError("Principal Components needs at least two Y columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    on = get(opts, :on, :correlations)
    haskey(_PCA_ON, on) || throw(ArgumentError("on must be :correlations, :covariances or :unscaled."))
    title = "Principal Components: $(_PCA_ON[on])"
    root = _mv_by_root(title, dt, roles, sub -> _pca_kids(sub, ys, opts))
    statements = [string("Principal Components( ", join(_pca_parts(ys, roles, opts), ", "), " );")]
    return AnalysisReport(:PrincipalComponents, Dict(:Y => ys, :By => roles.by), root; script = statements)
end

# Factor Analysis --------------------------------------------------------------

const _FA_METHODS = Dict(:principal_axis => "Principal Axis", :maximum_likelihood => "Maximum Likelihood")
const _FA_ROTATIONS = Dict(:varimax => "Varimax", :quartimax => "Quartimax", :equamax => "Equamax",
                           :promax => "Promax", :none => "None")

function _fa_kids(dt::DataTable, ys::Vector{Symbol}, opts::Dict{Symbol,Any})
    method = get(opts, :method, :principal_axis)
    rotation = get(opts, :rotation, :varimax)
    haskey(_FA_METHODS, method) || throw(ArgumentError("method must be :principal_axis or :maximum_likelihood."))
    haskey(_FA_ROTATIONS, rotation) ||
        throw(ArgumentError("rotation must be :none, :varimax, :quartimax, :equamax or :promax."))
    nf = get(opts, :nfactors, nothing)
    if nf === nothing
        pc = JDoEStats.principal_components(dt, ys)
        nf = clamp(count(>(1.0), pc.eigenvalues), 1, length(ys) - 1)      # Kaiser criterion (Inferred)
    end
    fa = JDoEStats.factor_analysis(dt, ys; nfactors = Int(nf), method = method, rotation = rotation)
    k = fa.nfactors
    p = length(fa.names)
    fac = ["Factor$j" for j in 1:k]
    kids = ReportNode[TextNode("Factoring Method: $(_FA_METHODS[method])"),
                      TextNode("Number of Factors: $k"),
                      TextNode("Rotation Method: $(_FA_ROTATIONS[rotation])")]
    push!(kids, OutlineNode("Final Communality Estimates",
        TableNode(["Variable", "Communality"],
                  Any[Any[String(fa.names[i]), fa.communalities[i]] for i in 1:p])))
    vr = fa.variance_explained
    push!(kids, OutlineNode("Variance Explained by Each Factor",
        TableNode(["Factor", "Variance", "Percent", "Cum Percent"],
                  Any[Any[fac[j], vr[j], 100 * vr[j] / p, 100 * sum(vr[1:j]) / p] for j in 1:k])))
    push!(kids, OutlineNode("Unrotated Factor Loading", _mv_matrix_table(fa.names, fa.loadings, fac)))
    if rotation !== :none
        push!(kids, OutlineNode("Rotated Factor Loading", _mv_matrix_table(fa.names, fa.rotated_loadings, fac)))
        push!(kids, OutlineNode("Rotation Matrix",
            TableNode(vcat([""], fac),
                      Any[Any[fac[i], Any[_val(fa.rotation_matrix[i, j]) for j in 1:k]...] for i in 1:k])))
    end
    two = min(2, k)
    push!(kids, PlotNode(PlotSpec(:factor_loading_plot;
        data = Dict("loadings" => fa.rotated_loadings[:, 1:two]),
        options = Dict("variables" => String.(fa.names), "factors" => fac[1:two]))))
    return kids
end

function _fa_parts(ys, roles, opts)
    method = get(opts, :method, :principal_axis)
    rotation = get(opts, :rotation, :varimax)
    parts = String[_role_call(:Y, ys), "Factoring Method( \"$(_FA_METHODS[method])\" )"]
    haskey(opts, :nfactors) && push!(parts, "Number of Factors( $(Int(opts[:nfactors])) )")
    push!(parts, "Rotation Method( \"$(_FA_ROTATIONS[rotation])\" )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

function _run(::Val{:FactorAnalysis}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    ys = isempty(roles.y) ? JDoEData.numeric_columns(dt) : roles.y
    length(ys) >= 3 || throw(ArgumentError("Factor Analysis needs at least three Y columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    root = _mv_by_root("Factor Analysis", dt, roles, sub -> _fa_kids(sub, ys, opts))
    statements = [string("Factor Analysis( ", join(_fa_parts(ys, roles, opts), ", "), " );")]
    return AnalysisReport(:FactorAnalysis, Dict(:Y => ys, :By => roles.by), root; script = statements)
end

# Discriminant -----------------------------------------------------------------

const _DISC_METHODS = Dict(:linear => "Linear, Common Covariance",
                           :quadratic => "Quadratic, Different Covariances",
                           :regularized => "Regularized, Compromise Method")

function _discriminant_kids(dt::DataTable, x::Symbol, ys::Vector{Symbol}, opts::Dict{Symbol,Any})
    method = get(opts, :method, :linear)
    haskey(_DISC_METHODS, method) ||
        throw(ArgumentError("method must be :linear, :quadratic or :regularized."))
    res = JDoEStats.discriminant(dt, x, ys; method = method, priors = get(opts, :priors, :equal),
                                 lambda = get(opts, :lambda, 0.0), gamma = get(opts, :gamma, 0.0))
    p = length(res.predictors); G = length(res.levels); n = sum(res.n); s = length(res.canonical_eigenvalues)
    kids = ReportNode[TextNode("Discriminant Method: $(_DISC_METHODS[method])")]
    method === :regularized && push!(kids, TextNode(
        "Regularization Lambda: $(get(opts, :lambda, 0.0)), Gamma: $(get(opts, :gamma, 0.0))"))
    Xs = zeros(n, p)
    for (j, nm) in enumerate(res.predictors)
        Xs[:, j] = Float64[column(dt, nm).data[r] for r in res.rows]
    end
    S = (Xs .- mean(Xs; dims = 1)) * res.canonical_coefficients
    two = min(2, s)
    push!(kids, PlotNode(PlotSpec(:canonical_plot;
        data = Dict("scores" => S[:, 1:two], "groups" => [res.levels[g] for g in res.actual],
                    "rows" => res.rows), options = Dict("level" => 0.95))))
    if get(opts, :canonical_details, true)
        ct = JDoEStats.canonical_tests(res)
        mt = JDoEStats.manova_tests(res)
        cum = cumsum(res.canonical_percent)
        crows = Any[Any[res.canonical_eigenvalues[j], res.canonical_percent[j], cum[j],
                        res.canonical_correlations[j], ct.likelihood_ratio[j], ct.approx_f[j],
                        ct.num_df[j], ct.den_df[j], ct.prob_f[j]] for j in 1:s]
        trows = Any[Any[t.test, t.value, t.approx_f, t.num_df, t.den_df, t.prob_f] for t in mt]
        canon = ["Canon$j" for j in 1:s]
        push!(kids, OutlineNode("Canonical Details", ReportNode[
            TableNode(["Eigenvalue", "Percent", "Cum Percent", "Canonical Corr", "Likelihood Ratio",
                       "Approx. F", "NumDF", "DenDF", "Prob>F"], crows),
            TableNode(["Test", "Value", "Approx. F", "NumDF", "DenDF", "Prob>F"], trows),
            OutlineNode("Scoring Coefficients", _mv_matrix_table(res.predictors, res.canonical_coefficients, canon))]))
    end
    push!(kids, OutlineNode("Prior Probabilities",
        TableNode(["Level", "Count", "Prior Prob"], Any[Any[res.levels[k], res.n[k], res.priors[k]] for k in 1:G])))
    push!(kids, OutlineNode("Group Means",
        TableNode(vcat(["Level"], String.(res.predictors)),
                  Any[Any[res.levels[k], Any[_val(res.means[k, j]) for j in 1:p]...] for k in 1:G])))
    if get(opts, :show_classification_counts, true)
        ll = -2 * sum(log(max(res.posterior[i, res.actual[i]], floatmin(Float64))) for i in 1:n)
        summ = TableNode(["Source", "Count", "Number Misclassified", "Percent Misclassified", "-2LogLikelihood"],
                         Any[Any["Training", n, res.misclassified, 100 * res.misclassification_rate, _val(ll)]])
        counts = TableNode(vcat(["Actual"], res.levels),
                           Any[Any[res.levels[i], Any[res.counts[i, j] for j in 1:G]...] for i in 1:G];
                           meta = Dict("counts" => res.counts, "levels" => res.levels))
        push!(kids, OutlineNode("Score Summaries", ReportNode[summ,
            OutlineNode("Counts: Actual Rows by Predicted Columns", counts)]))
    end
    if get(opts, :discriminant_scores, false)
        cols = ["Row", "Actual", "SqDist(Actual)", "Prob(Actual)", "-Log(Prob)", "Predicted", "Prob(Pred)",
                "Misclassified"]
        show_dist = get(opts, :show_distances, false)
        show_prob = get(opts, :show_probabilities, false)
        show_dist && append!(cols, ["SqDist[$l]" for l in res.levels])
        show_prob && append!(cols, ["Prob[$l]" for l in res.levels])
        rows = Vector{Any}[]
        for i in 1:n
            a = res.actual[i]; pr = res.predicted[i]
            row = Any[res.rows[i], res.levels[a], res.distances[i, a], res.posterior[i, a],
                      -log10(max(res.posterior[i, a], floatmin(Float64))), res.levels[pr],
                      res.posterior[i, pr], a == pr ? "" : "*"]
            show_dist && append!(row, [res.distances[i, l] for l in 1:G])
            show_prob && append!(row, [res.posterior[i, l] for l in 1:G])
            push!(rows, row)
        end
        push!(kids, OutlineNode("Discriminant Scores", TableNode(cols, rows)))
    end
    return kids
end

function _discriminant_parts(x, ys, roles, opts)
    method = get(opts, :method, :linear)
    parts = String[_role_call(:X, [x]), _role_call(:Y, ys), "Discriminant Method( \"$(_DISC_METHODS[method])\" )"]
    if method === :regularized
        push!(parts, "Regularization Lambda( $(get(opts, :lambda, 0.0)) )")
        push!(parts, "Regularization Gamma( $(get(opts, :gamma, 0.0)) )")
    end
    priors = get(opts, :priors, :equal)
    priors === :proportional && push!(parts, "Proportional to Occurrence( 1 )")
    priors isa AbstractVector && push!(parts, "Specify Priors( " * join(priors, ", ") * " )")
    get(opts, :show_classification_counts, true) || push!(parts, "Show Classification Counts( 0 )")
    get(opts, :canonical_details, true) || push!(parts, "Show Canonical Details( 0 )")
    get(opts, :discriminant_scores, false) && push!(parts, "Discriminant Scores( 1 )")
    get(opts, :show_distances, false) && push!(parts, "Show Distances to Each Group( 1 )")
    get(opts, :show_probabilities, false) && push!(parts, "Show Probabilities to Each Group( 1 )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

function _run(::Val{:Discriminant}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.x) == 1 || throw(ArgumentError(
        "Discriminant needs exactly one X column (the classification column)."))
    _roles_head(length(roles.y), "Discriminant")
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    x = roles.x[1]
    ys = roles.y
    root = _mv_by_root("Discriminant Analysis", dt, roles, sub -> _discriminant_kids(sub, x, ys, opts))
    statements = [string("Discriminant( ", join(_discriminant_parts(x, ys, roles, opts), ", "), " );")]
    return AnalysisReport(:Discriminant, Dict(:X => roles.x, :Y => ys, :By => roles.by), root;
                          script = statements)
end

# Hierarchical Cluster ---------------------------------------------------------

const _HC_METHODS = Dict(:ward => "Ward", :average => "Average", :centroid => "Centroid",
                         :single => "Single", :complete => "Complete")

function _hclust_kids(dt::DataTable, ys::Vector{Symbol}, opts::Dict{Symbol,Any})
    method = get(opts, :method, :ward)
    haskey(_HC_METHODS, method) ||
        throw(ArgumentError("method must be :ward, :average, :centroid, :single or :complete."))
    k = get(opts, :nclusters, nothing)
    k === nothing && throw(ArgumentError("Hierarchical Cluster needs options[:nclusters] (Number of Clusters)."))
    std_data = get(opts, :standardize, true)
    hc = JDoEStats.hierarchical_cluster(dt, ys; method = method, nclusters = Int(k), standardize = std_data)
    label = get(opts, :label, nothing)
    labelcol = label === nothing ? nothing : Symbol(label)
    labels = labelcol === nothing ? nothing : [string(v) for v in column(dt, labelcol).data[hc.rows]]
    hist = JDoEStats.clustering_history(hc; labels = labels)
    hrows = Any[Any[hist.nclusters[s], hist.distance[s], hist.leader[s], hist.joiner[s]]
                for s in eachindex(hist.distance)]
    crows = Any[Any[c, hc.counts[c], Any[_val(hc.means[c, j]) for j in eachindex(hc.names)]...]
                for c in 1:hc.nclusters]
    return ReportNode[
        TextNode("Method = $(_HC_METHODS[method])"),
        TextNode(std_data ? "Standardize Data: Yes" : "Standardize Data: No"),
        PlotNode(PlotSpec(:dendrogram;
            data = Dict("merges" => hc.merges, "heights" => hc.heights, "rows" => hc.rows,
                        "labels" => labels === nothing ? [string(r) for r in hc.rows] : labels),
            options = Dict("nclusters" => hc.nclusters, "standardized" => std_data,
                           "scale" => get(opts, :dendrogram_scale, "Distance Scale")))),
        OutlineNode("Clustering History",
                    TableNode(["Number of Clusters", "Distance", "Leader", "Joiner"], hrows)),
        OutlineNode("Cluster Summary",
                    TableNode(vcat(["Cluster", "Count"], String.(hc.names)), crows;
                              meta = Dict("assignment" => hc.assignment, "rows" => hc.rows))),
    ]
end

function _hclust_parts(ys, roles, opts)
    method = get(opts, :method, :ward)
    parts = String[_role_call(:Y, ys)]
    label = get(opts, :label, nothing)
    label === nothing || push!(parts, "Label( :$(Symbol(label)) )")
    push!(parts, "Method( \"$(_HC_METHODS[method])\" )")
    push!(parts, "Standardize Data( $(get(opts, :standardize, true) ? 1 : 0) )")
    haskey(opts, :nclusters) && push!(parts, "Number of Clusters( $(Int(opts[:nclusters])) )")
    push!(parts, "Dendrogram Scale( \"$(get(opts, :dendrogram_scale, "Distance Scale"))\" )")
    push!(parts, "Cluster Summary( 1 )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

function _run(::Val{:HierarchicalCluster}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    ys = isempty(roles.y) ? JDoEData.numeric_columns(dt) : roles.y
    _roles_head(length(ys), "Hierarchical Cluster")
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    root = _mv_by_root("Hierarchical Clustering", dt, roles, sub -> _hclust_kids(sub, ys, opts))
    statements = [string("Hierarchical Cluster( ", join(_hclust_parts(ys, roles, opts), ", "), " );")]
    return AnalysisReport(:HierarchicalCluster, Dict(:Y => ys, :By => roles.by), root; script = statements)
end

# K Means Cluster --------------------------------------------------------------

function _kmeans_kids(dt::DataTable, ys::Vector{Symbol}, opts::Dict{Symbol,Any})
    k = get(opts, :nclusters, nothing)
    k === nothing && throw(ArgumentError("K Means Cluster needs options[:nclusters] (Number of Clusters)."))
    std_data = get(opts, :standardize, true)
    km = JDoEStats.kmeans_cluster(dt, ys; nclusters = Int(k), standardize = std_data,
                                  seed = get(opts, :seed, nothing), starts = Int(get(opts, :starts, 10)))
    kids = ReportNode[
        TextNode("Number of Clusters: $(km.nclusters)"),
        TextNode(std_data ? "Standardize Data: Yes" : "Standardize Data: No"),
        OutlineNode("Cluster Summary", TableNode(["Cluster", "Count"],
                    Any[Any[c, km.counts[c]] for c in 1:km.nclusters];
                    meta = Dict("assignment" => km.assignment, "rows" => km.rows,
                                "within_ss" => km.within_ss))),
        OutlineNode("Cluster Means", TableNode(vcat(["Cluster"], String.(km.names)),
                    Any[Any[c, Any[_val(km.means[c, j]) for j in eachindex(km.names)]...]
                        for c in 1:km.nclusters])),
        OutlineNode("Cluster Standard Deviations", TableNode(vcat(["Cluster"], String.(km.names)),
                    Any[Any[c, Any[_val(km.stds[c, j]) for j in eachindex(km.names)]...]
                        for c in 1:km.nclusters])),
    ]
    if length(ys) >= 2
        pc = JDoEStats.principal_components(dt, ys; on = std_data ? :correlations : :covariances)
        push!(kids, PlotNode(PlotSpec(:cluster_biplot;
            data = Dict("scores" => pc.scores[:, 1:2], "clusters" => km.assignment, "rows" => pc.rows))))
    end
    return kids
end

function _kmeans_parts(ys, roles, opts)
    parts = String[_role_call(:Y, ys)]
    push!(parts, "Standardize Data( $(get(opts, :standardize, true) ? 1 : 0) )")
    haskey(opts, :nclusters) && push!(parts, "Number of Clusters( $(Int(opts[:nclusters])) )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

function _run(::Val{:KMeansCluster}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    ys = isempty(roles.y) ? JDoEData.numeric_columns(dt) : roles.y
    _roles_head(length(ys), "K Means Cluster")
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    root = _mv_by_root("K Means Cluster", dt, roles, sub -> _kmeans_kids(sub, ys, opts))
    statements = [string("K Means Cluster( ", join(_kmeans_parts(ys, roles, opts), ", "), " );")]
    return AnalysisReport(:KMeansCluster, Dict(:Y => ys, :By => roles.by), root; script = statements)
end

# Partial Least Squares --------------------------------------------------------

const _PLS_METHODS = Dict(:nipals => "NIPALS", :simpls => "SIMPLS")

function _pls_kids(dt::DataTable, ys::Vector{Symbol}, xs::Vector{Symbol}, opts::Dict{Symbol,Any})
    method = get(opts, :method, :nipals)
    haskey(_PLS_METHODS, method) || throw(ArgumentError("method must be :nipals or :simpls."))
    validation = get(opts, :validation, :kfold)
    validation in (:kfold, :loo, :none) || throw(ArgumentError("validation must be :kfold, :loo or :none."))
    folds = Int(get(opts, :folds, 7))
    res = JDoEStats.partial_least_squares(dt, ys, xs; nfactors = get(opts, :nfactors, nothing),
                                          method = method, validation = validation, folds = folds,
                                          seed = get(opts, :seed, nothing), scale = get(opts, :scale, true))
    A = res.nfactors
    cumx = cumsum(res.x_percent)
    cumy = cumsum(res.y_percent)
    vtext = validation === :kfold ? "KFold( $folds )" :
            validation === :loo ? "Leave-One-Out" : "None"
    kids = ReportNode[TextNode("Validation Method: $vtext")]
    push!(kids, OutlineNode("Model Comparison Summary",
        TableNode(["Method", "Number of Factors", "Percent Variation Explained for Cumulative X",
                   "Percent Variation Explained for Cumulative Y", "Number of VIP > 0.8"],
                  Any[Any[_PLS_METHODS[method], A, cumx[end], cumy[end], count(>(0.8), res.vip)]])))
    fitkids = ReportNode[]
    if !isempty(res.root_mean_press)
        rmp = res.root_mean_press
        push!(fitkids, PlotNode(PlotSpec(:root_mean_press_plot;
            data = Dict("factors" => collect(1:length(rmp)), "values" => rmp))))
        push!(fitkids, TableNode(["Number of Factors", "Root Mean PRESS"],
                                 Any[Any[a, rmp[a]] for a in eachindex(rmp)]))
        push!(fitkids, TextNode("The minimum root mean PRESS is $(round(minimum(rmp); digits = 6)) and " *
                                "the minimizing number of factors is $(argmin(rmp))."))
    end
    push!(fitkids, OutlineNode("Percent Variation Explained",
        TableNode(["Number of Factors", "X Effects", "Cumulative X", "Y Responses", "Cumulative Y"],
                  Any[Any[a, res.x_percent[a], cumx[a], res.y_percent[a], cumy[a]] for a in 1:A])))
    push!(fitkids, OutlineNode("Variable Importance Plot", ReportNode[
        PlotNode(PlotSpec(:vip_plot; data = Dict("predictors" => String.(res.predictors), "vip" => res.vip))),
        TableNode(["X Effects", "VIP"],
                  Any[Any[String(res.predictors[j]), res.vip[j]] for j in eachindex(res.predictors)])]))
    crow = Any[Any["Intercept", Any[_val(res.intercept[q]) for q in eachindex(res.responses)]...]]
    append!(crow, [Any[String(res.predictors[j]), Any[res.coefficients[j, q] for q in eachindex(res.responses)]...]
                   for j in eachindex(res.predictors)])
    push!(fitkids, OutlineNode("Model Coefficients for Original Data",
        TableNode(vcat(["X Effects"], String.(res.responses)), crow)))
    if get(opts, :loadings, false)
        fac = ["Factor$a" for a in 1:A]
        push!(fitkids, OutlineNode("X Loadings", _mv_matrix_table(res.predictors, res.x_loadings, fac)))
        push!(fitkids, OutlineNode("Y Loadings", _mv_matrix_table(res.responses, res.y_loadings, fac)))
    end
    if get(opts, :x_scores, false)
        fac = ["Factor$a" for a in 1:A]
        push!(fitkids, OutlineNode("X Scores", TableNode(vcat(["Row"], fac),
            Any[Any[res.rows[i], Any[_val(res.x_scores[i, a]) for a in 1:A]...] for i in 1:res.n])))
    end
    push!(kids, OutlineNode("$(_PLS_METHODS[method]) Fit with $A Factors", fitkids))
    return kids
end

function _pls_parts(ys, xs, roles, opts)
    parts = String[_role_call(:Y, ys), _role_call(:X, xs)]
    validation = get(opts, :validation, :kfold)
    validation === :kfold && push!(parts, "Validation Method( KFold( $(Int(get(opts, :folds, 7))) ) )")
    validation === :loo && push!(parts, "Validation Method( Leave-One-Out )")
    fparts = String["Method( $(_PLS_METHODS[get(opts, :method, :nipals)]) )"]
    haskey(opts, :nfactors) && push!(fparts, "Number of Factors( $(Int(opts[:nfactors])) )")
    get(opts, :scale, true) || push!(fparts, "No Scale( 1 )")
    push!(parts, "Fit( " * join(fparts, ", ") * " )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

function _run(::Val{:PartialLeastSquares}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    _roles_head(length(roles.y), "Partial Least Squares responses")
    _roles_head(length(roles.x), "Partial Least Squares predictors")
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    ys, xs = roles.y, roles.x
    root = _mv_by_root("Partial Least Squares", dt, roles, sub -> _pls_kids(sub, ys, xs, opts))
    statements = [string("Partial Least Squares( ", join(_pls_parts(ys, xs, roles, opts), ", "), " );")]
    return AnalysisReport(:PartialLeastSquares, Dict(:Y => ys, :X => xs, :By => roles.by), root;
                          script = statements)
end
