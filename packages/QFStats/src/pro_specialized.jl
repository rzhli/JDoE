# ---------------------------------------------------------------------------
# Pro Specialized, Reliability Simulation, Uplift & Life Sciences kernels.
# Built on MultivariateStats, Clustering, Optim, Distributions, StatsBase &
# existing QFStats kernels.
# ---------------------------------------------------------------------------

# 1. Functional Data Explorer (Polynomial Basis + MultivariateStats.PCA) ------

function functional_pca_fit(dt::DataTable, y::Symbol, t_col::Symbol, id_col::Symbol; degree::Int = 3)
    n_all = QFData.n_rows(dt)
    curves = Dict{String,Tuple{Vector{Float64},Vector{Float64}}}()
    for i in 1:n_all
        yv = column(dt, y).data[i]; tv = column(dt, t_col).data[i]; idv = column(dt, id_col).data[i]
        (yv isa Real && tv isa Real && isfinite(yv) && isfinite(tv) && !ismissing(idv)) || continue
        key = string(idv)
        xs, ys = get!(curves, key, (Float64[], Float64[]))
        push!(xs, Float64(tv)); push!(ys, Float64(yv))
    end
    ids = sort!([k for (k, (xs, _)) in curves if length(xs) >= 3])
    length(ids) >= 3 || throw(ArgumentError("Functional Data Explorer requires at least 3 curves with >= 3 points each."))
    all_t = reduce(vcat, [curves[k][1] for k in ids])
    tlo, thi = extrema(all_t)
    tspan = max(thi - tlo, 1e-9)
    deg = clamp(degree, 1, 5)
    grid = collect(range(tlo, thi; length = 40))
    gs = (grid .- tlo) ./ tspan
    G = hcat([gs .^ p for p in 0:deg]...)
    # Fit basis coefficients per curve and evaluate on common grid
    Ygrid = Matrix{Float64}(undef, length(ids), length(grid))
    for (ci, id) in enumerate(ids)
        ts, ys = curves[id]
        ts_s = (ts .- tlo) ./ tspan
        B = hcat([ts_s .^ p for p in 0:deg]...)
        β = (B' * B + 1e-6 * Matrix{Float64}(LinearAlgebra.I, deg + 1, deg + 1)) \ (B' * ys)
        Ygrid[ci, :] = G * β
    end
    k = min(3, length(ids) - 1, deg + 1)
    pca = MultivariateStats.fit(MultivariateStats.PCA, permutedims(Ygrid); maxoutdim = k)
    scores = permutedims(MultivariateStats.predict(pca, permutedims(Ygrid)))
    eig = MultivariateStats.eigvals(pca)
    tot = max(MultivariateStats.tprincipalvar(pca) + MultivariateStats.tresidualvar(pca), 1e-12)
    return (ids = ids, grid = grid, mean_curve = vec(mean(Ygrid; dims = 1)),
            scores = scores, eigenvalues = eig, pct_var = 100.0 .* eig ./ tot)
end

# 2. Structural Equation Models (1-Factor CFA / Path MLE via Optim.BFGS) ------

