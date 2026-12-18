# ---------------------------------------------------------------------------
# Pro Predictive Modeling & Bayesian Optimization + Simulator kernels.
# Reuses existing QFStats kernels (`partition`, `gaussian_process_fit`,
# `desirability`, `overall_desirability`) and installed dependency APIs
# (`Optim`, `Distributions`, `StatsBase`, `LinearAlgebra`).
# ---------------------------------------------------------------------------

function _predict_tree_row(nodes::Vector{PartitionNode}, dt::DataTable, row::Int)
    cur = nodes[1]
    while cur.left != 0 && cur.right != 0 && cur.term !== nothing
        v = column(dt, cur.term).data[row]
        go_left = if ismissing(v)
            cur.missing_side !== :right
        elseif cur.cut isa Real
            v isa Real && Float64(v) < Float64(cur.cut)
        else
            string(v) in cur.cut
        end
        cur = nodes[go_left ? cur.left : cur.right]
    end
    return cur
end

# 1. Bootstrap Forest (Bagged ensemble of QFStats.partition trees) ----------

function bootstrap_forest_fit(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol};
                              n_trees::Int = 25, max_splits::Int = 5, seed::Int = 42)
    isempty(xs) && throw(ArgumentError("Bootstrap Forest requires at least one X predictor."))
    n_all = QFData.n_rows(dt)
    keep = [i for i in 1:n_all if !ismissing(column(dt, y).data[i])]
    n = length(keep)
    n >= 6 || throw(ArgumentError("Bootstrap Forest requires at least 6 non-missing rows."))
    is_cat = column_kind(column(dt, y)) !== :continuous
    rng = Random.MersenneTwister(seed)
    mtry = max(1, ceil(Int, sqrt(length(xs))))
    contrib = Dict(x => 0.0 for x in xs)
    nt = clamp(n_trees, 3, 200)
    min_sz = max(2, n ÷ 10)
    if !is_cat
        preds_sum = zeros(Float64, n)
        preds_cnt = zeros(Int, n)
        for _ in 1:nt
            b_idx = keep[rand(rng, 1:n, n)]
            sub_cols = Column[Column(c.name, c.data[b_idx]; data_type = c.data_type, modeling_type = c.modeling_type) for c in dt.columns]
            sub_dt = DataTable("boot"; columns = sub_cols)
            sub_xs = xs[Random.randperm(rng, length(xs))[1:mtry]]
            res = try partition(sub_dt, y, sub_xs; splits = max_splits, minimum_size = min_sz) catch; continue end
            for c in res.contributions; contrib[c.term] = get(contrib, c.term, 0.0) + c.statistic; end
            for (ii, r) in enumerate(keep)
                leaf = _predict_tree_row(res.nodes, dt, r)
                preds_sum[ii] += leaf.mean
                preds_cnt[ii] += 1
            end
        end
        any(>(0), preds_cnt) || throw(ArgumentError("Bootstrap Forest could not fit any trees."))
        yv = Float64[Float64(column(dt, y).data[i]) for i in keep]
        yhat = [preds_cnt[i] > 0 ? preds_sum[i] / preds_cnt[i] : mean(yv) for i in 1:n]
        mc = model_comparison_metrics(yv, yhat)
        ranked = sort(collect(contrib); by = kv -> -kv[2])
        return (categorical = false, n = n, n_trees = nt, rows = keep, actual = yv, fitted = yhat,
                rsquare = mc.r2, rmse = mc.rmse, mae = mc.mae, contributions = ranked)
    else
        y_str = String[string(column(dt, y).data[i]) for i in keep]
        classes = sort!(unique(y_str))
        C = length(classes)
        C >= 2 || throw(ArgumentError("Bootstrap Forest classification requires at least 2 classes."))
        cmap = Dict(c => i for (i, c) in enumerate(classes))
        votes = zeros(Float64, n, C)
        for _ in 1:nt
            b_idx = keep[rand(rng, 1:n, n)]
            sub_cols = Column[Column(c.name, c.data[b_idx]; data_type = c.data_type, modeling_type = c.modeling_type) for c in dt.columns]
            sub_dt = DataTable("boot"; columns = sub_cols)
            sub_xs = xs[Random.randperm(rng, length(xs))[1:mtry]]
            res = try partition(sub_dt, y, sub_xs; splits = max_splits, minimum_size = min_sz) catch; continue end
            for c in res.contributions; contrib[c.term] = get(contrib, c.term, 0.0) + c.statistic; end
            for (ii, r) in enumerate(keep)
                leaf = _predict_tree_row(res.nodes, dt, r)
                for (ci, cls) in enumerate(res.levels)
                    idx = get(cmap, cls, 0)
                    idx > 0 && (votes[ii, idx] += leaf.probs[ci])
                end
            end
        end
        conf = zeros(Int, C, C)
        for i in 1:n
            conf[cmap[y_str[i]], argmax(view(votes, i, :))] += 1
        end
        acc = sum(LinearAlgebra.diag(conf)) / n
        ranked = sort(collect(contrib); by = kv -> -kv[2])
        return (categorical = true, n = n, n_trees = nt, classes = classes, confusion = conf,
                accuracy = acc, misclassification = 1.0 - acc, contributions = ranked)
    end
