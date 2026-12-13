# ---------------------------------------------------------------------------
# Distributions for multiple comparisons
#
# Tukey's q* comes from Distributions.StudentizedRange (an independent
# quadrature version is kept for cross-checks). The many-to-one multivariate t
# (Dunnett's |d| / d, Hsu's d) has no joint cdf in Distributions for more than
# two comparisons, so it is integrated here: s = sqrt(χ²ᵥ/ν) by an outer
# Gauss-Legendre rule against its density, the inner normal integral by
# Gauss-Legendre on [-8, 8]. Dunnett's correlation structure for comparisons with a control
# of size n₀ is exactly ρᵢⱼ = λᵢλⱼ with λᵢ = sqrt(nᵢ/(nᵢ+n₀)), so unbalanced
# designs are exact, not approximated.
# ---------------------------------------------------------------------------

const _GL_CACHE = Dict{Int,Tuple{Vector{Float64},Vector{Float64}}}()

# Gauss-Legendre nodes and weights on [-1, 1] (Golub-Welsch).
function _gauss_legendre(n::Int)
    get!(_GL_CACHE, n) do
        b = Float64[i / sqrt(4i^2 - 1) for i in 1:(n - 1)]
        E = LinearAlgebra.eigen(LinearAlgebra.SymTridiagonal(zeros(n), b))
        (E.values, 2 .* vec(E.vectors[1, :]) .^ 2)
    end
end

function _gl_on(a::Float64, b::Float64, n::Int)
    x, w = _gauss_legendre(n)
    mid = (a + b) / 2
    half = (b - a) / 2
    return mid .+ half .* x, half .* w
end

_φ(z::Real) = exp(-0.5 * z^2) / sqrt(2π)

# Quadrature for s = sqrt(χ²ᵥ/ν): nodes and weights × density.
function _s_rule(ν::Real)
    d = Distributions.Chisq(ν)
    lo = sqrt(Distributions.quantile(d, 1e-10) / ν)
    hi = sqrt(Distributions.quantile(d, 1 - 1e-10) / ν)
    s, w = _gl_on(lo, hi, 160)
    dens = Float64[exp(Distributions.logpdf(d, ν * si^2) + log(2ν * si)) for si in s]
    return s, w .* dens
end

# P(range of k standard normals ≤ Q)
function _range_inner(Q::Float64, k::Int)
    Q <= 0 && return 0.0
    z, w = _gl_on(-8.0, Q + 8.0, 300)
    tot = 0.0
    for i in eachindex(z)
        tot += w[i] * _φ(z[i]) * (_Φ(z[i]) - _Φ(z[i] - Q))^(k - 1)
    end
    return min(1.0, k * tot)
end

"""
    studentized_range_cdf(q, k, ν) -> Float64
    studentized_range_quantile(p, k, ν) -> Float64

Distribution of the studentized range of `k` means with `ν` error degrees of
freedom (Tukey's q*); `ν = Inf` gives the range of standard normals.
"""
function studentized_range_cdf(q::Real, k::Integer, ν::Real)
    k >= 2 || throw(ArgumentError("The studentized range needs at least 2 means."))
    q <= 0 && return 0.0
    return Distributions.cdf(Distributions.StudentizedRange(ν, k), q)
end

# Independent quadrature implementation, kept as a cross-check of
# Distributions.StudentizedRange in the test suite.
function _studentized_range_cdf_quadrature(q::Real, k::Integer, ν::Real)
    q <= 0 && return 0.0
    isinf(ν) && return _range_inner(Float64(q), Int(k))
    s, w = _s_rule(ν)
    return min(1.0, sum(w[i] * _range_inner(q * s[i], Int(k)) for i in eachindex(s)))
end

function _bisect_quantile(cdf::Function, p::Float64; lo = 0.0, hi = 60.0)
    0 < p < 1 || throw(ArgumentError("The probability must lie strictly in (0, 1), got $p."))
    for _ in 1:200
        mid = (lo + hi) / 2
        cdf(mid) < p ? (lo = mid) : (hi = mid)
        hi - lo < 1e-9 && break
    end
    return (lo + hi) / 2
end

function studentized_range_quantile(p::Real, k::Integer, ν::Real)
    k >= 2 || throw(ArgumentError("The studentized range needs at least 2 means."))
    0 < p < 1 || throw(ArgumentError("The probability must lie strictly in (0, 1), got $p."))
    return Distributions.quantile(Distributions.StudentizedRange(ν, k), p)
end

_studentized_range_quantile_quadrature(p::Real, k::Integer, ν::Real) =
    _bisect_quantile(q -> _studentized_range_cdf_quadrature(q, k, ν), Float64(p))

# P(all Tᵢ ≤ c) (one-sided) or P(all |Tᵢ| ≤ c) (two-sided) for the
# many-to-one t with correlations λᵢλⱼ.
function _dunnett_inner(cs::Float64, λ::Vector{Float64}, two_sided::Bool)
    z, w = _gl_on(-8.0, 8.0, 200)
    tot = 0.0
    for i in eachindex(z)
        pr = 1.0
        for l in λ
            r = sqrt(1 - l^2)
            if two_sided
                pr *= _Φ((cs - l * z[i]) / r) - _Φ((-cs - l * z[i]) / r)
            else
                pr *= _Φ((cs - l * z[i]) / r)
            end
        end
        tot += w[i] * _φ(z[i]) * pr
    end
    return min(1.0, tot)
end

"""
    dunnett_cdf(c, λ, ν; two_sided = true) -> Float64
    dunnett_quantile(p, λ, ν; two_sided = true) -> Float64

Many-to-one multivariate t with `ν` df and correlations `λᵢλⱼ`
(`λᵢ = sqrt(nᵢ/(nᵢ+n₀))` for treatment sizes `nᵢ` and control size `n₀`):
Dunnett's two-sided |d| and one-sided d, and Hsu's d. With one comparison it
reduces to Student's t.
"""
function dunnett_cdf(c::Real, λ::AbstractVector{<:Real}, ν::Real; two_sided::Bool = true)
    isempty(λ) && throw(ArgumentError("At least one comparison is needed."))
    all(l -> 0 < l < 1, λ) || throw(ArgumentError("Each λ must lie strictly in (0, 1)."))
    lam = Float64.(λ)
    if two_sided
        c <= 0 && return 0.0
    end
    isinf(ν) && return _dunnett_inner(Float64(c), lam, two_sided)
    s, w = _s_rule(ν)
    return min(1.0, sum(w[i] * _dunnett_inner(c * s[i], lam, two_sided) for i in eachindex(s)))
end

dunnett_quantile(p::Real, λ::AbstractVector{<:Real}, ν::Real; two_sided::Bool = true) =
    _bisect_quantile(c -> dunnett_cdf(c, λ, ν; two_sided = two_sided), Float64(p);
                     lo = two_sided ? 0.0 : -20.0)

"""
    dunnett_lambdas(n, control) -> Vector{Float64}

`λᵢ = sqrt(nᵢ/(nᵢ+n₀))` for every treatment group against the control.
"""
dunnett_lambdas(n::AbstractVector{<:Integer}, control::Integer) =
    Float64[sqrt(n[i] / (n[i] + n[control])) for i in eachindex(n) if i != control]
