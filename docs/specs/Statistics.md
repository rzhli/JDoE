# Statistical kernel (`QFStats`) — P2 specification

Status: **item 1 (descriptive statistics) implemented 2026-10-31; item 2
(distribution fitting) implemented 2026-10-31; item 3 (hypothesis tests)
implemented 2026-10-31; item 4 (Oneway Means/Anova, Compare Means, Fit Model
Standard Least Squares) implemented 2026-10-31; item 5 (Nominal / Ordinal
Logistic, Generalized Linear Model) implemented 2026-11-01; item 9 (DOE
construction and evaluation) implemented 2026-11-01; item 7 (power, sample
size, margin of error) implemented 2026-11-01; item 6 (multivariate)
implemented 2026-11-01** — details in
§4–§9. Evidence tags as in the build plan: *Observed* =
read from the reference tree; *Inferred* = engineering judgment or documented
reference behaviour not present in the installed tree.

## 1. Order of work (user's choice, 2026-10-31)

The build plan lists nine items and says DOE construction is the product's
differentiator. Chosen order: **1 descriptive → 2 distribution fitting →
3 hypothesis tests → 4+5 ANOVA and models → 9 DOE → 7 power → 6 multivariate
→ 8 reliability**. DOE sits after 4+5 because D-optimality needs the model
matrices, and ahead of the cold items.

## 2. Ecosystem decisions (options presented; chosen approach in bold)

| item | options | chosen |
|---|---|---|
| 1 descriptive | Statistics stdlib; StatsBase helpers | **Statistics + StatsBase (`mode`, `trim`, `mad`, `geomean`, `autocor`, `zscore!`)**; inline formulas only for unbiased `G1`/`G2` skewness & kurtosis |
| 2 fitting | (a) only the families Distributions.jl can `fit_mle`; (b) densities from Distributions.jl, `fit_mle` where parameterizations match + unified Optim.jl MLE path for the remaining families | **hybrid**: `Distributions.fit_mle` for unconstrained Exponential / Gamma / Beta / Weibull; shared Optim.jl MLE path for constrained/fixed fits and families absent from Distributions.jl (Logistic, LogLogistic, Johnson Sb/Sl, GLog, SHASH, mixtures, threshold forms) |
| 2 goodness of fit | HypothesisTests.jl (Shapiro-Wilk, KS) + own CvM | **HypothesisTests.jl (`ShapiroWilkTest`, `ExactOneSampleKSTest`) + own Cramér-von Mises (`W²`) & pooled Pearson `χ²`** |
| 3 tests | HypothesisTests.jl (`OneSampleTTest`, `EqualVarianceTTest`, `UnequalVarianceTTest`, `VarianceFTest`, `LeveneTest`, `BrownForsytheTest`, `OneWayANOVATest`, `SignedRankTest`, `BinomialTest`, `FisherExactTest`, `ChisqTest`) | **HypothesisTests.jl + own TOST / known-sigma z / O'Brien / Welch / rank-score extensions** |
| 4 ANOVA | HypothesisTests.jl (`OneWayANOVATest`) + GLM.jl | **HypothesisTests.OneWayANOVATest** for one-way F/p; **own Type III SS on StatsModels matrices** for multi-factor Fit Model |
| 5 models | GLM.jl + StatsModels.jl | **GLM.jl** (using `StatsBase.FrequencyWeights` for `weights`); MixedModels.jl later if needed |
| 6 multivariate | MultivariateStats.jl, Clustering.jl | **both** |
| 7 power | PowerAnalyses.jl; own | **own**, formulas from `Resources/Builtins/Power_*.jsl` and `OCCurve-*.jsl` (Observed, complete) |
| 8 reliability | Survival.jl; SurvivalAnalysis.jl; own | **Survival.jl** for Kaplan-Meier / Cox, parametric via Distributions `Censored` + the shared MLE path |
| 9 DOE | ExperimentalDesign.jl; own | **own**; ExperimentalDesign.jl (full factorial, Plackett-Burman) as cross-check |

Reference checkouts for reading APIs (never `[sources]`): `julia依赖包/`
{Distributions, StatsBase, Optim, HypothesisTests, GLM, MultivariateStats,
Roots}.jl. Dependencies come from the General registry.

## 3. Item 1 — descriptive statistics

### Evidence (Observed UI Vocabulary)

Vocabulary of the Distribution report and its *Customize Summary Statistics*
dialog: Mean, Std Dev, Std Err Mean, Upper/Lower 95% Mean, N, Sum, Variance,
Skewness, Kurtosis, CV, N Missing, N Zero, N Unique, Uncorrected SS,
Corrected SS, Autocorrelation, Minimum, Maximum, Median, Mode, Trimmed Mean
("Enter trimmed mean percent"), Geometric Mean, Robust Mean, Robust Std Dev,
Range, Interquartile Range, Median Absolute Deviation, Sum Wgt, Set Alpha
Level; quantile rows 99.5%, 97.5%, 2.5%, 0.5%; a "Confidence Intervals"
report with Lower CI / Upper CI / 1-Alpha and "Use known Sigma". Scripts in
the tree use `Quantiles`, `Moments`, `Summary Statistics`, `Customize Summary
Statistics`, `Confidence Interval` as Distribution options.

### Definitions (Inferred from the reference's documented statistical details)

* Quantile at probability p: rank `(n+1)p`, linear interpolation between
  neighbouring order statistics, clamped to min/max — Hyndman–Fan type 6,
  `Statistics.quantile(x, p; alpha = 0, beta = 0)`. Default rows 100, 99.5,
  97.5, 90, 75, 50, 25, 10, 2.5, 0.5, 0 %. Differs from Julia's default
  (type 7): for 1…5 the quartiles are 1.5 / 3 / 4.5, not 2 / 3 / 4.
* Skewness `G1 = sqrt(n(n-1))/(n-2) · m3/m2^{3/2}`, excess kurtosis
  `G2 = (n-1)/((n-2)(n-3)) · ((n+1)(m4/m2² − 3) + 6)`.
* `CV = 100·s/mean` (percent). Mode = most frequent value, smallest on ties.
  Trimmed mean drops `floor(n·trim)` values from each tail (default 25 %).
  MAD = unscaled `median(|x − median|)`. Autocorrelation = lag-1 in row
  order. `Sum Wgt = N` until weights exist.
* Mean interval: Student t with `n−1` df (z with a known sigma); std-dev
  interval `s·sqrt((n−1)/χ²_{1−α/2}) … s·sqrt((n−1)/χ²_{α/2})`.
* Deferred: Robust Mean / Robust Std Dev (Huber M-estimates), weights.

### API

```julia
quantile_ref(values, p) -> Float64
quantiles(values_or_table, [name]; probs = DEFAULT_QUANTILE_PROBS) -> QuantileResult   # probs, values, labels, names, n
moments(values_or_table, [name]; level = 0.95, trim = 0.25) -> Moments               # the Summary Statistics set
confidence_intervals(values_or_table, [name]; level = 0.95, sigma = nothing) -> ConfidenceIntervals
describe_numeric(dt, cols) -> DescriptiveResult                                      # quartiles use quantile_ref
```

### Goldens (`packages/QFStats/test/golden/descriptive.jl`, hand-worked)

1…5: quartiles 1.5/3/4.5, p=0.9 → 5 and p=0.1 → 1 (clamping), CV
100·√2.5/3, MAD 1, IQR 3, geometric mean 120^{1/5}, trimmed mean 3,
SS 55 / 10, autocorrelation 0.4 (and −0.7 for 1,5,2,4,3), kurtosis −1.2;
mean interval 1.0368 … 4.9632 (t = 2.7764), std-dev interval 0.9473 … 4.5435
(χ² = 11.1433 / 0.4844); known sigma 1 → 3 ∓ 1.95996/√5. QFStats suite:
131 assertions.

## 4. Item 2 — distribution fitting (first pass, 2026-10-31)

### Evidence (Observed UI Vocabulary unless noted)

* Distribution-platform fit menu: "Normal LogNormal Weibull with Threshold
  Extreme Value Exponential Gamma Beta Poisson Binomial Smooth Curve", plus
  "Fit Cauchy Fit Normal 2 Mixture Fit Normal 3 Mixture Fit Smooth Curve
  Enable Legacy Fitters Fit Poisson Fit Negative Binomial Fit Binomial";
  "Continuous Fit" / "Discrete Fit"; "Fitted 2 parameter Weibull",
  "Weibull3 Quantile / Density". Johnson Su/Sb/Sl, GLog, SHASH, Frechet,
  Loglogistic, SEV/LEV appear in the capability, transform and reliability
  vocabularies ("Fit Johnson", "Fit SHASH", "Frechet Results", "SEV Results").
* Comparison table: "Show Distribution  Number of Parameters  -2*LogLikelihood
  AICc  AICc Weight  BIC  Lower 95%  Upper 95%"; "Fit All Distributions";
  "Fit All requires at least 4 observations."
* Goodness of fit: "Shapiro-Wilk W Test  W  Prob<W", "KSL Test  D  Prob>D",
  "Kolmogorov's D", "Prob>W^2" (Cramér-von Mises), "Pearson ChiSquared  X2
  Prob>X2" (discrete), "Test not defined for Gamma …". Parameter table
  columns: Type (Location / Dispersion / Scale / Shape / Threshold),
  Parameter, Estimate, Lower 95%, Upper 95%.
* "Fixed Parameters", "Fit using fixed parameters failed." Scripts in the
  tree rarely script fits: 4 files use `Fit Distribution(`, 1
  `Fit Lognormal(`, 2 `Fit Johnson`.

### Decisions (Inferred where the reference tree is silent)

* **Engine**: negative log-likelihood from Distributions.jl densities,
  Nelder-Mead (Optim.jl, no autodiff) over unconstrained reparameterizations
  (log for positive parameters), moments-based starting values; closed forms
  for Normal, Lognormal and Exponential. Wald standard errors from a central
  finite-difference Hessian; fixed parameters are excluded from `k`.
* **Normal convention**: the reference's Fit Normal reports the sample mean
  and the (n-1) standard deviation with the t / chi-square intervals of the
  Summary Statistics report — kept; -2LogLikelihood is evaluated at those
  values. Lognormal and the other families are true MLEs with Wald intervals.
* **Information criteria**: AICc = -2ℓ + 2k + 2k(k+1)/(n-k-1) (NaN when
  n ≤ k+1), BIC = -2ℓ + k ln n, AICc weight = exp(-Δ/2) / Σ exp(-Δ/2).
