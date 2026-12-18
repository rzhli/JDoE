# ---------------------------------------------------------------------------
# Fit Model — Generalized Linear Model personality (P2 item 5, part 2)
#
# Observed: Personality("Generalized Linear Model"), GLM Distribution
# ("Normal" | "Binomial" | "Poisson" | "Exponential"), Link Function
# ("Identity" | "Logit" | "Probit" | "Log" | "Reciprocal" | "Power"),
# Offset(:col), Freq(:col), Overdispersion Tests and Intervals(0|1), Firth
# Bias-adjusted Estimates (deferred); reports Whole Model Test (Difference /
# Full / Reduced -LogLikelihood, ChiSquare, Prob>ChiSq), Goodness Of Fit
# Statistic (Pearson, Deviance; ChiSquare, DF, Prob>ChiSq, Overdispersion),
# Effect Tests (L-R ChiSquare), Parameter Estimates, AICc, BIC. The fit is
# GLM.jl's IRLS on the shared effect-coded design; Exponential is fitted as
# Gamma with the dispersion fixed at 1 for the likelihood (Inferred).
# Profile-likelihood limits are deferred; limits here are Wald.
# ---------------------------------------------------------------------------

const _GLM_DISTRIBUTIONS = Dict(:normal => "Normal", :binomial => "Binomial", :poisson => "Poisson",
                                :exponential => "Exponential")
const _GLM_LINKS = Dict(:identity => "Identity", :logit => "Logit", :probit => "Probit", :log => "Log",
                        :reciprocal => "Reciprocal", :power => "Power")
const _GLM_CANONICAL = Dict(:normal => :identity, :binomial => :logit, :poisson => :log, :exponential => :reciprocal)

function _glm_dist(d::Symbol)
    d === :normal && return GLM.Normal()
    d === :binomial && return GLM.Bernoulli()
    d === :poisson && return GLM.Poisson()
    d === :exponential && return GLM.Gamma()
    throw(ArgumentError("distribution must be one of $(join(sort!(collect(keys(_GLM_DISTRIBUTIONS))), ", ")), got :$d."))
end

function _glm_link(l::Symbol, power::Real)
    l === :identity && return GLM.IdentityLink()
    l === :logit && return GLM.LogitLink()
    l === :probit && return GLM.ProbitLink()
    l === :log && return GLM.LogLink()
    l === :reciprocal && return GLM.InverseLink()
    l === :power && return GLM.PowerLink(power)
    throw(ArgumentError("link must be one of $(join(sort!(collect(keys(_GLM_LINKS))), ", ")), got :$l."))
end

_glm_var(d::Symbol, μ) = d === :normal ? 1.0 : d === :binomial ? μ * (1 - μ) : d === :poisson ? μ : μ^2

"""
    GLMResult

Generalized linear model fit: Whole Model Test, Goodness Of Fit (Pearson and
Deviance), overdispersion, Parameter Estimates (Wald), Effect Tests
(likelihood ratio by refitting), AICc / BIC, fitted values and residuals.
`model` is the underlying GLM.jl object.
"""
Base.@kwdef struct GLMResult
    distribution::Symbol
    link::Symbol
    response::Symbol
    levels::Vector{String}
    effects::Vector{Effect}
    effect_labels::Vector{String}
    n_rows::Int
    n::Float64
    terms::Vector{String}
    estimate::Vector{Float64}
    stderr::Vector{Float64}
    chisq::Vector{Float64}
    pvalue::Vector{Float64}
    lower::Vector{Float64}
    upper::Vector{Float64}
    neg_ll_full::Float64
    neg_ll_reduced::Float64
    whole_chisq::Float64
    whole_df::Int
    whole_p::Float64
    deviance::Float64
    pearson::Float64
    df_gof::Int
    p_deviance::Float64
    p_pearson::Float64
    dispersion::Float64
    overdispersion::Bool
    aicc::Float64
    bic::Float64
    effect_tests::Vector{ChiSqTest}
    fitted::Vector{Float64}
    residuals::Vector{Float64}
    pearson_residuals::Vector{Float64}
    level::Float64
    rows::Vector{Int}
    warnings::Vector{String}
    model::Any
    design::Any
