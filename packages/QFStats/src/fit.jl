# ---------------------------------------------------------------------------
# Distribution fitting
#
# One MLE engine serves every family of the reference Fit Distribution menu.
# Densities come from Distributions.jl or `distributions.jl`; the fit itself
# is a Nelder-Mead minimization of the negative log-likelihood over
# unconstrained reparameterizations of bounded parameters (log for one-sided
# bounds, logit for two-sided), so no autodiff or version-specific Optim API
# is used. Standard errors are Wald, from a central finite-difference Hessian
# at the optimum; the reference's Normal fit is the exception: it reports the
# sample mean and the (n-1) standard deviation with t / chi-square intervals,
# and that convention is kept (Inferred). Families with their own fitter
# (closed forms, EM for mixtures) skip the optimizer but share the rest.
# Parameterizations follow the reference report labels; Distributions.jl
# orders differ for Weibull, Loglogistic and Frechet and are mapped below.
# ---------------------------------------------------------------------------

# Family registry --------------------------------------------------------------

struct FamilySpec
    key::Symbol
    label::String
    types::Vector{String}       # report "Type" column
    params::Vector{String}      # report "Parameter" column
    names::Vector{Symbol}       # canonical keys accepted by `fixed`
    bounds::Function            # x -> Vector{(lo, hi)}; bounds may depend on the sample
    support::Symbol             # :real, :positive, :unit_interval
    start::Function             # x -> starting values (strictly inside the bounds)
    dist::Function              # θ -> distribution object
    fitter::Union{Nothing,Function}   # exact / dedicated MLE, used when nothing is fixed
    gof::Symbol                 # default goodness-of-fit test
    compare::Bool               # takes part in "Fit All"
    discrete::Bool              # count data (reference "Discrete Fit" menu)
end

const _FAMILIES = Dict{Symbol,FamilySpec}()

const _R = (-Inf, Inf)
const _P = (0.0, Inf)
const _U = (0.0, 1.0)

function _family!(key, label, types, params, names, bounds, support, start, dist;
                  fitter = nothing, gof = :cramer_von_mises, compare = true, discrete = false)
    _FAMILIES[key] = FamilySpec(key, label, types, params, names, bounds, support,
                                start, dist, fitter, gof, compare, discrete)
end

_std_n(z) = (n = length(z); n > 1 ? sqrt(sum(abs2, z .- mean(z)) / n) : 1e-8)
_sd(x) = (s = length(x) > 1 ? std(x) : 1.0; s > 0 ? s : 1.0)
_below_min(x) = (mn = minimum(x); mn - max(1e-3 * (maximum(x) - mn), 1e-6 * max(1.0, abs(mn))))

_start_normal(x) = (mean(x), _sd(x))
_start_lognormal(x) = (lz = log.(x); (mean(lz), max(_std_n(lz), 1e-8)))
_start_exponential(x) = (mean(x),)
function _start_weibull(x)
    m = mean(x)
    cv = _sd(x) / m
    β0 = cv > 0 ? max(cv^(-1.086), 0.1) : 1.2
    α0 = m / Distributions.mean(Distributions.Weibull(β0, 1.0))
    return (max(α0, 1e-8), β0)
end
function _start_gamma(x)
    m = mean(x)
    v = _sd(x)^2
    return (max(m^2 / v, 1e-3), max(v / m, 1e-8))
end
function _start_beta(x)
    m = mean(x)
    v = length(x) > 1 ? Statistics.var(x) : 0.1
    c = m * (1 - m) / max(v, 1e-12) - 1
    return (max(m * c, 0.05), max((1 - m) * c, 0.05))
end
function _start_sev(x)
    σ0 = max(_sd(x) * sqrt(6) / π, 1e-8)
    return (mean(x) + EULER_GAMMA * σ0, σ0)
end
function _start_cauchy(x)
    xs = sort(x)
    return (quantile_ref(xs, 0.5),
            max((quantile_ref(xs, 0.75) - quantile_ref(xs, 0.25)) / 2, 1e-8))
