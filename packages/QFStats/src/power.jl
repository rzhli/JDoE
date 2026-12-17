# ---------------------------------------------------------------------------
# Power, sample size and margin of error (P2 item 7)
#
# Reference calculators (Observed titles): Power for One Sample Mean, Two
# Independent Sample Means, Two Correlated Sample Means, One / Two Sample
# Proportions, One / Two Sample Variances, One / Two Sample Equivalence,
# One / Two Sample Counts Per Unit, ANOVA; Margin of Error for One Sample
# Mean / Proportion and Two Independent Sample Means; Sample Size for
# Confidence Intervals; Sigma Quality Level. Formulas Observed in
# `Resources/Builtins/Power_*.jsl`, `CIWidth_*`, `Margin_of_Error_*`,
# `Sigma_Quality_Level.jsl` and `Samples/Scripts/Calculators/
# SampleSizeForConfidenceIntervals.jsl`: equivalence power as the difference
# of two one-sided normal (or noncentral t) probabilities with
# qL = (δ − lower)/se, qU = (δ − upper)/se; paired means with
# se = √(σ₁² + σ₂² − 2ρσ₁σ₂)/√n; ANOVA with the noncentral F; one-sample
# counts by the exact Poisson test with critical values from the null;
# two-sample counts by the W3 normal approximation on the log ratio with
# σ = √(1/(n₁λ₁) + 1/(n₂λ₂)); CI sample sizes n = (zσ/E)² and z²p(1−p)/E²;
# Poisson CI width from chi-square quantiles; sigma quality level
# Φ⁻¹(1 − defects/n) + 1.5. Means, proportions and variances use the
# standard noncentral t / normal / chi-square / F forms (Inferred).
# ---------------------------------------------------------------------------

"""
    PowerResult

`power` at the given sample size(s) for one calculator; `method` names the
distribution used (`:t`, `:z`, `:exact`, `:chisq`, `:f`, `:poisson`,
`:log_ratio`); `details` holds the intermediate quantities (noncentrality,
critical values, …).
"""
Base.@kwdef struct PowerResult
    calculator::String
    power::Float64
    alpha::Float64
    sides::Int
    sample_size::Vector{Int}
    method::Symbol
    details::Dict{Symbol,Float64} = Dict{Symbol,Float64}()
end

function _check_alpha_sides(alpha, sides)
    0 < alpha < 1 || throw(ArgumentError("alpha must lie in (0, 1), got $alpha."))
    sides in (1, 2) || throw(ArgumentError("sides must be 1 or 2."))
    return nothing
end

# power of a t (or z) statistic with noncentrality ncp against |T| > crit (two-sided) or T > crit
function _tz_power(ncp::Float64, ν::Real, alpha::Float64, sides::Int, method::Symbol)
    if method === :z
        d = Distributions.Normal()
        if sides == 2
            z = Distributions.quantile(d, 1 - alpha / 2)
            return Distributions.cdf(d, ncp - z) + Distributions.cdf(d, -ncp - z), z
        end
        z = Distributions.quantile(d, 1 - alpha)
        return Distributions.cdf(d, ncp - z), z
    end
    method === :t || throw(ArgumentError("method must be :t or :z."))
    ν >= 1 || throw(ArgumentError("The t test needs at least 2 observations."))
    if sides == 2
        c = Distributions.quantile(Distributions.TDist(ν), 1 - alpha / 2)
        nt = Distributions.NoncentralT(ν, ncp)
        return Distributions.ccdf(nt, c) + Distributions.cdf(nt, -c), c
    end
    c = Distributions.quantile(Distributions.TDist(ν), 1 - alpha)
    return Distributions.ccdf(Distributions.NoncentralT(ν, ncp), c), c
end

# Means -------------------------------------------------------------------------------------

"""
    power_one_mean(n; delta, sigma, alpha = 0.05, sides = 2, method = :t)

Power of the one-sample t (or z) test to detect a mean difference `delta`
with standard deviation `sigma`.
"""
function power_one_mean(n::Integer; delta::Real, sigma::Real, alpha::Real = 0.05, sides::Integer = 2, method::Symbol = :t)
    _check_alpha_sides(alpha, sides)
    (n >= 2 && sigma > 0) || throw(ArgumentError("n must be at least 2 and sigma positive."))
    ncp = abs(delta) * sqrt(n) / sigma
    p, c = _tz_power(ncp, n - 1, Float64(alpha), Int(sides), method)
    return PowerResult(calculator = "Power for One Sample Mean", power = p, alpha = Float64(alpha), sides = Int(sides),
                       sample_size = [Int(n)], method = method, details = Dict(:noncentrality => ncp, :critical => c))
end

