# Golden values for descriptive statistics, worked by hand from the reference
# definitions (quantile rank (n+1)p, G1/G2 moments, CV in percent, t and
# chi-square intervals). Chi-square/t critical values from standard tables.
@testset "golden: descriptive" begin
    x = [1.0, 2, 3, 4, 5]

    @testset "quantiles, (n+1)p definition" begin
        q = quantiles(x; probs = [0.25, 0.5, 0.75, 0.9, 0.1, 0.0, 1.0])
        @test q.values ≈ [1.5, 3.0, 4.5, 5.0, 1.0, 1.0, 5.0]   # 0.9 and 0.1 clamp
        @test q.n == 5
        @test quantile_ref([3.0, 1.0, 2.0, 4.0], 0.5) == 2.5
        @test quantile_ref([7.0], 0.3) == 7.0
        @test isnan(quantile_ref(Float64[], 0.5))
        @test_throws ArgumentError quantile_ref(x, 1.2)
        @test_throws ArgumentError quantiles(x; probs = [-0.1])

        d = quantiles(x)                       # default report rows
        @test d.probs == DEFAULT_QUANTILE_PROBS
        @test d.labels == ["100.0%", "99.5%", "97.5%", "90.0%", "75.0%", "50.0%",
                           "25.0%", "10.0%", "2.5%", "0.5%", "0.0%"]
        @test d.names == ["maximum", "", "", "", "quartile", "median", "quartile",
                          "", "", "", "minimum"]
        @test d.values[1] == 5.0 && d.values[end] == 1.0
        @test d.values[5] ≈ 4.5 && d.values[7] ≈ 1.5

        e = quantiles([missing, NaN, 2.0, 4.0])
        @test e.n == 2 && e.values[6] ≈ 3.0
        z = quantiles(Float64[])
        @test z.n == 0 && all(isnan, z.values)
    end

    @testset "moments: Summary Statistics set" begin
        m = moments(x)
        @test m.cv ≈ 100 * sqrt(2.5) / 3            # percent
        @test m.median ≈ 3.0
        @test m.mode == 1.0                          # no repeats → smallest value
        @test m.range == 4.0
        @test m.iqr ≈ 3.0                            # 4.5 - 1.5
        @test m.mad ≈ 1.0                            # median(|x - 3|) = median(2,1,0,1,2)
        @test m.geometric_mean ≈ 120^(1 / 5)
        @test m.trimmed_mean ≈ 3.0 && m.trim == 0.25 # floor(5·0.25) = 1 from each tail
        @test m.uncorrected_ss ≈ 55.0
        @test m.corrected_ss ≈ 10.0
        @test m.autocorrelation ≈ 0.4                # (2 + 0 + 0 + 2) / 10
        @test m.n_zero == 0 && m.n_unique == 5 && m.sum_wgt == 5.0
        @test m.level == 0.95
        @test m.ci_low ≈ 3 - 2.7764 * sqrt(2.5) / sqrt(5) atol = 1e-3
        @test m.ci_high ≈ 3 + 2.7764 * sqrt(2.5) / sqrt(5) atol = 1e-3

        @test moments([1.0, 2, 2, 3, 3]).mode == 2.0           # tie → smallest
        @test moments([1.0, 2, 2, 3, 3, 3]).mode == 3.0
        @test moments(collect(1.0:10)).trimmed_mean ≈ 5.5       # drop 2 each tail → mean(3:8)
        @test moments(collect(1.0:10); trim = 0.0).trimmed_mean ≈ 5.5
        @test isnan(moments([1.0, 2]; trim = 0.49).trimmed_mean) == false  # floor(0.98)=0 → mean
        @test moments([1.0, 2, 4]).geometric_mean ≈ 2.0
        @test isnan(moments([-1.0, 2]).geometric_mean)
        @test moments([1.0, 2, 3, 4, 100]).mad ≈ 1.0
        @test moments([1.0, 5, 2, 4, 3]).autocorrelation ≈ -0.7  # (-4 - 2 - 1 + 0) / 10
        @test moments([0.0, 0, 1, 2]).n_zero == 2
        @test moments([2.0, 2, 2]).n_unique == 1
        @test isnan(moments([2.0, 2, 2]).autocorrelation)        # zero variance
        @test isnan(moments([2.0, 2, 2]).cv) == false && moments([2.0, 2, 2]).cv == 0.0

        narrow = moments(x; level = 0.90)
        @test narrow.ci_high - narrow.ci_low < m.ci_high - m.ci_low
        @test narrow.level == 0.9
        @test_throws ArgumentError moments(x; level = 1.0)
        @test_throws ArgumentError moments(x; trim = 0.5)

        mm = moments([1.0, missing, NaN, 3.0])
        @test mm.n == 2 && mm.n_missing == 2 && mm.mean ≈ 2.0
        e = moments(Union{Missing,Float64}[missing])
        @test e.n == 0 && e.n_missing == 1 && isnan(e.mean) && e.n_unique == 0
    end

    @testset "confidence intervals" begin
        ci = confidence_intervals(x)
        @test ci.level == 0.95 && ci.n == 5 && ci.mean ≈ 3.0 && ci.std ≈ sqrt(2.5)
        @test ci.mean_low ≈ 1.0368 atol = 1e-3          # t(0.975, 4) = 2.7764
        @test ci.mean_high ≈ 4.9632 atol = 1e-3
        @test ci.std_low ≈ 0.9473 atol = 2e-3           # s·sqrt(4 / 11.1433)
        @test ci.std_high ≈ 4.5435 atol = 2e-3          # s·sqrt(4 / 0.4844)
        @test ci.known_sigma === nothing

        k = confidence_intervals(x; sigma = 1.0)
        @test k.mean_low ≈ 3 - 1.95996 / sqrt(5) atol = 1e-4
        @test k.mean_high ≈ 3 + 1.95996 / sqrt(5) atol = 1e-4
        @test isnan(k.std_low) && isnan(k.std_high) && k.known_sigma == 1.0
        @test k.std ≈ sqrt(2.5)

        c90 = confidence_intervals(x; level = 0.9)
        @test c90.mean_high - c90.mean_low < ci.mean_high - ci.mean_low
        @test c90.std_high - c90.std_low < ci.std_high - ci.std_low

        one = confidence_intervals([4.0])
        @test one.n == 1 && one.mean == 4.0 && isnan(one.mean_low) && isnan(one.std)
        none = confidence_intervals(Union{Missing,Float64}[missing, missing])
        @test none.n == 0 && isnan(none.mean)
        @test_throws ArgumentError confidence_intervals(x; level = 0)
        @test_throws ArgumentError confidence_intervals(x; sigma = -1)
    end
end
