# ---------------------------------------------------------------------------
# Hypothesis tests (P2 item 3)
#
# Scope = what the reference offers (Observed in the string table and the
# Samples/Scripts/Calculators scripts): Distribution's Test Mean (t, known-σ
# z, Wilcoxon signed rank), Test Std Dev, Test Probabilities; the
# Calculators' one- and two-sample tests for means, proportions and
# variances with their intervals; Oneway's pooled t / Welch t, Unequal
# Variances (O'Brien, Brown-Forsythe, Levene, Bartlett, F test 2-sided) with
# Welch ANOVA, the rank-score tests (Wilcoxon / Kruskal-Wallis, Median, Van
# der Waerden) with the Score Sum table and Hodges-Lehmann, the Equivalence
# Test (TOST); Matched Pairs; the contingency χ² and Fisher tests.
# Formulas marked Observed come from the calculator scripts: known σ → z;
# unknown → t with n-1 df; pooled df n1+n2-2; Welch-Satterthwaite df;
# proportion z with the hypothesized-value standard error; F = (var2/var1)
# / ratio with df (n2-1, n1-1) and two-sided p = 2·min(cdf, 1-cdf); exact
# proportion limits from F (equivalently Beta) quantiles. The rest are the
# standard definitions (Inferred). Differences are "sample 2 - sample 1".
# ---------------------------------------------------------------------------

_symmetric_tails(stat, d) =
    (min(1.0, 2 * Distributions.ccdf(d, abs(stat))), Distributions.ccdf(d, stat),
     Distributions.cdf(d, stat))
function _skewed_tails(stat, d)
    c = Distributions.cdf(d, stat)
    return (min(1.0, 2 * min(c, 1 - c)), 1 - c, c)
end

# Mid-ranks with ties averaged (via StatsBase.tiedrank).
_midranks(v::AbstractVector{<:Real}) = Float64.(StatsBase.tiedrank(v))

function _groups(groups)
    gs = [ _finite(g) for g in groups ]
    length(gs) >= 2 || throw(ArgumentError("At least two groups are needed."))
    all(g -> length(g) >= 1, gs) || throw(ArgumentError("Every group needs at least one value."))
    return gs
end

"""
    group_values(dt, y, x) -> (levels, groups)

Split column `y` by the levels of column `x` (sorted); missing values in
either column drop the row.
"""
function group_values(dt::DataTable, y::Union{Symbol,AbstractString}, x::Union{Symbol,AbstractString})
    yv = column(dt, Symbol(y)).data
    xv = column(dt, Symbol(x)).data
    pairs = [(xv[i], Float64(yv[i])) for i in eachindex(yv)
             if !(xv[i] === missing) && yv[i] isa Real && isfinite(yv[i])]
    isempty(pairs) && throw(ArgumentError("No complete rows for $y by $x."))
    levels = sort!(unique(first.(pairs)))
    groups = [Float64[v for (l, v) in pairs if isequal(l, lev)] for lev in levels]
    return levels, groups
end

# One-sample -------------------------------------------------------------------

"""
    MeanTestResult

The reference "Test Mean" report: hypothesized value, actual estimate, DF,
std dev (or the given sigma), the t (or z) statistic with `Prob > |t|`,
`Prob > t`, `Prob < t`, and the matching confidence limits.
"""
Base.@kwdef struct MeanTestResult
    method::Symbol
    n::Int
    hypothesized::Float64
    estimate::Float64
    std::Float64
    sigma_given::Union{Nothing,Float64}
    se::Float64
    df::Float64
    statistic::Float64
    p_two::Float64
    p_greater::Float64
    p_less::Float64
    level::Float64
    ci_low::Float64
    ci_high::Float64
end

"""
    test_mean(values; mu0, sigma = nothing, level = 0.95) -> MeanTestResult

One-sample t test of the mean, or a z test when the true standard deviation
`sigma` is given (the reference's "Enter True Standard Deviation").
"""
function test_mean(values::AbstractVector; mu0::Real, sigma = nothing, level::Real = 0.95)
    level = _check_level(level)
    x = _finite(values)
    n = length(x)
    n >= 2 || throw(ArgumentError("Test Mean needs at least 2 values, got $n."))
    m = mean(x)
    s = std(x)
    if sigma === nothing
        ht = HypothesisTests.OneSampleTTest(x, Float64(mu0))
        ci_low, ci_high = HypothesisTests.confint(ht; level = level)
        return MeanTestResult(method = :t, n = n, hypothesized = Float64(mu0), estimate = m,
                              std = s, sigma_given = nothing, se = Float64(ht.stderr),
                              df = Float64(ht.df), statistic = Float64(ht.t),
                              p_two = HypothesisTests.pvalue(ht; tail = :both),
                              p_greater = HypothesisTests.pvalue(ht; tail = :right),
                              p_less = HypothesisTests.pvalue(ht; tail = :left),
                              level = level, ci_low = Float64(ci_low), ci_high = Float64(ci_high))
    end
    sigma > 0 || throw(ArgumentError("sigma must be positive, got $sigma."))
    se = Float64(sigma) / sqrt(n)
    d = Distributions.Normal()
    stat = (m - mu0) / se
    p2, pg, pl = _symmetric_tails(stat, d)
    q = Distributions.quantile(d, 1 - (1 - level) / 2)
    return MeanTestResult(method = :z, n = n, hypothesized = Float64(mu0), estimate = m,
                          std = s, sigma_given = Float64(sigma), se = se, df = NaN,
                          statistic = stat, p_two = p2, p_greater = pg, p_less = pl,
                          level = level, ci_low = m - q * se, ci_high = m + q * se)
