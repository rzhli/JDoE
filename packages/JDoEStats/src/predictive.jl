# ---------------------------------------------------------------------------
# Predictive, consumer-research & rare-event kernels built directly on
# installed dependency APIs: Optim, Distributions, StatsBase, MultivariateStats.
# ---------------------------------------------------------------------------

# 1. Single-Hidden-Layer TanH Neural Network (Optim.LBFGS + StatsBase.zscore) -

function neural_fit(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol};
                    hidden::Int = 3, penalty::Float64 = 0.01)
    isempty(xs) && throw(ArgumentError("Neural requires at least one numeric X predictor."))
    n_all = JDoEData.n_rows(dt)
    is_cat = column_kind(column(dt, y)) !== :continuous
    keep = [i for i in 1:n_all if !ismissing(column(dt, y).data[i]) &&
            all(x -> let v = column(dt, x).data[i]; v isa Real && isfinite(v) end, xs)]
    n = length(keep)
    d = length(xs)
    n >= 6 || throw(ArgumentError("Neural requires at least 6 complete rows."))
    X = hcat([let v = Float64[Float64(column(dt, x).data[i]) for i in keep]
                  std(v) > 0 ? StatsBase.zscore(v) : zeros(n)
              end for x in xs]...)
    H = clamp(hidden, 1, 12)
    rng = Random.MersenneTwister(12345)
    if !is_cat
        yv = Float64[Float64(column(dt, y).data[i]) for i in keep]
        ym, ys = mean(yv), max(std(yv), 1e-12)
        yz = (yv .- ym) ./ ys
        n_par = H * d + H + H + 1
        θ0 = 0.2 .* randn(rng, n_par)
        function pred_reg(θ)
            W1 = reshape(view(θ, 1:(H * d)), d, H)
            b1 = view(θ, (H * d + 1):(H * d + H))
            w2 = view(θ, (H * d + H + 1):(H * d + 2H))
            b2 = θ[end]
            Hact = tanh.(X * W1 .+ b1')
            return Hact * w2 .+ b2
        end
        obj(θ) = begin
            r = pred_reg(θ) .- yz
            0.5 * sum(abs2, r) / n + 0.5 * penalty * sum(abs2, θ)
        end
        opt = Optim.optimize(obj, θ0, Optim.LBFGS(), Optim.Options(iterations = 200))
        yhat = ym .+ ys .* pred_reg(Optim.minimizer(opt))
        rmse = StatsBase.rmsd(yv, yhat)
        mad = StatsBase.meanad(yv, yhat)
        sst = sum(abs2, yv .- ym)
        r2 = sst > 0 ? 1.0 - sum(abs2, yv .- yhat) / sst : NaN
        return (categorical = false, n = n, hidden = H, penalty = penalty, rows = keep,
                actual = yv, fitted = yhat, rsquare = r2, rmse = rmse, mad = mad,
                sse = sum(abs2, yv .- yhat), converged = Optim.converged(opt))
    else
        y_str = String[string(column(dt, y).data[i]) for i in keep]
        classes = sort!(unique(y_str))
        C = length(classes)
        C >= 2 || throw(ArgumentError("Neural classification requires at least 2 response classes."))
        cmap = Dict(c => idx for (idx, c) in enumerate(classes))
        y_idx = Int[cmap[s] for s in y_str]
        n_par = H * d + H + H * C + C
        θ0 = 0.2 .* randn(rng, n_par)
        function logits(θ)
            W1 = reshape(view(θ, 1:(H * d)), d, H)
            b1 = view(θ, (H * d + 1):(H * d + H))
            W2 = reshape(view(θ, (H * d + H + 1):(H * d + H + H * C)), H, C)
            b2 = view(θ, (H * d + H + H * C + 1):n_par)
            return tanh.(X * W1 .+ b1') * W2 .+ b2'
        end
        obj_cls(θ) = begin
            L = logits(θ)
            nll = 0.0
            for i in 1:n
                row = view(L, i, :)
                m = maximum(row)
                nll += -(row[y_idx[i]] - m - log(sum(exp.(row .- m))))
            end
            nll / n + 0.5 * penalty * sum(abs2, θ)
        end
        opt = Optim.optimize(obj_cls, θ0, Optim.LBFGS(), Optim.Options(iterations = 200))
        L = logits(Optim.minimizer(opt))
        pred_idx = Int[argmax(view(L, i, :)) for i in 1:n]
        acc = count(i -> pred_idx[i] == y_idx[i], 1:n) / n
        conf = zeros(Int, C, C)
        for i in 1:n; conf[y_idx[i], pred_idx[i]] += 1; end
        return (categorical = true, n = n, hidden = H, penalty = penalty, classes = classes,
                accuracy = acc, misclassification = 1.0 - acc, confusion = conf,
                converged = Optim.converged(opt))
    end
end

# 2. Naive Bayes (Distributions.fit_mle(Normal) + logpdf + StatsBase.countmap)

function naive_bayes_fit(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol})
    isempty(xs) && throw(ArgumentError("Naive Bayes requires at least one X predictor."))
    n_all = JDoEData.n_rows(dt)
    keep = [i for i in 1:n_all if !ismissing(column(dt, y).data[i]) &&
            all(x -> !ismissing(column(dt, x).data[i]), xs)]
    n = length(keep)
    n >= 4 || throw(ArgumentError("Naive Bayes requires at least 4 complete rows."))
    y_str = String[string(column(dt, y).data[i]) for i in keep]
    cmap_cnt = StatsBase.countmap(y_str)
    classes = sort!(collect(keys(cmap_cnt)))
    C = length(classes)
    C >= 2 || throw(ArgumentError("Naive Bayes requires at least 2 response classes."))
    priors = Float64[cmap_cnt[c] / n for c in classes]
    # Fit per-class feature likelihoods via Distributions.fit_mle(Normal) or Laplace-smoothed countmap
    is_num = Bool[column_kind(column(dt, x)) === :continuous for x in xs]
    num_dists = Dict{Tuple{Int,Int},Distributions.Normal}()
    cat_probs = Dict{Tuple{Int,Int},Dict{String,Float64}}()
    cat_levels = Dict{Int,Int}()
    for (j, x) in enumerate(xs)
        col = column(dt, x).data
        if is_num[j]
            all_v = Float64[Float64(col[i]) for i in keep if col[i] isa Real && isfinite(col[i])]
            fallback_s = max(std(all_v), 1e-6)
            for (ci, cls) in enumerate(classes)
                vc = Float64[Float64(col[keep[k]]) for k in 1:n if y_str[k] == cls && col[keep[k]] isa Real && isfinite(col[keep[k]])]
                d_fit = length(vc) >= 2 && std(vc) > 1e-8 ?
                    Distributions.fit_mle(Distributions.Normal, vc) :
                    Distributions.Normal(isempty(vc) ? mean(all_v) : mean(vc), fallback_s)
                num_dists[(ci, j)] = d_fit
            end
        else
            all_lv = unique(String[string(col[i]) for i in keep])
            L = max(length(all_lv), 1)
            cat_levels[j] = L
            for (ci, cls) in enumerate(classes)
                vc = String[string(col[keep[k]]) for k in 1:n if y_str[k] == cls]
                cm = StatsBase.countmap(vc)
                denom = length(vc) + L
                cat_probs[(ci, j)] = Dict(lv => (get(cm, lv, 0) + 1.0) / denom for lv in all_lv)
            end
        end
    end
    class_idx = Dict(c => i for (i, c) in enumerate(classes))
    conf = zeros(Int, C, C)
    for k in 1:n
        lp = Float64[log(max(priors[ci], 1e-12)) for ci in 1:C]
        for (j, x) in enumerate(xs)
            v = column(dt, x).data[keep[k]]
            for ci in 1:C
                if is_num[j]
                    lp[ci] += Distributions.logpdf(num_dists[(ci, j)], Float64(v))
                else
                    pm = cat_probs[(ci, j)]
                    lp[ci] += log(get(pm, string(v), 1.0 / (cmap_cnt[classes[ci]] + cat_levels[j])))
                end
            end
        end
        conf[class_idx[y_str[k]], argmax(lp)] += 1
    end
    acc = sum(LinearAlgebra.diag(conf)) / n
    return (n = n, classes = classes, priors = priors, confusion = conf,
            accuracy = acc, misclassification = 1.0 - acc)
end

# 3. Association Analysis (Apriori via StatsBase.countmap) --------------------

function apriori_rules(dt::DataTable, item_col::Symbol, id_col::Symbol;
                       min_support::Float64 = 0.05, min_confidence::Float64 = 0.2)
    baskets = Dict{String,Set{String}}()
    for i in 1:JDoEData.n_rows(dt)
        idv = column(dt, id_col).data[i]
        itv = column(dt, item_col).data[i]
        (ismissing(idv) || ismissing(itv)) && continue
        push!(get!(baskets, string(idv), Set{String}()), string(itv))
    end
    n_tx = length(baskets)
    n_tx >= 2 || throw(ArgumentError("Association Analysis requires at least 2 non-empty transactions."))
    flat_items = String[it for b in values(baskets) for it in b]
    item_cnt = StatsBase.countmap(flat_items)
    freq_items = sort!([it for (it, c) in item_cnt if c / n_tx >= min_support])
    pair_cnt = Dict{Tuple{String,String},Int}()
    for b in values(baskets)
        present = sort!([it for it in b if it in freq_items])
        for i in 1:(length(present) - 1), j in (i + 1):length(present)
            k = (present[i], present[j])
            pair_cnt[k] = get(pair_cnt, k, 0) + 1
        end
    end
    rules = NamedTuple[]
    for ((a, b), c_ab) in pair_cnt
        sup = c_ab / n_tx
        sup < min_support && continue
        sup_a = item_cnt[a] / n_tx
        sup_b = item_cnt[b] / n_tx
        for (cond, cons, sup_cond, sup_cons) in ((a, b, sup_a, sup_b), (b, a, sup_b, sup_a))
            conf = sup / sup_cond
            conf >= min_confidence || continue
            push!(rules, (condition = cond, consequent = cons, support = sup,
                          confidence = conf, lift = conf / sup_cons, count = c_ab))
        end
    end
    sort!(rules; by = r -> (-r.lift, -r.confidence, -r.support))
    return (n_transactions = n_tx, n_items = length(item_cnt),
            frequent_items = [(item = it, count = item_cnt[it], support = item_cnt[it] / n_tx) for it in freq_items],
            rules = rules)
end

# 4. Multivariate Embedding (PCA init + Optim.LBFGS Sammon stress) ------------

function nonlinear_embedding(dt::DataTable, cols::AbstractVector{Symbol}; dims::Int = 2)
    X, _, rows = _numeric_matrix(dt, cols)
    n, p = size(X)
    (n >= 4 && p >= 2) || throw(ArgumentError("Multivariate Embedding requires at least 4 rows and 2 continuous columns."))
    Z = hcat([std(X[:, j]) > 0 ? StatsBase.zscore(X[:, j]) : zeros(n) for j in 1:p]...)
    k = min(dims, p, n - 1)
    pca = MultivariateStats.fit(MultivariateStats.PCA, permutedims(Z); maxoutdim = k)
    Y0 = permutedims(MultivariateStats.predict(pca, permutedims(Z)))
    if size(Y0, 2) < k
        Y0 = hcat(Y0, zeros(n, k - size(Y0, 2)))
    end
    D = [LinearAlgebra.norm(Z[i, :] .- Z[j, :]) for i in 1:n, j in 1:n]
    dsum = max(sum(D[i, j] for i in 1:(n - 1) for j in (i + 1):n), 1e-12)
    function sammon_stress(v)
        Y = reshape(v, n, k)
        s = 0.0
        for i in 1:(n - 1), j in (i + 1):n
            dij = D[i, j]
            dij < 1e-12 && continue
            dh = sqrt(sum((Y[i, m] - Y[j, m])^2 for m in 1:k) + 1e-12)
            s += (dij - dh)^2 / dij
        end
        return s / dsum
    end
    opt = Optim.optimize(sammon_stress, vec(Y0), Optim.LBFGS(), Optim.Options(iterations = 120))
    coords = reshape(Optim.minimizer(opt), n, k)
    return (n = n, dims = k, rows = rows, coordinates = coords, stress = Optim.minimum(opt))
end

# 5. Rare Event Control Chart (Distributions.Geometric / Weibull) -------------

function rare_event_chart(vals::AbstractVector; kind::Symbol = :auto)
    y = Float64[Float64(v) for v in vals if v isa Real && isfinite(v) && v >= 0]
    length(y) >= 4 || throw(ArgumentError("Rare Event Control Chart requires at least 4 non-negative observations."))
    use_g = kind === :g || (kind === :auto && all(isinteger, y))
    if use_g
        p_hat = clamp(1.0 / (mean(y) + 1.0), 1e-6, 1.0 - 1e-6)
        dist = Distributions.Geometric(p_hat)
        lcl = Float64(Distributions.quantile(dist, 0.00135))
        cl = Float64(Distributions.quantile(dist, 0.5))
        ucl = Float64(Distributions.quantile(dist, 0.99865))
        label = "G Chart (Geometric)"
    else
        pos = [v for v in y if v > 0]
        length(pos) >= 4 || throw(ArgumentError("T Chart requires at least 4 strictly positive times between events."))
        y = pos
        dist = Distributions.fit_mle(Distributions.Weibull, y)
        lcl = Float64(Distributions.quantile(dist, 0.00135))
        cl = Float64(Distributions.quantile(dist, 0.5))
        ucl = Float64(Distributions.quantile(dist, 0.99865))
        label = "T Chart (Weibull)"
    end
    n = length(y)
    viol = [i for i in 1:n if y[i] > ucl || y[i] < lcl]
    return (label = label, labels = Any[string(i) for i in 1:n], statistic = y,
            center = fill(cl, n), lcl = fill(lcl, n), ucl = fill(ucl, n),
            cl_val = cl, lcl_val = lcl, ucl_val = ucl, violations = viol)
end

# 6. Choice Modeling (Conditional Logit via Optim.BFGS + Distributions.Chisq) -

function choice_logit_fit(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol}, set_col::Symbol)
    isempty(xs) && throw(ArgumentError("Choice requires at least one numeric attribute X column."))
    n_all = JDoEData.n_rows(dt)
    keep = [i for i in 1:n_all if !ismissing(column(dt, set_col).data[i]) &&
            let v = column(dt, y).data[i]; v isa Real && isfinite(v) end &&
            all(x -> let v = column(dt, x).data[i]; v isa Real && isfinite(v) end, xs)]
    length(keep) >= 4 || throw(ArgumentError("Choice requires at least 4 complete rows."))
    sets = Dict{String,Vector{Int}}()
    for i in keep
        push!(get!(sets, string(column(dt, set_col).data[i]), Int[]), i)
    end
    valid_sets = [idxs for idxs in values(sets) if length(idxs) >= 2 && sum(Float64(column(dt, y).data[i]) for i in idxs) > 0]
    length(valid_sets) >= 2 || throw(ArgumentError("Choice requires at least 2 choice sets with >= 2 alternatives and positive chosen counts."))
    p = length(xs)
    Xfull = Dict(i => Float64[Float64(column(dt, x).data[i]) for x in xs] for i in keep)
    Yfull = Dict(i => Float64(column(dt, y).data[i]) for i in keep)
    function nll(β)
        loss = 0.0
        for idxs in valid_sets
            u = Float64[dot(Xfull[i], β) for i in idxs]
            m = maximum(u)
            lse = m + log(sum(exp.(u .- m)))
            for (k, i) in enumerate(idxs)
                Yfull[i] > 0 && (loss -= Yfull[i] * (u[k] - lse))
            end
        end
        return loss + 1e-4 * sum(abs2, β)
    end
    opt = Optim.optimize(nll, zeros(p), Optim.BFGS(), Optim.Options(iterations = 200))
    β = Optim.minimizer(opt)
    # Fisher information matrix I(β) = Σ_s Σ_i w_s * p_i (x_i - x̄)(x_i - x̄)'
    info = 2e-4 * Matrix{Float64}(LinearAlgebra.I, p, p)
    for idxs in valid_sets
        u = Float64[dot(Xfull[i], β) for i in idxs]
        m = maximum(u); ex = exp.(u .- m); pr = ex ./ sum(ex)
        w = sum(Yfull[i] for i in idxs)
        xbar = sum(pr[k] .* Xfull[idxs[k]] for k in eachindex(idxs))
        for k in eachindex(idxs)
            d = Xfull[idxs[k]] .- xbar
            info += w * pr[k] * (d * d')
        end
    end
    cov = LinearAlgebra.pinv(LinearAlgebra.Symmetric(info))
    se = sqrt.(max.(LinearAlgebra.diag(cov), 1e-12))
    wald = (β ./ se) .^ 2
    pvals = [Distributions.ccdf(Distributions.Chisq(1), w) for w in wald]
    return (n_sets = length(valid_sets), names = String.(xs), estimate = β, stderr = se,
            wald_chisq = wald, p_value = pvals, neg2loglik = 2.0 * Optim.minimum(opt))
end

# 7. MaxDiff (Best-Worst Scaling via StatsBase.countmap + Optim.BFGS) ---------

function maxdiff_fit(dt::DataTable, y::Symbol, item_col::Symbol)
    n_all = JDoEData.n_rows(dt)
    items = String[]; scores = Float64[]
    for i in 1:n_all
        it = column(dt, item_col).data[i]; sv = column(dt, y).data[i]
        (!ismissing(it) && sv isa Real && isfinite(sv)) || continue
        push!(items, string(it)); push!(scores, Float64(sv))
    end
    length(items) >= 4 || throw(ArgumentError("MaxDiff requires at least 4 complete rows."))
    shown = StatsBase.countmap(items)
    levels = sort!(collect(keys(shown)))
    K = length(levels)
    K >= 2 || throw(ArgumentError("MaxDiff requires at least 2 distinct items."))
    best_c = Dict(lv => count(i -> items[i] == lv && scores[i] > 0, eachindex(items)) for lv in levels)
    worst_c = Dict(lv => count(i -> items[i] == lv && scores[i] < 0, eachindex(items)) for lv in levels)
    # Fit centered marginal utility u (last item fixed to 0) matching observed Best/(Best+Worst) via Optim.BFGS
    function obj(u_free)
        u = vcat(u_free, 0.0)
        u = u .- mean(u)
        loss = 0.0
        for (j, lv) in enumerate(levels)
            b = best_c[lv]; w = worst_c[lv]
            p = 1.0 / (1.0 + exp(-clamp(u[j], -30.0, 30.0)))
            loss -= b * log(max(p, 1e-12)) + w * log(max(1.0 - p, 1e-12))
        end
        return loss + 1e-3 * sum(abs2, u)
    end
    opt = Optim.optimize(obj, zeros(K - 1), Optim.BFGS(), Optim.Options(iterations = 200))
    u = vcat(Optim.minimizer(opt), 0.0)
    u .-= mean(u)
    shares = exp.(u) ./ sum(exp.(u))
    bw_score = Float64[(best_c[lv] - worst_c[lv]) / max(shown[lv], 1) for lv in levels]
    ord = sortperm(u; rev = true)
    return (items = levels[ord], utility = u[ord], share = shares[ord], bw_score = bw_score[ord],
            best_count = Int[best_c[lv] for lv in levels[ord]],
            worst_count = Int[worst_c[lv] for lv in levels[ord]],
            shown_count = Int[shown[lv] for lv in levels[ord]])
end

# 8. Multiple Factor Analysis (MFA via MultivariateStats.PCA) -----------------

function mfa_fit(dt::DataTable, cols::AbstractVector{Symbol}; n_blocks::Int = 2)
    X, names, rows = _numeric_matrix(dt, cols)
    n, p = size(X)
    (n >= 4 && p >= 2) || throw(ArgumentError("Multiple Factor Analysis requires at least 4 rows and 2 continuous columns."))
    Z = hcat([std(X[:, j]) > 0 ? StatsBase.zscore(X[:, j]) : zeros(n) for j in 1:p]...)
    nb = clamp(n_blocks, 2, p)
    # Partition columns evenly into `nb` blocks, weighting each block by 1 / sqrt(λ_1) via MultivariateStats.PCA
    bsize = cld(p, nb)
    blocks = [collect(i:min(i + bsize - 1, p)) for i in 1:bsize:p]
    W = copy(Z)
    block_sv = Float64[]
    for blk in blocks
        Zb = Z[:, blk]
        pca_b = MultivariateStats.fit(MultivariateStats.PCA, permutedims(Zb); maxoutdim = 1)
        λ1 = isempty(MultivariateStats.eigvals(pca_b)) ? 1.0 : max(MultivariateStats.eigvals(pca_b)[1], 1e-12)
        sv1 = sqrt(λ1)
        push!(block_sv, sv1)
        W[:, blk] ./= sv1
    end
    k = min(2, p, n - 1)
    pca_all = MultivariateStats.fit(MultivariateStats.PCA, permutedims(W); maxoutdim = k)
    scores = permutedims(MultivariateStats.predict(pca_all, permutedims(W)))
    eig = MultivariateStats.eigvals(pca_all)
    tot = max(MultivariateStats.tprincipalvar(pca_all) + MultivariateStats.tresidualvar(pca_all), 1e-12)
    block_info = [(block = "Block $bi", columns = join(names[blk], ", "), first_sv = block_sv[bi],
                   weight = 1.0 / block_sv[bi]^2) for (bi, blk) in enumerate(blocks)]
    return (n = n, rows = rows, scores = scores, eigenvalues = eig,
            pct_var = 100.0 .* eig ./ tot, blocks = block_info)
end
