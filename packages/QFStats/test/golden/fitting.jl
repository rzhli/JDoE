# Golden values for distribution fitting: worked by hand, cross-checked against
# Distributions.fit_mle where a fit exists there, and via exact identities
# between families (Weibull/SEV, Logistic/Loglogistic, LEV/Frechet).
using Random
using Distributions
using HypothesisTests

@testset "golden: distribution fitting" begin
    x5 = [1.0, 2, 3, 4, 5]

    @testset "Normal (reference convention)" begin
        f = fit_distribution(x5; family = :normal)
        @test f.label == "Normal" && f.n == 5 && f.n_params == 2 && f.converged
        @test f.estimates ≈ [3.0, sqrt(2.5)]
        @test f.types == ["Location", "Dispersion"] && f.parameters == ["μ", "σ"]
        @test f.stderr[1] ≈ sqrt(2.5) / sqrt(5)
        @test f.stderr[2] ≈ sqrt(2.5) / sqrt(10)
        @test f.ci_low[1] ≈ 1.0368 atol = 1e-3
        @test f.ci_high[1] ≈ 4.9632 atol = 1e-3
        @test f.ci_low[2] ≈ 0.9473 atol = 2e-3
        @test f.ci_high[2] ≈ 4.5435 atol = 2e-3
        @test f.neg2loglik ≈ 5 * log(2π * 2.5) + 10 / 2.5 atol = 1e-6
        @test f.aicc ≈ f.neg2loglik + 4 + 6 atol = 1e-8
        @test f.bic ≈ f.neg2loglik + 2 * log(5) atol = 1e-8
        @test f.dist isa Distributions.Normal
        @test f.fixed == Dict{Symbol,Float64}()
        @test isempty(f.warnings)
    end

    @testset "Exponential" begin
        f = fit_distribution(x5; family = :exponential)
        @test f.estimates ≈ [3.0]
        @test f.stderr[1] ≈ 3 / sqrt(5) rtol = 1e-6
        @test f.neg2loglik ≈ 10 * (log(3) + 1) atol = 1e-8
        @test f.aicc ≈ f.neg2loglik + 2 + 4 / 3 atol = 1e-8
        @test f.bic ≈ f.neg2loglik + log(5) atol = 1e-8
        @test 0 < f.ci_low[1] < 3 < f.ci_high[1]
    end

    @testset "LogNormal" begin
        x = exp.([0.0, 1.0, 2.0])
        f = fit_distribution(x; family = :lognormal)
        @test f.estimates ≈ [1.0, sqrt(2 / 3)]
        # n ln 2π + n ln σ² + Σz²/σ² + 2Σ log x (Jacobian of the log transform)
        @test f.neg2loglik ≈ 3 * log(2π) + 3 * log(2 / 3) + 3 + 2 * sum(log, x) atol = 1e-6
    end

    @testset "cross-checks with Distributions.fit_mle" begin
        x = [0.3, 0.9, 1.4, 2.2, 3.1, 4.7, 6.9, 9.8, 12.1, 18.4, 25.0]
        w = fit_distribution(x; family = :weibull)
        wref = Distributions.fit_mle(Distributions.Weibull, x)
        @test isapprox([w.estimates[2], w.estimates[1]],
                       collect(Distributions.params(wref)); rtol = 2e-3)
        # score identity at the optimum: mean(x^β) = α^β
        @test isapprox(sum(xi^w.estimates[2] for xi in x) / length(x),
                       w.estimates[1]^w.estimates[2]; rtol = 1e-4)

        g = fit_distribution(x; family = :gamma)
        gref = Distributions.fit_mle(Distributions.Gamma, x)
        @test isapprox(g.estimates, collect(Distributions.params(gref)); rtol = 2e-3)

        y = [0.05, 0.12, 0.2, 0.31, 0.33, 0.4, 0.52, 0.61, 0.7, 0.83, 0.95]
        b = fit_distribution(y; family = :beta)
        bref = Distributions.fit_mle(Distributions.Beta, y)
        @test isapprox(b.estimates, collect(Distributions.params(bref)); rtol = 2e-3)
    end

    @testset "family identities" begin
        x = [0.4, 0.8, 1.3, 2.1, 3.4, 5.5, 8.9, 14.4]
        w = fit_distribution(x; family = :weibull)
        sv = fit_distribution(log.(x); family = :sev)
        @test isapprox(sv.estimates[1], log(w.estimates[1]); atol = 1e-2)
        @test isapprox(sv.estimates[2], 1 / w.estimates[2]; rtol = 2e-2)

        ll = fit_distribution(x; family = :loglogistic)
        lo = fit_distribution(log.(x); family = :logistic)
        @test isapprox(ll.estimates[1], lo.estimates[1]; atol = 1e-2)
        @test isapprox(ll.estimates[2], lo.estimates[2]; rtol = 2e-2)

        fr = fit_distribution(x; family = :frechet)
        neg = fit_distribution(-log.(x); family = :sev)
        @test isapprox(fr.estimates[1], -neg.estimates[1]; atol = 1e-2)
        @test isapprox(fr.estimates[2], neg.estimates[2]; rtol = 2e-2)
    end

    @testset "fixed parameters" begin
        f = fit_distribution(x5; family = :normal, fixed = Dict(:sigma => 1.0))
        @test f.n_params == 1
        @test f.estimates ≈ [3.0, 1.0]
        @test f.stderr[1] ≈ 1 / sqrt(5) atol = 1e-6
        @test f.stderr[2] == 0.0 && f.ci_low[2] == 1.0 && f.ci_high[2] == 1.0
        @test f.fixed == Dict(:sigma => 1.0)
        @test f.neg2loglik ≈ 5 * log(2π) + 10 atol = 1e-6   # σ = 1

        w = fit_distribution(x5; family = :weibull, fixed = Dict(:beta => 2.0))
        @test w.estimates[2] == 2.0
        @test w.estimates[1] ≈ sqrt(sum(xi^2 for xi in x5) / 5) atol = 1e-3
        @test_throws ArgumentError fit_distribution(x5; family = :normal,
                                                    fixed = Dict(:nope => 1.0))
        @test_throws ArgumentError fit_distribution(x5; family = :weibull, start = [1.0])
    end

    @testset "Fit All: ordering, weights, support filtering" begin
        rng = MersenneTwister(7)
        x = randn(rng, 120)
        first_pass = [:normal, :lognormal, :weibull, :exponential, :gamma, :beta,
                      :sev, :cauchy, :logistic, :loglogistic, :frechet]
        fits = fit_distributions(x; families = first_pass)
        @test !isempty(fits)
        @test issorted([f.aicc for f in fits])
        @test all(f -> f.family in (:normal, :sev, :cauchy, :logistic), fits)
        cmp = compare_distributions(fits)
        @test length(cmp.rows) == length(fits)
        @test cmp.rows[1].delta_aicc ≈ 0.0 atol = 1e-12
        @test isapprox(sum(r.aicc_weight for r in cmp.rows), 1.0; atol = 1e-10)
        @test cmp.rows[1].family === :normal
        @test all(r -> isapprox(r.neg2loglik, -2 * fit_distribution(x; family = r.family).loglik; atol = 1e-6),
                  cmp.rows)

        pos = abs.(x) .+ 0.1
        fits2 = fit_distributions(pos; families = first_pass)
        @test length(fits2) >= 8
        @test_throws ArgumentError fit_distributions([1.0, 2.0, 3.0])
        y = [1.0, 2, 3, 4]
        @test length(fit_distributions(y; families = [:normal, :exponential])) == 2
        @test_throws ArgumentError fit_distributions(y; families = [:beta])
    end

    @testset "goodness of fit" begin
        d = Distributions.Normal(0, 1)
        x3 = [-1.0, 0.0, 1.0]
        @test gof_statistic(x3, d, :cramer_von_mises) ≈ 0.027906 atol = 1e-5
        @test gof_statistic(x3, d, :ksl) ≈ 0.174678 atol = 1e-5
        @test gof_statistic(x3, d, :kolmogorov) ≈ 0.174678 atol = 1e-5
        @test_throws ArgumentError gof_statistic(x3, d, :anderson_darling)   # not a reference test
        @test gof_statistic(x3, d, :ksl) == gof_statistic(x3, d, :kolmogorov)
        @test_throws ArgumentError gof_statistic(x3, d, :nope)

        rng = MersenneTwister(11)
        good = randn(rng, 60)
        fg = fit_distribution(good)
        g = goodness_of_fit(good, fg; n_boot = 0)
        @test g.test === :shapiro_wilk && g.pvalue_method === :exact
        @test g.pvalue > 0.05
        @test g.statistic_name == "W" && g.label == "Shapiro-Wilk W Test"
        @test g.n == 60 && g.n_boot == 0

        skewed = rand(MersenneTwister(5), 60) .^ 4     # log(·) is far from normal
        fl = fit_distribution(skewed; family = :lognormal)
        s = goodness_of_fit(skewed, fl; n_boot = 0)
        @test s.test === :shapiro_wilk && s.pvalue < 0.01

        pos = abs.(randn(MersenneTwister(3), 40)) .+ 0.05
        fw = fit_distribution(pos; family = :weibull)
        b1 = goodness_of_fit(pos, fw; n_boot = 40, rng = MersenneTwister(1))
        b2 = goodness_of_fit(pos, fw; n_boot = 40, rng = MersenneTwister(1))
        @test b1.test === :cramer_von_mises && b1.pvalue_method === :bootstrap
        @test 0 <= b1.pvalue <= 1 && b1.n_boot == 40
        @test b1.pvalue == b2.pvalue
        @test b1.statistic ≈ gof_statistic(pos, fw.dist, :cramer_von_mises)

        raw = goodness_of_fit(pos, fw; n_boot = 0)
        @test raw.pvalue_method === :none && isnan(raw.pvalue)
        ksl = goodness_of_fit(good, fg; test = :ksl, n_boot = 0)
        @test ksl.test === :ksl && ksl.statistic > 0
        @test_throws ArgumentError goodness_of_fit(good, fg; test = :nope)
        @test_throws ArgumentError goodness_of_fit([1.0, 2.0], fg)
    end

    @testset "quantiles and table entry points" begin
        f = fit_distribution(x5; family = :exponential)
        @test fitted_quantiles(f, [0.5])[1] ≈ 3 * log(2)
        @test isinf(fitted_quantiles(f)[1])            # p = 1
        @test fitted_quantiles(f)[end] ≈ 0.0           # p = 0
        @test fitted_quantiles(f, [0.5])[1] ≈ Distributions.quantile(f.dist, 0.5)

        dt = DataTable("t"; columns = [Column("x", x5)])
        @test fit_distribution(dt, :x; family = :exponential).estimates ≈ [3.0]
        @test fit_distribution(dt, "x"; family = :exponential).label == "Exponential"
        @test fit_distribution(dt, :x).label == "Normal"            # default family

        fams = distribution_families()
        @test length(fams) == 25 && issorted(fams)
        @test length(distribution_families(kind = :continuous)) == 19
        @test distribution_families(kind = :discrete) ==
              [:beta_binomial, :binomial, :gamma_poisson, :poisson, :zi_gamma_poisson, :zi_poisson]
        @test_throws ArgumentError distribution_families(kind = :nope)
        @test :normal in fams && :weibull in fams && :frechet in fams
        @test_throws ArgumentError fit_distribution(x5; family = :nope)
        @test_throws ArgumentError fit_distribution(Float64[]; family = :normal)
        @test_throws ArgumentError fit_distribution([1.0, -2, 3, 4]; family = :weibull)
        @test_throws ArgumentError fit_distribution([1.0, 2, 3, 4]; family = :beta)
    end
end
