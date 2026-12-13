# ---------------------------------------------------------------------------
# Normal mixtures (reference "Normal 2 Mixture" / "Normal 3 Mixture")
#
# Fitted by EM with closed-form M-steps; components are reported in order of
# increasing mean. The parameter vector the engine sees is
# (μ1, σ1, π1, μ2, σ2, [π2, μ3, σ3]) — the last proportion is implied, so a
# mixture of m components has 3m - 1 free parameters.
# ---------------------------------------------------------------------------

function _mixture_labels(m::Int)
    types = String[]
    params = String[]
    names = Symbol[]
    for j in 1:m
        push!(types, "Location"); push!(params, "μ$j"); push!(names, Symbol("mu$j"))
        push!(types, "Dispersion"); push!(params, "σ$j"); push!(names, Symbol("sigma$j"))
        if j < m
            push!(types, "Proportion"); push!(params, "π$j"); push!(names, Symbol("pi$j"))
        end
    end
    return types, params, names
end

function _mixture_bounds(m::Int)
    b = Tuple{Float64,Float64}[]
    for j in 1:m
        push!(b, (-Inf, Inf)); push!(b, (0.0, Inf))
        j < m && push!(b, (0.0, 1.0))
    end
    return b
end

# θ -> (μ, σ, π) with the implied last proportion.
function _mixture_unpack(θ::AbstractVector, m::Int)
    μ = zeros(m); σ = zeros(m); π = zeros(m)
    i = 1
    for j in 1:m
        μ[j] = θ[i]; σ[j] = θ[i + 1]; i += 2
        if j < m
            π[j] = θ[i]; i += 1
        end
    end
    π[m] = 1 - sum(π[1:m-1])
    return μ, σ, π
end

function _mixture_pack(μ, σ, π, m::Int)
    θ = Float64[]
    for j in 1:m
        push!(θ, μ[j]); push!(θ, σ[j])
        j < m && push!(θ, π[j])
    end
    return θ
end

function _mixture_dist(θ::AbstractVector, m::Int)
    μ, σ, π = _mixture_unpack(θ, m)
    (all(>(0), σ) && all(>(0), π) && sum(π) <= 1 + 1e-12) ||
        throw(ArgumentError("Infeasible mixture parameters."))
    return Distributions.MixtureModel([Distributions.Normal(μ[j], σ[j]) for j in 1:m],
                                      Distributions.Categorical(π ./ sum(π)))
end

function _mixture_init(x::Vector{Float64}, m::Int)
    xs = sort(x)
    s = length(x) > 1 ? std(x) : 1.0
    s = s > 0 ? s : 1.0
    μ = [quantile_ref(xs, (j - 0.5) / m) for j in 1:m]
    σ = fill(max(s / m, 1e-3 * s), m)
    π = fill(1 / m, m)
    return μ, σ, π
end

"""
    _em_normal_mixture(x, m; maxiter = 2000, tol = 1e-10) -> θ

EM for a mixture of `m` normals, started from quantile-spaced means.
"""
function _em_normal_mixture(x::Vector{Float64}, m::Int; maxiter::Int = 2000, tol::Real = 1e-10)
    n = length(x)
    μ, σ, π = _mixture_init(x, m)
    s = length(x) > 1 ? std(x) : 1.0
    floor_σ = max(1e-4 * (s > 0 ? s : 1.0), 1e-12)
    R = zeros(n, m)
    ℓold = -Inf
    for _ in 1:maxiter
        ℓ = 0.0
        for i in 1:n
            mx = -Inf
            for j in 1:m
                R[i, j] = log(π[j]) + Distributions.logpdf(Distributions.Normal(μ[j], σ[j]), x[i])
                mx = max(mx, R[i, j])
            end
            tot = 0.0
            for j in 1:m
                R[i, j] = exp(R[i, j] - mx)
                tot += R[i, j]
            end
            for j in 1:m
                R[i, j] /= tot
            end
            ℓ += mx + log(tot)
        end
        for j in 1:m
            Nj = 0.0; sx = 0.0
            for i in 1:n
                Nj += R[i, j]; sx += R[i, j] * x[i]
            end
            Nj = max(Nj, 1e-12)
            π[j] = Nj / n
            μ[j] = sx / Nj
            ss = 0.0
            for i in 1:n
                ss += R[i, j] * (x[i] - μ[j])^2
            end
            σ[j] = max(sqrt(ss / Nj), floor_σ)
        end
        tot = sum(π); π ./= tot
        abs(ℓ - ℓold) < tol * max(1.0, abs(ℓ)) && break
        ℓold = ℓ
    end
    order = sortperm(μ)
    return _mixture_pack(μ[order], σ[order], π[order], m)
end