function _welch_df(s1, n1, s2, n2)
    a = s1^2 / n1; b = s2^2 / n2
    return (a + b)^2 / (a^2 / (n1 - 1) + b^2 / (n2 - 1))
end

"""
    power_two_means(n1, n2; delta, sigma1, sigma2 = sigma1, alpha = 0.05, sides = 2, method = :t)

Power of the two-sample t (or z) test for a difference `delta`; pooled
degrees of freedom when the standard deviations are equal, Satterthwaite
otherwise.
"""
function power_two_means(n1::Integer, n2::Integer; delta::Real, sigma1::Real, sigma2::Real = sigma1,
                         alpha::Real = 0.05, sides::Integer = 2, method::Symbol = :t)
    _check_alpha_sides(alpha, sides)
    (n1 >= 2 && n2 >= 2 && sigma1 > 0 && sigma2 > 0) || throw(ArgumentError("Each group needs n ≥ 2 and positive sigma."))
    se = sqrt(sigma1^2 / n1 + sigma2^2 / n2)
    ν = sigma1 == sigma2 ? n1 + n2 - 2 : _welch_df(sigma1, n1, sigma2, n2)
    ncp = abs(delta) / se
    p, c = _tz_power(ncp, ν, Float64(alpha), Int(sides), method)
    return PowerResult(calculator = "Power for Two Independent Sample Means", power = p, alpha = Float64(alpha),
                       sides = Int(sides), sample_size = [Int(n1), Int(n2)], method = method,
                       details = Dict(:noncentrality => ncp, :critical => c, :df => Float64(ν), :se => se))
end

"""
    power_paired_means(n; delta, sigma1, sigma2 = sigma1, rho = 0, alpha = 0.05, sides = 2, method = :t)

Power for two correlated (paired) samples (Observed):
se = √(σ₁² + σ₂² − 2ρσ₁σ₂)/√n, t with n − 1 df.
"""
function power_paired_means(n::Integer; delta::Real, sigma1::Real, sigma2::Real = sigma1, rho::Real = 0,
                            alpha::Real = 0.05, sides::Integer = 2, method::Symbol = :t)
    _check_alpha_sides(alpha, sides)
    (n >= 2 && sigma1 > 0 && sigma2 > 0 && -1 <= rho <= 1) || throw(ArgumentError("Need n ≥ 2, positive sigmas and |rho| ≤ 1."))
    sd = sqrt(sigma1^2 + sigma2^2 - 2 * rho * sigma1 * sigma2)
    sd > 0 || throw(ArgumentError("The difference has zero standard deviation."))
    ncp = abs(delta) * sqrt(n) / sd
    p, c = _tz_power(ncp, n - 1, Float64(alpha), Int(sides), method)
    return PowerResult(calculator = "Power for Two Correlated Sample Means", power = p, alpha = Float64(alpha),
                       sides = Int(sides), sample_size = [Int(n)], method = method,
                       details = Dict(:noncentrality => ncp, :critical => c, :sd_difference => sd))
end

# Proportions --------------------------------------------------------------------------------

"""
    power_one_proportion(n; p0, p1, alpha = 0.05, sides = 2, method = :exact)

Power to detect proportion `p1` against `p0`: `:exact` uses the binomial
critical region of the null (each tail at most α/2 for two sides), `:normal`
the normal approximation with the null standard error for the critical value
and the alternative standard error for the power.
"""
function power_one_proportion(n::Integer; p0::Real, p1::Real, alpha::Real = 0.05, sides::Integer = 2, method::Symbol = :exact)
    _check_alpha_sides(alpha, sides)
    (n >= 1 && 0 < p0 < 1 && 0 < p1 < 1) || throw(ArgumentError("Need n ≥ 1 and proportions strictly in (0, 1)."))
    if method === :exact
        b0 = Distributions.Binomial(n, p0)
        b1 = Distributions.Binomial(n, p1)
        a = sides == 2 ? alpha / 2 : alpha
        upper_crit = Distributions.quantile(b0, 1 - a)          # smallest x with P(X ≤ x) ≥ 1 − a
        while upper_crit <= n && Distributions.ccdf(b0, upper_crit - 1) > a
            upper_crit += 1
        end
        lower_crit = Distributions.quantile(b0, a)
        while lower_crit >= 0 && Distributions.cdf(b0, lower_crit) > a
            lower_crit -= 1
        end
        pow = 0.0
        details = Dict{Symbol,Float64}()
        if sides == 2 || p1 > p0
            pow += Distributions.ccdf(b1, upper_crit - 1)       # P(X ≥ upper_crit)
            details[:upper_critical] = upper_crit
        end
        if sides == 2 || p1 < p0
            pow += lower_crit >= 0 ? Distributions.cdf(b1, lower_crit) : 0.0
            details[:lower_critical] = lower_crit
        end
        return PowerResult(calculator = "Power for One Sample Proportion", power = min(pow, 1.0), alpha = Float64(alpha),
                           sides = Int(sides), sample_size = [Int(n)], method = :exact, details = details)
    end
    method === :normal || throw(ArgumentError("method must be :exact or :normal."))
    se0 = sqrt(p0 * (1 - p0) / n)
    se1 = sqrt(p1 * (1 - p1) / n)
    d = Distributions.Normal()
    z = Distributions.quantile(d, sides == 2 ? 1 - alpha / 2 : 1 - alpha)
    diff = abs(p1 - p0)
    pow = Distributions.cdf(d, (diff - z * se0) / se1)
    sides == 2 && (pow += Distributions.cdf(d, (-diff - z * se0) / se1))
    return PowerResult(calculator = "Power for One Sample Proportion", power = min(pow, 1.0), alpha = Float64(alpha),
                       sides = Int(sides), sample_size = [Int(n)], method = :normal,
                       details = Dict(:critical => z, :se_null => se0, :se_alternative => se1))