end

# 2. Boosted Tree (Gradient boosting over shallow QFStats.partition trees) --

function boosted_tree_fit(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol};
                          n_layers::Int = 30, learning_rate::Float64 = 0.1, max_splits::Int = 3)
    isempty(xs) && throw(ArgumentError("Boosted Tree requires at least one X predictor."))
    n_all = QFData.n_rows(dt)
    keep = [i for i in 1:n_all if !ismissing(column(dt, y).data[i])]
    n = length(keep)
    n >= 6 || throw(ArgumentError("Boosted Tree requires at least 6 non-missing rows."))
    is_cat = column_kind(column(dt, y)) !== :continuous
    η = clamp(learning_rate, 0.01, 0.5)
    nl = clamp(n_layers, 3, 200)
    contrib = Dict(x => 0.0 for x in xs)
    xcols = Column[Column(String(x), column(dt, x).data[keep];
                          data_type = column(dt, x).data_type, modeling_type = column(dt, x).modeling_type) for x in xs]
    min_sz = max(2, n ÷ 10)
    if !is_cat
        yv = Float64[Float64(column(dt, y).data[i]) for i in keep]
        yhat = fill(mean(yv), n)
        for _ in 1:nl
            resid = yv .- yhat
            sub_dt = DataTable("boost"; columns = vcat(xcols, [Column("_resid", resid)]))
            res = try partition(sub_dt, :_resid, xs; splits = max_splits, minimum_size = min_sz) catch; break end
            for c in res.contributions; contrib[c.term] = get(contrib, c.term, 0.0) + c.statistic; end
            for i in 1:n
                yhat[i] += η * _predict_tree_row(res.nodes, sub_dt, i).mean
            end
        end
        mc = model_comparison_metrics(yv, yhat)
        ranked = sort(collect(contrib); by = kv -> -kv[2])
        return (categorical = false, n = n, n_layers = nl, learning_rate = η, rows = keep,
                actual = yv, fitted = yhat, rsquare = mc.r2, rmse = mc.rmse, mae = mc.mae, contributions = ranked)
    else
        y_str = String[string(column(dt, y).data[i]) for i in keep]
        classes = sort!(unique(y_str))
        C = length(classes)
        C >= 2 || throw(ArgumentError("Boosted Tree classification requires at least 2 classes."))
        cmap = Dict(c => i for (i, c) in enumerate(classes))
        y_idx = Int[cmap[s] for s in y_str]
        F = zeros(Float64, n, C)
        for _ in 1:nl
            P = Matrix{Float64}(undef, n, C)
            for i in 1:n
                m = maximum(view(F, i, :))
                ex = exp.(view(F, i, :) .- m)
                P[i, :] = ex ./ sum(ex)
            end
            for c in 1:C
                g = Float64[(y_idx[i] == c ? 1.0 : 0.0) - P[i, c] for i in 1:n]
                sub_dt = DataTable("boost_c"; columns = vcat(xcols, [Column("_grad", g)]))
                res = try partition(sub_dt, :_grad, xs; splits = max_splits, minimum_size = min_sz) catch; continue end
                for c_row in res.contributions; contrib[c_row.term] = get(contrib, c_row.term, 0.0) + c_row.statistic; end
                for i in 1:n
                    F[i, c] += η * _predict_tree_row(res.nodes, sub_dt, i).mean
                end
            end
        end
        conf = zeros(Int, C, C)
        for i in 1:n; conf[y_idx[i], argmax(view(F, i, :))] += 1; end
        acc = sum(LinearAlgebra.diag(conf)) / n
        ranked = sort(collect(contrib); by = kv -> -kv[2])
        return (categorical = true, n = n, n_layers = nl, learning_rate = η, classes = classes,
                confusion = conf, accuracy = acc, misclassification = 1.0 - acc, contributions = ranked)
    end