* **Goodness of fit**: default test per family — Shapiro-Wilk for Normal
  (on x) and Lognormal (on log x) up to 2000 observations, KSL beyond;
  Kolmogorov's D for Exponential and Beta; Cramér-von Mises W² otherwise.
  Shapiro-Wilk p-values are exact (HypothesisTests.jl); the other tests use
  a parametric bootstrap (refit each replicate, p = (1 + #{T_b ≥ T})/(B+1),
  default B = 500, seeded `rng`) because tabulated critical values assume
  known parameters. The reference has no Anderson-Darling test, so none is offered.
* **Parameterization** (report labels → Distributions.jl):

  | family | report parameters | Distributions.jl object |
  |---|---|---|
  | Normal, Lognormal | μ, σ | `Normal(μ, σ)`, `LogNormal(μ, σ)` |
  | Weibull | α scale, β shape | `Weibull(β, α)` |
  | Exponential | σ | `Exponential(σ)` |
  | Gamma | α shape, σ scale | `Gamma(α, σ)` |
  | Beta | α, β on (0, 1) | `Beta(α, β)` |
  | Extreme Value | μ, σ (smallest extreme value) | own `SmallestExtremeValue(μ, σ)` |
  | Cauchy, Logistic | μ, σ | `Cauchy(μ, σ)`, `Logistic(μ, σ)` |
  | Loglogistic | μ, σ on the log scale | `LogLogistic(exp μ, 1/σ)` |
  | Frechet | μ, σ on the log scale | `Frechet(1/σ, exp μ)` |

### API

```julia
distribution_families() -> Vector{Symbol}
fit_distribution(values_or_table, [name]; family = :normal, level = 0.95, fixed = Dict(), start = nothing) -> DistributionFit
fit_distributions(values; families, level, fixed) -> Vector{DistributionFit}   # Fit All: AICc order, unsupported families skipped
compare_distributions(fits) -> FitComparison                                   # rows: k, -2LogLik, AICc, ΔAICc, AICc weight, BIC
goodness_of_fit(values, fit; test = :auto, n_boot = 500, rng) -> GoodnessOfFit
gof_statistic(values, dist, test) -> Float64
fitted_quantiles(fit, probs = DEFAULT_QUANTILE_PROBS) -> Vector{Float64}
```

### Goldens (`packages/QFStats/test/golden/fitting.jl`)

Normal on 1…5: estimates 3 and √2.5, -2ℓ = 5 ln(2π·2.5) + 4, AICc = -2ℓ +
10, BIC = -2ℓ + 2 ln 5. Exponential: σ = 3, se 3/√5, -2ℓ = 10(ln 3 + 1).
Lognormal on e⁰, e¹, e²: μ = 1, σ = √(2/3), -2ℓ includes the Jacobian
2Σ log x. Weibull, Gamma and Beta agree with `Distributions.fit_mle` to
2e-3; Weibull satisfies mean(x^β) = α^β. Identities: Weibull(x) ↔ SEV(log x),
Loglogistic(x) ↔ Logistic(log x), Frechet(x) ↔ SEV(−log x) with μ negated.
Fixed σ = 1 → se(μ) = 1/√n; fixed β = 2 → α = √mean(x²). GoF statistics on
−1, 0, 1 against N(0, 1): W² 0.027906, D 0.174678. QFStats
suite: 218 assertions.

### Second pass (2026-10-31): the remaining continuous families

User rule recorded this day: **implement only what the reference offers**;
Anderson-Darling (not a reference test) was removed. The engine gained
per-parameter bounds (log reparameterization for one-sided, logit for
two-sided; bounds may depend on the sample, e.g. a threshold θ < min x).

| family | report parameters | implementation (Inferred formulas) |
|---|---|---|
| Johnson Su | γ, δ, θ, σ — Z = γ + δ·asinh((x−θ)/σ) | `Distributions.JohnsonSU(θ, σ, γ, δ)` |
| Johnson Sb | γ, δ, θ, σ on (θ, θ+σ) — Z = γ + δ·log(u/(1−u)) | own `JohnsonSb` |
| Johnson Sl | γ, δ, θ (σ = 1) — Z = γ + δ·log(x−θ) | `θ + LogNormal(−γ/δ, 1/δ)` |
| GLog | μ, σ, λ — g(x) = log((x + √(x²+λ²))/2) ~ N(μ, σ) | own `GeneralizedLog` (λ = 0 is lognormal) |
| SHASH | γ, δ, θ, σ — Z = sinh(δ·asinh((x−θ)/σ) − γ) | own `SHASH` (SHASH(0,1,θ,σ) = Normal) |
| Weibull with Threshold | α scale, β shape, θ threshold | `θ + Weibull(β, α)`, θ bounded below min x |
| Normal 2 / 3 Mixture | μᵢ, σᵢ, πᵢ (last π implied; 3m−1 free) | EM fitter (`mixture.jl`), `MixtureModel`, components ordered by mean |
| Smooth Curve | kernel std h | `smooth_curve` → own `KernelDensityEstimate`; Silverman h = 0.9·min(s, IQR/1.34)·n^(−1/5); not part of Fit All |

Goldens (`test/golden/fitting_families.jl`): every custom distribution
satisfies cdf(quantile(p)) = p, pdf = d cdf/dx, support limits and sampling
inside the support; each fit on simulated data satisfies the MLE property
ℓ(fit) ≥ ℓ(true parameters) plus loose parameter recovery; fixed θ reduces the
threshold Weibull to the 2-parameter fit of x − θ; the threshold fit is never
worse than the nested 2-parameter fit; the 2-mixture beats the normal by
> 50 log-likelihood units on bimodal data. QFStats suite: 331 assertions.

### Third pass (2026-10-31): Discrete Fit

Evidence (Observed): "Fit Poisson", "Fit Binomial", "Fit Negative Binomial",
"Fit Beta Binomial", "Fit ZI Poisson", "Fit ZI Negative Binomial",
"GammaPoisson", "Overdispersion", "Invalid sample size. The sample size must
be a positive integer.", "Must set N >= max(x) for the Beta Binomial
distribution", "The Poisson distribution is not defined at lambda = 0", "The
Binomial distribution is not defined at p = 0 or p = 1", "Pearson ChiSquared
X2 Prob>X2", and — for the continuous side — "Test not defined for Gamma &
Beta with non-fixed parameters" (now enforced: `goodness_of_fit` refuses
Gamma / Beta unless every parameter is fixed, then uses Kolmogorov's D).

| family | report parameters | implementation (Inferred formulas) |
|---|---|---|
| Poisson | λ (closed form, mean) | `Poisson(λ)` |
| Binomial | p, `trials = N` | `Binomial(N, p)`, p = mean/N |
| Gamma Poisson | λ mean, σ overdispersion > 1 (the reference's Negative Binomial) | `NegativeBinomial(λ/(σ−1), 1/σ)` |
| Beta Binomial | p, δ overdispersion in (0, 1), `trials = N` | `BetaBinomial(N, p(1−δ)/δ, (1−p)(1−δ)/δ)` |
| ZI Poisson | λ, π | own `ZeroInflated(Poisson(λ), π)` |
| ZI Negative Binomial | λ, σ, π | own `ZeroInflated(NegativeBinomial(…), π)` |

Pearson χ²: integer bins 0…max(x) plus the upper tail, bins with expected
count < 5 pooled with their right neighbour (a small last bin joins the
previous one), df = bins − 1 − k, asymptotic p-value (pooling rule Inferred).
`distribution_families(kind = :discrete)` and `fit_distributions(kind =
:discrete, trials = N)` give the Discrete Fit menu. Goldens
(`test/golden/fitting_discrete.jl`): Poisson λ = 2 with -2ℓ = 2Σ(λ − k ln λ +
ln k!) on 0,1,1,2,3,5; Binomial p = 0.45 with se √(p(1−p)/(nN)); Gamma
Poisson's λ̂ equals the sample mean; ℓ(fit) ≥ ℓ(truth) on simulated data for
every family; Pearson X² = 4 for 60 zeros / 40 ones against Binomial(1, ½).
QFStats suite: 395 assertions.

### Deferred

Per-row sample sizes for Binomial / Beta Binomial (reference: "For each row,
must set Ni ≥ Xi") wait for P3 roles; fitted density / CDF / quantile plots
belong to P3. Profile-likelihood intervals are not a reference feature and are
not planned.

## 5. Item 3 — hypothesis tests (implemented 2026-10-31)

### What the reference exposes (Observed)

* Formulas, verbatim in `Samples/Scripts/Calculators/*.jsl`: TestMean (known σ →
  z, otherwise t with n−1 df, two- and one-sided p); TestProportion (z with
  SE √(p₀(1−p₀)/n)); TestTwoSampleMeans (pooled df n₁+n₂−2 and SE; Welch SE
  with Satterthwaite df; known-σ z); TestTwoSampleProportions (pooled or
  unpooled variance); TestTwoSampleVariances (F = (var₂/var₁)/ratio, df
  (n₂−1, n₁−1), two-sided p = 2·min(cdf, 1−cdf)); CITwoMeans (same df
  rules), CITwoVariances (F quantiles), ConfidenceIntervalsForProportion
  (Wald; exact via F quantiles ≡ Beta quantiles), ConfidenceIntervalsForTheMean
  (z / t). `hypothesis.jl` follows them line by line; differences are
  "sample 2 − sample 1".
* The platform tests are compiled code; the string table gives names, report
  layout and method notes: Distribution "Test Mean" = t Test / z Test ("Sigma
  given") / Signed-Rank; "Performs a chi-squared test for the standard
  deviation"; "Test Probabilities" with Likelihood Ratio / Pearson; Oneway
  "Means/Anova/Pooled t", "t Test" (Welch), "Tests that the Variances are
  Equal": O'Brien[.5], Brown-Forsythe, Levene, Bartlett, F Test 2-sided with
  columns Level / MeanAbsDif to Mean / MeanAbsDif to Median / Test / DFNum /
  DFDen, "Welch Anova testing Means Equal, allowing Std Devs Not Equal";
  "Wilcoxon / Kruskal-Wallis Tests (Rank Sums)", "Median Test (Number of
  Points Above Median)", "Van der Waerden Test (Normal Quantiles)" with Score
  Sum / Expected Score / Score Mean / (Mean-Mean0)/Std0, "Wilcoxon Two-Sample
  Test, Normal Approximation" (S, Z, Prob>|Z|), "Kruskal-Wallis Test,
  ChiSquare Approximation", "Small sample sizes. Refer to statistical tables
  for tests, rather than large-sample approximations."; "Hodges-Lehmann
  estimates and confidence intervals"; Equivalence Test with "Practical
  Difference" ("Enter Difference Considered Practically Zero"); Matched Pairs
  difference = Y2 − Y1 ("a plot of (Y2-Y1) by (Y1+Y2)/2") with Mean
  Difference / Std Error / Correlation / t-Ratio; Contingency "Fisher's Exact
  Test" Left / Right / 2-Tail, Likelihood Ratio / Pearson.
* Script grammar in the samples: `Wilcoxon Test(1)`, `Median Test(1)`,
  `van der Waerden Test(1)`, `Test Mean(…)`, `Each Pair(1, …)`, `All Pairs(1)`.

### Conventions the tree does not show (Inferred — verify against a reference run)

* Wilcoxon two-sample Z carries a 0.5 continuity correction toward zero; S is
  the score sum of the first level.
* Rank-score χ² = Σ(Sᵢ−Eᵢ)²/nᵢ ÷ var(scores), ties-corrected (equals
  Kruskal-Wallis H for Wilcoxon scores). Median scores are 1 / 0.5 / 0 for
  ranks above / at / below (N+1)/2; Van der Waerden scores Φ⁻¹(r/(N+1)).
* Signed-rank statistic is reported centred, W⁺ − n(n+1)/4; p exact for
  small n (HypothesisTests.jl), normal approximation otherwise.
* Test Std Dev two-sided p = 2·min(cdf, 1−cdf), mirroring the variance-ratio
  calculator. Bartlett is shown as χ²/(k−1) with DFDen missing; O'Brien uses
  w = 0.5; Welch ANOVA is the standard form.
* Equivalence test = two one-sided tests on the pooled (or Welch) two-sample
  t; equivalent when max(p) < α; interval level 1 − 2α.
* Fisher 2-Tail is the minimum-likelihood two-sided p (HypothesisTests.jl
  default). Two-proportion limits use the unpooled standard error.

### API

```julia
test_mean(x; mu0, sigma = nothing, level)            signed_rank_test(x; mu0)
test_std_dev(x; sigma0)                              test_probabilities(counts; probs)
test_proportion(k, n; p0, level, method, interval)   proportion_interval(k, n; level, method)
two_sample_means(x, y; pooled, hyp, sigma, level)    two_sample_proportions(k1, n1, k2, n2; pooled, hyp, level)
two_sample_variances(x, y; hyp_ratio, level)         unequal_variances(groups)      # + Welch ANOVA
rank_scores_test(groups; scores)                     equivalence_test(x, y; delta, alpha, pooled)
matched_pairs(x, y; level)                           contingency_tests(table)
group_values(dt, y, x)                               # table entry points exist for the one-way tests
```

### Goldens (`test/golden/hypothesis.jl`)

Hand values on 1…5 vs 2…10 (t = 1/√0.5, pooled SE √2.5, Welch df 6.25/1.0625,
F = 4 with p = 2·min, Bartlett T/C, Wilcoxon S = 15 / Z with correction /
H = 6.818, Hodges-Lehmann 5, TOST t = ±(3∓5)/√2.5, matched-pairs t = 3/√0.5,
sign test 2·0.5⁵, Pearson 2.0 and LR 2(30 ln 1.2 + 20 ln 0.8), contingency
expected counts) and cross-checks with HypothesisTests.jl (one-sample,
pooled and Welch t, Mann-Whitney normal approximation, Kruskal-Wallis,
Levene, Brown-Forsythe, variance F, binomial, signed rank, χ², Fisher).
QFStats suite: 541 assertions.

### Not implemented yet (reference-present, deferred)

Exact nonparametric tests ("2-Sample: Exact Test"), the Kolmogorov-Smirnov
two-sample test, the Friedman rank test (blocked designs), Hodges-Lehmann
confidence limits (estimate only), Compare Means multiple comparisons (item
4), Cochran-Armitage, Kappa, relative risk and odds ratio (contingency
platform, P3), Analysis of Means.

## 6. Item 4, part 1 — Oneway Means/Anova and Compare Means (implemented 2026-10-31)

### Evidence (Observed, string table and samples)

"Analysis of Variance" (Source / DF / Sum of Squares / Mean Square / F Ratio /
Prob > F), "Summary of Fit" (Rsquare, Adj Rsquare, Root Mean Square Error,
Mean of Response, Observations), "Means for Oneway Anova" (Level, Number,
Mean, Std Error, Lower/Upper 95% — "Std Error uses a pooled estimate of error
variance"). "Means Comparisons": "Comparisons for each pair using Student's
t", "Comparisons for all pairs using Tukey-Kramer HSD", "Comparisons for each
pair stepwise using Newman-Keuls", "Comparisons for all pairs using
Games-Howell", "Comparisons with the best using Hsu's MCB", "Comparisons with
a control using Dunnett's Method"; quantile labels t / q* / d / |d|; the
"Abs(Dif)-LSD", "Abs(Dif)-HSD", "Abs Diff-SNK" and Hsu "Mean[i]-Mean[j]∓LSD"
matrices ("Positive values show pairs of means that are significantly
different"); "Connecting Letters Report" ("Levels not connected by same
letter are significantly different"); "Ordered Differences Report" (Level,
−Level, Difference, Std Err Dif, Lower CL, Upper CL, p-Value); "Control
Group". Script grammar: `Each Pair(1, …)`, `All Pairs(1)`. Bonferroni, Holm,
Šidák and Scheffé are not Compare Means methods in the reference (Bonferroni
appears only in residual limits and Dunn's test, Sidak only as a fallback
adjustment, "Scheffe" only as the DOE Scheffé-cubic term) and are therefore
not offered (reference-only rule).

### Distributions (user correction applied 2026-10-31)

Distributions.jl ≥ 0.25 provides `StudentizedRange(ν, k)` with cdf and
quantile, including ν = ∞; Tukey-Kramer, Newman-Keuls and Games-Howell use
it. The many-to-one multivariate t needed by Dunnett and Hsu has no joint
cdf in Distributions (`MvTDist` has none beyond sampling), so
`dunnett_cdf` / `dunnett_quantile` integrate it: with a control of size n₀
the correlations are exactly ρᵢⱼ = λᵢλⱼ, λᵢ = √(nᵢ/(nᵢ+n₀)) (the
factor-analytic structure SAS PROC GLM documents), which reduces the
probability to a two-fold integral — exact for any sample sizes. An
independent quadrature implementation of the studentized range is kept only
as a cross-check in the tests.

### Conventions (Inferred)

* Tukey-Kramer: |tᵢⱼ| ≥ q(α; k, ν)/√2 with sᵢⱼ = √(MSE(1/nᵢ + 1/nⱼ)); p-values
  from the range cdf. Student's t: LSD = t·sᵢⱼ.
* Newman-Keuls: for a pair spanning p ordered means, critical value
  q(α; p, ν)·sᵢⱼ/√2; a pair is significant only if every enclosing range is;
  no p-values (as in the reference matrix).
* Games-Howell: per-pair sᵢⱼ = √(sᵢ²/nᵢ + sⱼ²/nⱼ) and Welch df; critical
  q(α; k, dfᵢⱼ)/√2; `quantile` is NaN because it varies by pair.
* Dunnett: two-sided |d| from `dunnett_quantile` with the λ of the chosen
  control; adjusted p = 1 − P(max|T| ≤ |t|). Hsu MCB: for each level a
  one-sided d with that level as the control and the others as treatments;
  constrained intervals [min(0, d − d·s), max(0, d + d·s)]; `quantile` is the
  largest d.
* Connecting letters: on means sorted descending, groups are maximal runs
  of mutually non-significant neighbours, subset groups dropped.

### API / goldens

`oneway_anova(groups_or_table; levels, level)`, `compare_means(groups_or_table;
method, alpha, levels, control)`, `studentized_range_cdf/quantile`,
`dunnett_cdf/quantile`, `dunnett_lambdas`. Goldens (`test/golden/oneway.jl`):
SS 46.8 / 52.8 / 99.6 on three groups of five with F = 23.4/4.4 (equals
HypothesisTests.OneWayANOVATest); q(2, ν) = √2·t; table values q(0.95; 3,
10) = 3.877, q(0.95; 4, 20) = 3.958, q(0.99; 3, 10) = 5.270; Dunnett |d|(2,
10) = 2.57, (3, 10) = 2.76, one-sided d(2, 10) = 2.15, k = 1 reduces to t;
letters B/A/B (Student, SNK) and AB/A/B (Tukey) on the example; Dunnett p
for t = 2.26 vs |d| = 2.50 above 0.05. QFStats suite: 634 assertions.

### Deferred (reference-present)

Fit Model (part 2 of this item), LSMeans comparisons inside Fit Model,
Comparison Circles (graphics, P3), Fieller ratio comparisons, Dunn's and
Steel-Dwass nonparametric comparisons, Hodges-Lehmann limits, Analysis of
Means.

## 7. Item 4, part 2 — Fit Model, Standard Least Squares (implemented 2026-10-31)

### Evidence (Observed)

Effect grammar in 148 sample scripts: `:a * :b` (510×), nesting `:b[:a]`,
attributes `& RS` (51), `& Mixture` (30), `& Random` (22), macros Full
Factorial / Factorial to Degree / Polynomial to Degree / Response Surface /
Scheffe Cubic. Reports: Summary of Fit (RSquare, RSquare Adj, Root Mean
Square Error, Mean of Response, Observations (or Sum Wgts)); Analysis of
Variance (Model / Error / C. Total); Parameter Estimates (Term, Estimate, Std
Error, t Ratio, Prob>|t|); Effect Tests (Source, Nparm, DF, Sum of Squares,
F Ratio, Prob > F); Sequential (Type 1) Tests; Lack Of Fit (Pure Error, Max
RSq — "the limit of R-square improvement due to changing functional form");
Expanded Estimates ("for a nominal effect with k levels the Parameter
Estimates table contains the k-1 parameters, the Expanded Estimates table the
effect coefficients for all k levels" → effect coding); Effect Summary
(LogWorth, FDR LogWorth / FDR PValue); Least Sq Mean ("other regressors set
to neutral values"), LSMeans Student t / Tukey HSD / Dunnett; Zeroed /
Biased / Singularity Details; Press; Studentized Residuals; Hats; Cook's D;
Indicator Parameterization Estimates; Scaled Estimates ("continuous factors
centered by mean, scaled by range/2"); Center Polynomials. "Type III" does
not occur: the Effect Tests are the default and Sequential tests the option.

### Decisions

* Own design matrix (not StatsModels): nominal columns get k−1 effect-coded
  columns named `a[level]` (last level = −1), crossings are products named
  `a[L]*b[M]`, nesting `b[a]` multiplies b's coding by the indicator of each
  a level (`b[M](a=L)`, Nparm = (k_b−1)·k_a), continuous pieces of polynomial
  (continuous × continuous) terms are centred by their means when
  `center_polynomials` (default). Continuous = modeling type `:Continuous`
  with numeric data; everything else nominal with sorted levels.
* Rank and Zeroed: columns are admitted in model order and a column is
  zeroed when it is a linear function of the columns before it (the
  reference's ordering convention); estimates, standard errors and the
  covariance come from the retained columns.
* Effect Tests = increase in SSE when the effect's columns leave the model,
  DF = rank drop (Nparm may exceed DF). Sequential tests add effects in
  order. Lack Of Fit from replicate rows (identical values of every used
  column); omitted when pure-error df is 0 or equals the error df. Expanded
  Estimates add the last level of each nominal main effect with
  se = √(c'Vc). Effect Summary sorts by LogWorth = −log10 p with
  Benjamini-Hochberg FDR p-values. Leverage hᵢ = xᵢ'(X'X)⁻xᵢ, studentized
  residual eᵢ/(RMSE√(1−hᵢ)), Cook's D = eᵢ²hᵢ/(p·MSE(1−hᵢ)²), Press =
  Σ(eᵢ/(1−hᵢ))².
* LSMeans for nominal (non-nested) effects: continuous at their means
  (centred pieces at 0), other nominal effects at 0, nesting indicators at
  1/k; standard errors from the covariance; `lsmeans_differences` offers
  Student's t and Tukey HSD on the LSMeans (Dunnett deferred: the reference
  uses a factor-analytic approximation for LSMeans).
* `& Random` and `& Mixture` are rejected (mixed models and mixture designs
  come later); `& RS` is recorded but the Response Surface report is
  deferred. Indicator Parameterization and Scaled Estimates deferred.
  `predict` extends `StatsAPI.predict`.

### API

```julia
parse_effect("a*b" | "b[a]" | "x & RS"), effect_label, Effect
effects_full_factorial / effects_factorial_to_degree / effects_polynomial_to_degree / effects_response_surface
fit_model(dt, y, effects; level = 0.95, center_polynomials = true) -> FitModelResult
predict(fit, dt); lsmeans(fit, effect) -> LSMeansTable; lsmeans_differences(fit, effect; method = :student | :tukey, alpha)
```

### Goldens (`test/golden/fitmodel.jl`)

Continuous model = `fit_linear` (GLM.jl); one nominal factor: estimates
3.6 / −0.6 / 2.4, expanded −1.8, se √(10/75·4.4), Effect Test = one-way F,
LSMeans = level means with se √(MSE/n), Tukey LSMeans p-values = Compare
Means; balanced 2×2×2: SS 200 / 450 / 50, MSE 2, F 100 / 225 / 25,
sequential = effect SS, Lack Of Fit of the additive model F = 25 and
Max RSq = 1 − 8/708, nested B[A] SS 500 with Nparm 2; polynomial
y = 1 + 2x + 3x² recovered (centred: −35.75 / 23 / 3); duplicate column
zeroed with DF 0. QFStats suite: 715 assertions.

## 8. Item 5 — Nominal / Ordinal Logistic and Generalized Linear Model (implemented 2026-11-01)

### Evidence (Observed)

Scripts: `Personality("Nominal Logistic")`, `Personality("Ordinal Logistic")`,
`Freq(:count)` for grouped data, `Validation(:col)`; `Personality("Generalized
Linear Model"), GLM Distribution("Poisson" | "Normal" | "Binomial"), Link
Function("Log" | "Logit"), Offset(:col), Overdispersion Tests and Intervals(0|1),
"Firth Bias-adjusted Estimates"n(0)`; run options `Likelihood Ratio Tests(1)`,
`Wald Tests(0)`. String table: Whole Model Test (Difference / Full / Reduced,
-LogLikelihood, DF, ChiSquare, Prob>ChiSq), RSquare (U) ("to 1 if all actual
responses have fitted probabilities of 1"), AICc, BIC, Observations (or Sum
Wgts), Lack Of Fit (Saturated / Fitted; cell-count warnings), Parameter
Estimates "For log odds of", Effect Likelihood Ratio Tests (Nparm, L-R
ChiSquare), Effect Wald Tests (Wald ChiSquare), Unit / Range Odds Ratios,
Confusion Matrix, ROC / Lift (P3), Intercept[k] / Cum[k] (ordinal), GLM
distributions Normal / Binomial / Poisson / Exponential, links Identity /
Logit / Probit / Log / Reciprocal / Power, Deviance and Pearson goodness of
fit, Overdispersion, Profile Likelihood, Firth, Convergence Failure messages.

### Decisions (Inferred where the tree is silent)

* Nominal logistic: last response level is the reference,
  log(P(levelⱼ)/P(level_k)) = x'θⱼ on the shared effect-coded design
  (`_model_frame`), Newton-Raphson with the analytic gradient and Hessian,
  step halving, frequency weights. Ordinal: cumulative logit
  P(Y ≤ levelⱼ) = F(Intercept[j] + x'β) with one slope vector (analytic
  gradient, finite-difference Hessian), started from the cumulative
  proportions. Reduced model = intercepts only (marginal proportions).
* RSquare (U) = 1 − (−LL full)/(−LL reduced); AICc / BIC with the number of
  free parameters and N = Σ frequencies; Lack Of Fit against the saturated
  model on the unique profiles of the model columns, DF = G(k−1) − params,
  omitted when every row is its own profile. Effect LR tests refit without
  the effect; Wald tests use θ'V⁻¹θ on the effect's parameters. Odds
  ratios (two-level nominal response, continuous single terms): unit e^β,
  range e^{β·range}. Parameter limits are Wald.
* GLM: GLM.jl IRLS on the same design (`glm(X, y, dist, link; wts, offset)`),
  Bernoulli for Binomial (event = first level or 1), Gamma for Exponential
  with the dispersion fixed at 1 in the likelihood; Pearson χ² =
  Σw(y−μ)²/V(μ), deviance from GLM.jl; "Overdispersion Tests and Intervals"
  scales standard errors by √(Pearson/df); effect tests by likelihood-ratio
  refits; Whole Model Test from `nullloglikelihood`.
* Deferred (reference-present): Firth bias adjustment, profile-likelihood
  limits, Validation column, ROC / Lift (P3), Nominal logistic with
  `& Random`.

### API

```julia
fit_logistic(dt, y, effects; personality = :auto | :nominal | :ordinal, freq, level, center_polynomials) -> LogisticResult
predict_probabilities(fit, dt)
fit_glm(dt, y, effects; distribution = :normal | :binomial | :poisson | :exponential, link = :auto | :identity | :logit | :probit | :log | :reciprocal | :power, power, offset, freq, overdispersion, level) -> GLMResult
```

### Goldens (`test/golden/logistic.jl`, `test/golden/glm.jl`)

Binary nominal logistic equals `GLM.glm(X, y, Bernoulli(), LogitLink())`
(estimates 1e-6, standard errors 1e-5, log-likelihoods, whole-model χ²);
ordinal with two levels equals the binary fit; frequency 2 equals duplicated
rows; the single-effect LR test equals the Whole Model Test; three-level
multinomial recovers the simulated slope; ordinal intercepts increase;
grouped data give a Lack Of Fit test. GLM: Normal / identity equals
`fit_model`; Binomial / logit equals `fit_logistic`; Poisson with offset
equals a direct GLM.jl call, Pearson χ² by hand, overdispersion scales SEs
by √φ; Exponential likelihood Σ(log μ + y/μ). QFStats suite: 805
assertions.

## 9. Item 9, pass 1 — Design of experiments (implemented 2026-11-01)

### Evidence (Observed)

Script grammar in the samples (`DOE(Custom Design, …)` 42×, `Evaluate Design`
35×, `Full Factorial Design` 8×, `Definitive Screening Design` 7×, `Screening
Design` 6×, `Response Surface Design` 5×, `Space Filling Design` 4×, `Mixture
Design`, `Augment Design`, `Covering Array`, `Choice Design`, `Taguchi Arrays`,
`MaxDiff Design`): `Add Response(Maximize | Minimize | Match Target | None,
"Y", lo, hi, importance)`, `Add Factor(Continuous, lo, hi, "X", changes)` /
`Add Factor(Continuous, {lo, hi}, "X", 0)` (full factorial) / `Add
Factor(Categorical, {"a", "b"}, "X", 0)` / `Add Factor(Blocking, runs, "B")`,
`Add Term({i, 0})` (intercept), `Add Term({i, 1})`, `Add Term({i, 1}, {j, 1})`,
`Add Term({i, 2})`, `Add Alias Term`, `Add Potential Term`, `Set Random
Seed`, `Number of Starts`, `Set Sample Size`, `Optimality Criterion(Make
D-Optimal | I-Optimal | A-Optimal | Alias Optimal Design)`, `Make
Design(choice)`, `Center Points`, `Replicates`, `Set Axial Choice`, `Number
of Extra Runs`, `Set Run Order(Randomize | Sort Left to Right | Keep the
Same)`, `Simulate Responses`, `Save X Matrix`, `Make Table`; design tables
carry a "Pattern" column ("++−−−"), factor columns with `Coding({lo, hi})`,
and "DOE Dialog" / "Model" / "Evaluate Design" table scripts. "Reactor 8
Runs" (`Make Design(1)` for 5 factors) stores the pattern set
{++−−−, −++−+, +−+−−, −+−+−, −−++−, −−−−+, +++++, +−−++} ⇒ generators
D = ABC, E = BC; "Plackett-Burman" is `Make Design(3)` ⇒ the screening
list is fractional factorials first (8, 16 runs), then Plackett-Burman, then
the full factorial. Evaluate Design vocabulary: Design Diagnostics (D / G / A
Efficiency, Average Variance of Prediction), Power Analysis (Anticipated
Coefficient / RMSE, Significance Level), Estimation Efficiency (Fractional
Increase in CI Length, Relative Std Error of Estimate), Alias Matrix, Color
Map On Correlations, Confounding Pattern / Aliasing of Effects.

### Decisions (Inferred where the tree is silent)

* Factors / responses / terms mirror the grammar (`continuous_factor`,
  `categorical_factor`, `blocking_factor`, `discrete_numeric_factor`,
  `doe_response`, `ModelTerm`, `main_effects_model`, `interactions_model`,
  `rsm_model`). Coded model matrices use [−1, 1] for continuous factors and
  the Fit Model effect coding for nominal ones; every design returns a
  `DataTable` (Pattern, factors in natural units, empty responses, "DOE
  Dialog" and "Model" scripts, factor metadata) plus the coded rows.
* Full factorial: all level combinations, centre points per nominal
  combination, replicates, run order (randomize with seed, sort, keep).
* Screening: generator catalog for 8 / 16 / 32 / 64 runs (minimum
  aberration; the 8-run designs follow the reference's observed assignment
  ABC, BC, AC, AB), resolution and defining relation computed from the
  generators, aliasing of main effects and two-factor interactions;
  Plackett-Burman 12 / 20 / 24 from the classical generating rows (only the
  smallest that fits is listed); patterns use the reference's "−" / "+".
* Response surface: CCD with axial `:rotatable` ((2^k)^{1/4}),
  `:orthogonal`, `:on_face` (1), `:uniform_precision` (tabulated centre
  points), optional inscribing; Box-Behnken from all pairs (3–5 factors) or
  the standard triples (6–7); axial runs patterned `a` / `A`.
* Custom design: coordinate exchange over a 5-point grid per continuous
  factor and the levels of nominal factors, random starts from the seed,
  D-optimality (log |X'X|) or I-optimality (average prediction variance over
  a grid / sampled region); blocking factors assigned in order with their
  runs per block; alias terms recorded; efficiencies attached.
* Evaluate Design: D = 100·|X'X|^{1/p}/n, A = 100·p/(n·tr(X'X)⁻¹),
  G = 100·√(p/n)/max_x √(x'(X'X)⁻¹x) over the region, average variance =
  n·mean(x'(X'X)⁻¹x), power from the noncentral t with δ = coef/(RMSE·se),
  relative std error √((X'X)⁻¹ᵢᵢ), fractional CI increase √n·se − 1,
  correlation matrix of model and alias columns, alias matrix (X'X)⁻¹X'Z.
  Saturated designs report NaN power.

### Goldens (`test/golden/doe.jl`)

2³ patterns and sort order; 2×3 and three-level factors; centre points /
replicates; the reference 2^(5−2) pattern set, its generators and aliasing;
16-run resolution V with X'X = 16I; Plackett-Burman X'X = 12I; CCD axial
values (√2, 1, orthogonal formula, uniform-precision centre points),
inscribing; Box-Behnken 12 + 3 and 48 runs; D-optimal 8-run and 4-run designs
at 100 % efficiency; I-optimal quadratic design with centre points; blocking
assignment; Evaluate Design on the 2³ (D = A = G = 100, FICL 0, power from
NoncentralT, identity correlations, zero alias matrix, average variance =
mean(1 + Σx²)). QFStats suite: 893 assertions.

### Pass 2 (2026-11-01): Definitive Screening, Mixture, Space Filling

Evidence (Observed): `DOE(Definitive Screening Design, {…, Number of Extra
Runs(n), Show Blocking Options(a, b), Make Design})`, "No aliasing between any
main effects or two-factor interactions", "Number of Runs must be a multiple
of 2"; Mixture Design Type = Optimal / Simplex Centroid / Simplex Lattice /
Extreme Vertices / ABCD / Space Filling, "Please supply at least three
factors", `Change Factor Settings(i, lo, hi, "X")`, `Add Constraint`, "Find
Subset" (D-optimal subset of the extreme vertices), mixture model effects
`:X & RS & Mixture` with pairwise products ("Donev Mixture Data");
`Space Filling Design Type(Latin Hypercube | Fast Flexible Filling, n)`, `FFF
Optimality Criterion("MaxPro")`, types Sphere Packing / Latin Hypercube /
Uniform / Minimum Potential / Maximum Entropy / IMSE Optimal / Fast Flexible
Filling.

Decisions (Inferred): `definitive_screening_design` builds [C; −C; 0] from a
conference matrix of order m = k + extra runs (rounded up to even): the Paley
construction when m − 1 is an odd prime (symmetric for 1 mod 4,
skew-symmetric for 3 mod 4; exactly orthogonal), else a
near-conference matrix from a seeded coordinate-exchange search
(`info[:orthogonal]`, `:construction`); the model is main effects plus
squares. The desktop builder offers only available exact constructions;
its saved executable Model script starts with main effects because a minimal
design can be saturated for all squares. `fit_definitive_screening` supports
main effects, main effects with all squares, or forward BIC selection of
squares/interactions with all main effects retained. Candidate comparisons
use one complete, non-excluded row set and added terms retain at least two
error degrees of freedom. This is QingFeng's open two-stage fitting algorithm.
`mixture_design`: simplex centroid (subsets up to `degree`),
simplex lattice ({k, levels}), extreme vertices (XVERT enumeration of the
bounded simplex plus the overall centroid; face centroids and linear
constraints deferred); tables hold proportions, the model script is the
Scheffé form with `No Intercept(1)`. `space_filling_design`: maximin Latin
hypercube (levels evenly spaced across the range, best of 50 seeded starts),
sphere packing (coordinate exchange maximizing the minimum distance), uniform
(minimizing the centred L2 discrepancy) and fast flexible filling (k-means
centroids of a seeded random sample; MaxPro deferred).

Goldens: Paley order 6 (C'C = 5I), 6-factor DSD with X'X = diag(13, 10…) and
main effects orthogonal to all two-factor interactions, 5 factors → 13 runs,
4 factors → 9 runs by search with fold-over pairs, extra runs 2 → order 6;
simplex centroid 7 / 3 / 6 points, lattice {3, 2} = 6 and {3, 3} = 10, the
reference's bounded example (0.1–0.5, 0.1–0.7, 0–0.7) gives exactly the six
XVERT vertices; LHS columns are permutations of the levels, sphere packing
≥ LHS minimum distance, uniform ≤ LHS discrepancy, FFF inside the cube.
QFStats suite: 938 assertions.

### Additions for the platform layer (2026-11-02)

`design_script(kind, responses, factors, terms; directives)` emits the
`DOE(<kind>, {…, Make Table})` statement for any kind (the platform's Evaluate
Design script); `code_value(f, v)` codes a natural value ([−1, 1] for
continuous factors, the level index for nominal and discrete numeric ones, the
block number for blocking) so existing design tables can be evaluated.
Goldens: coded values at low / mid / high and by level, the Evaluate Design
statement text, a directive before `Make Table`.

### Fixed-run augmentation (2026-11-07)

`augment_design(table, factors, terms; runs, criterion, starts, seed, run_order)`
adds D- or I-optimal trials while fixing all original settings. Non-excluded
original rows contribute to the information matrix; excluded rows remain in
the output. New responses and other non-factor cells are missing. Only new
rows are reordered. The source data, properties, scripts and row states are
copied. A Design Stage column marks the additions. The optimizer uses the
Custom Design finite grid and can repair a singular starting model before
optimizing the unregularized criterion. This is not a guarantee of a global optimum.

### Deferred (reference-present)

Simulate Responses, two-level categorical factors and
blocks in definitive screening, ABCD and constrained / face-centroid mixture
designs with the D-optimal subset, FFF MaxPro, Minimum Potential / Maximum
Entropy / IMSE space filling, Covering Array, Choice / MaxDiff, Taguchi
arrays, hard-to-change factors and split plots, disallowed combinations and
linear constraints, A- and Alias-optimality, the Coding / Design Role /
Factor Changes column properties (QFData), Fraction of Design Space and
prediction-variance plots (P3).

## 10. Item 7 — Power, sample size, margin of error (implemented 2026-11-01)

### Evidence (Observed)

Calculator titles in the string table: Power for One Sample Mean, Two
Independent Sample Means, Two Correlated Sample Means, One / Two Independent
Sample Proportions, One / Two Independent Sample Variances, One Sample
Equivalence of Means, Two Independent Sample Equivalence, One / Two
Independent Sample Counts Per Unit, ANOVA; Margin of Error for One Sample
Mean / One Sample Proportion / Two Independent Sample Means; Sigma Quality
Level; Reliability Demonstration (item 8). Formulas in
`Resources/Builtins/`: `Power_One_Sample_Equivalence.jsl` and
`Power_Two_Independent_Samples_Equivalence.jsl` (qL = (δ − lower)/se,
qU = (δ − upper)/se; z form Φ(z_α − qU) − Φ(z_{1−α} − qL); t form
T(−t_{1−α}; ν, qU) − T(t_{1−α}; ν, qL); one-sided non-inferiority /
superiority margins), `Power_Two_Correlated_Sample_Means.jsl` (se =
√(σ₁² + σ₂² − 2ρσ₁σ₂)/√n, z or noncentral t with n − 1 df),
`Power_ANOVA.jsl` (1 − F(F_{1−α}(k−1, k(n−1)); k−1, k(n−1), λ)),
`Power_One_Sample_Counts_Per_Unit.jsl` (exact Poisson: critical values from
Poisson(n·λ₀), power under Poisson(n·λ₁)),
`Power_Two_Independent_Samples_Counts_Per_Unit.jsl` (W3 of Gu et al. 2008:
normal on the log ratio with σ = √(1/(n₁λ₁) + 1/(n₂λ₂))),
`CIWidth_One_Sample_Counts_Per_Unit.jsl` (chi-square interval:
χ²_{α/2}(2x)/(2n) to χ²_{1−α/2}(2x+2)/(2n)),
`Margin_of_Error_Two_Independent_Sample_Counts_Per_Unit.jsl`
(z·√(λ₁/n₁ + λ₂/n₂)), `Sigma_Quality_Level.jsl` (max(0, Φ⁻¹(1 −
defects/n) + 1.5)); `Samples/Scripts/Calculators/SampleSizeForConfidenceIntervals.jsl`
(n = (zσ/E)², n = z²p(1−p)/E²). `Sample_Size_Explorer_Functions.jsl` is UI
plumbing only; the means / proportions / variances explorers carry no formulas
in the installed tree.

### Decisions

* Observed formulas implemented as read. Means (Inferred, standard):
  noncentral t with ncp = |δ|√n/σ (one sample), |δ|/√(σ₁²/n₁ + σ₂²/n₂)
  with pooled df for equal σ and Satterthwaite otherwise (two samples); z
  versions on request. Proportions: one sample by the exact binomial
  critical region (each tail ≤ α/2) or the normal approximation with the
  null standard error for the critical value and the alternative standard
  error for the power; two samples by the pooled-null normal approximation.
  Variances: χ² and F with the ratio scaling. Sample sizes by integer
  bisection on the monotone power function (`sample_size`).
* Returned as `PowerResult` (power, α, sides, sample sizes, method, details
  such as noncentrality and critical values) and `MarginResult`.

### API

```julia
power_one_mean(n; delta, sigma, alpha, sides, method)        power_two_means(n1, n2; delta, sigma1, sigma2, …)
power_paired_means(n; delta, sigma1, sigma2, rho, …)         power_one_proportion(n; p0, p1, …, method = :exact | :normal)
power_two_proportions(n1, n2; p1, p2, …)                     power_one_variance(n; sigma0, sigma1, …)
power_two_variances(n1, n2; ratio, …)                        power_equivalence_one_mean(n; delta, sigma, margin | lower, upper, kind, method)
power_equivalence_two_means(n1, n2; …)                       power_counts_per_unit(n; lambda0, lambda1, …)
power_two_counts_per_unit(n1, n2; lambda1, lambda2, …)       power_anova(n; means, sigma, alpha)
sample_size(f; power) and sample_size_* wrappers             margin_of_error_one_mean / _one_proportion / _two_means
ci_width_counts_per_unit, margin_of_error_two_counts_per_unit, sample_size_for_margin_one_mean / _one_proportion, sigma_quality_level
```

### Goldens (`test/golden/power.jl`)

One-sample z power 0.8075 at n = 32, δ/σ = 0.5; two-sample t 0.8015 at
n = 64 and sample size 64; ANOVA with two groups equals the two-sample t;
paired with ρ = 0 equals one sample with σ√2; exact binomial critical value
20 of 30 at p₀ = 0.5 (power 0.7304 at p₁ = 0.7); χ² power 0.923 for σ₁/σ₀ =
1.5, n = 30; equivalence z power 0.3662 (n = 50, ±0.3, σ = 1) and the
Observed non-inferiority / superiority forms; Poisson power 0.8435 (n = 10,
λ₀ = 1, λ₁ = 2); interval sample sizes 97 and 385 (323 at p = 0.3); Poisson
interval width 13.595 at x = 10; sigma quality level 4.0758 for 5 defects in
1000. QFStats suite: 1014 assertions.

### Deferred

Reliability Test Plan / Demonstration (item 8), power curves and the
explorer profilers (P3), simulated power for designs (DOE Simulate), OC
curves (control charts, P3).

## 11. Item 6 — Multivariate methods (implemented 2026-11-01)

### Evidence (Observed)

Platforms in the samples: Multivariate (25 files; `Estimation Method("Row-wise"
| "Pairwise" | "Default")`), Hierarchical Cluster (10; `Method("Ward")`,
`Standardize Data(1)`, `Number of Clusters(k)`, `Cluster Summary`), Principal
Components (9; `Estimation Method`, `Eigenvalues(1)`, `Loading Plot`),
Partial Least Squares (7; `Method(NIPALS)`, `Initial Number of Factors`,
`Number of Factors`, `Set Random Seed`, `No Intercept(1)`), Discriminant (4;
`Show Classification Counts`), K Means Cluster (3; `Number of Clusters`),
Factor Analysis (2; `Variance Estimation("Pairwise")`), Normal Mixtures (1).
String table: Pairwise / REML correlations, Covariance Matrix, Inverse and
Partial Correlations, Spearman's ρ, Kendall's τ, Hoeffding's D, Cronbach's α
and Standardized Alpha, Outlier Analysis with Mahalanobis / Jackknife
Distances / T², "Hotelling's T² Test" with "Specify mean vector for null
hypothesis"; Principal Components on Correlations / Covariances / Unscaled
with Eigenvalues, Percent, Cum Percent, Eigenvectors, Loading Matrix; Factor
Analysis with Principal Axis / Maximum Likelihood, Varimax / Quartimax /
Equamax / Promax, Communalities, Rotated Factor Loading; Discriminant with
Linear (Common Covariance) / Quadratic (Different Covariances) / Regularized /
Wide Linear, Canonical, Misclassification, Prior Probabilities, Mahalanobis
squared distances; Hierarchical Cluster methods Ward / Average / Centroid /
Single / Complete, Dendrogram, Cubic Clustering Criterion; K Means; PLS with
NIPALS / SIMPLS, van der Voet, KFold / Leave-One-Out, Variable Importance
(VIP), Percent Variation Explained, Root Mean PRESS. "Canonical Corr" only
appears inside the Manova canonical report (no standalone canonical
correlation platform).

### Ecosystem decisions (approved plan + the user's forwarded review, 2026-11-01)

* Used: MultivariateStats.jl — PCA as a cross-check (own eigen decomposition
  reports the reference's Loading Matrix = eigenvector × √λ), maximum-
  likelihood factor analysis (`fit(FactorAnalysis; method = :cm)`), LDA
  projection as a cross-check of the canonical direction; Clustering.jl —
  `hclust` (single, average, complete, ward) and `kmeans` (k-means++ with a
  seeded RNG, best of several starts); StatsBase.jl — `corspearman` /
  `corkendall` cross-checks.
* Own code (no mature reference-faithful package): orthomax rotations
  (varimax γ = 1, quartimax 0, equamax k/2, with Kaiser normalization) and
  promax; principal-axis factoring (SMC start, iterated communalities);
  linear / quadratic / regularized discriminant analysis (λ toward the pooled
  covariance, γ toward the diagonal), posteriors, Mahalanobis distances,
  classification counts, canonical analysis from the generalized eigenproblem
  of (Sb, Sw); centroid linkage by Lance-Williams (Clustering.jl has none);
  PLS NIPALS and SIMPLS with seeded K-fold / leave-one-out Root Mean PRESS
  selection, VIP, coefficients in original units; Spearman (t
  approximation), Kendall τ-b (normal approximation), Hoeffding's D
  (Hollander-Wolfe with SAS tie handling; no p-value yet); Cronbach's raw and
  standardized α with item deletion; Mahalanobis / jackknife distances and T²
  with Beta-distribution limits; one-sample Hotelling's T².
* Not adopted from the forwarded review: Rotations.jl (3-D rigid rotations,
  not factor rotations), MLJ / MLJBase (K-fold and LOO are forty seeded
  lines here), Bootstrap.jl, CovarianceEstimation.jl, Distances.jl,
  Psychometrics.jl, RCall. FactorRotations.jl and
  PartialLeastSquaresRegressor.jl exist in the registry and may serve as
  optional cross-checks later; they are not dependencies.

### Goldens (`test/golden/multivariate.jl`)

Two-variable PCA eigenvalues 1 ± |r| and eigenvectors ±1/√2, covariance PCA
equal to MultivariateStats; factor structure recovered under varimax
(principal axis and maximum likelihood); orthogonal rotation matrix;
discriminant on three separated groups with ≤ 3 misclassified, posteriors
summing to one, equal priors ⇒ nearest Mahalanobis, canonical direction
collinear with MultivariateStats LDA, λ = 1 regularized = linear; Ward,
average, centroid, single, complete and k-means recover three clusters;
PLS exact fit recovers the coefficients and intercept, 100 % variation
explained, VIP mean of squares 1, orthogonal scores, SIMPLS = NIPALS on the
first factor, two-response coefficients; Spearman / Kendall equal StatsBase,
τ-b = 5/√30 with one tie, Hoeffding's D = 1 for monotone data and ≈ 0 for
independent samples; Cronbach raw and standardized α by formula; Σd² = p(n−1);
Hotelling T² by formula and 0 at the sample mean. QFStats suite: 1115
assertions.

### Additions for the platform layer (2026-11-02)

* `multivariate(…; level = 0.95)` now carries `probability` (Correlation
  Probability: two-sided t on n − 2 df per pair), `lower` / `upper` (CI of
  Correlation: Fisher z with 1/√(n − 3); Inferred, the standard forms) and
  `level`.
* Canonical analysis fix: the P2 kernel took the eigenvalues from the
  mean-square matrices (between / (G − 1), within / (n − G)), which scales λ
  by (n − G)/(G − 1) and inflated the canonical correlations; the P2 golden
  only checked ordering and direction. The eigenvalues are now those of W⁻¹B
  (SSCP), ρ² = λ / (1 + λ), coefficients scaled to unit pooled within-group
  variance; `DiscriminantResult.actual` holds the group index of every row.
* `canonical_tests(res)`: the Canonical Details likelihood ratios Λₖ =
  ∏ᵢ≥ₖ 1/(1 + λᵢ) with Rao's F on (p − k + 1)(q − k + 1) numerator df and
  the CANDISC denominator (error df n − G fixed across rows; Inferred).
  `manova_tests(res)`: Wilks' Lambda (Rao's F), Pillai's Trace,
  Hotelling-Lawley and Roy's Max Root (upper-bound F) for the grouping.
* `clustering_history(res; labels)`: Number of Clusters, Distance, Leader,
  Joiner from the merge matrix (lowest original row of each cluster or its
  label; Leader the lower one, Inferred). `KMeansResult.stds`: within-cluster
  standard deviations in original units.
* Goldens added: Fisher limits and the t probability by formula; two groups —
  Wilks, Pillai, Hotelling-Lawley and Roy give one F equal to λ(n − p − 1)/p
  and ρ₁² equals the R² of the group indicator regressed on the covariates;
  three groups — numerator df 6 / 2 and denominator df 230 / 116 for n = 120,
  p = 3; single-linkage history on 0, 1, 5, 6.5, 20 (distances 1, 1.5, 4,
  13.5; leaders 1, 3, 1, 1); k-means SDs by `std`. QFStats suite: 1655
  assertions.

### Deferred (reference-present)

REML correlations with missing data, Hoeffding's D p-values, Normal Mixtures
and Latent Class clustering, Cubic Clustering Criterion, van der Voet test,
Wide Linear discriminant, the Manova personality under Fit Model (the four
MANOVA statistics for one grouping are in `manova_tests`), dendrogram /
scatterplot-matrix / loading-plot graphics (P4).

## 12. Item 8 — Reliability and survival (implemented 2026-11-01)

### Evidence (Observed)

Platform usage in the installed tree: Life Distribution (10 sample files),
Survival (9), Fit Life by X (7), Fit Parametric Survival (5), Fit Proportional
Hazards (2), Recurrence Analysis (4), Reliability Growth (10), Degradation (7),
Reliability Forecast (4); 52 reliability sample tables under
`Samples/Data/Reliability` (goldens are
textbook data). Grammar: `Y(:Time)` or `Y(:YLow, :YHigh)` (interval
censoring), `Censor(:Censor)`, `Censor Code(1)` (the value that marks a
censored row), `Freq`, `Grouping`, `Scale(Nonparametric|Weibull)`,
`Interval Type(Simultaneous)`, `Confidence Interval Method(Likelihood|Wald)`
(tooltip: "The default is Wald, but you can select Likelihood instead"),
`Distribution(LogNormal|Weibull)`, `Fit All`, `Select Distribution`.
String table — Survival: Product-Limit Survival Fit, Number failed, Number
censored, Quantiles (Median Time, 25% Failures, 75% Failures), Tests Between
Groups with Log-Rank and Wilcoxon ("the Wilcoxon rank scores are the simple
ranks of the data … equivalent to the Mann-Whitney test" with two levels),
Survival / Failure / SurvStdErr / At Risk, Show Confid Interval, Show
Simultaneous CI, "Nair", Biased, Exponential / Weibull / LogNormal Fit and
Plot, Competing Causes, "The data supports no intervals where the survival is
estimable". Life Distribution: Nonparametric Estimate, Turnbull Estimate,
Parametric Estimate - ^DIST, Covariance Matrix, Distribution / Quantile /
Hazard / Density Profiler, Statistics, Fitting ^DIST, -2Loglikelihood, AICc,
BIC, Number of Parameters, Model Comparisons, Comparison Criterion,
Convergence, Event Plot, MTTF ("MRLF and MTTF do not exist", "Nonparametric
MTTF requires nonnegative values"), the menu Lognormal, Weibull, Loglogistic,
Frechet, Exponential, Normal, SEV, Logistic, LEV, Generalized Gamma, TH
(threshold), ZI (zero-inflated) and DS variants, Weibayes, Bayesian
Estimates, "Weibull ^Alpha", "Weibull ^Beta", location, scale. Fit Life by X:
Nested Model Tests (No Effect, Regression, Location, Location and Scale),
Relationship (Arrhenius Celsius / Fahrenheit / Kelvin, Eyring Celsius /
Fahrenheit / Kelvin, Voltage, Linear, Log, Reciprocal, Sqrt, Box-Cox, Custom),
Acceleration Factor, Loglinear Sigma, "Cannot fit model, because
transformation generates missing values", "Analysis must exclude groups that
are all right censored to continue Nested Model Tests". Fit Proportional
Hazards: Whole Model (LogLikelihood Difference / Full / Reduced, Number of
Events, Number of Censorings, Total Number, ChiSquare, Prob>Chisq), Parameter
Estimates, Effect Likelihood Ratio Tests, Effect Wald Tests, Risk Ratios
("Per unit change in regressor", "Per change in regressor over entire
range", "Risk Ratios for ^EFFECTNAME Level1/Level2"), Baseline Survival at
mean, Baseline Surv Table, Iteration History. Neither Efron nor Breslow (nor
Greenwood or Hall-Wellner) appears anywhere in the string table.
Builtins: `Reliability_Nonparametric_Demonstration.jsl` — `fq = F Quantile(α,
2(n−r), 2(r+1))`, `sfq = (n−r)/(r+1)·fq`, demonstrated reliability
`sfq/(1+sfq)` (= the Clopper-Pearson lower bound);
`Reliability_Parametric_Demonstration.jsl` — `lprob = −log(sfq/(1+sfq))`,
Weibull test time `demo·(−lprob/log R)^(1/β)`, Lognormal
`demo·exp((Φ⁻¹(1−e^{−lprob}) − Φ⁻¹(1−R))/σ)`; `Reliability_Life_Testing.jsl`
— the quantile / failure-probability precision of a Type I censored test from
the expected information, `sigapprox = sqrt((Imu + 2·Imusig·z + Isig·z²)/(n·β²))`
(quantile) or `/n` (probability), responses one-sided lower
`1 − exp(z_{1−conf}·s)`, one-sided upper `exp(z_conf·s) − 1`, two-sided
interval ratio `exp(z_{1−α/2}·s)` and difference `exp(z s) − exp(−z s)`, and
the failure-probability analogues `F(z) − F(z − z_conf s)`, `F(z + z_conf s)
− F(z)`, `sqrt(F(z+)/F(z−))`, `F(z+) − F(z−)`, with the explicit Lognormal
closed forms (`EL2mu = Φ(ρ)`, `EL2musig = −2φ(ρ)`, `EL2sig = 3(Φ − ρφ) − Φ`,
`M0 = h(h − ρ)`, `M1 = ρM0 + h`, `M2 = ρ²M0 + 2ρh`, `I = EL2 + R·M`);
`Reliability_Life_Reference.jsl` — tabulated Weibull inverse information over
ρ ∈ [−13.816, 2.626] (step 0.001) with the commented derivation `I11 = EL2mu +
R·M0` etc.

### Decisions (Inferred where the tree is silent)

* Censoring: one response column with `censor_code` ⇒ exact or right
  censored; two columns ⇒ exact (equal bounds), interval, left (missing
  lower) or right (missing upper) — the reference encodes the interval format
  through its `Censor Code` column, which the tree does not document.
  Frequencies must be positive integers.
* Product-limit: Kaplan-Meier with Greenwood variance; `stderr` is the
  standard error of S (SurvStdErr); pointwise limits on the log(−log S) scale
  with z_{1−α/2}; the simultaneous band is Nair's equal-precision band on the
  same scale with critical value Φ⁻¹(1 − α/4) (the law of the supremum of a
  Brownian motion; 2.2414 at 95 %). Median / 25 % / 75 % failure times are the
  first times with S ≤ 0.5 / 0.75 / 0.25; their limits the first times where
  the lower / upper pointwise limit reaches the target (Brookmeyer-Crowley).
  Mean = restricted mean to the largest observed time with the
  Klein-Moeschberger standard error; `mean_biased` when the largest time is
  censored. Log-Rank and Wilcoxon are the weighted k-sample tests (weights 1
  and the number at risk — Gehan's generalization, which reduces to
  Mann-Whitney without censoring as the tooltip says), hypergeometric
  covariance with ties, df k−1.
* Life Distribution: nine families as location-scale families of a
  standardized kernel (SEV, Normal, Logistic, LEV; on log time for Weibull,
  Lognormal, Loglogistic, Frechet; Exponential = Weibull with σ = 1). Censored
  MLE by Nelder-Mead followed by finite-difference Newton over (μ, log σ);
  observed information by central differences; Wald intervals (log scale for
  positive parameters); profile-likelihood intervals (`ci_method =
  :likelihood`) by bisection on the profiled likelihood at χ²₁(level)/2.
  Reported parameters: Weibull α = e^μ and β = 1/σ (delta-method standard
  errors; α listed first — the order of the string table), Exponential Scale
  θ, otherwise Location and Scale. Model Comparisons by AICc / BIC / −2ℓ with
  n = Σ freq. Profilers (failure probability, quantile, hazard, density) and
  MTTF use the delta method (logit scale for probabilities, log scale for
  positive quantities). MTTF is Inf for Frechet / Loglogistic with σ ≥ 1. The
  Nonparametric Estimate is the product-limit table for exact / right-censored
  data; Turnbull is deferred.
* Fit Life by X: μ = β₀ + β₁·g(x) with a common σ; the Location and
  Location-and-Scale models use the distinct values of x; Nested Model Tests
  compare each model with the next simpler one (Regression vs No Effect,
  Location vs Regression, Location and Scale vs Location); a level without
  failures suppresses the per-level models with the reference's message.
  Arrhenius transforms use 11604.5181 / T(K) so the slope is an activation
  energy in eV (the constant is not in the tree); Voltage and Log are log x;
  Box-Cox (x^λ − 1)/λ; Custom takes a function; Eyring is deferred.
  Acceleration factor = exp(μ(use) − μ(test)) for the log-location-scale
  families (the ratio of every quantile), the μ difference otherwise.
* Fit Parametric Survival: the Fit Model effect-coded design (`_model_frame`),
  sequential rank selection with later collinear columns zeroed, Wald
  parameter table with χ², whole-model LR test against the intercept-only
  fit, effect LR tests by refitting without the effect, Wald tests from the
  covariance; interval responses accepted.
* Proportional Hazards: own partial likelihood maximized by Newton with
  analytic gradient and Hessian; Breslow ties by default, Efron available
  (frequency counts replicate rows in both); effect coding without an
  intercept (level risk ratios are coding-invariant); rank selection modulo
  the constant (a column that differs from the retained ones only by a
  constant is zeroed); whole-model LR test against β = 0; effect LR and Wald
  tests; risk ratios per unit, over the range (continuous) and for every pair
  of levels (nominal single-term effects); Baseline Survival at mean = the
  Breslow estimator with centred regressors.
* Planning: the demonstration and test-plan formulas exactly as the builtins.
  The expected information is computed from first principles — the integral
  of the squared score over the uncensored region of the standardized scale
  plus S(ρ) times the squared score of a censored observation — which
  reproduces the script's Lognormal closed forms and the Weibull identity
  I11 = F(ρ); all nine families are accepted (the builtins cover Weibull and
  Lognormal). `precision` is the Observed response value, `lower` / `upper`
  the implied interval; `reliability_demonstration_sample_size` and
  `reliability_test_plan_sample_size` invert the plans by bisection.

### Ecosystem decisions

Survival.jl 0.3.3 (registry; the user also downloaded a checkout to
`julia依赖包/Survival.jl`) offers `fit(KaplanMeier)` with Greenwood standard
errors and log-log `confint`, and `coxph` (Efron ties, NewtonTrustRegion). It
has no frequency weights, no Breslow ties, no baseline hazard, no
likelihood-ratio effect tests, and its `EventTable` drops time-zero rows, so
the platform code computes the estimates itself and Survival.jl is the
independent cross-check in the test suite (a test dependency, not a runtime
one). Distributions' `Censored` wrapper was not needed: the interval
likelihood is F(upper) − F(lower) per row, which the standardized kernels give
directly.

### API

`reliability_data` (+ `CensoredSample`), `product_limit` (+
`ProductLimitResult`, `ProductLimitGroup`, `ProductLimitRow`, `GroupTest`),
`life_families`, `life_distribution` (+ `LifeDistributionResult`, `LifeFit`,
`LifeParameter`, `LifeComparisonRow`, `best_fit`), `life_probability`,
`life_survival`, `life_quantile`, `life_hazard`, `life_density`, `life_mttf`,
`life_profiler` (+ `LifeEstimate`, `LifeProfile`), `relationships`,
`fit_life_by_x` (+ `LifeByXResult`, `NestedModel`), `life_by_x_quantile`,
`life_by_x_probability`, `acceleration_factor`, `fit_parametric_survival` (+
`ParametricSurvivalResult`), `parametric_survival_quantile`,
`parametric_survival_probability`, `fit_proportional_hazards` (+
`ProportionalHazardsResult`, `RiskRatio`, `BaselineRow`),
`reliability_demonstration`, `reliability_demonstration_sample_size` (+
`ReliabilityDemonstration`), `reliability_test_plan`,
`reliability_test_plan_sample_size` (+ `ReliabilityTestPlan`).

### Goldens (`test/golden/reliability.jl`)

Freireich 6-MP trial: product-limit rows (S(6) = 18/21, control S(8) =
8/21), SurvStdErr, median 23 with limits [13, ∞) and control median 8,
quartiles, restricted mean 23.287 (2.828) with the Biased flag, Log-Rank
16.79 and Wilcoxon 13.46, Survival.jl equality of survival / Greenwood /
log-log limits, Nair band ⊇ pointwise with c = 2.2414, frequencies =
replication, three groups ⇒ df 2; exponential MLE θ = Σt/r = 359/9 with
standard error θ/√r and profile limits solving 2Δℓ = χ²₁; Weibull stationary
point of a hand-written censored likelihood, derived α / β and delta standard
errors, AICc / BIC, likelihood limits ≠ Wald, Fit All (9 families, criterion
order, skipped families noted), quantile / probability inverse pairs, hazard
= density / survival, interval-censored lognormal likelihood by hand; Fit
Parametric Survival vs survreg (control intercept 2.248, treatment 1.267,
scale 0.732), whole-model = effect LR test, zeroed collinear effect; Fit Life
by X equal to the same model, nested tests, Custom and Arrhenius transforms,
Box-Cox λ = 0 = Log, acceleration factor = exp(slope); Cox: Efron 2β =
−1.5721 (se 0.4124, LR 16.35, Wald 14.53) with Survival.jl agreement to
1e-6, Breslow −1.5092, level-pair risk ratio exp(2β), unit = range ratios,
decreasing baseline survival, frequencies = replication for both tie methods,
constant-shifted column zeroed; planning: 0.1^(1/10), the Beta(19, 2)
quantile identity, n = 22 for 90 % reliability at 90 % confidence, Weibull /
Lognormal test times by formula, complete-data information [1, 1−γ; 1−γ,
π²/6 + (1−γ)²], [1 0; 0 2], [1/3 0; 0 (π²+3)/9], the builtin's Lognormal
closed forms at ρ = 0.5, Weibull I11 = F(ρ), every Observed response formula,
the sample-size solvers inverting the plans. QFStats suite: 1368
assertions.

### Pass 2 (2026-11-01): Recurrence Analysis, Reliability Growth, Degradation

Evidence (Observed, from the scripts embedded in the sample tables — readable
with `strings` — and the string table): `Recurrence Analysis(Y(:Age),
Cost(:Cost), Label(:EngineID), Grouping(:System ID), Timestamp at Start / End,
Default End Timestamp, Age Scaling, Fit Model(Scale Effects(…), Run Model,
Model Type("Power Nonhomogeneous Poisson Process" | "Proportional Intensity
Poisson Process" | "Loglinear")))` ("Engine Valve Seat" cites Meeker &
Escobar Table C.8); report MCF, MCF Std, MCF LCL / UCL, Expected Cost of
Recurrences over time, Number of recurrences, MCF Differences Between Groups
MCF(A)-MCF(B), Test Homogeneity, "Recurrence after end of service", "System
Labels that did not end service". `Reliability Growth(Input Format(Time to
Event), Time to Event(:Day) | Time to Event(:Interval Start, :Interval End),
Event Count(:Fixes), Phase(:Design Phase), Piecewise Weibull NHPP |
Reinitialized Weibull NHPP | Piecewise Weibull NHPP Change Point Detection)`
and `Input Format(Dates), Timestamp(:Date)`; models Crow AMSAA, Crow AMSAA with
Modified MLE ("Unbiased beta"), Fixed Parameter Crow AMSAA, Piecewise Weibull
NHPP ("one beta parameter for each phase and one lambda parameter"),
Reinitialized Weibull NHPP, Change Point Detection; report Models, lambda /
beta with Covariance Matrix, Cumulative Events, MTBF, Intensity, Achieved
MTBF, Reliability Growth Slope, Duane Plot, Cumulative MTBF, Goodness of Fit
(Cramer von Mises, Chi-Square), Equal Interval / Customized Average MTBF,
"The first valid row has a nonzero Event Count value … This model requires
them to be zero". `Degradation(Y(:Current), Time(:Hours), Label(:Unit),
X(:Degrees C), Application(Repeated Measures Degradation | Stability Test |
Destructive Degradation), Set Upper / Lower Spec Limit, Set Censoring Time,
Inverse Prediction Interval(No Interval | Confidence Interval | Prediction
Interval), Inverse Prediction Alpha(0.05), Path Specifications(Simple
Linear(Select X Scale, Select Y Scale, Slope(Different | Common),
Intercept(Different | Common | Zero))), Use Pooled MSE for Nonpoolable
Model(0))`; scales Linear, Natural Logarithm, Square Root, Square, Reciprocal,
Exponential; report Model Summary (Intercept[Unit=v], Slope[Unit=v], StdErr,
Sigma, Nparm), Inverse Prediction, Earliest Crossing Time, Generate Pseudo
Failure Data; Stability Test "level of 0.25 has ^INTERCEPT intercepts and
^SLOPE slopes. The model suggests the earliest crossing time at ^VALUE with
^PER percent confidence", "ICH Guidelines indicate an expiration time of ^X".

Decisions (Inferred where the tree is silent):

* Recurrence: a row with cost 0 marks the end-of-service age of its system
  (or `end_of_service` names an end-age column); unended systems end at their
  last age and recurrences after the end are dropped, both with the
  reference's messages. MCF = Nelson's estimator (increment = total cost at
  the age ÷ systems at risk) with the Lawless-Nadeau variance (per-system
  contributions Σᵢ (cᵢⱼ − c̄ᵢ)/rᵢ accumulated and squared) and normal limits;
  group differences use the sum of the two variances. The parametric models
  are fitted to the pooled event ages with the end ages as exposure, without
  covariates: homogeneous Poisson (λ = N/Στ), power NHPP (λβt^(β−1), profile
  identity λ = N/Στ^β) and loglinear NHPP (exp(γ₀ + γ₁t)); Test Homogeneity
  is the LR test against the homogeneous process. Scale / Shape Effects
  (proportional intensity with covariates), costs in the parametric models,
  timestamps and Age Scaling are deferred.
* Reliability Growth (Time to Event format): rows are sorted by time, a
  leading zero count is the start, a trailing zero count a time-truncated end
  (otherwise failure truncation at the last event). Crow-AMSAA by the closed
  form β̂ = N/Σ ln(T/tᵢ), λ̂ = N/T^β̂ (polished by Newton on [s, T]), Wald limits
  on the log scale; Modified MLE uses the MIL-HDBK-189 unbiased β̄ =
  (N−1)/N·β̂ (time-truncated) or (N−2)/N·β̂ (failure-truncated) with λ
  re-solved; Fixed Parameter fixes λ and/or β. Piecewise Weibull NHPP: one λ
  and one β per phase with a continuous cumulative function (λₖ = λₖ₋₁
  τ^(βₖ₋₁−βₖ) at the phase start τ); events belong to the phase of their row.
  Reinitialized Weibull NHPP: independent power laws on local time per phase.
  Change Point Detection: the two-phase piecewise fit over candidate change
  points at the event times that maximizes the likelihood. Achieved MTBF =
  1/intensity at the end of the test with delta-method limits; Reliability
  Growth Slope = the Duane slope 1 − β. Goodness of Fit: the MIL-HDBK-189
  Cramer-von Mises statistic 1/(12M) + Σ[(tᵢ/T)^β̄ − (2i−1)/(2M)]² (M = N or
  N−1) with a seeded parametric-bootstrap p-value; interval counts use the
  Poisson likelihood and a Pearson chi-square with df = intervals − 2. Dates
  format and piecewise models on interval data are deferred.
* Degradation: simple linear paths on the chosen Y / time scales with
  Different / Common (/ Zero) intercepts and slopes; the nonpoolable model
  uses per-unit residual variances unless `pooled`. Pseudo failure time = the
  earliest time the fitted path reaches a specification limit (bisection on
  the original scale), censored at the censoring time or the unit's last
  observation when it does not; inverse-prediction limits come from the
  confidence or prediction band of the mean on the transformed scale. Stability
  Test = ICH Q1E: F tests of equal slopes then equal intercepts at 0.25,
  expiration = the earliest time at which the one-sided 95 % bound of any
  batch's mean path reaches a limit. The stress covariate X, nonlinear and
  custom paths, destructive degradation and the Bayesian repeated-measures
  models are deferred.

API: `recurrence_analysis` (+ `RecurrenceResult`, `MCFGroup`, `MCFRow`,
`MCFDifference`, `MCFDifferenceRow`, `RecurrenceModel`), `reliability_growth`
(+ `ReliabilityGrowthResult`, `GrowthPhase`, `GrowthEventRow`,
`GrowthGoodnessOfFit`, `AverageMTBFRow`), `growth_mtbf`, `growth_intensity`,
`growth_cumulative_events`, `degradation` (+ `DegradationResult`,
`DegradationPath`, `StabilityTest`), `degradation_scales`,
`pseudo_failure_table`.

Goldens (`test/golden/reliability_pass2.jl`): hand-worked two-system MCF
(0.5 / 1.0 / 1.5 with standard errors √0.125, 0, √0.125), cost weighting,
end-of-service handling, group differences, homogeneous λ = N/Στ, the power
profile identity, homogeneity = LR; Crow-AMSAA closed forms for time- and
failure-truncated data, the unbiased factors, fixed parameters, profilers,
the Cramer-von Mises statistic by formula, single-phase piecewise = Crow-AMSAA,
two-phase continuity, reinitialized phases by closed form, change point
likelihood ≥ single phase, interval fit with fitted total = N and the
chi-square by formula, Average MTBF tables; exact degradation paths with
crossings 10 / 5 / censored, pseudo failure table into `life_distribution`,
common / zero intercept models, log scale, ICH selection (common slope,
different intercepts) with expiration before every point crossing, identical
batches pooled. QFStats suite: 1480 assertions (full suite 2067: 26 + 484 +
1480 + 34 + 13 + 30).

### Pass 3 (2026-11-01): fixed parameters, mixtures, Turnbull, MRLF, competing causes, effects, forecast

Evidence (Observed): the Weibayes sample tables script `Fix Parameter({location,
μ, 0}, {scale, 1.5, 1})` and `Weibayes(1)` on the Weibull — Weibayes is the
Weibull with a fixed scale; "Weibayes (Zero-Failure Inference)", "Weibayes Only
for Zero Failure Data", "Weibayes analysis only allows right censoring",
"Cannot compute nonparametric estimate or ML estimates because there were zero
failures", bootstrap limits for Bayesian and Weibayes results; the menu names
Zero Inflated Weibull / Lognormal / Frechet / Loglogistic and DS Weibull …, the
parameter labels "zero inflation" and "threshold", "Allow failure mode to use
ZI / TH / DS / fixed parameter / Bayesian models"; Competing Cause through
`Failure Cause(:col)`, `Failure Distribution by Cause(Weibull)`, `Comparison
Criterion(AICc)`, `Fit Model({{"cause", Weibull, 0}, …})`, Individual Causes,
Cause Combination, Omit Causes, "Failure Cause: ^LABEL Failure Counts:
^COUNT"; Recurrence `Fit Model(Scale Effects(:System ID), Model Type(
"Proportional Intensity Poisson Process"))`, Shape Effects, Effect Likelihood
Ratio Tests; Fit Life by X "Loglinear Sigma"; the Mean Remaining Life
Calculator ("the mean remaining life of a unit at a given survival time", limits
by simulation); Reliability Forecast grammar — Nevada: `Production Count`,
`Timestamp`, `Failure Count(:"08/2009"n, …)`, `Life Time Unit(Month)`, `Interval
Censored Failure(1)`, `Forecast(Risk Set, Future Risk Set, Forecast To,
Distribution, Contract(12, Month), Forecast Type(Sequential | Incremental),
Interval Type)`; Time to Event: `Time to Event(:Lower, :Upper)`, `Freq`,
`Forecast Start`; Count At Risk, Existing Risk / Future Risk, Monte Carlo
Sample Size.

Decisions (Inferred where the tree is silent):

* Fixed parameters: `fixed = Dict(:location | :scale | :p => value)` (the
  reference "Fix Parameter"); a fixed parameter reports standard error 0,
  degenerate limits and leaves the information criteria (k = free
  parameters). Weibayes = Weibull with a fixed scale; with zero failures
  (right censoring only) the estimate assumes one imminent failure, α̂ =
  (Σ tᵢ^β)^(1/β), and the one-sided lower limit at level C is (Σ tᵢ^β /
  (−ln(1 − C)))^(1/β) — the classical Weibayes line; the reference's bootstrap
  limits are pending.
* Mixtures: ZI adds an atom p at time 0 (exact zeros are the atom; MTTF = (1 −
  p)·mean); DS scales the failure distribution by p (S = 1 − p·F; quantiles
  above p and the MTTF do not exist). Both for Weibull, Lognormal, Loglogistic
  and Frechet; parameters on (μ, log σ, logit p); labels "Zero Inflation" and
  "Defective Proportion".
* Turnbull: the self-consistency (EM) iteration over the innermost intervals of
  the closed observation intervals (open left ends shifted by 1e-9 of the time
  scale); standard errors of the failure probabilities from the observed
  information of the masses (up to 200 intervals). Exact / right-censored data
  reproduce the product-limit estimate, standard errors included.
* MRLF: E[T − t | T > t] by integrating the quantile function over the upper
  tail (two Gauss-Legendre panels), delta-method limits; the reference's
  simulated limits are pending.
* Competing Cause: per-cause fits with the other causes' failures right
  censored at their (lower) time; aggregated survival ∏ Sc with the variances
  added on the log scale; `:best` picks the family per cause by the criterion;
  omitted causes drop out of the aggregate; aggregated quantiles by bisection.
* Recurrence effects: system-level covariates (the system's first row) through
  the Fit Model effect grammar; scale effects multiply the intensity by
  exp(xᵀγ) ("Proportional Intensity Poisson Process"), shape effects multiply
  β (power) or γ₁ (loglinear) by exp(hᵀδ); effect LR tests by refitting; Test
  Homogeneity keeps the scale effects and removes the time dependence (df = 1
  + shape parameters).
* Loglinear Sigma: log σ = γ₀ + γ₁·g(x) in the regression model, reported as
  "Log Scale Intercept / Slope" with an LR test against the constant-scale
  regression.
* Forecast: Nevada and Time to Event formats; periods are integers, MM/YYYY,
  YYYY-MM or dates (month indices). Units produced in a period enter service at
  its start, so a failure during period Q of production P has an age in (Q −
  P, Q − P + 1] (interval) or Q − P + 1 (exact) and survivors are right
  censored at cutoff − P + 1. Expected failures in future period k = Σ cohorts
  nᵢ·[F(aᵢ + k) − F(aᵢ + k − 1)] / S(aᵢ) plus future production
  unconditionally, truncated at the contract length; `stderr` is the
  delta-method uncertainty of the expectation (no Poisson variation). Monte
  Carlo prediction intervals and the Dates format are pending.

API: `life_distribution(…; fixed, distribution = :zi_* | :ds_* | :all_zi |
:all_ds)`, `life_families(:zi | :ds)`, `turnbull_estimate` (+ `TurnbullRow`,
`LifeDistributionResult.turnbull`), `life_mrlf`, `competing_cause` (+
`CompetingCauseResult`, `CauseFit`), `competing_survival`,
`competing_probability`, `competing_quantile`, `competing_hazard`,
`recurrence_analysis(…; scale_effects, shape_effects)` (+
`RecurrenceModel.lr_tests`, limits), `fit_life_by_x(…; loglinear_sigma)`,
`reliability_forecast` (+ `ReliabilityForecastResult`, `ForecastRow`).

Goldens (`test/golden/reliability_pass3.jl`): fixed-scale Weibull α̂ = (Σ tᵢ^β
/ r)^(1/β), fixed location, Weibayes closed forms and messages; ZI atom = zero
fraction (5/13) with the positive part equal to the plain fit and MTTF = (1 −
p)·mean, DS proportion, Inf quantiles and MTTF, fixed p; Turnbull =
product-limit (failure probabilities, standard errors, times) plus the tail
mass, interval masses summing to one; MRLF = MTTF at 0, memoryless
exponential, Inf for DS; competing cause = censored fit, aggregate = product,
omit, quantile inverse, hazards add, `:best` ≤ the Weibull AICc, Dict choices;
recurrence effects (labels, LR = 2Δℓ, homogeneity df), loglinear sigma (4 rows,
LR row, quantile with σ(x)); forecast period parsing, Nevada counts (300 / 38 /
262), hand-computed conditional expectation, contract truncation, exact
option, Time to Event hand check. QFStats suite: 1596 assertions.

### 待补 — pending follow-ups (reference-present, not implemented)

Grouped by what blocks a faithful implementation.

Needs the reference's definition (absent from the installed tree; implementing
now would be a guess):

* Eyring relationships (Celsius / Fahrenheit / Kelvin) of Fit Life by X — the
  functional form (with or without the ln T term, with or without a stress
  interaction) is not in the tree.
* Bayesian estimation (Location and Scale / Quantile and Parameter / Failure
  Probability priors, posterior samples), the simulated limits of the Mean
  Remaining Life calculator and the bootstrap limits of Weibayes — prior
  families and sampling scheme unknown; also needs an MCMC / importance-sampling
  component.
* Generalized Gamma (and extended) life distribution — the (μ, σ, λ)
  parameterization with the λ → 0 lognormal limit; the likelihood is flat in λ
  and needs a dedicated robust fit.
* Threshold (TH) life distributions — non-regular likelihood with the threshold
  at the boundary; the reference's boundary handling and intervals are
  undocumented.
* The DS parameter label and the ZI / DS report layout — only the names are in
  the tree (ours are Inferred).

Needs a component not yet built:

* Dates format (Reliability Growth, Recurrence timestamps and Age Scaling,
  Forecast dates) — date columns in the data layer (deferred in P1).
* Nonlinear and custom degradation paths, destructive degradation, Bayesian
  repeated-measures degradation — a nonlinear least-squares engine (the
  Nonlinear platform) and MCMC.
* Reliability Forecast prediction intervals (Monte Carlo over the parameter
  and Poisson uncertainty), Reliability Growth piecewise models on interval
  data, degradation stress covariates (X role).

Graphics (P3): Cox-Snell residual plots, parametric overlays of the Survival
platform, event plots, Duane / MCF / degradation plots, interactive profilers,
Reliability Block Diagram.

## 13. Control charts and Pareto (implemented 2026-11-02, `control.jl`)

### Evidence (Observed)

Sample scripts `Control Chart( Chart Col( Height, XBar, R ), Sample Size( 5 ),
K Sigma( 3 ) )`, `XBar( Box Plots )`, `NP( Avg( ppp ) )`; the string table's
chart types (XBar, R, S, Individual Measurement, Moving Range, Median Moving
Range, P, NP, C, U, UWMA, EWMA, CUSUM, Levey Jennings, Run Chart, Presummarize
on Group Means / Std Devs), sigma sources ("average of ranges", "average of
unbiased standard deviations", "overall standard deviation (Levey Jennings)"),
parameters (Range Span, Moving Average Span, Weight, H, Shift, Delta, Head
Start, Two Sided, Data Units), Tests 1–8 with their texts, Westgard Rules 1 2S
/ 1 3S / 2 2S / R 4S / 4 1S / 10 X, "In P & C charts, input avg is multiplied
by the sample size", "For P Chart, data should either all be proportions or
counts"; the OC curve formulas in `Resources/Builtins/OCCurve-XBar/P/NP/C/U.jsl`
(normal for XBar; binomial / Poisson with floor(UCL) and ceil(LCL) − 1, "an
equal limit is conforming (Duncan)", the U chart with ±1e-8 guards); Pareto
Plot roles Cause / X / Freq and Per Unit Analysis( Constant Sample Size ).

### Decisions (Inferred)

* d2 = E[R] and d3 = √Var(R) by numerical integration of the range
  distribution of n standard normals (Tippett's formulas; trapezoid on [−7, 7]
  with h = 0.005), c4 by the gamma-ratio recurrence, d4 = the median range by
  bisection on P(R ≤ w) = n ∫ φ(x)[Φ(x + w) − Φ(x)]ⁿ⁻¹ dx; the values match the
  standard tables (d2(5) = 2.326, d3(5) = 0.864, c4(5) = 0.9400, d4(2) = 0.954).
* σ̂: average of Rᵢ/d2(nᵢ), average of sᵢ/c4(nᵢ), (median) moving range over
  the range span / d2 (d4), overall standard deviation, or a specified value;
  the center is the mean of all observations unless given.
* Charts: XBar (center ± kσ̂/√nᵢ), R (d2σ̂ ± k d3σ̂, clipped at 0), S (c4σ̂ ±
  kσ̂√(1 − c4²), clipped), IM / MR, UWMA (SE = σ̂√(Σ1/nⱼ)/w), EWMA (exact
  variance recursion), Levey Jennings, Run (no limits), Presummarize (IM / MR
  on subgroup means or SDs), tabular CUSUM of the standardized means with
  k = shift/2, head start, one- or two-sided, data units with a constant n;
  P / NP / C / U with the optional given average (NP's Avg is a count, divided
  by the mean sample size) and clipped limits.
* Tests 1–8 as worded in the reference; Tests 5 / 6 need the completing point
  beyond the zone on the same side; Test 7 counts points on the center line as
  Zone C. Westgard rules by the standard definitions. Hits are reported at the
  completing point.
* OC curves exactly as the builtins. Pareto: counts (or Freq sums) per cause
  in descending order with ties by first appearance, Percent, Cum Percent,
  Per Unit = count / constant sample size.

### Goldens (`test/golden/control.jl`, 95 assertions)

Constants against the tables; A2(5) = 0.577, D4(5) = 2.114, D3(5) = 0, B4(5) =
2.089, B3(5) = 0, E2 = 2.66 and D4(2) = 3.267 recovered from the charts;
chunked = labelled subgroups; given sigma / center; UWMA windows and the EWMA
closed-form variance; P (proportions or counts in), NP with Avg, C, U by
formula; each Test 1–8 and Westgard rule on a constructed pattern including
the completing index; CUSUM sums by hand (signals 8–10), one-sided, data units,
head start; OC values from the builtins' own test parameters (XBar 47 / 52 /
n = 5, C 5 / 9); Pareto ordering, ties, Freq, per unit, missing causes.

### Deferred (reference-present)

Alpha-based limits, Laney P' / U', Rare Event (G / T) charts, Multivariate
Control Chart (T²), Variability Chart, CUSUM ARL (Markov-chain / integral
equation) and V-mask geometry, OC curves for R / S / EWMA / CUSUM, Pareto
rate tests (across / within groups), cause-code and freq-column per-unit
analyses, Threshold of Combined Causes.

## 14. Partition (implemented 2026-11-02, `partition.jl`)

### Evidence (Observed)

Sample tables: `Partition( Y( :y ), X( … ), Validation( :Validation ), Split
History( 1 ), Informative Missing( 1 ), Show Split Prob( 1 ), Criterion(
"Maximize Significance" ), Initial Splits( :LTG < 4.6444, {:BMI < 24.6}, {:BMI
< 30.8, {}, {:BMI < 32.3}} ) )`; string table: Split Best, Prune Worst,
Minimum Size Split ("Enter minimum number or minimum fractional portion"),
Candidates (Candidate SS, Candidate G^2, LogWorth, Cut Point, "Constrained by
minimum size"), "G^2 is the likelihood ratio chi-square statistic", "Column ^C
has ^N levels and involves testing all ^K possible splits", Ordinal Restricts
Order ("consider only splits that preserve order"), Missing Value Rule /
Informative Missing / Imputes, Leaf Report (Response Prob, Response Counts),
Column Contributions (Number of Splits, SS / G^2, Portion), Split History,
Validation Portion, RSquare, Entropy RSquare, Misclassification Rate, RMSE.

### Decisions (Inferred)

* Candidate statistic: continuous response SS = Σ nₖ(ȳₖ − ȳ)² over the two
  children, p from F = SS / (SSE_children / (n − 2)) on (1, n − 2) df; nominal
  response G² = 2 Σ O log(O / E) over the 2 × L table, p from χ² on (levels
  present − 1) df. LogWorth = −log10(min(1, p · m)) with m the number of cuts
  examined for the term (Bonferroni; the reference's calibrated adjustment is
  not reproducible from the installed tree). Candidates and the chosen split
  take the cut with the largest statistic; Split Best takes the leaf × term
  with the largest LogWorth (ties by the statistic), or the largest statistic
  under `criterion = :statistic`.
* Continuous predictors: cuts at every distinct value (both children ≥ the
  minimum size), labelled "x<c" / "x>=c" with c the right branch's minimum.
  Nominal predictors: levels ordered by the response mean (the first level's
  rate for nominal responses), L − 1 ordered splits, the left set labelled
  "g(a, b)"; ordinal predictors keep the level order under Ordinal Restricts
  Order. Missing predictor values: informative (sent to the better side,
  counted as Imputes; a nominal "missing" level) or excluded.
* Fit: RSquare = 1 − SSE / SST, RMSE = √(SSE / (n − leaves)) for continuous
  responses; Entropy RSquare = 1 − Σ −log p̂ / Σ −log p̂₀ and the
  misclassification rate for nominal ones; validation rows (a seeded portion or
  given rows) are scored with the training tree. Split History records
  (splits, RSquare, validation RSquare) after every step; Column Contributions
  sum the split statistics per term; Prune Worst removes the twig with the
  smallest statistic.

### Goldens (`test/golden/partition.jl`, 45 assertions)

One obvious cut (SS, F p-value with multiplier 7, RSquare, RMSE, history,
contributions, predictions, leaf report, leaf numbers); root-only tree;
minimum size 3; candidates under the default minimum size; a noise predictor
loses; nominal predictor ordered by mean ("g(a, b)" / "g(c)", two candidates,
SS by formula); nominal response (G² = 2n log 2 for a perfect split, Entropy
RSquare 1, misclassification 0, probabilities and counts); informative missing
(Imputes 1, left side) versus exclude; validation portion 0.3; Prune Worst
back to one split; ordinal order versus mean order; `criterion = :statistic`;
explicit validation rows; the error paths.

### Deferred (reference-present)

Bootstrap Forest, Boosted Tree, K Nearest Neighbors, Naive Bayes, K Fold
Crossvalidation, the calibrated LogWorth adjustment, exhaustive nominal
groupings (the reference tests all 2^(L−1) − 1), Missing Value Rule "Random",
AICc, Lift / ROC curves, Leaf Contributions, Split Specific / Prune Below by
node, the automatic Go stopping rule.

## 15. Profiler support (implemented 2026-11-02, `profiler.jl`)

### Evidence (Observed)

"Prediction Profiler — the change in predicted response as you vary one factor
at a time, holding the other factors at their current values", Confidence
Intervals, Desirability Functions / Maximize Desirability / Maximization
Options, Response Limits (Goal Maximize / Minimize / Match Target / None,
Lower, Middle, Upper, Importance), `Term Value( factor( value, Lock( 0 ),
Show( 1 ) ) )` in the sample tables, Contour Profiler (Current X, Contour,
Current Y, Lo Limit, Hi Limit).

### Decisions (Inferred)

* `profile_factors(fit)`: the columns a Fit Model fit uses, with the data range
  and mean (continuous) or the levels (nominal) from the fit's design frame.
* `predict_at(fit, settings)`: the design row of a setting through the fit's
  effect coding (centered crossings, nominal effect coding, nesting) gives the
  prediction x'β and its standard error √(x' Cov x) from the stored
  coefficient covariance (zeroed terms contribute nothing); unknown levels
  give NaN, a missing factor setting is an error.
* `desirability(v, goal; lower, middle, upper)`: piecewise linear through the
  reference's default control desirabilities 0.0183 / 0.5 / 0.9819
  (Maximize; reversed for Minimize; 0.0183 / 0.9819 / 0.0183 for Match
  Target), clamped outside [lower, upper], 1 for `:none`;
  `overall_desirability` = the importance-weighted geometric mean;
  `maximize_desirability` = coordinate-wise exhaustive search over `levels`
  grid values per continuous factor and the nominal levels, repeated until a
  full sweep brings no improvement; `response_limits` builds one response's
  limits (middle defaults to the midpoint).

### Goldens (`test/golden/profiler.jl`, 31 assertions)

Settings at data rows reproduce the fitted values; the standard error at x̄
equals RMSE / √n for a simple regression; unknown level → NaN, missing
setting → error; the desirability control points, the interpolation midpoint,
Minimize / Match Target / None / NaN; the weighted geometric mean; the
maximization of a monotone model picks x = 20, g = b (Maximize) and x = 1,
g = a (Minimize); `response_limits` defaults; mismatched limits → error.

### Deferred (reference-present)

The reference's smooth desirability curve, prediction intervals, profilers
for fits other than Standard Least Squares, the Simulator, Sensitivity
Indicator, Assess Variable Importance.

## 11. Julia 1.13 Kernel Optimization & Dependency Reuse Audit (2026-12-18)

Following the Julia 1.13.4 official manual (Performance Tips, Style Guide,
Modules, Missing Values, Concurrency, GC, and Release Notes):

- **Pre-allocated in-place kernels & zero-allocation loops**:
  - `doe.jl`: pre-allocated model-row and Cholesky scratch buffers (`_fill_model_row!`, `_xtx_logdet!`, `_i_criterion!`, `_bayesian_logdet!`) and allocation-free `_min_distance`.
  - `doe_special.jl`: pre-allocated centered contrast matrix and non-throwing `cholesky!` in `choice_design`.
  - `multivariate.jl`, `advanced.jl`, `predictive.jl`, `pro_modeling.jl`, `pro_specialized.jl`: shared zero-allocation `_pairwise_euclidean`, column-major in-place `_standardize!` (`StatsBase.zscore!`), analytic L-BFGS gradients for `svm_fit`, and non-throwing `cholesky!` + `ldiv!` in `gaussian_process_fit` and `sem_fit`.
  - `reliability.jl`: parameterized `LifeFamily{F1,F2,F3,F4,F5}` to eliminate dynamic dispatch in life-distribution MLE loops.
  - `logistic.jl`: parameterized callback types in `_newton` and non-throwing `bunchkaufman(...; check = false)`.
- **Dependency reuse & deprecation cleanup**:
  - `glm.jl`: replaced deprecated `wts` vector with `weights = StatsBase.FrequencyWeights(w)`.
  - `describe.jl`, `fit.jl`, `gof.jl`, `hypothesis.jl`, `oneway.jl`: delegated lag-1 autocorrelation (`StatsBase.autocor`), unconstrained Exponential/Gamma/Beta/Weibull MLE (`Distributions.fit_mle`), KS statistic (`HypothesisTests.ExactOneSampleKSTest`), t/F/Levene/Brown-Forsythe/One-Way ANOVA/Pearson χ² (`HypothesisTests.*`) directly to installed dependencies.
  - `QFConnectors/src/excel.jl`: zero-copy `SubString` slicing and direct `take!(io)` bytes return.
  - `test/startup.jl`: isolated `XDG_CACHE_HOME` alongside `XDG_CONFIG_HOME` for deterministic cold-start verification.