end

"""
    power_two_proportions(n1, n2; p1, p2, alpha = 0.05, sides = 2)

Normal-approximation power for the difference of two proportions with the
pooled null standard error.
"""
function power_two_proportions(n1::Integer, n2::Integer; p1::Real, p2::Real, alpha::Real = 0.05, sides::Integer = 2)
    _check_alpha_sides(alpha, sides)
    (n1 >= 1 && n2 >= 1 && 0 < p1 < 1 && 0 < p2 < 1) || throw(ArgumentError("Need positive sizes and proportions in (0, 1)."))
    pbar = (n1 * p1 + n2 * p2) / (n1 + n2)
    se0 = sqrt(pbar * (1 - pbar) * (1 / n1 + 1 / n2))
    se1 = sqrt(p1 * (1 - p1) / n1 + p2 * (1 - p2) / n2)
    d = Distributions.Normal()
    z = Distributions.quantile(d, sides == 2 ? 1 - alpha / 2 : 1 - alpha)
    diff = abs(p1 - p2)
    pow = Distributions.cdf(d, (diff - z * se0) / se1)
    sides == 2 && (pow += Distributions.cdf(d, (-diff - z * se0) / se1))
    return PowerResult(calculator = "Power for Two Independent Sample Proportions", power = min(pow, 1.0),
                       alpha = Float64(alpha), sides = Int(sides), sample_size = [Int(n1), Int(n2)], method = :normal,
                       details = Dict(:critical => z, :se_null => se0, :se_alternative => se1))
end

# Variances ----------------------------------------------------------------------------------

"""
    power_one_variance(n; sigma0, sigma1, alpha = 0.05, sides = 2)

Chi-square test of a standard deviation: (n−1)s²/σ₀² is (σ₁²/σ₀²)·χ²ₙ₋₁
under the alternative.
"""
function power_one_variance(n::Integer; sigma0::Real, sigma1::Real, alpha::Real = 0.05, sides::Integer = 2)
    _check_alpha_sides(alpha, sides)
    (n >= 2 && sigma0 > 0 && sigma1 > 0) || throw(ArgumentError("Need n ≥ 2 and positive sigmas."))
    r = (sigma1 / sigma0)^2
    d = Distributions.Chisq(n - 1)
    if sides == 2
        cu = Distributions.quantile(d, 1 - alpha / 2); cl = Distributions.quantile(d, alpha / 2)
        pow = Distributions.ccdf(d, cu / r) + Distributions.cdf(d, cl / r)
    elseif r >= 1
        cu = Distributions.quantile(d, 1 - alpha); cl = NaN
        pow = Distributions.ccdf(d, cu / r)
    else
        cl = Distributions.quantile(d, alpha); cu = NaN
        pow = Distributions.cdf(d, cl / r)
    end
    return PowerResult(calculator = "Power for One Sample Variance", power = pow, alpha = Float64(alpha),
                       sides = Int(sides), sample_size = [Int(n)], method = :chisq,
                       details = Dict(:ratio => r, :upper_critical => cu, :lower_critical => cl))
end