end
_start_logistic(x) = (mean(x), max(_sd(x) * sqrt(3) / π, 1e-8))
_start_loglogistic(x) = (lz = log.(x); (mean(lz), max(_sd(lz) * sqrt(3) / π, 1e-8)))
function _start_frechet(x)
    lz = log.(x)
    s = max(_sd(lz) * sqrt(6) / π, 1e-8)
    return (mean(lz) + EULER_GAMMA * s, s)
end
function _start_johnson_su(x)
    xs = sort(x)
    iqr = quantile_ref(xs, 0.75) - quantile_ref(xs, 0.25)
    return (0.0, 1.0, quantile_ref(xs, 0.5), max(iqr / 1.35, 1e-8))
end
function _start_johnson_sb(x)
    mn, mx = minimum(x), maximum(x)
    θ0 = _below_min(x)
    σ0 = (mx - θ0) * 1.05
    return (0.0, 1.0, θ0, σ0)
end
function _start_johnson_sl(x)
    θ0 = _below_min(x)
    lz = log.(x .- θ0)
    s = max(_std_n(lz), 1e-8)
    return (-mean(lz) / s, 1 / s, θ0)
end
function _start_glog(x)
    if all(>(0), x)
        lz = log.(x)
        return (mean(lz), max(_std_n(lz), 1e-8), max(0.1 * quantile_ref(sort(x), 0.5), 1e-8))
    end
    λ0 = _sd(x)
    g = [_glog(v, λ0) for v in x]
    return (mean(g), max(_std_n(g), 1e-8), λ0)
end
function _start_shash(x)
    xs = sort(x)
    iqr = quantile_ref(xs, 0.75) - quantile_ref(xs, 0.25)
    return (0.0, 1.0, quantile_ref(xs, 0.5), max(iqr / 1.35, 1e-8))
end
function _start_weibull_threshold(x)
    θ0 = _below_min(x)
    α0, β0 = _start_weibull(x .- θ0)
    return (α0, β0, θ0)
end

_closed_normal(x) = (mean(x), length(x) > 1 ? std(x) : NaN)
_closed_lognormal(x) = (lz = log.(x); (mean(lz), max(_std_n(lz), 1e-8)))
_closed_exponential(x) = Distributions.params(Distributions.fit_mle(Distributions.Exponential, x))
function _fit_mle_gamma(x)
    length(x) > 1 && maximum(x) > minimum(x) || return _start_gamma(x)
    return Distributions.params(Distributions.fit_mle(Distributions.Gamma, x))
end
function _fit_mle_beta(x)
    length(x) > 1 && maximum(x) > minimum(x) || return _start_beta(x)
    return Distributions.params(Distributions.fit_mle(Distributions.Beta, x))
end
function _fit_mle_weibull(x)
    length(x) > 1 && maximum(x) > minimum(x) || return _start_weibull(x)
    β, α = Distributions.params(Distributions.fit_mle(Distributions.Weibull, x))
    return (α, β)
end

_family!(:normal, "Normal", ["Location", "Dispersion"], ["μ", "σ"], [:mu, :sigma],
         x -> [_R, _P], :real, _start_normal, θ -> Distributions.Normal(θ[1], θ[2]);
         fitter = _closed_normal, gof = :shapiro_wilk)
_family!(:lognormal, "Lognormal", ["Location", "Dispersion"], ["μ", "σ"], [:mu, :sigma],
         x -> [_R, _P], :positive, _start_lognormal, θ -> Distributions.LogNormal(θ[1], θ[2]);
         fitter = _closed_lognormal, gof = :shapiro_wilk)
_family!(:weibull, "Weibull", ["Scale", "Shape"], ["α", "β"], [:alpha, :beta],
         x -> [_P, _P], :positive, _start_weibull, θ -> Distributions.Weibull(θ[2], θ[1]);
         fitter = _fit_mle_weibull)
_family!(:exponential, "Exponential", ["Scale"], ["σ"], [:sigma],
         x -> [_P], :positive, _start_exponential, θ -> Distributions.Exponential(θ[1]);
         fitter = _closed_exponential, gof = :kolmogorov)
