# One-way ANOVA and Compare Means: hand-worked sums of squares, the
# studentized-range and many-to-one t distributions against exact identities
# and classical table values, and the four comparison methods on a small
# three-group example.
using Distributions
using HypothesisTests

@testset "golden: oneway and compare means" begin
    g1 = [1.0, 2, 3, 4, 5]
    g2 = [2.0, 4, 6, 8, 10]
    g3 = [1.0, 1, 2, 2, 3]

    @testset "studentized range" begin
        # q(p; 2, ν) = √2 · t_{(1+p)/2, ν}
        for ν in (5, 30, Inf)
            t = ν == Inf ? Distributions.quantile(Distributions.Normal(), 0.975) :
                           Distributions.quantile(Distributions.TDist(ν), 0.975)
            @test studentized_range_quantile(0.95, 2, ν) ≈ sqrt(2) * t atol = 2e-4
        end
        @test studentized_range_quantile(0.95, 3, 10) ≈ 3.877 atol = 5e-3     # table
        @test studentized_range_quantile(0.95, 4, 20) ≈ 3.958 atol = 5e-3
        @test studentized_range_quantile(0.99, 3, 10) ≈ 5.270 atol = 6e-3
        @test studentized_range_quantile(0.95, 3, 12) ≈ 3.773 atol = 5e-3
        q = studentized_range_quantile(0.9, 5, 15)
        @test studentized_range_cdf(q, 5, 15) ≈ 0.9 atol = 1e-6
        @test studentized_range_cdf(0.0, 3, 10) == 0.0
        @test studentized_range_cdf(1.0, 3, 10) < studentized_range_cdf(2.0, 3, 10)
        # independent quadrature implementation agrees with Distributions.StudentizedRange
        @test JDoEStats._studentized_range_cdf_quadrature(3.877, 3, 10) ≈ 0.95 atol = 2e-4
        @test JDoEStats._studentized_range_quantile_quadrature(0.95, 4, 20) ≈ studentized_range_quantile(0.95, 4, 20) atol = 2e-3
        @test JDoEStats._studentized_range_quantile_quadrature(0.95, 3, Inf) ≈ studentized_range_quantile(0.95, 3, Inf) atol = 2e-3
        @test_throws ArgumentError studentized_range_quantile(0.95, 1, 10)
        @test_throws ArgumentError studentized_range_quantile(1.5, 3, 10)
    end

    @testset "many-to-one t (Dunnett / Hsu)" begin
        # one comparison reduces to Student's t
        λ1 = [sqrt(0.5)]
        @test dunnett_quantile(0.95, λ1, 10) ≈ Distributions.quantile(Distributions.TDist(10), 0.975) atol = 2e-4
        @test dunnett_quantile(0.95, λ1, 10; two_sided = false) ≈ Distributions.quantile(Distributions.TDist(10), 0.95) atol = 2e-4
        @test dunnett_quantile(0.95, λ1, Inf) ≈ 1.95996 atol = 2e-4
        λ2 = fill(sqrt(0.5), 2)
        @test dunnett_quantile(0.95, λ2, 10) ≈ 2.57 atol = 0.02                   # table, two-sided
        @test dunnett_quantile(0.95, λ2, 10; two_sided = false) ≈ 2.15 atol = 0.02 # table, one-sided
        @test dunnett_quantile(0.95, fill(sqrt(0.5), 3), 10) ≈ 2.76 atol = 0.02
        @test dunnett_quantile(0.95, λ2, 12) ≈ 2.50 atol = 0.02
        c = dunnett_quantile(0.9, λ2, 8)
        @test dunnett_cdf(c, λ2, 8) ≈ 0.9 atol = 1e-6
        @test dunnett_lambdas([5, 5, 5], 1) ≈ fill(sqrt(0.5), 2)
        @test dunnett_lambdas([10, 5], 2) ≈ [sqrt(10 / 15)]
        @test_throws ArgumentError dunnett_cdf(1.0, Float64[], 10)
        @test_throws ArgumentError dunnett_cdf(1.0, [1.0], 10)
    end

    @testset "oneway anova" begin
        a = oneway_anova([g1, g2, g3]; levels = ["a", "b", "c"])
        @test a.levels == ["a", "b", "c"] && a.n == [5, 5, 5] && a.n_total == 15
        @test a.means ≈ [3.0, 6.0, 1.8] && a.mean_response ≈ 3.6
        @test a.ss_model ≈ 46.8 && a.ss_error ≈ 52.8 && a.ss_total ≈ 99.6
        @test a.df_model == 2 && a.df_error == 12 && a.df_total == 14
        @test a.ms_model ≈ 23.4 && a.ms_error ≈ 4.4
        @test a.f ≈ 23.4 / 4.4
        ht = HypothesisTests.OneWayANOVATest(g1, g2, g3)
        @test a.f ≈ HypothesisTests.teststatistic(ht) && a.p ≈ HypothesisTests.pvalue(ht)
        @test a.rsquare ≈ 46.8 / 99.6
        @test a.adj_rsquare ≈ 1 - 4.4 / (99.6 / 14)
        @test a.rmse ≈ sqrt(4.4)
        @test a.std_error ≈ fill(sqrt(4.4 / 5), 3)
        q = Distributions.quantile(Distributions.TDist(12), 0.975)
        @test a.upper[1] ≈ 3 + q * sqrt(4.4 / 5) && a.lower[1] ≈ 3 - q * sqrt(4.4 / 5)
        dt = DataTable("t"; columns = [Column("y", vcat(g1, g2, g3)),
                                       Column("g", vcat(fill("a", 5), fill("b", 5), fill("c", 5)))])
        @test oneway_anova(dt, :y, :g).ss_model ≈ 46.8
        @test_throws ArgumentError oneway_anova([g1])
        @test_throws ArgumentError oneway_anova([g1, g2]; levels = ["only"])
    end

    @testset "Student's t each pair" begin
        c = compare_means([g1, g2, g3]; method = :student, levels = ["a", "b", "c"])
        @test c.quantile_name == "t" && c.df == 12 && c.mse ≈ 4.4
        @test c.quantile ≈ Distributions.quantile(Distributions.TDist(12), 0.975)
        @test c.order == [2, 1, 3]                                     # means 6, 3, 1.8
        lsd = c.quantile * sqrt(4.4 * 0.4)
        @test c.threshold[1, 2] ≈ 3 - lsd && c.threshold[2, 3] ≈ 1.2 - lsd && c.threshold[1, 3] ≈ 4.2 - lsd
        @test c.threshold[1, 2] > 0 && c.threshold[2, 3] < 0
        @test c.letters == ["B", "A", "B"]
        @test length(c.comparisons) == 3
        top = c.comparisons[1]
        @test top.i == 2 && top.j == 3 && top.difference ≈ 4.2 && top.se ≈ sqrt(4.4 * 0.4)
        @test top.pvalue ≈ 2 * Distributions.ccdf(Distributions.TDist(12), 4.2 / sqrt(4.4 * 0.4))
        @test top.lower ≈ 4.2 - lsd && top.upper ≈ 4.2 + lsd
        @test issorted([x.difference for x in c.comparisons]; rev = true)
        @test isempty(c.threshold_min) && c.control == 0
    end

    @testset "Tukey-Kramer HSD" begin
        c = compare_means([g1, g2, g3]; levels = ["a", "b", "c"])
        @test c.method === :tukey && c.quantile_name == "q*"
        @test c.quantile ≈ 3.773 atol = 5e-3
        hsd = c.quantile * sqrt(4.4 / 2 * 0.4)
        @test c.threshold[1, 2] ≈ 3 - hsd && c.threshold[1, 2] < 0            # b vs a not significant
        @test c.threshold[1, 3] ≈ 4.2 - hsd && c.threshold[1, 3] > 0          # b vs c significant
        @test c.letters == ["AB", "A", "B"]
        p_bc = c.comparisons[1].pvalue
        @test p_bc ≈ 1 - studentized_range_cdf(4.2 / sqrt(4.4 * 0.4) * sqrt(2), 3, 12)
        @test p_bc < 0.05
        @test c.comparisons[2].pvalue > 0.05                                   # b vs a
        @test compare_means([g1, g2]; method = :tukey).comparisons[1].pvalue ≈
              compare_means([g1, g2]; method = :student).comparisons[1].pvalue atol = 1e-4   # k = 2: q* = √2 t
    end

    @testset "Dunnett with a control" begin
        c = compare_means([g1, g2, g3]; method = :dunnett, control = 1, levels = ["a", "b", "c"])
        @test c.control == 1 && c.quantile_name == "|d|"
        @test c.quantile ≈ 2.50 atol = 0.02
        @test length(c.comparisons) == 2
        bv = c.comparisons[findfirst(x -> x.i == 2, c.comparisons)]
        @test bv.j == 1 && bv.difference ≈ 3.0 && bv.se ≈ sqrt(4.4 * 0.4)
        @test bv.pvalue > 0.05 && bv.pvalue < 0.5                             # t = 2.26 < |d| = 2.50
        @test bv.lower ≈ 3 - c.quantile * bv.se
        named = compare_means([g1, g2, g3]; method = :dunnett, control = "c", levels = ["a", "b", "c"])
        @test named.control == 3
        @test_throws ArgumentError compare_means([g1, g2, g3]; method = :dunnett, control = "zz", levels = ["a", "b", "c"])
    end

    @testset "Hsu's MCB" begin
        c = compare_means([g1, g2, g3]; method = :hsu, levels = ["a", "b", "c"])
        @test c.quantile_name == "d"
        @test c.quantile ≈ 2.11 atol = 0.03                                   # one-sided, 2 comparisons, ν = 12
        @test size(c.threshold_min) == (3, 3)
        @test length(c.comparisons) == 3
        best = c.comparisons[findfirst(x -> x.i == 2, c.comparisons)]        # b against the best other (a)
        @test best.j == 1 && best.difference ≈ 3.0
        @test best.lower == 0.0 || best.lower < 0                              # constrained interval
        @test best.upper >= 0.0 && isnan(best.pvalue)
        @test all(x -> x.lower <= 0 <= x.upper, c.comparisons)
    end

    @testset "Newman-Keuls and Games-Howell" begin
        nk = compare_means([g1, g2, g3]; method = :newman_keuls, levels = ["a", "b", "c"])
        @test nk.label == "Comparisons for each pair stepwise using Newman-Keuls" && nk.quantile_name == "q"
        @test nk.quantile ≈ studentized_range_quantile(0.95, 3, 12)
        q2 = studentized_range_quantile(0.95, 2, 12); q3 = studentized_range_quantile(0.95, 3, 12)
        s = sqrt(4.4 * 0.4)
        @test nk.threshold[1, 3] ≈ 4.2 - q3 * s / sqrt(2)
        @test nk.threshold[1, 2] ≈ 3.0 - q2 * s / sqrt(2)
        @test nk.letters == ["B", "A", "B"]
        @test all(c -> isnan(c.pvalue), nk.comparisons)

        gh = compare_means([g1, g2, g3]; method = :games_howell, levels = ["a", "b", "c"])
        @test gh.label == "Comparisons for all pairs using Games-Howell" && isnan(gh.quantile)
        ba = gh.comparisons[findfirst(c -> c.i == 2 && c.j == 1, gh.comparisons)]
        se_ba = sqrt(10 / 5 + 2.5 / 5)
        df_ba = se_ba^4 / ((2.0)^2 / 4 + (0.5)^2 / 4)
        @test ba.se ≈ se_ba
        @test ba.pvalue ≈ 1 - studentized_range_cdf(3 / se_ba * sqrt(2), 3, df_ba)
        @test ba.upper - ba.difference ≈ studentized_range_quantile(0.95, 3, df_ba) * se_ba / sqrt(2)
        @test length(gh.letters) == 3 && all(!isempty, gh.letters)
    end

    @testset "validation" begin
        @test_throws ArgumentError compare_means([g1, g2]; method = :nope)
        @test_throws ArgumentError compare_means([g1, g2]; alpha = 1.5)
        @test_throws ArgumentError compare_means([[1.0, 1], [1.0, 1]])          # zero error variance
    end
end