"""
    power_two_variances(n1, n2; ratio, alpha = 0.05, sides = 2)

F test of σ₁²/σ₂² = `ratio` (alternative) against 1.
"""
function power_two_variances(n1::Integer, n2::Integer; ratio::Real, alpha::Real = 0.05, sides::Integer = 2)
    _check_alpha_sides(alpha, sides)
    (n1 >= 2 && n2 >= 2 && ratio > 0) || throw(ArgumentError("Need n ≥ 2 in each group and a positive ratio."))
    d = Distributions.FDist(n1 - 1, n2 - 1)
    if sides == 2
        cu = Distributions.quantile(d, 1 - alpha / 2); cl = Distributions.quantile(d, alpha / 2)
        pow = Distributions.ccdf(d, cu / ratio) + Distributions.cdf(d, cl / ratio)
    elseif ratio >= 1
        cu = Distributions.quantile(d, 1 - alpha); cl = NaN
        pow = Distributions.ccdf(d, cu / ratio)
    else
        cl = Distributions.quantile(d, alpha); cu = NaN
        pow = Distributions.cdf(d, cl / ratio)
    end
    return PowerResult(calculator = "Power for Two Independent Sample Variances", power = pow, alpha = Float64(alpha),
                       sides = Int(sides), sample_size = [Int(n1), Int(n2)], method = :f,
                       details = Dict(:ratio => Float64(ratio), :upper_critical => cu, :lower_critical => cl))
end

# Equivalence --------------------------------------------------------------------------------------

function _equivalence_power(delta, lower, upper, se, ν, alpha, method)
    qL = (delta - lower) / se
    qU = (delta - upper) / se
    if method === :z
        d = Distributions.Normal()
        return Distributions.cdf(d, Distributions.quantile(d, alpha) - qU) -
               Distributions.cdf(d, Distributions.quantile(d, 1 - alpha) - qL)
    end
    method === :t || throw(ArgumentError("method must be :t or :z."))
    t = Distributions.quantile(Distributions.TDist(ν), 1 - alpha)
    return Distributions.cdf(Distributions.NoncentralT(ν, qU), -t) - Distributions.cdf(Distributions.NoncentralT(ν, qL), t)
end

function _one_sided_margin_power(q, ν, alpha, method)
    if method === :z
        d = Distributions.Normal()
        return Distributions.cdf(d, q - Distributions.quantile(d, 1 - alpha))
    end
    t = Distributions.quantile(Distributions.TDist(ν), 1 - alpha)
    return 1 - Distributions.cdf(Distributions.NoncentralT(ν, q), t)
end

"""
    power_equivalence_one_mean(n; delta, sigma, lower = -margin, upper = margin, margin, alpha = 0.05,
                               method = :t, kind = :equivalence)

Power of the one-sample equivalence test (Observed): the probability that
both one-sided tests reject, with qL = (δ − lower)/(σ/√n) and
qU = (δ − upper)/(σ/√n). `kind = :noninferiority` (δ > −margin) and
`:superiority` (δ > margin) give the one-sided versions.
"""
function power_equivalence_one_mean(n::Integer; delta::Real, sigma::Real, margin::Real = NaN, lower::Real = -margin,
                                    upper::Real = margin, alpha::Real = 0.05, method::Symbol = :t, kind::Symbol = :equivalence)
    0 < alpha < 1 || throw(ArgumentError("alpha must lie in (0, 1)."))
    (n >= 2 && sigma > 0) || throw(ArgumentError("Need n ≥ 2 and positive sigma."))
    se = sigma / sqrt(n)
    ν = n - 1
    if kind === :equivalence
        (isfinite(lower) && isfinite(upper) && lower < upper) || throw(ArgumentError("Equivalence needs finite lower < upper limits (or a margin)."))
        pow = max(_equivalence_power(delta, lower, upper, se, ν, alpha, method), 0.0)
    elseif kind === :noninferiority
        isfinite(margin) || throw(ArgumentError("Give a margin."))
        pow = _one_sided_margin_power((delta + margin) / se, ν, alpha, method)
    elseif kind === :superiority
        isfinite(margin) || throw(ArgumentError("Give a margin."))
        pow = _one_sided_margin_power((delta - margin) / se, ν, alpha, method)
    else
        throw(ArgumentError("kind must be :equivalence, :noninferiority or :superiority."))
    end
    return PowerResult(calculator = "Power for One Sample Equivalence of Means", power = pow, alpha = Float64(alpha),
                       sides = 1, sample_size = [Int(n)], method = method, details = Dict(:se => se, :df => Float64(ν)))
end