end

# 3. K Nearest Neighbors (StatsBase.zscore + LOO CV over k = 1..Kmax) ---------

function knn_fit(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol}; k_max::Int = 10)
    isempty(xs) && throw(ArgumentError("K Nearest Neighbors requires at least one numeric X column."))
    n_all = QFData.n_rows(dt)
    keep = [i for i in 1:n_all if !ismissing(column(dt, y).data[i]) &&
            all(x -> let v = column(dt, x).data[i]; v isa Real && isfinite(v) end, xs)]
    n = length(keep)
    n >= 5 || throw(ArgumentError("K Nearest Neighbors requires at least 5 complete rows."))
    Z = Matrix{Float64}(undef, n, length(xs))
    for (j, x) in enumerate(xs)
        col = column(dt, x).data
        @inbounds for (r, idx) in enumerate(keep)
            Z[r, j] = Float64(col[idx])
        end
    end
    _standardize!(Z)
    D = _pairwise_euclidean(Z)
    nn_ord = [filter(!=(i), sortperm(@view D[i, :])) for i in 1:n]
    Kmax = min(k_max, n - 1)
    is_cat = column_kind(column(dt, y)) !== :continuous
    if !is_cat
        yv = Float64[Float64(column(dt, y).data[i]) for i in keep]
        k_table = NamedTuple[]
        best_k = 1; best_rmse = Inf; best_yhat = Float64[]
        for k in 1:Kmax
            yh = Float64[mean(yv[nn_ord[i][1:k]]) for i in 1:n]
            mc = model_comparison_metrics(yv, yh)
            push!(k_table, (k = k, rsquare = mc.r2, rmse = mc.rmse))
            if mc.rmse < best_rmse
                best_rmse = mc.rmse; best_k = k; best_yhat = yh
            end
        end
        mc = model_comparison_metrics(yv, best_yhat)
        return (categorical = false, n = n, best_k = best_k, rows = keep, actual = yv, fitted = best_yhat,
                rsquare = mc.r2, rmse = mc.rmse, mae = mc.mae, k_table = k_table)
    else
        y_str = String[string(column(dt, y).data[i]) for i in keep]
        classes = sort!(unique(y_str))
        C = length(classes)
        cmap = Dict(c => i for (i, c) in enumerate(classes))
        k_table = NamedTuple[]
        best_k = 1; best_acc = -1.0; best_conf = zeros(Int, C, C)
        for k in 1:Kmax
            conf = zeros(Int, C, C)
            for i in 1:n
                cm = StatsBase.countmap(y_str[nn_ord[i][1:k]])
                pred = argmax(cm)
                conf[cmap[y_str[i]], cmap[pred]] += 1
            end
            acc = sum(LinearAlgebra.diag(conf)) / n
            push!(k_table, (k = k, accuracy = acc, misclassification = 1.0 - acc))
            if acc > best_acc
                best_acc = acc; best_k = k; best_conf = conf
            end
        end
        return (categorical = true, n = n, best_k = best_k, classes = classes, confusion = best_conf,
                accuracy = best_acc, misclassification = 1.0 - best_acc, k_table = k_table)
    end
