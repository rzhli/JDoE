# ---------------------------------------------------------------------------
# Multivariate methods (P2 item 6)
#
# Observed in the reference: Multivariate (Correlations with Estimation
# Method "Row-wise" | "Pairwise" | "REML", Covariance Matrix, Inverse and
# Partial Correlations, Nonparametric Correlations — Spearman's ρ, Kendall's
# τ, Hoeffding's D —, Cronbach's α, Outlier Analysis with Mahalanobis,
# Jackknife Distances and T², Simple Statistics); Principal Components (on
# Correlations | Covariances | Unscaled; Eigenvalues, Percent, Cum Percent,
# Eigenvectors, Loading Matrix); Factor Analysis (Principal Axis | Maximum
# Likelihood; Varimax, Quartimax, Equamax, Promax; Communalities, Rotated
# Factor Loading); Discriminant (Linear, Common Covariance | Quadratic,
# Different Covariances | Regularized; Canonical; Misclassification; Prior
# Probabilities; Mahalanobis squared distances); Hierarchical Cluster
# (Method "Ward" | Average | Centroid | Single | Complete, Standardize Data,
# Number of Clusters, Dendrogram, Cluster Summary); K Means Cluster (Number
# of Clusters, Standardize Data); Partial Least Squares (Method NIPALS |
# SIMPLS, Initial / Number of Factors, KFold | Leave-One-Out validation,
# Root Mean PRESS, Percent Variation Explained, Variable Importance (VIP)).
# Ecosystem: MultivariateStats.jl for PCA (cross-check) and maximum-likelihood
# factor analysis, Clustering.jl for hierarchical and k-means clustering;
# rotations, principal-axis factoring, discriminant analysis, PLS, the
# nonparametric correlations and the outlier distances are own code
# (formulas standard, Inferred).
# ---------------------------------------------------------------------------

# Data access -----------------------------------------------------------------------------------

function _numeric_matrix(dt::DataTable, cols; method::Symbol = :rowwise)
    names = Symbol[Symbol(c) for c in cols]
    isempty(names) && throw(ArgumentError("Select at least one column."))
    for c in names
        has_column(dt, c) || throw(ArgumentError("Unknown column $c."))
        col = column(dt, c)
        (data_type(col) === :Numeric && modeling_type(col) === :Continuous) ||
            throw(ArgumentError("Column $c must be continuous numeric."))
    end
    n = n_rows(dt)
    raw = [column(dt, c).data for c in names]
    if method === :rowwise
        rows = Int[i for i in 1:n if all(v -> v[i] isa Real && isfinite(v[i]), raw)]
        isempty(rows) && throw(ArgumentError("No complete rows."))
        X = Float64[Float64(raw[j][i]) for i in rows, j in eachindex(names)]
        return X, names, rows
    end
    method === :pairwise || throw(ArgumentError("method must be :rowwise or :pairwise."))
    X = Matrix{Union{Missing,Float64}}(missing, n, length(names))
    for j in eachindex(names), i in 1:n
        v = raw[j][i]
        (v isa Real && isfinite(v)) && (X[i, j] = Float64(v))
    end
    return X, names, collect(1:n)
end

# Correlations ------------------------------------------------------------------------------------

"""
    MultivariateResult / multivariate(dt, cols; method = :rowwise, nonparametric = false, level = 0.95)

The reference Multivariate report: Pearson correlations (row-wise or
pairwise deletion, with the pairwise counts), covariance matrix, inverse and
partial correlations, simple statistics, and on request Spearman's ρ,
Kendall's τ-b and Hoeffding's D with their p-values (Spearman by the t
approximation, Kendall by the normal approximation; Hoeffding's p-value is
not computed). `probability` holds the Correlation Probability (two-sided t
test on n − 2 df) and `lower` / `upper` the CI of Correlation (Fisher z;
Inferred: the standard forms) at `level`.
"""
Base.@kwdef struct MultivariateResult
    names::Vector{Symbol}
    n::Vector{Int}
    mean::Vector{Float64}
    std::Vector{Float64}
    correlation::Matrix{Float64}
    counts::Matrix{Int}
    covariance::Matrix{Float64}
    inverse_correlation::Matrix{Float64}
    partial_correlation::Matrix{Float64}
    spearman::Matrix{Float64}
    spearman_p::Matrix{Float64}
    kendall::Matrix{Float64}
    kendall_p::Matrix{Float64}
    hoeffding::Matrix{Float64}
    probability::Matrix{Float64}
    lower::Matrix{Float64}
    upper::Matrix{Float64}
    level::Float64
    method::Symbol
end

function _pair_complete(X, i, j)
    idx = Int[r for r in 1:size(X, 1) if X[r, i] !== missing && X[r, j] !== missing]
    return Float64[X[r, i] for r in idx], Float64[X[r, j] for r in idx]
end

function spearman_rho(x::AbstractVector{<:Real}, y::AbstractVector{<:Real})
    length(x) == length(y) || throw(ArgumentError("x and y must have the same length."))
    n = length(x)
    n >= 3 || return (NaN, NaN)
    ρ = Float64(StatsBase.corspearman(x, y))
    isfinite(ρ) || return (NaN, NaN)
    t = abs(ρ) >= 1 ? Inf : ρ * sqrt((n - 2) / (1 - ρ^2))
    p = isfinite(t) ? 2 * Distributions.ccdf(Distributions.TDist(n - 2), abs(t)) : 0.0
    return (ρ, p)
end

function kendall_tau(x::AbstractVector{<:Real}, y::AbstractVector{<:Real})
    length(x) == length(y) || throw(ArgumentError("x and y must have the same length."))
    n = length(x)
    n >= 2 || return (NaN, NaN)
    xv = x isa Vector ? x : collect(x)
    yv = y isa Vector ? y : collect(y)
    τ = Float64(StatsBase.corkendall(xv, yv))
    isfinite(τ) || return (NaN, NaN)
    z = τ / sqrt(2 * (2n + 5) / (9 * n * (n - 1)))
    return (τ, 2 * Distributions.ccdf(Distributions.Normal(), abs(z)))
end