"""
    power_equivalence_two_means(n1, n2; delta, sigma1, sigma2 = sigma1, margin, lower, upper, alpha = 0.05,
                                method = :t, kind = :equivalence)

Two-sample equivalence (Observed structure) with se = √(σ₁²/n₁ + σ₂²/n₂)
and Satterthwaite degrees of freedom.
"""
function power_equivalence_two_means(n1::Integer, n2::Integer; delta::Real, sigma1::Real, sigma2::Real = sigma1,
                                     margin::Real = NaN, lower::Real = -margin, upper::Real = margin, alpha::Real = 0.05,
                                     method::Symbol = :t, kind::Symbol = :equivalence)
    0 < alpha < 1 || throw(ArgumentError("alpha must lie in (0, 1)."))
    (n1 >= 2 && n2 >= 2 && sigma1 > 0 && sigma2 > 0) || throw(ArgumentError("Need n ≥ 2 per group and positive sigmas."))
    se = sqrt(sigma1^2 / n1 + sigma2^2 / n2)
    ν = sigma1 == sigma2 ? n1 + n2 - 2 : _welch_df(sigma1, n1, sigma2, n2)
    if kind === :equivalence
        (isfinite(lower) && isfinite(upper) && lower < upper) || throw(ArgumentError("Equivalence needs finite lower < upper limits (or a margin)."))
        pow = max(_equivalence_power(delta, lower, upper, se, ν, alpha, method), 0.0)
    elseif kind === :noninferiority
        isfinite(margin) || throw(ArgumentError("Give a margin."))
        pow = _one_sided_margin_power((delta + margin) / se, ν, alpha, method)
    elseif kind === :superiority
        isfinite(margin) || throw(ArgumentError("Give a margin."))
        pow = _one_sided_margin_power((delta - margin) / se, ν, alpha, method)
    else
        throw(ArgumentError("kind must be :equivalence, :noninferiority or :superiority."))
    end
    return PowerResult(calculator = "Power for Two Independent Sample Equivalence", power = pow, alpha = Float64(alpha),
                       sides = 1, sample_size = [Int(n1), Int(n2)], method = method, details = Dict(:se => se, :df => Float64(ν)))
end

# Counts per unit -----------------------------------------------------------------------------------

"""
    power_counts_per_unit(n; lambda0, lambda1, alpha = 0.05, sides = 2)

Exact Poisson test of a rate per unit (Observed): the total count over `n`
units is Poisson(n·λ₁); the critical values are the Poisson(n·λ₀) quantiles.
"""
function power_counts_per_unit(n::Integer; lambda0::Real, lambda1::Real, alpha::Real = 0.05, sides::Integer = 2)
    _check_alpha_sides(alpha, sides)
    (n >= 1 && lambda0 > 0 && lambda1 > 0) || throw(ArgumentError("Need n ≥ 1 and positive rates."))
    p0 = Distributions.Poisson(n * lambda0)
    p1 = Distributions.Poisson(n * lambda1)
    if sides == 2
        lo = Distributions.quantile(p0, alpha / 2); hi = Distributions.quantile(p0, 1 - alpha / 2)
        pow = Distributions.cdf(p1, lo - 1) + Distributions.ccdf(p1, hi)
    elseif lambda1 > lambda0
        hi = Distributions.quantile(p0, 1 - alpha); lo = NaN
        pow = Distributions.ccdf(p1, hi)
    else
        lo = Distributions.quantile(p0, alpha); hi = NaN
        pow = Distributions.cdf(p1, lo - 1)
    end
    return PowerResult(calculator = "Power for One Sample Counts Per Unit", power = pow, alpha = Float64(alpha),
                       sides = Int(sides), sample_size = [Int(n)], method = :poisson,
                       details = Dict(:lower_critical => Float64(lo), :upper_critical => Float64(hi)))
end

"""
    power_two_counts_per_unit(n1, n2; lambda1, lambda2, alpha = 0.05, sides = 2)

Two-sample Poisson rates (Observed: the W3 statistic of Gu et al. 2008):
normal approximation on log(λ₂/λ₁) with σ = √(1/(n₁λ₁) + 1/(n₂λ₂)).
"""
function power_two_counts_per_unit(n1::Integer, n2::Integer; lambda1::Real, lambda2::Real, alpha::Real = 0.05, sides::Integer = 2)
    _check_alpha_sides(alpha, sides)
    (n1 >= 1 && n2 >= 1 && lambda1 > 0 && lambda2 > 0) || throw(ArgumentError("Need positive sizes and rates."))
    sig = sqrt(1 / (n1 * lambda1) + 1 / (n2 * lambda2))
    mu1 = log(lambda2 / lambda1)
    d = Distributions.Normal(mu1, sig)
    z = Distributions.quantile(Distributions.Normal(), sides == 2 ? 1 - alpha / 2 : 1 - alpha)
    pow = sides == 2 ? Distributions.ccdf(d, z * sig) + Distributions.cdf(d, -z * sig) :
          (mu1 >= 0 ? Distributions.ccdf(d, z * sig) : Distributions.cdf(d, -z * sig))
    return PowerResult(calculator = "Power for Two Independent Sample Counts Per Unit", power = pow,
                       alpha = Float64(alpha), sides = Int(sides), sample_size = [Int(n1), Int(n2)], method = :log_ratio,
                       details = Dict(:log_ratio => mu1, :sigma => sig, :critical => z))
end

# ANOVA ------------------------------------------------------------------------------------------------

