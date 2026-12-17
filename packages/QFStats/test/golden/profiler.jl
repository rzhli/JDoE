# Profiler support: predictions at settings reproduce the fitted values, the standard error at the
# mean equals RMSE / √n for a simple regression, the desirability functions by their control points,
# the weighted geometric mean, and the desirability maximization on a monotone model.
using Random
using Statistics

@testset "golden: profiler support" begin
    rng = MersenneTwister(81)
    x = collect(1.0:20.0)
    g = repeat(["a", "b"], 10)
    y = 2 .+ 0.5 .* x .+ (g .== "b") .* 1.5 .+ 0.1 .* randn(rng, 20)
    dt = DataTable("pf"; columns = [Column("x", x), Column("g", g), Column("y", y)])
    fit = fit_model(dt, :y, ["x", "g"])
    pf = profile_factors(fit)
    @test [f.name for f in pf] == [:x, :g] && pf[1].continuous && pf[1].low == 1.0 && pf[1].high == 20.0
    @test pf[1].mean ≈ 10.5 && !pf[2].continuous && pf[2].levels == ["a", "b"]
    @test [f.name for f in profile_factors([fit, fit])] == [:x, :g]
    for i in 1:3
        pred, se = predict_at(fit, Dict(:x => x[i], :g => g[i]))
        @test pred ≈ fit.fitted[i] atol = 1e-10
        @test se > 0
    end
    f1 = fit_model(dt, :y, ["x"])
    p1, s1 = predict_at(f1, Dict(:x => mean(x)))
    @test s1 ≈ f1.rmse / sqrt(20) atol = 1e-10
    @test isnan(predict_at(fit, Dict(:x => 3.0, :g => "zzz"))[1])
    @test_throws ArgumentError predict_at(fit, Dict(:x => 3.0))

    @test desirability(10, :maximize; lower = 0, middle = 5, upper = 10) ≈ 0.9819
    @test desirability(0, :maximize; lower = 0, middle = 5, upper = 10) ≈ 0.0183
    @test desirability(5, :maximize; lower = 0, middle = 5, upper = 10) ≈ 0.5
    @test desirability(2.5, :maximize; lower = 0, middle = 5, upper = 10) ≈ (0.0183 + 0.5) / 2
    @test desirability(0, :minimize; lower = 0, middle = 5, upper = 10) ≈ 0.9819
    @test desirability(5, :match_target; lower = 0, middle = 5, upper = 10) ≈ 0.9819
    @test desirability(10, :match_target; lower = 0, middle = 5, upper = 10) ≈ 0.0183
    @test desirability(-3, :maximize; lower = 0, upper = 10) ≈ 0.0183
    @test desirability(99, :none; lower = 0, upper = 1) == 1
    @test isnan(desirability(NaN, :maximize; lower = 0, upper = 1))
    @test overall_desirability([0.25, 1.0]) ≈ 0.5
    @test overall_desirability([0.25, 1.0], [1, 3]) ≈ 0.25^(1 / 4)
    @test_throws ArgumentError desirability(1, :nope; lower = 0, upper = 1)
    @test_throws ArgumentError desirability(1, :maximize; lower = 1, upper = 0)
    lim = response_limits(:maximize; lower = 0, upper = 14)
    @test lim.middle == 7.0 && lim.importance == 1.0

    m = maximize_desirability([fit], [response_limits(:maximize; lower = 0, middle = 6, upper = 14)])
    @test m.settings[:x] == 20.0 && m.settings[:g] == "b" && m.overall ≈ m.desirabilities[1]
    @test m.predicted[1] ≈ predict_at(fit, Dict(:x => 20.0, :g => "b"))[1]
    m2 = maximize_desirability([fit], [response_limits(:minimize; lower = 0, middle = 6, upper = 14)])
    @test m2.settings[:x] == 1.0 && m2.settings[:g] == "a"
    @test_throws ArgumentError maximize_desirability([fit], Any[])
end