_family!(:gamma, "Gamma", ["Shape", "Scale"], ["α", "σ"], [:alpha, :sigma],
         x -> [_P, _P], :positive, _start_gamma, θ -> Distributions.Gamma(θ[1], θ[2]);
         fitter = _fit_mle_gamma, gof = :kolmogorov)     # only reachable with all parameters fixed (reference rule)
_family!(:beta, "Beta", ["Shape", "Shape"], ["α", "β"], [:alpha, :beta],
         x -> [_P, _P], :unit_interval, _start_beta, θ -> Distributions.Beta(θ[1], θ[2]);
         fitter = _fit_mle_beta, gof = :kolmogorov)
_family!(:sev, "Extreme Value", ["Location", "Scale"], ["μ", "σ"], [:mu, :sigma],
         x -> [_R, _P], :real, _start_sev, θ -> SmallestExtremeValue(θ[1], θ[2]))
_family!(:cauchy, "Cauchy", ["Location", "Scale"], ["μ", "σ"], [:mu, :sigma],
         x -> [_R, _P], :real, _start_cauchy, θ -> Distributions.Cauchy(θ[1], θ[2]))
_family!(:logistic, "Logistic", ["Location", "Scale"], ["μ", "σ"], [:mu, :sigma],
         x -> [_R, _P], :real, _start_logistic, θ -> Distributions.Logistic(θ[1], θ[2]))
_family!(:loglogistic, "Loglogistic", ["Location", "Scale"], ["μ", "σ"], [:mu, :sigma],
         x -> [_R, _P], :positive, _start_loglogistic,
         θ -> Distributions.LogLogistic(exp(θ[1]), 1 / θ[2]))
_family!(:frechet, "Frechet", ["Location", "Scale"], ["μ", "σ"], [:mu, :sigma],
         x -> [_R, _P], :positive, _start_frechet,
         θ -> Distributions.Frechet(1 / θ[2], exp(θ[1])))
_family!(:johnson_su, "Johnson Su", ["Shape", "Shape", "Location", "Scale"],
         ["γ", "δ", "θ", "σ"], [:gamma, :delta, :theta, :sigma],
         x -> [_R, _P, _R, _P], :real, _start_johnson_su,
         θ -> Distributions.JohnsonSU(θ[3], θ[4], θ[1], θ[2]))
_family!(:johnson_sb, "Johnson Sb", ["Shape", "Shape", "Location", "Scale"],
         ["γ", "δ", "θ", "σ"], [:gamma, :delta, :theta, :sigma],
         x -> [_R, _P, (-Inf, minimum(x)), _P], :real, _start_johnson_sb,
         θ -> JohnsonSb(θ[1], θ[2], θ[3], θ[4]))
_family!(:johnson_sl, "Johnson Sl", ["Shape", "Shape", "Location"],
         ["γ", "δ", "θ"], [:gamma, :delta, :theta],
         x -> [_R, _P, (-Inf, minimum(x))], :real, _start_johnson_sl,
         θ -> θ[3] + Distributions.LogNormal(-θ[1] / θ[2], 1 / θ[2]))
_family!(:glog, "GLog", ["Location", "Dispersion", "Shape"], ["μ", "σ", "λ"],
         [:mu, :sigma, :lambda], x -> [_R, _P, _P], :real, _start_glog,
         θ -> GeneralizedLog(θ[1], θ[2], θ[3]))
_family!(:shash, "SHASH", ["Shape", "Shape", "Location", "Scale"],
         ["γ", "δ", "θ", "σ"], [:gamma, :delta, :theta, :sigma],
         x -> [_R, _P, _R, _P], :real, _start_shash, θ -> SHASH(θ[1], θ[2], θ[3], θ[4]))
_family!(:weibull_threshold, "Weibull with Threshold", ["Scale", "Shape", "Threshold"],
         ["α", "β", "θ"], [:alpha, :beta, :theta],
         x -> [_P, _P, (-Inf, minimum(x))], :real, _start_weibull_threshold,
         θ -> θ[3] + Distributions.Weibull(θ[2], θ[1]))
