# Second fitting pass: Johnson Su/Sb/Sl, GLog, SHASH, Weibull with threshold,
# normal mixtures, smooth curve. Custom distributions are checked for internal
# consistency (cdf∘quantile, pdf = d cdf/dx, support, sampling); fits are
# checked with the MLE property ℓ(fit) ≥ ℓ(true parameters) on simulated
# data plus loose parameter recovery and exact nested-model identities.
using Random
using Distributions

loglik_of(d, x) = sum(Distributions.logpdf(d, xi) for xi in x)

function check_distribution(d; probs = (0.05, 0.5, 0.95), x0 = nothing)
    for p in probs
        q = Distributions.quantile(d, p)
        @test isfinite(q)
        @test Distributions.cdf(d, q) ≈ p atol = 1e-8
    end
    x = x0 === nothing ? Distributions.quantile(d, 0.4) : x0
    h = 1e-5 * max(1.0, abs(x))
    numeric = (Distributions.cdf(d, x + h) - Distributions.cdf(d, x - h)) / (2h)
    @test Distributions.pdf(d, x) ≈ numeric rtol = 1e-5
    @test Distributions.logpdf(d, x) ≈ log(Distributions.pdf(d, x))
    lo, hi = Distributions.minimum(d), Distributions.maximum(d)
    isfinite(lo) && @test Distributions.cdf(d, lo) ≈ 0 atol = 1e-12
    isfinite(hi) && @test Distributions.cdf(d, hi) ≈ 1 atol = 1e-12
    r = rand(MersenneTwister(1), d, 500)
    @test all(v -> lo <= v <= hi, r)
    return nothing
end