end

"""
    SignedRankResult

Wilcoxon signed-rank test: `statistic` is the reference's centred form
`W⁺ − n(n+1)/4` (Inferred), `w_plus` the sum of positive ranks; p-values are
exact for small samples and normal-approximated otherwise (HypothesisTests.jl).
"""
Base.@kwdef struct SignedRankResult
    n::Int
    hypothesized::Float64
    statistic::Float64
    w_plus::Float64
    p_two::Float64
    p_greater::Float64
    p_less::Float64
    method::Symbol
end

function signed_rank_test(values::AbstractVector; mu0::Real = 0)
    x = _finite(values)
    d = Float64[v - mu0 for v in x if v != mu0]
    n = length(d)
    n >= 1 || throw(ArgumentError("The signed-rank test needs at least one value different from $mu0."))
    r = _midranks(abs.(d))
    wplus = sum(r[i] for i in 1:n if d[i] > 0; init = 0.0)
    t = HypothesisTests.SignedRankTest(d)
    return SignedRankResult(n = n, hypothesized = Float64(mu0), statistic = wplus - n * (n + 1) / 4,
                            w_plus = wplus,
                            p_two = HypothesisTests.pvalue(t; tail = :both),
                            p_greater = HypothesisTests.pvalue(t; tail = :right),
                            p_less = HypothesisTests.pvalue(t; tail = :left),
                            method = t isa HypothesisTests.ExactSignedRankTest ? :exact : :approximate)
end

"""
    StdDevTestResult / test_std_dev(values; sigma0)

The reference "Test Std Dev": χ² = (n−1)s²/σ₀² on n−1 df with the two-sided
p-value `2·min(cdf, 1−cdf)` and the two one-sided p-values.
"""
Base.@kwdef struct StdDevTestResult
    n::Int
    hypothesized::Float64
    estimate::Float64
    df::Int
    statistic::Float64
    p_two::Float64
    p_greater::Float64
    p_less::Float64
end

function test_std_dev(values::AbstractVector; sigma0::Real)
    sigma0 > 0 || throw(ArgumentError("sigma0 must be positive, got $sigma0."))
    x = _finite(values)
    n = length(x)
    n >= 2 || throw(ArgumentError("Test Std Dev needs at least 2 values, got $n."))
    s = std(x)
    stat = (n - 1) * s^2 / sigma0^2
    p2, pg, pl = _skewed_tails(stat, Distributions.Chisq(n - 1))
    return StdDevTestResult(n = n, hypothesized = Float64(sigma0), estimate = s, df = n - 1,
                            statistic = stat, p_two = p2, p_greater = pg, p_less = pl)
end

"""
    ProbabilitiesTestResult / test_probabilities(counts; probs = uniform)

The reference "Test Probabilities": likelihood-ratio and Pearson χ² of
observed level counts against hypothesized probabilities (df = k−1); for two
levels the exact binomial p-values of the first level are added.
"""
Base.@kwdef struct ProbabilitiesTestResult
    n::Int
    counts::Vector{Int}
    probs::Vector{Float64}
    expected::Vector{Float64}
    df::Int
    lr_chisq::Float64
    p_lr::Float64
    pearson_chisq::Float64
    p_pearson::Float64
    exact_p_two::Float64
    exact_p_greater::Float64
    exact_p_less::Float64
end

function test_probabilities(counts::AbstractVector{<:Integer};
                            probs::AbstractVector{<:Real} = fill(1 / length(counts), length(counts)))
    k = length(counts)
    k >= 2 || throw(ArgumentError("Test Probabilities needs at least two levels."))
    length(probs) == k || throw(ArgumentError("probs must have one entry per level."))
    all(>=(0), counts) || throw(ArgumentError("Counts must be non-negative."))
    all(p -> 0 < p < 1, probs) || throw(ArgumentError("Each probability must lie strictly in (0, 1)."))
    isapprox(sum(probs), 1.0; atol = 1e-8) || throw(ArgumentError("Probabilities must sum to 1."))
    n = sum(counts)
    n > 0 || throw(ArgumentError("Counts are all zero."))
    E = n .* Float64.(probs)
    O = Float64.(counts)
    lr = 2 * sum(O[i] > 0 ? O[i] * log(O[i] / E[i]) : 0.0 for i in 1:k)
    pearson = sum((O .- E) .^ 2 ./ E)
    d = Distributions.Chisq(k - 1)
    e2 = eg = el = NaN
    if k == 2
        t = HypothesisTests.BinomialTest(Int(counts[1]), n, Float64(probs[1]))
        e2 = HypothesisTests.pvalue(t; tail = :both)
        eg = HypothesisTests.pvalue(t; tail = :right)
        el = HypothesisTests.pvalue(t; tail = :left)
    end
    return ProbabilitiesTestResult(n = n, counts = Int.(counts), probs = Float64.(probs),
                                   expected = E, df = k - 1, lr_chisq = lr,
                                   p_lr = Distributions.ccdf(d, lr), pearson_chisq = pearson,
                                   p_pearson = Distributions.ccdf(d, pearson),
                                   exact_p_two = e2, exact_p_greater = eg, exact_p_less = el)