function sem_fit(dt::DataTable, cols::AbstractVector{Symbol})
    X, names, _ = _numeric_matrix(dt, cols)
    n, p = size(X)
    (n >= max(6, p + 2) && p >= 3) ||
        throw(ArgumentError("Structural Equation Models requires at least 3 continuous indicators and $(max(6, p + 2)) complete rows."))
    Z = _standardize(X)
    S = Statistics.cov(Z)
    logdetS = LinearAlgebra.logdet(LinearAlgebra.Symmetric(S + 1e-8 * LinearAlgebra.I))
    # 1-Factor CFA: Σ(λ, ψ) = λ*λ' + diag(exp(logψ))
    Σbuf = Matrix{Float64}(undef, p, p)
    Sbuf = Matrix{Float64}(undef, p, p)
    function wishart_fml(θ)
        λ = @view θ[1:p]
        @inbounds for j in 1:p
            λj = λ[j]
            for i in 1:p
                Σbuf[i, j] = λ[i] * λj
            end
            Σbuf[j, j] += exp(clamp(θ[p + j], -8.0, 4.0))
        end
        F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(Σbuf); check = false)
        LinearAlgebra.issuccess(F) || return 1e6
        logdetΣ = 0.0
        @inbounds for i in 1:p
            logdetΣ += log(Σbuf[i, i])
        end
        logdetΣ *= 2.0
        copyto!(Sbuf, S)
        LinearAlgebra.ldiv!(F, Sbuf)
        tr_term = LinearAlgebra.tr(Sbuf)
        return max(0.0, logdetΣ + tr_term - logdetS - p) + 1e-5 * sum(abs2, λ)
    end
    θ0 = vcat(fill(0.6, p), fill(log(0.5), p))
    opt = Optim.optimize(wishart_fml, θ0, Optim.BFGS(), Optim.Options(iterations = 300))
    θ = Optim.minimizer(opt)
    λ = collect(view(θ, 1:p))
    ψ = exp.(clamp.(view(θ, (p + 1):(2p)), -8.0, 4.0))
    Σhat = λ * λ' + LinearAlgebra.Diagonal(ψ)
    fml = Optim.minimum(opt)
    df = max(1, (p * (p + 1)) ÷ 2 - 2p)
    chisq = (n - 1) * fml
    pval = Distributions.ccdf(Distributions.Chisq(df), chisq)
    # Null independence model χ² for CFI
    chisq_null = (n - 1) * max(0.0, -logdetS)
    df_null = max(1, (p * (p - 1)) ÷ 2)
    cfi = clamp(1.0 - max(chisq - df, 0.0) / max(chisq_null - df_null, 1e-9), 0.0, 1.0)
    rmsea = sqrt(max(chisq - df, 0.0) / max(df * (n - 1), 1))
    srmr = sqrt(mean((S[i, j] - Σhat[i, j])^2 for i in 1:p for j in 1:i))
    return (n = n, p = p, names = String.(names), loadings = λ, unique_var = ψ,
            chisq = chisq, df = df, p_value = pval, cfi = cfi, rmsea = rmsea, srmr = srmr)
end

# 3. Reliability Block Diagram (Series / Parallel / k-out-of-n) ---------------

function reliability_block_diagram(dt::DataTable, cols::AbstractVector{Symbol};
                                   topology::Symbol = :series, k_of_n::Int = 1)
    isempty(cols) && throw(ArgumentError("Reliability Block Diagram requires at least one component failure-time column."))
    fits = NamedTuple[]
    t_max = 0.0
    for c in cols
        v = Float64[Float64(x) for x in column(dt, c).data if x isa Real && isfinite(x) && x > 0]
        length(v) >= 2 || throw(ArgumentError("Component '$c' needs at least 2 positive failure times."))
        d = Distributions.fit_mle(Distributions.Weibull, v)
        t_max = max(t_max, maximum(v))
        push!(fits, (name = String(c), dist = d, shape = Distributions.shape(d),
                     scale = Distributions.scale(d), mttf = Distributions.mean(d)))
    end
    grid = collect(range(0.0, t_max * 1.25; length = 80))
    m = length(fits)
    k_req = clamp(k_of_n, 1, m)
    R_sys = Float64[]
    for t in grid
        rs = Float64[Distributions.ccdf(f.dist, t) for f in fits]
        r = if topology === :parallel
            1.0 - prod(1.0 .- rs)
        elseif topology === :k_of_n
            # Exact Poisson-binomial DP for P(at least k_req of m components survive)
            dp = zeros(Float64, m + 1); dp[1] = 1.0
            for p in rs
                for j in m:-1:1
                    dp[j + 1] = dp[j + 1] * (1.0 - p) + dp[j] * p
                end
                dp[1] *= (1.0 - p)
            end
            sum(dp[(k_req + 1):(m + 1)])
        else
            prod(rs)
        end
        push!(R_sys, clamp(r, 0.0, 1.0))
    end
    # Numerical MTTF = ∫ R_sys(t) dt via trapezoid rule
    mttf_sys = sum(0.5 * (R_sys[i] + R_sys[i + 1]) * (grid[i + 1] - grid[i]) for i in 1:(length(grid) - 1))
    return (topology = topology, components = fits, time = grid, reliability = R_sys, mttf = mttf_sys)
end

# 4. Repairable Systems Simulation (Monte Carlo renewal availability) ---------