# Hoeffding's D (Hollander & Wolfe; ties as in SAS): φ(a, b) = 1 if a < b, 1/2 if a = b, 0 otherwise
function hoeffding_d(x::AbstractVector{<:Real}, y::AbstractVector{<:Real})
    length(x) == length(y) || throw(ArgumentError("x and y must have the same length."))
    n = length(x)
    n >= 5 || return NaN
    φ(a, b) = a < b ? 1.0 : a == b ? 0.5 : 0.0
    R = Float64[1 + sum(φ(x[j], x[i]) for j in 1:n if j != i; init = 0.0) for i in 1:n]      # midranks
    S = Float64[1 + sum(φ(y[j], y[i]) for j in 1:n if j != i; init = 0.0) for i in 1:n]
    Q = Float64[1 + sum(φ(x[j], x[i]) * φ(y[j], y[i]) for j in 1:n if j != i; init = 0.0) for i in 1:n]
    D1 = sum((Q[i] - 1) * (Q[i] - 2) for i in 1:n)
    D2 = sum((R[i] - 1) * (R[i] - 2) * (S[i] - 1) * (S[i] - 2) for i in 1:n)
    D3 = sum((R[i] - 2) * (S[i] - 2) * (Q[i] - 1) for i in 1:n)
    return 30 * ((n - 2) * (n - 3) * D1 + D2 - 2 * (n - 2) * D3) / (n * (n - 1) * (n - 2) * (n - 3) * (n - 4))
end

