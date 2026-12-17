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

    # Unseen nominal neutral prediction & validate_fit
    p_zero, s_zero = predict_at(fit, Dict(:x => 10.0, :g => "zzz"); unseen_nominal = :zero)
    p_a, _ = predict_at(fit, Dict(:x => 10.0, :g => "a"))
    p_b, _ = predict_at(fit, Dict(:x => 10.0, :g => "b"))
    @test isfinite(p_zero) && isfinite(s_zero)
    @test p_zero ≈ 0.5 * (p_a + p_b) atol = 1e-10

    dt_val = deepcopy(dt)
    dt_val.row_states.excluded[19] = true
    dt_val.row_states.excluded[20] = true
    fit_tr = fit_model(dt_val, :y, ["x", "g"])
    vf = validate_fit(fit_tr, dt_val)
    @test vf.rows == [19, 20] && vf.n == 2
    @test all(e -> isfinite(e.predicted) && isfinite(e.residual) && e.pi_low < e.ci_low < e.predicted < e.ci_high < e.pi_high, vf.entries)
    @test isfinite(vf.rmsep) && isfinite(vf.mae) && 0.0 <= vf.pi_coverage <= 1.0

    # Equality groups (phase-lock) & equality_constraints in maximize_desirability
    rng2 = MersenneTwister(92)
    n2 = 30
    t1 = rand(rng2, n2) .* 2 .- 1
    t2 = rand(rng2, n2) .* 2 .- 1
    y2 = 10.0 .+ 3.0 .* t1 .- 2.0 .* t2 .+ 0.05 .* randn(rng2, n2)
    dt2 = DataTable("eq"; columns = [Column("T1", t1), Column("T2", t2), Column("Y", y2)])
    f_eq = fit_model(dt2, :Y, ["T1", "T2"])
    lim2 = [response_limits(:maximize; lower = 5.0, middle = 10.0, upper = 16.0)]
    opt_free = maximize_desirability([f_eq], lim2; trips = 5)
    opt_lock = maximize_desirability([f_eq], lim2; equal_groups = [[:T1, :T2]], trips = 5)
    @test opt_lock.feasible
    @test opt_lock.settings[:T1] ≈ opt_lock.settings[:T2] atol = 1e-12
    @test opt_free.predicted[1] > opt_lock.predicted[1] + 1.0
    opt_ec = maximize_desirability([f_eq], lim2; equality_constraints = [(Dict(:T1 => 1.0, :T2 => -1.0), 0.0)], trips = 5)
    @test opt_ec.feasible
    @test opt_ec.settings[:T1] ≈ opt_ec.settings[:T2] atol = 1e-12

    # Stepwise Pruned Forward + Strong Heredity + AICc
    rng3 = MersenneTwister(123)
    n3 = 60
    a = rand(rng3, n3) .* 2 .- 1
    b = rand(rng3, n3) .* 2 .- 1
    c = rand(rng3, n3) .* 2 .- 1
    d_noise = rand(rng3, n3) .* 2 .- 1
    # Pure interaction + quadratic with small/zero main effect on b to test Strong Heredity parent inclusion
    y3 = 5.0 .+ 4.0 .* a .* b .+ 3.0 .* a .* a .+ 0.2 .* randn(rng3, n3)
    dt3 = DataTable("sw"; columns = [Column("A", a), Column("B", b), Column("C", c), Column("D", d_noise), Column("Y", y3)])
    cands = ["A", "B", "C", "D", "A*A", "B*B", "C*C", "A*B", "A*C", "B*C"]
    sw = stepwise_fit(dt3, :Y, cands; direction = :pruned_forward, criterion = :aicc, heredity = :strong)
    @test sw.direction === :pruned_forward && sw.heredity === :strong
    @test "A*B" in sw.selected && "A*A" in sw.selected
    @test "A" in sw.selected && "B" in sw.selected   # Strong Heredity enforced even though true B main effect = 0!
    @test !("D" in sw.selected)
    @test sw.fit !== nothing && sw.fit.rsquare > 0.95
    # Verify backward with strong heredity cannot remove A or B while A*B is present
    sw_bw = stepwise_fit(dt3, :Y, ["A", "B", "A*B", "D"]; direction = :backward, criterion = :aicc, heredity = :strong)
    @test "A*B" in sw_bw.selected && "A" in sw_bw.selected && "B" in sw_bw.selected && !("D" in sw_bw.selected)
end