end

"""
    ProportionTestResult / test_proportion(successes, n; p0, level = 0.95, method = :z, interval = :wald)

One-sample proportion: the z test with the hypothesized-value standard error
`√(p₀(1−p₀)/n)` (Observed) or the exact binomial test (`method = :exact`);
Wald or exact (Clopper-Pearson, from Beta quantiles ≡ the reference's F
quantiles) confidence limits.
"""
Base.@kwdef struct ProportionTestResult
    method::Symbol
    n::Int
    successes::Int
    estimate::Float64
    hypothesized::Float64
    se::Float64
    statistic::Float64
    p_two::Float64
    p_greater::Float64
    p_less::Float64
    level::Float64
    interval::Symbol
    ci_low::Float64
    ci_high::Float64
end

function proportion_interval(successes::Integer, n::Integer; level::Real = 0.95, method::Symbol = :wald)
    level = _check_level(level)
    (n > 0 && 0 <= successes <= n) || throw(ArgumentError("Need 0 ≤ successes ≤ n with n > 0."))
    p = successes / n
    α = 1 - level
    if method === :wald
        z = Distributions.quantile(Distributions.Normal(), 1 - α / 2)
        h = z * sqrt(p * (1 - p) / n)
        return (p - h, p + h)
    elseif method === :exact
        lo = successes == 0 ? 0.0 :
             Distributions.quantile(Distributions.Beta(successes, n - successes + 1), α / 2)
        hi = successes == n ? 1.0 :
             Distributions.quantile(Distributions.Beta(successes + 1, n - successes), 1 - α / 2)
        return (lo, hi)
    end
    throw(ArgumentError("interval method must be :wald or :exact, got :$method."))
end

function test_proportion(successes::Integer, n::Integer; p0::Real, level::Real = 0.95,
                         method::Symbol = :z, interval::Symbol = :wald)
    level = _check_level(level)
    (n > 0 && 0 <= successes <= n) || throw(ArgumentError("Need 0 ≤ successes ≤ n with n > 0."))
    0 < p0 < 1 || throw(ArgumentError("p0 must lie strictly in (0, 1), got $p0."))
    p = successes / n
    se = sqrt(p0 * (1 - p0) / n)
    stat = (p - p0) / se
    if method === :z
        p2, pg, pl = _symmetric_tails(stat, Distributions.Normal())
    elseif method === :exact
        t = HypothesisTests.BinomialTest(Int(successes), Int(n), Float64(p0))
        p2 = HypothesisTests.pvalue(t; tail = :both)
        pg = HypothesisTests.pvalue(t; tail = :right)
        pl = HypothesisTests.pvalue(t; tail = :left)
        interval = :exact
    else
        throw(ArgumentError("method must be :z or :exact, got :$method."))
    end
    lo, hi = proportion_interval(successes, n; level = level, method = interval)
    return ProportionTestResult(method = method, n = Int(n), successes = Int(successes),
                                estimate = p, hypothesized = Float64(p0), se = se,
                                statistic = stat, p_two = p2, p_greater = pg, p_less = pl,
                                level = level, interval = interval, ci_low = lo, ci_high = hi)
end

# Two samples ------------------------------------------------------------------

"""
    TwoSampleMeansResult / two_sample_means(x, y; pooled = true, hyp = 0, sigma = nothing, level = 0.95)

Difference of two means, reported as sample 2 − sample 1 (`y − x`): the
pooled-variance t (df n₁+n₂−2), the Welch t (Satterthwaite df), or z with
known sigmas `sigma = (σ₁, σ₂)` — formulas Observed in the reference
calculator. `se` is the reference's "Std Err Dif"; limits are the "Lower /
Upper CL Dif".
"""
Base.@kwdef struct TwoSampleMeansResult
    method::Symbol
    n1::Int
    n2::Int
    mean1::Float64
    mean2::Float64
    std1::Float64
    std2::Float64
    pooled_std::Float64
    difference::Float64
    hypothesized::Float64
    se::Float64
    df::Float64
    statistic::Float64
    p_two::Float64
    p_greater::Float64
    p_less::Float64
    level::Float64
    ci_low::Float64
    ci_high::Float64
end