for m in (2, 3)
    let m = m
        types, params, names = _mixture_labels(m)
        _family!(Symbol("normal_mixture", m), "Normal $m Mixture", types, params, names,
                 x -> _mixture_bounds(m), :real,
                 x -> _mixture_pack(_mixture_init(x, m)..., m),
                 θ -> _mixture_dist(θ, m);
                 fitter = x -> _em_normal_mixture(x, m))
    end
end

"""
    distribution_families(; kind = :all) -> Vector{Symbol}

The families of the reference Fit Distribution menu this kernel can fit,
sorted; `kind` is `:all`, `:continuous` (Continuous Fit) or `:discrete`
(Discrete Fit). `smooth_curve` is nonparametric and listed separately.
"""
function distribution_families(; kind::Symbol = :all)
    kind in (:all, :continuous, :discrete) ||
        throw(ArgumentError("kind must be :all, :continuous or :discrete, got :$kind."))
    ks = Symbol[k for (k, sp) in _FAMILIES if kind === :all || (kind === :discrete) == sp.discrete]
    return sort!(ks)
end

# Result structs ---------------------------------------------------------------

"""
    DistributionFit

One fitted distribution. `estimates`, `stderr`, `ci_low` and `ci_high` follow
the report order of `parameters` / `types`; `n_params` counts the free
parameters (fixed ones are excluded from the information criteria);
`neg2loglik`, `aicc` and `bic` are the reference comparison columns. `dist`
is the fitted distribution object, ready for density, CDF and quantile
queries.
"""
Base.@kwdef struct DistributionFit
    family::Symbol
    label::String
    parameters::Vector{String}
    types::Vector{String}
    estimates::Vector{Float64}
    stderr::Vector{Float64}
    ci_low::Vector{Float64}
    ci_high::Vector{Float64}
    level::Float64
    fixed::Dict{Symbol,Float64}
    options::Dict{Symbol,Any}
    n::Int
    n_params::Int
    loglik::Float64
    neg2loglik::Float64
    aicc::Float64
    bic::Float64
    dist::Distributions.Distribution
    converged::Bool
    warnings::Vector{String}
end

# Engine ----------------------------------------------------------------------

function _check_support(spec::FamilySpec, x::AbstractVector{Float64})
    if spec.support === :positive
        all(>(0), x) || throw(ArgumentError(
            "$(spec.label) is defined on positive values; the sample has values at or below zero."))
    elseif spec.support === :unit_interval
        all(v -> 0 < v < 1, x) || throw(ArgumentError(
            "$(spec.label) is defined on (0, 1); the sample leaves that range."))
    elseif spec.support === :counts
        all(v -> isinteger(v) && v >= 0, x) || throw(ArgumentError(
            "$(spec.label) needs non-negative integer counts."))
    end
    return nothing
end

function _negloglik(spec::FamilySpec, x::AbstractVector{Float64}, θ::Vector{Float64})
    d = try
        spec.dist(θ)
    catch err
        err isa Union{ArgumentError,DomainError} || rethrow()
        return 1e300
    end
    s = 0.0
    for xi in x
        lp = Distributions.logpdf(d, xi)
        isfinite(lp) || return 1e300
        s += lp
    end
    return -s
end

function _to_u(v::Float64, b::Tuple{Float64,Float64})
    lo, hi = b
    if isfinite(lo) && isfinite(hi)
        return log((v - lo) / (hi - v))
    elseif isfinite(lo)
        return log(v - lo)
    elseif isfinite(hi)
        return log(hi - v)
    end
    return v
end

function _from_u(u::Float64, b::Tuple{Float64,Float64})
    lo, hi = b
    if isfinite(lo) && isfinite(hi)
        return lo + (hi - lo) / (1 + exp(-u))
    elseif isfinite(lo)
        return lo + exp(u)
    elseif isfinite(hi)
        return hi - exp(u)
    end
    return u
end

