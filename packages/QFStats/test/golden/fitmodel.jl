# Fit Model (Standard Least Squares): grammar, agreement with fit_linear,
# hand-worked sums of squares on a balanced two-way layout, nesting,
# polynomial centering, zeroed terms, prediction and LSMeans.
using Distributions
using LinearAlgebra, Statistics

@testset "golden: fit model" begin
    @testset "effect grammar and macros" begin
        e = parse_effect("a*b")
        @test e.terms == [:a, :b] && isempty(e.nest) && isempty(e.attributes)
        n = parse_effect("b[a]")
        @test n.terms == [:b] && n.nest == [:a]
        s = parse_effect(":Dye pH * :Dye Conc")
        @test s.terms == [Symbol("Dye pH"), Symbol("Dye Conc")]
        q = parse_effect(":\"AM/PM\"n * :Month")
        @test q.terms == [Symbol("AM/PM"), :Month]
        quoted = parse_effect(":\"A*B\"n * :\"盐&[批次]\"n & RS")
        @test quoted.terms == Symbol.(["A*B", "盐&[批次]"]) && quoted.attributes == [:rs]
        nested = parse_effect(":\"b[x]\"n[:\"a,b\"n, :g] & RS")
        @test nested.terms == Symbol.(["b[x]"]) && nested.nest == Symbol.(["a,b", "g"])
        @test nested.attributes == [:rs]
        @test parse_effect(":\"a\\\"*b\\\\c\"n").terms == [Symbol("a\"*b\\c")]
        @test parse_effect(":\"a\\!\"*b\"n").terms == [Symbol("a\"*b")]
        @test_throws ArgumentError parse_effect(":\"unfinished")
        @test_throws ArgumentError parse_effect(":\"A*B\"")
        r = parse_effect("x & RS")
        @test r.terms == [:x] && r.attributes == [:rs]
        @test effect_label(n) == "b[a]" && effect_label(e) == "a*b"
        @test parse_effect(:x).terms == [:x]
        @test_throws ArgumentError parse_effect("b[a")
        @test_throws ArgumentError parse_effect(" * b")
        @test length(effects_full_factorial([:a, :b, :c])) == 7
        @test effects_factorial_to_degree([:a, :b, :c], 2) == ["a", "b", "c", "a*b", "a*c", "b*c"]
        @test effects_polynomial_to_degree([:x], 2) == ["x", "x*x"]
        @test effects_response_surface([:x, :z]) == ["x & RS", "z & RS", "x*x", "x*z", "z*z"]
    end

    @testset "continuous model agrees with fit_linear" begin
        dt = DataTable("t"; columns = [Column("x", collect(1:5)), Column("y", [2.0, 4.0, 5.0, 4.0, 5.0])])
        f = fit_model(dt, :y, [:x])
        l = fit_linear(dt, :y, [:x])
        @test f.terms == ["Intercept", "x"]
        @test f.estimate ≈ l.estimate
        @test f.stderr ≈ l.stderror
        @test f.rsquare ≈ 0.6 && f.adj_rsquare ≈ l.adjr2 && f.rmse ≈ sqrt(0.8)
        @test f.f ≈ 4.5 && f.p ≈ l.f_pvalue
        @test f.df_model == 1 && f.df_error == 3 && f.df_total == 4
        @test f.ss_model ≈ 3.6 && f.ss_error ≈ 2.4 && f.ss_total ≈ 6.0
        @test f.effect_tests[1].ss ≈ 3.6 && f.effect_tests[1].df == 1 && f.effect_tests[1].f ≈ 4.5
        @test f.sequential_tests[1].ss ≈ 3.6
        @test sum(f.leverage) ≈ 2.0
        @test isfinite(f.press) && f.press_rmse ≈ sqrt(f.press / 5)
        @test !any(f.zeroed) && isempty(f.warnings)
        @test predict(f, dt) ≈ f.fitted
        @test f.lack_of_fit === nothing
        @test f.ci_low[2] ≈ l.ci_low[2]
        @test all(isfinite, f.studentized) && all(>=(0), f.cooks_d)
        special = DataTable("special names"; columns = [Column("A*B", dt[:x]), Column("y", dt[:y])])
        replay = fit_model(special, :y, [":\"A*B\"n"])
        @test replay.estimate ≈ f.estimate && replay.fitted ≈ f.fitted
    end

    @testset "one nominal factor" begin
        g1 = [1.0, 2, 3, 4, 5]; g2 = [2.0, 4, 6, 8, 10]; g3 = [1.0, 1, 2, 2, 3]
        dt = DataTable("t"; columns = [Column("y", vcat(g1, g2, g3)),
                                       Column("a", vcat(fill("a", 5), fill("b", 5), fill("c", 5)))])
        f = fit_model(dt, :y, ["a"])
        @test f.terms == ["Intercept", "a[a]", "a[b]"]
        @test f.estimate ≈ [3.6, -0.6, 2.4]
        @test f.stderr[2] ≈ sqrt(10 / 75 * 4.4)
        et = f.effect_tests[1]
        @test et.source == "a" && et.nparm == 2 && et.df == 2
        @test et.ss ≈ 46.8 && et.f ≈ 23.4 / 4.4
        @test et.p ≈ oneway_anova([g1, g2, g3]).p
        @test f.ms_error ≈ 4.4 && f.rsquare ≈ 46.8 / 99.6
        @test [x.term for x in f.expanded] == ["a[a]", "a[b]", "a[c]"]
        @test f.expanded[3].estimate ≈ -1.8 && f.expanded[3].stderr ≈ sqrt(10 / 75 * 4.4)
        @test f.lack_of_fit === nothing                      # pure-error df equals error df
        lm = lsmeans(f, "a")
        @test lm.levels == ["a", "b", "c"]
        @test lm.lsmean ≈ [3.0, 6.0, 1.8] && lm.mean ≈ [3.0, 6.0, 1.8]
        @test lm.stderr ≈ fill(sqrt(4.4 / 5), 3) && lm.n == [5, 5, 5]
        d = lsmeans_differences(f, "a"; method = :tukey)
        c = compare_means([g1, g2, g3]; method = :tukey, levels = ["a", "b", "c"])
        @test d.letters == c.letters
        @test [x.pvalue for x in d.comparisons] ≈ [x.pvalue for x in c.comparisons]
        @test [x.se for x in d.comparisons] ≈ [x.se for x in c.comparisons]
        ds = lsmeans_differences(f, "a"; method = :student)
        @test ds.letters == ["B", "A", "B"] && ds.label == "LSMeans Differences Student's t"
        @test f.effect_summary[1].source == "a" && f.effect_summary[1].logworth ≈ -log10(et.p)
        @test f.effect_summary[1].fdr_pvalue ≈ et.p
        @test_throws ArgumentError lsmeans(f, "zz")
        @test_throws ArgumentError lsmeans_differences(f, "a"; method = :dunnett)
        unknown = DataTable("u"; columns = [Column("a", ["a", "zz"])])
        pr = predict(f, unknown)
        @test pr[1] ≈ 3.0 && isnan(pr[2])
    end

    @testset "balanced two-way layout, nesting, lack of fit" begin
        A = vcat(fill("A1", 4), fill("A2", 4))
        B = repeat(vcat(fill("B1", 2), fill("B2", 2)), 2)
        y = [10.0, 12, 20, 22, 15, 17, 35, 37]
        dt = DataTable("t"; columns = [Column("y", y), Column("A", A), Column("B", B)])
        f = fit_model(dt, :y, ["A", "B", "A*B"])
        @test f.terms == ["Intercept", "A[A1]", "B[B1]", "A[A1]*B[B1]"]
        ss = Dict(t.source => t.ss for t in f.effect_tests)
        @test ss["A"] ≈ 200 && ss["B"] ≈ 450 && ss["A*B"] ≈ 50
        @test all(t -> t.df == 1 && t.nparm == 1, f.effect_tests)
        @test f.ss_error ≈ 8 && f.ms_error ≈ 2 && f.df_error == 4
        fs = Dict(t.source => t.f for t in f.effect_tests)
        @test fs["A"] ≈ 100 && fs["B"] ≈ 225 && fs["A*B"] ≈ 25
        @test [t.ss for t in f.sequential_tests] ≈ [200, 450, 50]
        @test f.rsquare ≈ 700 / 708
        @test f.lack_of_fit === nothing                      # saturated
        lmAB = lsmeans(f, "A*B")
        @test lmAB.levels == ["A1,B1", "A2,B1", "A1,B2", "A2,B2"]
        @test lmAB.lsmean ≈ [11, 16, 21, 36] && lmAB.n == [2, 2, 2, 2]
        @test lmAB.stderr ≈ fill(sqrt(2 / 2), 4)
        lmA = lsmeans(f, "A")
        @test lmA.lsmean ≈ [16, 26]

        g = fit_model(dt, :y, ["A", "B"])
        lof = g.lack_of_fit
        @test lof !== nothing
        @test lof.df_lof == 1 && lof.ss_lof ≈ 50 && lof.df_pure == 4 && lof.ss_pure ≈ 8
        @test lof.f ≈ 25 && lof.max_rsq ≈ 1 - 8 / 708 && lof.df_total == 5

        nest = fit_model(dt, :y, ["A", "B[A]"])
        bt = nest.effect_tests[2]
        @test bt.source == "B[A]" && bt.nparm == 2 && bt.df == 2 && bt.ss ≈ 500
        @test nest.terms[3:4] == ["B[B1](A=A1)", "B[B1](A=A2)"]
        @test nest.ss_error ≈ 8
        @test_throws ArgumentError lsmeans(nest, "B[A]")
    end

    @testset "polynomial centering and zeroed terms" begin
        x = collect(1.0:6)
        y = 1 .+ 2 .* x .+ 3 .* x .^ 2
        dt = DataTable("t"; columns = [Column("x", x), Column("y", y)])
        f = fit_model(dt, :y, ["x", "x*x"])
        @test f.terms == ["Intercept", "x", "(x-3.5)*(x-3.5)"]
        @test f.estimate ≈ [1 - 3 * 3.5^2, 2 + 6 * 3.5, 3.0] atol = 1e-8
        @test f.rsquare ≈ 1.0
        u = fit_model(dt, :y, ["x", "x*x"]; center_polynomials = false)
        @test u.terms == ["Intercept", "x", "x*x"]
        @test u.estimate ≈ [1.0, 2.0, 3.0] atol = 1e-8
        dt2 = DataTable("t"; columns = [Column("x", x), Column("x2", 2 .* x), Column("y", y)])
        z = fit_model(dt2, :y, ["x", "x2"])
        @test z.rank == 2 && z.zeroed == [false, false, true]
        @test isnan(z.stderr[3]) && !isempty(z.warnings)
        @test z.effect_tests[2].df == 0 && isnan(z.effect_tests[2].f)
        @test_throws ArgumentError fit_model(dt, :y, ["x & Random"])
        @test_throws ArgumentError fit_model(dt, :y, String[])
        @test_throws ArgumentError fit_model(dt, :y, ["nope"])
        @test_throws ArgumentError fit_model(dt, :y, ["y"])
    end

    @testset "leverage coordinates preserve partial effect tests" begin
        # Deliberately correlated predictors: a raw X-Y plot would give the
        # wrong slope and fail the residual and F-statistic identities below.
        x = collect(1.0:12)
        z = .4 .* x .+ repeat([-1., .5, 1.], 4)
        y = 3 .+ 1.7 .* x .- 2.3 .* z .+ repeat([.4, -.3, .7, -.8], 3)
        dt = DataTable("leverage"; columns = [Column("x", x), Column("z", z), Column("y", y)])
        fit = fit_model(dt, :y, ["x", "z"])
        @test length(fit.effect_leverage) == 2
        for (j, lev) in enumerate(fit.effect_leverage)
            other = hcat(ones(12), j == 1 ? z : x)
            rawx = j == 1 ? x : z
            expected_x = rawx - other * (other \ rawx)
            expected_y = y - other * (other \ y)
            @test lev.x .- lev.center_x ≈ expected_x
            @test lev.y .- fit.mean_response ≈ expected_y
            @test lev.center_x ≈ mean(rawx)
            @test lev.slope ≈ fit.estimate[j+1]
            @test lev.y .- fit.mean_response .- lev.slope .* (lev.x .- lev.center_x) ≈ fit.residuals
            @test lev.slope^2 * lev.ss_x / (lev.df * fit.ms_error) ≈ fit.effect_tests[j].f
        end
        k = fit.rank + 1
        nll = -sum(logpdf.(Normal(0, sqrt(fit.ss_error / fit.n)), fit.residuals))
        @test fit.aicc ≈ 2nll + 2k + 2k*(k+1)/(fit.n-k-1)
        @test fit.bic ≈ 2nll + k*log(fit.n)
        dt.row_states.excluded[[2, 5]] .= true
        omitted = fit_model(dt, :y, ["x", "z"])
        @test omitted.rows == setdiff(1:12, [2, 5])
        @test all(l -> length(l.x) == omitted.n == 10, omitted.effect_leverage)

        add_column!(dt, Column("g", repeat(["a", "b", "c"], 4)))
        grouped = fit_model(dt, :y, ["x", "g"])
        lev = only(filter(l -> l.source == "g", grouped.effect_leverage))
        @test lev.df == 2
        @test lev.y .- lev.center_y .- lev.slope .* (lev.x .- lev.center_x) ≈ grouped.residuals
        @test lev.slope^2 * lev.ss_x / (lev.df * grouped.ms_error) ≈ grouped.effect_tests[2].f
    end
end
