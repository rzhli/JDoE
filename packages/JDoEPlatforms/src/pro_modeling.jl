# ---------------------------------------------------------------------------
# Pro Predictive Modeling & Bayesian Optimization platforms (8 platforms):
#   :BootstrapForest, :BoostedTree, :KNearestNeighbors, :SupportVectorMachines,
#   :ModelScreening, :MakeValidationColumn, :FormulaDepot, :BayesianOptimization.
# ---------------------------------------------------------------------------

function _pro_fit_nodes(title::String, res, y_name::String)
    if !res.categorical
        plot = PlotNode(PlotSpec(:actual_by_predicted;
            data = Dict("fitted" => res.fitted, "actual" => res.actual, "rows" => res.rows),
            options = Dict("y" => y_name)))
        tab = TableNode(["Measure", "Value"], Any[
            Any["Observations (N)", res.n], Any["RSquare", _val(res.rsquare)],
            Any["RASE (RMSE)", res.rmse], Any["Mean Abs Dev", res.mae],
        ])
        return ReportNode[plot, OutlineNode("$title Summary", tab)]
    else
        accs = Float64[sum(res.confusion[c, :]) > 0 ? res.confusion[c, c] / sum(res.confusion[c, :]) : 0.0 for c in eachindex(res.classes)]
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => res.classes, "counts" => accs),
            options = Dict("column" => "$title Per-Class Accuracy")))
        tab = TableNode(["Measure", "Value"], Any[
            Any["Observations (N)", res.n], Any["Accuracy", res.accuracy],
            Any["Misclassification Rate", res.misclassification],
        ])
        crows = Any[vcat(Any[res.classes[i]], Any[res.confusion[i, j] for j in eachindex(res.classes)]) for i in eachindex(res.classes)]
        return ReportNode[plot, OutlineNode("$title Summary", tab),
                          OutlineNode("Confusion Matrix", TableNode(vcat(["Actual \\ Pred"], res.classes), crows))]
    end
end

