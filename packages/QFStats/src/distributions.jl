# ---------------------------------------------------------------------------
# Distributions the reference menu offers that Distributions.jl lacks
#
# Each type implements the univariate interface used by the fitting engine and
# the goodness-of-fit code: logpdf, cdf, quantile, rand, minimum, maximum,
# params. Parameterizations follow the reference report labels (Inferred from
# its documented statistical details; the installed tree carries only names).
# ---------------------------------------------------------------------------

const EULER_GAMMA = 0.5772156649015328606

_Φ(z::Real) = Distributions.cdf(Distributions.Normal(), z)
_Φinv(p::Real) = Distributions.quantile(Distributions.Normal(), p)
_logφ(z::Real) = -0.5 * z^2 - 0.5 * log(2π)

# Smallest extreme value -------------------------------------------------------

"""
    SmallestExtremeValue(μ, σ)

The smallest extreme value distribution — the reference "Extreme Value" fit.
`cdf(x) = 1 - exp(-exp((x - μ)/σ))`; the logarithm of a Weibull(shape β,
scale α) variable is `SmallestExtremeValue(log α, 1/β)`.
"""
struct SmallestExtremeValue{T<:Real} <: Distributions.ContinuousUnivariateDistribution
    μ::T
    σ::T
end

SmallestExtremeValue(μ::Real, σ::Real) = SmallestExtremeValue(promote(μ, σ)...)

Distributions.params(d::SmallestExtremeValue) = (d.μ, d.σ)
Distributions.minimum(::SmallestExtremeValue) = -Inf
Distributions.maximum(::SmallestExtremeValue) = Inf
Distributions.mean(d::SmallestExtremeValue) = d.μ - EULER_GAMMA * d.σ
Distributions.var(d::SmallestExtremeValue) = (π * d.σ)^2 / 6

function Distributions.logpdf(d::SmallestExtremeValue, x::Real)
    z = (x - d.μ) / d.σ
    return -log(d.σ) + z - exp(z)
end

Distributions.cdf(d::SmallestExtremeValue, x::Real) = -expm1(-exp((x - d.μ) / d.σ))
Distributions.quantile(d::SmallestExtremeValue, p::Real) = d.μ + d.σ * log(-log1p(-p))
Distributions.rand(rng::Random.AbstractRNG, d::SmallestExtremeValue) =
    d.μ + d.σ * log(-log1p(-rand(rng)))

# Johnson Sb -------------------------------------------------------------------

"""
    JohnsonSb(γ, δ, θ, σ)

Johnson's bounded system on `(θ, θ + σ)`: `Z = γ + δ·log(u / (1 - u))` with
`u = (x - θ)/σ` is standard normal.
"""
struct JohnsonSb{T<:Real} <: Distributions.ContinuousUnivariateDistribution
    γ::T
    δ::T
    θ::T
    σ::T
end

JohnsonSb(γ::Real, δ::Real, θ::Real, σ::Real) = JohnsonSb(promote(γ, δ, θ, σ)...)

Distributions.params(d::JohnsonSb) = (d.γ, d.δ, d.θ, d.σ)
Distributions.minimum(d::JohnsonSb) = d.θ
Distributions.maximum(d::JohnsonSb) = d.θ + d.σ

function Distributions.logpdf(d::JohnsonSb, x::Real)
    u = (x - d.θ) / d.σ
    (0 < u < 1) || return -Inf
    z = d.γ + d.δ * log(u / (1 - u))
    return _logφ(z) + log(d.δ) - log(d.σ) - log(u) - log1p(-u)
end

function Distributions.cdf(d::JohnsonSb, x::Real)
    u = (x - d.θ) / d.σ
    u <= 0 && return 0.0
    u >= 1 && return 1.0
    return _Φ(d.γ + d.δ * log(u / (1 - u)))
end

function Distributions.quantile(d::JohnsonSb, p::Real)
    z = _Φinv(p)
    u = 1 / (1 + exp(-(z - d.γ) / d.δ))
    return d.θ + d.σ * u
end

Distributions.rand(rng::Random.AbstractRNG, d::JohnsonSb) = Distributions.quantile(d, rand(rng))

# Generalized log --------------------------------------------------------------

"""
    GeneralizedLog(μ, σ, λ)

The reference "GLog" distribution: `g(x) = log((x + sqrt(x² + λ²)) / 2)` is
Normal(μ, σ). `λ = 0` is the lognormal; `λ > 0` allows negative values.
"""
struct GeneralizedLog{T<:Real} <: Distributions.ContinuousUnivariateDistribution
    μ::T
    σ::T
    λ::T
end

GeneralizedLog(μ::Real, σ::Real, λ::Real) = GeneralizedLog(promote(μ, σ, λ)...)

_glog(x::Real, λ::Real) = log((x + sqrt(x^2 + λ^2)) / 2)