function two_sample_means(x::AbstractVector, y::AbstractVector; pooled::Bool = true,
                          hyp::Real = 0, sigma = nothing, level::Real = 0.95)
    level = _check_level(level)
    a = _finite(x); b = _finite(y)
    n1, n2 = length(a), length(b)
    (n1 >= 2 && n2 >= 2) || throw(ArgumentError("Each sample needs at least 2 values."))
    m1, m2 = mean(a), mean(b)
    s1, s2 = std(a), std(b)
    diff = m2 - m1
    sp = sqrt(((n1 - 1) * s1^2 + (n2 - 1) * s2^2) / (n1 + n2 - 2))
    if sigma !== nothing
        length(sigma) == 2 || throw(ArgumentError("sigma must give (σ₁, σ₂)."))
        all(>(0), sigma) || throw(ArgumentError("sigmas must be positive."))
        se = sqrt(sigma[1]^2 / n1 + sigma[2]^2 / n2)
        d = Distributions.Normal(); df = NaN; method = :z
        stat = (diff - hyp) / se
        p2, pg, pl = _symmetric_tails(stat, d)
        q = Distributions.quantile(d, 1 - (1 - level) / 2)
        ci_low, ci_high = diff - q * se, diff + q * se
    else
        ht = pooled ? HypothesisTests.EqualVarianceTTest(b, a, Float64(hyp)) :
                      HypothesisTests.UnequalVarianceTTest(b, a, Float64(hyp))
        method = pooled ? :pooled_t : :welch_t
        se = Float64(ht.stderr)
        df = Float64(ht.df)
        stat = Float64(ht.t)
        p2 = HypothesisTests.pvalue(ht; tail = :both)
        pg = HypothesisTests.pvalue(ht; tail = :right)
        pl = HypothesisTests.pvalue(ht; tail = :left)
        ci_lo, ci_hi = HypothesisTests.confint(ht; level = level)
        ci_low, ci_high = Float64(ci_lo), Float64(ci_hi)
    end
    return TwoSampleMeansResult(method = method, n1 = n1, n2 = n2, mean1 = m1, mean2 = m2,
                                std1 = s1, std2 = s2, pooled_std = sp, difference = diff,
                                hypothesized = Float64(hyp), se = se, df = df, statistic = stat,
                                p_two = p2, p_greater = pg, p_less = pl, level = level,
                                ci_low = ci_low, ci_high = ci_high)
end

two_sample_means(dt::DataTable, y, x; kw...) = begin
    levels, groups = group_values(dt, y, x)
    length(groups) == 2 || throw(ArgumentError("$x has $(length(groups)) levels; the two-sample test needs exactly 2."))
    two_sample_means(groups[1], groups[2]; kw...)
end

"""
    TwoSampleProportionsResult / two_sample_proportions(x1, n1, x2, n2; pooled = true, hyp = 0, level = 0.95)

Difference of two proportions (sample 2 − sample 1) with the pooled or
unpooled standard error for the z test (Observed options) and unpooled Wald
limits.
"""
Base.@kwdef struct TwoSampleProportionsResult
    n1::Int
    n2::Int
    successes1::Int
    successes2::Int
    p1::Float64
    p2::Float64
    pooled_p::Float64
    difference::Float64
    hypothesized::Float64
    pooled::Bool
    se::Float64
    statistic::Float64
    p_two::Float64
    p_greater::Float64
    p_less::Float64
    level::Float64
    ci_low::Float64
    ci_high::Float64
end

function two_sample_proportions(x1::Integer, n1::Integer, x2::Integer, n2::Integer;
                                pooled::Bool = true, hyp::Real = 0, level::Real = 0.95)
    level = _check_level(level)
    (n1 > 0 && n2 > 0 && 0 <= x1 <= n1 && 0 <= x2 <= n2) ||
        throw(ArgumentError("Need 0 ≤ successes ≤ n for both samples."))
    p1, p2 = x1 / n1, x2 / n2
    pbar = (x1 + x2) / (n1 + n2)
    se_pooled = sqrt(pbar * (1 - pbar) * (1 / n1 + 1 / n2))
    se_unpooled = sqrt(p1 * (1 - p1) / n1 + p2 * (1 - p2) / n2)
    se = pooled ? se_pooled : se_unpooled
    se > 0 || throw(ArgumentError("The standard error is zero; the proportions are degenerate."))
    stat = (p2 - p1 - hyp) / se
    pt, pg, pl = _symmetric_tails(stat, Distributions.Normal())
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    return TwoSampleProportionsResult(n1 = Int(n1), n2 = Int(n2), successes1 = Int(x1),
                                      successes2 = Int(x2), p1 = p1, p2 = p2, pooled_p = pbar,
                                      difference = p2 - p1, hypothesized = Float64(hyp),
                                      pooled = pooled, se = se, statistic = stat, p_two = pt,
                                      p_greater = pg, p_less = pl, level = level,
                                      ci_low = p2 - p1 - z * se_unpooled,
                                      ci_high = p2 - p1 + z * se_unpooled)
end

