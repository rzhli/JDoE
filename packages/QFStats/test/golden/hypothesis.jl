# Hypothesis tests: hand-worked goldens from the reference calculator formulas
# plus cross-checks against HypothesisTests.jl where it implements the same
# statistic.
using Distributions
using HypothesisTests

@testset "golden: hypothesis tests" begin
    x5 = [1.0, 2, 3, 4, 5]
    y5 = [2.0, 4, 6, 8, 10]

    @testset "Test Mean: t and known-sigma z, signed rank" begin
        r = test_mean(x5; mu0 = 2)
        @test r.method === :t && r.n == 5 && r.df == 4
        @test r.statistic ≈ 1 / (sqrt(2.5) / sqrt(5))          # 1.41421
        @test r.p_two ≈ HypothesisTests.pvalue(HypothesisTests.OneSampleTTest(x5, 2))
        @test r.p_greater ≈ HypothesisTests.pvalue(HypothesisTests.OneSampleTTest(x5, 2); tail = :right)
        @test r.p_less ≈ HypothesisTests.pvalue(HypothesisTests.OneSampleTTest(x5, 2); tail = :left)
        @test r.p_two ≈ 2 * min(r.p_greater, r.p_less) atol = 1e-12
        @test r.ci_low ≈ 1.0368 atol = 1e-3
        @test r.ci_high ≈ 4.9632 atol = 1e-3
        @test r.sigma_given === nothing && r.std ≈ sqrt(2.5)

        z = test_mean(x5; mu0 = 2, sigma = 1)
        @test z.method === :z && isnan(z.df) && z.sigma_given == 1.0
        @test z.statistic ≈ sqrt(5)                            # (3-2)/(1/√5)
        @test z.p_two ≈ 2 * (1 - Distributions.cdf(Distributions.Normal(), sqrt(5)))
        @test z.ci_high - z.ci_low ≈ 2 * 1.95996 / sqrt(5) atol = 1e-4
        @test_throws ArgumentError test_mean([1.0]; mu0 = 0)
        @test_throws ArgumentError test_mean(x5; mu0 = 0, sigma = -1)

        sr = signed_rank_test(x5; mu0 = 2)                      # diffs -1, 0, 1, 2, 3 → zero dropped
        @test sr.n == 4 && sr.w_plus ≈ 8.5 && sr.statistic ≈ 8.5 - 5
        ht = HypothesisTests.SignedRankTest(x5 .- 2)
        @test sr.p_two ≈ HypothesisTests.pvalue(ht)
        @test sr.p_greater ≈ HypothesisTests.pvalue(ht; tail = :right)
        @test sr.method === :exact
        @test_throws ArgumentError signed_rank_test([3.0, 3.0]; mu0 = 3)
    end

    @testset "Test Std Dev" begin
        r = test_std_dev(x5; sigma0 = 1)
        @test r.statistic ≈ 10.0 && r.df == 4 && r.estimate ≈ sqrt(2.5)
        @test r.p_greater ≈ Distributions.ccdf(Distributions.Chisq(4), 10)
        @test r.p_two ≈ 2 * r.p_greater                         # upper tail is the smaller one
        @test r.p_less ≈ 1 - r.p_greater
        @test_throws ArgumentError test_std_dev(x5; sigma0 = 0)
    end

    @testset "Test Probabilities" begin
        r = test_probabilities([30, 20])
        @test r.expected == [25.0, 25.0] && r.df == 1
        @test r.pearson_chisq ≈ 2.0
        @test r.lr_chisq ≈ 2 * (30 * log(1.2) + 20 * log(0.8))
        @test r.p_pearson ≈ Distributions.ccdf(Distributions.Chisq(1), 2.0)
        bt = HypothesisTests.BinomialTest(30, 50, 0.5)
        @test r.exact_p_two ≈ HypothesisTests.pvalue(bt)
        @test r.exact_p_greater ≈ HypothesisTests.pvalue(bt; tail = :right)
        three = test_probabilities([10, 20, 30]; probs = [0.2, 0.3, 0.5])
        @test three.df == 2 && isnan(three.exact_p_two)
        @test three.expected ≈ [12.0, 18.0, 30.0]
        @test_throws ArgumentError test_probabilities([10, 20]; probs = [0.6, 0.6])
        @test_throws ArgumentError test_probabilities([10])
    end

    @testset "Test Proportion and intervals" begin
        r = test_proportion(30, 50; p0 = 0.5)
        @test r.estimate ≈ 0.6 && r.se ≈ sqrt(0.25 / 50)
        @test r.statistic ≈ 0.1 / sqrt(0.25 / 50)
        @test r.p_two ≈ 2 * (1 - Distributions.cdf(Distributions.Normal(), r.statistic))
        @test r.interval === :wald
        @test r.ci_low ≈ 0.6 - 1.95996 * sqrt(0.24 / 50) atol = 1e-4
        lo, hi = proportion_interval(30, 50; method = :exact)
        @test lo ≈ 0.4519 atol = 2e-3                                  # Clopper-Pearson tables
        @test hi ≈ 0.7346 atol = 2e-3
        @test proportion_interval(0, 10; method = :exact)[1] == 0.0
        @test proportion_interval(10, 10; method = :exact)[2] == 1.0
        e = test_proportion(30, 50; p0 = 0.5, method = :exact)
        @test e.interval === :exact && e.p_two ≈ HypothesisTests.pvalue(HypothesisTests.BinomialTest(30, 50, 0.5))
        @test_throws ArgumentError test_proportion(60, 50; p0 = 0.5)
        @test_throws ArgumentError test_proportion(30, 50; p0 = 1.0)
        @test_throws ArgumentError proportion_interval(3, 5; method = :nope)
    end

    @testset "two-sample means: pooled, Welch, z" begin
        p = two_sample_means(x5, y5)
        @test p.method === :pooled_t && p.difference ≈ 3.0 && p.df == 8
        @test p.se ≈ sqrt(2.5)                                   # ((4·2.5+4·10)/8)·(2/5)
        @test p.pooled_std ≈ sqrt(6.25)
        ht = HypothesisTests.EqualVarianceTTest(x5, y5)
        @test abs(p.statistic) ≈ abs(ht.t) && p.p_two ≈ HypothesisTests.pvalue(ht)
        @test p.ci_low < 3 < p.ci_high
        w = two_sample_means(x5, y5; pooled = false)
        @test w.method === :welch_t
        @test w.df ≈ 2.5^2 / (0.5^2 / 4 + 2^2 / 4)              # Satterthwaite
        hw = HypothesisTests.UnequalVarianceTTest(x5, y5)
        @test w.df ≈ hw.df && w.p_two ≈ HypothesisTests.pvalue(hw)
        z = two_sample_means(x5, y5; sigma = (1.0, 2.0))
        @test z.method === :z && z.se ≈ 1.0 && z.statistic ≈ 3.0
        h = two_sample_means(x5, y5; hyp = 3)
        @test h.statistic ≈ 0.0 atol = 1e-12
        @test h.p_two ≈ 1.0
        dt = DataTable("t"; columns = [Column("y", vcat(x5, y5)), Column("g", vcat(fill("a", 5), fill("b", 5)))])
        @test two_sample_means(dt, :y, :g).difference ≈ 3.0
        @test_throws ArgumentError two_sample_means([1.0], y5)
    end

    @testset "two-sample proportions and variances" begin
        r = two_sample_proportions(30, 50, 20, 50)
        @test r.p1 ≈ 0.6 && r.p2 ≈ 0.4 && r.pooled_p ≈ 0.5 && r.difference ≈ -0.2
        @test r.se ≈ 0.1 && r.statistic ≈ -2.0
        @test r.p_two ≈ 2 * Distributions.cdf(Distributions.Normal(), -2.0)
        u = two_sample_proportions(30, 50, 20, 50; pooled = false)
        @test u.se ≈ sqrt(0.24 / 50 + 0.24 / 50) && u.statistic ≈ -0.2 / u.se
        @test r.ci_low ≈ -0.2 - 1.95996 * u.se atol = 1e-4
        @test_throws ArgumentError two_sample_proportions(0, 10, 0, 10)

        v = two_sample_variances(x5, y5)
        @test v.ratio ≈ 4.0 && v.statistic ≈ 4.0 && v.df_num == 4 && v.df_den == 4
        f = Distributions.FDist(4, 4)
        @test v.p_two ≈ 2 * min(Distributions.cdf(f, 4.0), Distributions.ccdf(f, 4.0))
        hf = HypothesisTests.VarianceFTest(y5, x5)
        @test v.statistic ≈ hf.F && v.p_two ≈ HypothesisTests.pvalue(hf)
        @test v.ci_low ≈ 4 / Distributions.quantile(f, 0.975)
        @test v.ci_high ≈ 4 / Distributions.quantile(f, 0.025)
        @test two_sample_variances(x5, y5; hyp_ratio = 4).statistic ≈ 1.0
    end

    @testset "unequal variances and Welch ANOVA" begin
        g1, g2, g3 = x5, y5, [1.0, 1, 2, 2, 3]
        r = unequal_variances([g1, g2, g3])
        @test r.n == [5, 5, 5] && r.std ≈ [sqrt(2.5), sqrt(10), std(g3)]
        @test r.mean_abs_dif_mean[1] ≈ mean(abs.(x5 .- 3))
        @test r.mean_abs_dif_median[1] ≈ mean(abs.(x5 .- 3))
        names = [t.name for t in r.tests]
        @test names == ["O'Brien[.5]", "Brown-Forsythe", "Levene", "Bartlett"]
        lev = r.tests[3]; bf = r.tests[2]
        hl = HypothesisTests.LeveneTest(g1, g2, g3)
        @test lev.statistic ≈ HypothesisTests.teststatistic(hl) atol = 1e-10
        @test lev.pvalue ≈ HypothesisTests.pvalue(hl) atol = 1e-10
        hb = HypothesisTests.BrownForsytheTest(g1, g2, g3)
        @test bf.statistic ≈ HypothesisTests.teststatistic(hb) atol = 1e-10
        @test bf.pvalue ≈ HypothesisTests.pvalue(hb) atol = 1e-10
        @test lev.df_num == 2 && lev.df_den == 12
        @test all(t -> 0 <= t.pvalue <= 1, r.tests)
        @test 0 <= r.welch_p <= 1 && r.welch_df_num == 2

        two = unequal_variances([x5, y5])
        @test [t.name for t in two.tests][end] == "F Test 2-sided"
        ft = two.tests[end]
        @test ft.statistic ≈ 4.0 && ft.pvalue ≈ two_sample_variances(x5, y5).p_two
        bart = two.tests[4]
        @test bart.name == "Bartlett" && isnan(bart.df_den) && bart.df_num == 1
        # hand: T = 8 ln 6.25 − 4 ln 2.5 − 4 ln 10, C = 1 + (1/4 + 1/4 − 1/8)/3
        T = 8 * log(6.25) - 4 * log(2.5) - 4 * log(10); C = 1 + (0.25 + 0.25 - 0.125) / 3
        @test bart.statistic ≈ T / C atol = 1e-10
        @test bart.pvalue ≈ Distributions.ccdf(Distributions.Chisq(1), T / C)
        wt = two_sample_means(x5, y5; pooled = false)
        @test two.welch_f ≈ wt.statistic^2 && two.welch_df_den ≈ wt.df && two.welch_p ≈ wt.p_two
        @test_throws ArgumentError unequal_variances([x5])
        @test_throws ArgumentError unequal_variances([x5, [1.0]])
    end

    @testset "rank-score tests" begin
        g1 = [1.0, 2, 3, 4, 5]; g2 = [6.0, 7, 8, 9, 10]
        r = rank_scores_test([g1, g2])
        @test r.scores === :wilcoxon && r.n == [5, 5]
        @test r.score_sum ≈ [15.0, 40.0] && r.expected_score ≈ [27.5, 27.5]
        @test r.score_mean ≈ [3.0, 8.0]
        @test r.s ≈ 15.0
        @test r.z ≈ (15 - 27.5 + 0.5) / sqrt(82.5 / 9 * 25 / 10)
        @test r.p_z ≈ 2 * Distributions.cdf(Distributions.Normal(), r.z)
        mw = HypothesisTests.MannWhitneyUTest(g1, g2; method = :approximate)
        @test r.p_z ≈ HypothesisTests.pvalue(mw) atol = 1e-10
        @test r.chisq ≈ 6.8181818 atol = 1e-6
        @test r.df == 1
        kw = HypothesisTests.KruskalWallisTest(g1, g2)
        @test r.chisq ≈ kw.H atol = 1e-10
        @test r.p_chisq ≈ HypothesisTests.pvalue(kw) atol = 1e-10
        @test r.hodges_lehmann ≈ 5.0
        @test r.standardized[1] ≈ -r.standardized[2]

        three = rank_scores_test([g1, g2, [2.0, 2, 3, 9]])
        kw3 = HypothesisTests.KruskalWallisTest(g1, g2, [2.0, 2, 3, 9])
        @test three.chisq ≈ kw3.H atol = 1e-10
        @test three.df == 2
        @test isnan(three.s) && isnan(three.hodges_lehmann)
        md = rank_scores_test([g1, g2]; scores = :median)
        @test md.score_sum ≈ [0.0, 5.0] && md.p_chisq < 0.01
        vw = rank_scores_test([g1, g2]; scores = :van_der_waerden)
        @test sum(vw.score_sum) ≈ 0.0 atol = 1e-12
        @test 0 <= vw.p_chisq <= 1
        @test_throws ArgumentError rank_scores_test([g1, g2]; scores = :nope)
        @test_throws ArgumentError rank_scores_test([[1.0, 1], [1.0, 1]])
        dt = DataTable("t"; columns = [Column("y", vcat(g1, g2)), Column("g", vcat(fill(1, 5), fill(2, 5)))])
        @test rank_scores_test(dt, :y, :g).chisq ≈ r.chisq
    end

    @testset "equivalence test (TOST)" begin
        e = equivalence_test(x5, y5; delta = 5)
        @test e.difference ≈ 3.0 && e.se ≈ sqrt(2.5) && e.df == 8
        @test e.t_lower ≈ 8 / sqrt(2.5) && e.t_upper ≈ -2 / sqrt(2.5)
        @test e.p_lower ≈ Distributions.ccdf(Distributions.TDist(8), e.t_lower)
        @test e.p_upper ≈ Distributions.cdf(Distributions.TDist(8), e.t_upper)
        @test e.p_max ≈ max(e.p_lower, e.p_upper) && !e.equivalent
        @test e.ci_high - e.ci_low ≈ 2 * Distributions.quantile(Distributions.TDist(8), 0.95) * sqrt(2.5)
        @test equivalence_test(x5, y5; delta = 8).equivalent
        @test_throws ArgumentError equivalence_test(x5, y5; delta = 0)
        @test_throws ArgumentError equivalence_test(x5, y5; delta = 1, alpha = 0.6)
    end

    @testset "matched pairs" begin
        m = matched_pairs(x5, y5)
        @test m.n == 5 && m.mean_difference ≈ 3.0 && m.std_difference ≈ sqrt(2.5)
        @test m.se ≈ sqrt(2.5) / sqrt(5) && m.df == 4
        @test m.statistic ≈ 3 / (sqrt(2.5) / sqrt(5))
        @test m.p_two ≈ HypothesisTests.pvalue(HypothesisTests.OneSampleTTest(y5, x5))
        @test m.correlation ≈ 1.0
        @test m.ci_low ≈ 3 - 2.7764 * sqrt(0.5) atol = 1e-3
        @test m.signed_rank.w_plus ≈ 15.0 && m.signed_rank.statistic ≈ 7.5
        @test m.sign_positive == 5 && m.sign_negative == 0
        @test m.sign_p_two ≈ 2 * 0.5^5 && m.sign_p_greater ≈ 0.5^5 && m.sign_p_less ≈ 1.0
        mm = matched_pairs([1.0, 2, missing, 4], [2.0, 4, 6, missing])
        @test mm.n == 2
        @test_throws ArgumentError matched_pairs([1.0, 2], [1.0])
        dt = DataTable("t"; columns = [Column("a", x5), Column("b", y5)])
        @test matched_pairs(dt, :a, :b).mean_difference ≈ 3.0
    end

    @testset "contingency tests" begin
        T = [10 20; 30 40]
        c = contingency_tests(T)
        @test c.n == 100 && c.df == 1
        @test c.expected ≈ [12.0 18.0; 28.0 42.0]
        @test c.pearson_chisq ≈ 4 / 12 + 4 / 18 + 4 / 28 + 4 / 42
        @test c.lr_chisq ≈ 2 * (10 * log(10 / 12) + 20 * log(20 / 18) + 30 * log(30 / 28) + 40 * log(40 / 42))
        ht = HypothesisTests.ChisqTest(T)
        @test c.pearson_chisq ≈ ht.stat && c.p_pearson ≈ HypothesisTests.pvalue(ht)
        ft = HypothesisTests.FisherExactTest(10, 20, 30, 40)
        @test c.fisher_two ≈ HypothesisTests.pvalue(ft)
        @test c.fisher_left ≈ HypothesisTests.pvalue(ft; tail = :left)
        @test c.fisher_right ≈ HypothesisTests.pvalue(ft; tail = :right)
        big = contingency_tests([5 10 15; 10 10 10])
        @test big.df == 2 && isnan(big.fisher_two) && 0 <= big.p_lr <= 1
        @test_throws ArgumentError contingency_tests([1 2])
        @test_throws ArgumentError contingency_tests([0 0; 1 2])
    end
end