Distributions.params(d::GeneralizedLog) = (d.μ, d.σ, d.λ)
Distributions.minimum(d::GeneralizedLog) = d.λ > 0 ? -Inf : 0.0
Distributions.maximum(::GeneralizedLog) = Inf

function Distributions.logpdf(d::GeneralizedLog, x::Real)
    d.λ == 0 && x <= 0 && return -Inf
    z = (_glog(x, d.λ) - d.μ) / d.σ
    return _logφ(z) - log(d.σ) - 0.5 * log(x^2 + d.λ^2)
end

function Distributions.cdf(d::GeneralizedLog, x::Real)
    d.λ == 0 && x <= 0 && return 0.0
    return _Φ((_glog(x, d.λ) - d.μ) / d.σ)
end

function Distributions.quantile(d::GeneralizedLog, p::Real)
    y = d.μ + d.σ * _Φinv(p)
    e = exp(y)
    return e - d.λ^2 / (4 * e)
end

Distributions.rand(rng::Random.AbstractRNG, d::GeneralizedLog) =
    Distributions.quantile(d, rand(rng))

# Sinh-arcsinh -----------------------------------------------------------------

"""
    SHASH(γ, δ, θ, σ)

The reference sinh-arcsinh distribution: `Z = sinh(δ·asinh((x - θ)/σ) - γ)`
is standard normal. `SHASH(0, 1, θ, σ)` is `Normal(θ, σ)`.
"""
struct SHASH{T<:Real} <: Distributions.ContinuousUnivariateDistribution
    γ::T
    δ::T
    θ::T
    σ::T
end

SHASH(γ::Real, δ::Real, θ::Real, σ::Real) = SHASH(promote(γ, δ, θ, σ)...)

Distributions.params(d::SHASH) = (d.γ, d.δ, d.θ, d.σ)
Distributions.minimum(::SHASH) = -Inf
Distributions.maximum(::SHASH) = Inf

function Distributions.logpdf(d::SHASH, x::Real)
    u = (x - d.θ) / d.σ
    a = d.δ * asinh(u) - d.γ
    z = sinh(a)
    return _logφ(z) + log(d.δ) + log(cosh(a)) - log(d.σ) - 0.5 * log1p(u^2)
end

Distributions.cdf(d::SHASH, x::Real) = _Φ(sinh(d.δ * asinh((x - d.θ) / d.σ) - d.γ))

function Distributions.quantile(d::SHASH, p::Real)
    z = _Φinv(p)
    return d.θ + d.σ * sinh((asinh(z) + d.γ) / d.δ)
end

Distributions.rand(rng::Random.AbstractRNG, d::SHASH) = Distributions.quantile(d, rand(rng))

# Kernel density (Smooth Curve) --------------------------------------------------

"""
    KernelDensityEstimate(points, h)

Gaussian kernel density with bandwidth `h` — the reference "Smooth Curve"
(its "Kernel Std" slider is `h`). A full distribution: `pdf`, `cdf`,
`quantile` (by bisection) and `rand` are available.
"""
struct KernelDensityEstimate{T<:Real} <: Distributions.ContinuousUnivariateDistribution
    points::Vector{T}
    h::T
end

Distributions.params(d::KernelDensityEstimate) = (d.h,)
Distributions.minimum(::KernelDensityEstimate) = -Inf
Distributions.maximum(::KernelDensityEstimate) = Inf

function Distributions.pdf(d::KernelDensityEstimate, x::Real)
    s = 0.0
    for p in d.points
        z = (x - p) / d.h
        s += exp(-0.5 * z^2)
    end
    return s / (length(d.points) * d.h * sqrt(2π))
end

Distributions.logpdf(d::KernelDensityEstimate, x::Real) = log(Distributions.pdf(d, x))

function Distributions.cdf(d::KernelDensityEstimate, x::Real)
    s = 0.0
    for p in d.points
        s += _Φ((x - p) / d.h)
    end
    return s / length(d.points)
end

function Distributions.quantile(d::KernelDensityEstimate, p::Real)
    0 <= p <= 1 || throw(ArgumentError("Quantile probability must lie in [0, 1], got $p."))
    p == 0 && return -Inf
    p == 1 && return Inf
    lo = minimum(d.points) - 10 * d.h
    hi = maximum(d.points) + 10 * d.h
    for _ in 1:200
        mid = (lo + hi) / 2
        Distributions.cdf(d, mid) < p ? (lo = mid) : (hi = mid)
        hi - lo < 1e-12 * max(1.0, abs(mid)) && break
    end
    return (lo + hi) / 2
end

function Distributions.rand(rng::Random.AbstractRNG, d::KernelDensityEstimate)
    return d.points[rand(rng, 1:length(d.points))] + d.h * randn(rng)
end