function repairable_systems_sim(dt::DataTable, cols::AbstractVector{Symbol};
                                horizon::Float64 = 1000.0, mttr::Float64 = 5.0,
                                n_sims::Int = 200, seed::Int = 42)
    isempty(cols) && throw(ArgumentError("Repairable Systems Simulation requires at least one failure-time column."))
    dists = Tuple{String,Distributions.Distribution}[]
    for c in cols
        v = Float64[Float64(x) for x in column(dt, c).data if x isa Real && isfinite(x) && x > 0]
        length(v) >= 2 || throw(ArgumentError("Column '$c' needs at least 2 positive failure times."))
        push!(dists, (String(c), Distributions.fit_mle(Distributions.Weibull, v)))
    end
    rng = Random.MersenneTwister(seed)
    rep_dist = Distributions.Exponential(max(mttr, 1e-6))
    avails = Float64[]; fails = Float64[]; downtimes = Float64[]
    ns = clamp(n_sims, 20, 2000)
    H = max(horizon, 1.0)
    for _ in 1:ns
        tot_down = 0.0; tot_fail = 0
        for (_, d) in dists
            t = 0.0
            while t < H
                ttf = rand(rng, d)
                t += ttf
                t >= H && break
                tot_fail += 1
                rt = min(rand(rng, rep_dist), H - t)
                tot_down += rt
                t += rt
            end
        end
        tot_down = min(tot_down, H)
        push!(downtimes, tot_down)
        push!(fails, Float64(tot_fail))
        push!(avails, 1.0 - tot_down / H)
    end
    return (n_sims = ns, horizon = H, mttr = mttr, components = [d[1] for d in dists],
            mean_availability = mean(avails), availability_q05 = Statistics.quantile(avails, 0.05),
            mean_failures = mean(fails), mean_downtime = mean(downtimes), availabilities = avails)
end

# 5. Uplift (Transformed-outcome Uplift Tree via QFStats.partition) ---------

function uplift_fit(dt::DataTable, y::Symbol, treat::Symbol, xs::AbstractVector{Symbol})
    isempty(xs) && throw(ArgumentError("Uplift requires at least one predictor X column."))
    n_all = QFData.n_rows(dt)
    keep = [i for i in 1:n_all if !ismissing(column(dt, y).data[i]) && !ismissing(column(dt, treat).data[i])]
    n = length(keep)
    n >= 8 || throw(ArgumentError("Uplift requires at least 8 complete rows."))
    tr_raw = String[string(column(dt, treat).data[i]) for i in keep]
    t_lvls = sort!(unique(tr_raw))
    length(t_lvls) == 2 || throw(ArgumentError("Uplift Treatment column must have exactly 2 levels (Control and Treatment)."))
    t_bin = Float64[s == t_lvls[2] ? 1.0 : 0.0 for s in tr_raw]
    p_tr = clamp(mean(t_bin), 0.05, 0.95)
    yv = if column_kind(column(dt, y)) === :continuous
        Float64[Float64(column(dt, y).data[i]) for i in keep]
    else
        y_s = String[string(column(dt, y).data[i]) for i in keep]
        top_lv = last(sort!(unique(y_s)))
        Float64[s == top_lv ? 1.0 : 0.0 for s in y_s]
    end
    # Transformed outcome Z has E[Z | X] = E[Y | X, T=1] - E[Y | X, T=0]
    z_out = Float64[yv[i] * (t_bin[i] / p_tr - (1.0 - t_bin[i]) / (1.0 - p_tr)) for i in 1:n]
    xcols = Column[Column(String(x), column(dt, x).data[keep];
                          data_type = column(dt, x).data_type, modeling_type = column(dt, x).modeling_type) for x in xs]
    sub_dt = DataTable("uplift"; columns = vcat(xcols, [Column("_uplift", z_out)]))
    tree = partition(sub_dt, :_uplift, xs; splits = 4, minimum_size = max(4, n ÷ 8))
    overall_uplift = mean(yv[findall(==(1.0), t_bin)]) - mean(yv[findall(==(0.0), t_bin)])
    leaf_rows = NamedTuple[]
    for node in tree.nodes
        node.left == 0 || continue
        idx = node.rows
        t1 = [yv[i] for i in idx if t_bin[i] == 1.0]
        t0 = [yv[i] for i in idx if t_bin[i] == 0.0]
        u = (!isempty(t1) && !isempty(t0)) ? mean(t1) - mean(t0) : node.mean
        push!(leaf_rows, (subgroup = node.label, n = length(idx),
                          n_treat = length(t1), n_ctrl = length(t0), uplift = u))
    end
    sort!(leaf_rows; by = r -> -r.uplift)
    return (n = n, control_level = t_lvls[1], treatment_level = t_lvls[2],
            overall_uplift = overall_uplift, leaves = leaf_rows,
            contributions = [(c.term, c.statistic) for c in tree.contributions])
end

# 6. Life Sciences Suite (7 kernels) ------------------------------------------