"""
    power_anova(n; means, sigma, alpha = 0.05)

Power of the one-way ANOVA F test with `n` observations per group
(Observed: noncentral F with λ = n·Σ(μᵢ − μ̄)²/σ²).
"""
function power_anova(n::Integer; means::AbstractVector{<:Real}, sigma::Real, alpha::Real = 0.05)
    0 < alpha < 1 || throw(ArgumentError("alpha must lie in (0, 1)."))
    k = length(means)
    (k >= 2 && n >= 2 && sigma > 0) || throw(ArgumentError("Need at least 2 groups, n ≥ 2 and positive sigma."))
    m = mean(means)
    λ = n * sum((μ - m)^2 for μ in means) / sigma^2
    df1 = k - 1; df2 = k * (n - 1)
    c = Distributions.quantile(Distributions.FDist(df1, df2), 1 - alpha)
    pow = λ > 0 ? Distributions.ccdf(Distributions.NoncentralF(df1, df2, λ), c) : Float64(alpha)
    return PowerResult(calculator = "Power for ANOVA", power = pow, alpha = Float64(alpha), sides = 1,
                       sample_size = [Int(n)], method = :f,
                       details = Dict(:noncentrality => λ, :critical => c, :df1 => Float64(df1), :df2 => Float64(df2), :groups => Float64(k)))
end

# Sample size solvers ----------------------------------------------------------------------------------

"""
    sample_size(power_at; power = 0.8, lo = 2, hi = 1_000_000) -> Int

Smallest integer `n ≥ lo` with `power_at(n) ≥ power` (power must increase
with `n`); throws when `hi` is not enough.
"""
function sample_size(power_at::Function; power::Real = 0.8, lo::Integer = 2, hi::Integer = 1_000_000)
    0 < power < 1 || throw(ArgumentError("power must lie in (0, 1)."))
    a = Int(lo)
    power_at(a) >= power && return a
    b = a
    while power_at(b) < power
        b >= hi && throw(ArgumentError("No sample size up to $hi reaches power $power."))
        b = min(2b, Int(hi))
    end
    while b - a > 1
        mid = (a + b) ÷ 2
        power_at(mid) >= power ? (b = mid) : (a = mid)
    end
    return b
end

sample_size_one_mean(; power = 0.8, kw...) = sample_size(n -> power_one_mean(n; kw...).power; power = power)
sample_size_two_means(; power = 0.8, kw...) = sample_size(n -> power_two_means(n, n; kw...).power; power = power)
sample_size_paired_means(; power = 0.8, kw...) = sample_size(n -> power_paired_means(n; kw...).power; power = power)
sample_size_one_proportion(; power = 0.8, kw...) = sample_size(n -> power_one_proportion(n; kw...).power; power = power, lo = 1)
sample_size_two_proportions(; power = 0.8, kw...) = sample_size(n -> power_two_proportions(n, n; kw...).power; power = power, lo = 1)
sample_size_anova(; power = 0.8, kw...) = sample_size(n -> power_anova(n; kw...).power; power = power)
sample_size_counts_per_unit(; power = 0.8, kw...) = sample_size(n -> power_counts_per_unit(n; kw...).power; power = power, lo = 1)
sample_size_equivalence_one_mean(; power = 0.8, kw...) = sample_size(n -> power_equivalence_one_mean(n; kw...).power; power = power)
sample_size_equivalence_two_means(; power = 0.8, kw...) = sample_size(n -> power_equivalence_two_means(n, n; kw...).power; power = power)

# Margin of error, interval width and sample size for intervals ------------------------------------------------------

"""
    MarginResult

Half-width (margin of error) or width of a confidence interval at `level`.
"""
Base.@kwdef struct MarginResult
    calculator::String
    value::Float64
    level::Float64
    sample_size::Vector{Int}
    method::Symbol
end

function _ci_quantile(level, method, ν)
    α = 1 - level
    method === :z && return Distributions.quantile(Distributions.Normal(), 1 - α / 2)
    method === :t || throw(ArgumentError("method must be :z or :t."))
    return Distributions.quantile(Distributions.TDist(ν), 1 - α / 2)
end

function margin_of_error_one_mean(n::Integer; sigma::Real, level::Real = 0.95, method::Symbol = :z)
    level = _check_level(level)
    (n >= 2 && sigma > 0) || throw(ArgumentError("Need n ≥ 2 and positive sigma."))
    return MarginResult(calculator = "Margin of Error for One Sample Mean", value = _ci_quantile(level, method, n - 1) * sigma / sqrt(n),
                        level = level, sample_size = [Int(n)], method = method)
end

function margin_of_error_one_proportion(n::Integer; p::Real, level::Real = 0.95)
    level = _check_level(level)
    (n >= 1 && 0 < p < 1) || throw(ArgumentError("Need n ≥ 1 and p in (0, 1)."))
    return MarginResult(calculator = "Margin of Error for One Sample Proportion",
                        value = _ci_quantile(level, :z, 0) * sqrt(p * (1 - p) / n), level = level, sample_size = [Int(n)], method = :z)
