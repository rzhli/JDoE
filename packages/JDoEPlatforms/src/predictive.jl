# ---------------------------------------------------------------------------
# Predictive Modeling, Screening (Association), Multivariate Embedding &
# Consumer Research platforms (8 platforms):
#   :Neural, :NaiveBayes, :ModelComparison, :AssociationAnalysis,
#   :MultivariateEmbedding, :Choice, :MaxDiff, :MultipleFactorAnalysis.
# ---------------------------------------------------------------------------

function _run(::Val{:Neural}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Neural requires one Y column and at least one numeric X predictor."))
    all(c -> _is_continuous(dt, c), roles.x) || throw(ArgumentError("Neural X predictors must be continuous numeric."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    h = Int(get(opts, :hidden, 3))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.neural_fit(sub, roles.y[1], roles.x; hidden = h)
        if !res.categorical
            plot = PlotNode(PlotSpec(:actual_by_predicted;
                data = Dict("fitted" => res.fitted, "actual" => res.actual, "rows" => res.rows),
                options = Dict("y" => String(roles.y[1]))))
            tab = TableNode(["Measure", "Value"], Any[
                Any["Hidden TanH Nodes", res.hidden], Any["Observations (N)", res.n],
                Any["RSquare", _val(res.rsquare)], Any["RASE (RMSE)", res.rmse],
                Any["Mean Abs Dev", res.mad], Any["SSE", res.sse],
            ])
            kids = ReportNode[plot, OutlineNode("Model NTanH($(res.hidden))", tab)]
        else
            accs = Float64[sum(res.confusion[c, :]) > 0 ? res.confusion[c, c] / sum(res.confusion[c, :]) : 0.0 for c in eachindex(res.classes)]
            plot = PlotNode(PlotSpec(:bar_chart;
                data = Dict("levels" => res.classes, "counts" => accs),
                options = Dict("column" => "Per-Class Accuracy")))
            tab = TableNode(["Measure", "Value"], Any[
                Any["Hidden TanH Nodes", res.hidden], Any["Observations (N)", res.n],
                Any["Accuracy", res.accuracy], Any["Misclassification Rate", res.misclassification],
            ])
            crows = Any[vcat(Any[res.classes[i]], Any[res.confusion[i, j] for j in eachindex(res.classes)]) for i in eachindex(res.classes)]
            kids = ReportNode[plot, OutlineNode("Model NTanH($(res.hidden))", tab),
                              OutlineNode("Confusion Matrix", TableNode(vcat(["Actual \\ Pred"], res.classes), crows))]
        end
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Neural " * suffix, kids))
    end
    return AnalysisReport(:Neural, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Neural", children);
                          script = [string("Neural( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:NaiveBayes}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Naive Bayes requires one categorical Y column and at least one X predictor."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.naive_bayes_fit(sub, roles.y[1], roles.x)
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => res.classes, "counts" => res.priors),
            options = Dict("column" => "Class Prior Probabilities")))
        sum_tab = TableNode(["Measure", "Value"], Any[
            Any["Observations (N)", res.n], Any["Classes", length(res.classes)],
            Any["Accuracy", res.accuracy], Any["Misclassification Rate", res.misclassification],
        ])
        crows = Any[vcat(Any[res.classes[i]], Any[res.confusion[i, j] for j in eachindex(res.classes)]) for i in eachindex(res.classes)]
        kids = ReportNode[plot, OutlineNode("Fit Details", sum_tab),
                          OutlineNode("Confusion Matrix", TableNode(vcat(["Actual \\ Pred"], res.classes), crows))]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Naive Bayes " * suffix, kids))
    end
    return AnalysisReport(:NaiveBayes, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Naive Bayes", children);
                          script = [string("Naive Bayes( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:ModelComparison}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Model Comparison requires one actual Y column and at least one predicted X column."))
    y_col = roles.y[1]
    is_num = _is_continuous(dt, y_col)
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        rows = Any[]; metric_vals = Float64[]; names = String[]
        for x in roles.x
            if is_num
                keep = _graph_finite_rows(sub, [y_col, x])
                length(keep) >= 2 || continue
                ya = Float64[Float64(column(sub, y_col).data[i]) for i in keep]
                yp = Float64[Float64(column(sub, x).data[i]) for i in keep]
                mc = JDoEStats.model_comparison_metrics(ya, yp)
                push!(rows, Any[String(x), length(keep), _val(mc.r2), mc.rmse, mc.mae])
                push!(names, String(x)); push!(metric_vals, isfinite(mc.r2) ? mc.r2 : 0.0)
            else
                keep = [i for i in 1:n_rows(sub) if !ismissing(column(sub, y_col).data[i]) && !ismissing(column(sub, x).data[i])]
                isempty(keep) && continue
                acc = count(i -> string(column(sub, y_col).data[i]) == string(column(sub, x).data[i]), keep) / length(keep)
                push!(rows, Any[String(x), length(keep), acc, 1.0 - acc])
                push!(names, String(x)); push!(metric_vals, acc)
            end
        end
        isempty(rows) && throw(ArgumentError("No valid rows found for Model Comparison."))
        hdr = is_num ? ["Predictor", "N", "RSquare", "RASE (RMSE)", "AAE (MAE)"] : ["Predictor", "N", "Accuracy", "Misclassification Rate"]
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => names, "counts" => metric_vals),
            options = Dict("column" => is_num ? "Model RSquare" : "Model Accuracy")))
        kids = ReportNode[plot, OutlineNode("Measures of Fit for $(y_col)", TableNode(hdr, rows))]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Model Comparison " * suffix, kids))
    end
    return AnalysisReport(:ModelComparison, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Model Comparison", children);
                          script = [string("Model Comparison( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:AssociationAnalysis}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Association Analysis requires one Item (Y) column and one Transaction ID (X) column."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.apriori_rules(sub, roles.y[1], roles.x[1])
        top = res.rules[1:min(end, 25)]
        rule_rows = Any[Any[r.condition, r.consequent, r.count, r.support, r.confidence, r.lift] for r in top]
        top_plot = top[1:min(end, 12)]
        plot = if !isempty(top_plot)
            PlotNode(PlotSpec(:bar_chart;
                data = Dict("levels" => String["$(r.condition) => $(r.consequent)" for r in top_plot],
                            "counts" => Float64[r.lift for r in top_plot]),
                options = Dict("column" => "Top Rule Lift")))
        else
            PlotNode(PlotSpec(:bar_chart;
                data = Dict("levels" => String[f.item for f in res.frequent_items[1:min(end, 12)]],
                            "counts" => Float64[f.support for f in res.frequent_items[1:min(end, 12)]]),
                options = Dict("column" => "Frequent Item Support")))
        end
        kids = ReportNode[
            plot,
            TextNode("Transactions: $(res.n_transactions)   Distinct Items: $(res.n_items)   Rules Found: $(length(res.rules))"),
            OutlineNode("Rules", TableNode(["Condition", "Consequent", "Count", "Support", "Confidence", "Lift"], rule_rows)),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Association Analysis " * suffix, kids))
    end
    return AnalysisReport(:AssociationAnalysis, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Association Analysis", children);
                          script = [string("Association Analysis( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:MultivariateEmbedding}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 2 || throw(ArgumentError("Multivariate Embedding requires at least two continuous Y columns."))
    all(c -> _is_continuous(dt, c), roles.y) || throw(ArgumentError("Multivariate Embedding requires continuous numeric columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.nonlinear_embedding(sub, roles.y; dims = 2)
        plot = PlotNode(PlotSpec(:score_plot;
            data = Dict("scores" => res.coordinates),
            options = Dict("columns" => ["Embed 1", "Embed 2"])))
        diag = TableNode(["Statistic", "Value"], Any[
            Any["Method", "Sammon / Nonlinear 2D Embedding (PCA-initialized L-BFGS)"],
            Any["Observations (N)", res.n], Any["Sammon Stress", res.stress],
        ])
        coords = TableNode(["Row", "Embed 1", "Embed 2"],
                           Any[Any[res.rows[i], res.coordinates[i, 1], res.dims >= 2 ? res.coordinates[i, 2] : 0.0]
                               for i in 1:min(res.n, 100)])
        kids = ReportNode[plot, OutlineNode("Embedding Summary", diag), OutlineNode("Coordinates", coords)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Multivariate Embedding " * suffix, kids))
    end
    return AnalysisReport(:MultivariateEmbedding, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Multivariate Embedding", children);
                          script = [string("Multivariate Embedding( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:Choice}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true)
    (length(roles.y) == 1 && !isempty(roles.x) && length(roles.group) == 1) ||
        throw(ArgumentError("Choice requires one Response (Y), at least one Attribute (X), and one Choice Set (Group) column."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.choice_logit_fit(sub, roles.y[1], roles.x, roles.group[1])
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => res.names, "counts" => res.estimate),
            options = Dict("column" => "Estimated Attribute Utilities")))
        tab = TableNode(["Term", "Estimate", "Std Error", "Wald ChiSquare", "Prob > ChiSq"],
                        Any[Any[res.names[j], res.estimate[j], res.stderr[j], res.wald_chisq[j], _val(res.p_value[j])]
                            for j in eachindex(res.names)])
        kids = ReportNode[plot, TextNode("Choice Sets: $(res.n_sets)   -2LogLikelihood: $(round(res.neg2loglik; digits=4))"),
                          OutlineNode("Parameter Estimates", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Choice " * suffix, kids))
    end
    return AnalysisReport(:Choice, Dict(:Y => roles.y, :X => roles.x, :Group => roles.group, :By => roles.by),
                          OutlineNode("Choice", children);
                          script = [string("Choice( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:MaxDiff}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("MaxDiff requires one Choice score (Y: +1 Best / -1 Worst) and one Item (X) column."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.maxdiff_fit(sub, roles.y[1], roles.x[1])
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => res.items, "counts" => 100.0 .* res.share),
            options = Dict("column" => "Preference Share (%)")))
        tab = TableNode(["Item", "Utility", "Share (%)", "Best-Worst Score", "Best", "Worst", "Shown"],
                        Any[Any[res.items[j], res.utility[j], 100.0 * res.share[j], res.bw_score[j],
                                res.best_count[j], res.worst_count[j], res.shown_count[j]]
                            for j in eachindex(res.items)])
        kids = ReportNode[plot, OutlineNode("MaxDiff Results", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("MaxDiff " * suffix, kids))
    end
    return AnalysisReport(:MaxDiff, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("MaxDiff", children);
                          script = [string("MaxDiff( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:MultipleFactorAnalysis}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 2 || throw(ArgumentError("Multiple Factor Analysis requires at least two continuous Y columns."))
    all(c -> _is_continuous(dt, c), roles.y) || throw(ArgumentError("Multiple Factor Analysis requires continuous numeric columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.mfa_fit(sub, roles.y)
        plot = PlotNode(PlotSpec(:score_plot;
            data = Dict("scores" => res.scores),
            options = Dict("columns" => ["Dim 1", "Dim 2"])))
        btab = TableNode(["Block", "Columns", "1st Singular Value", "Block Weight"],
                         Any[Any[b.block, b.columns, b.first_sv, b.weight] for b in res.blocks])
        etab = TableNode(["Dimension", "Eigenvalue", "% Variance"],
                         Any[Any["Dim $i", res.eigenvalues[i], res.pct_var[i]] for i in eachindex(res.eigenvalues)])
        kids = ReportNode[plot, OutlineNode("Block Weights", btab), OutlineNode("Eigenvalues", etab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Multiple Factor Analysis " * suffix, kids))
    end
    return AnalysisReport(:MultipleFactorAnalysis, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Multiple Factor Analysis", children);
                          script = [string("Multiple Factor Analysis( ", join(roles_script(roles; include_x = false), ", "), " );")])
end