function _optimize_mle(spec::FamilySpec, x::AbstractVector{Float64}, θ0::Vector{Float64},
                       free_idx::Vector{Int}, bounds::Vector{Tuple{Float64,Float64}})
    θfull = u -> begin
        θ = copy(θ0)
        for (j, i) in enumerate(free_idx)
            θ[i] = _from_u(u[j], bounds[i])
        end
        θ
    end
    f = u -> _negloglik(spec, x, θfull(u))
    u0 = [_to_u(θ0[i], bounds[i]) for i in free_idx]
    all(isfinite, u0) || throw(ArgumentError(
        "$(spec.label): starting values fall outside the parameter bounds."))
    res = Optim.optimize(f, u0, Optim.NelderMead(),
                         Optim.Options(iterations = 6000, f_calls_limit = 60_000,
                                       x_abstol = 1e-12, f_abstol = 1e-14))
    return θfull(Optim.minimizer(res)), Optim.converged(res)
end

function _hessian_negloglik(spec::FamilySpec, x::AbstractVector{Float64}, θ::Vector{Float64},
                            free_idx::Vector{Int}, bounds::Vector{Tuple{Float64,Float64}})
    k = length(free_idx)
    H = zeros(k, k)
    h = zeros(k)
    for (a, i) in enumerate(free_idx)
        step = 1e-4 * max(1.0, abs(θ[i]))
        lo, hi = bounds[i]
        isfinite(hi) && (step = min(step, 0.25 * (hi - θ[i])))
        isfinite(lo) && (step = min(step, 0.25 * (θ[i] - lo)))
        h[a] = max(step, 1e-12)
    end
    for a in 1:k, b in 1:k
        ia, ib = free_idx[a], free_idx[b]
        θpp = copy(θ); θpp[ia] += h[a]; θpp[ib] += h[b]
        θpm = copy(θ); θpm[ia] += h[a]; θpm[ib] -= h[b]
        θmp = copy(θ); θmp[ia] -= h[a]; θmp[ib] += h[b]
        θmm = copy(θ); θmm[ia] -= h[a]; θmm[ib] -= h[b]
        H[a, b] = (_negloglik(spec, x, θpp) - _negloglik(spec, x, θpm) -
                   _negloglik(spec, x, θmp) + _negloglik(spec, x, θmm)) /
                  (4 * h[a] * h[b])
    end
    return LinearAlgebra.Symmetric(H)
end

function _uncertainty(spec::FamilySpec, x::AbstractVector{Float64}, θ::Vector{Float64},
                      free_idx::Vector{Int}, bounds::Vector{Tuple{Float64,Float64}},
                      level::Float64, warnings::Vector{String})
    n = length(x)
    nt = length(θ)
    se = zeros(nt)
    lo = copy(θ)
    hi = copy(θ)
    if spec.key === :normal && length(free_idx) == 2
        ci = confidence_intervals(x; level = level)      # t for μ, chi-square for σ
        se[1] = ci.std / sqrt(n)
        se[2] = ci.std / sqrt(2n)
        lo[1], hi[1] = ci.mean_low, ci.mean_high
        lo[2], hi[2] = ci.std_low, ci.std_high
        return se, lo, hi
    end
    isempty(free_idx) && return se, lo, hi
    H = _hessian_negloglik(spec, x, θ, free_idx, bounds)
    V = try
        LinearAlgebra.inv(H)
    catch
        nothing
    end
    if V === nothing || any(!isfinite, V)
        push!(warnings, "The observed information is not positive definite; " *
                        "standard errors are not available.")
        for i in free_idx
            se[i] = NaN
            lo[i] = hi[i] = NaN
        end
        return se, lo, hi
    end
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    for (a, i) in enumerate(free_idx)
        v = V[a, a]
        if v > 0
            se[i] = sqrt(v)
            lo[i] = θ[i] - z * se[i]
            hi[i] = θ[i] + z * se[i]
        else
            se[i] = NaN
            lo[i] = hi[i] = NaN
        end
    end
    return se, lo, hi
end

# Public API ------------------------------------------------------------------

