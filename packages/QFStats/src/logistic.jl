# ---------------------------------------------------------------------------
# Fit Model — Nominal Logistic and Ordinal Logistic (P2 item 5, part 1)
#
# Observed: Personality("Nominal Logistic" | "Ordinal Logistic"), Freq(:count)
# for grouped data; reports Whole Model Test (Model: Difference / Full /
# Reduced, -LogLikelihood, DF, ChiSquare, Prob>ChiSq), RSquare (U),
# AICc, BIC, Observations (or Sum Wgts), Lack Of Fit (Lack Of Fit /
# Saturated / Fitted), Parameter Estimates ("For log odds of A/B", Term,
# Estimate, Std Error, ChiSquare, Prob>ChiSq), Effect Likelihood Ratio Tests
# (Source, Nparm, DF, L-R ChiSquare, Prob>ChiSq), Effect Wald Tests (Wald
# ChiSquare), Odds Ratios (Unit / Range), Confusion Matrix, Iterations.
# Conventions (Inferred from the reference documentation): the nominal model
# uses the last response level as reference — log(P(level j)/P(level k)) =
# x'θⱼ; the ordinal model is the cumulative logit Cum[j] = P(Y ≤ levelⱼ) =
# F(Intercept[j] + x'β) with one slope vector; RSquare (U) = 1 − (−LL
# full)/(−LL reduced); the saturated model of the Lack Of Fit test fits each
# unique profile of the model columns.
# ---------------------------------------------------------------------------

_logistic(z::Real) = 1 / (1 + exp(-z))

# Newton-Raphson with step halving on a log-likelihood to maximize.
function _newton(ll::F1, grad::F2, hess::F3, θ0::Vector{Float64};
                 maxiter::Int = 100, tol::Real = 1e-10) where {F1,F2,F3}
    θ = copy(θ0)
    f = ll(θ)
    isfinite(f) || throw(ArgumentError("The starting values give an infinite log-likelihood."))
    converged = false
    iters = 0
    for it in 1:maxiter
        iters = it
        g = grad(θ)
        H = hess(θ)
        F = LinearAlgebra.bunchkaufman(LinearAlgebra.Symmetric(H); check = false)
        step = LinearAlgebra.issuccess(F) ? -(F \ g) : g
        all(isfinite, step) || (step = g)
        t = 1.0
        θnew = θ
        fnew = -Inf
        improved = false
        for _ in 1:50
            θnew = θ .+ t .* step
            fnew = ll(θnew)
            if isfinite(fnew) && fnew >= f - 1e-12
                improved = true
                break
            end
            t /= 2
        end
        improved || break
        rel = abs(fnew - f) / max(1.0, abs(f))
        θ = θnew
        f = fnew
        if rel < tol || LinearAlgebra.norm(g) < 1e-8
            converged = true
            break
        end
    end
    return θ, f, converged, iters
end

