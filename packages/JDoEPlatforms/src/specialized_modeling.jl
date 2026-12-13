# ---------------------------------------------------------------------------
# Specialized modeling, text, MDS & latent-class platforms:
#   :TextExplorer, :Nonlinear, :GaussianProcess, :TimeSeriesForecast,
#   :MultidimensionalScaling, :LatentClassAnalysis.
# ---------------------------------------------------------------------------

const _STOPWORDS = Set((
    "the", "and", "for", "that", "with", "this", "from", "are", "was", "were",
    "have", "has", "had", "not", "but", "you", "your", "can", "will", "all",
    "one", "our", "out", "about", "into", "over", "than", "then", "them", "they",
    "their", "there", "these", "those", "been", "being", "also", "just", "very",
))

# 1. Text Explorer ------------------------------------------------------------

function _run(::Val{:TextExplorer}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Text Explorer requires at least one text Y column."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        term_cnt = Dict{String,Int}()
        doc_cnt = Dict{String,Int}()
        n_docs = 0; total_tokens = 0
        for y in roles.y
            for raw in column(sub, y).data
                ismissing(raw) && continue
                txt = lowercase(string(raw))
                n_docs += 1
                seen = Set{String}()
                for m in eachmatch(r"[a-zA-Z0-9\p{Han}_]{2,}", txt)
                    w = m.match
                    w in _STOPWORDS && continue
                    total_tokens += 1
                    term_cnt[w] = get(term_cnt, w, 0) + 1
                    if !(w in seen)
                        push!(seen, w)
                        doc_cnt[w] = get(doc_cnt, w, 0) + 1
                    end
                end
            end
        end
        isempty(term_cnt) && throw(ArgumentError("Text Explorer found no tokens in the selected text column(s)."))
        ranked = sort(collect(term_cnt); by = kv -> (-kv[2], kv[1]))
        top = ranked[1:min(end, 30)]
        rows = Any[Any[w, c, doc_cnt[w], c * log((n_docs + 1.0) / (doc_cnt[w] + 1.0) + 1.0)] for (w, c) in top]
        top_plot = top[1:min(end, 15)]
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => String[kv[1] for kv in top_plot], "counts" => Float64[kv[2] for kv in top_plot]),
            options = Dict("column" => "Top Term Frequencies")))
        summary = TableNode(["Statistic", "Value"], Any[
            Any["Documents", n_docs], Any["Total Tokens", total_tokens], Any["Unique Terms", length(term_cnt)],
        ])
        kids = ReportNode[plot, OutlineNode("Corpus Summary", summary),
                          OutlineNode("Term List (Top $(length(top)))", TableNode(["Term", "Count", "Cases", "TF-IDF"], rows))]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Text Explorer " * suffix, kids))
    end
    return AnalysisReport(:TextExplorer, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Text Explorer", children);
                          script = [string("Text Explorer( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 2. Nonlinear (delegates to JDoEStats.fit_nonlinear_models via Optim) --------

function _run(::Val{:Nonlinear}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Nonlinear requires one continuous Y and one continuous X column."))
    (_is_continuous(dt, roles.y[1]) && _is_continuous(dt, roles.x[1])) ||
        throw(ArgumentError("Nonlinear requires continuous numeric X and Y columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        keep = _graph_finite_rows(sub, [roles.x[1], roles.y[1]])
        length(keep) >= 4 || throw(ArgumentError("Nonlinear requires at least 4 complete rows."))
        x = Float64[Float64(column(sub, roles.x[1]).data[i]) for i in keep]
        y = Float64[Float64(column(sub, roles.y[1]).data[i]) for i in keep]
        models = JDoEStats.fit_nonlinear_models(x, y)
        gx = collect(range(minimum(x), maximum(x); length = 100))
        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict("x" => x, "y" => y, "gx" => gx,
                        "curve_names" => String[m.name for m in models],
                        "curves" => Vector{Float64}[Float64[m.pred(t) for t in gx] for m in models]),
            options = Dict("xlabel" => String(roles.x[1]), "ylabel" => String(roles.y[1]),
                           "title" => "Nonlinear Fit: $(roles.y[1]) by $(roles.x[1])")))
        comp = TableNode(["Model", "AICc", "SSE", "RMSE", "R-Square"],
                         Any[Any[m.name, m.m.aicc, m.m.sse, m.m.rmse, _val(m.m.r2)] for m in models])
        best = models[1]
        p_tab = TableNode(["Parameter", "Estimate"], Any[Any[k, v] for (k, v) in best.params])
        kids = ReportNode[plot, OutlineNode("Model Comparison", comp), OutlineNode("Best Fit: $(best.name)", p_tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Nonlinear " * suffix, kids))
    end
    return AnalysisReport(:Nonlinear, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Nonlinear", children);
                          script = [string("Nonlinear( ", join(roles_script(roles), ", "), " );")])
end

# 3. Gaussian Process ---------------------------------------------------------

function _run(::Val{:GaussianProcess}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Gaussian Process requires one continuous Y and at least one continuous X column."))
    all(c -> _is_continuous(dt, c), vcat(roles.y, roles.x)) ||
        throw(ArgumentError("Gaussian Process requires continuous numeric columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.gaussian_process_fit(sub, roles.y[1], roles.x)
        plot = PlotNode(PlotSpec(:actual_by_predicted;
            data = Dict("fitted" => res.fitted, "actual" => res.actual, "rows" => res.rows),
            options = Dict("y" => String(roles.y[1]))))
        mod_tab = TableNode(["Column", "Theta", "Relative Sensitivity"],
                            Any[Any[res.names[j], res.theta[j], res.sensitivity[j]] for j in eachindex(res.names)])
        fit_tab = TableNode(["Statistic", "Value"], Any[
            Any["Observations (N)", res.n], Any["Mean (μ)", res.mu], Any["Sigma²", res.sigma2],
            Any["Nugget", res.nugget], Any["-2LogLikelihood", res.neg2loglik],
            Any["LOO RSquare", _val(res.rsquare)], Any["LOO RMSE", res.rmse],
        ])
        kids = ReportNode[plot, OutlineNode("Model Report", fit_tab), OutlineNode("Theta & Sensitivity", mod_tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Gaussian Process " * suffix, kids))
    end
    return AnalysisReport(:GaussianProcess, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Gaussian Process", children);
                          script = [string("Gaussian Process( ", join(roles_script(roles), ", "), " );")])
end

# 4. Time Series Forecast -----------------------------------------------------

function _run(::Val{:TimeSeriesForecast}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) == 1 || throw(ArgumentError("Time Series Forecast requires one continuous Y column."))
    _is_continuous(dt, roles.y[1]) || throw(ArgumentError("Time Series Forecast Y column must be continuous numeric."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    horizon = Int(get(opts, :horizon, 10))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        y = Float64[Float64(v) for v in column(sub, roles.y[1]).data if v isa Real && isfinite(v)]
        res = JDoEStats.holt_forecast(y; horizon = horizon)
        n = length(y)
        plot = PlotNode(PlotSpec(:time_series_plot;
            data = Dict("t" => collect(1.0:n), "y" => y,
                        "ft" => collect(Float64(n + 1):Float64(n + horizon)),
                        "fy" => res.forecast),
            options = Dict("ylabel" => String(roles.y[1]),
                           "title" => "Forecast ($(res.best.name)): $(roles.y[1])")))
        comp = TableNode(["Model", "AICc", "RMSE", "SSE"],
                         Any[Any[m.name, m.aicc, m.rmse, m.sse] for m in res.comparison])
        fc_tab = TableNode(["Step", "Forecast", "Lower 95%", "Upper 95%"],
                           Any[Any[n + h, res.forecast[h], res.lower[h], res.upper[h]] for h in 1:horizon])
        kids = ReportNode[plot, OutlineNode("Model Comparison", comp),
                          OutlineNode("Best Model Forecast: $(res.best.name)", fc_tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Time Series Forecast " * suffix, kids))
    end
    return AnalysisReport(:TimeSeriesForecast, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Time Series Forecast", children);
                          script = [string("Time Series Forecast( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 5. Multidimensional Scaling (MDS) -------------------------------------------

function _run(::Val{:MultidimensionalScaling}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 2 || throw(ArgumentError("Multidimensional Scaling requires at least two continuous Y columns."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Multidimensional Scaling requires continuous numeric columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.mds_fit(sub, roles.y; dims = 2)
        plot = PlotNode(PlotSpec(:score_plot;
            data = Dict("scores" => res.coordinates),
            options = Dict("columns" => ["Dim 1", "Dim 2"])))
        diag = TableNode(["Statistic", "Value"], Any[
            Any["Objects (N)", res.n], Any["Dimensions", res.dims],
            Any["Kruskal Stress-1", res.stress], Any["RSquare", _val(res.rsquare)],
        ])
        coords = TableNode(["Row", "Dim 1", "Dim 2"],
                           Any[Any[res.rows[i], res.coordinates[i, 1], res.dims >= 2 ? res.coordinates[i, 2] : 0.0]
                               for i in 1:min(res.n, 100)])
        kids = ReportNode[plot, OutlineNode("Diagnostics", diag), OutlineNode("MDS Coordinates", coords)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("MDS " * suffix, kids))
    end
    return AnalysisReport(:MultidimensionalScaling, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Multidimensional Scaling", children);
                          script = [string("Multidimensional Scaling( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 6. Latent Class Analysis ----------------------------------------------------

function _run(::Val{:LatentClassAnalysis}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 2 || throw(ArgumentError("Latent Class Analysis requires at least two categorical Y columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    k = Int(get(opts, :nclusters, get(opts, :k, 2)))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.latent_class_fit(sub, roles.y; k = k)
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => String["Cluster $c" for c in 1:res.k], "counts" => Float64.(res.proportions)),
            options = Dict("column" => "Latent Class Proportions")))
        fit_tab = TableNode(["Statistic", "Value"], Any[
            Any["Clusters (K)", res.k], Any["Complete Cases (N)", res.n],
            Any["-2LogLikelihood", -2 * res.loglik], Any["AICc", res.aicc], Any["BIC", res.bic],
        ])
        size_tab = TableNode(["Cluster", "Assigned Count", "Estimated Proportion"],
                             Any[Any["Cluster $c", count(==(c), res.assignments), res.proportions[c]] for c in 1:res.k])
        kids = ReportNode[plot, OutlineNode("Model Fit", fit_tab), OutlineNode("Cluster Sizes", size_tab)]
        for (j, var) in enumerate(res.variables)
            lvls = res.levels[j]
            prows = Any[vcat(Any["Cluster $c"], Any[res.probs[j][c, l] for l in eachindex(lvls)]) for c in 1:res.k]
            push!(kids, OutlineNode("Conditional Probabilities: $(var)", TableNode(vcat(["Cluster"], lvls), prows)))
        end
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Latent Class Analysis " * suffix, kids))
    end
    return AnalysisReport(:LatentClassAnalysis, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Latent Class Analysis", children);
                          script = [string("Latent Class Analysis( ", join(roles_script(roles; include_x = false), ", "), ", Number of Clusters( $k ) );")])
end