@testset "golden: fitting pass 2" begin
    @testset "custom distributions are consistent" begin
        check_distribution(SmallestExtremeValue(1.0, 2.0))
        check_distribution(JohnsonSb(0.3, 1.2, 0.0, 10.0))
        check_distribution(GeneralizedLog(1.0, 0.5, 2.0))
        check_distribution(GeneralizedLog(1.0, 0.5, 0.0))      # λ = 0: lognormal
        check_distribution(SHASH(0.3, 1.2, 1.0, 2.0))
        check_distribution(KernelDensityEstimate([1.0, 2.0, 4.0], 0.7))

        sev = SmallestExtremeValue(1.0, 2.0)
        r = rand(MersenneTwister(2), sev, 40_000)
        @test mean(r) ≈ Distributions.mean(sev) atol = 0.05
        @test Distributions.logpdf(SHASH(0, 1, 0, 1), 0.7) ≈ Distributions.logpdf(Distributions.Normal(), 0.7)
        @test Distributions.logpdf(GeneralizedLog(0.2, 0.5, 0.0), 1.7) ≈
              Distributions.logpdf(Distributions.LogNormal(0.2, 0.5), 1.7)
        @test Distributions.logpdf(JohnsonSb(0.3, 1.2, 0.0, 10.0), 12.0) == -Inf
        @test Distributions.quantile(KernelDensityEstimate([0.0, 1.0], 0.5), 0.0) == -Inf
    end

    @testset "Johnson Su" begin
        true_d = Distributions.JohnsonSU(1.0, 2.0, 0.5, 1.5)   # (ξ=θ, λ=σ, γ, δ)
        x = rand(MersenneTwister(21), true_d, 2000)
        f = fit_distribution(x; family = :johnson_su)
        @test f.parameters == ["γ", "δ", "θ", "σ"] && f.n_params == 4
        @test f.loglik >= loglik_of(true_d, x) - 1e-6
        @test f.dist isa Distributions.JohnsonSU
        @test collect(Distributions.params(f.dist)) ≈ [f.estimates[3], f.estimates[4], f.estimates[1], f.estimates[2]]
        @test isapprox(f.estimates[3], 1.0; atol = 0.5)
        @test isapprox(f.estimates[4], 2.0; rtol = 0.3)
    end

    @testset "Johnson Sb and Sl" begin
        true_sb = JohnsonSb(0.3, 1.2, 0.0, 10.0)
        x = rand(MersenneTwister(22), true_sb, 1500)
        f = fit_distribution(x; family = :johnson_sb)
        @test f.loglik >= loglik_of(true_sb, x) - 1e-6
        @test f.estimates[3] < minimum(x)
        @test f.estimates[3] + f.estimates[4] > maximum(x)
        @test isapprox(f.estimates[4], 10.0; rtol = 0.25)

        true_sl = 2.0 + Distributions.LogNormal(0.5, 0.4)      # θ = 2, δ = 2.5, γ = -1.25
        y = rand(MersenneTwister(23), true_sl, 1500)
        g = fit_distribution(y; family = :johnson_sl)
        @test g.parameters == ["γ", "δ", "θ"] && g.n_params == 3
        @test g.loglik >= loglik_of(true_sl, y) - 1e-6
        @test g.estimates[3] < minimum(y)
        @test isapprox(g.estimates[3], 2.0; atol = 0.5)
        @test isapprox(g.estimates[2], 2.5; rtol = 0.3)
    end

    @testset "GLog and SHASH" begin
        true_g = GeneralizedLog(1.0, 0.5, 2.0)
        x = rand(MersenneTwister(24), true_g, 2000)
        @test any(<(0), x)                                       # λ > 0 admits negatives
        f = fit_distribution(x; family = :glog)
        @test f.parameters == ["μ", "σ", "λ"]
        @test f.loglik >= loglik_of(true_g, x) - 1e-6
        @test isapprox(f.estimates[1], 1.0; atol = 0.3)

        true_s = SHASH(0.3, 1.2, 1.0, 2.0)
        y = rand(MersenneTwister(25), true_s, 2000)
        g = fit_distribution(y; family = :shash)
        @test g.parameters == ["γ", "δ", "θ", "σ"]
        @test g.loglik >= loglik_of(true_s, y) - 1e-6
        @test isapprox(g.estimates[3], 1.0; atol = 0.6)
    end

    @testset "Weibull with threshold" begin
        true_w = 5.0 + Distributions.Weibull(2.5, 3.0)         # θ = 5, β = 2.5, α = 3
        x = rand(MersenneTwister(26), true_w, 2000)
        f = fit_distribution(x; family = :weibull_threshold)
        @test f.parameters == ["α", "β", "θ"] && f.types == ["Scale", "Shape", "Threshold"]
        @test f.loglik >= loglik_of(true_w, x) - 1e-6
        @test f.estimates[3] < minimum(x)
        @test isapprox(f.estimates[3], 5.0; atol = 0.5)

        # fixed θ = 5 reduces to the 2-parameter fit of x - 5
        g = fit_distribution(x; family = :weibull_threshold, fixed = Dict(:theta => 5.0))
        w2 = fit_distribution(x .- 5; family = :weibull)
        @test isapprox(g.estimates[1:2], w2.estimates; rtol = 2e-3)
        @test g.n_params == 2
        # nested: the threshold fit cannot be worse than the 2-parameter fit
        w = fit_distribution(x; family = :weibull)
        @test f.loglik >= w.loglik - 1e-6
    end

    @testset "normal mixtures" begin
        rng = MersenneTwister(27)
        x = vcat(randn(rng, 300), 6.0 .+ 1.5 .* randn(rng, 200))
        f = fit_distribution(x; family = :normal_mixture2)
        @test f.parameters == ["μ1", "σ1", "π1", "μ2", "σ2"] && f.n_params == 5
        @test f.types == ["Location", "Dispersion", "Proportion", "Location", "Dispersion"]
        @test isapprox(f.estimates[1], 0.0; atol = 0.4)
        @test isapprox(f.estimates[4], 6.0; atol = 0.5)
        @test isapprox(f.estimates[3], 0.6; atol = 0.1)
        truth = Distributions.MixtureModel([Distributions.Normal(0, 1), Distributions.Normal(6, 1.5)], [0.6, 0.4])
        @test f.loglik >= loglik_of(truth, x) - 1e-6
        @test f.dist isa Distributions.MixtureModel
        @test Distributions.cdf(f.dist, Distributions.quantile(f.dist, 0.3)) ≈ 0.3 atol = 1e-6
        @test all(isfinite, f.stderr) && all(f.ci_low .<= f.estimates .<= f.ci_high)
        @test f.aicc ≈ f.neg2loglik + 10 + 2 * 5 * 6 / (500 - 6) atol = 1e-8

        g = fit_distribution(x; family = :normal_mixture3)
        @test g.n_params == 8 && length(g.parameters) == 8
        @test isfinite(g.loglik)
        n1 = fit_distribution(x; family = :normal)
        @test f.loglik > n1.loglik + 50                           # bimodal data: mixture wins clearly
        cmp = compare_distributions([n1, f])
        @test cmp.rows[1].family === :normal_mixture2
    end

    @testset "smooth curve" begin
        x = [1.0, 2, 3, 4, 5]
        kd = smooth_curve(x)
        @test kd isa KernelDensityEstimate && kd.h > 0 && length(kd.points) == 5
        grid = range(-20, 26; length = 20_001)
        @test sum(Distributions.pdf(kd, g) for g in grid) * step(grid) ≈ 1.0 atol = 1e-4
        @test Distributions.cdf(kd, Distributions.quantile(kd, 0.3)) ≈ 0.3 atol = 1e-8
        @test smooth_curve(x; bandwidth = 0.25).h == 0.25
        @test_throws ArgumentError smooth_curve(x; bandwidth = 0.0)
        @test_throws ArgumentError smooth_curve(Float64[])
        dt = DataTable("t"; columns = [Column("x", x)])
        @test smooth_curve(dt, :x).h == kd.h
        # the reference excludes the smooth curve from "Fit All"; it is not a family
        @test !(:smooth_curve in distribution_families())
    end
end