end

function margin_of_error_two_means(n1::Integer, n2::Integer; sigma1::Real, sigma2::Real = sigma1, level::Real = 0.95, method::Symbol = :z)
    level = _check_level(level)
    (n1 >= 2 && n2 >= 2 && sigma1 > 0 && sigma2 > 0) || throw(ArgumentError("Need n ≥ 2 per group and positive sigmas."))
    ν = sigma1 == sigma2 ? n1 + n2 - 2 : _welch_df(sigma1, n1, sigma2, n2)
    return MarginResult(calculator = "Margin of Error for Two Independent Sample Means",
                        value = _ci_quantile(level, method, ν) * sqrt(sigma1^2 / n1 + sigma2^2 / n2), level = level,
                        sample_size = [Int(n1), Int(n2)], method = method)
end

"""
    ci_width_counts_per_unit(n; lambda, level = 0.95) -> MarginResult

Width of the exact (chi-square) interval for a Poisson rate per unit from
`n` units with observed mean `lambda` (Observed formula).
"""
function ci_width_counts_per_unit(n::Integer; lambda::Real, level::Real = 0.95)
    level = _check_level(level)
    (n >= 1 && lambda > 0) || throw(ArgumentError("Need n ≥ 1 and a positive rate."))
    x = floor(lambda * n)
    α = 1 - level
    lower = x > 0 ? Distributions.quantile(Distributions.Chisq(2x), α / 2) / (2n) : 0.0
    upper = Distributions.quantile(Distributions.Chisq(2x + 2), 1 - α / 2) / (2n)
    return MarginResult(calculator = "CI Width for One Sample Counts Per Unit", value = upper - lower, level = level,
                        sample_size = [Int(n)], method = :chisq)
end

function margin_of_error_two_counts_per_unit(n1::Integer, n2::Integer; lambda1::Real, lambda2::Real, level::Real = 0.95)
    level = _check_level(level)
    (n1 >= 1 && n2 >= 1 && lambda1 > 0 && lambda2 > 0) || throw(ArgumentError("Need positive sizes and rates."))
    return MarginResult(calculator = "Margin of Error for Two Independent Sample Counts Per Unit",
                        value = _ci_quantile(level, :z, 0) * sqrt(lambda1 / n1 + lambda2 / n2), level = level,
                        sample_size = [Int(n1), Int(n2)], method = :z)
end

"""
    sample_size_for_margin_one_mean(margin; sigma, level = 0.95) / sample_size_for_margin_one_proportion(margin; p = 0.5, level = 0.95)

The reference "Sample Size for Confidence Intervals" calculator: n = ⌈(zσ/E)²⌉ and n = ⌈z²p(1−p)/E²⌉.
"""
function sample_size_for_margin_one_mean(margin::Real; sigma::Real, level::Real = 0.95)
    level = _check_level(level)
    (margin > 0 && sigma > 0) || throw(ArgumentError("margin and sigma must be positive."))
    z = _ci_quantile(level, :z, 0)
    return Int(ceil((z * sigma / margin)^2))
end
function sample_size_for_margin_one_proportion(margin::Real; p::Real = 0.5, level::Real = 0.95)
    level = _check_level(level)
    (margin > 0 && 0 < p < 1) || throw(ArgumentError("margin must be positive and p in (0, 1)."))
    z = _ci_quantile(level, :z, 0)
    return Int(ceil(z^2 * p * (1 - p) / margin^2))
end

"""
    sigma_quality_level(n, defects) -> Float64

The reference Sigma Quality Level: max(0, Φ⁻¹(1 − defects/n) + 1.5).
"""
function sigma_quality_level(n::Integer, defects::Integer)
    (n >= 1 && 0 <= defects < n) || throw(ArgumentError("Need n ≥ 1 and 0 ≤ defects < n."))
    return max(0.0, Distributions.quantile(Distributions.Normal(), 1 - defects / n) + 1.5)
end

"""
    ci_width_one_variance(n; sigma, level = 0.95) -> MarginResult

Expected width of the exact chi-square two-sided confidence interval for σ.
"""
function ci_width_one_variance(n::Integer; sigma::Real, level::Real = 0.95)
    level = _check_level(level)
    (n >= 2 && sigma > 0) || throw(ArgumentError("Need n ≥ 2 and positive sigma."))
    α = 1 - level
    d = Distributions.Chisq(n - 1)
    lo = sigma * sqrt((n - 1) / Distributions.quantile(d, 1 - α / 2))
    hi = sigma * sqrt((n - 1) / Distributions.quantile(d, α / 2))
    return MarginResult(calculator = "CI Width for One Sample Variance (Std Dev)", value = hi - lo,
                        level = level, sample_size = [Int(n)], method = :chisq)