end

# 4. Support Vector Machines (RBF Kernel SVM / SVR via Optim.LBFGS) -----------

function svm_fit(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol}; cost::Float64 = 1.0, gamma::Union{Nothing,Float64} = nothing)
    isempty(xs) && throw(ArgumentError("Support Vector Machines requires at least one numeric X column."))
    n_all = QFData.n_rows(dt)
    keep = [i for i in 1:n_all if !ismissing(column(dt, y).data[i]) &&
            all(x -> let v = column(dt, x).data[i]; v isa Real && isfinite(v) end, xs)]
    n = length(keep); d = length(xs)
    n >= 6 || throw(ArgumentError("Support Vector Machines requires at least 6 complete rows."))
    Z = Matrix{Float64}(undef, n, d)
    for (j, x) in enumerate(xs)
        col = column(dt, x).data
        @inbounds for (r, idx) in enumerate(keep)
            Z[r, j] = Float64(col[idx])
        end
    end
    _standardize!(Z)
    γ = gamma === nothing ? 1.0 / max(d, 1) : Float64(gamma)
    K = Matrix{Float64}(undef, n, n)
    @inbounds for j in 1:n
        K[j, j] = 1.0
        for i in (j + 1):n
            s = 0.0
            for m in 1:d
                diff = Z[i, m] - Z[j, m]
                s += diff * diff
            end
            v = exp(-γ * s)
            K[i, j] = v
            K[j, i] = v
        end
    end
    is_cat = column_kind(column(dt, y)) !== :continuous
    inv_cost = 1.0 / max(cost, 1e-3)
    kalpha = Vector{Float64}(undef, n)
    dloss = Vector{Float64}(undef, n)
    if !is_cat
        yv = Float64[Float64(column(dt, y).data[i]) for i in keep]
        ym, ys = mean(yv), max(std(yv), 1e-12)
        yz = (yv .- ym) ./ ys
        ε = 0.05
        # Smooth ε-insensitive kernel SVR via Optim.LBFGS with analytic gradient
        function f_svr(θ)
            α = @view θ[1:n]
            b = θ[n + 1]
            LinearAlgebra.mul!(kalpha, K, α)
            loss = 0.0
            @inbounds for i in 1:n
                ex = abs(kalpha[i] + b - yz[i]) - ε
                ex > 0.0 && (loss += ex * ex)
            end
            return 0.5 * dot(α, kalpha) * inv_cost + loss
        end
        function g_svr!(G, θ)
            α = @view θ[1:n]
            b = θ[n + 1]
            LinearAlgebra.mul!(kalpha, K, α)
            gb = 0.0
            @inbounds for i in 1:n
                r = kalpha[i] + b - yz[i]
                ar = abs(r)
                if ar > ε
                    ex = ar - ε
                    di = r > 0 ? 2.0 * ex : -2.0 * ex
                    dloss[i] = di
                    gb += di
                else
                    dloss[i] = 0.0
                end
            end
            gα = @view G[1:n]
            LinearAlgebra.mul!(gα, K, dloss)
            @inbounds for i in 1:n
                gα[i] += inv_cost * kalpha[i]
            end
            G[n + 1] = gb
            return G
        end
        opt = Optim.optimize(f_svr, g_svr!, zeros(n + 1), Optim.LBFGS(), Optim.Options(iterations = 150))
        θ = Optim.minimizer(opt)
        yhat = ym .+ ys .* (K * view(θ, 1:n) .+ θ[n + 1])
        mc = model_comparison_metrics(yv, yhat)
        return (categorical = false, n = n, cost = cost, gamma = γ, rows = keep,
                actual = yv, fitted = yhat, rsquare = mc.r2, rmse = mc.rmse, mae = mc.mae)
    else
        y_str = String[string(column(dt, y).data[i]) for i in keep]
        classes = sort!(unique(y_str))
        C = length(classes)
        C >= 2 || throw(ArgumentError("SVM classification requires at least 2 classes."))
        cmap = Dict(c => i for (i, c) in enumerate(classes))
        # One-vs-Rest squared-hinge RBF kernel SVM via Optim.LBFGS with analytic gradient
        scores = Matrix{Float64}(undef, n, C)
        for (ci, cls) in enumerate(classes)
            yb = Float64[s == cls ? 1.0 : -1.0 for s in y_str]
            f_c, g_c! = let K = K, yb = yb, kalpha = kalpha, dloss = dloss, n = n, inv_cost = inv_cost
                function _fc(θ)
                    α = @view θ[1:n]
                    b = θ[n + 1]
                    LinearAlgebra.mul!(kalpha, K, α)
                    hinge = 0.0
                    @inbounds for i in 1:n
                        m = 1.0 - yb[i] * (kalpha[i] + b)
                        m > 0.0 && (hinge += m * m)
                    end
                    return 0.5 * dot(α, kalpha) * inv_cost + hinge
                end
                function _gc!(G, θ)
                    α = @view θ[1:n]
                    b = θ[n + 1]
                    LinearAlgebra.mul!(kalpha, K, α)
                    gb = 0.0
                    @inbounds for i in 1:n
                        m = 1.0 - yb[i] * (kalpha[i] + b)
                        if m > 0.0
                            di = -2.0 * m * yb[i]
                            dloss[i] = di
                            gb += di
                        else
                            dloss[i] = 0.0
                        end
                    end
                    gα = @view G[1:n]
                    LinearAlgebra.mul!(gα, K, dloss)
                    @inbounds for i in 1:n
                        gα[i] += inv_cost * kalpha[i]
                    end
                    G[n + 1] = gb
                    return G
                end
                (_fc, _gc!)
            end
            opt = Optim.optimize(f_c, g_c!, zeros(n + 1), Optim.LBFGS(), Optim.Options(iterations = 120))
            θ = Optim.minimizer(opt)
            scores[:, ci] = K * view(θ, 1:n) .+ θ[n + 1]
        end
        conf = zeros(Int, C, C)
        for i in 1:n; conf[cmap[y_str[i]], argmax(view(scores, i, :))] += 1; end
        acc = sum(LinearAlgebra.diag(conf)) / n
        return (categorical = true, n = n, cost = cost, gamma = γ, classes = classes,
                confusion = conf, accuracy = acc, misclassification = 1.0 - acc)
    end