"""
    TwoSampleVariancesResult / two_sample_variances(x, y; hyp_ratio = 1, level = 0.95)

F test of the variance ratio var₂/var₁ against `hyp_ratio` on (n₂−1, n₁−1)
df with the two-sided p-value `2·min(cdf, 1−cdf)` (Observed), and the
reference calculator's confidence limits for the ratio.
"""
Base.@kwdef struct TwoSampleVariancesResult
    n1::Int
    n2::Int
    var1::Float64
    var2::Float64
    ratio::Float64
    hypothesized::Float64
    statistic::Float64
    df_num::Int
    df_den::Int
    p_two::Float64
    p_greater::Float64
    p_less::Float64
    level::Float64
    ci_low::Float64
    ci_high::Float64
end

function two_sample_variances(x::AbstractVector, y::AbstractVector; hyp_ratio::Real = 1,
                              level::Real = 0.95)
    level = _check_level(level)
    hyp_ratio > 0 || throw(ArgumentError("hyp_ratio must be positive."))
    a = _finite(x); b = _finite(y)
    n1, n2 = length(a), length(b)
    (n1 >= 2 && n2 >= 2) || throw(ArgumentError("Each sample needs at least 2 values."))
    v1, v2 = Statistics.var(a), Statistics.var(b)
    v1 > 0 || throw(ArgumentError("Sample 1 has zero variance."))
    ratio = v2 / v1
    if hyp_ratio == 1
        hf = HypothesisTests.VarianceFTest(b, a)
        F = Float64(hf.F)
        p2 = Float64(HypothesisTests.pvalue(hf; tail = :both))
        pg = Float64(HypothesisTests.pvalue(hf; tail = :right))
        pl = Float64(HypothesisTests.pvalue(hf; tail = :left))
        d = Distributions.FDist(hf.df_x, hf.df_y)
    else
        F = ratio / hyp_ratio
        d = Distributions.FDist(n2 - 1, n1 - 1)
        p2, pg, pl = _skewed_tails(F, d)
    end
    α = 1 - level
    return TwoSampleVariancesResult(n1 = n1, n2 = n2, var1 = v1, var2 = v2, ratio = ratio,
                                    hypothesized = Float64(hyp_ratio), statistic = F,
                                    df_num = n2 - 1, df_den = n1 - 1, p_two = p2, p_greater = pg,
                                    p_less = pl, level = level,
                                    ci_low = ratio / Distributions.quantile(d, 1 - α / 2),
                                    ci_high = ratio / Distributions.quantile(d, α / 2))
end

# One-way: unequal variances, Welch ANOVA ---------------------------------------

function _oneway_f(groups::Vector{Vector{Float64}})
    k = length(groups)
    N = sum(length, groups)
    allv = vcat(groups...)
    gm = mean(allv)
    ssb = sum(length(g) * (mean(g) - gm)^2 for g in groups)
    ssw = sum(sum((v - mean(g))^2 for v in g; init = 0.0) for g in groups)
    df1, df2 = k - 1, N - k
    (df2 > 0 && ssw > 0) || return (NaN, df1, df2, NaN)
    F = (ssb / df1) / (ssw / df2)
    return (F, df1, df2, Distributions.ccdf(Distributions.FDist(df1, df2), F))
end

"""
    VarianceTestRow

One row of the reference "Tests that the Variances are Equal" table: test
name, F ratio (Bartlett's χ²/(k−1), with `df_den` NaN), numerator and
denominator df, p-value.
"""
Base.@kwdef struct VarianceTestRow
    name::String
    statistic::Float64
    df_num::Int
    df_den::Float64
    pvalue::Float64
end

"""
    UnequalVariancesResult / unequal_variances(groups)

The reference Oneway "Unequal Variances" report: per-level N, Std Dev, Mean
Abs Dif to Mean, Mean Abs Dif to Median; the O'Brien[.5], Brown-Forsythe,
Levene and Bartlett tests (plus the two-sided F test when there are two
levels); and the Welch ANOVA that allows unequal variances.
"""
Base.@kwdef struct UnequalVariancesResult
    n::Vector{Int}
    std::Vector{Float64}
    mean_abs_dif_mean::Vector{Float64}
    mean_abs_dif_median::Vector{Float64}
    tests::Vector{VarianceTestRow}
    welch_f::Float64
    welch_df_num::Float64
    welch_df_den::Float64
    welch_p::Float64
end

