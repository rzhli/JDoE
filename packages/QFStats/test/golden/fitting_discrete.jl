# Discrete fits: Poisson, Binomial, Gamma Poisson, Beta Binomial, ZI Poisson,
# ZI Negative Binomial, Pearson χ², and the reference's Gamma/Beta rule.
using Random
using Distributions

@testset "golden: discrete fits" begin
    counts = [0.0, 1, 1, 2, 3, 5]

    @testset "Poisson (closed form)" begin
        f = fit_distribution(counts; family = :poisson)
        @test f.label == "Poisson" && f.parameters == ["λ"] && f.n_params == 1
        @test f.estimates ≈ [2.0]
        @test f.stderr[1] ≈ sqrt(2 / 6) rtol = 1e-6
        # -2ℓ = 2 Σ (λ - k log λ + log k!) with Σ log k! = log(1440)
        @test f.neg2loglik ≈ 2 * (12 - 12 * log(2) + log(1440)) atol = 1e-8
        @test f.dist isa Distributions.Poisson
        @test_throws ArgumentError fit_distribution([0.0, 0, 0]; family = :poisson)
        @test_throws ArgumentError fit_distribution([0.5, 1, 2]; family = :poisson)
        @test_throws ArgumentError fit_distribution([-1.0, 1, 2]; family = :poisson)
    end

    @testset "Binomial needs trials" begin
        x = [3.0, 4, 5, 6]
        f = fit_distribution(x; family = :binomial, trials = 10)
        @test f.estimates ≈ [0.45]
        @test f.stderr[1] ≈ sqrt(0.45 * 0.55 / 40) rtol = 1e-6
        @test f.options == Dict{Symbol,Any}(:trials => 10)
        @test f.dist isa Distributions.Binomial && Distributions.ntrials(f.dist) == 10
        @test_throws ArgumentError fit_distribution(x; family = :binomial)
        @test_throws ArgumentError fit_distribution(x; family = :binomial, trials = 0)
        @test_throws ArgumentError fit_distribution(x; family = :binomial, trials = 2.5)
        @test_throws ArgumentError fit_distribution(x; family = :binomial, trials = 5)     # N < max(x)
        @test_throws ArgumentError fit_distribution([10.0, 10, 10]; family = :binomial, trials = 10)   # p = 1
    end

    @testset "Gamma Poisson" begin
        true_d = Distributions.NegativeBinomial(2.0, 0.25)        # λ = 6, σ = 4
        x = Float64.(rand(MersenneTwister(31), true_d, 2000))
        f = fit_distribution(x; family = :gamma_poisson)
        @test f.parameters == ["λ", "σ"] && f.types == ["Mean", "Overdispersion"]
        @test f.estimates[1] ≈ mean(x) rtol = 1e-3                 # MLE of the mean is the sample mean
        @test f.estimates[2] > 1
        @test isapprox(f.estimates[2], 4.0; rtol = 0.2)
        @test f.loglik >= sum(Distributions.logpdf(true_d, xi) for xi in x) - 1e-6
        @test f.dist isa Distributions.NegativeBinomial
    end

    @testset "Beta Binomial" begin
        true_d = Distributions.BetaBinomial(20, 2.0, 5.0)        # p = 2/7, δ = 1/8
        x = Float64.(rand(MersenneTwister(32), true_d, 1500))
        f = fit_distribution(x; family = :beta_binomial, trials = 20)
        @test f.parameters == ["p", "δ"] && f.n_params == 2
        @test f.loglik >= sum(Distributions.logpdf(true_d, xi) for xi in x) - 1e-6
        @test isapprox(f.estimates[1], 2 / 7; atol = 0.05)
        @test isapprox(f.estimates[2], 1 / 8; atol = 0.06)
        @test_throws ArgumentError fit_distribution(x; family = :beta_binomial)
        @test_throws ArgumentError fit_distribution(x; family = :beta_binomial, trials = 10)
    end

    @testset "zero-inflated families" begin
        z = ZeroInflated(Distributions.Poisson(3.0), 0.3)
        @test sum(Distributions.pdf(z, k) for k in 0:200) ≈ 1.0 atol = 1e-10
        @test Distributions.pdf(z, 0) ≈ 0.3 + 0.7 * exp(-3)
        @test Distributions.cdf(z, 0) ≈ Distributions.pdf(z, 0)
        @test Distributions.cdf(z, 5) ≈ sum(Distributions.pdf(z, k) for k in 0:5)
        for p in (0.1, 0.5, 0.9)
            q = Distributions.quantile(z, p)
            @test Distributions.cdf(z, q) >= p && (q == 0 || Distributions.cdf(z, q - 1) < p)
        end
        r = rand(MersenneTwister(1), z, 2000)
        @test all(v -> v >= 0 && isinteger(v), r)
        @test Distributions.logpdf(z, 1.5) == -Inf

        x = Float64.(rand(MersenneTwister(33), z, 1500))
        f = fit_distribution(x; family = :zi_poisson)
        @test f.parameters == ["λ", "π"] && f.n_params == 2
        @test f.loglik >= sum(Distributions.logpdf(z, xi) for xi in x) - 1e-6
        @test isapprox(f.estimates[1], 3.0; atol = 0.4)
        @test isapprox(f.estimates[2], 0.3; atol = 0.08)

        znb = ZeroInflated(Distributions.NegativeBinomial(2.0, 0.25), 0.2)
        y = Float64.(rand(MersenneTwister(34), znb, 1500))
        g = fit_distribution(y; family = :zi_gamma_poisson)
        @test g.label == "ZI Negative Binomial" && g.n_params == 3
        @test g.loglik >= sum(Distributions.logpdf(znb, yi) for yi in y) - 1e-6
    end

    @testset "Pearson chi-square and the Gamma/Beta rule" begin
        two = vcat(zeros(60), ones(40))
        @test gof_statistic(two, Distributions.Binomial(1, 0.5), :pearson_chisq) ≈ 4.0
        @test_throws ArgumentError gof_statistic([0.5, 1.0], Distributions.Poisson(1.0), :pearson_chisq)

        x = Float64.(rand(MersenneTwister(35), Distributions.Poisson(4.0), 400))
        f = fit_distribution(x; family = :poisson)
        g = goodness_of_fit(x, f)
        @test g.test === :pearson_chisq && g.label == "Pearson ChiSquared" && g.statistic_name == "X2"
        @test g.pvalue_method === :asymptotic && 0 <= g.pvalue <= 1 && g.dof >= 1
        @test g.statistic ≈ gof_statistic(x, f.dist, :pearson_chisq)
        @test g.pvalue > 0.01                                      # Poisson data fit by Poisson

        b = fit_distribution([3.0, 4, 5, 6]; family = :binomial, trials = 10)
        gb = goodness_of_fit([3.0, 4, 5, 6], b)
        @test gb.test === :pearson_chisq && gb.n == 4

        pos = [0.3, 0.9, 1.4, 2.2, 3.1, 4.7, 6.9, 9.8, 12.1, 18.4, 25.0]
        gam = fit_distribution(pos; family = :gamma)
        @test_throws ArgumentError goodness_of_fit(pos, gam)
        @test_throws ArgumentError goodness_of_fit(pos, gam; test = :cramer_von_mises)
        fixed = fit_distribution(pos; family = :gamma, fixed = Dict(:alpha => 1.0, :sigma => 7.0))
        gf = goodness_of_fit(pos, fixed; n_boot = 20, rng = MersenneTwister(2))
        @test gf.test === :kolmogorov && 0 <= gf.pvalue <= 1
        unit = [0.05, 0.12, 0.2, 0.31, 0.33, 0.4, 0.52, 0.61, 0.7, 0.83, 0.95]
        @test_throws ArgumentError goodness_of_fit(unit, fit_distribution(unit; family = :beta))
    end

    @testset "Discrete Fit All" begin
        x = Float64.(rand(MersenneTwister(36), Distributions.Poisson(2.5), 300))
        fits = fit_distributions(x; kind = :discrete)
        @test all(f -> f.family in (:poisson, :gamma_poisson, :zi_poisson, :zi_gamma_poisson), fits)
        @test issorted([f.aicc for f in fits])
        @test fits[1].family === :poisson                           # simplest adequate model wins AICc
        withn = fit_distributions(x; kind = :discrete, trials = 12)
        @test any(f -> f.family === :binomial, withn) && any(f -> f.family === :beta_binomial, withn)
        cont = fit_distributions(x; kind = :continuous)
        @test !any(f -> f.family in (:poisson, :binomial), cont)
        @test_throws ArgumentError fit_distributions([1.5, 2.5, 3.5, 4.5]; kind = :discrete)
    end
end