end

# 5. Make Validation Column (stratified or random Training/Validation/Test) ---

function make_validation_column!(dt::DataTable; train::Float64 = 0.6, valid::Float64 = 0.2,
                                 test::Float64 = 0.2, stratify = nothing,
                                 col_name::String = "Validation", seed::Int = 42)
    n = QFData.n_rows(dt)
    n >= 3 || throw(ArgumentError("Make Validation Column requires at least 3 rows."))
    s = train + valid + test
    s > 0 || throw(ArgumentError("Split proportions must sum to a positive number."))
    pt, pv = train / s, valid / s
    rng = Random.MersenneTwister(seed)
    labels = Vector{String}(undef, n)
    function assign_group!(idxs::Vector{Int})
        ord = idxs[Random.randperm(rng, length(idxs))]
        nt = round(Int, pt * length(ord))
        nv = round(Int, pv * length(ord))
        for (k, r) in enumerate(ord)
            labels[r] = k <= nt ? "Training" : (k <= nt + nv ? "Validation" : "Test")
        end
    end
    if stratify !== nothing && has_column(dt, String(stratify))
        groups = Dict{String,Vector{Int}}()
        for i in 1:n
            v = column(dt, Symbol(stratify)).data[i]
            push!(get!(groups, ismissing(v) ? "(Missing)" : string(v), Int[]), i)
        end
        for idxs in values(groups); assign_group!(idxs); end
    else
        assign_group!(collect(1:n))
    end
    cname = col_name; suf = 2
    while has_column(dt, cname); cname = "$(col_name) $(suf)"; suf += 1; end
    add_column!(dt, Column(cname, labels; data_type = :Character, modeling_type = :Nominal))
    cm = StatsBase.countmap(labels)
    return (column = cname, counts = cm, n = n)