"""
    fit_distribution(values; family = :normal, level = 0.95, fixed = Dict(), start = nothing) -> DistributionFit
    fit_distribution(dt, name; kw...) -> DistributionFit

Maximum-likelihood fit of one family of the reference Fit Distribution menu
(see `distribution_families`). `fixed` pins parameters by canonical name
(`:mu`, `:sigma`, `:alpha`, `:beta`, `:gamma`, `:delta`, `:theta`, `:lambda`,
`:mu1`, …); a fixed parameter gets no standard error and no interval. Throws
`ArgumentError` when the sample leaves the family's support or the family is
unknown.
"""
function fit_distribution(values::AbstractVector; family::Symbol = :normal,
                          level::Real = 0.95,
                          fixed::AbstractDict = Dict{Symbol,Float64}(),
                          start = nothing, trials = nothing)
    level = _check_level(level)
    spec = _resolve_spec(family, trials)
    x = _finite(values)
    n = length(x)
    n == 0 && throw(ArgumentError("No finite values to fit; the sample is empty."))
    _check_support(spec, x)
    if family in _TRIAL_FAMILIES && maximum(x) > trials
        throw(ArgumentError("Must set N >= max(x) for the $(spec.label) distribution."))
    end
    for key in keys(fixed)
        key in spec.names || throw(ArgumentError(
            "$(spec.label) has no parameter ':$key' to fix."))
    end
    bounds = Vector{Tuple{Float64,Float64}}(spec.bounds(x))
    free_idx = [i for i in eachindex(spec.params) if !haskey(fixed, spec.names[i])]
    k = length(free_idx)
    warnings = String[]
    θ = zeros(length(spec.params))
    for (i, nm) in enumerate(spec.names)
        haskey(fixed, nm) && (θ[i] = Float64(fixed[nm]))
    end
    converged = true
    if k == length(spec.params) && spec.fitter !== nothing && start === nothing
        θ = collect(Float64, spec.fitter(x))
    elseif k > 0
        θ0 = start === nothing ? collect(Float64, spec.start(x)) : collect(Float64, start)
        length(θ0) == length(spec.params) || throw(ArgumentError(
            "start must supply $(length(spec.params)) values, got $(length(θ0))."))
        for (i, nm) in enumerate(spec.names)
            haskey(fixed, nm) && (θ0[i] = Float64(fixed[nm]))
        end
        θ, converged = _optimize_mle(spec, x, θ0, free_idx, bounds)
        converged || push!(warnings, "The optimizer did not report convergence.")
    end
    se, lo, hi = _uncertainty(spec, x, θ, free_idx, bounds, Float64(level), warnings)
    ℓ = -_negloglik(spec, x, θ)
    neg2 = -2ℓ
    aicc = n > k + 1 ? neg2 + 2k + 2k * (k + 1) / (n - k - 1) : NaN
    bic = neg2 + k * log(n)
    return DistributionFit(family = family, label = spec.label,
                           parameters = copy(spec.params), types = copy(spec.types),
                           estimates = θ, stderr = se, ci_low = lo, ci_high = hi,
                           level = Float64(level),
                           fixed = Dict{Symbol,Float64}(fixed),
                           options = trials === nothing ? Dict{Symbol,Any}() :
                                     Dict{Symbol,Any}(:trials => Int(trials)),
                           n = n, n_params = k,
                           loglik = ℓ, neg2loglik = neg2, aicc = aicc, bic = bic,
                           dist = spec.dist(θ), converged = converged,
                           warnings = warnings)
end

fit_distribution(dt::DataTable, name::Union{Symbol,AbstractString}; kw...) =
    fit_distribution(column(dt, Symbol(name)).data; kw...)

"""
    ComparisonRow / FitComparison

The reference "Compare Distributions" table: one row per fit with the number
of parameters, -2LogLikelihood, AICc, the AICc difference from the best and
the AICc weight, and BIC. Rows are ordered best first.
"""
Base.@kwdef struct ComparisonRow
    family::Symbol
    label::String
    k::Int
    n::Int
    neg2loglik::Float64
    aicc::Float64
    delta_aicc::Float64
    aicc_weight::Float64
    bic::Float64