function _genotype_matrix(dt::DataTable, cols::AbstractVector{Symbol})
    n = QFData.n_rows(dt); m = length(cols)
    G = Matrix{Union{Missing,Float64}}(missing, n, m)
    for (j, c) in enumerate(cols)
        data = column(dt, c).data
        for i in 1:n
            v = data[i]
            ismissing(v) && continue
            if v isa Real && isfinite(v)
                G[i, j] = clamp(round(Float64(v)), 0.0, 2.0)
            else
                s = uppercase(strip(string(v)))
                G[i, j] = s in ("AA", "0", "HOM1") ? 0.0 :
                          s in ("AB", "BA", "1", "HET") ? 1.0 :
                          s in ("BB", "2", "HOM2") ? 2.0 : missing
            end
        end
    end
    return G
end

function marker_statistics(dt::DataTable, cols::AbstractVector{Symbol})
    G = _genotype_matrix(dt, cols)
    n, m = size(G)
    rows = NamedTuple[]
    for j in 1:m
        vals = Float64[v for v in view(G, :, j) if !ismissing(v)]
        nv = length(vals)
        nv == 0 && continue
        n0 = count(==(0.0), vals); n1 = count(==(1.0), vals); n2 = count(==(2.0), vals)
        p = (2n2 + n1) / (2nv); q = 1.0 - p
        maf = min(p, q)
        het_obs = n1 / nv; het_exp = 2p * q
        e0, e1, e2 = nv * q^2, nv * 2p * q, nv * p^2
        hwe_x2 = (e0 > 0 ? (n0 - e0)^2 / e0 : 0.0) + (e1 > 0 ? (n1 - e1)^2 / e1 : 0.0) + (e2 > 0 ? (n2 - e2)^2 / e2 : 0.0)
        hwe_p = Distributions.ccdf(Distributions.Chisq(1), hwe_x2)
        push!(rows, (marker = String(cols[j]), n = nv, missing_pct = 100.0 * (n - nv) / n,
                     maf = maf, het_obs = het_obs, het_exp = het_exp, hwe_chisq = hwe_x2, hwe_p = hwe_p))
    end
    isempty(rows) && throw(ArgumentError("Marker Statistics found no valid genotype data (0/1/2 or AA/AB/BB)."))
    return rows
end

function marker_simulation(; n_samples::Int = 50, n_markers::Int = 10, seed::Int = 42)
    rng = Random.MersenneTwister(seed)
    cols = Column[Column("Sample", String["S$i" for i in 1:n_samples]; data_type = :Character, modeling_type = :Nominal)]
    mafs = Float64[]
    for j in 1:n_markers
        p = 0.1 + 0.4 * rand(rng)
        push!(mafs, p)
        d = Distributions.Categorical([(1 - p)^2, 2p * (1 - p), p^2])
        g = Float64[Float64(rand(rng, d) - 1) for _ in 1:n_samples]
        push!(cols, Column("M$j", g; data_type = :Numeric, modeling_type = :Nominal))
    end
    return (table = DataTable("Simulated Markers"; columns = cols), mafs = mafs)
end

