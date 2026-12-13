module JDoEStatsTuringExt

using JDoEStats
using Turing
using Distributions
using LinearAlgebra
using Random
using Statistics

@model function _gp_hyper_model(Xsc::Matrix{Float64}, yv::Vector{Float64})
    n, d = size(Xsc)
    y_mean = mean(yv)
    y_sd = max(std(yv), 1e-3)
    log_theta ~ filldist(Normal(0.0, 1.5), d)
    log_nugget ~ Normal(-5.0, 1.5)
    μ ~ Normal(y_mean, 2.0 * y_sd)
    log_sigma ~ Normal(log(y_sd), 1.0)
    θ = exp.(clamp.(log_theta, -4.0, 4.0))
    η = exp(clamp(log_nugget, -10.0, 0.0))
    σ2 = exp(2.0 * clamp(log_sigma, -8.0, 8.0))
    T = eltype(θ)
    Σ = Matrix{T}(undef, n, n)
    for i in 1:n
        Σ[i, i] = σ2 * (one(T) + η)
        for j in (i + 1):n
            s = zero(T)
            for k in 1:d
                diff = Xsc[i, k] - Xsc[j, k]
                s += θ[k] * diff * diff
            end
            v = σ2 * exp(-s)
            Σ[i, j] = v
            Σ[j, i] = v
        end
    end
    yv ~ MvNormal(fill(μ, n), Symmetric(Σ))
end

function _turing_gp_fit(Xsc::Matrix{Float64}, yv::Vector{Float64}, xs::AbstractVector{Symbol},
                        keep::Vector{Int}; mode::Symbol = :turing_map, n_samples::Int = 60, seed::Int = 42)
    n, d = size(Xsc)
    model = _gp_hyper_model(Xsc, yv)
    rng = Random.MersenneTwister(seed)
    θ_est = fill(1.0, d)
    η_est = 1e-3
    μ_est = mean(yv)
    σ2_est = max(var(yv), 1e-6)
    backend = "Turing.jl MAP"

    if mode === :turing_nuts
        ch = Turing.sample(rng, model, Turing.NUTS(0.65), clamp(n_samples, 20, 400); progress = false)
        # Extract posterior means from FlexiChains / chain
        θ_est = Float64[exp(clamp(mean(ch[@varname(log_theta[j])]), -4.0, 4.0)) for j in 1:d]
        η_est = exp(clamp(mean(ch[@varname(log_nugget)]), -10.0, 0.0))
        μ_est = Float64(mean(ch[@varname(μ)]))
        σ2_est = exp(2.0 * clamp(mean(ch[@varname(log_sigma)]), -8.0, 8.0))
        backend = "Turing.jl NUTS ($(clamp(n_samples, 20, 400)) draws)"
    else
        res = Turing.maximum_a_posteriori(model)
        lt = res.params[@varname(log_theta)]
        θ_est = Float64[exp(clamp(Float64(lt[j]), -4.0, 4.0)) for j in 1:d]
        η_est = exp(clamp(Float64(res.params[@varname(log_nugget)]), -10.0, 0.0))
        μ_est = Float64(res.params[@varname(μ)])
        σ2_est = exp(2.0 * clamp(Float64(res.params[@varname(log_sigma)]), -8.0, 8.0))
        backend = "Turing.jl MAP"
    end

    # Compute exact Leave-One-Out diagnostics under the Turing posterior/MAP hyperparameters
    R = Matrix{Float64}(undef, n, n)
    for i in 1:n, j in 1:n
        R[i, j] = i == j ? 1.0 + η_est : exp(-sum(θ_est[k] * (Xsc[i, k] - Xsc[j, k])^2 for k in 1:d))
    end
    F = cholesky(Symmetric(R + 1e-9 * I))
    Rinv = inv(F)
    alpha = Rinv * (yv .- μ_est)
    y_loo = Float64[yv[i] - alpha[i] / max(Rinv[i, i], 1e-12) for i in 1:n]
    sse_loo = sum((yv .- y_loo).^2)
    sst = sum((yv .- mean(yv)).^2)
    r2_loo = sst > 0 ? 1.0 - sse_loo / sst : NaN
    rmse_loo = sqrt(sse_loo / n)
    tot_θ = sum(θ_est)
    sens = tot_θ > 0 ? θ_est ./ tot_θ : fill(1.0 / d, d)
    nll = 0.5 * (n * log(max(σ2_est, 1e-12)) + 2.0 * sum(log, diag(F.U)))
    return (n = n, d = d, names = String.(xs), rows = keep, actual = yv, fitted = y_loo,
            mu = μ_est, sigma2 = σ2_est, nugget = η_est, theta = θ_est,
            sensitivity = sens, rsquare = r2_loo, rmse = rmse_loo, neg2loglik = 2.0 * nll,
            backend = backend)
end

function __init__()
    JDoEStats._TURING_GP_HOOK[] = _turing_gp_fit
end

end # module