function unequal_variances(groups)
    gs = _groups(groups)
    all(g -> length(g) >= 2, gs) || throw(ArgumentError("Every level needs at least 2 values."))
    k = length(gs)
    ns = length.(gs)
    sds = std.(gs)
    means = mean.(gs)
    meds = Float64[quantile_ref(sort(g), 0.5) for g in gs]
    madm = Float64[mean(abs.(g .- means[i])) for (i, g) in enumerate(gs)]
    madmed = Float64[mean(abs.(g .- meds[i])) for (i, g) in enumerate(gs)]
    rows = VarianceTestRow[]
    # O'Brien[.5]
    w = 0.5
    ob = [begin
              n = ns[i]; m = means[i]; v = sds[i]^2
              n >= 3 ? Float64[((w + n - 2) * n * (x - m)^2 - w * (n - 1) * v) / ((n - 1) * (n - 2)) for x in g] :
                       fill(NaN, n)
          end for (i, g) in enumerate(gs)]
    if all(v -> all(isfinite, v), ob)
        F, d1, d2, p = _oneway_f(ob)
        push!(rows, VarianceTestRow(name = "O'Brien[.5]", statistic = F, df_num = d1, df_den = d2, pvalue = p))
    end
    bf = HypothesisTests.BrownForsytheTest(gs...)
    push!(rows, VarianceTestRow(name = "Brown-Forsythe",
                                statistic = Float64(HypothesisTests.teststatistic(bf)),
                                df_num = Float64(bf.DFt), df_den = Float64(bf.DFe),
                                pvalue = Float64(HypothesisTests.pvalue(bf))))
    lev = HypothesisTests.LeveneTest(gs...)
    push!(rows, VarianceTestRow(name = "Levene",
                                statistic = Float64(HypothesisTests.teststatistic(lev)),
                                df_num = Float64(lev.DFt), df_den = Float64(lev.DFe),
                                pvalue = Float64(HypothesisTests.pvalue(lev))))
    # Bartlett
    N = sum(ns)
    sp2 = sum((ns[i] - 1) * sds[i]^2 for i in 1:k) / (N - k)
    if all(>(0), sds)
        T = (N - k) * log(sp2) - sum((ns[i] - 1) * log(sds[i]^2) for i in 1:k)
        C = 1 + (sum(1 / (ns[i] - 1) for i in 1:k) - 1 / (N - k)) / (3 * (k - 1))
        chi = T / C
        push!(rows, VarianceTestRow(name = "Bartlett", statistic = chi / (k - 1), df_num = k - 1,
                                    df_den = NaN, pvalue = Distributions.ccdf(Distributions.Chisq(k - 1), chi)))
    end
    if k == 2 && sds[1] > 0
        Fr = sds[2]^2 / sds[1]^2
        p2, _, _ = _skewed_tails(Fr, Distributions.FDist(ns[2] - 1, ns[1] - 1))
        push!(rows, VarianceTestRow(name = "F Test 2-sided", statistic = Fr, df_num = ns[2] - 1,
                                    df_den = ns[1] - 1, pvalue = p2))
    end
    # Welch ANOVA
    wts = Float64[ns[i] / sds[i]^2 for i in 1:k]
    W = sum(wts)
    mw = sum(wts .* means) / W
    lam = sum((1 - wts[i] / W)^2 / (ns[i] - 1) for i in 1:k)
    wf = (sum(wts[i] * (means[i] - mw)^2 for i in 1:k) / (k - 1)) /
         (1 + 2 * (k - 2) / (k^2 - 1) * lam)
    wdf2 = (k^2 - 1) / (3 * lam)
    wp = Distributions.ccdf(Distributions.FDist(k - 1, wdf2), wf)
    return UnequalVariancesResult(n = ns, std = sds, mean_abs_dif_mean = madm,
                                  mean_abs_dif_median = madmed, tests = rows, welch_f = wf,
                                  welch_df_num = k - 1.0, welch_df_den = wdf2, welch_p = wp)
end

unequal_variances(dt::DataTable, y, x) = unequal_variances(group_values(dt, y, x)[2])

# Rank-score tests ---------------------------------------------------------------

"""
    RankTestResult / rank_scores_test(groups; scores = :wilcoxon)

The reference nonparametric Oneway tests — Wilcoxon / Kruskal-Wallis
(`:wilcoxon`, mid-rank scores), Median (`:median`) and Van der Waerden
(`:van_der_waerden`, normal scores) — with the Score Sum table (Score Sum,
Expected Score, Score Mean, (Mean−Mean0)/Std0), the two-sample normal
approximation `S`, `Z` (continuity-corrected) and `Prob>|Z|` when there are
two levels, the one-way χ² approximation (k−1 df, ties-corrected), and the
Hodges-Lehmann shift estimate for the two-sample Wilcoxon case.
"""
Base.@kwdef struct RankTestResult
    scores::Symbol
    label::String
    n::Vector{Int}
    score_sum::Vector{Float64}
    expected_score::Vector{Float64}
    score_mean::Vector{Float64}
    standardized::Vector{Float64}
    s::Float64
    z::Float64
    p_z::Float64
    chisq::Float64
    df::Int
    p_chisq::Float64
    hodges_lehmann::Float64
end

const _SCORE_LABELS = Dict(:wilcoxon => "Wilcoxon / Kruskal-Wallis Tests (Rank Sums)",
                           :median => "Median Test (Number of Points Above Median)",
                           :van_der_waerden => "van der Waerden Test (Normal Quantiles)")

