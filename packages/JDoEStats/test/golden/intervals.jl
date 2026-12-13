# Tolerance / prediction intervals and process capability: Howe's factor and
# the noncentral-t one-sided factor by formula, prediction half-widths and the
# F-based standard-deviation interval, capability indices for a hand case.
using Distributions

@testset "golden: intervals and capability" begin
    x = [8.0, 9.0, 10.0, 11.0, 12.0]
    s = sqrt(2.5)
    @testset "tolerance interval" begin
        ti = tolerance_interval(x; proportion = 0.9, level = 0.95)
        k = sqrt(4 * (1 + 1 / 5) * quantile(Normal(), 0.95)^2 / quantile(Chisq(4), 0.05))
        @test ti.factor ≈ k
        @test ti.lower ≈ 10 - k * s && ti.upper ≈ 10 + k * s
        @test ti.n == 5 && ti.sides == 2
        one = tolerance_interval(x; proportion = 0.9, level = 0.95, sides = 1)
        δ = quantile(Normal(), 0.9) * sqrt(5)
        @test one.factor ≈ quantile(NoncentralT(4, δ), 0.95) / sqrt(5)
        @test one.factor < ti.factor
        dt = DataTable("t"; columns = [Column("x", x)])
        @test tolerance_interval(dt, :x).factor ≈ ti.factor
        @test_throws ArgumentError tolerance_interval(x; proportion = 1.2)
        @test_throws ArgumentError tolerance_interval(x; sides = 3)
        @test_throws ArgumentError tolerance_interval([1.0])
    end
    @testset "prediction interval" begin
        p1 = prediction_interval(x)
        half = quantile(TDist(4), 0.975) * s * sqrt(1 + 1 / 5)
        @test p1.lower ≈ 10 - half && p1.upper ≈ 10 + half
        @test isnan(p1.std_lower) && p1.future_n == 1
        p3 = prediction_interval(x; future_n = 3)
        @test p3.upper - 10 ≈ quantile(TDist(4), 0.975) * s * sqrt(1 / 3 + 1 / 5)
        @test p3.std_lower ≈ s * sqrt(quantile(FDist(2, 4), 0.025))
        @test p3.std_upper ≈ s * sqrt(quantile(FDist(2, 4), 0.975))
        one = prediction_interval(x; sides = 1)
        @test one.upper - 10 ≈ quantile(TDist(4), 0.95) * s * sqrt(1 + 1 / 5)
        @test_throws ArgumentError prediction_interval(x; future_n = 0)
    end
    @testset "process capability" begin
        pc = process_capability(x; lsl = 7, usl = 13, target = 10)
        @test pc.cp ≈ 1 / s && pc.cpk ≈ 1 / s && pc.cpl ≈ 1 / s && pc.cpu ≈ 1 / s
        @test pc.cpm ≈ 1 / s                                   # centred on the target
        @test pc.z_lsl ≈ 3 / s && pc.z_usl ≈ 3 / s
        ptail = cdf(Normal(), -3 / s)
        @test pc.pct_total ≈ 200 * ptail && pc.ppm_below ≈ 1e6 * ptail
        @test pc.z_bench ≈ quantile(Normal(), 1 - 2ptail)
        @test pc.sigma_quality ≈ pc.z_bench + 1.5
        @test pc.actual_pct_total == 0
        @test pc.cp_lower ≈ pc.cp * sqrt(quantile(Chisq(4), 0.025) / 4)
        @test pc.cp_upper ≈ pc.cp * sqrt(quantile(Chisq(4), 0.975) / 4)
        @test pc.cpk_lower < pc.cpk < pc.cpk_upper
        @test pc.cpl_lower < pc.cpl < pc.cpl_upper
        @test pc.cpl_lower ≈ pc.cpu_lower && pc.cpl_upper ≈ pc.cpu_upper   # symmetric case
        # the noncentral-t limits invert the cdf at the observed statistic
        t = 3 * sqrt(5) * pc.cpl
        @test cdf(NoncentralT(4, 3 * sqrt(5) * pc.cpl_lower), t) ≈ 0.975 atol = 1e-6
        @test cdf(NoncentralT(4, 3 * sqrt(5) * pc.cpl_upper), t) ≈ 0.025 atol = 1e-6
        one = process_capability(x; usl = 13)
        @test isnan(one.cp) && isnan(one.cpl) && one.cpk ≈ one.cpu
        @test one.pct_below == 0 && one.pct_total ≈ 100 * ptail
        known = process_capability(x; lsl = 7, usl = 13, sigma = 1.0)
        @test known.cp ≈ 1.0 && known.std == 1.0
        shifted = process_capability(x .+ 1; lsl = 7, usl = 13, target = 10)
        @test shifted.cpm < shifted.cp && shifted.cpk ≈ shifted.cpu
        @test_throws ArgumentError process_capability(x)
        @test_throws ArgumentError process_capability(x; lsl = 13, usl = 7)
        @test_throws ArgumentError process_capability(x; lsl = 7, sigma = 0)
    end
end