end

function _exponential_ll(y, μ, w)
    s = 0.0
    for i in eachindex(y)
        μ[i] > 0 || return -Inf
        s += w[i] * (-log(μ[i]) - y[i] / μ[i])
    end
    return s
end

"""
    fit_glm(dt, y, effects; distribution = :normal, link = :auto, power = 1, offset = nothing,
            freq = nothing, overdispersion = false, level = 0.95, center_polynomials = true) -> GLMResult

The reference Generalized Linear Model personality on the shared effect
grammar. A `:binomial` response is a two-level nominal column (event = first
level) or a numeric 0/1 column; the other distributions need a continuous
response. `offset` and `freq` name columns; `overdispersion = true` scales
standard errors by √(Pearson χ² / df) as "Overdispersion Tests and Intervals".
"""
function fit_glm(dt::DataTable, y::Union{Symbol,AbstractString}, effects; distribution::Symbol = :normal,
                 link::Symbol = :auto, power::Real = 1, offset = nothing, freq = nothing,
                 overdispersion::Bool = false, level::Real = 0.95, center_polynomials::Bool = true)
    level = _check_level(level)
    haskey(_GLM_DISTRIBUTIONS, distribution) || _glm_dist(distribution)
    lnk = link === :auto ? _GLM_CANONICAL[distribution] : link
    haskey(_GLM_LINKS, lnk) || _glm_link(lnk, power)
    effs = Effect[parse_effect(e) for e in effects]
    isempty(effs) && throw(ArgumentError("Fit Model needs at least one effect."))
    for e in effs
        (:random in e.attributes) && throw(ArgumentError("Random effects (\"& Random\") are not supported yet."))
        (:mixture in e.attributes) && throw(ArgumentError("Mixture effects (\"& Mixture\") are not supported yet."))
    end
    yname = Symbol(y)
    has_column(dt, yname) || throw(ArgumentError("Unknown response column $yname."))
    ycol = column(dt, yname)
    oname = offset === nothing ? nothing : Symbol(offset)
    fname = freq === nothing ? nothing : Symbol(freq)
    for c in (oname, fname)
        c === nothing || has_column(dt, c) || throw(ArgumentError("Unknown column $c."))
    end
    required = Symbol[yname]
    oname === nothing || push!(required, oname)
    fname === nothing || push!(required, fname)
    mf = _model_frame(dt, effs; required = required, center = center_polynomials)
    yname in mf.used && throw(ArgumentError("The response cannot also be an effect."))
    rows = mf.rows
    n = mf.n
    levels = String[]
    if distribution === :binomial
        if data_type(ycol) === :Numeric && modeling_type(ycol) === :Continuous
            yv = Float64[Float64(ycol.data[i]) for i in rows]
            all(v -> v == 0 || v == 1, yv) || throw(ArgumentError("A numeric Binomial response must be 0/1."))
        else
            levels = _response_levels(ycol, rows)
            length(levels) == 2 || throw(ArgumentError("A Binomial response needs exactly 2 levels, got $(length(levels))."))
            yv = Float64[string(ycol.data[i]) == levels[1] ? 1.0 : 0.0 for i in rows]
        end
    else
        (data_type(ycol) === :Numeric && modeling_type(ycol) === :Continuous) ||
            throw(ArgumentError("The response $yname must be a continuous numeric column for a $(_GLM_DISTRIBUTIONS[distribution]) model."))
        yv = Float64[Float64(ycol.data[i]) for i in rows]
        distribution === :poisson && (all(v -> v >= 0 && isinteger(v), yv) || throw(ArgumentError("A Poisson response needs non-negative integer counts.")))
        distribution === :exponential && (all(>(0), yv) || throw(ArgumentError("An Exponential response needs positive values.")))
    end
    w = fname === nothing ? ones(n) : Float64[Float64(column(dt, fname).data[i]) for i in rows]
    all(>=(0), w) || throw(ArgumentError("Frequencies must be non-negative."))
    off = oname === nothing ? Float64[] : Float64[Float64(column(dt, oname).data[i]) for i in rows]
    X = mf.X
    p = size(X, 2)
    warnings = String[]
    d = _glm_dist(distribution)
    l = _glm_link(lnk, power)
    fitone(Xs) = begin
        kw = Dict{Symbol,Any}()
        isempty(off) || (kw[:offset] = off)
        fname === nothing || (kw[:weights] = StatsBase.FrequencyWeights(w))
        GLM.glm(Xs, yv, d, l; kw...)
    end
    m = fitone(X)
    μ = GLM.fitted(m)
    est = Float64.(GLM.coef(m))
    se = Float64.(GLM.stderror(m))
    any(!isfinite, se) && push!(warnings, "Some terms are collinear with others; their standard errors are not available.")
    # likelihoods
    if distribution === :exponential
        ll_full = _exponential_ll(yv, μ, w)
        μ0 = sum(w .* yv) / sum(w)
        ll_red = _exponential_ll(yv, fill(μ0, n), w)
    else
        ll_full = Float64(GLM.loglikelihood(m))
        ll_red = Float64(GLM.nullloglikelihood(m))
    end
    dev = Float64(GLM.deviance(m))
    pearson = sum(w .* (yv .- μ) .^ 2 ./ _glm_var.(distribution, μ))
    dfg = n - p
    phi = overdispersion && dfg > 0 ? pearson / dfg : 1.0
    if overdispersion
        se .*= sqrt(phi)
    end
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    chi1 = Distributions.Chisq(1)
    chis = Float64[isnan(se[j]) || se[j] == 0 ? NaN : (est[j] / se[j])^2 for j in 1:p]
    pv = Float64[isnan(c) ? NaN : Distributions.ccdf(chi1, c) for c in chis]
    whole_df = p - 1
    whole_chisq = 2 * (ll_full - ll_red)
    whole_p = whole_df > 0 ? Distributions.ccdf(Distributions.Chisq(whole_df), max(whole_chisq, 0.0)) : NaN
    nparams = distribution in (:normal,) ? p + 1 : p
    N = sum(w)
    aicc = N > nparams + 1 ? -2ll_full + 2nparams + 2nparams * (nparams + 1) / (N - nparams - 1) : NaN
    bic = -2ll_full + nparams * log(N)
    # effect tests by likelihood ratio
    etests = ChiSqTest[]
    for (ei, e) in enumerate(effs)
        ecols = Int[j + 1 for (j, dc) in enumerate(mf.cols) if dc.effect == ei]
        keep = setdiff(1:p, ecols)
        mr = fitone(X[:, keep])
        llr = distribution === :exponential ? _exponential_ll(yv, GLM.fitted(mr), w) : Float64(GLM.loglikelihood(mr))
        df = _rank(X) - _rank(X[:, keep])
        c = 2 * (ll_full - llr)
        push!(etests, ChiSqTest(source = effect_label(e), nparm = length(ecols), df = df, chisq = max(c, 0.0),
                                p = df > 0 ? Distributions.ccdf(Distributions.Chisq(df), max(c, 0.0)) : NaN))
    end
    return GLMResult(distribution = distribution, link = lnk, response = yname, levels = levels, effects = effs,
                     effect_labels = effect_label.(effs), n_rows = n, n = N, terms = mf.terms, estimate = est,
                     stderr = se, chisq = chis, pvalue = pv, lower = est .- z .* se, upper = est .+ z .* se,
                     neg_ll_full = -ll_full, neg_ll_reduced = -ll_red, whole_chisq = whole_chisq,
                     whole_df = whole_df, whole_p = whole_p, deviance = dev, pearson = pearson, df_gof = dfg,
                     p_deviance = dfg > 0 ? Distributions.ccdf(Distributions.Chisq(dfg), dev) : NaN,
                     p_pearson = dfg > 0 ? Distributions.ccdf(Distributions.Chisq(dfg), pearson) : NaN,
                     dispersion = phi, overdispersion = overdispersion, aicc = aicc, bic = bic,
                     effect_tests = etests, fitted = μ, residuals = yv .- μ,
                     pearson_residuals = (yv .- μ) ./ sqrt.(_glm_var.(distribution, μ)), level = level,
                     rows = rows, warnings = warnings, model = m, design = mf)
end