# central-difference Hessian of a gradient function
function _fd_hessian(grad::Function, θ::Vector{Float64})
    m = length(θ)
    H = zeros(m, m)
    for j in 1:m
        h = 1e-5 * max(1.0, abs(θ[j]))
        θp = copy(θ); θp[j] += h
        θm = copy(θ); θm[j] -= h
        H[:, j] = (grad(θp) .- grad(θm)) ./ (2h)
    end
    return (H .+ H') ./ 2
end

# Multinomial logit: Θ is p×(k-1); returns n×k probabilities (last level reference).
function _mlogit_probs(X::Matrix{Float64}, Θ::Matrix{Float64})
    n = size(X, 1)
    km1 = size(Θ, 2)
    η = X * Θ
    P = zeros(n, km1 + 1)
    for i in 1:n
        m = max(0.0, maximum(view(η, i, :)))
        den = exp(-m)
        for j in 1:km1
            P[i, j] = exp(η[i, j] - m)
            den += P[i, j]
        end
        for j in 1:km1
            P[i, j] /= den
        end
        P[i, km1 + 1] = exp(-m) / den
    end
    return P
end

function _fit_multinomial(X::Matrix{Float64}, y::Vector{Int}, w::Vector{Float64}, k::Int)
    n, p = size(X)
    km1 = k - 1
    unpack(θ) = reshape(θ, p, km1)
    function ll(θ)
        P = _mlogit_probs(X, unpack(θ))
        s = 0.0
        for i in 1:n
            pi = P[i, y[i]]
            pi > 0 || return -Inf
            s += w[i] * log(pi)
        end
        return s
    end
    function grad(θ)
        P = _mlogit_probs(X, unpack(θ))
        G = zeros(p, km1)
        for j in 1:km1, i in 1:n
            d = w[i] * ((y[i] == j ? 1.0 : 0.0) - P[i, j])
            for c in 1:p
                G[c, j] += d * X[i, c]
            end
        end
        return vec(G)
    end
    function hess(θ)
        P = _mlogit_probs(X, unpack(θ))
        H = zeros(p * km1, p * km1)
        for j in 1:km1, m in 1:km1
            blk = zeros(p, p)
            for i in 1:n
                c = -w[i] * P[i, j] * ((j == m ? 1.0 : 0.0) - P[i, m])
                for a in 1:p, b in 1:p
                    blk[a, b] += c * X[i, a] * X[i, b]
                end
            end
            H[(j - 1) * p + 1:j * p, (m - 1) * p + 1:m * p] = blk
        end
        return H
    end
    θ, f, conv, iters = _newton(ll, grad, hess, zeros(p * km1))
    H = hess(θ)
    return (theta = θ, loglik = f, converged = conv, iterations = iters, hessian = H, probs = _mlogit_probs(X, unpack(θ)))
end

# Ordinal (cumulative logit): θ = [α₁..α_{k-1}, β (slopes, no intercept)]; X has no intercept column.
function _ordinal_probs(X::Matrix{Float64}, θ::Vector{Float64}, k::Int)
    n, q = size(X)
    α = θ[1:k - 1]
    β = θ[k:end]
    η = X * β
    P = zeros(n, k)
    for i in 1:n
        prev = 0.0
        for j in 1:k - 1
            F = _logistic(α[j] + η[i])
            P[i, j] = F - prev
            prev = F
        end
        P[i, k] = 1 - prev
    end
    return P
end

function _fit_ordinal(X::Matrix{Float64}, y::Vector{Int}, w::Vector{Float64}, k::Int)
    n, q = size(X)
    function ll(θ)
        P = _ordinal_probs(X, θ, k)
        s = 0.0
        for i in 1:n
            pi = P[i, y[i]]
            pi > 0 || return -Inf
            s += w[i] * log(pi)
        end
        return s
    end
    function grad(θ)
        α = θ[1:k - 1]; β = θ[k:end]
        η = X * β
        g = zeros(length(θ))
        for i in 1:n
            c = y[i]
            Fc = c < k ? _logistic(α[c] + η[i]) : 1.0
            Fp = c > 1 ? _logistic(α[c - 1] + η[i]) : 0.0
            pi = Fc - Fp
            pi > 0 || return fill(NaN, length(θ))
            fc = c < k ? Fc * (1 - Fc) : 0.0
            fp = c > 1 ? Fp * (1 - Fp) : 0.0
            wi = w[i] / pi
            c < k && (g[c] += wi * fc)
            c > 1 && (g[c - 1] -= wi * fp)
            for a in 1:q
                g[k - 1 + a] += wi * (fc - fp) * X[i, a]
            end
        end
        return g
    end
    hess(θ) = _fd_hessian(grad, θ)
    # start: logits of cumulative proportions, zero slopes
    cum = cumsum([sum(w[y .== j]) for j in 1:k]) ./ sum(w)
    α0 = Float64[log(clamp(cum[j], 1e-6, 1 - 1e-6) / (1 - clamp(cum[j], 1e-6, 1 - 1e-6))) for j in 1:k - 1]
    θ0 = vcat(α0, zeros(q))
    θ, f, conv, iters = _newton(ll, grad, hess, θ0)
    return (theta = θ, loglik = f, converged = conv, iterations = iters, hessian = hess(θ), probs = _ordinal_probs(X, θ, k))
end

# Result structs ------------------------------------------------------------------

Base.@kwdef struct ChiSqTest
    source::String
    nparm::Int
    df::Int
    chisq::Float64
    p::Float64
end

Base.@kwdef struct LogisticParameter
    block::String        # "For log odds of A/B" (nominal) or "" (ordinal)
    term::String
    estimate::Float64
    stderr::Float64
    chisq::Float64
    pvalue::Float64
    lower::Float64
    upper::Float64
end

Base.@kwdef struct OddsRatio
    term::String
    unit::Float64
    unit_lower::Float64
    unit_upper::Float64
    range::Float64
    range_lower::Float64
    range_upper::Float64
end

Base.@kwdef struct LogisticLackOfFit
    df::Int
    neg_ll_lof::Float64
    neg_ll_saturated::Float64
    neg_ll_fitted::Float64
    chisq::Float64
    p::Float64
end

"""
    LogisticResult

Nominal or ordinal logistic fit: Whole Model Test (`neg_ll_full`,
`neg_ll_reduced`, `chisq`, `df`, `p`), RSquare (U), AICc, BIC, Observations
(sum of frequencies), Parameter Estimates with Wald ChiSquare and limits,
Effect Likelihood Ratio Tests, Effect Wald Tests, Odds Ratios (two-level
nominal response, continuous terms), Lack Of Fit, the Confusion Matrix,
fitted probabilities and convergence information.
"""
Base.@kwdef struct LogisticResult
    personality::Symbol
    response::Symbol
    levels::Vector{String}
    effects::Vector{Effect}
    effect_labels::Vector{String}
    n_rows::Int
    n::Float64
    terms::Vector{String}
    parameters::Vector{LogisticParameter}
    neg_ll_full::Float64
    neg_ll_reduced::Float64
    chisq::Float64
    df::Int
    p::Float64
    rsquare_u::Float64
    aicc::Float64
    bic::Float64
    lack_of_fit::Union{Nothing,LogisticLackOfFit}
    lr_tests::Vector{ChiSqTest}
    wald_tests::Vector{ChiSqTest}
    odds_ratios::Vector{OddsRatio}
    confusion::Matrix{Int}
    probabilities::Matrix{Float64}
    converged::Bool
    iterations::Int
    level::Float64
    rows::Vector{Int}
    warnings::Vector{String}
    design::Any
end

struct _LogisticDesign
    frame::Any
    theta::Vector{Float64}
    cov::Matrix{Float64}
    k::Int
    personality::Symbol
end

# Fitting ------------------------------------------------------------------------------

function _response_levels(ycol, rows)
    raw = unique(ycol.data[i] for i in rows)
    lv = try
        sort(raw)
    catch
        sort(string.(raw))
    end
    return String[string(l) for l in lv]
end

function _ll_reduced(y::Vector{Int}, w::Vector{Float64}, k::Int)
    tot = sum(w)
    s = 0.0
    for j in 1:k
        wj = sum(w[y .== j])
        wj > 0 && (s += wj * log(wj / tot))
    end
    return s
end

"""
    fit_logistic(dt, y, effects; personality = :auto, freq = nothing, level = 0.95, center_polynomials = true) -> LogisticResult

Nominal logistic (any nominal response; last level is the reference) or
ordinal logistic (`personality = :ordinal`, or `:auto` with an ordinal
modeling type) regression on the reference effect grammar; `freq` names a
frequency column for grouped data.
"""
function fit_logistic(dt::DataTable, y::Union{Symbol,AbstractString}, effects;
                      personality::Symbol = :auto, freq = nothing, level::Real = 0.95,
                      center_polynomials::Bool = true)
    level = _check_level(level)
    personality in (:auto, :nominal, :ordinal) || throw(ArgumentError("personality must be :auto, :nominal or :ordinal."))
    effs = Effect[parse_effect(e) for e in effects]
    isempty(effs) && throw(ArgumentError("Fit Model needs at least one effect."))
    for e in effs
        (:random in e.attributes) && throw(ArgumentError("Random effects (\"& Random\") are not supported yet."))
        (:mixture in e.attributes) && throw(ArgumentError("Mixture effects (\"& Mixture\") are not supported yet."))
    end
    yname = Symbol(y)
    has_column(dt, yname) || throw(ArgumentError("Unknown response column $yname."))
    ycol = column(dt, yname)
    fname = freq === nothing ? nothing : Symbol(freq)
    fname !== nothing && (has_column(dt, fname) || throw(ArgumentError("Unknown frequency column $fname.")))
    required = fname === nothing ? [yname] : [yname, fname]
    mf = _model_frame(dt, effs; required = required, center = center_polynomials)
    yname in mf.used && throw(ArgumentError("The response cannot also be an effect."))
    rows = mf.rows
    n = mf.n
    levels = _response_levels(ycol, rows)
    k = length(levels)
    k >= 2 || throw(ArgumentError("The response needs at least 2 levels."))
    yidx = Int[findfirst(==(string(ycol.data[i])), levels) for i in rows]
    w = fname === nothing ? ones(n) : Float64[Float64(column(dt, fname).data[i]) for i in rows]
    all(>=(0), w) || throw(ArgumentError("Frequencies must be non-negative."))
    sum(w) > 0 || throw(ArgumentError("All frequencies are zero."))
    pers = personality === :auto ? (modeling_type(ycol) === :Ordinal ? :ordinal : :nominal) : personality
    X = mf.X
    p = size(X, 2)
    warnings = String[]
    if pers === :nominal
        fit = _fit_multinomial(X, yidx, w, k)
        nparams = p * (k - 1)
    else
        fit = _fit_ordinal(X[:, 2:end], yidx, w, k)
        nparams = (k - 1) + (p - 1)
    end
    fit.converged || push!(warnings, "The model did not converge in $(fit.iterations) iterations; estimates may be unstable (possible separation).")
    cov = try
        LinearAlgebra.inv(LinearAlgebra.Symmetric(-fit.hessian))
    catch
        fill(NaN, nparams, nparams)
    end
    any(!isfinite, cov) && push!(warnings, "The information matrix is singular; standard errors are not available.")
    se = Float64[cov[j, j] > 0 ? sqrt(cov[j, j]) : NaN for j in 1:nparams]
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    chi1 = Distributions.Chisq(1)
    params = LogisticParameter[]
    θ = fit.theta
    if pers === :nominal
        for j in 1:k - 1, c in 1:p
            idx = (j - 1) * p + c
            est = θ[idx]
            cs = isnan(se[idx]) ? NaN : (est / se[idx])^2
            push!(params, LogisticParameter(block = "For log odds of $(levels[j])/$(levels[k])", term = mf.terms[c],
                                            estimate = est, stderr = se[idx], chisq = cs,
                                            pvalue = isnan(cs) ? NaN : Distributions.ccdf(chi1, cs),
                                            lower = est - z * se[idx], upper = est + z * se[idx]))
        end
    else
        names = vcat(["Intercept[$j]" for j in 1:k - 1], mf.terms[2:end])
        for idx in 1:nparams
            est = θ[idx]
            cs = isnan(se[idx]) ? NaN : (est / se[idx])^2
            push!(params, LogisticParameter(block = "", term = names[idx], estimate = est, stderr = se[idx],
                                            chisq = cs, pvalue = isnan(cs) ? NaN : Distributions.ccdf(chi1, cs),
                                            lower = est - z * se[idx], upper = est + z * se[idx]))
        end
    end
    # whole model test
    ll_full = fit.loglik
    ll_red = _ll_reduced(yidx, w, k)
    dfm = nparams - (k - 1)
    chisq = 2 * (ll_full - ll_red)
    pw = dfm > 0 ? Distributions.ccdf(Distributions.Chisq(dfm), max(chisq, 0.0)) : NaN
    N = sum(w)
    rsq_u = ll_red < 0 ? 1 - ll_full / ll_red : NaN
    aicc = N > nparams + 1 ? -2ll_full + 2nparams + 2nparams * (nparams + 1) / (N - nparams - 1) : NaN
    bic = -2ll_full + nparams * log(N)
    # effect tests: likelihood ratio (refit) and Wald
    lr = ChiSqTest[]
    wald = ChiSqTest[]
    for (ei, e) in enumerate(effs)
        ecols = Int[j + 1 for (j, dc) in enumerate(mf.cols) if dc.effect == ei]
        keep = setdiff(1:p, ecols)
        if pers === :nominal
            red = _fit_multinomial(X[:, keep], yidx, w, k)
            idxs = Int[(j - 1) * p + c for j in 1:k - 1 for c in ecols]
        else
            red = _fit_ordinal(X[:, keep[2:end]], yidx, w, k)
            idxs = Int[(k - 1) + (c - 1) for c in ecols]
        end
        dfe = length(idxs)
        lrchi = 2 * (ll_full - red.loglik)
        push!(lr, ChiSqTest(source = effect_label(e), nparm = dfe, df = dfe, chisq = max(lrchi, 0.0),
                            p = Distributions.ccdf(Distributions.Chisq(dfe), max(lrchi, 0.0))))
        wchi = NaN
        if all(isfinite, cov)
            Vee = cov[idxs, idxs]
            wchi = try
                θ[idxs]' * (LinearAlgebra.Symmetric(Vee) \ θ[idxs])
            catch
                NaN
            end
        end
        push!(wald, ChiSqTest(source = effect_label(e), nparm = dfe, df = dfe, chisq = wchi,
                              p = isnan(wchi) ? NaN : Distributions.ccdf(Distributions.Chisq(dfe), wchi)))
    end
    # odds ratios: two-level nominal response, continuous single-term effects
    ors = OddsRatio[]
    if pers === :nominal && k == 2
        for (ei, e) in enumerate(effs)
            (length(e.terms) == 1 && isempty(e.nest) && mf.infos[e.terms[1]].continuous) || continue
            c = findfirst(dc -> dc.effect == ei, mf.cols) + 1
            est = θ[c]; s = se[c]
            xs = Float64[Float64(v) for v in mf.values[e.terms[1]]]
            rg = maximum(xs) - minimum(xs)
            push!(ors, OddsRatio(term = mf.terms[c], unit = exp(est), unit_lower = exp(est - z * s),
                                 unit_upper = exp(est + z * s), range = exp(est * rg),
                                 range_lower = exp((est - z * s) * rg), range_upper = exp((est + z * s) * rg)))
        end
    end
    # lack of fit: saturated model on unique profiles of the model columns
    lof = nothing
    groups = Dict{Any,Vector{Int}}()
    for i in 1:n
        push!(get!(groups, Tuple(mf.values[c][i] for c in mf.used), Int[]), i)
    end
    G = length(groups)
    ll_sat = 0.0
    for (_, idx) in groups
        tot = sum(w[idx])
        tot > 0 || continue
        for j in 1:k
            wj = sum(w[idx][yidx[idx] .== j])
            wj > 0 && (ll_sat += wj * log(wj / tot))
        end
    end
    df_sat = G * (k - 1)
    df_lof = df_sat - nparams
    if df_lof > 0 && G < n
        lchi = 2 * (ll_sat - ll_full)
        lof = LogisticLackOfFit(df = df_lof, neg_ll_lof = -(ll_full - ll_sat), neg_ll_saturated = -ll_sat,
                                neg_ll_fitted = -ll_full, chisq = max(lchi, 0.0),
                                p = Distributions.ccdf(Distributions.Chisq(df_lof), max(lchi, 0.0)))
    end
    # confusion matrix (weighted counts, rounded)
    P = fit.probs
    conf = zeros(Int, k, k)
    for i in 1:n
        conf[yidx[i], argmax(view(P, i, :))] += round(Int, w[i])
    end
    terms = pers === :nominal ? mf.terms : vcat(["Intercept[$j]" for j in 1:k - 1], mf.terms[2:end])
    return LogisticResult(personality = pers, response = yname, levels = levels, effects = effs,
                          effect_labels = effect_label.(effs), n_rows = n, n = N, terms = terms,
                          parameters = params, neg_ll_full = -ll_full, neg_ll_reduced = -ll_red, chisq = chisq,
                          df = dfm, p = pw, rsquare_u = rsq_u, aicc = aicc, bic = bic, lack_of_fit = lof,
                          lr_tests = lr, wald_tests = wald, odds_ratios = ors, confusion = conf,
                          probabilities = P, converged = fit.converged, iterations = fit.iterations,
                          level = level, rows = rows, warnings = warnings,
                          design = _LogisticDesign(mf, θ, cov, k, pers))
end

"""
    predict_probabilities(fit, dt) -> Matrix{Float64}

Fitted response probabilities (one column per level) for every row of `dt`;
`NaN` rows for missing values or unknown levels.
"""
function predict_probabilities(fit::LogisticResult, dt::DataTable)
    d = fit.design
    mf = d.frame
    nrows = n_rows(dt)
    p = length(mf.terms)
    out = fill(NaN, nrows, d.k)
    for i in 1:nrows
        x = ones(p)
        ok = true
        for (j, dc) in enumerate(mf.cols)
            v = 1.0
            for pc in dc.pieces
                raw = column(dt, pc.col).data[i]
                if raw === missing || (mf.infos[pc.col].continuous && !(raw isa Real && isfinite(raw)))
                    ok = false; break
                end
                v *= _piece_value(pc, mf.infos[pc.col], raw)
            end
            (ok && !isnan(v)) || (ok = false; break)
            x[j + 1] = v
        end
        ok || continue
        if d.personality === :nominal
            out[i, :] = _mlogit_probs(reshape(x, 1, p), reshape(d.theta, p, d.k - 1))[1, :]
        else
            out[i, :] = _ordinal_probs(reshape(x[2:end], 1, p - 1), d.theta, d.k)[1, :]
        end
    end
    return out
end