function rank_scores_test(groups; scores::Symbol = :wilcoxon)
    haskey(_SCORE_LABELS, scores) || throw(ArgumentError(
        "scores must be :wilcoxon, :median or :van_der_waerden, got :$scores."))
    gs = _groups(groups)
    k = length(gs)
    ns = length.(gs)
    allv = vcat(gs...)
    N = length(allv)
    N >= 3 || throw(ArgumentError("The rank tests need at least 3 values in total."))
    r = _midranks(allv)
    a = if scores === :wilcoxon
        r
    elseif scores === :median
        mid = (N + 1) / 2
        Float64[ri > mid ? 1.0 : ri == mid ? 0.5 : 0.0 for ri in r]
    else
        Float64[_Φinv(ri / (N + 1)) for ri in r]
    end
    abar = mean(a)
    va = sum((a .- abar) .^ 2) / (N - 1)
    va > 0 || throw(ArgumentError("All values are tied; the rank tests are undefined."))
    S = zeros(k); E = zeros(k); SM = zeros(k); STD = zeros(k)
    idx = 1
    for i in 1:k
        rng = idx:(idx + ns[i] - 1)
        S[i] = sum(a[rng]); E[i] = ns[i] * abar; SM[i] = S[i] / ns[i]
        std0 = sqrt(va * (N - ns[i]) / (ns[i] * N))
        STD[i] = std0 > 0 ? (SM[i] - abar) / std0 : NaN
        idx += ns[i]
    end
    chi = sum((S[i] - E[i])^2 / ns[i] for i in 1:k) / va
    pchi = Distributions.ccdf(Distributions.Chisq(k - 1), chi)
    s = z = pz = hl = NaN
    if k == 2
        s = S[1]
        varS = va * ns[1] * ns[2] / N
        dev = s - E[1]
        corr = dev > 0.5 ? -0.5 : dev < -0.5 ? 0.5 : -dev
        z = (dev + corr) / sqrt(varS)
        pz = min(1.0, 2 * Distributions.ccdf(Distributions.Normal(), abs(z)))
        if scores === :wilcoxon
            hl = Statistics.median([y - x for x in gs[1] for y in gs[2]])
        end
    end
    return RankTestResult(scores = scores, label = _SCORE_LABELS[scores], n = ns, score_sum = S,
                          expected_score = E, score_mean = SM, standardized = STD, s = s, z = z,
                          p_z = pz, chisq = chi, df = k - 1, p_chisq = pchi, hodges_lehmann = hl)
end

rank_scores_test(dt::DataTable, y, x; kw...) = rank_scores_test(group_values(dt, y, x)[2]; kw...)

# Equivalence test (TOST) ----------------------------------------------------------

"""
    EquivalenceResult / equivalence_test(x, y; delta, alpha = 0.05, pooled = true)

The reference Oneway "Equivalence Test": two one-sided t tests that the
difference (sample 2 − sample 1) lies within ± `delta` (the "Practical
Difference"); equivalence is declared when the larger p-value is below
`alpha`. The confidence interval has level 1 − 2α.
"""
Base.@kwdef struct EquivalenceResult
    delta::Float64
    difference::Float64
    se::Float64
    df::Float64
    t_lower::Float64
    p_lower::Float64
    t_upper::Float64
    p_upper::Float64
    p_max::Float64
    equivalent::Bool
    alpha::Float64
    ci_low::Float64
    ci_high::Float64
    pooled::Bool
end

function equivalence_test(x::AbstractVector, y::AbstractVector; delta::Real, alpha::Real = 0.05,
                          pooled::Bool = true)
    delta > 0 || throw(ArgumentError("delta (the practical difference) must be positive."))
    0 < alpha < 0.5 || throw(ArgumentError("alpha must lie in (0, 0.5), got $alpha."))
    r = two_sample_means(x, y; pooled = pooled, level = 1 - 2alpha)
    d = Distributions.TDist(r.df)
    tl = (r.difference + delta) / r.se
    tu = (r.difference - delta) / r.se
    pl = Distributions.ccdf(d, tl)
    pu = Distributions.cdf(d, tu)
    pm = max(pl, pu)
    return EquivalenceResult(delta = Float64(delta), difference = r.difference, se = r.se, df = r.df,
                             t_lower = tl, p_lower = pl, t_upper = tu, p_upper = pu, p_max = pm,
                             equivalent = pm < alpha, alpha = Float64(alpha),
                             ci_low = r.ci_low, ci_high = r.ci_high, pooled = pooled)
end

equivalence_test(dt::DataTable, y, x; kw...) = begin
    levels, groups = group_values(dt, y, x)
    length(groups) == 2 || throw(ArgumentError("$x has $(length(groups)) levels; the equivalence test needs exactly 2."))
    equivalence_test(groups[1], groups[2]; kw...)
end

# Matched pairs --------------------------------------------------------------------

"""
    MatchedPairsResult / matched_pairs(x, y; level = 0.95)

The reference Matched Pairs report on the paired differences `y − x`: mean
difference, standard error, limits, N, correlation, t ratio, DF and the three
p-values, with the Wilcoxon signed-rank and sign tests of the differences.
"""
Base.@kwdef struct MatchedPairsResult
    n::Int
    mean1::Float64
    mean2::Float64
    mean_difference::Float64
    std_difference::Float64
    se::Float64
    level::Float64
    ci_low::Float64
    ci_high::Float64
    correlation::Float64
    df::Int
    statistic::Float64
    p_two::Float64
    p_greater::Float64
    p_less::Float64
    signed_rank::SignedRankResult
    sign_positive::Int
    sign_negative::Int
    sign_p_two::Float64
    sign_p_greater::Float64
    sign_p_less::Float64
