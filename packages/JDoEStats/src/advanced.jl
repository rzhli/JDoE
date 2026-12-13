# ---------------------------------------------------------------------------
# Priority 2C statistical & DOE kernels (kept cleanly in JDoEStats so
# LinearAlgebra / Distributions / Statistics stay in the statistics layer):
#   - stepwise_fit (Forward / Backward / Mixed on Fit Model effects)
#   - manova_fit (Multi-response MANOVA: Wilks' Λ, Pillai, Hotelling-Lawley, Roy)
#   - normal_mixtures (EM multivariate Gaussian Mixture Model)
#   - cluster_variables (Correlation-based variable clustering)
#   - mca_fit (Multiple Correspondence Analysis via Burt/Indicator SVD)
#   - taguchi_design / taguchi_arrays (L4, L8, L9, L12, L16, L27 orthogonal arrays)
#   - bibd_design (Balanced Incomplete Block Design)
# ---------------------------------------------------------------------------

# 1. Stepwise Regression ------------------------------------------------------

function stepwise_fit(dt::DataTable, y, effects::AbstractVector{<:AbstractString};
                      direction::Symbol = :forward, criterion::Symbol = :pvalue,
                      p_enter::Real = 0.25, p_leave::Real = 0.10,
                      center_polynomials::Bool = true, level::Real = 0.95)
    direction in (:forward, :backward, :mixed) ||
        throw(ArgumentError("Stepwise direction must be :forward, :backward or :mixed."))
    criterion in (:pvalue, :aicc, :bic) ||
        throw(ArgumentError("Stepwise criterion must be :pvalue, :aicc or :bic."))
    cand = String[String(e) for e in effects]
    isempty(cand) && throw(ArgumentError("Stepwise requires at least one candidate effect."))
    # Null model metrics (intercept only)
    yv = Float64[Float64(v) for v in column(dt, Symbol(y)).data if v isa Real && isfinite(v)]
    n0 = length(yv)
    n0 >= 3 || throw(ArgumentError("Stepwise requires at least 3 finite observations."))
    sse0 = sum((yv .- mean(yv)).^2)
    null_aicc = n0 * log(max(sse0 / n0, 1e-300)) + 4.0 + (n0 > 3 ? 12.0 / (n0 - 3) : 0.0)
    null_bic = n0 * log(max(sse0 / n0, 1e-300)) + 2.0 * log(n0)

    active = direction === :backward ? copy(cand) : String[]
    history = NamedTuple[]
    step_num = 0
    max_steps = 4 * length(cand)

    current_fit() = isempty(active) ? nothing :
        fit_model(dt, y, active; center_polynomials = center_polynomials, level = level)

    cur_score(f) = f === nothing ? (criterion === :bic ? null_bic : null_aicc) :
                   (criterion === :bic ? f.bic : f.aicc)

    while step_num < max_steps
        changed = false
        cf = current_fit()
        c_sc = cur_score(cf)

        # Try forward enter
        if direction in (:forward, :mixed)
            remaining = [e for e in cand if !(e in active)]
            if !isempty(remaining)
                best_e = ""; best_p = Inf; best_f = nothing; best_sc = Inf
                for e in remaining
                    trial = vcat(active, [e])
                    f = try fit_model(dt, y, trial; center_polynomials = center_polynomials, level = level) catch; continue end
                    # Find p-value for the newly added effect
                    et = findfirst(t -> true, reverse(f.effect_tests))
                    p_val = isempty(f.effect_tests) ? 1.0 : f.effect_tests[end].p
                    sc = cur_score(f)
                    if criterion === :pvalue
                        if isfinite(p_val) && p_val < best_p
                            best_p = p_val; best_e = e; best_f = f; best_sc = sc
                        end
                    else
                        if isfinite(sc) && sc < best_sc
                            best_sc = sc; best_p = p_val; best_e = e; best_f = f
                        end
                    end
                end
                admit = best_f !== nothing && (criterion === :pvalue ? best_p <= p_enter : best_sc < c_sc - 1e-9)
                if admit
                    push!(active, best_e)
                    step_num += 1
                    push!(history, (step = step_num, effect = best_e, action = "Entered",
                                    pvalue = best_p, rsquare = best_f.rsquare, aicc = best_f.aicc, bic = best_f.bic))
                    changed = true
                    cf = best_f; c_sc = best_sc
                end
            end
        end

        # Try backward remove
        if direction in (:backward, :mixed) && !isempty(active)
            f = cf === nothing ? current_fit() : cf
            if f !== nothing && !isempty(f.effect_tests)
                worst_idx = 0; worst_p = -1.0; best_rem_sc = Inf; best_rem_f = nothing
                if criterion === :pvalue
                    for (i, t) in enumerate(f.effect_tests)
                        if isfinite(t.p) && t.p > worst_p
                            worst_p = t.p; worst_idx = i
                        end
                    end
                    if worst_idx > 0 && worst_p > p_leave
                        rem_e = active[worst_idx]
                        deleteat!(active, worst_idx)
                        nf = current_fit()
                        step_num += 1
                        push!(history, (step = step_num, effect = rem_e, action = "Removed",
                                        pvalue = worst_p,
                                        rsquare = nf === nothing ? 0.0 : nf.rsquare,
                                        aicc = nf === nothing ? null_aicc : nf.aicc,
                                        bic = nf === nothing ? null_bic : nf.bic))
                        changed = true
                    end
                else
                    for i in eachindex(active)
                        trial = [active[j] for j in eachindex(active) if j != i]
                        nf = isempty(trial) ? nothing :
                             (try fit_model(dt, y, trial; center_polynomials = center_polynomials, level = level) catch; continue end)
                        sc = cur_score(nf)
                        if sc < best_rem_sc
                            best_rem_sc = sc; worst_idx = i; best_rem_f = nf
                            worst_p = i <= length(f.effect_tests) ? f.effect_tests[i].p : NaN
                        end
                    end
                    if worst_idx > 0 && best_rem_sc < c_sc - 1e-9
                        rem_e = active[worst_idx]
                        deleteat!(active, worst_idx)
                        step_num += 1
                        push!(history, (step = step_num, effect = rem_e, action = "Removed",
                                        pvalue = worst_p,
                                        rsquare = best_rem_f === nothing ? 0.0 : best_rem_f.rsquare,
                                        aicc = best_rem_f === nothing ? null_aicc : best_rem_f.aicc,
                                        bic = best_rem_f === nothing ? null_bic : best_rem_f.bic))
                        changed = true
                    end
                end
            end
        end
        changed || break
    end
    final_fit = isempty(active) ? nothing :
        fit_model(dt, y, active; center_polynomials = center_polynomials, level = level)
    return (selected = active, history = history, fit = final_fit,
            direction = direction, criterion = criterion, p_enter = Float64(p_enter), p_leave = Float64(p_leave))