end

# 6. Bayesian Optimization & Bayes Opt Simulator ------------------------------

const _TURING_GP_HOOK = Ref{Union{Nothing,Function}}(nothing)

function _fit_gp_for_bo(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol},
                        Xsc::Matrix{Float64}, yv::Vector{Float64}, keep::Vector{Int};
                        inference::Symbol = :fast, n_samples::Int = 60, seed::Int = 42)
    if inference in (:turing_map, :turing_nuts) && _TURING_GP_HOOK[] !== nothing
        try
            return Base.invokelatest(_TURING_GP_HOOK[], Xsc, yv, xs, keep;
                                     mode = inference, n_samples = n_samples, seed = seed)
        catch
            # Fall back cleanly to profiled MLE if NUTS/MAP hits a degenerate sample
        end
    end
    gp = gaussian_process_fit(dt, y, xs)
    return merge(gp, (backend = "Profiled MLE GP",))
end

function _gp_predict_point(X_train::Matrix{Float64}, y_train::Vector{Float64},
                           gp, x_new::Vector{Float64}, lo::Vector{Float64}, hi::Vector{Float64})
    n, d = size(X_train)
    # Scale x_new to [0, 1]^d matching gaussian_process_fit
    xs = Float64[hi[j] > lo[j] ? (x_new[j] - lo[j]) / (hi[j] - lo[j]) : 0.5 for j in 1:d]
    # Rebuild R and Rinv from gp.theta, gp.nugget
    R = Matrix{Float64}(undef, n, n)
    for i in 1:n, j in 1:n
        R[i, j] = i == j ? 1.0 + gp.nugget : exp(-sum(gp.theta[k] * (X_train[i, k] - X_train[j, k])^2 for k in 1:d))
    end
    F = LinearAlgebra.cholesky(LinearAlgebra.Symmetric(R))
    r_vec = Float64[exp(-sum(gp.theta[k] * (X_train[i, k] - xs[k])^2 for k in 1:d)) for i in 1:n]
    alpha = F \ (y_train .- gp.mu)
    pred = gp.mu + dot(r_vec, alpha)
    v = F \ r_vec
    s2 = max(gp.sigma2 * (1.0 + gp.nugget - dot(r_vec, v)), 1e-12)
    return pred, sqrt(s2)
end

function _expected_improvement(μ::Float64, σ::Float64, f_best::Float64)
    σ < 1e-10 && return max(μ - f_best, 0.0)
    z = (μ - f_best) / σ
    nd = Distributions.Normal()
    return max(0.0, (μ - f_best) * Distributions.cdf(nd, z) + σ * Distributions.pdf(nd, z))
end

function _response_goal_desirability(vals::Vector{Float64}, goal::Symbol)
    lo, hi = extrema(vals)
    span = max(hi - lo, 1e-9)
    lim = if goal === :minimize
        (goal = :minimize, low = lo, mid = lo + 0.5 * span, high = hi)
    elseif goal === :match_target
        (goal = :match_target, low = lo, mid = lo + 0.5 * span, high = hi)
    else
        (goal = :maximize, low = lo, mid = lo + 0.5 * span, high = hi)
    end
    return lim
end

function _eval_desirability(val::Float64, lim)
    lo, mid, hi = lim.low, lim.mid, lim.high
    if lim.goal === :minimize
        val <= lo && return 1.0
        val >= hi && return 0.0
        return clamp((hi - val) / max(hi - lo, 1e-12), 0.0, 1.0)
    elseif lim.goal === :match_target
        val <= lo || val >= hi && return 0.0
        return val <= mid ? clamp((val - lo) / max(mid - lo, 1e-12), 0.0, 1.0) :
                            clamp((hi - val) / max(hi - mid, 1e-12), 0.0, 1.0)
    else
        val <= lo && return 0.0
        val >= hi && return 1.0
        return clamp((val - lo) / max(hi - lo, 1e-12), 0.0, 1.0)
    end
