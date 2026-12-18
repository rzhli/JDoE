# ---------------------------------------------------------------------------
# Special Purpose & Consumer Studies DOE builders and GO-SSD fitter:
#   - choice_design (D-optimal paired choice-set design)
#   - maxdiff_design (pair-balanced Best-Worst task design)
#   - alt_design (Constant Stress & Accelerated Life Test optimal allocation)
#   - nonlinear_design (locally D-optimal design maximizing det(J'J))
#   - msa_design (crossed / nested Gauge R&R design)
#   - go_ssd_design (Jones-Nachtsheim Group Orthogonal Supersaturated Design)
#   - go_ssd_fit (two-stage Group Orthogonal Supersaturated analysis)
# ---------------------------------------------------------------------------

function choice_design(factors::AbstractVector{DOEFactor}; n_sets::Integer = 8,
                       profiles_per_set::Integer = 2, seed = nothing,
                       name::String = "Choice Design")
    k = length(factors)
    k >= 1 || throw(ArgumentError("Choice Design requires at least 1 attribute."))
    ns = Int(n_sets); np = Int(profiles_per_set)
    (ns >= 2 && 2 <= np <= 6) || throw(ArgumentError("Choice Design needs >= 2 sets and 2–6 profiles per set."))
    rng = seed === nothing ? Random.default_rng() : Random.MersenneTwister(Int(seed))
    # Build candidate coded profiles {-1, +1}^k (full factorial for k<=6, else 64 random balanced profiles)
    cands = if k <= 6
        [Float64[((mask >> (j - 1)) & 1) == 1 ? 1.0 : -1.0 for j in 1:k] for mask in 0:((1 << k) - 1)]
    else
        [Float64[rand(rng, (-1.0, 1.0)) for _ in 1:k] for _ in 1:64]
    end
    # Coordinate-like greedy D-optimal construction of choice sets using centered profile contrast matrices
    sets = Vector{Vector{Int}}()
    info = 1e-4 * Matrix{Float64}(LinearAlgebra.I, k, k)
    np_eff = min(np, length(cands))
    Mc = Matrix{Float64}(undef, np_eff, k)
    cand_info = Matrix{Float64}(undef, k, k)
    function _fill_centered!(Mc::Matrix{Float64}, cands::Vector{Vector{Float64}}, idx::Vector{Int})
        m, ncols = size(Mc)
        @inbounds for j in 1:ncols
            s = 0.0
            for r in 1:m
                v = cands[idx[r]][j]
                Mc[r, j] = v
                s += v
            end
            μ = s / m
            for r in 1:m
                Mc[r, j] -= μ
            end
        end
        return nothing
    end
    for _ in 1:ns
        best_set = Int[]; best_score = -Inf
        for _ in 1:min(40, max(10, length(cands)))
            idx = Random.randperm(rng, length(cands))[1:np_eff]
            _fill_centered!(Mc, cands, idx)
            LinearAlgebra.mul!(cand_info, Mc', Mc)
            cand_info .+= info
            F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(cand_info); check = false)
            sc = if LinearAlgebra.issuccess(F)
                ld = 0.0
                @inbounds for d in 1:k
                    ld += log(cand_info[d, d])
                end
                2.0 * ld
            else
                -Inf
            end
            if sc > best_score
                best_score = sc; best_set = idx
            end
        end
        _fill_centered!(Mc, cands, best_set)
        LinearAlgebra.mul!(cand_info, Mc', Mc)
        info .+= cand_info
        push!(sets, best_set)
    end
    set_col = Int[]; prof_col = Int[]
    fcols = [Float64[] for _ in 1:k]
    for (si, st) in enumerate(sets), (pi, ci) in enumerate(st)
        push!(set_col, si); push!(prof_col, pi)
        for j in 1:k
            v = cands[ci][j]
            f = factors[j]
            push!(fcols[j], f.low + 0.5 * (v + 1.0) * (f.high - f.low))
        end
    end
    n_tot = length(set_col)
    cols = Column[
        Column("Choice Set", set_col; data_type = :Numeric, modeling_type = :Nominal),
        Column("Choice ID", prof_col; data_type = :Numeric, modeling_type = :Nominal),
    ]
    for j in 1:k
        push!(cols, Column(factors[j].name, fcols[j]; data_type = :Numeric, modeling_type = :Continuous))
    end
    push!(cols, Column("Response", Vector{Union{Missing,Float64}}(missing, n_tot); data_type = :Numeric, modeling_type = :Continuous))
    dt = DataTable(name; columns = cols)
    push!(dt.table_scripts, TableScript("DOE Dialog", "// Choice Design( sets=$ns, profiles=$np, attributes=$k )"))
    return (table = dt, n_sets = ns, profiles_per_set = np, attributes = k)
end

function maxdiff_design(; n_items::Integer = 7, set_size::Integer = 3, n_sets::Integer = 7,
                        seed = nothing, name::String = "MaxDiff Design")
    ni = Int(n_items); ss = Int(set_size); ns = Int(n_sets)
    (ni >= 3 && 2 <= ss < ni && ns >= 2) ||
        throw(ArgumentError("MaxDiff Design requires n_items >= 3, 2 <= set_size < n_items, n_sets >= 2."))
    rng = seed === nothing ? Random.default_rng() : Random.MersenneTwister(Int(seed))
    item_cnt = zeros(Int, ni)
    pair_cnt = zeros(Int, ni, ni)
    sets = Vector{Vector{Int}}()
    for _ in 1:ns
        chosen = Int[]
        for _ in 1:ss
            best_it = 1; best_cost = Inf
            for it in Random.randperm(rng, ni)
                it in chosen && continue
                cost = 3.0 * item_cnt[it] + sum(pair_cnt[it, c] for c in chosen; init = 0)
                if cost < best_cost
                    best_cost = cost; best_it = it
                end
            end
            push!(chosen, best_it)
        end
        sort!(chosen)
        for a in chosen
            item_cnt[a] += 1
            for b in chosen
                a != b && (pair_cnt[a, b] += 1)
            end
        end
        push!(sets, chosen)
    end
    set_col = Int[]; pos_col = Int[]; item_col = String[]
    for (si, st) in enumerate(sets), (pi, it) in enumerate(st)
        push!(set_col, si); push!(pos_col, pi); push!(item_col, "Item $it")
    end
    n_tot = length(set_col)
    dt = DataTable(name; columns = [
        Column("Choice Set", set_col; data_type = :Numeric, modeling_type = :Nominal),
        Column("Position", pos_col; data_type = :Numeric, modeling_type = :Nominal),
        Column("Item", item_col; data_type = :Character, modeling_type = :Nominal),
        Column("Choice", Vector{Union{Missing,Float64}}(missing, n_tot); data_type = :Numeric, modeling_type = :Continuous),
    ])
    push!(dt.table_scripts, TableScript("DOE Dialog", "// MaxDiff Design( items=$ni, set_size=$ss, sets=$ns )"))
    return (table = dt, n_items = ni, set_size = ss, n_sets = ns)
end

function alt_design(factors::AbstractVector{DOEFactor}; total_units::Integer = 30,
                    n_levels::Integer = 3, allocation::Symbol = :compromise,
                    constant_stress::Bool = true, name::String = constant_stress ? "Constant Stress ALT Design" : "Accelerated Life Test Design")
    k = length(factors)
    1 <= k <= 2 || throw(ArgumentError("ALT Design supports 1 or 2 accelerating stress factors."))
    ntot = Int(total_units); nl = Int(n_levels)
    (ntot >= 6 && 2 <= nl <= 5) || throw(ArgumentError("ALT Design requires total_units >= 6 and 2–5 stress levels."))
    # Meeker-Escobar 4:2:1 compromise weights vs equal allocation (higher weight at lower stress near use condition)
    weights = if allocation === :equal
        fill(1.0 / nl, nl)
    elseif nl == 3
        [4.0 / 7.0, 2.0 / 7.0, 1.0 / 7.0]
    elseif nl == 2
        [0.65, 0.35]
    else
        w = [Float64(nl - i + 1)^1.4 for i in 1:nl]; w ./ sum(w)
    end
    # Build grid of stress settings
    grids = [collect(range(f.low, f.high; length = nl)) for f in factors]
    combos = k == 1 ? [[v] for v in grids[1]] : [[a, b] for a in grids[1] for b in grids[2]]
    cweights = k == 1 ? weights : [weights[i] * weights[j] for i in 1:nl for j in 1:nl]
    cweights ./= sum(cweights)
    counts = [max(1, round(Int, ntot * w)) for w in cweights]
    # Adjust total to match exact total_units
    while sum(counts) > ntot
        idx = argmax(counts)
        counts[idx] > 1 ? (counts[idx] -= 1) : break
    end
    while sum(counts) < ntot
        counts[1] += 1
    end
    fcols = [Float64[] for _ in 1:k]
    n_col = Int[]
    for (ci, combo) in enumerate(combos)
        for j in 1:k; push!(fcols[j], combo[j]); end
        push!(n_col, counts[ci])
    end
    cols = Column[]
    for j in 1:k
        push!(cols, Column(factors[j].name, fcols[j]; data_type = :Numeric, modeling_type = :Continuous))
    end
    push!(cols, Column("Units", n_col; data_type = :Numeric, modeling_type = :Continuous))
    push!(cols, Column("Failure Time", Vector{Union{Missing,Float64}}(missing, length(n_col)); data_type = :Numeric, modeling_type = :Continuous))
    push!(cols, Column("Censor", zeros(Int, length(n_col)); data_type = :Numeric, modeling_type = :Nominal))
    dt = DataTable(name; columns = cols)
    push!(dt.table_scripts, TableScript("DOE Dialog", "// ALT Design( factors=$k, levels=$nl, units=$ntot, allocation=$allocation )"))
    return (table = dt, total_units = sum(counts), levels = nl, n_rows = length(n_col))
end

function nonlinear_design(factors::AbstractVector{DOEFactor}; model::Symbol = :michaelis_menten,
                          runs::Integer = 12, seed = nothing, name::String = "Nonlinear Design")
    length(factors) >= 1 || throw(ArgumentError("Nonlinear Design requires at least 1 continuous factor."))
    nr = Int(runs)
    nr >= 4 || throw(ArgumentError("Nonlinear Design requires at least 4 runs."))
    f = factors[1]
    grid = collect(range(f.low, f.high; length = 61))
    mid = 0.5 * (f.low + f.high)
    span = max(f.high - f.low, 1e-6)
    # Parameter Jacobian rows at prior nominal parameters
    jac_row(x) = if model === :michaelis_menten
        # y = Vmax * x / (Km + x), prior Vmax = 1, Km = mid (shifted positive if needed)
        xp = max(x - f.low + 0.05 * span, 1e-4)
        km = 0.35 * span
        [xp / (km + xp), -xp / (km + xp)^2]
    elseif model === :logistic
        # y = 1 / (1 + exp(-(a + b*x)))
        z = 4.0 * (x - mid) / span
        p = 1.0 / (1.0 + exp(-z))
        dp = p * (1.0 - p)
        [dp, dp * (x - mid)]
    else
        # Asymptotic Exponential: y = a - b * exp(-c * x)
        xs = (x - f.low) / span
        e = exp(-2.5 * xs)
        [1.0, -e, xs * e]
    end
    Jgrid = [jac_row(x) for x in grid]
    p = length(Jgrid[1])
    # Greedy D-optimal sequential augmentation across `runs`
    chosen = Int[]
    M = 1e-6 * Matrix{Float64}(LinearAlgebra.I, p, p)
    for _ in 1:nr
        best_i = 1; best_v = -Inf
        Minv = LinearAlgebra.inv(LinearAlgebra.Symmetric(M))
        for i in eachindex(Jgrid)
            v = dot(Jgrid[i], Minv * Jgrid[i])
            if v > best_v
                best_v = v; best_i = i
            end
        end
        push!(chosen, best_i)
        M += Jgrid[best_i] * Jgrid[best_i]'
    end
    rng = seed === nothing ? Random.default_rng() : Random.MersenneTwister(Int(seed))
    xs = Float64[grid[i] for i in chosen]
    cols = Column[Column(f.name, xs; data_type = :Numeric, modeling_type = :Continuous)]
    for j in 2:length(factors)
        fj = factors[j]
        push!(cols, Column(fj.name, Float64[fj.low + rand(rng) * (fj.high - fj.low) for _ in 1:nr];
                           data_type = :Numeric, modeling_type = :Continuous))
    end
    push!(cols, Column("Y", Vector{Union{Missing,Float64}}(missing, nr); data_type = :Numeric, modeling_type = :Continuous))
    dt = DataTable(name; columns = cols)
    push!(dt.table_scripts, TableScript("DOE Dialog", "// Nonlinear Design( model=$model, runs=$nr )"))
    return (table = dt, model = model, runs = nr)
end

function msa_design(; parts::Integer = 5, operators::Integer = 3, replicates::Integer = 2,
                    nested::Bool = false, seed = nothing, name::String = "MSA Design")
    np = Int(parts); no = Int(operators); nr = Int(replicates)
    (np >= 2 && no >= 1 && nr >= 1) ||
        throw(ArgumentError("MSA Design requires parts >= 2, operators >= 1, replicates >= 1."))
    p_col = String[]; o_col = String[]; r_col = Int[]
    if nested
        pid = 1
        for o in 1:no, _ in 1:np, rep in 1:nr
            push!(o_col, "Op $o"); push!(p_col, "Part $pid"); push!(r_col, rep)
            rep == nr && (pid += 1)
        end
    else
        for rep in 1:nr, o in 1:no, p in 1:np
            push!(o_col, "Op $o"); push!(p_col, "Part $p"); push!(r_col, rep)
        end
    end
    n = length(p_col)
    if seed !== nothing
        rng = Random.MersenneTwister(Int(seed))
        ord = Random.randperm(rng, n)
        p_col = p_col[ord]; o_col = o_col[ord]; r_col = r_col[ord]
    end
    dt = DataTable(name; columns = [
        Column("Operator", o_col; data_type = :Character, modeling_type = :Nominal),
        Column("Part", p_col; data_type = :Character, modeling_type = :Nominal),
        Column("Replicate", r_col; data_type = :Numeric, modeling_type = :Nominal),
        Column("Y", Vector{Union{Missing,Float64}}(missing, n); data_type = :Numeric, modeling_type = :Continuous),
    ])
    push!(dt.table_scripts, TableScript("DOE Dialog", "// MSA Design( parts=$np, operators=$no, replicates=$nr, nested=$nested )"))
    return (table = dt, runs = n, parts = np, operators = no, replicates = nr)
end

function _hadamard(m::Int)
    m == 1 && return fill(1.0, 1, 1)
    m == 2 && return [1.0 1.0; 1.0 -1.0]
    if ispow2(m)
        H = _hadamard(m ÷ 2)
        return [H H; H -H]
    end
    # Paley construction for m=12
    m == 12 || throw(ArgumentError("Hadamard order $m not supported; choose power of 2 or 12."))
    r1 = [1, 1, -1, 1, 1, 1, -1, -1, -1, 1, -1]
    M = ones(Float64, 12, 12)
    for i in 1:11, j in 1:11
        M[i + 1, j + 1] = Float64(r1[mod1(j - i + 1, 11)])
    end
    for i in 2:12; M[i, 1] = -1.0; end
    return M
end

function go_ssd_design(factors::AbstractVector{DOEFactor}; group_size::Integer = 4,
                       name::String = "Group Orthogonal Supersaturated Design")
    k = length(factors)
    k >= 4 || throw(ArgumentError("Group Orthogonal Supersaturated Design requires at least 4 factors."))
    gs = clamp(Int(group_size), 2, 4)
    # Jones-Nachtsheim (2017) Kronecker construction: X = H_g ⊗ W where W is (4 x gs) balanced generator
    W_full = [1.0  1.0  1.0  1.0;
              1.0  1.0 -1.0 -1.0;
              1.0 -1.0  1.0 -1.0;
             -1.0  1.0  1.0 -1.0]
    W = W_full[:, 1:gs]
    n_groups_needed = cld(k, gs) + 1 # +1 group reserved as Fake Factors for pure error
    g = 2
    while g < n_groups_needed
        g *= 2
    end
    H = _hadamard(g)
    X_big = kron(H, W) # (4*g) x (g*gs); columns in different groups are mutually orthogonal
    n_runs = size(X_big, 1)
    # Drop the first fake-factor column (all +1 intercept) so columns 2..gs form Fake group
    cols = Column[]
    for j in 1:k
        col_idx = gs + j
        f = factors[j]
        vals = Float64[X_big[i, col_idx] > 0 ? f.high : f.low for i in 1:n_runs]
        push!(cols, Column(f.name, vals; data_type = :Numeric, modeling_type = :Continuous))
    end
    push!(cols, Column("Y", Vector{Union{Missing,Float64}}(missing, n_runs); data_type = :Numeric, modeling_type = :Continuous))
    dt = DataTable(name; columns = cols)
    dt.metadata["go_ssd_group_size"] = gs
    push!(dt.table_scripts, TableScript("DOE Dialog", "// GO-SSD( factors=$k, runs=$n_runs, group_size=$gs, groups=$(cld(k, gs)) )"))
    return (table = dt, runs = n_runs, factors = k, group_size = gs, groups = cld(k, gs))
end

function go_ssd_fit(dt::DataTable, y::Symbol, xs::AbstractVector{Symbol}; group_size::Int = 4)
    length(xs) >= 2 || throw(ArgumentError("Fit Group Orthogonal Supersaturated requires at least 2 factors."))
    gs = Int(get(dt.metadata, "go_ssd_group_size", group_size))
    n_all = QFData.n_rows(dt)
    cols = vcat([y], collect(xs))
    keep = [i for i in 1:n_all if all(c -> let v = column(dt, c).data[i]; v isa Real && isfinite(v) end, cols)]
    n = length(keep)
    n >= 4 || throw(ArgumentError("GO-SSD analysis needs at least 4 complete numeric rows."))
    yv = Float64[Float64(column(dt, y).data[i]) for i in keep]
    yc = yv .- mean(yv)
    # Code each factor to [-1, +1]
    Z = Matrix{Float64}(undef, n, length(xs))
    for (j, x) in enumerate(xs)
        v = Float64[Float64(column(dt, x).data[i]) for i in keep]
        lo, hi = extrema(v)
        Z[:, j] = hi > lo ? (2.0 .* (v .- lo) ./ (hi - lo) .- 1.0) : zeros(n)
    end
    # Partition factors into groups of size gs (based on design metadata or sequential blocks)
    groups = [collect(i:min(i + gs - 1, length(xs))) for i in 1:gs:length(xs)]
    ss_groups = Float64[]
    df_groups = Int[]
    for grp in groups
        Xg = Z[:, grp]
        F = LinearAlgebra.svd(Xg)
        r = count(>(1e-8), F.S)
        proj = r > 0 ? F.U[:, 1:r] * (F.U[:, 1:r]' * yc) : zeros(n)
        push!(ss_groups, sum(abs2, proj))
        push!(df_groups, r)
    end
    sst = sum(abs2, yc)
    # Estimate error variance from residual after all orthogonal groups (or median group MS if saturated)
    ss_err = max(sst - sum(ss_groups), 0.0)
    df_err = max(n - 1 - sum(df_groups), 0)
    ms_list = [df_groups[g] > 0 ? ss_groups[g] / df_groups[g] : 0.0 for g in eachindex(groups)]
    mse = if df_err >= 2 && ss_err > 1e-12
        ss_err / df_err
    else
        df_err = max(1, length(groups) ÷ 2)
        max(median(ms_list), 1e-12)
    end
    group_rows = NamedTuple[]
    active_idx = Int[]
    for (gi, grp) in enumerate(groups)
        ms = df_groups[gi] > 0 ? ss_groups[gi] / df_groups[gi] : 0.0
        f_val = ms / max(mse, 1e-12)
        p_val = df_groups[gi] > 0 ? Distributions.ccdf(Distributions.FDist(df_groups[gi], df_err), f_val) : 1.0
        push!(group_rows, (group = "Group $gi", factors = join(String.(xs[grp]), ", "),
                           df = df_groups[gi], ss = ss_groups[gi], f_ratio = f_val, p_value = p_val))
        p_val < 0.15 && append!(active_idx, grp)
    end
    if isempty(active_idx)
        best_g = argmax([r.f_ratio for r in group_rows])
        append!(active_idx, groups[best_g])
    end
    # Stage 2: marginal t-statistics within active groups (or ridge OLS if p >= n-1)
    factor_rows = NamedTuple[]
    if length(active_idx) < n - 1
        fit = fit_model(dt, y, String.(xs[active_idx]); center_polynomials = true)
        for i in 2:length(fit.terms)
            push!(factor_rows, (term = fit.terms[i], estimate = fit.estimate[i],
                                t_ratio = fit.tstat[i], p_value = fit.pvalue[i]))
        end
    else
        for j in active_idx
            est = dot(Z[:, j], yc) / max(dot(Z[:, j], Z[:, j]), 1e-12)
            se = sqrt(mse / max(dot(Z[:, j], Z[:, j]), 1e-12))
            tr = est / max(se, 1e-12)
            pv = 2.0 * Distributions.ccdf(Distributions.TDist(df_err), abs(tr))
            push!(factor_rows, (term = String(xs[j]), estimate = est, t_ratio = tr, p_value = pv))
        end
    end
    sort!(factor_rows; by = r -> abs(isfinite(r.t_ratio) ? r.t_ratio : 0.0), rev = true)
    return (n = n, mse = mse, df_error = df_err, groups = group_rows, factors = factor_rows)
end

# Strength-t Covering Array (IPOG-style greedy pairwise / t-way construction) ---

function covering_array_design(factors::AbstractVector{DOEFactor}; strength::Integer = 2,
                               levels::Integer = 3, seed = nothing,
                               name::String = "Covering Array")
    k = length(factors)
    t = clamp(Int(strength), 2, min(3, k))
    k >= t || throw(ArgumentError("Covering Array requires at least $t factors for strength $t."))
    rng = seed === nothing ? Random.default_rng() : Random.MersenneTwister(Int(seed))
    lvls = [f.kind === :categorical && !isempty(f.levels) ? copy(f.levels) :
            String["L$i" for i in 1:clamp(Int(levels), 2, 6)] for f in factors]
    v = [length(l) for l in lvls]
    # Enumerate all t-way factor tuples and required value combinations
    tuples_needed = Dict{NTuple{2,Int},Set{NTuple{2,Int}}}()
    tuples3 = Dict{NTuple{3,Int},Set{NTuple{3,Int}}}()
    if t == 2
        for i in 1:(k - 1), j in (i + 1):k
            tuples_needed[(i, j)] = Set((a, b) for a in 1:v[i], b in 1:v[j])
        end
    else
        for i in 1:(k - 2), j in (i + 1):(k - 1), l in (j + 1):k
            tuples3[(i, j, l)] = Set((a, b, c) for a in 1:v[i], b in 1:v[j], c in 1:v[l])
        end
    end
    rows = Vector{Int}[]
    uncovered() = t == 2 ? sum(length, values(tuples_needed); init = 0) : sum(length, values(tuples3); init = 0)
    score_row(r) = if t == 2
        s = 0
        for ((i, j), rem) in tuples_needed
            (r[i], r[j]) in rem && (s += 1)
        end
        s
    else
        s = 0
        for ((i, j, l), rem) in tuples3
            (r[i], r[j], r[l]) in rem && (s += 1)
        end
        s
    end
    max_runs = min(200, prod(v[1:min(t, k)]) * 8)
    while uncovered() > 0 && length(rows) < max_runs
        # Generate candidate rows biased toward uncovered tuples and keep highest coverage gain
        best_r = Int[]; best_gain = -1
        for _ in 1:40
            cand = Int[rand(rng, 1:v[j]) for j in 1:k]
            if t == 2
                for ((i, j), rem) in tuples_needed
                    if !isempty(rem)
                        a, b = first(rem); cand[i] = a; cand[j] = b; break
                    end
                end
            else
                for ((i, j, l), rem) in tuples3
                    if !isempty(rem)
                        a, b, c = first(rem); cand[i] = a; cand[j] = b; cand[l] = c; break
                    end
                end
            end
            # Local single-factor improvement
            for j in Random.randperm(rng, k)
                orig = cand[j]; bg = score_row(cand); bv = orig
                for val in 1:v[j]
                    cand[j] = val
                    g = score_row(cand)
                    g > bg && (bg = g; bv = val)
                end
                cand[j] = bv
            end
            g = score_row(cand)
            if g > best_gain
                best_gain = g; best_r = cand
            end
        end
        best_gain <= 0 && break
        push!(rows, best_r)
        if t == 2
            for ((i, j), rem) in tuples_needed
                delete!(rem, (best_r[i], best_r[j]))
            end
        else
            for ((i, j, l), rem) in tuples3
                delete!(rem, (best_r[i], best_r[j], best_r[l]))
            end
        end
    end
    cols = Column[Column(factors[j].name, String[lvls[j][r[j]] for r in rows];
                         data_type = :Character, modeling_type = :Nominal) for j in 1:k]
    push!(cols, Column("Response", Vector{Union{Missing,Float64}}(missing, length(rows));
                       data_type = :Numeric, modeling_type = :Continuous))
    dt = DataTable(name; columns = cols)
    push!(dt.table_scripts, TableScript("DOE Dialog", "// Covering Array( strength=$t, factors=$k, runs=$(length(rows)) )"))
    return (table = dt, runs = length(rows), strength = t, factors = k, uncovered = uncovered())
end
