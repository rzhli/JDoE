# ---------------------------------------------------------------------------
# Discrete fits (reference "Discrete Fit" menu)
#
# Observed in the string table: Fit Poisson, Fit Binomial, Fit Negative
# Binomial, Fit Beta Binomial, Fit ZI Poisson, Fit ZI Negative Binomial;
# "GammaPoisson" / "Overdispersion"; "Invalid sample size. The sample size
# must be a positive integer."; "Must set N >= max(x) for the Beta Binomial
# distribution"; "The Poisson distribution is not defined at lambda = 0";
# "The Binomial distribution is not defined at p = 0 or p = 1"; goodness of
# fit "Pearson ChiSquared X2 Prob>X2". Parameterizations (Inferred from the
# reference documentation): Gamma Poisson = negative binomial with mean λ and
# overdispersion σ > 1 (variance λσ); Beta Binomial with probability p and
# overdispersion δ in (0, 1); zero-inflated forms add the zero probability π.
# ---------------------------------------------------------------------------

"""
    ZeroInflated(d, π)

Zero-inflated version of a discrete distribution: zero with probability `π`,
otherwise a draw from `d`.
"""
struct ZeroInflated{D<:Distributions.DiscreteUnivariateDistribution,T<:Real} <:
       Distributions.DiscreteUnivariateDistribution
    d::D
    π::T
end

Distributions.params(z::ZeroInflated) = (Distributions.params(z.d)..., z.π)
Distributions.minimum(::ZeroInflated) = 0
Distributions.maximum(z::ZeroInflated) = Distributions.maximum(z.d)
Distributions.insupport(z::ZeroInflated, k::Real) =
    isinteger(k) && k >= 0 && Distributions.insupport(z.d, k)

function Distributions.logpdf(z::ZeroInflated, k::Real)
    Distributions.insupport(z, k) || return -Inf
    k == 0 && return log(z.π + (1 - z.π) * Distributions.pdf(z.d, 0))
    return log1p(-z.π) + Distributions.logpdf(z.d, k)
end

Distributions.pdf(z::ZeroInflated, k::Real) = exp(Distributions.logpdf(z, k))

Distributions.cdf(z::ZeroInflated, k::Real) =
    k < 0 ? 0.0 : z.π + (1 - z.π) * Distributions.cdf(z.d, floor(k))

function Distributions.quantile(z::ZeroInflated, p::Real)
    p <= Distributions.cdf(z, 0) && return 0
    return Distributions.quantile(z.d, (p - z.π) / (1 - z.π))
end

Distributions.rand(rng::Random.AbstractRNG, z::ZeroInflated) =
    rand(rng) < z.π ? 0 : Distributions.rand(rng, z.d)

# Reference parameterizations -> Distributions.jl -------------------------------

_gamma_poisson(λ::Real, σ::Real) = Distributions.NegativeBinomial(λ / (σ - 1), 1 / σ)
_beta_binomial(n::Int, p::Real, δ::Real) =
    Distributions.BetaBinomial(n, p * (1 - δ) / δ, (1 - p) * (1 - δ) / δ)

function _closed_poisson(x)
    m = mean(x)
    m > 0 || throw(ArgumentError("The Poisson distribution is not defined at lambda = 0."))
    return (m,)
end
_start_poisson(x) = (max(mean(x), 1e-8),)

function _start_gamma_poisson(x)
    m = max(mean(x), 1e-8)
    v = length(x) > 1 ? Statistics.var(x) : m
    return (m, max(v / m, 1.01))
end

function _start_zi_poisson(x)
    m = mean(x)
    zeros_frac = count(==(0), x) / length(x)
    π0 = clamp(zeros_frac - exp(-max(m, 1e-8)), 0.05, 0.9)
    return (max(m / (1 - π0), 1e-8), π0)
end

function _start_zi_gamma_poisson(x)
    λ0, π0 = _start_zi_poisson(x)
    v = length(x) > 1 ? Statistics.var(x) : λ0
    return (λ0, max(v / max(mean(x), 1e-8), 1.01), π0)