end

struct FitComparison
    rows::Vector{ComparisonRow}
end

"""
    compare_distributions(fits) -> FitComparison

AICc ranking of a vector of `DistributionFit`s, best first, with AICc weights
summing to one (the reference's "Fit All" comparison).
"""
function compare_distributions(fits::AbstractVector{<:DistributionFit})
    isempty(fits) && throw(ArgumentError("Nothing to compare."))
    sorted = sort(fits; by = f -> f.aicc)
    best = sorted[1].aicc
    denom = 0.0
    for f in sorted
        isfinite(f.aicc) && (denom += exp(-(f.aicc - best) / 2))
    end
    rows = ComparisonRow[]
    for f in sorted
        Δ = f.aicc - best
        w = (isfinite(f.aicc) && denom > 0) ? exp(-Δ / 2) / denom : NaN
        push!(rows, ComparisonRow(family = f.family, label = f.label, k = f.n_params,
                                  n = f.n, neg2loglik = f.neg2loglik, aicc = f.aicc,
                                  delta_aicc = Δ, aicc_weight = w, bic = f.bic))
    end
    return FitComparison(rows)
end

"""
    fit_distributions(values; kind = :continuous, families = nothing, level = 0.95, fixed = Dict(), trials = nothing)

Fit every requested family that the sample supports and rank them by AICc
(the reference "Fit All Distributions"). `kind` selects the Continuous Fit
or Discrete Fit menu unless `families` is given explicitly. Families whose
support the sample leaves are skipped; the reference requires at least 4
observations.
"""
function fit_distributions(values::AbstractVector; kind::Symbol = :continuous,
                           families = nothing, level::Real = 0.95,
                           fixed::AbstractDict = Dict{Symbol,Float64}(),
                           trials = nothing)
    fams = families === nothing ? distribution_families(kind = kind) : collect(families)
    x = _finite(values)
    length(x) >= 4 || throw(ArgumentError(
        "Fit All requires at least 4 observations, got $(length(x))."))
    fits = DistributionFit[]
    for fam in fams
        try
            push!(fits, fit_distribution(x; family = fam, level = level, fixed = fixed,
                                         trials = trials))
        catch err
            err isa ArgumentError || rethrow()
        end
    end
    isempty(fits) && throw(ArgumentError("No distribution family applies to this sample."))
    return sort!(fits; by = f -> f.aicc)
end

"""
    fitted_quantiles(fit, probs = DEFAULT_QUANTILE_PROBS) -> Vector{Float64}

Quantiles of the fitted distribution at the given probabilities.
"""
fitted_quantiles(fit::DistributionFit, probs = DEFAULT_QUANTILE_PROBS) =
    Float64[Distributions.quantile(fit.dist, p) for p in probs]

"""
    smooth_curve(values; bandwidth = nothing) -> KernelDensityEstimate

The reference "Smooth Curve": a Gaussian kernel density over the finite
values. `bandwidth` is the kernel standard deviation; by default Silverman's
rule `0.9·min(s, IQR/1.34)·n^(-1/5)` (Inferred — the reference's default is
not documented in the installed tree).
"""
function smooth_curve(values::AbstractVector; bandwidth = nothing)
    x = _finite(values)
    isempty(x) && throw(ArgumentError("No finite values for a smooth curve."))
    if bandwidth === nothing
        xs = sort(x)
        s = _sd(x)
        iqr = quantile_ref(xs, 0.75) - quantile_ref(xs, 0.25)
        spread = iqr > 0 ? min(s, iqr / 1.34) : s
        bandwidth = 0.9 * spread * length(x)^(-1 / 5)
        bandwidth > 0 || (bandwidth = max(1e-3 * abs(mean(x)), 1e-3))
    end
    bandwidth > 0 || throw(ArgumentError("bandwidth must be positive, got $bandwidth."))
    return KernelDensityEstimate(x, Float64(bandwidth))
end

smooth_curve(dt::DataTable, name::Union{Symbol,AbstractString}; kw...) =
    smooth_curve(column(dt, Symbol(name)).data; kw...)
