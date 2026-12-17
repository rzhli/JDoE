# Power and sample size: classical values (z power 0.8075, two-sample t at
# n = 64 → 0.8015, n = 97 / 385 for interval margins), exact identities
# (ANOVA with two groups = two-sample t, paired with ρ = 0 = one-sample
# with σ√2), hand-worked binomial and Poisson critical regions, the Observed
# equivalence and sigma-quality formulas.
using Distributions

@testset "golden: power and sample size" begin
    @testset "means" begin
        z = power_one_mean(32; delta = 0.5, sigma = 1, method = :z)
        @test z.power ≈ 0.8075 atol = 1e-3
        @test z.method === :z && z.calculator == "Power for One Sample Mean"
        t = power_one_mean(32; delta = 0.5, sigma = 1)
        @test t.power < z.power && z.power - t.power < 0.05
        @test t.details[:noncentrality] ≈ 0.5 * sqrt(32)
        @test power_one_mean(32; delta = -0.5, sigma = 1).power ≈ t.power          # direction-free
        @test power_one_mean(32; delta = 0.5, sigma = 1, sides = 1).power > t.power
        @test sample_size_one_mean(; delta = 0.5, sigma = 1) in 33:35
        two = power_two_means(64, 64; delta = 0.5, sigma1 = 1)
        @test two.power ≈ 0.8015 atol = 3e-3
        @test two.details[:df] == 126
        @test sample_size_two_means(; delta = 0.5, sigma1 = 1) == 64
        welch = power_two_means(30, 40; delta = 1, sigma1 = 1, sigma2 = 2)
        @test welch.details[:df] ≈ (1 / 30 + 4 / 40)^2 / ((1 / 30)^2 / 29 + (4 / 40)^2 / 39)
        paired = power_paired_means(20; delta = 0.5, sigma1 = 1, sigma2 = 1, rho = 0)
        @test paired.power ≈ power_one_mean(20; delta = 0.5, sigma = sqrt(2)).power
        @test power_paired_means(20; delta = 0.5, sigma1 = 1, rho = 0.5).power > paired.power
        @test power_paired_means(20; delta = 0.5, sigma1 = 1, rho = 0.5).details[:sd_difference] ≈ 1.0
        @test_throws ArgumentError power_one_mean(1; delta = 1, sigma = 1)
        @test_throws ArgumentError power_one_mean(10; delta = 1, sigma = 1, sides = 3)
        @test_throws ArgumentError power_one_mean(10; delta = 1, sigma = 1, method = :nope)
    end

    @testset "ANOVA equals two-sample t with two groups" begin
        a = power_anova(20; means = [0, 0.8], sigma = 1)
        t = power_two_means(20, 20; delta = 0.8, sigma1 = 1)
        @test a.power ≈ t.power atol = 1e-6
        @test a.details[:noncentrality] ≈ t.details[:noncentrality]^2
        b = power_anova(10; means = [0, 0.5, 1], sigma = 1)
        @test b.details[:noncentrality] ≈ 5.0 && b.details[:df1] == 2 && b.details[:df2] == 27
        @test power_anova(10; means = [0, 1, 2], sigma = 1).power > b.power
        @test power_anova(10; means = [1, 1, 1], sigma = 1).power ≈ 0.05
        @test sample_size_anova(; means = [0, 0.5, 1], sigma = 1) >= 10
    end

    @testset "proportions" begin
        ex = power_one_proportion(30; p0 = 0.5, p1 = 0.7, sides = 1)
        @test ex.details[:upper_critical] == 20 && ex.power ≈ ccdf(Binomial(30, 0.7), 19)
        @test ex.power ≈ 0.7304 atol = 2e-3
        two_sided = power_one_proportion(30; p0 = 0.5, p1 = 0.7)
        @test two_sided.power < ex.power
        nm = power_one_proportion(100; p0 = 0.5, p1 = 0.6, method = :normal)
        @test 0.4 < nm.power < 0.6
        @test sample_size_one_proportion(; p0 = 0.5, p1 = 0.6, method = :normal) in 190:200
        tp = power_two_proportions(100, 100; p1 = 0.5, p2 = 0.65)
        @test 0.5 < tp.power < 0.7
        @test sample_size_two_proportions(; p1 = 0.5, p2 = 0.65) in 165:175
        @test_throws ArgumentError power_one_proportion(10; p0 = 0, p1 = 0.5)
        @test_throws ArgumentError power_one_proportion(10; p0 = 0.5, p1 = 0.6, method = :nope)
    end

    @testset "variances" begin
        v = power_one_variance(30; sigma0 = 1, sigma1 = 1.5, sides = 1)
        @test v.power ≈ ccdf(Chisq(29), quantile(Chisq(29), 0.95) / 2.25)
        @test v.power ≈ 0.923 atol = 5e-3
        @test power_one_variance(30; sigma0 = 1, sigma1 = 1.5).power < v.power
        @test power_one_variance(30; sigma0 = 1, sigma1 = 0.5, sides = 1).power > 0.9
        f = power_two_variances(31, 31; ratio = 2, sides = 1)
        @test f.power ≈ ccdf(FDist(30, 30), quantile(FDist(30, 30), 0.95) / 2)
        @test 0.5 < f.power < 0.7
        @test power_two_variances(31, 31; ratio = 2).power < f.power
    end

    @testset "equivalence (Observed formulas)" begin
        ez = power_equivalence_one_mean(50; delta = 0, sigma = 1, margin = 0.3, method = :z)
        q = 0.3 / (1 / sqrt(50))
        @test ez.power ≈ cdf(Normal(), quantile(Normal(), 0.05) + q) - cdf(Normal(), quantile(Normal(), 0.95) - q)
        @test ez.power ≈ 0.3662 atol = 1e-3
        et = power_equivalence_one_mean(50; delta = 0, sigma = 1, margin = 0.3)
        @test et.power < ez.power && et.method === :t
        @test power_equivalence_one_mean(50; delta = 0.1, sigma = 1, margin = 0.3).power < et.power
        @test sample_size_equivalence_one_mean(; delta = 0, sigma = 1, margin = 0.3) > 50
        ni = power_equivalence_one_mean(50; delta = 0, sigma = 1, margin = 0.3, kind = :noninferiority)
        @test ni.power ≈ 1 - cdf(NoncentralT(49, 0.3 * sqrt(50)), quantile(TDist(49), 0.95))
        sup = power_equivalence_one_mean(50; delta = 0.5, sigma = 1, margin = 0.3, kind = :superiority)
        @test sup.power ≈ 1 - cdf(NoncentralT(49, 0.2 * sqrt(50)), quantile(TDist(49), 0.95))
        e2 = power_equivalence_two_means(40, 40; delta = 0, sigma1 = 1, margin = 0.4, method = :z)
        @test e2.details[:se] ≈ sqrt(2 / 40) && e2.details[:df] == 78
        @test 0 < e2.power < 1
        @test_throws ArgumentError power_equivalence_one_mean(50; delta = 0, sigma = 1)
        @test_throws ArgumentError power_equivalence_one_mean(50; delta = 0, sigma = 1, margin = 0.3, kind = :nope)
    end

    @testset "counts per unit (Observed)" begin
        c = power_counts_per_unit(10; lambda0 = 1, lambda1 = 2, sides = 1)
        @test c.details[:upper_critical] == quantile(Poisson(10), 0.95)
        @test c.power ≈ ccdf(Poisson(20), quantile(Poisson(10), 0.95))
        @test c.power ≈ 0.8435 atol = 2e-3
        @test power_counts_per_unit(10; lambda0 = 1, lambda1 = 2).power < c.power
        @test power_counts_per_unit(10; lambda0 = 2, lambda1 = 1, sides = 1).power > 0.5
        @test sample_size_counts_per_unit(; lambda0 = 1, lambda1 = 2, sides = 1) <= 10
        w = power_two_counts_per_unit(20, 20; lambda1 = 1, lambda2 = 2)
        @test w.details[:sigma] ≈ sqrt(1 / 20 + 1 / 40) && w.details[:log_ratio] ≈ log(2)
        @test w.power ≈ ccdf(Normal(log(2), w.details[:sigma]), 1.95996 * w.details[:sigma]) +
                        cdf(Normal(log(2), w.details[:sigma]), -1.95996 * w.details[:sigma]) atol = 1e-4
        @test power_two_counts_per_unit(20, 20; lambda1 = 1, lambda2 = 2, sides = 1).power > w.power - 1e-9
    end

    @testset "margins, interval widths, sigma quality level" begin
        @test margin_of_error_one_mean(100; sigma = 10).value ≈ 1.95996 atol = 1e-4
        @test margin_of_error_one_mean(100; sigma = 10, method = :t).value > 1.95996
        @test margin_of_error_one_proportion(400; p = 0.5).value ≈ 1.95996 * 0.025 atol = 1e-5
        @test margin_of_error_two_means(50, 50; sigma1 = 2).value ≈ 1.95996 * sqrt(8 / 50) atol = 1e-4
        @test sample_size_for_margin_one_mean(2; sigma = 10) == 97
        @test sample_size_for_margin_one_proportion(0.05) == 385
        @test sample_size_for_margin_one_proportion(0.05; p = 0.3) == 323
        cw = ci_width_counts_per_unit(1; lambda = 10)
        @test cw.value ≈ quantile(Chisq(22), 0.975) / 2 - quantile(Chisq(20), 0.025) / 2
        @test cw.value ≈ 13.595 atol = 0.02
        @test margin_of_error_two_counts_per_unit(10, 20; lambda1 = 1, lambda2 = 2).value ≈ 1.95996 * sqrt(0.1 + 0.1) atol = 1e-4
        @test sigma_quality_level(1000, 5) ≈ quantile(Normal(), 0.995) + 1.5
        @test sigma_quality_level(1000, 5) ≈ 4.0758 atol = 1e-3
        @test sigma_quality_level(100, 99) == 0.0                 # Φ⁻¹(0.01) + 1.5 < 0 → clamped
        @test_throws ArgumentError sigma_quality_level(10, 10)
        @test_throws ArgumentError sample_size_for_margin_one_mean(0; sigma = 1)
        @test sample_size(n -> power_one_mean(n; delta = 0.5, sigma = 1).power) == sample_size_one_mean(; delta = 0.5, sigma = 1)
        @test_throws ArgumentError sample_size(n -> 0.1; power = 0.9, hi = 100)
    end
end