end

function _bo_purpose(reason::String)
    reason == "Historical" && return "Historical"
    (occursin("Space Filling", reason) || reason == "Exploration") && return "Exploration"
    (occursin("Replicate", reason) || reason == "Repeat Best") && return "Repeat Best"
    return "Exploitation"
end

"""
    bayesian_optimization_step(dt, ys, xs; batch_size=1, goals=Dict(), seed=42)

Fit GP surrogates (`gaussian_process_fit`) for each response `y ∈ ys`, compute
Observed Joint Desirability & LOO diagnostics (`LOO RSq`, `Meas Error`), and
propose the next `batch_size` candidate runs via Expected Improvement,
MaxPro Space Filling, and Replicate Best.
"""
function bayesian_optimization_step(dt::DataTable, ys::AbstractVector{Symbol}, xs::AbstractVector{Symbol};
                                    batch_size::Int = 1, goals::Dict{Symbol,Symbol} = Dict{Symbol,Symbol}(),
                                    bounds::Union{Nothing,Vector{Tuple{Float64,Float64}}} = nothing,
                                    inference::Symbol = :fast, n_samples::Int = 60, seed::Int = 42)
    (!isempty(ys) && !isempty(xs)) || throw(ArgumentError("Bayesian Optimization requires at least one Y and one X column."))
    n_all = QFData.n_rows(dt)
    cols = vcat(collect(ys), collect(xs))
    keep = [i for i in 1:n_all if all(c -> let v = column(dt, c).data[i]; v isa Real && isfinite(v) end, cols)]
    n = length(keep); d = length(xs)
    n >= max(3, d + 1) || throw(ArgumentError("Bayesian Optimization requires at least $(max(3, d + 1)) complete rows."))
    Xraw = hcat([Float64[Float64(column(dt, x).data[i]) for i in keep] for x in xs]...)
    lo = bounds === nothing ? Float64[minimum(Xraw[:, j]) for j in 1:d] : Float64[b[1] for b in bounds]
    hi = bounds === nothing ? Float64[maximum(Xraw[:, j]) for j in 1:d] : Float64[b[2] for b in bounds]
    Xsc = hcat([hi[j] > lo[j] ? (Xraw[:, j] .- lo[j]) ./ (hi[j] - lo[j]) : fill(0.5, n) for j in 1:d]...)

    gps = Dict{Symbol,Any}()
    lims = Dict{Symbol,Any}()
    yvecs = Dict{Symbol,Vector{Float64}}()
    backend_used = "Profiled MLE GP"
    for y in ys
        yv = Float64[Float64(column(dt, y).data[i]) for i in keep]
        yvecs[y] = yv
        lims[y] = _response_goal_desirability(yv, get(goals, y, :maximize))
        gp = _fit_gp_for_bo(dt, y, xs, Xsc, yv, keep; inference = inference, n_samples = n_samples, seed = seed)
        gps[y] = gp
        backend_used = gp.backend
    end
    # Observed Joint Desirability (geometric mean across responses)
    obs_des = Float64[let prod_d = prod(max(_eval_desirability(yvecs[y][i], lims[y]), 1e-6) for y in ys)
                          prod_d^(1.0 / length(ys))
                      end for i in 1:n]
    best_idx = argmax(obs_des)
    f_best = obs_des[best_idx]

    # Pre-compute Cholesky per GP for fast candidate scoring
    gp_solvers = Dict{Symbol,Tuple{Any,Vector{Float64}}}()
    for y in ys
        gp = gps[y]
        R = Matrix{Float64}(undef, n, n)
        for i in 1:n, j in 1:n
            R[i, j] = i == j ? 1.0 + gp.nugget : exp(-sum(gp.theta[k] * (Xsc[i, k] - Xsc[j, k])^2 for k in 1:d))
        end
        F = LinearAlgebra.cholesky(LinearAlgebra.Symmetric(R))
        gp_solvers[y] = (F, F \ (yvecs[y] .- gp.mu))
    end
    function score_cand(x::Vector{Float64})
        xs_c = Float64[hi[j] > lo[j] ? (x[j] - lo[j]) / (hi[j] - lo[j]) : 0.5 for j in 1:d]
        d_mean = 1.0; d_var = 0.0
        for y in ys
            gp = gps[y]; F, alpha = gp_solvers[y]
            rv = Float64[exp(-sum(gp.theta[k] * (Xsc[i, k] - xs_c[k])^2 for k in 1:d)) for i in 1:n]
            μ = gp.mu + dot(rv, alpha)
            σ = sqrt(max(gp.sigma2 * (1.0 + gp.nugget - dot(rv, F \ rv)), 1e-12))
            dy = max(_eval_desirability(μ, lims[y]), 1e-6)
            d_mean *= dy
            # Scale uncertainty into [0, 1] desirability units
            span = max(lims[y].high - lims[y].low, 1e-9)
            d_var += (σ / span)^2
        end
        dm = d_mean^(1.0 / length(ys))
        ds = sqrt(d_var / length(ys))
        ei = _expected_improvement(dm, ds, f_best)
        min_dist = minimum(LinearAlgebra.norm(Xsc[i, :] .- xs_c) for i in 1:n)
        return (x = x, xsc = xs_c, pred_des = dm, sd_des = ds, ei = ei, min_dist = min_dist)
    end

    rng = Random.MersenneTwister(seed)
    n_cands = max(120, 40 * d)
    cands = [score_cand(Float64[lo[j] + rand(rng) * (hi[j] - lo[j]) for j in 1:d]) for _ in 1:n_cands]
    # Add local perturbations around the current best point for sharp exploitation
    for _ in 1:30
        pt = Float64[clamp(Xraw[best_idx, j] + 0.1 * (hi[j] - lo[j]) * randn(rng), lo[j], hi[j]) for j in 1:d]
        push!(cands, score_cand(pt))
    end

    proposals = NamedTuple[]
    chosen_sc = Vector{Float64}[]
    bs = clamp(batch_size, 1, 20)
    for b in 1:bs
        # Candidate 1 = Max Expected Improvement; subsequent batch members mix Exploration (MaxPro) & Exploitation
        best_c = nothing
        reason = "Max Expected Improvement"
        if b == 1
            best_c = cands[argmax([c.ei for c in cands])]
            if best_c.ei < 1e-5 && best_c.min_dist < 0.05
                reason = "Replicate Best Training Run"
                best_c = score_cand(vec(Xraw[best_idx, :]))
            end
        elseif iseven(b)
            # Exploration: maximize min distance to existing + already chosen batch points
            best_d = -1.0
            for c in cands
                md = c.min_dist
                for ch in chosen_sc; md = min(md, LinearAlgebra.norm(c.xsc .- ch)); end
                if md > best_d; best_d = md; best_c = c; end
            end
            reason = "MaxPro Space Filling"
        else
            # Penalized EI away from already chosen batch points
            best_s = -1.0
            for c in cands
                pen = isempty(chosen_sc) ? 1.0 : minimum(1.0 - exp(-5.0 * sum(abs2, c.xsc .- ch)) for ch in chosen_sc)
                sc = c.ei * pen
                if sc > best_s; best_s = sc; best_c = c; end
            end
            reason = "Max Desirability Std Dev"
        end
        push!(chosen_sc, best_c.xsc)
        push!(proposals, (x = best_c.x, pred_des = best_c.pred_des, sd_des = best_c.sd_des,
                          ei = best_c.ei, reason = reason, purpose = _bo_purpose(reason)))
    end
    diag = [(y = String(y), loo_r2 = gps[y].rsquare, meas_error = gps[y].rmse, nugget = gps[y].nugget) for y in ys]
    return (n = n, d = d, ys = String.(ys), xs = String.(xs), rows = keep,
            obs_des = obs_des, best_des = f_best, best_row = keep[best_idx],
            diagnostics = diag, proposals = proposals, bounds = [(lo[j], hi[j]) for j in 1:d],
            backend = backend_used)
end