end

"""
    margin_of_error_two_proportions(n1, n2; p1, p2, level = 0.95) -> MarginResult

Wald half-width of the confidence interval for p₁ − p₂.
"""
function margin_of_error_two_proportions(n1::Integer, n2::Integer; p1::Real, p2::Real, level::Real = 0.95)
    level = _check_level(level)
    (n1 >= 1 && n2 >= 1 && 0 < p1 < 1 && 0 < p2 < 1) ||
        throw(ArgumentError("Need positive sizes and proportions strictly in (0, 1)."))
    z = _ci_quantile(level, :z, 0)
    return MarginResult(calculator = "Margin of Error for Two Independent Sample Proportions",
                        value = z * sqrt(p1 * (1 - p1) / n1 + p2 * (1 - p2) / n2),
                        level = level, sample_size = [Int(n1), Int(n2)], method = :z)
end

"""
    ci_width_two_variances(n1, n2; ratio = 1.0, level = 0.95) -> MarginResult

Width of the exact F confidence interval for the variance ratio σ₁² / σ₂².
"""
function ci_width_two_variances(n1::Integer, n2::Integer; ratio::Real = 1.0, level::Real = 0.95)
    level = _check_level(level)
    (n1 >= 2 && n2 >= 2 && ratio > 0) || throw(ArgumentError("Need n ≥ 2 per group and positive ratio."))
    α = 1 - level
    d = Distributions.FDist(n2 - 1, n1 - 1)
    lo = ratio * Distributions.quantile(d, α / 2)
    hi = ratio * Distributions.quantile(d, 1 - α / 2)
    return MarginResult(calculator = "CI Width for Two Independent Sample Variances", value = hi - lo,
                        level = level, sample_size = [Int(n1), Int(n2)], method = :f)
end

"""
    nonparametric_tolerance_sample_size(proportion; level = 0.95, sides = 2) -> Int

Minimum sample size n so the extreme order statistic(s) form a distribution-free
tolerance interval covering at least `proportion` of the population with
confidence `level` (one-sided: 1 − pⁿ ≥ level; two-sided: 1 − pⁿ − n(1−p)pⁿ⁻¹ ≥ level).
"""
function nonparametric_tolerance_sample_size(proportion::Real; level::Real = 0.95, sides::Integer = 2)
    level = _check_level(level)
    (0 < proportion < 1) || throw(ArgumentError("proportion must lie in (0, 1)."))
    sides in (1, 2) || throw(ArgumentError("sides must be 1 or 2."))
    if sides == 1
        return max(1, Int(ceil(log(1 - level) / log(proportion))))
    end
    n = 2
    while n <= 1_000_000
        cov = 1.0 - proportion^n - n * (1.0 - proportion) * proportion^(n - 1)
        cov >= level && return n
        n += 1
    end
    throw(ArgumentError("No sample size up to 1,000,000 meets the requested tolerance coverage."))
end

"""
    acceptance_single_sampling_plan(; aql, rql, alpha = 0.05, beta = 0.10, max_n = 10_000)

Smallest binomial single sampling plan `(n, c)` satisfying producer's risk
`1 - P(accept | aql) <= alpha` and consumer's risk `P(accept | rql) <= beta`.
"""
function acceptance_single_sampling_plan(; aql::Real, rql::Real, alpha::Real = 0.05,
                                         beta::Real = 0.10, max_n::Integer = 10_000)
    (0 < aql < rql < 1) || throw(ArgumentError("Require 0 < AQL < RQL < 1."))
    (0 < alpha < 1 && 0 < beta < 1) || throw(ArgumentError("alpha and beta must lie in (0, 1)."))
    for c in 0:500
        # Smallest n where consumer risk P(X <= c | rql) <= beta.
        n_lo = c + 1
        n_hi = Int(max_n)
        Distributions.cdf(Distributions.Binomial(n_hi, rql), c) <= beta || continue
        while n_lo < n_hi
            mid = (n_lo + n_hi) ÷ 2
            if Distributions.cdf(Distributions.Binomial(mid, rql), c) <= beta
                n_hi = mid
            else
                n_lo = mid + 1
            end
        end
        n = n_lo
        pa_aql = Distributions.cdf(Distributions.Binomial(n, aql), c)
        pa_rql = Distributions.cdf(Distributions.Binomial(n, rql), c)
        if 1.0 - pa_aql <= alpha
            return (n = n, c = c, producer_risk = 1.0 - pa_aql, consumer_risk = pa_rql,
                    pa_aql = pa_aql, pa_rql = pa_rql)
        end
    end
    throw(ArgumentError("No single sampling plan found up to n = $max_n."))
end