function marker_relatedness(dt::DataTable, cols::AbstractVector{Symbol})
    G = _genotype_matrix(dt, cols)
    n, m = size(G)
    (n >= 2 && m >= 2) || throw(ArgumentError("Marker Relatedness requires at least 2 samples and 2 markers."))
    Z = zeros(Float64, n, m)
    denom = 0.0
    for j in 1:m
        vals = Float64[v for v in view(G, :, j) if !ismissing(v)]
        p = isempty(vals) ? 0.5 : mean(vals) / 2.0
        denom += 2.0 * p * (1.0 - p)
        for i in 1:n
            Z[i, j] = ismissing(G[i, j]) ? 0.0 : (G[i, j] - 2.0 * p)
        end
    end
    GRM = (Z * Z') ./ max(denom, 1e-9)
    return (n = n, m = m, grm = GRM, mean_diag = mean(LinearAlgebra.diag(GRM)),
            max_offdiag = maximum(GRM[i, j] for i in 1:n for j in 1:n if i != j))
end

function marker_admixture(dt::DataTable, cols::AbstractVector{Symbol}; k::Int = 2, seed::Int = 42)
    G = _genotype_matrix(dt, cols)
    n, m = size(G)
    K = clamp(k, 2, min(8, n - 1))
    M = Matrix{Float64}(undef, n, m)
    for j in 1:m
        vals = Float64[v for v in view(G, :, j) if !ismissing(v)]
        mu = isempty(vals) ? 1.0 : mean(vals)
        for i in 1:n; M[i, j] = ismissing(G[i, j]) ? mu : G[i, j]; end
    end
    rng = Random.MersenneTwister(seed)
    km = Clustering.kmeans(permutedims(M), K; rng = rng, maxiter = 100)
    # Soft ancestry proportions Q from inverse squared distance to K ancestral centroids
    Q = Matrix{Float64}(undef, n, K)
    for i in 1:n
        ds = Float64[sum(abs2, M[i, :] .- km.centers[:, c]) for c in 1:K]
        scale = max(mean(ds), 1e-6)
        w = exp.(-ds ./ scale)
        Q[i, :] = w ./ sum(w)
    end
    return (n = n, m = m, k = K, proportions = Q, assignments = km.assignments)
end

function marker_imputation(dt::DataTable, cols::AbstractVector{Symbol})
    G = _genotype_matrix(dt, cols)
    n, m = size(G)
    n_missing = count(ismissing, G)
    imputed = Matrix{Float64}(undef, n, m)
    per_marker = NamedTuple[]
    for j in 1:m
        vals = Float64[v for v in view(G, :, j) if !ismissing(v)]
        fill_v = isempty(vals) ? 0.0 : Float64(StatsBase.mode(vals))
        miss_j = 0
        for i in 1:n
            if ismissing(G[i, j])
                imputed[i, j] = fill_v; miss_j += 1
            else
                imputed[i, j] = G[i, j]
            end
        end
        push!(per_marker, (marker = String(cols[j]), missing_imputed = miss_j, mode_value = fill_v))
    end
    return (n = n, m = m, total_imputed = n_missing, summary = per_marker, matrix = imputed)
end

function life_sciences_normalize(dt::DataTable, cols::AbstractVector{Symbol}; method::Symbol = :zscore)
    X, names, rows = _numeric_matrix(dt, cols)
    n, p = size(X)
    Y = copy(X)
    if method === :log2
        Y = log2.(max.(X, 1e-9))
    elseif method === :quantile
        # Quantile normalization across columns
        sorted_cols = [sort(X[:, j]) for j in 1:p]
        ref_q = Float64[mean(sorted_cols[j][i] for j in 1:p) for i in 1:n]
        for j in 1:p
            ord = sortperm(X[:, j])
            for (rank, r) in enumerate(ord); Y[r, j] = ref_q[rank]; end
        end
    else
        _standardize!(Y)
    end
    stats = [(column = String(names[j]), mean_before = mean(X[:, j]), sd_before = std(X[:, j]),
              mean_after = mean(Y[:, j]), sd_after = std(Y[:, j])) for j in 1:p]
    return (method = method, n = n, p = p, rows = rows, normalized = Y, summary = stats)
end

function distance_matrix_compute(dt::DataTable, cols::AbstractVector{Symbol}; metric::Symbol = :euclidean)
    X, _, rows = _numeric_matrix(dt, cols)
    n, p = size(X)
    n >= 2 || throw(ArgumentError("Distance Matrix requires at least 2 complete rows."))
    Z = _standardize(X)
    if metric === :manhattan
        D = zeros(Float64, n, n)
        @inbounds for j in 1:n
            for i in (j + 1):n
                s = 0.0
                for m in 1:p
                    s += abs(Z[i, m] - Z[j, m])
                end
                D[i, j] = s
                D[j, i] = s
            end
        end
    elseif metric === :cosine
        D = zeros(Float64, n, n)
        norms = Vector{Float64}(undef, n)
        @inbounds for i in 1:n
            s = 0.0
            for m in 1:p
                v = Z[i, m]
                s += v * v
            end
            norms[i] = sqrt(s)
        end
        @inbounds for j in 1:n
            nj = norms[j]
            for i in (j + 1):n
                dp = 0.0
                for m in 1:p
                    dp += Z[i, m] * Z[j, m]
                end
                d = 1.0 - dp / max(norms[i] * nj, 1e-12)
                D[i, j] = d
                D[j, i] = d
            end
        end
    else
        D = _pairwise_euclidean(Z)
    end
    dmin = Inf
    dmax = -Inf
    dsum = 0.0
    npairs = (n * (n - 1)) ÷ 2
    @inbounds for j in 2:n
        for i in 1:(j - 1)
            v = D[i, j]
            v < dmin && (dmin = v)
            v > dmax && (dmax = v)
            dsum += v
        end
    end
    return (n = n, metric = metric, rows = rows, matrix = D,
            min_dist = dmin, mean_dist = dsum / npairs, max_dist = dmax)
end