end

# 2. Multi-Response MANOVA ----------------------------------------------------

function _manova_stats_from_eigs(λs::Vector{Float64}, p::Int, q::Int, df_e::Int)
    eigs = [max(0.0, v) for v in λs if isfinite(v)]
    s = min(p, q)
    # Wilks' Lambda
    wilks = prod(1.0 / (1.0 + λ) for λ in eigs; init = 1.0)
    # Pillai's Trace
    pillai = sum(λ / (1.0 + λ) for λ in eigs; init = 0.0)
    # Hotelling-Lawley Trace
    hl = sum(λ for λ in eigs; init = 0.0)
    # Roy's Max Root
    roy = isempty(eigs) ? 0.0 : maximum(eigs)

    # Rao's F approximation for Wilks' Lambda
    t_val = (p^2 * q^2 - 4) > 0 ? sqrt((p^2 * q^2 - 4) / (p^2 + q^2 - 5)) : 1.0
    m = df_e - (p - q + 1) / 2.0
    df1_w = Float64(p * q)
    df2_w = max(1.0, m * t_val - (p * q - 2) / 2.0)
    w_root = wilks^(1.0 / t_val)
    f_w = w_root > 0 ? ((1.0 - w_root) / w_root) * (df2_w / df1_w) : Inf
    p_w = isfinite(f_w) && f_w >= 0 ? Distributions.ccdf(Distributions.FDist(df1_w, df2_w), f_w) : 0.0

    # Pillai F approximation
    m_p = (abs(p - q) - 1) / 2.0
    n_p = (df_e - p - 1) / 2.0
    df1_p = max(1.0, s * (2m_p + s + 1))
    df2_p = max(1.0, s * (2n_p + s + 1))
    f_p = pillai < s ? (pillai / (s - pillai)) * (df2_p / df1_p) : Inf
    p_p = isfinite(f_p) && f_p >= 0 ? Distributions.ccdf(Distributions.FDist(df1_p, df2_p), f_p) : 0.0

    # Hotelling-Lawley F approximation
    df1_h = max(1.0, s * (2m_p + s + 1))
    df2_h = max(1.0, 2.0 * (s * n_p + 1.0))
    f_h = (hl / s) * (df2_h / df1_h)
    p_h = isfinite(f_h) && f_h >= 0 ? Distributions.ccdf(Distributions.FDist(df1_h, df2_h), f_h) : 0.0

    # Roy's Max Root upper-bound F
    r_df = max(p, q)
    df1_r = Float64(r_df)
    df2_r = Float64(max(1, df_e - r_df + q))
    f_r = roy * (df2_r / df1_r)
    p_r = isfinite(f_r) && f_r >= 0 ? Distributions.ccdf(Distributions.FDist(df1_r, df2_r), f_r) : 0.0

    return [
        (test = "Wilks' Lambda", value = wilks, f = f_w, num_df = df1_w, den_df = df2_w, p = p_w),
        (test = "Pillai's Trace", value = pillai, f = f_p, num_df = df1_p, den_df = df2_p, p = p_p),
        (test = "Hotelling-Lawley", value = hl, f = f_h, num_df = df1_h, den_df = df2_h, p = p_h),
        (test = "Roy's Max Root", value = roy, f = f_r, num_df = df1_r, den_df = df2_r, p = p_r),
    ]
end

