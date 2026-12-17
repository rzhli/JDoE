# ---------------------------------------------------------------------------
# Goodness of fit
#
# The reference "Goodness-of-Fit Test" uses Shapiro-Wilk W for Normal /
# Lognormal (up to 2000 observations), the KSL (Lilliefors) D for larger
# Normal samples, Kolmogorov's D for Exponential, the Cramér-von Mises W² for
# the remaining continuous fits, Pearson's χ² for discrete fits, and declares
# "Test not defined for Gamma & Beta with non-fixed parameters" (Observed
# names and the Gamma/Beta rule; the other per-family assignments are
# Inferred). Shapiro-Wilk p-values are exact (HypothesisTests.jl), Pearson's
# χ² is asymptotic; every other test whose parameters were estimated gets a
# parametric-bootstrap p-value instead of a table that assumes known
# parameters. The reference has no Anderson-Darling test, so none is offered.
# ---------------------------------------------------------------------------

const _GOF_LABELS = Dict{Symbol,Tuple{String,String}}(
    :shapiro_wilk => ("Shapiro-Wilk W Test", "W"),
    :ksl => ("KSL Test", "D"),
    :kolmogorov => ("Kolmogorov's D", "D"),
    :cramer_von_mises => ("Cramér-von Mises W² Test", "W^2"),
    :pearson_chisq => ("Pearson ChiSquared", "X2"))

"""
    GoodnessOfFit

One goodness-of-fit result: the test, its statistic and p-value, how the
p-value was obtained (`:exact`, `:asymptotic`, `:bootstrap` or `:none`), the
sample size, the number of bootstrap replicates (`0` otherwise) and, for
Pearson's χ², the degrees of freedom (`0` otherwise).
"""
Base.@kwdef struct GoodnessOfFit
    family::Symbol
    test::Symbol
    label::String
    statistic_name::String
    statistic::Float64
    pvalue::Float64
    pvalue_method::Symbol
    n::Int
    n_boot::Int
    dof::Int = 0
end

# Statistics ------------------------------------------------------------------

function _ks_d(x_sorted::Vector{Float64}, F::Function)
    n = length(x_sorted)
    d = 0.0
    for i in 1:n
        Fi = clamp(F(x_sorted[i]), 0.0, 1.0)
        d = max(d, i / n - Fi, Fi - (i - 1) / n)
    end
    return d
end

function _cvm_w2(x_sorted::Vector{Float64}, F::Function)
    n = length(x_sorted)
    s = 0.0
    for i in 1:n
        Fi = clamp(F(x_sorted[i]), 0.0, 1.0)
        s += (Fi - (2i - 1) / (2n))^2
    end
    return 1 / (12 * n) + s
end

# Pearson χ² over the integer bins 0..max(x) plus the upper tail; bins whose
# expected count is below 5 are pooled with their right neighbour and a small
# final bin joins the previous one (Inferred pooling rule). Returns the
# statistic and the number of bins after pooling.
function _pearson_x2(x::Vector{Float64}, d::Distributions.Distribution)
    all(v -> isinteger(v) && v >= 0, x) ||
        throw(ArgumentError("Pearson's χ² needs non-negative integer counts."))
    n = length(x)
    M = Int(maximum(x))
    O = zeros(M + 2)
    E = zeros(M + 2)
    for v in x
        O[Int(v) + 1] += 1
    end
    for k in 0:M
        E[k + 1] = n * Distributions.pdf(d, k)
    end
    E[M + 2] = n * max(0.0, 1 - Distributions.cdf(d, M))
    Op = Float64[]
    Ep = Float64[]
    accO = 0.0
    accE = 0.0
    for i in 1:(M + 2)
        accO += O[i]
        accE += E[i]
        if accE >= 5 || i == M + 2
            push!(Op, accO); push!(Ep, accE)
            accO = 0.0; accE = 0.0
        end
    end
    if length(Ep) > 1 && Ep[end] < 5
        Op[end - 1] += Op[end]; Ep[end - 1] += Ep[end]
        pop!(Op); pop!(Ep)
    end
    keep = Ep .> 0
    X2 = sum((Op[keep] .- Ep[keep]) .^ 2 ./ Ep[keep])
    return X2, count(keep)
end

"""
    gof_statistic(values, d, test) -> Float64

The statistic of one goodness-of-fit test: `:shapiro_wilk` (W, exact),
`:ksl` or `:kolmogorov` (D — the same statistic, different calibration),
`:cramer_von_mises` (W²) or `:pearson_chisq` (X², integer counts). The
reference offers no Anderson-Darling test.
"""
function gof_statistic(values::AbstractVector, d::Distributions.Distribution, test::Symbol)
    x = sort!(_finite(values))
    isempty(x) && throw(ArgumentError("No finite values for a goodness-of-fit test."))
    if test === :shapiro_wilk
        length(x) >= 3 || throw(ArgumentError(
            "Shapiro-Wilk needs at least 3 values, got $(length(x))."))
        return HypothesisTests.ShapiroWilkTest(x).W
    elseif test === :ksl || test === :kolmogorov
        return _ks_d(x, xi -> Distributions.cdf(d, xi))
    elseif test === :cramer_von_mises
        return _cvm_w2(x, xi -> Distributions.cdf(d, xi))
    elseif test === :pearson_chisq
        return _pearson_x2(x, d)[1]
    end
    throw(ArgumentError("Unknown goodness-of-fit test ':$test'. Known: " *
                        "$(join(sort!(collect(keys(_GOF_LABELS))), ", "))."))
