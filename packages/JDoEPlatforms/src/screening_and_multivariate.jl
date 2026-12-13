# ---------------------------------------------------------------------------
# Priority 2C Standard Analyze platforms (10 platforms):
#   :ResponseScreening, :PredictorScreening, :ExplorePatterns,
#   :ProcessScreening, :ManageLimits, :NormalMixtures, :ClusterVariables,
#   :ItemAnalysis, :MultipleCorrespondence, :Categorical.
# ---------------------------------------------------------------------------

# 1. Response Screening -------------------------------------------------------

function _bh_fdr(ps::Vector{Float64})
    m = length(ps)
    m == 0 && return Float64[]
    ord = sortperm(ps)
    adj = ones(Float64, m)
    running = 1.0
    for k in m:-1:1
        idx = ord[k]
        val = isfinite(ps[idx]) ? min(running, ps[idx] * m / k) : NaN
        isfinite(val) && (running = val)
        adj[idx] = val
    end
    return adj
end

function _run(::Val{:ResponseScreening}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (!isempty(roles.y) && !isempty(roles.x)) ||
        throw(ArgumentError("Response Screening requires at least one continuous Y and one X column."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Response Screening Y columns must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        pairs = Tuple{String,String,Int,Float64,Float64}[]
        for y in roles.y, x in roles.x
            y === x && continue
            try
                f = JDoEStats.fit_model(sub, y, [String(x)])
                p = isempty(f.effect_tests) ? f.p : f.effect_tests[1].p
                push!(pairs, (String(y), String(x), f.n, f.rsquare, isfinite(p) ? p : 1.0))
            catch
            end
        end
        isempty(pairs) && throw(ArgumentError("Response Screening could not fit any (Y, X) pair."))
        ps = Float64[t[5] for t in pairs]
        fdrs = _bh_fdr(ps)
        logw(p) = isfinite(p) ? -log10(max(p, 1e-300)) : NaN
        ord = sortperm(fdrs)
        rows = Any[Any[pairs[i][1], pairs[i][2], pairs[i][3], _val(pairs[i][4]),
                       _val(ps[i]), _val(logw(ps[i])), _val(fdrs[i]), _val(logw(fdrs[i]))] for i in ord]
        top_n = min(15, length(ord))
        labels = String["$(pairs[i][1]) ~ $(pairs[i][2])" for i in ord[1:top_n]]
        vals = Float64[logw(fdrs[i]) for i in ord[1:top_n]]
        plot = PlotNode(PlotSpec(:bar_chart; data = Dict("levels" => labels, "counts" => vals),
                                 options = Dict("column" => "Top FDR LogWorth")))
        tab = TableNode(["Y", "X", "Count", "RSquare", "PValue", "LogWorth", "FDR PValue", "FDR LogWorth"], rows)
        kids = ReportNode[plot, OutlineNode("Response Screening Table", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Response Screening " * suffix, kids))
    end
    return AnalysisReport(:ResponseScreening, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Response Screening", children);
                          script = [string("Response Screening( ", join(roles_script(roles), ", "), " );")])
end

# 2. Predictor Screening ------------------------------------------------------

function _run(::Val{:PredictorScreening}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Predictor Screening requires one Y column and at least one X predictor."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    ntrees = Int(get(opts, :trees, 25))
    seed = Int(get(opts, :seed, 1))
    rng = Random.MersenneTwister(seed)
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        n = JDoEData.n_rows(sub)
        n >= 6 || throw(ArgumentError("Predictor Screening requires at least 6 rows."))
        contrib = Dict{String,Float64}(String(x) => 0.0 for x in roles.x)
        splits = Dict{String,Int}(String(x) => 0 for x in roles.x)
        k_sub = max(1, ceil(Int, sqrt(length(roles.x))))
        for _ in 1:ntrees
            idx = Random.rand(rng, 1:n, n)
            boot = subset_table(sub; rows = idx)
            xs = roles.x[Random.randperm(rng, length(roles.x))[1:k_sub]]
            try
                res = JDoEStats.partition(boot, roles.y[1], xs; max_splits = 4, min_size = max(2, n ÷ 10))
                for node in res.nodes
                    node.split_var === nothing && continue
                    vname = String(node.split_var)
                    haskey(contrib, vname) || continue
                    contrib[vname] += max(0.0, node.split_gain)
                    splits[vname] += 1
                end
            catch
            end
        end
        tot = sum(values(contrib))
        ord = sort(String.(roles.x); by = x -> -contrib[x])
        rows = Any[Any[x, contrib[x], tot > 0 ? contrib[x] / tot : 0.0, splits[x]] for x in ord]
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => ord, "counts" => Float64[tot > 0 ? contrib[x] / tot : 0.0 for x in ord]),
            options = Dict("column" => "Predictor Portion")))
        tab = TableNode(["Predictor", "Contribution", "Portion", "Splits"], rows)
        kids = ReportNode[plot, OutlineNode("Predictor Screening ($(ntrees) trees)", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Predictor Screening " * suffix, kids))
    end
    return AnalysisReport(:PredictorScreening, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Predictor Screening", children);
                          script = [string("Predictor Screening( ", join(roles_script(roles), ", "), " );")])
end

# 3. Explore Patterns ---------------------------------------------------------

function _run(::Val{:ExplorePatterns}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Explore Patterns requires at least one Y column."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        run_rows = Vector{Any}[]
        dup_rows = Vector{Any}[]
        n = JDoEData.n_rows(sub)
        for y in roles.y
            v = column(sub, y).data
            best_len = 0; best_val = ""; cur_len = 0; prev = nothing
            counts = Dict{String,Int}()
            for x in v
                ismissing(x) && (cur_len = 0; prev = nothing; continue)
                s = string(x)
                counts[s] = get(counts, s, 0) + 1
                if s == prev
                    cur_len += 1
                else
                    cur_len = 1; prev = s
                end
                if cur_len > best_len
                    best_len = cur_len; best_val = s
                end
            end
            n_unique = length(counts)
            n_nonmiss = sum(values(counts); init = 0)
            most_val = isempty(counts) ? "" : first(sort(collect(counts); by = kv -> -kv[2]))[1]
            most_cnt = isempty(counts) ? 0 : counts[most_val]
            push!(run_rows, Any[String(y), n_nonmiss, n_unique, best_len, best_val])
            push!(dup_rows, Any[String(y), n_nonmiss - n_unique,
                                n_nonmiss > 0 ? 100.0 * (n_nonmiss - n_unique) / n_nonmiss : 0.0,
                                most_val, most_cnt])
        end
        kids = ReportNode[
            OutlineNode("Longest Runs", TableNode(["Column", "Valid N", "Unique", "Longest Run", "Run Value"], run_rows)),
            OutlineNode("Repeated Values", TableNode(["Column", "Duplicate Count", "% Duplicate", "Most Frequent", "Max Count"], dup_rows)),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Explore Patterns " * suffix, kids))
    end
    return AnalysisReport(:ExplorePatterns, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Explore Patterns", children);
                          script = [string("Explore Patterns( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 4. Process Screening --------------------------------------------------------

function _run(::Val{:ProcessScreening}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Process Screening requires at least one continuous Y column."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Process Screening Y columns must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        rows = Vector{Any}[]
        stabs = Float64[]; wsigs = Float64[]; names_ok = String[]
        for y in roles.y
            col = column(sub, y)
            vals = Float64[Float64(v) for v in col.data if v isa Real && isfinite(v)]
            length(vals) >= 3 || continue
            μ = mean(vals); σ_ov = std(vals)
            mrs = abs.(diff(vals))
            σ_wi = isempty(mrs) ? σ_ov : mean(mrs) / 1.1283791670955126
            stab = σ_wi > 0 ? σ_ov / σ_wi : NaN
            ooc = σ_wi > 0 ? count(v -> abs(v - μ) > 3.0 * σ_wi, vals) : 0
            spec = get_property(col, SpecLimits)
            cpk = NaN; ppk = NaN; pct_oos = NaN
            if spec !== nothing && (spec.lsl !== nothing || spec.usl !== nothing)
                pc_wi = JDoEStats.process_capability(vals; lsl = spec.lsl, usl = spec.usl, target = spec.target, sigma = σ_wi)
                pc_ov = JDoEStats.process_capability(vals; lsl = spec.lsl, usl = spec.usl, target = spec.target)
                cpk = pc_wi.cpk; ppk = pc_ov.cpk; pct_oos = pc_ov.actual_pct_total
            end
            push!(rows, Any[String(y), length(vals), μ, σ_wi, σ_ov, _val(stab), ooc, _val(cpk), _val(ppk), _val(pct_oos)])
            if isfinite(stab)
                push!(names_ok, String(y)); push!(stabs, stab); push!(wsigs, σ_wi)
            end
        end
        isempty(rows) && throw(ArgumentError("Process Screening needs at least one column with >= 3 finite values."))
        sort!(rows; by = r -> ismissing(r[6]) ? -Inf : -Float64(r[6]))
        plot = PlotNode(PlotSpec(:bar_chart; data = Dict("levels" => names_ok, "counts" => stabs),
                                 options = Dict("column" => "Stability Index (Overall / Within Sigma)")))
        tab = TableNode(["Column", "Count", "Mean", "Within Sigma", "Overall Sigma", "Stability Index",
                         "Out of Control", "Cpk", "Ppk", "% Out of Spec"], rows)
        kids = ReportNode[plot, OutlineNode("Process Screening Summary", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Process Screening " * suffix, kids))
    end
    return AnalysisReport(:ProcessScreening, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Process Screening", children);
                          script = [string("Process Screening( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 5. Manage Limits ------------------------------------------------------------

function _run(::Val{:ManageLimits}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Manage Limits requires at least one continuous Y column."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Manage Limits Y columns must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        rows = Vector{Any}[]
        for y in roles.y
            col = column(sub, y)
            vals = Float64[Float64(v) for v in col.data if v isa Real && isfinite(v)]
            μ = isempty(vals) ? NaN : mean(vals)
            σ = length(vals) > 1 ? std(vals) : NaN
            spec = get_property(col, SpecLimits)
            if spec !== nothing && (spec.lsl !== nothing || spec.usl !== nothing)
                pc = length(vals) >= 2 ? JDoEStats.process_capability(vals; lsl = spec.lsl, usl = spec.usl, target = spec.target) : nothing
                push!(rows, Any[String(y), "Defined", _val(spec.lsl === nothing ? NaN : spec.lsl),
                                _val(spec.target === nothing ? NaN : spec.target),
                                _val(spec.usl === nothing ? NaN : spec.usl),
                                length(vals), _val(μ), _val(σ),
                                pc === nothing ? missing : _val(pc.cpk),
                                pc === nothing ? missing : _val(pc.actual_pct_total)])
            else
                push!(rows, Any[String(y), "Suggested (±3σ)", _val(μ - 3σ), _val(μ), _val(μ + 3σ),
                                length(vals), _val(μ), _val(σ), missing, missing])
            end
        end
        tab = TableNode(["Column", "Limits Status", "LSL", "Target", "USL", "N", "Mean", "Std Dev", "Cpk", "% Outside"], rows)
        push!(children, isempty(suffix) ? OutlineNode("Process Spec Limits", tab) : OutlineNode("Manage Limits " * suffix, [tab]))
    end
    return AnalysisReport(:ManageLimits, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Manage Limits", children);
                          script = [string("Manage Limits( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 6. Normal Mixtures ----------------------------------------------------------

function _run(::Val{:NormalMixtures}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Normal Mixtures requires at least one continuous Y column."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Normal Mixtures requires continuous numeric columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    k = Int(get(opts, :nclusters, get(opts, :k, 2)))
    seed = Int(get(opts, :seed, 1))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.normal_mixtures(sub, roles.y; k = k, seed = seed)
        fit_tab = TableNode(["Statistic", "Value"], Any[
            Any["Clusters (K)", res.k], Any["Observations (N)", res.n],
            Any["-2LogLikelihood", -2 * res.loglik], Any["AICc", res.aicc], Any["BIC", res.bic],
        ])
        mean_cols = vcat(["Cluster", "Count", "Proportion"], res.names)
        mean_rows = Any[vcat(Any[c, count(==(c), res.assignments), res.proportions[c]],
                             Any[res.means[c, j] for j in eachindex(res.names)]) for c in 1:res.k]
        kids = ReportNode[
            OutlineNode("Cluster Summary", fit_tab),
            OutlineNode("Cluster Means", TableNode(mean_cols, mean_rows)),
        ]
        if res.d >= 2
            pushfirst!(kids, PlotNode(PlotSpec(:cluster_biplot;
                data = Dict("scores" => res.X[:, 1:2], "clusters" => res.assignments),
                options = Dict("columns" => res.names[1:2]))))
        end
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Normal Mixtures " * suffix, kids))
    end
    return AnalysisReport(:NormalMixtures, Dict(:Y => roles.y, :By => roles.by, :options => opts),
                          OutlineNode("Normal Mixtures", children);
                          script = [string("Normal Mixtures( ", join(roles_script(roles; include_x = false), ", "), ", Number of Clusters( $k ) );")])
end

# 7. Cluster Variables --------------------------------------------------------

function _run(::Val{:ClusterVariables}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 2 || throw(ArgumentError("Cluster Variables requires at least two continuous Y columns."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Cluster Variables requires continuous numeric columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    nc = haskey(opts, :nclusters) ? Int(opts[:nclusters]) : nothing
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.cluster_variables(sub, roles.y; nclusters = nc)
        sum_rows = Any[Any[g.cluster, length(g.members), g.representative, g.prop_explained, join(g.members, ", ")]
                       for g in res.groups]
        tab = TableNode(["Cluster", "Number of Members", "Most Representative", "Prop. Variation Explained", "Members"], sum_rows)
        kids = ReportNode[OutlineNode("Cluster Summary ($(res.k) clusters)", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Cluster Variables " * suffix, kids))
    end
    return AnalysisReport(:ClusterVariables, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Cluster Variables", children);
                          script = [string("Cluster Variables( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 8. Item Analysis ------------------------------------------------------------

function _run(::Val{:ItemAnalysis}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 2 || throw(ArgumentError("Item Analysis requires at least two continuous Y columns."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Item Analysis requires continuous numeric columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        ca = JDoEStats.cronbach_alpha(sub, roles.y)
        keep = _graph_finite_rows(sub, roles.y)
        length(keep) >= 3 || throw(ArgumentError("Item Analysis requires at least 3 complete rows."))
        mat = hcat([Float64[Float64(column(sub, c).data[i]) for i in keep] for c in roles.y]...)
        tot = vec(sum(mat; dims = 2))
        item_rows = Vector{Any}[]
        it_corrs = Float64[]
        for (j, col) in enumerate(roles.y)
            xj = mat[:, j]
            rest = tot .- xj
            r_it = (std(xj) > 0 && std(rest) > 0) ? Statistics.cor(xj, rest) : NaN
            push!(it_corrs, isfinite(r_it) ? r_it : 0.0)
            excl = j <= length(ca.alpha_excluding) ? ca.alpha_excluding[j] : NaN
            push!(item_rows, Any[String(col), mean(xj), std(xj), _val(r_it), _val(excl)])
        end
        overall = TableNode(["Metric", "Value"], Any[
            Any["Items (k)", length(roles.y)],
            Any["Complete Cases (N)", length(keep)],
            Any["Cronbach's Alpha (α)", _val(ca.alpha)],
        ])
        plot = PlotNode(PlotSpec(:bar_chart; data = Dict("levels" => String.(roles.y), "counts" => it_corrs),
                                 options = Dict("column" => "Corrected Item-Total Correlation")))
        tab = TableNode(["Item", "Mean", "Std Dev", "Item-Total Corr", "Alpha if Deleted"], item_rows)
        kids = ReportNode[plot, OutlineNode("Overall Reliability", overall), OutlineNode("Item Statistics", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Item Analysis " * suffix, kids))
    end
    return AnalysisReport(:ItemAnalysis, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Item Analysis", children);
                          script = [string("Item Analysis( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 9. Multiple Correspondence Analysis (MCA) -----------------------------------

function _run(::Val{:MultipleCorrespondence}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 2 || throw(ArgumentError("Multiple Correspondence Analysis requires at least two Y columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.mca_fit(sub, roles.y)
        in_rows = Any[Any[d, res.singular[d], res.inertia[d], res.percent[d], res.cumulative[d]]
                      for d in eachindex(res.singular)]
        nd = size(res.coordinates, 2)
        coord_cols = vcat(["Variable", "Category", "Mass"], ["Dim $d" for d in 1:nd])
        coord_rows = Any[vcat(Any[res.category_vars[i], res.categories[i], res.masses[i]],
                              Any[res.coordinates[i, d] for d in 1:nd]) for i in eachindex(res.categories)]
        kids = ReportNode[
            OutlineNode("Inertia Summary", TableNode(["Dimension", "Singular Value", "Inertia", "% of Inertia", "Cumulative %"], in_rows)),
            OutlineNode("Category Coordinates", TableNode(coord_cols, coord_rows)),
        ]
        if nd >= 2
            pushfirst!(kids, PlotNode(PlotSpec(:score_plot;
                data = Dict("scores" => res.coordinates),
                options = Dict("columns" => ["Dim 1", "Dim 2"]))))
        end
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("MCA " * suffix, kids))
    end
    return AnalysisReport(:MultipleCorrespondence, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Multiple Correspondence Analysis", children);
                          script = [string("Multiple Correspondence Analysis( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 10. Consumer Research > Categorical -----------------------------------------

function _run(::Val{:Categorical}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Categorical requires at least one Y column."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        kids = ReportNode[]
        for y in roles.y
            yv = column(sub, y).data
            lvls = _level_order(sub, y, yv)
            cnts = Float64[count(isequal(lv), yv) for lv in lvls]
            tot = sum(cnts)
            rows = Any[Any[string(lvls[i]), Int(cnts[i]), tot > 0 ? 100.0 * cnts[i] / tot : 0.0] for i in eachindex(lvls)]
            push!(rows, Any["Total Responses", Int(tot), 100.0])
            ykids = ReportNode[
                PlotNode(PlotSpec(:bar_chart; data = Dict("levels" => String.(string.(lvls)), "counts" => cnts),
                                  options = Dict("column" => String(y)))),
                TableNode(["Level", "Count", "Share (%)"], rows),
            ]
            if !isempty(roles.x)
                try
                    ct = JDoEStats.contingency_tests(sub, y, roles.x[1])
                    push!(ykids, OutlineNode("Cross-Tab Test vs $(roles.x[1])", TableNode(
                        ["Test", "ChiSquare", "DF", "Prob > ChiSq"],
                        Any[Any["Likelihood Ratio", ct.lr_chisq, ct.df, ct.lr_p],
                            Any["Pearson", ct.pearson_chisq, ct.df, ct.pearson_p]])))
                catch
                end
            end
            push!(kids, OutlineNode(String(y), ykids))
        end
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Categorical " * suffix, kids))
    end
    return AnalysisReport(:Categorical, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Categorical", children);
                          script = [string("Categorical( ", join(roles_script(roles), ", "), " );")])
end