function _run(::Val{:BootstrapForest}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Bootstrap Forest requires one Y and at least one X column."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    nt = Int(get(opts, :n_trees, 25))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.bootstrap_forest_fit(sub, roles.y[1], roles.x; n_trees = nt)
        kids = _pro_fit_nodes("Bootstrap Forest ($(res.n_trees) trees)", res, String(roles.y[1]))
        if !isempty(res.contributions)
            tot = max(sum(kv[2] for kv in res.contributions), 1e-12)
            push!(kids, OutlineNode("Column Contributions", TableNode(["Term", "Sum of Squares / G²", "Portion"],
                Any[Any[String(k), v, v / tot] for (k, v) in res.contributions])))
        end
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Bootstrap Forest " * suffix, kids))
    end
    return AnalysisReport(:BootstrapForest, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Bootstrap Forest", children);
                          script = [string("Bootstrap Forest( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:BoostedTree}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Boosted Tree requires one Y and at least one X column."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    nl = Int(get(opts, :n_layers, 30))
    lr = Float64(get(opts, :learning_rate, 0.1))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.boosted_tree_fit(sub, roles.y[1], roles.x; n_layers = nl, learning_rate = lr)
        kids = _pro_fit_nodes("Boosted Tree ($(res.n_layers) layers, η=$(res.learning_rate))", res, String(roles.y[1]))
        if !isempty(res.contributions)
            tot = max(sum(kv[2] for kv in res.contributions), 1e-12)
            push!(kids, OutlineNode("Column Contributions", TableNode(["Term", "Importance", "Portion"],
                Any[Any[String(k), v, v / tot] for (k, v) in res.contributions])))
        end
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Boosted Tree " * suffix, kids))
    end
    return AnalysisReport(:BoostedTree, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Boosted Tree", children);
                          script = [string("Boosted Tree( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:KNearestNeighbors}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("K Nearest Neighbors requires one Y and at least one continuous X column."))
    all(c -> _is_continuous(dt, c), roles.x) || throw(ArgumentError("KNN X predictors must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.knn_fit(sub, roles.y[1], roles.x)
        kids = _pro_fit_nodes("KNN (Best K = $(res.best_k))", res, String(roles.y[1]))
        ktab = if !res.categorical
            TableNode(["K", "LOO RSquare", "LOO RMSE"], Any[Any[r.k, _val(r.rsquare), r.rmse] for r in res.k_table])
        else
            TableNode(["K", "LOO Accuracy", "Misclassification Rate"], Any[Any[r.k, r.accuracy, r.misclassification] for r in res.k_table])
        end
        push!(kids, OutlineNode("K Selection (LOO Cross-Validation)", ktab))
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("KNN " * suffix, kids))
    end
    return AnalysisReport(:KNearestNeighbors, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("K Nearest Neighbors", children);
                          script = [string("K Nearest Neighbors( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:SupportVectorMachines}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Support Vector Machines requires one Y and at least one continuous X column."))
    all(c -> _is_continuous(dt, c), roles.x) || throw(ArgumentError("SVM X predictors must be continuous numeric."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    cost = Float64(get(opts, :cost, 1.0))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.svm_fit(sub, roles.y[1], roles.x; cost = cost)
        kids = _pro_fit_nodes("RBF SVM (C=$(res.cost), γ=$(round(res.gamma; sigdigits=3)))", res, String(roles.y[1]))
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("SVM " * suffix, kids))
    end
    return AnalysisReport(:SupportVectorMachines, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Support Vector Machines", children);
                          script = [string("Support Vector Machines( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:ModelScreening}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Model Screening requires one Y and at least one X column."))
    y = roles.y[1]; xs = roles.x
    all_num = all(c -> _is_continuous(dt, c), xs)
    is_cat = !_is_continuous(dt, y)
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        entries = NamedTuple[]
        function try_add(name::String, f::Function)
            r = try f() catch; nothing end
            r === nothing && return
            if !is_cat
                push!(entries, (method = name, primary = isfinite(r.rsquare) ? r.rsquare : -Inf,
                                secondary = r.rmse, n = r.n))
            else
                push!(entries, (method = name, primary = r.accuracy,
                                secondary = r.misclassification, n = r.n))
            end
        end
        if !is_cat
            try_add("Standard Least Squares", () -> begin
                fm = JDoEStats.fit_model(sub, y, String.(xs))
                (rsquare = fm.rsquare, rmse = fm.rmse, n = fm.n)
            end)
        end
        try_add("Decision Tree (Partition)", () -> begin
            pt = JDoEStats.partition(sub, y, xs; splits = 6)
            if !is_cat
                (rsquare = pt.rsquare, rmse = pt.rmse, n = length(pt.rows))
            else
                (accuracy = 1.0 - pt.misclassification, misclassification = pt.misclassification, n = length(pt.rows))
            end
        end)
        try_add("Bootstrap Forest", () -> JDoEStats.bootstrap_forest_fit(sub, y, xs; n_trees = 15))
        try_add("Boosted Tree", () -> JDoEStats.boosted_tree_fit(sub, y, xs; n_layers = 20))
        if all_num
            try_add("K Nearest Neighbors", () -> JDoEStats.knn_fit(sub, y, xs))
            try_add("Neural (NTanH)", () -> JDoEStats.neural_fit(sub, y, xs))
            try_add("Support Vector Machines", () -> JDoEStats.svm_fit(sub, y, xs))
        end
        if is_cat
            try_add("Naive Bayes", () -> JDoEStats.naive_bayes_fit(sub, y, xs))
        end
        isempty(entries) && throw(ArgumentError("Model Screening could not fit any candidate model."))
        sort!(entries; by = e -> -e.primary)
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => String[e.method for e in entries],
                        "counts" => Float64[max(e.primary, 0.0) for e in entries]),
            options = Dict("column" => is_cat ? "Accuracy Comparison" : "RSquare Comparison")))
        hdr = is_cat ? ["Method", "N", "Accuracy", "Misclassification Rate"] : ["Method", "N", "RSquare", "RASE (RMSE)"]
        tab = TableNode(hdr, Any[Any[e.method, e.n, _val(e.primary), _val(e.secondary)] for e in entries])
        kids = ReportNode[plot, OutlineNode("Model Screening Summary ($(y))", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Model Screening " * suffix, kids))
    end
    return AnalysisReport(:ModelScreening, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Model Screening", children);
                          script = [string("Model Screening( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:MakeValidationColumn}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles)
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    tr = Float64(get(opts, :train, 0.6))
    va = Float64(get(opts, :valid, 0.2))
    te = Float64(get(opts, :test, 0.2))
    strat = isempty(roles.x) ? (isempty(roles.y) ? nothing : roles.y[1]) : roles.x[1]
    res = JDoEStats.make_validation_column!(dt; train = tr, valid = va, test = te, stratify = strat)
    lvls = ["Training", "Validation", "Test"]
    cnts = Float64[get(res.counts, l, 0) for l in lvls]
    plot = PlotNode(PlotSpec(:bar_chart;
        data = Dict("levels" => lvls, "counts" => cnts),
        options = Dict("column" => "Validation Split ($(res.column))")))
    tab = TableNode(["Set", "Count", "Proportion (%)"],
                    Any[Any[lvls[i], Int(cnts[i]), 100.0 * cnts[i] / res.n] for i in eachindex(lvls)])
    return AnalysisReport(:MakeValidationColumn, Dict(:Column => res.column, :Stratify => strat),
                          OutlineNode("Make Validation Column", ReportNode[
                              plot,
                              TextNode("Added column '$(res.column)' (N = $(res.n))" *
                                       (strat === nothing ? "." : ", stratified by $(strat).")),
                              OutlineNode("Split Summary", tab),
                          ]);
                          script = ["Make Validation Column( Training Set( $tr ), Validation Set( $va ), Test Set( $te ) );"])
end

function _run(::Val{:FormulaDepot}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles)
    fcols = [c for c in dt.columns if has_property(c, JDoEData.Formula)]
    tscripts = dt.table_scripts
    rows = Any[]
    for c in fcols
        expr = string(get_property(c, JDoEData.Formula).expr)
        push!(rows, Any[c.name, "Column Formula", expr])
    end
    for ts in tscripts
        push!(rows, Any[ts.name, "Table Script", first(ts.source, 120)])
    end
    isempty(rows) && push!(rows, Any["(none)", "Empty Depot", "Save prediction formulas from Fit Model / Neural / GP to populate the depot."])
    code_lines = String["# Exportable JDoE Scoring Functions"]
    for c in fcols
        expr = string(get_property(c, JDoEData.Formula).expr)
        push!(code_lines, "score_$(replace(c.name, r"[^A-Za-z0-9_]" => "_")) = $expr")
    end
    tab = TableNode(["Name", "Kind", "Formula / Script"], rows)
    return AnalysisReport(:FormulaDepot, Dict(:FormulaCount => length(fcols), :ScriptCount => length(tscripts)),
                          OutlineNode("Formula Depot", ReportNode[
                              TextNode("Formula Columns: $(length(fcols))   Saved Model/Table Scripts: $(length(tscripts))"),
                              OutlineNode("Published Models & Formulas", tab),
                              OutlineNode("Scoring Code Export", TextNode(join(code_lines, "\n"))),
                          ]);
                          script = ["Formula Depot();"])
end

function _run(::Val{:BayesianOptimization}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (!isempty(roles.y) && !isempty(roles.x)) ||
        throw(ArgumentError("Bayesian Optimization requires at least one continuous Y response and at least one continuous X factor."))
    all(c -> _is_continuous(dt, c), vcat(roles.y, roles.x)) ||
        throw(ArgumentError("Bayesian Optimization requires continuous numeric X and Y columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    bs = Int(get(opts, :batch_size, 1))
    inf = Symbol(get(opts, :inference, :turing_map))
    seed = Int(get(opts, :seed, 42))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.bayesian_optimization_step(sub, roles.y, roles.x;
                                                   batch_size = bs, inference = inf, seed = seed)
        exp_t = collect(1.0:length(res.obs_des))
        best_so_far = Float64[maximum(res.obs_des[1:i]) for i in eachindex(res.obs_des)]
        plot = PlotNode(PlotSpec(:time_series_plot;
            data = Dict("t" => exp_t, "y" => res.obs_des, "ft" => exp_t, "fy" => best_so_far),
            options = Dict("ylabel" => "Observed Joint Desirability",
                           "title" => "Bayesian Optimization Progress ($(res.backend))")))
        diag_tab = TableNode(["Response", "LOO RSquare", "Measurement Error (RMSE)", "Nugget"],
                             Any[Any[d.y, _val(d.loo_r2), d.meas_error, d.nugget] for d in res.diagnostics])
        prop_hdr = vcat(["Candidate"], res.xs, ["Pred Desirability", "Std Dev", "Expected Improvement", "Reason Added", "Purpose"])
        prop_rows = Any[vcat(Any[i], Any[p.x[j] for j in eachindex(res.xs)],
                             Any[p.pred_des, p.sd_des, p.ei, p.reason, p.purpose])
                        for (i, p) in enumerate(res.proposals)]
        kids = ReportNode[
            plot,
            TextNode("Surrogate Backend: $(res.backend)   Observed Runs: $(res.n)   Best Joint Desirability: $(round(res.best_des; digits=4)) (Row $(res.best_row))"),
            OutlineNode("Diagnostics Summary", diag_tab),
            OutlineNode("Proposed Next Experiments (Batch Size = $(length(res.proposals)))", TableNode(prop_hdr, prop_rows)),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Bayesian Optimization " * suffix, kids))
    end
    return AnalysisReport(:BayesianOptimization, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Bayesian Optimization", children);
                          script = [string("Bayesian Optimization( ", join(roles_script(roles), ", "), ", Batch Size( $bs ) );")])
end