function multivariate(dt::DataTable, cols; method::Symbol = :rowwise, nonparametric::Bool = false,
                      level::Real = 0.95)
    X, names, _ = _numeric_matrix(dt, cols; method = method)
    p = length(names)
    p >= 2 || throw(ArgumentError("Multivariate needs at least two columns."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1."))
    zq = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    R = fill(NaN, p, p); N = zeros(Int, p, p); S = fill(NaN, p, p)
    P = fill(NaN, p, p); Lo = fill(NaN, p, p); Up = fill(NaN, p, p)
    sp = fill(NaN, p, p); spp = fill(NaN, p, p); kt = fill(NaN, p, p); ktp = fill(NaN, p, p); hd = fill(NaN, p, p)
    means = zeros(p); sds = zeros(p); ns = zeros(Int, p)
    for j in 1:p
        xj = method === :rowwise ? Float64.(X[:, j]) : Float64[v for v in X[:, j] if v !== missing]
        ns[j] = length(xj); means[j] = mean(xj); sds[j] = length(xj) > 1 ? std(xj) : NaN
    end
    for i in 1:p, j in 1:p
        xi, xj = method === :rowwise ? (Float64.(X[:, i]), Float64.(X[:, j])) : _pair_complete(X, i, j)
        N[i, j] = length(xi)
        if length(xi) >= 2
            S[i, j] = Statistics.cov(xi, xj)
            R[i, j] = i == j ? 1.0 : (std(xi) > 0 && std(xj) > 0 ? Statistics.cor(xi, xj) : NaN)
            nij = length(xi)
            if i != j && isfinite(R[i, j])
                r = clamp(R[i, j], -1.0, 1.0)
                if nij >= 3
                    P[i, j] = abs(r) >= 1 ? 0.0 :
                              2 * Distributions.ccdf(Distributions.TDist(nij - 2), abs(r) * sqrt((nij - 2) / (1 - r^2)))
                end
                if nij >= 4 && abs(r) < 1
                    z = atanh(r); se = 1 / sqrt(nij - 3)
                    Lo[i, j] = tanh(z - zq * se); Up[i, j] = tanh(z + zq * se)
                end
            end
            if nonparametric
                if i == j
                    sp[i, j] = 1.0; kt[i, j] = 1.0; hd[i, j] = hoeffding_d(xi, xj)
                else
                    sp[i, j], spp[i, j] = spearman_rho(xi, xj)
                    kt[i, j], ktp[i, j] = kendall_tau(xi, xj)
                    hd[i, j] = hoeffding_d(xi, xj)
                end
            end
        end
    end
    Rinv = fill(NaN, p, p); Rpart = fill(NaN, p, p)
    if all(isfinite, R)
        Rinv = try
            LinearAlgebra.inv(LinearAlgebra.Symmetric(R))
        catch
            fill(NaN, p, p)
        end
        if all(isfinite, Rinv)
            for i in 1:p, j in 1:p
                Rpart[i, j] = i == j ? 1.0 : -Rinv[i, j] / sqrt(Rinv[i, i] * Rinv[j, j])
            end
        end
    end
    return MultivariateResult(names = names, n = ns, mean = means, std = sds, correlation = R, counts = N,
                              covariance = S, inverse_correlation = Rinv, partial_correlation = Rpart,
                              spearman = sp, spearman_p = spp, kendall = kt, kendall_p = ktp, hoeffding = hd,
                              probability = P, lower = Lo, upper = Up, level = Float64(level), method = method)
end

"""
    CronbachAlpha / cronbach_alpha(dt, cols)

Cronbach's α (raw and standardized) for the item set and for each item excluded.
"""
Base.@kwdef struct CronbachAlpha
    names::Vector{Symbol}
    alpha::Float64
    standardized_alpha::Float64
    alpha_excluding::Vector{Float64}
    n::Int
end

function _alpha(X::Matrix{Float64})
    k = size(X, 2)
    k >= 2 || return NaN
    total = vec(sum(X; dims = 2))
    return k / (k - 1) * (1 - sum(Statistics.var(X[:, j]) for j in 1:k) / Statistics.var(total))
end

function cronbach_alpha(dt::DataTable, cols)
    X, names, _ = _numeric_matrix(dt, cols)
    k = length(names)
    k >= 2 || throw(ArgumentError("Cronbach's α needs at least two items."))
    size(X, 1) >= 3 || throw(ArgumentError("Cronbach's α needs at least three complete rows."))
    excl = Float64[_alpha(X[:, setdiff(1:k, j)]) for j in 1:k]
    R = Statistics.cor(X)
    rbar = sum(R[i, j] for i in 1:k for j in 1:k if i != j) / (k * (k - 1))
    return CronbachAlpha(names = names, alpha = _alpha(X), standardized_alpha = k * rbar / (1 + (k - 1) * rbar),
                         alpha_excluding = excl, n = size(X, 1))
end

"""
    OutlierDistances / outlier_distances(dt, cols; alpha = 0.05)

The reference Outlier Analysis: Mahalanobis distances with their upper
control limit (from the Beta distribution of d²·n/(n−1)²), jackknife
(leave-one-out) distances, and T² = d² with its limit.
"""
Base.@kwdef struct OutlierDistances
    rows::Vector{Int}
    mahalanobis::Vector{Float64}
    mahalanobis_ucl::Float64
    jackknife::Vector{Float64}
    t2::Vector{Float64}
    t2_ucl::Float64
    alpha::Float64
end

function outlier_distances(dt::DataTable, cols; alpha::Real = 0.05)
    0 < alpha < 1 || throw(ArgumentError("alpha must lie in (0, 1)."))
    X, names, rows = _numeric_matrix(dt, cols)
    n, p = size(X)
    n > p + 1 || throw(ArgumentError("Outlier analysis needs more than p + 1 complete rows."))
    μ = vec(mean(X; dims = 1))
    S = Statistics.cov(X)
    Sinv = LinearAlgebra.inv(LinearAlgebra.Symmetric(S))
    d2 = Float64[(X[i, :] .- μ)' * Sinv * (X[i, :] .- μ) for i in 1:n]
    q = Distributions.quantile(Distributions.Beta(p / 2, (n - p - 1) / 2), 1 - alpha)
    ucl2 = (n - 1)^2 / n * q
    jack = zeros(n)
    for i in 1:n
        idx = [r for r in 1:n if r != i]
        μi = vec(mean(X[idx, :]; dims = 1))
        Si = Statistics.cov(X[idx, :])
        jack[i] = sqrt(max((X[i, :] .- μi)' * LinearAlgebra.inv(LinearAlgebra.Symmetric(Si)) * (X[i, :] .- μi), 0.0))
    end
    return OutlierDistances(rows = rows, mahalanobis = sqrt.(max.(d2, 0.0)), mahalanobis_ucl = sqrt(ucl2),
                            jackknife = jack, t2 = d2, t2_ucl = ucl2, alpha = Float64(alpha))
end

# Principal components ----------------------------------------------------------------------------------

"""
    PrincipalComponents / principal_components(dt, cols; on = :correlations)

Eigenvalues (with Percent and Cum Percent), unit eigenvectors, the Loading
Matrix (eigenvector × √eigenvalue) and the component scores, on the
correlation, covariance or unscaled (uncentered cross-product) matrix.
"""
Base.@kwdef struct PrincipalComponents
    names::Vector{Symbol}
    on::Symbol
    eigenvalues::Vector{Float64}
    percent::Vector{Float64}
    cum_percent::Vector{Float64}
    eigenvectors::Matrix{Float64}
    loadings::Matrix{Float64}
    scores::Matrix{Float64}
    rows::Vector{Int}
    n::Int
end

function principal_components(dt::DataTable, cols; on::Symbol = :correlations)
    X, names, rows = _numeric_matrix(dt, cols)
    n, p = size(X)
    n >= 3 || throw(ArgumentError("Principal components need at least three complete rows."))
    if on === :correlations
        Z = (X .- mean(X; dims = 1)) ./ std(X; dims = 1)
        M = Z' * Z ./ (n - 1)
    elseif on === :covariances
        Z = X .- mean(X; dims = 1)
        M = Z' * Z ./ (n - 1)
    elseif on === :unscaled
        Z = X
        M = Z' * Z ./ (n - 1)
    else
        throw(ArgumentError("on must be :correlations, :covariances or :unscaled."))
    end
    all(isfinite, M) || throw(ArgumentError("A column is constant; principal components are undefined."))
    E = LinearAlgebra.eigen(LinearAlgebra.Symmetric(M))
    order = sortperm(E.values; rev = true)
    λ = max.(E.values[order], 0.0)
    V = E.vectors[:, order]
    for j in 1:p                               # sign convention: largest-magnitude loading positive
        k = argmax(abs.(V[:, j]))
        V[k, j] < 0 && (V[:, j] .*= -1)
    end
    tot = sum(λ)
    pct = tot > 0 ? 100 .* λ ./ tot : fill(NaN, p)
    return PrincipalComponents(names = names, on = on, eigenvalues = λ, percent = pct, cum_percent = cumsum(pct),
                               eigenvectors = V, loadings = V .* sqrt.(λ)', scores = Z * V, rows = rows, n = n)
end

# Factor analysis ----------------------------------------------------------------------------------------

"""
    FactorAnalysisResult / factor_analysis(dt, cols; nfactors, method = :principal_axis, rotation = :varimax)

Factor analysis on the correlation matrix: `:principal_axis` (iterated
communalities) or `:maximum_likelihood` (MultivariateStats.jl); rotations
`:none`, `:varimax`, `:quartimax`, `:equamax` (orthomax) and `:promax`.
Reports unrotated and rotated loadings, communalities, uniquenesses and the
variance explained by each factor.
"""
Base.@kwdef struct FactorAnalysisResult
    names::Vector{Symbol}
    method::Symbol
    rotation::Symbol
    nfactors::Int
    loadings::Matrix{Float64}
    rotated_loadings::Matrix{Float64}
    communalities::Vector{Float64}
    uniqueness::Vector{Float64}
    variance_explained::Vector{Float64}
    rotation_matrix::Matrix{Float64}
    iterations::Int
    n::Int
end

function _principal_axis(R::Matrix{Float64}, k::Int; maxiter::Int = 200, tol::Real = 1e-6)
    p = size(R, 1)
    Rinv = LinearAlgebra.inv(LinearAlgebra.Symmetric(R))
    h = Float64[1 - 1 / Rinv[j, j] for j in 1:p]          # squared multiple correlations
    L = zeros(p, k)
    iters = 0
    for it in 1:maxiter
        iters = it
        Rs = copy(R)
        for j in 1:p
            Rs[j, j] = h[j]
        end
        E = LinearAlgebra.eigen(LinearAlgebra.Symmetric(Rs))
        order = sortperm(E.values; rev = true)[1:k]
        λ = max.(E.values[order], 0.0)
        L = E.vectors[:, order] .* sqrt.(λ)'
        hnew = vec(sum(L .^ 2; dims = 2))
        done = maximum(abs.(hnew .- h)) < tol
        h = clamp.(hnew, 0.0, 1.0)
        done && break
    end
    return L, iters
end

# orthomax rotation (γ = 1 varimax, 0 quartimax, k/2 equamax) with Kaiser normalization
function _orthomax(L::Matrix{Float64}, γ::Real; maxiter::Int = 500, tol::Real = 1e-8)
    p, k = size(L)
    k >= 2 || return L, Matrix{Float64}(LinearAlgebra.I, k, k)
    h = sqrt.(vec(sum(L .^ 2; dims = 2)))
    h[h .== 0] .= 1.0
    A = L ./ h
    T = Matrix{Float64}(LinearAlgebra.I, k, k)
    d = 0.0
    for _ in 1:maxiter
        B = A * T
        G = A' * (B .^ 3 .- (γ / p) .* B * LinearAlgebra.Diagonal(vec(sum(B .^ 2; dims = 1))))
        F = LinearAlgebra.svd(G)
        T = F.U * F.Vt
        dnew = sum(F.S)
        abs(dnew - d) < tol * max(1.0, dnew) && break
        d = dnew
    end
    return (A * T) .* h, T
end

function _promax(L::Matrix{Float64}; power::Int = 4)
    V, T = _orthomax(L, 1.0)
    k = size(L, 2)
    k >= 2 || return V, T
    target = abs.(V) .^ power .* sign.(V)
    U = (V' * V) \ (V' * target)
    dsq = LinearAlgebra.diag(LinearAlgebra.inv(U' * U))
    U = U * LinearAlgebra.Diagonal(sqrt.(dsq))
    return V * U, T * U
end

function factor_analysis(dt::DataTable, cols; nfactors::Integer, method::Symbol = :principal_axis,
                         rotation::Symbol = :varimax)
    X, names, rows = _numeric_matrix(dt, cols)
    n, p = size(X)
    (1 <= nfactors < p) || throw(ArgumentError("nfactors must lie in 1:$(p - 1)."))
    n >= 3 || throw(ArgumentError("Factor analysis needs at least three complete rows."))
    Z = (X .- mean(X; dims = 1)) ./ std(X; dims = 1)
    all(isfinite, Z) || throw(ArgumentError("A column is constant."))
    R = Z' * Z ./ (n - 1)
    k = Int(nfactors)
    iters = 0
    if method === :principal_axis
        L, iters = _principal_axis(R, k)
    elseif method === :maximum_likelihood
        m = MultivariateStats.fit(MultivariateStats.FactorAnalysis, Matrix(Z'); maxoutdim = k, method = :cm)
        L = Matrix(MultivariateStats.loadings(m))
        # order factors by variance explained and fix signs
        order = sortperm(vec(sum(L .^ 2; dims = 1)); rev = true)
        L = L[:, order]
    else
        throw(ArgumentError("method must be :principal_axis or :maximum_likelihood."))
    end
    for j in 1:k
        i = argmax(abs.(L[:, j]))
        L[i, j] < 0 && (L[:, j] .*= -1)
    end
    if rotation === :none
        Lr, T = L, Matrix{Float64}(LinearAlgebra.I, k, k)
    elseif rotation === :varimax
        Lr, T = _orthomax(L, 1.0)
    elseif rotation === :quartimax
        Lr, T = _orthomax(L, 0.0)
    elseif rotation === :equamax
        Lr, T = _orthomax(L, k / 2)
    elseif rotation === :promax
        Lr, T = _promax(L)
    else
        throw(ArgumentError("rotation must be :none, :varimax, :quartimax, :equamax or :promax."))
    end
    comm = vec(sum(L .^ 2; dims = 2))
    return FactorAnalysisResult(names = names, method = method, rotation = rotation, nfactors = k, loadings = L,
                                rotated_loadings = Lr, communalities = comm, uniqueness = 1 .- comm,
                                variance_explained = vec(sum(Lr .^ 2; dims = 1)), rotation_matrix = T,
                                iterations = iters, n = n)
end

# Discriminant analysis -----------------------------------------------------------------------------------

"""
    DiscriminantResult / discriminant(dt, y, xs; method = :linear, priors = :equal, lambda = 0, gamma = 0)

Discriminant analysis: `:linear` (common covariance), `:quadratic`
(different covariances) or `:regularized` (λ shrinks each group covariance
toward the pooled one, γ toward its diagonal). Reports the classification
counts (actual × predicted), misclassification rate, posterior
probabilities, squared Mahalanobis distances to each group and the canonical
analysis: eigenvalues of W⁻¹B (within- and between-group SSCP, as in the
reference's Canonical Details), percent, canonical correlations
ρ² = λ / (1 + λ) and the coefficients scaled to unit pooled within-group
variance. `canonical_tests` and `manova_tests` add the likelihood-ratio and
MANOVA F tests.
"""
Base.@kwdef struct DiscriminantResult
    response::Symbol
    predictors::Vector{Symbol}
    levels::Vector{String}
    method::Symbol
    priors::Vector{Float64}
    n::Vector{Int}
    means::Matrix{Float64}             # groups × p
    pooled_covariance::Matrix{Float64}
    actual::Vector{Int}
    predicted::Vector{Int}
    posterior::Matrix{Float64}
    distances::Matrix{Float64}         # squared Mahalanobis, rows × groups
    counts::Matrix{Int}
    misclassified::Int
    misclassification_rate::Float64
    canonical_eigenvalues::Vector{Float64}
    canonical_percent::Vector{Float64}
    canonical_correlations::Vector{Float64}
    canonical_coefficients::Matrix{Float64}
    rows::Vector{Int}
    model::Any
end

function _group_matrices(dt, y, xs)
    yname = Symbol(y)
    has_column(dt, yname) || throw(ArgumentError("Unknown column $yname."))
    X, names, rows = _numeric_matrix(dt, xs)
    yv = [column(dt, yname).data[i] for i in rows]
    keep = [i for i in eachindex(yv) if yv[i] !== missing]
    X = X[keep, :]; rows = rows[keep]; yv = yv[keep]
    levels = String[string(l) for l in (try sort(unique(yv)) catch; sort(string.(unique(yv))) end)]
    g = Int[findfirst(==(string(v)), levels) for v in yv]
    return X, names, rows, levels, g, yname
end

function discriminant(dt::DataTable, y, xs; method::Symbol = :linear, priors = :equal, lambda::Real = 0.0, gamma::Real = 0.0)
    method in (:linear, :quadratic, :regularized) || throw(ArgumentError("method must be :linear, :quadratic or :regularized."))
    (0 <= lambda <= 1 && 0 <= gamma <= 1) || throw(ArgumentError("lambda and gamma must lie in [0, 1]."))
    X, names, rows, levels, g, yname = _group_matrices(dt, y, xs)
    n, p = size(X)
    G = length(levels)
    G >= 2 || throw(ArgumentError("The response needs at least two levels."))
    ns = Int[count(==(k), g) for k in 1:G]
    all(ns .>= 2) || throw(ArgumentError("Every group needs at least two rows."))
    π = priors === :equal ? fill(1 / G, G) : priors === :proportional ? ns ./ n :
        (length(priors) == G && all(>=(0), priors) ? Float64.(priors) ./ sum(priors) : throw(ArgumentError("priors must be :equal, :proportional or one weight per level.")))
    M = zeros(G, p)
    Sg = [zeros(p, p) for _ in 1:G]
    for k in 1:G
        idx = findall(==(k), g)
        M[k, :] = vec(mean(X[idx, :]; dims = 1))
        Sg[k] = Statistics.cov(X[idx, :])
    end
    Sw = sum((ns[k] - 1) .* Sg[k] for k in 1:G) ./ (n - G)
    covs = if method === :linear
        [Sw for _ in 1:G]
    elseif method === :quadratic
        Sg
    else
        [begin
             S = (1 - lambda) .* Sg[k] .+ lambda .* Sw
             (1 - gamma) .* S .+ gamma .* LinearAlgebra.Diagonal(LinearAlgebra.diag(S))
         end for k in 1:G]
    end
    invs = [LinearAlgebra.inv(LinearAlgebra.Symmetric(Matrix(C))) for C in covs]
    logdets = [LinearAlgebra.logdet(LinearAlgebra.Symmetric(Matrix(C))) for C in covs]
    D = zeros(n, G)
    post = zeros(n, G)
    for i in 1:n
        for k in 1:G
            d = X[i, :] .- M[k, :]
            D[i, k] = d' * invs[k] * d
        end
        s = Float64[-0.5 * D[i, k] - (method === :linear ? 0.0 : 0.5 * logdets[k]) + log(π[k]) for k in 1:G]
        m = maximum(s)
        w = exp.(s .- m)
        post[i, :] = w ./ sum(w)
    end
    pred = Int[argmax(post[i, :]) for i in 1:n]
    counts = zeros(Int, G, G)
    for i in 1:n
        counts[g[i], pred[i]] += 1
    end
    mis = n - sum(LinearAlgebra.diag(counts))
    # canonical analysis: eigen of Sw⁻¹ Sb
    μ = vec(mean(X; dims = 1))
    Bm = sum(ns[k] .* (M[k, :] .- μ) * (M[k, :] .- μ)' for k in 1:G)        # between-group SSCP B
    C = LinearAlgebra.cholesky(LinearAlgebra.Symmetric((n - G) .* Sw))     # within-group SSCP W = C C'
    A = C.L \ Bm / C.U                                                      # eigenvalues of W⁻¹B
    E = LinearAlgebra.eigen(LinearAlgebra.Symmetric(Matrix(A)))
    order = sortperm(E.values; rev = true)[1:min(G - 1, p)]
    λ = max.(E.values[order], 0.0)
    coef = (C.U \ E.vectors[:, order]) .* sqrt(n - G)       # within-group variance of the canonical scores = 1
    for j in eachindex(λ)
        i = argmax(abs.(coef[:, j]))
        coef[i, j] < 0 && (coef[:, j] .*= -1)
    end
    tot = sum(λ)
    return DiscriminantResult(response = yname, predictors = names, levels = levels, method = method, priors = π,
                              n = ns, means = M, pooled_covariance = Sw, actual = g, predicted = pred, posterior = post,
                              distances = D, counts = counts, misclassified = mis, misclassification_rate = mis / n,
                              canonical_eigenvalues = λ, canonical_percent = tot > 0 ? 100 .* λ ./ tot : fill(NaN, length(λ)),
                              canonical_correlations = sqrt.(λ ./ (1 .+ λ)), canonical_coefficients = coef, rows = rows,
                              model = (means = M, invs = invs, logdets = logdets, priors = π, method = method))
end

# Rao's F approximation to Wilks' Λ with p variables, q hypothesis df and v error df (Inferred: the
# standard formula, as in CANDISC / CANCORR).
function _rao_f(Λ::Real, p::Integer, q::Integer, v::Real)
    pq = p * q
    pq > 0 || return (NaN, NaN, NaN, NaN)
    t = p^2 + q^2 - 5 > 0 ? sqrt((p^2 * q^2 - 4) / (p^2 + q^2 - 5)) : 1.0
    r = v - (p - q + 1) / 2
    u = (pq - 2) / 4
    df2 = r * t - 2u
    (0 < Λ <= 1 && df2 > 0) || return (NaN, Float64(pq), df2, NaN)
    L = Λ^(1 / t)
    F = (1 - L) / L * df2 / pq
    return (F, Float64(pq), df2, _fprob(F, pq, df2))
end

_fprob(F, d1, d2) = (isfinite(F) && d1 > 0 && d2 > 0) ?
                    Distributions.ccdf(Distributions.FDist(d1, d2), max(F, 0.0)) : NaN

"""
    canonical_tests(res::DiscriminantResult) -> (likelihood_ratio, approx_f, num_df, den_df, prob_f)

The Canonical Details tests: for dimension k the likelihood ratio Λₖ = ∏ᵢ≥ₖ 1 / (1 + λᵢ) that the
k-th and all later canonical correlations are zero, with Rao's F approximation on
(p − k + 1)(q − k + 1) numerator df, q = groups − 1 and error df n − groups (Inferred: the CANDISC
formulas).
"""
function canonical_tests(res::DiscriminantResult)
    λ = res.canonical_eigenvalues
    s = length(λ); p = length(res.predictors); G = length(res.levels); n = sum(res.n)
    q = G - 1; v = n - G
    lr = zeros(s); F = zeros(s); df1 = zeros(s); df2 = zeros(s); pv = zeros(s)
    for k in 1:s
        lr[k] = prod(1 / (1 + λ[i]) for i in k:s)
        F[k], df1[k], df2[k], pv[k] = _rao_f(lr[k], p - k + 1, q - k + 1, v)
    end
    return (likelihood_ratio = lr, approx_f = F, num_df = df1, den_df = df2, prob_f = pv)
end

"""
    manova_tests(res::DiscriminantResult) -> Vector{NamedTuple}

Wilks' Lambda, Pillai's Trace, Hotelling-Lawley and Roy's Max Root for the group effect with their
F approximations (Inferred: the standard MANOVA forms; Roy's F is the usual upper bound).
"""
function manova_tests(res::DiscriminantResult)
    λ = res.canonical_eigenvalues
    p = length(res.predictors); G = length(res.levels); n = sum(res.n)
    q = G - 1; v = n - G
    s = min(p, q); m = (abs(p - q) - 1) / 2; N = (v - p - 1) / 2
    out = NamedTuple{(:test, :value, :approx_f, :num_df, :den_df, :prob_f),
                     Tuple{String,Float64,Float64,Float64,Float64,Float64}}[]
    Λ = prod(1 / (1 + l) for l in λ; init = 1.0)
    F, d1, d2, pv = _rao_f(Λ, p, q, v)
    push!(out, (test = "Wilks' Lambda", value = Λ, approx_f = F, num_df = d1, den_df = d2, prob_f = pv))
    V = sum(l / (1 + l) for l in λ; init = 0.0)
    d1 = s * (2m + s + 1); d2 = s * (2N + s + 1)
    F = (s - V > 0 && d1 > 0 && d2 > 0) ? (2N + s + 1) / (2m + s + 1) * V / (s - V) : NaN
    push!(out, (test = "Pillai's Trace", value = V, approx_f = F, num_df = d1, den_df = d2, prob_f = _fprob(F, d1, d2)))
    U = sum(λ; init = 0.0)
    d1 = s * (2m + s + 1); d2 = 2 * (s * N + 1)
    F = (d1 > 0 && d2 > 0) ? 2 * (s * N + 1) * U / (s^2 * (2m + s + 1)) : NaN
    push!(out, (test = "Hotelling-Lawley", value = U, approx_f = F, num_df = d1, den_df = d2, prob_f = _fprob(F, d1, d2)))
    θ = maximum(λ; init = 0.0)
    r = max(p, q)
    d1 = Float64(r); d2 = Float64(v - r + q)
    F = d2 > 0 ? θ * d2 / r : NaN
    push!(out, (test = "Roy's Max Root", value = θ, approx_f = F, num_df = d1, den_df = d2, prob_f = _fprob(F, d1, d2)))
    return out
end

# Clustering -------------------------------------------------------------------------------------------------

function _standardize!(Z::Matrix{Float64})
    @views for j in axes(Z, 2)
        col = Z[:, j]
        μ = mean(col)
        s = std(col; mean = μ)
        if s > 0
            StatsBase.zscore!(col, μ, s)
        else
            fill!(col, 0.0)
        end
    end
    return Z
end

_standardize(X::Matrix{Float64}) = _standardize!(copy(X))

"""
    HierarchicalClusterResult / hierarchical_cluster(dt, cols; method = :ward, nclusters, standardize = true)

Hierarchical clustering (Clustering.jl) on Euclidean distances of the
(standardized) columns with the reference methods Ward, Average, Centroid,
Single, Complete; cluster assignment for `nclusters`, the merge heights and
the cluster summary (counts and means in original units).
"""
Base.@kwdef struct HierarchicalClusterResult
    names::Vector{Symbol}
    method::Symbol
    standardized::Bool
    nclusters::Int
    assignment::Vector{Int}
    counts::Vector{Int}
    means::Matrix{Float64}
    heights::Vector{Float64}
    merges::Matrix{Int}
    rows::Vector{Int}
end

const _LINKAGE = Dict(:ward => :ward, :average => :average, :single => :single, :complete => :complete)

# Centroid linkage (Lance-Williams on squared Euclidean distances); returns merges
# in the Clustering.jl convention, heights (unsquared) and the cut assignment.
function _centroid_hclust(D::Matrix{Float64}, k::Int)
    n = size(D, 1)
    d = D .^ 2
    active = collect(1:n)
    ids = collect(-(1:n))
    sizes = ones(Int, n)
    members = [Int[i] for i in 1:n]
    merges = zeros(Int, n - 1, 2)
    heights = zeros(n - 1)
    assignment = zeros(Int, n)
    for step in 1:(n - 1)
        best = Inf; bi = 0; bj = 0
        for a in eachindex(active), b in (a + 1):length(active)
            i, j = active[a], active[b]
            if d[i, j] < best
                best = d[i, j]; bi = a; bj = b
            end
        end
        i, j = active[bi], active[bj]
        merges[step, 1] = ids[i]
        merges[step, 2] = ids[j]
        heights[step] = sqrt(max(best, 0.0))
        ni, nj = sizes[i], sizes[j]
        nk = ni + nj
        for m in active
            (m == i || m == j) && continue
            d[i, m] = d[m, i] = (ni * d[i, m] + nj * d[j, m]) / nk - ni * nj * best / nk^2
        end
        sizes[i] = nk; ids[i] = step; append!(members[i], members[j])
        deleteat!(active, bj)
        if length(active) == k
            for (c, idx) in enumerate(active), r in members[idx]
                assignment[r] = c
            end
        end
    end
    return merges, heights, assignment
end

function _pairwise_euclidean(Z::Matrix{Float64})
    n, p = size(Z)
    D = zeros(Float64, n, n)
    @inbounds for j in 1:n
        for i in (j + 1):n
            s = 0.0
            for m in 1:p
                d = Z[i, m] - Z[j, m]
                s += d * d
            end
            r = sqrt(s)
            D[i, j] = r
            D[j, i] = r
        end
    end
    return D
end

function hierarchical_cluster(dt::DataTable, cols; method::Symbol = :ward, nclusters::Integer, standardize::Bool = true)
    (haskey(_LINKAGE, method) || method === :centroid) || throw(ArgumentError("method must be :ward, :average, :centroid, :single or :complete."))
    X, names, rows = _numeric_matrix(dt, cols)
    n = size(X, 1)
    (2 <= nclusters <= n) || throw(ArgumentError("nclusters must lie in 2:$n."))
    Z = standardize ? _standardize(X) : X
    D = _pairwise_euclidean(Z)
    if method === :centroid
        merges, heights, a = _centroid_hclust(D, Int(nclusters))
    else
        h = Clustering.hclust(D; linkage = _LINKAGE[method])
        a = Clustering.cutree(h; k = Int(nclusters))
        merges, heights = h.merges, h.heights
    end
    k = maximum(a)
    counts = Int[count(==(c), a) for c in 1:k]
    means = vcat([mean(X[a .== c, :]; dims = 1) for c in 1:k]...)
    return HierarchicalClusterResult(names = names, method = method, standardized = standardize, nclusters = k,
                                     assignment = a, counts = counts, means = means, heights = heights,
                                     merges = merges, rows = rows)
end

"""
    clustering_history(res::HierarchicalClusterResult; labels = nothing)
        -> (nclusters, distance, leader, joiner)

The Clustering History table: for every merge the number of clusters left, the merge distance and
the Leader / Joiner — the lowest original row (or its label, indexed like `res.rows`) of each joined
cluster, Leader being the lower one (Inferred).
"""
function clustering_history(res::HierarchicalClusterResult; labels = nothing)
    n = length(res.rows)
    steps = size(res.merges, 1)
    rep = zeros(Int, steps)
    lab(i) = labels === nothing ? res.rows[i] : labels[i]
    r(id) = id < 0 ? -id : rep[id]
    nclusters = zeros(Int, steps); leader = Any[]; joiner = Any[]
    for s in 1:steps
        lo, hi = minmax(r(res.merges[s, 1]), r(res.merges[s, 2]))
        rep[s] = lo
        nclusters[s] = n - s
        push!(leader, lab(lo)); push!(joiner, lab(hi))
    end
    return (nclusters = nclusters, distance = copy(res.heights), leader = leader, joiner = joiner)
end

"""
    KMeansResult / kmeans_cluster(dt, cols; nclusters, standardize = true, seed = nothing, starts = 10)

K-means (Clustering.jl, k-means++ seeding) with `starts` seeded restarts,
keeping the lowest total within-cluster sum of squares; cluster counts,
means and standard deviations (original units) and within-cluster SS.
"""
Base.@kwdef struct KMeansResult
    names::Vector{Symbol}
    nclusters::Int
    standardized::Bool
    assignment::Vector{Int}
    counts::Vector{Int}
    means::Matrix{Float64}
    stds::Matrix{Float64}
    within_ss::Float64
    iterations::Int
    converged::Bool
    rows::Vector{Int}
end

function kmeans_cluster(dt::DataTable, cols; nclusters::Integer, standardize::Bool = true, seed = nothing, starts::Integer = 10)
    X, names, rows = _numeric_matrix(dt, cols)
    n = size(X, 1)
    (2 <= nclusters < n) || throw(ArgumentError("nclusters must lie in 2:$(n - 1)."))
    Z = standardize ? _standardize(X) : X
    rng = seed === nothing ? Random.MersenneTwister() : Random.MersenneTwister(seed)
    best = nothing
    for _ in 1:starts
        r = Clustering.kmeans(Matrix(Z'), Int(nclusters); rng = rng, maxiter = 300)
        (best === nothing || r.totalcost < best.totalcost) && (best = r)
    end
    a = Clustering.assignments(best)
    k = Int(nclusters)
    counts = Int[count(==(c), a) for c in 1:k]
    means = vcat([count(==(c), a) > 0 ? mean(X[a .== c, :]; dims = 1) : fill(NaN, 1, size(X, 2)) for c in 1:k]...)
    stds = vcat([count(==(c), a) > 1 ? std(X[a .== c, :]; dims = 1) : fill(NaN, 1, size(X, 2)) for c in 1:k]...)
    return KMeansResult(names = names, nclusters = k, standardized = standardize, assignment = a, counts = counts,
                        means = means, stds = stds, within_ss = best.totalcost, iterations = best.iterations,
                        converged = best.converged, rows = rows)
end

# Partial least squares --------------------------------------------------------------------------------------

"""
    PLSResult / partial_least_squares(dt, ys, xs; nfactors, method = :nipals, validation = :kfold, folds = 7,
                                     seed = nothing, scale = true, max_factors = nfactors)

PLS regression on centred (and scaled) data by NIPALS or SIMPLS. With
validation, Root Mean PRESS is computed for 1…`max_factors` factors by
K-fold (`folds`, seeded) or leave-one-out cross-validation and the number of
factors with the smallest value is used (unless `nfactors` is given).
Reports percent variation explained for X and Y, weights, loadings, scores,
VIP, coefficients in original units and fitted values.
"""
Base.@kwdef struct PLSResult
    responses::Vector{Symbol}
    predictors::Vector{Symbol}
    method::Symbol
    nfactors::Int
    x_percent::Vector{Float64}
    y_percent::Vector{Float64}
    x_weights::Matrix{Float64}
    x_loadings::Matrix{Float64}
    y_loadings::Matrix{Float64}
    x_scores::Matrix{Float64}
    coefficients::Matrix{Float64}      # p × q, original units
    intercept::Vector{Float64}
    vip::Vector{Float64}
    fitted::Matrix{Float64}
    root_mean_press::Vector{Float64}
    validation::Symbol
    rows::Vector{Int}
    n::Int
end

function _pls_fit(X::Matrix{Float64}, Y::Matrix{Float64}, A::Int, method::Symbol)
    n, p = size(X); q = size(Y, 2)
    W = zeros(p, A); P = zeros(p, A); Q = zeros(q, A); T = zeros(n, A); b = zeros(A)
    E = copy(X); F = copy(Y)
    ssx0 = sum(abs2, X); ssy0 = sum(abs2, Y)
    xpct = zeros(A); ypct = zeros(A)
    if method === :nipals
        for a in 1:A
            u = F[:, argmax(vec(sum(abs2, F; dims = 1)))]
            t = zeros(n); w = zeros(p); qv = zeros(q)
            for _ in 1:500
                w = E' * u; w ./= LinearAlgebra.norm(w)
                tnew = E * w
                qv = F' * tnew; qv ./= LinearAlgebra.norm(qv)
                unew = F * qv
                conv = LinearAlgebra.norm(tnew .- t) <= 1e-12 * max(1.0, LinearAlgebra.norm(tnew))
                t = tnew; u = unew
                conv && break
            end
            tt = t' * t
            pv = E' * t ./ tt
            ba = (u' * t) / tt
            W[:, a] = w; P[:, a] = pv; Q[:, a] = qv; T[:, a] = t; b[a] = ba
            E .-= t * pv'
            F .-= ba .* t * qv'
            xpct[a] = 100 * (tt * sum(abs2, pv)) / ssx0
            ypct[a] = 100 * (ba^2 * tt * sum(abs2, qv)) / ssy0
        end
        R = W * LinearAlgebra.inv(P' * W)
        B = R * LinearAlgebra.Diagonal(b) * Q'
        return (W = W, P = P, Q = Q, T = T, B = B, xpct = xpct, ypct = ypct, R = R, b = b)
    end
    method === :simpls || throw(ArgumentError("method must be :nipals or :simpls."))
    S = X' * Y
    V = zeros(p, 0)
    R = zeros(p, A)
    for a in 1:A
        Es = LinearAlgebra.eigen(LinearAlgebra.Symmetric(S * S'))
        r = Es.vectors[:, argmax(Es.values)]
        t = X * r
        t .-= mean(t)
        nt = LinearAlgebra.norm(t)
        t ./= nt; r ./= nt
        pv = X' * t
        qv = Y' * t
        v = copy(pv)
        if size(V, 2) > 0
            v .-= V * (V' * pv)
        end
        v ./= LinearAlgebra.norm(v)
        S .-= v * (v' * S)
        V = hcat(V, v)
        R[:, a] = r; T[:, a] = t; P[:, a] = pv; Q[:, a] = qv; W[:, a] = r ./ LinearAlgebra.norm(r)
        xpct[a] = 100 * sum(abs2, pv) / ssx0
        ypct[a] = 100 * sum(abs2, qv) / ssy0
        b[a] = 1.0
    end
    B = R * Q'
    return (W = W, P = P, Q = Q, T = T, B = B, xpct = xpct, ypct = ypct, R = R, b = b)
end

function _vip(fit, A::Int)
    W = fit.W[:, 1:A]
    p = size(W, 1)
    ssy = Float64[fit.ypct[a] for a in 1:A]
    tot = sum(ssy)
    tot > 0 || return fill(NaN, p)
    return Float64[sqrt(p * sum(ssy[a] * (W[j, a] / LinearAlgebra.norm(W[:, a]))^2 for a in 1:A) / tot) for j in 1:p]
end

function partial_least_squares(dt::DataTable, ys, xs; nfactors = nothing, method::Symbol = :nipals,
                               validation::Symbol = :kfold, folds::Integer = 7, seed = nothing, scale::Bool = true,
                               max_factors = nothing)
    ynames = Symbol[Symbol(c) for c in (ys isa Union{Symbol,AbstractString} ? [ys] : ys)]
    X0, xnames, rows = _numeric_matrix(dt, vcat(ynames, xs))
    q = length(ynames)
    Y = X0[:, 1:q]; X = X0[:, (q + 1):end]
    xnames = xnames[(q + 1):end]
    n, p = size(X)
    n >= 3 || throw(ArgumentError("PLS needs at least three complete rows."))
    validation in (:none, :kfold, :loo) || throw(ArgumentError("validation must be :none, :kfold or :loo."))
    amax = max_factors === nothing ? (nfactors === nothing ? min(p, n - 1, 15) : Int(nfactors)) : Int(max_factors)
    (1 <= amax <= min(p, n - 1)) || throw(ArgumentError("The number of factors must lie in 1:$(min(p, n - 1))."))
    μx = vec(mean(X; dims = 1)); μy = vec(mean(Y; dims = 1))
    sx = scale ? vec(std(X; dims = 1)) : ones(p); sy = scale ? vec(std(Y; dims = 1)) : ones(q)
    (all(>(0), sx) && all(>(0), sy)) || throw(ArgumentError("A column is constant."))
    Xs = (X .- μx') ./ sx'; Ys = (Y .- μy') ./ sy'
    rmpress = Float64[]
    if validation !== :none && nfactors === nothing
        rng = seed === nothing ? Random.MersenneTwister() : Random.MersenneTwister(seed)
        nf = validation === :loo ? n : Int(folds)
        (2 <= nf <= n) || throw(ArgumentError("folds must lie in 2:$n."))
        perm = Random.randperm(rng, n)
        fold_of = zeros(Int, n)
        for (i, r) in enumerate(perm)
            fold_of[r] = mod1(i, nf)
        end
        press = zeros(amax)
        for f in 1:nf
            test = findall(==(f), fold_of); train = findall(!=(f), fold_of)
            isempty(test) && continue
            μxt = vec(mean(X[train, :]; dims = 1)); μyt = vec(mean(Y[train, :]; dims = 1))
            sxt = scale ? vec(std(X[train, :]; dims = 1)) : ones(p); syt = scale ? vec(std(Y[train, :]; dims = 1)) : ones(q)
            sxt[sxt .== 0] .= 1; syt[syt .== 0] .= 1
            amax_f = min(amax, length(train) - 1)
            fit = _pls_fit((X[train, :] .- μxt') ./ sxt', (Y[train, :] .- μyt') ./ syt', amax_f, method)
            for a in 1:amax
                aa = min(a, amax_f)
                B = fit.R[:, 1:aa] * LinearAlgebra.Diagonal(fit.b[1:aa]) * fit.Q[:, 1:aa]'
                pred = ((X[test, :] .- μxt') ./ sxt') * B
                press[a] += sum(abs2, pred .- (Y[test, :] .- μyt') ./ syt')
            end
        end
        rmpress = sqrt.(press ./ (n * q))
        A = argmin(rmpress)
    else
        A = nfactors === nothing ? amax : Int(nfactors)
    end
    fit = _pls_fit(Xs, Ys, A, method)
    Bs = fit.B
    B = (Bs .* sy') ./ sx                                   # original units
    intercept = μy .- B' * μx
    fitted = X * B .+ intercept'
    return PLSResult(responses = ynames, predictors = xnames, method = method, nfactors = A, x_percent = fit.xpct,
                     y_percent = fit.ypct, x_weights = fit.W, x_loadings = fit.P, y_loadings = fit.Q,
                     x_scores = fit.T, coefficients = B, intercept = intercept, vip = _vip(fit, A), fitted = fitted,
                     root_mean_press = rmpress, validation = nfactors === nothing ? validation : :none, rows = rows, n = n)
end

# Hotelling's T² ------------------------------------------------------------------------------------------------

"""
    HotellingT2 / hotelling_t2(dt, cols; mu0 = zeros)

The reference Multivariate "Hotelling's T² Test" of a specified mean
vector: T² = n(x̄ − μ₀)'S⁻¹(x̄ − μ₀), F = (n − p)/(p(n − 1))·T² on (p, n − p) df.
"""
Base.@kwdef struct HotellingT2
    names::Vector{Symbol}
    n::Int
    p::Int
    mu0::Vector{Float64}
    mean::Vector{Float64}
    t2::Float64
    f::Float64
    df1::Int
    df2::Int
    pvalue::Float64
end

function hotelling_t2(dt::DataTable, cols; mu0 = nothing)
    X, names, _ = _numeric_matrix(dt, cols)
    n, p = size(X)
    n > p || throw(ArgumentError("Hotelling's T² needs more complete rows than variables."))
    μ0 = mu0 === nothing ? zeros(p) : Float64.(collect(mu0))
    length(μ0) == p || throw(ArgumentError("mu0 must have one value per column."))
    xbar = vec(mean(X; dims = 1))
    S = Statistics.cov(X)
    d = xbar .- μ0
    t2 = n * (d' * LinearAlgebra.inv(LinearAlgebra.Symmetric(S)) * d)
    f = (n - p) / (p * (n - 1)) * t2
    return HotellingT2(names = names, n = n, p = p, mu0 = μ0, mean = xbar, t2 = t2, f = f, df1 = p, df2 = n - p,
                       pvalue = Distributions.ccdf(Distributions.FDist(p, n - p), f))
end