function manova_fit(dt::DataTable, ys::AbstractVector{Symbol}, effects::AbstractVector{<:AbstractString};
                    center_polynomials::Bool = true)
    length(ys) >= 2 || throw(ArgumentError("MANOVA requires at least two continuous Y response columns."))
    parsed = parse_effect.(effects)
    mf = _model_frame(dt, parsed; required = Symbol.(ys), center = center_polynomials)
    X = mf.X
    n, k = size(X)
    p = length(ys)
    Y = hcat([Float64[Float64(column(dt, y).data[i]) for i in mf.rows] for y in ys]...)
    # Full model fit: B = pinv(X) * Y
    Xpinv = LinearAlgebra.pinv(X)
    B = Xpinv * Y
    Yhat = X * B
    R = Y .- Yhat
    E = R' * R
    rank_X = LinearAlgebra.rank(X)
    df_e = n - rank_X
    df_e >= p || throw(ArgumentError("MANOVA error degrees of freedom ($df_e) must be at least the number of responses ($p)."))

    # Whole model H = (Yhat - Ybar)'(Yhat - Ybar)
    Ybar = repeat(mean(Y; dims = 1), n, 1)
    H_whole = (Yhat .- Ybar)' * (Yhat .- Ybar)
    q_whole = max(1, rank_X - 1)
    eigs_from(H) = begin
        Ereg = LinearAlgebra.Symmetric(E + 1e-12 * LinearAlgebra.I)
        vals = real.(LinearAlgebra.eigvals(LinearAlgebra.Symmetric(H), Ereg))
        sort!(vals; rev = true)
    end
    whole_tests = _manova_stats_from_eigs(eigs_from(H_whole), p, q_whole, df_e)

    # Type III per-effect tests: drop each effect's columns from X
    effect_results = NamedTuple[]
    for (ei, eff) in enumerate(parsed)
        drop_cols = [j + 1 for (j, dc) in enumerate(mf.cols) if dc.effect == ei]
        isempty(drop_cols) && continue
        keep_cols = [j for j in 1:k if !(j in drop_cols)]
        Xr = X[:, keep_cols]
        Rr = Y .- Xr * (LinearAlgebra.pinv(Xr) * Y)
        H_eff = (Rr' * Rr) .- E
        q_eff = max(1, rank_X - LinearAlgebra.rank(Xr))
        push!(effect_results, (source = effect_label(eff), df = q_eff,
                               tests = _manova_stats_from_eigs(eigs_from(H_eff), p, q_eff, df_e)))
    end
    return (n = n, p = p, df_error = df_e, responses = String.(ys),
            whole_tests = whole_tests, effect_tests = effect_results, E = E, H_whole = H_whole)
end

# 3. Normal Mixtures (EM Gaussian Mixture Model) ------------------------------

function normal_mixtures(dt::DataTable, cols::AbstractVector{Symbol};
                         k::Integer = 2, max_iter::Integer = 100, seed::Integer = 1)
    X, names, rows = _numeric_matrix(dt, cols)
    n, d = size(X)
    K = Int(k)
    (1 <= K <= min(12, n - 1)) || throw(ArgumentError("Number of clusters must lie in 1:$(min(12, n - 1))."))
    rng = Random.MersenneTwister(Int(seed))
    # Initialize component means via Clustering.kmeans (when K >= 2)
    μ = if K >= 2
        km = Clustering.kmeans(permutedims(X), K; rng = rng, maxiter = 50)
        Matrix{Float64}(permutedims(km.centers))
    else
        Matrix{Float64}(reshape(vec(mean(X; dims = 1)), 1, d))
    end
    π_w = fill(1.0 / K, K)
    v_all = [max(var(X[:, j]), 1e-6) for j in 1:d]
    Σ = [copy(v_all) for _ in 1:K]
    resp = Matrix{Float64}(undef, n, K)
    ll = -Inf
    for _ in 1:max_iter
        dists = [[Distributions.Normal(μ[c, j], sqrt(max(Σ[c][j], 1e-6))) for j in 1:d] for c in 1:K]
        new_ll = 0.0
        for i in 1:n
            logp = Vector{Float64}(undef, K)
            for c in 1:K
                s = log(max(π_w[c], 1e-12))
                for j in 1:d
                    s += Distributions.logpdf(dists[c][j], X[i, j])
                end
                logp[c] = s
            end
            mmax = maximum(logp)
            ex = exp.(logp .- mmax)
            esum = sum(ex)
            new_ll += mmax + log(esum)
            for c in 1:K
                resp[i, c] = ex[c] / esum
            end
        end
        abs(new_ll - ll) < 1e-6 && (ll = new_ll; break)
        ll = new_ll
        for c in 1:K
            nc = sum(resp[:, c])
            π_w[c] = max(nc / n, 1e-6)
            if nc > 1e-6
                for j in 1:d
                    μ[c, j] = sum(resp[i, c] * X[i, j] for i in 1:n) / nc
                    Σ[c][j] = max(sum(resp[i, c] * (X[i, j] - μ[c, j])^2 for i in 1:n) / nc, 1e-6)
                end
            end
        end
        π_w ./= sum(π_w)
    end
    nparams = (K - 1) + 2 * K * d
    aic = -2ll + 2nparams
    aicc = n > nparams + 1 ? aic + 2nparams * (nparams + 1) / (n - nparams - 1) : aic
    bic = -2ll + nparams * log(n)
    assign = Int[argmax(view(resp, i, :)) for i in 1:n]
    return (k = K, n = n, d = d, names = String.(names), rows = rows, X = X,
            proportions = π_w, means = μ, stds = [sqrt.(s) for s in Σ],
            assignments = assign, loglik = ll, aicc = aicc, bic = bic, nparams = nparams)
end

# 4. Cluster Variables --------------------------------------------------------

function cluster_variables(dt::DataTable, cols::AbstractVector{Symbol}; nclusters::Union{Nothing,Int} = nothing)
    length(cols) >= 2 || throw(ArgumentError("Cluster Variables requires at least two continuous columns."))
    mv = multivariate(dt, cols)
    R = mv.correlation
    p = length(cols)
    # Distance matrix D_ij = 1 - r_ij^2
    D = [i == j ? 0.0 : clamp(1.0 - R[i, j]^2, 0.0, 1.0) for i in 1:p, j in 1:p]
    # Agglomerative average-linkage clustering on variable dissimilarity
    clusters = [[i] for i in 1:p]
    active = collect(1:p)
    merges = Tuple{Int,Int,Float64}[]
    while length(active) > 1
        bi = 1; bj = 2; bd = Inf
        for a in 1:(length(active) - 1), b in (a + 1):length(active)
            ca = clusters[active[a]]; cb = clusters[active[b]]
            d_ab = mean(D[i, j] for i in ca, j in cb)
            if d_ab < bd
                bd = d_ab; bi = a; bj = b
            end
        end
        u = active[bi]; v = active[bj]
        push!(merges, (u, v, bd))
        push!(clusters, vcat(clusters[u], clusters[v]))
        new_id = length(clusters)
        deleteat!(active, bj); deleteat!(active, bi)
        push!(active, new_id)
    end
    K = nclusters === nothing ? max(1, min(p, round(Int, sqrt(p)))) : clamp(nclusters, 1, p)
    # Reconstruct K clusters by replaying first (p - K) merges
    cur_sets = [[i] for i in 1:p]
    live = collect(1:p)
    for step in 1:(p - K)
        u, v, _ = merges[step]
        push!(cur_sets, vcat(cur_sets[u], cur_sets[v]))
        deleteat!(live, findfirst(==(v), live))
        deleteat!(live, findfirst(==(u), live))
        push!(live, length(cur_sets))
    end
    groups = NamedTuple[]
    for (ci, cid) in enumerate(live)
        members = sort(cur_sets[cid])
        mnames = String[String(cols[m]) for m in members]
        # Most representative = variable with highest average r^2 within cluster
        best_m = members[argmax([mean(R[m, m2]^2 for m2 in members) for m in members])]
        # First eigenvalue of sub-correlation matrix / cluster size = proportion variance explained
        Rsub = LinearAlgebra.Symmetric(R[members, members])
        ev = maximum(real.(LinearAlgebra.eigvals(Rsub)))
        push!(groups, (cluster = ci, members = mnames, representative = String(cols[best_m]),
                       prop_explained = ev / length(members)))
    end
    return (names = String.(cols), k = K, groups = groups, merges = merges)
end

# 5. Multiple Correspondence Analysis (MCA) -----------------------------------

function mca_fit(dt::DataTable, cols::AbstractVector{Symbol})
    length(cols) >= 2 || throw(ArgumentError("Multiple Correspondence Analysis requires at least two categorical columns."))
    n = JDoEData.n_rows(dt)
    keep = [i for i in 1:n if all(c -> !ismissing(column(dt, c).data[i]), cols)]
    length(keep) >= 3 || throw(ArgumentError("MCA requires at least 3 complete rows."))
    # Build indicator matrix Z (N x Q)
    cat_labels = String[]
    cat_vars = String[]
    col_blocks = Vector{Float64}[]
    for c in cols
        vals = String[string(column(dt, c).data[i]) for i in keep]
        lvls = sort!(unique(vals))
        for lv in lvls
            push!(cat_vars, String(c))
            push!(cat_labels, "$(c): $(lv)")
            push!(col_blocks, Float64[v == lv ? 1.0 : 0.0 for v in vals])
        end
    end
    Z = hcat(col_blocks...)
    N = size(Z, 1); Q = size(Z, 2); J = length(cols)
    tot = sum(Z)
    P = Z ./ tot
    r = vec(sum(P; dims = 2))
    c_mass = vec(sum(P; dims = 1))
    # Standardized residual matrix S = D_r^(-1/2) (P - r c') D_c^(-1/2)
    Dr_inv = [x > 0 ? 1.0 / sqrt(x) : 0.0 for x in r]
    Dc_inv = [x > 0 ? 1.0 / sqrt(x) : 0.0 for x in c_mass]
    S = (Dr_inv .* (P .- r * c_mass')) .* Dc_inv'
    sv = LinearAlgebra.svd(S)
    max_dim = min(Q - J, N - 1, length(sv.S))
    sing = sv.S[1:max_dim]
    inertias = sing .^ 2
    tot_in = sum(inertias)
    pct = tot_in > 0 ? 100.0 .* inertias ./ tot_in : zeros(max_dim)
    # Column (category) principal coordinates: D_c^(-1/2) * V * diag(sing)
    nd = min(2, max_dim)
    coords = (Dc_inv .* sv.Vt[1:nd, :]') .* sing[1:nd]'
    return (n = N, variables = String.(cols), categories = cat_labels, category_vars = cat_vars,
            masses = c_mass, singular = sing, inertia = inertias, percent = pct,
            cumulative = cumsum(pct), coordinates = coords)
end

# 6. Taguchi Orthogonal Arrays ------------------------------------------------

const _TAGUCHI_TABLES = Dict{String,Tuple{Int,Int,Matrix{Int}}}(
    "L4" => (4, 3, [1 1 1; 1 2 2; 2 1 2; 2 2 1]),
    "L8" => (8, 7, [
        1 1 1 1 1 1 1;
        1 1 1 2 2 2 2;
        1 2 2 1 1 2 2;
        1 2 2 2 2 1 1;
        2 1 2 1 2 1 2;
        2 1 2 2 1 2 1;
        2 2 1 1 2 2 1;
        2 2 1 2 1 1 2
    ]),
    "L9" => (9, 4, [
        1 1 1 1;
        1 2 2 2;
        1 3 3 3;
        2 1 2 3;
        2 2 3 1;
        2 3 1 2;
        3 1 3 2;
        3 2 1 3;
        3 3 2 1
    ]),
    "L12" => (12, 11, [
        1 1 1 1 1 1 1 1 1 1 1;
        1 1 1 1 1 2 2 2 2 2 2;
        1 1 2 2 2 1 1 1 2 2 2;
        1 2 1 2 2 1 2 2 1 1 2;
        1 2 2 1 2 2 1 2 1 2 1;
        1 2 2 2 1 2 2 1 2 1 1;
        2 1 2 2 1 1 2 2 1 2 1;
        2 1 2 1 2 2 2 1 1 1 2;
        2 1 1 2 2 2 1 2 2 1 1;
        2 2 2 1 1 1 1 2 2 1 2;
        2 2 1 2 1 2 1 1 1 2 2;
        2 2 1 1 2 1 2 1 2 2 1
    ]),
    "L16" => (16, 15, let
        # Standard 2^(15-11) Taguchi L16 from 4 binary bits (1..15)
        M = Matrix{Int}(undef, 16, 15)
        for r in 0:15
            b = ((r >> 3) & 1, (r >> 2) & 1, (r >> 1) & 1, r & 1)
            for c in 1:15
                v = 0
                for bit in 0:3
                    ((c >> bit) & 1) == 1 && (v ⊻= b[4 - bit])
                end
                M[r + 1, c] = v + 1
            end
        end
        M
    end),
    "L27" => (27, 13, let
        # Standard 3^(13-10) Taguchi L27 from 3 ternary digits
        M = Matrix{Int}(undef, 27, 13)
        gens = [(1,0,0), (0,1,0), (1,1,0), (1,2,0), (0,0,1), (1,0,1), (1,0,2),
                (0,1,1), (1,1,1), (1,2,2), (0,1,2), (1,1,2), (1,2,1)]
        idx = 1
        for a in 0:2, b in 0:2, c in 0:2
            for (j, g) in enumerate(gens)
                M[idx, j] = mod(a * g[1] + b * g[2] + c * g[3], 3) + 1
            end
            idx += 1
        end
        M
    end),
)

taguchi_arrays() = ["L4", "L8", "L9", "L12", "L16", "L27"]

function taguchi_design(array_name::AbstractString, factors::AbstractVector{DOEFactor};
                        responses = DOEResponse[], name::String = "Taguchi Design")
    key = uppercase(strip(String(array_name)))
    haskey(_TAGUCHI_TABLES, key) ||
        throw(ArgumentError("Unknown Taguchi array '$array_name'; available: $(join(taguchi_arrays(), ", "))."))
    runs, max_k, mat = _TAGUCHI_TABLES[key]
    k = length(factors)
    1 <= k <= max_k || throw(ArgumentError("Taguchi $key supports 1 to $max_k factors, got $k."))
    n_lvls = maximum(mat)
    cols = Column[]
    for (j, f) in enumerate(factors)
        lvls = if f.kind === :categorical && length(f.levels) >= n_lvls
            f.levels[1:n_lvls]
        else
            collect(range(f.low, f.high; length = n_lvls))
        end
        if lvls isa Vector{String}
            push!(cols, Column(f.name, String[lvls[mat[r, j]] for r in 1:runs]; data_type = :Character, modeling_type = :Nominal))
        else
            push!(cols, Column(f.name, Float64[lvls[mat[r, j]] for r in 1:runs]; data_type = :Numeric, modeling_type = :Continuous))
        end
    end
    for r in responses
        push!(cols, Column(r.name, Vector{Union{Missing,Float64}}(missing, runs); data_type = :Numeric, modeling_type = :Continuous))
    end
    dt = DataTable(name; columns = cols)
    push!(dt.table_scripts, TableScript("DOE Dialog", "// Taguchi Array $key ($runs runs, $k factors)"))
    return (table = dt, array = key, runs = runs, levels = n_lvls)
end

# 7. Balanced Incomplete Block Design (BIBD) ----------------------------------

function bibd_design(; treatments::Integer, block_size::Integer, response::AbstractString = "Y",
                     seed = nothing, name::String = "BIBD")
    t = Int(treatments); k = Int(block_size)
    (t >= 3 && 2 <= k < t) || throw(ArgumentError("BIBD requires treatments t >= 3 and 2 <= block_size < t."))
    # All k-subsets of 1:t forms an exact BIBD with b = C(t,k), r = C(t-1,k-1), λ = C(t-2,k-2).
    # Guard b <= 500 to keep tables practical.
    b_all = binomial(t, k)
    b_all <= 500 || throw(ArgumentError("Complete BIBD C($t, $k) = $b_all blocks exceeds 500; choose smaller t or k."))
    blocks = Vector{Int}[]
    function gen_combos(start::Int, cur::Vector{Int})
        if length(cur) == k
            push!(blocks, copy(cur))
            return
        end
        for x in start:(t - (k - length(cur)) + 1)
            push!(cur, x)
            gen_combos(x + 1, cur)
            pop!(cur)
        end
    end
    gen_combos(1, Int[])
    if seed !== nothing
        rng = Random.MersenneTwister(Int(seed))
        Random.shuffle!(rng, blocks)
    end
    b_col = String[]
    t_col = String[]
    for (bi, blk) in enumerate(blocks), tr in blk
        push!(b_col, "Block $bi")
        push!(t_col, "T$tr")
    end
    n = length(b_col)
    r_val = binomial(t - 1, k - 1)
    lam_val = binomial(t - 2, k - 2)
    dt = DataTable(name; columns = [
        Column("Block", b_col; data_type = :Character, modeling_type = :Nominal),
        Column("Treatment", t_col; data_type = :Character, modeling_type = :Nominal),
        Column(String(response), Vector{Union{Missing,Float64}}(missing, n); data_type = :Numeric, modeling_type = :Continuous),
    ])
    push!(dt.table_scripts, TableScript("DOE Dialog", "// BIBD( t=$t, k=$k, b=$(length(blocks)), r=$r_val, lambda=$lam_val )"))
    return (table = dt, treatments = t, block_size = k, blocks = length(blocks),
            replications = r_val, lambda = lam_val)
end

# 7. Gaussian Process (RBF Kriging with exact LOO cross-validation) -----------

function gaussian_process_fit(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol})
    n_all = JDoEData.n_rows(dt)
    cols = vcat([y], collect(xs))
    keep = [i for i in 1:n_all if all(c -> let v = column(dt, c).data[i]; v isa Real && isfinite(v) end, cols)]
    n = length(keep)
    d = length(xs)
    n >= max(4, d + 2) || throw(ArgumentError("Gaussian Process needs at least $(max(4, d + 2)) complete numeric rows."))
    yv = Float64[Float64(column(dt, y).data[i]) for i in keep]
    Xraw = hcat([Float64[Float64(column(dt, x).data[i]) for i in keep] for x in xs]...)
    X = copy(Xraw)
    for j in 1:d
        lo, hi = extrema(X[:, j])
        span = hi - lo
        X[:, j] = span > 0 ? (X[:, j] .- lo) ./ span : fill(0.5, n)
    end
    ones_n = ones(Float64, n)
    function gp_eval(θ::Vector{Float64}, η::Float64)
        R = Matrix{Float64}(undef, n, n)
        for i in 1:n, j in 1:n
            if i == j
                R[i, j] = 1.0 + η
            else
                s = 0.0
                for k in 1:d
                    diff = X[i, k] - X[j, k]
                    s += θ[k] * diff * diff
                end
                R[i, j] = exp(-s)
            end
        end
        F = try LinearAlgebra.cholesky(LinearAlgebra.Symmetric(R)) catch; return (nll = Inf, μ = NaN, σ2 = NaN, Rinv = Matrix{Float64}(undef, 0, 0)) end
        Rinv = LinearAlgebra.inv(F)
        Rinv1 = Rinv * ones_n
        Rinvy = Rinv * yv
        μ = dot(ones_n, Rinvy) / dot(ones_n, Rinv1)
        r = yv .- μ
        Rinvr = Rinv * r
        σ2 = max(dot(r, Rinvr) / n, 1e-12)
        logdetR = 2.0 * sum(log, LinearAlgebra.diag(F.U))
        nll = 0.5 * (n * log(σ2) + logdetR)
        return (nll = nll, μ = μ, σ2 = σ2, Rinv = Rinv)
    end
    best_θ = fill(1.0, d); best_η = 1e-3
    best = gp_eval(best_θ, best_η)
    for η in (1e-4, 1e-3, 1e-2, 5e-2), θ0 in (0.2, 1.0, 4.0, 12.0)
        cand = gp_eval(fill(θ0, d), η)
        if cand.nll < best.nll
            best = cand; best_θ = fill(θ0, d); best_η = η
        end
    end
    for _ in 1:2, j in 1:d
        for mult in (0.25, 0.5, 2.0, 4.0)
            t_try = copy(best_θ); t_try[j] = clamp(t_try[j] * mult, 0.01, 50.0)
            cand = gp_eval(t_try, best_η)
            if cand.nll < best.nll
                best = cand; best_θ = t_try
            end
        end
    end
    Rinv = best.Rinv
    r = yv .- best.μ
    alpha_v = Rinv * r
    y_loo = Float64[yv[i] - alpha_v[i] / max(Rinv[i, i], 1e-12) for i in 1:n]
    sse_loo = sum((yv .- y_loo).^2)
    sst = sum((yv .- mean(yv)).^2)
    r2_loo = sst > 0 ? 1.0 - sse_loo / sst : NaN
    rmse_loo = sqrt(sse_loo / n)
    tot_θ = sum(best_θ)
    sens = tot_θ > 0 ? best_θ ./ tot_θ : fill(1.0 / d, d)
    return (n = n, d = d, names = String.(xs), rows = keep, actual = yv, fitted = y_loo,
            mu = best.μ, sigma2 = best.σ2, nugget = best_η, theta = best_θ,
            sensitivity = sens, rsquare = r2_loo, rmse = rmse_loo, neg2loglik = 2.0 * best.nll)
end

# 8. Classical Metric Multidimensional Scaling (via MultivariateStats.MDS) ----

function mds_fit(dt::DataTable, cols::AbstractVector{Symbol}; dims::Int = 2)
    X, _, rows = _numeric_matrix(dt, cols)
    n, p = size(X)
    n >= 3 || throw(ArgumentError("Multidimensional Scaling requires at least 3 complete rows."))
    Z = copy(X)
    for j in 1:p
        s = std(Z[:, j])
        Z[:, j] = s > 0 ? StatsBase.zscore(Z[:, j]) : zeros(n)
    end
    k = min(dims, n - 1)
    M = MultivariateStats.fit(MultivariateStats.MDS, permutedims(Z); maxoutdim = k, distances = false)
    coords = permutedims(MultivariateStats.predict(M)) # n x k
    D = [LinearAlgebra.norm(Z[i, :] .- Z[j, :]) for i in 1:n, j in 1:n]
    Dhat = [LinearAlgebra.norm(coords[i, :] .- coords[j, :]) for i in 1:n, j in 1:n]
    stress = MultivariateStats.stress(M)
    dv = Float64[D[i, j] for i in 1:(n - 1) for j in (i + 1):n]
    dhv = Float64[Dhat[i, j] for i in 1:(n - 1) for j in (i + 1):n]
    r2 = (std(dv) > 0 && std(dhv) > 0) ? Statistics.cor(dv, dhv)^2 : NaN
    return (n = n, dims = size(coords, 2), rows = rows, coordinates = coords,
            eigenvalues = MultivariateStats.eigvals(M), stress = stress, rsquare = r2)
end

# 9. Latent Class Analysis (EM for categorical items) -------------------------

function latent_class_fit(dt::DataTable, cols::AbstractVector{Symbol};
                          k::Integer = 2, max_iter::Integer = 100, seed::Integer = 1)
    length(cols) >= 2 || throw(ArgumentError("Latent Class Analysis requires at least two categorical columns."))
    n_all = JDoEData.n_rows(dt)
    keep = [i for i in 1:n_all if all(c -> !ismissing(column(dt, c).data[i]), cols)]
    n = length(keep)
    K = Int(k)
    (n >= max(4, K + 1) && 2 <= K <= 10) ||
        throw(ArgumentError("Latent Class Analysis requires 2–10 classes and at least $(max(4, K + 1)) complete rows."))
    J = length(cols)
    levels = Vector{Vector{String}}(undef, J)
    encoded = Matrix{Int}(undef, n, J)
    for j in 1:J
        vals = String[string(column(dt, cols[j]).data[i]) for i in keep]
        lv = sort!(unique(vals))
        levels[j] = lv
        lmap = Dict(v => idx for (idx, v) in enumerate(lv))
        for i in 1:n
            encoded[i, j] = lmap[vals[i]]
        end
    end
    rng = Random.MersenneTwister(Int(seed))
    π_c = fill(1.0 / K, K)
    θ = [let L = length(levels[j]); M = rand(rng, K, L) .+ 0.5; M ./ sum(M; dims = 2) end for j in 1:J]
    resp = Matrix{Float64}(undef, n, K)
    ll = -Inf
    for _ in 1:max_iter
        new_ll = 0.0
        for i in 1:n
            logp = Vector{Float64}(undef, K)
            for c in 1:K
                s = log(max(π_c[c], 1e-12))
                for j in 1:J
                    s += log(max(θ[j][c, encoded[i, j]], 1e-12))
                end
                logp[c] = s
            end
            mmax = maximum(logp)
            ex = exp.(logp .- mmax)
            esum = sum(ex)
            new_ll += mmax + log(esum)
            for c in 1:K
                resp[i, c] = ex[c] / esum
            end
        end
        abs(new_ll - ll) < 1e-6 && (ll = new_ll; break)
        ll = new_ll
        for c in 1:K
            nc = sum(resp[:, c])
            π_c[c] = (nc + 1e-3) / (n + K * 1e-3)
        end
        π_c ./= sum(π_c)
        for j in 1:J
            L = length(levels[j])
            for c in 1:K
                denom = sum(resp[:, c]) + 0.01 * L
                for l in 1:L
                    num = 0.01 + sum(resp[i, c] for i in 1:n if encoded[i, j] == l; init = 0.0)
                    θ[j][c, l] = num / denom
                end
            end
        end
    end
    nparams = (K - 1) + K * sum(length(lv) - 1 for lv in levels)
    aicc = -2ll + 2nparams + (n > nparams + 1 ? 2nparams * (nparams + 1) / (n - nparams - 1) : 0.0)
    bic = -2ll + nparams * log(n)
    assign = Int[argmax(view(resp, i, :)) for i in 1:n]
    return (k = K, n = n, variables = String.(cols), levels = levels, proportions = π_c,
            probs = θ, assignments = assign, loglik = ll, aicc = aicc, bic = bic, nparams = nparams)
end

# 10. Extended Control Charts: Laney P', Laney U', Short Run ------------------

function laney_p_chart(defects::AbstractVector, sizes; labels = nothing, k::Real = 3.0)
    n_obs = length(defects)
    n_obs >= 3 || throw(ArgumentError("Laney P' chart requires at least 3 subgroups."))
    ns = sizes isa Real ? fill(Float64(sizes), n_obs) : Float64[Float64(s) for s in sizes]
    ds = Float64[Float64(d) for d in defects]
    all(>(0), ns) || throw(ArgumentError("Sample sizes must be positive."))
    ps = ds ./ ns
    all(p -> 0.0 <= p <= 1.0, ps) || throw(ArgumentError("Defect counts cannot exceed sample sizes."))
    pbar = sum(ds) / sum(ns)
    σ_p = [sqrt(max(pbar * (1.0 - pbar) / n, 1e-12)) for n in ns]
    zs = (ps .- pbar) ./ σ_p
    mr_z = mean(abs.(diff(zs)))
    σ_z = max(mr_z / 1.1283791670955126, 1e-12)
    ucl = [min(1.0, pbar + Float64(k) * σ_p[i] * σ_z) for i in 1:n_obs]
    lcl = [max(0.0, pbar - Float64(k) * σ_p[i] * σ_z) for i in 1:n_obs]
    labs = labels === nothing ? Any[string(i) for i in 1:n_obs] : Any[string(l) for l in labels]
    viol = [i for i in 1:n_obs if ps[i] > ucl[i] || ps[i] < lcl[i]]
    return (labels = labs, statistic = ps, center = fill(pbar, n_obs), lcl = lcl, ucl = ucl,
            pbar = pbar, sigma_z = σ_z, k = Float64(k), violations = viol)
end

function laney_u_chart(defects::AbstractVector, sizes; labels = nothing, k::Real = 3.0)
    n_obs = length(defects)
    n_obs >= 3 || throw(ArgumentError("Laney U' chart requires at least 3 subgroups."))
    ns = sizes isa Real ? fill(Float64(sizes), n_obs) : Float64[Float64(s) for s in sizes]
    ds = Float64[Float64(d) for d in defects]
    (all(>(0), ns) && all(>=(0), ds)) || throw(ArgumentError("Defect counts must be >= 0 and sample sizes > 0."))
    us = ds ./ ns
    ubar = sum(ds) / sum(ns)
    σ_u = [sqrt(max(ubar / n, 1e-12)) for n in ns]
    zs = (us .- ubar) ./ σ_u
    mr_z = mean(abs.(diff(zs)))
    σ_z = max(mr_z / 1.1283791670955126, 1e-12)
    ucl = [ubar + Float64(k) * σ_u[i] * σ_z for i in 1:n_obs]
    lcl = [max(0.0, ubar - Float64(k) * σ_u[i] * σ_z) for i in 1:n_obs]
    labs = labels === nothing ? Any[string(i) for i in 1:n_obs] : Any[string(l) for l in labels]
    viol = [i for i in 1:n_obs if us[i] > ucl[i] || us[i] < lcl[i]]
    return (labels = labs, statistic = us, center = fill(ubar, n_obs), lcl = lcl, ucl = ucl,
            ubar = ubar, sigma_z = σ_z, k = Float64(k), violations = viol)
end

function short_run_chart(vals::AbstractVector, parts::AbstractVector; k::Real = 3.0)
    keep = [i for i in eachindex(vals) if vals[i] isa Real && isfinite(vals[i]) && !ismissing(parts[i])]
    length(keep) >= 3 || throw(ArgumentError("Short Run chart needs at least 3 complete rows."))
    y = Float64[Float64(vals[i]) for i in keep]
    p = String[string(parts[i]) for i in keep]
    up = unique(p)
    gmean = Dict{String,Float64}()
    gsig = Dict{String,Float64}()
    overall_s = length(y) > 1 ? max(std(y), 1e-12) : 1.0
    for pk in up
        vy = y[findall(==(pk), p)]
        gmean[pk] = mean(vy)
        mrs = length(vy) >= 2 ? abs.(diff(vy)) : Float64[]
        s = isempty(mrs) ? overall_s : max(mean(mrs) / 1.1283791670955126, 1e-12)
        gsig[pk] = s
    end
    z = Float64[(y[i] - gmean[p[i]]) / gsig[p[i]] for i in eachindex(y)]
    n = length(z)
    lcl = fill(-Float64(k), n); ucl = fill(Float64(k), n); cen = zeros(Float64, n)
    viol = [i for i in 1:n if abs(z[i]) > Float64(k)]
    return (labels = Any["$(i):$(p[i])" for i in 1:n], statistic = z, center = cen, lcl = lcl, ucl = ucl,
            parts = up, k = Float64(k), violations = viol)
end

# 11. Lenth's Method for Fit Two Level Screening ------------------------------

function lenth_screening(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol})
    length(xs) >= 2 || throw(ArgumentError("Fit Two Level Screening requires at least two factors."))
    effs = String[String(x) for x in xs]
    if length(xs) <= 8
        for i in 1:(length(xs) - 1), j in (i + 1):length(xs)
            push!(effs, "$(xs[i])*$(xs[j])")
        end
    end
    fit = fit_model(dt, y, effs; center_polynomials = true)
    terms = String[]; ests = Float64[]
    for i in 2:length(fit.terms)
        (fit.zeroed[i] || !isfinite(fit.estimate[i])) && continue
        push!(terms, fit.terms[i]); push!(ests, fit.estimate[i])
    end
    m = length(ests)
    m >= 1 || throw(ArgumentError("No estimable contrasts found for screening."))
    a = abs.(ests)
    s0 = 1.5 * median(a)
    trimmed = [v for v in a if v <= 2.5 * s0]
    pse = isempty(trimmed) ? max(s0, 1e-12) : max(1.5 * median(trimmed), 1e-12)
    df = max(1.0, m / 3.0)
    td = Distributions.TDist(df)
    t_vals = ests ./ pse
    p_ind = [2.0 * Distributions.ccdf(td, abs(t)) for t in t_vals]
    p_sim = [min(1.0, 1.0 - (1.0 - p)^m) for p in p_ind]
    ord = sortperm(abs.(t_vals); rev = true)
    rows = [(term = terms[i], contrast = ests[i], t_ratio = t_vals[i],
             p_individual = p_ind[i], p_simultaneous = p_sim[i]) for i in ord]
    return (pse = pse, s0 = s0, df = df, n = fit.n, contrasts = rows)
end

# 12. Automatic Time Series Forecast (SES / Holt Linear / Damped Trend) -------

function holt_forecast(y::Vector{Float64}; horizon::Int = 10)
    n = length(y)
    n >= 6 || throw(ArgumentError("Time Series Forecast requires at least 6 finite observations."))
    best_ses = (name = "Simple Exponential Smoothing", sse = Inf, a = 0.2, l = y[1], b = 0.0, phi = 1.0, k = 2)
    for a in range(0.05, 0.95; length = 37)
        l = y[1]; sse = 0.0
        for i in 2:n
            e = y[i] - l; sse += e * e; l = a * y[i] + (1.0 - a) * l
        end
        sse < best_ses.sse && (best_ses = (name = "Simple Exponential Smoothing", sse = sse, a = a, l = l, b = 0.0, phi = 1.0, k = 2))
    end
    best_holt = (name = "Holt Linear Trend", sse = Inf, a = 0.2, g = 0.1, l = y[1], b = y[2] - y[1], phi = 1.0, k = 3)
    for a in (0.1, 0.2, 0.4, 0.6, 0.8), g in (0.05, 0.1, 0.2, 0.4)
        l = y[1]; b = y[2] - y[1]; sse = 0.0
        for i in 2:n
            f = l + b; e = y[i] - f; sse += e * e
            l_new = a * y[i] + (1.0 - a) * (l + b)
            b = g * (l_new - l) + (1.0 - g) * b
            l = l_new
        end
        sse < best_holt.sse && (best_holt = (name = "Holt Linear Trend", sse = sse, a = a, g = g, l = l, b = b, phi = 1.0, k = 3))
    end
    best_damp = (name = "Damped Trend Smoothing", sse = Inf, a = 0.2, g = 0.1, l = y[1], b = y[2] - y[1], phi = 0.9, k = 4)
    for a in (0.1, 0.3, 0.5, 0.7), g in (0.05, 0.2), phi in (0.8, 0.9, 0.95)
        l = y[1]; b = y[2] - y[1]; sse = 0.0
        for i in 2:n
            f = l + phi * b; e = y[i] - f; sse += e * e
            l_new = a * y[i] + (1.0 - a) * (l + phi * b)
            b = g * (l_new - l) + (1.0 - g) * phi * b
            l = l_new
        end
        sse < best_damp.sse && (best_damp = (name = "Damped Trend Smoothing", sse = sse, a = a, g = g, l = l, b = b, phi = phi, k = 4))
    end
    function score(m)
        rmse = sqrt(m.sse / max(1, n - 1))
        p = m.k + 1
        aicc = (n - 1) * log(max(m.sse / (n - 1), 1e-300)) + 2p + (n - 1 > p + 1 ? 2p * (p + 1) / (n - 1 - p - 1) : 0.0)
        return (name = m.name, sse = m.sse, rmse = rmse, aicc = aicc, l = m.l, b = m.b, phi = m.phi)
    end
    scored = sort!([score(best_ses), score(best_holt), score(best_damp)]; by = s -> s.aicc)
    winner = scored[1]
    fc = Float64[]; lo = Float64[]; hi = Float64[]
    z = 1.959963984540054
    phi_sum = 0.0
    for h in 1:horizon
        phi_sum += winner.phi^h
        f = winner.l + phi_sum * winner.b
        se = winner.rmse * sqrt(Float64(h))
        push!(fc, f); push!(lo, f - z * se); push!(hi, f + z * se)
    end
    return (best = winner, comparison = scored, forecast = fc, lower = lo, upper = hi)
end

# 13. Dependency-backed Time Series ACF/PACF, Curve/Nonlinear fits & Metrics --

function ts_acf_pacf(y::AbstractVector{<:Real}, max_lag::Int)
    lags = collect(1:max_lag)
    yv = Float64.(y)
    acf = Float64.(StatsBase.autocor(yv, lags))
    pacf = Float64.(StatsBase.pacf(yv, lags; method = :yulewalker))
    return (acf = acf, pacf = pacf)
end

function model_comparison_metrics(actual::AbstractVector{<:Real}, predicted::AbstractVector{<:Real})
    ya = Float64.(actual); yp = Float64.(predicted)
    rmse = Float64(StatsBase.rmsd(ya, yp))
    mae = Float64(StatsBase.meanad(ya, yp))
    sst = sum(abs2, ya .- mean(ya))
    r2 = sst > 0 ? 1.0 - sum(abs2, ya .- yp) / sst : NaN
    return (r2 = r2, rmse = rmse, mae = mae)
end

function _curve_metrics(y::Vector{Float64}, yhat::Vector{Float64}, k::Int)
    n = length(y)
    sse = sum(abs2, y .- yhat)
    mse = sse / max(1, n - k)
    np = k + 1
    aicc = n * log(max(sse / n, 1e-300)) + 2np + (n - np - 1 > 0 ? 2np * (np + 1) / (n - np - 1) : 0.0)
    bic = n * log(max(sse / n, 1e-300)) + np * log(n)
    sst = sum(abs2, y .- mean(y))
    r2 = sst > 0 ? 1.0 - sse / sst : NaN
    return (sse = sse, mse = mse, rmse = sqrt(mse), r2 = r2, aicc = aicc, bic = bic)
end

function fit_curve_models(x::Vector{Float64}, y::Vector{Float64})
    n = length(x)
    models = NamedTuple[]
    β1 = hcat(ones(n), x) \ y
    f1(t) = β1[1] + β1[2] * t
    push!(models, (name = "Linear", params = [("Intercept", β1[1]), ("Slope", β1[2])],
                   pred = f1, m = _curve_metrics(y, f1.(x), 2)))
    if n >= 4
        β2 = hcat(ones(n), x, x.^2) \ y
        f2(t) = β2[1] + β2[2] * t + β2[3] * t^2
        push!(models, (name = "Quadratic", params = [("Intercept", β2[1]), ("Linear", β2[2]), ("Quadratic", β2[3])],
                       pred = f2, m = _curve_metrics(y, f2.(x), 3)))
    end
    if all(>(0), y)
        b_init = hcat(ones(n), x) \ log.(y)
        obj_e(p) = sum((y[i] - p[1] * exp(clamp(p[2] * x[i], -50.0, 50.0)))^2 for i in 1:n)
        opt = Optim.optimize(obj_e, [exp(b_init[1]), b_init[2]], Optim.LBFGS(), Optim.Options(iterations = 200))
        pe = Optim.minimizer(opt)
        fe(t) = pe[1] * exp(clamp(pe[2] * t, -50.0, 50.0))
        push!(models, (name = "Exponential 2P", params = [("Scale (a)", pe[1]), ("Growth Rate (b)", pe[2])],
                       pred = fe, m = _curve_metrics(y, fe.(x), 2)))
    end
    if n >= 5 && maximum(y) > 0
        xr = max(maximum(x) - minimum(x), 1e-6)
        a0 = (y[argmax(x)] >= y[argmin(x)] ? 4.0 : -4.0) / xr
        obj_l(p) = sum((y[i] - p[3] / (1.0 + exp(clamp(-p[1] * (x[i] - p[2]), -40.0, 40.0))))^2 for i in 1:n)
        opt = Optim.optimize(obj_l, [a0, median(x), maximum(y) * 1.05], Optim.LBFGS(), Optim.Options(iterations = 200))
        pl = Optim.minimizer(opt)
        fl(t) = pl[3] / (1.0 + exp(clamp(-pl[1] * (t - pl[2]), -40.0, 40.0)))
        push!(models, (name = "Logistic 3P",
                       params = [("Growth Rate (a)", pl[1]), ("Inflection Point (b)", pl[2]), ("Asymptote (c)", pl[3])],
                       pred = fl, m = _curve_metrics(y, fl.(x), 3)))
    end
    sort!(models; by = m -> m.m.aicc)
    return models
end

function fit_nonlinear_models(x::Vector{Float64}, y::Vector{Float64})
    n = length(x)
    out = NamedTuple[]
    if all(>(0), x) && maximum(y) > 0
        obj_mm(p) = p[2] <= 1e-8 ? 1e30 : sum((y[i] - p[1] * x[i] / (p[2] + x[i]))^2 for i in 1:n)
        opt = Optim.optimize(obj_mm, [maximum(y) * 1.1, median(x)], Optim.NelderMead(), Optim.Options(iterations = 400))
        pm = Optim.minimizer(opt)
        f_mm(t) = pm[1] * t / (pm[2] + t)
        push!(out, (name = "Michaelis-Menten", params = [("Vmax", pm[1]), ("Km", pm[2])],
                    pred = f_mm, m = _curve_metrics(y, f_mm.(x), 2)))
    end
    if all(>(0), x) && all(>(0), y)
        b_ols = hcat(ones(n), log.(x)) \ log.(y)
        obj_pw(p) = sum((y[i] - p[1] * (x[i] ^ clamp(p[2], -20.0, 20.0)))^2 for i in 1:n)
        opt = Optim.optimize(obj_pw, [exp(b_ols[1]), b_ols[2]], Optim.NelderMead(), Optim.Options(iterations = 400))
        pp = Optim.minimizer(opt)
        f_pw(t) = pp[1] * (t ^ clamp(pp[2], -20.0, 20.0))
        push!(out, (name = "Power (a * x^b)", params = [("Scale (a)", pp[1]), ("Exponent (b)", pp[2])],
                    pred = f_pw, m = _curve_metrics(y, f_pw.(x), 2)))
    end
    a0 = maximum(y) + 0.1 * (maximum(y) - minimum(y))
    b0 = max(a0 - minimum(y), 1e-4)
    c0 = 1.0 / max(maximum(x) - minimum(x), 1e-4)
    obj_ae(p) = sum((y[i] - (p[1] - p[2] * exp(clamp(-p[3] * x[i], -40.0, 40.0))))^2 for i in 1:n)
    opt = Optim.optimize(obj_ae, [a0, b0, c0], Optim.LBFGS(), Optim.Options(iterations = 250))
    pa = Optim.minimizer(opt)
    f_ae(t) = pa[1] - pa[2] * exp(clamp(-pa[3] * t, -40.0, 40.0))
    push!(out, (name = "Asymptotic Exponential",
                params = [("Asymptote (a)", pa[1]), ("Scale (b)", pa[2]), ("Rate (c)", pa[3])],
                pred = f_ae, m = _curve_metrics(y, f_ae.(x), 3)))
    sort!(out; by = m -> m.m.aicc)
    return out
end