end

# Shapiro-Wilk tests normality of the transformed sample of a family.
_shapiro_sample(x::Vector{Float64}, family::Symbol) =
    family === :lognormal ? log.(x) : x

_default_gof(family::Symbol) = _FAMILIES[family].gof

function _bootstrap_pvalue(x::Vector{Float64}, fit::DistributionFit, test::Symbol,
                           T_obs::Float64, n_boot::Int, rng::Random.AbstractRNG)
    n_boot <= 0 && return NaN
    n = length(x)
    exceed = 0
    trials = get(fit.options, :trials, nothing)
    for _ in 1:n_boot
        xb = Distributions.rand(rng, fit.dist, n)
        fitb = try
            fit_distribution(xb; family = fit.family, level = fit.level, fixed = fit.fixed,
                             trials = trials)
        catch err
            err isa ArgumentError || rethrow()
            nothing
        end
        fitb === nothing && continue
        Tb = gof_statistic(xb, fitb.dist, test)
        isfinite(Tb) && Tb >= T_obs && (exceed += 1)
    end
    return (1 + exceed) / (n_boot + 1)
end

"""
    goodness_of_fit(values, fit; test = :auto, n_boot = 500, rng = Random.default_rng()) -> GoodnessOfFit

Goodness-of-fit test of a fitted distribution against the sample it came from.
`test = :auto` uses the reference's default for the family: Shapiro-Wilk for
Normal and Lognormal up to 2000 observations and KSL beyond, Kolmogorov's D
for Exponential, Cramér-von Mises otherwise for continuous fits, Pearson's χ²
for discrete fits. Gamma and Beta have no test unless every parameter is
fixed (reference rule). Estimated-parameter p-values come from a parametric
bootstrap with `n_boot` replicates (`n_boot = 0` reports the statistic only,
with `NaN` p-value); Shapiro-Wilk is exact and Pearson's χ² asymptotic with
`bins - 1 - k` degrees of freedom.
"""
function goodness_of_fit(values::AbstractVector, fit::DistributionFit;
                         test::Symbol = :auto, n_boot::Integer = 500,
                         rng::Random.AbstractRNG = Random.default_rng())
    x = sort!(_finite(values))
    length(x) == fit.n || throw(ArgumentError(
        "The sample has $(length(x)) finite values but the fit was made from $(fit.n)."))
    if fit.family in (:gamma, :beta) && fit.n_params > 0
        throw(ArgumentError(
            "Goodness-of-fit test not defined for Gamma & Beta with non-fixed parameters."))
    end
    t = test === :auto ? _default_gof(fit.family) : test
    if t === :shapiro_wilk && length(x) > 2000
        t = :ksl
    end
    t in keys(_GOF_LABELS) || throw(ArgumentError(
        "Unknown goodness-of-fit test ':$t'. Known: $(join(sort!(collect(keys(_GOF_LABELS))), ", "))."))
    label, sname = _GOF_LABELS[t]
    if t === :shapiro_wilk
        y = _shapiro_sample(x, fit.family)
        length(y) >= 3 || throw(ArgumentError(
            "Shapiro-Wilk needs at least 3 values, got $(length(y))."))
        length(unique(y)) > 1 || throw(ArgumentError(
            "Shapiro-Wilk needs a non-constant sample."))
        st = HypothesisTests.ShapiroWilkTest(y)
        return GoodnessOfFit(family = fit.family, test = t, label = label,
                             statistic_name = sname, statistic = st.W,
                             pvalue = HypothesisTests.pvalue(st),
                             pvalue_method = :exact, n = length(x), n_boot = 0)
    elseif t === :pearson_chisq
        X2, nb = _pearson_x2(x, fit.dist)
        dof = nb - 1 - fit.n_params
        p = dof >= 1 ? Distributions.ccdf(Distributions.Chisq(dof), X2) : NaN
        return GoodnessOfFit(family = fit.family, test = t, label = label,
                             statistic_name = sname, statistic = X2, pvalue = p,
                             pvalue_method = dof >= 1 ? :asymptotic : :none,
                             n = length(x), n_boot = 0, dof = max(dof, 0))
    end
    T = gof_statistic(x, fit.dist, t)
    p = _bootstrap_pvalue(x, fit, t, T, Int(n_boot), rng)
    return GoodnessOfFit(family = fit.family, test = t, label = label,
                         statistic_name = sname, statistic = T, pvalue = p,
                         pvalue_method = n_boot > 0 ? :bootstrap : :none,
                         n = length(x), n_boot = Int(n_boot))
end