end

function matched_pairs(x::AbstractVector, y::AbstractVector; level::Real = 0.95)
    level = _check_level(level)
    length(x) == length(y) || throw(ArgumentError("Matched pairs need two columns of equal length."))
    keep = [i for i in eachindex(x) if x[i] isa Real && y[i] isa Real && isfinite(x[i]) && isfinite(y[i])]
    n = length(keep)
    n >= 2 || throw(ArgumentError("Matched Pairs needs at least 2 complete pairs, got $n."))
    a = Float64[x[i] for i in keep]; b = Float64[y[i] for i in keep]
    d = b .- a
    md = mean(d); sd = std(d); se = sd / sqrt(n)
    t = se > 0 ? md / se : NaN
    dist = Distributions.TDist(n - 1)
    p2, pg, pl = se > 0 ? _symmetric_tails(t, dist) : (NaN, NaN, NaN)
    q = Distributions.quantile(dist, 1 - (1 - level) / 2)
    sr = any(!=(0), d) ? signed_rank_test(d) :
         SignedRankResult(n = 0, hypothesized = 0.0, statistic = NaN, w_plus = NaN, p_two = NaN,
                          p_greater = NaN, p_less = NaN, method = :none)
    npos = count(>(0), d); nneg = count(<(0), d); nnz = npos + nneg
    if nnz > 0
        bt = Distributions.Binomial(nnz, 0.5)
        spg = Distributions.ccdf(bt, npos - 1)         # P(X ≥ npos)
        spl = Distributions.cdf(bt, npos)              # P(X ≤ npos)
        sp2 = min(1.0, 2 * min(spg, spl))
    else
        spg = spl = sp2 = NaN
    end
    return MatchedPairsResult(n = n, mean1 = mean(a), mean2 = mean(b), mean_difference = md,
                              std_difference = sd, se = se, level = level, ci_low = md - q * se,
                              ci_high = md + q * se, correlation = n > 2 ? Statistics.cor(a, b) : NaN,
                              df = n - 1, statistic = t, p_two = p2, p_greater = pg, p_less = pl,
                              signed_rank = sr, sign_positive = npos, sign_negative = nneg,
                              sign_p_two = sp2, sign_p_greater = spg, sign_p_less = spl)
end

matched_pairs(dt::DataTable, x, y; kw...) =
    matched_pairs(column(dt, Symbol(x)).data, column(dt, Symbol(y)).data; kw...)

# Contingency ----------------------------------------------------------------------

"""
    ContingencyResult / contingency_tests(table)

The reference Contingency "Tests" report for a matrix of counts: Pearson and
likelihood-ratio χ² with (r−1)(c−1) df and expected counts; for a 2×2 table
Fisher's exact left, right and two-tail p-values.
"""
Base.@kwdef struct ContingencyResult
    observed::Matrix{Int}
    expected::Matrix{Float64}
    n::Int
    df::Int
    pearson_chisq::Float64
    p_pearson::Float64
    lr_chisq::Float64
    p_lr::Float64
    fisher_left::Float64
    fisher_right::Float64
    fisher_two::Float64
end

function contingency_tests(table::AbstractMatrix{<:Integer})
    O = Matrix{Int}(table)
    r, c = size(O)
    (r >= 2 && c >= 2) || throw(ArgumentError("A contingency table needs at least 2 rows and 2 columns."))
    all(>=(0), O) || throw(ArgumentError("Counts must be non-negative."))
    n = sum(O)
    n > 0 || throw(ArgumentError("The table is empty."))
    rs = sum(O; dims = 2); cs = sum(O; dims = 1)
    (all(>(0), rs) && all(>(0), cs)) || throw(ArgumentError("Every row and column needs a non-zero total."))
    ct = HypothesisTests.ChisqTest(O)
    E = Matrix{Float64}(ct.expected)
    pearson = Float64(ct.stat)
    p_pearson = Float64(HypothesisTests.pvalue(ct))
    lr = 2 * sum(O[i, j] > 0 ? O[i, j] * log(O[i, j] / E[i, j]) : 0.0 for i in 1:r, j in 1:c)
    df = Int(ct.df)
    d = Distributions.Chisq(df)
    fl = fr = f2 = NaN
    if r == 2 && c == 2
        ft = HypothesisTests.FisherExactTest(O[1, 1], O[1, 2], O[2, 1], O[2, 2])
        fl = HypothesisTests.pvalue(ft; tail = :left)
        fr = HypothesisTests.pvalue(ft; tail = :right)
        f2 = HypothesisTests.pvalue(ft; tail = :both)
    end
    return ContingencyResult(observed = O, expected = E, n = n, df = df, pearson_chisq = pearson,
                             p_pearson = p_pearson, lr_chisq = lr,
                             p_lr = Distributions.ccdf(d, lr), fisher_left = fl, fisher_right = fr,
                             fisher_two = f2)
end