end

_family!(:poisson, "Poisson", ["Mean"], ["λ"], [:lambda], x -> [_P], :counts,
         _start_poisson, θ -> Distributions.Poisson(θ[1]);
         fitter = _closed_poisson, gof = :pearson_chisq, discrete = true)
_family!(:gamma_poisson, "Gamma Poisson", ["Mean", "Overdispersion"], ["λ", "σ"],
         [:lambda, :sigma], x -> [_P, (1.0, Inf)], :counts, _start_gamma_poisson,
         θ -> _gamma_poisson(θ[1], θ[2]); gof = :pearson_chisq, discrete = true)
_family!(:zi_poisson, "ZI Poisson", ["Mean", "Zero Inflation"], ["λ", "π"], [:lambda, :pi],
         x -> [_P, _U], :counts, _start_zi_poisson,
         θ -> ZeroInflated(Distributions.Poisson(θ[1]), θ[2]);
         gof = :pearson_chisq, discrete = true)
_family!(:zi_gamma_poisson, "ZI Negative Binomial", ["Mean", "Overdispersion", "Zero Inflation"],
         ["λ", "σ", "π"], [:lambda, :sigma, :pi], x -> [_P, (1.0, Inf), _U], :counts,
         _start_zi_gamma_poisson, θ -> ZeroInflated(_gamma_poisson(θ[1], θ[2]), θ[3]);
         gof = :pearson_chisq, discrete = true)

# Families that need the number of trials are built per call -------------------

function _binomial_spec(n::Int)
    fitter = x -> begin
        p = mean(x) / n
        (0 < p < 1) || throw(ArgumentError(
            "The Binomial distribution is not defined at p = 0 or p = 1."))
        (p,)
    end
    return FamilySpec(:binomial, "Binomial", ["Probability"], ["p"], [:p], x -> [_U], :counts,
                      x -> (clamp(mean(x) / n, 1e-6, 1 - 1e-6),),
                      θ -> Distributions.Binomial(n, θ[1]), fitter, :pearson_chisq, true, true)
end

function _beta_binomial_spec(n::Int)
    start = x -> begin
        p0 = clamp(mean(x) / n, 1e-3, 1 - 1e-3)
        v = length(x) > 1 ? Statistics.var(x) : n * p0 * (1 - p0)
        δ0 = n > 1 ? clamp((v / (n * p0 * (1 - p0)) - 1) / (n - 1), 0.01, 0.99) : 0.5
        (p0, δ0)
    end
    return FamilySpec(:beta_binomial, "Beta Binomial", ["Probability", "Overdispersion"],
                      ["p", "δ"], [:p, :delta], x -> [_U, _U], :counts, start,
                      θ -> _beta_binomial(n, θ[1], θ[2]), nothing, :pearson_chisq, true, true)
end

_FAMILIES[:binomial] = _binomial_spec(1)
_FAMILIES[:beta_binomial] = _beta_binomial_spec(1)

const _TRIAL_FAMILIES = (:binomial, :beta_binomial)

"""
    _resolve_spec(family, trials) -> FamilySpec

The family spec for a fit; Binomial and Beta Binomial need `trials`
(the reference's sample size N) and get a spec built for that N.
"""
function _resolve_spec(family::Symbol, trials)
    spec = get(_FAMILIES, family, nothing)
    spec === nothing && throw(ArgumentError(
        "Unknown distribution family ':$family'. Known: $(join(distribution_families(), ", "))."))
    family in _TRIAL_FAMILIES || return spec
    trials === nothing && throw(ArgumentError(
        "$(spec.label) needs the number of trials; pass trials = N (a positive integer)."))
    (trials isa Integer && trials > 0) || throw(ArgumentError(
        "Invalid sample size. The sample size must be a positive integer."))
    return family === :binomial ? _binomial_spec(Int(trials)) : _beta_binomial_spec(Int(trials))
end
