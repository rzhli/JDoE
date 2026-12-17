# Nominal and ordinal logistic: cross-checks with GLM.jl for the two-level
# case, identities (ordinal with two levels = binary logistic, frequency 2 =
# duplicated rows, single-effect LR test = whole model test), a three-level
# multinomial fit, and grouped-data lack of fit.
using Distributions
using GLM
using Random

@testset "golden: logistic" begin
    rng = MersenneTwister(41)
    n = 200
    x = randn(rng, n)
    g = rand(rng, ["a", "b", "c"], n)
    η = 0.5 .+ 1.2 .* x .+ (g .== "a") .* 0.8 .- (g .== "c") .* 0.5
    y = [rand(rng) < 1 / (1 + exp(-η[i])) ? "yes" : "no" for i in 1:n]
    dt = DataTable("t"; columns = [Column("y", y), Column("x", x), Column("g", g)])

    @testset "binary nominal logistic vs GLM.jl" begin
        f = fit_logistic(dt, :y, ["x", "g"])
        @test f.personality === :nominal && f.levels == ["no", "yes"] && f.converged
        @test f.terms == ["Intercept", "x", "g[a]", "g[b]"]
        X = f.design.frame.X
        yb = Float64[v == "no" ? 1.0 : 0.0 for v in y[f.rows]]        # log odds of no/yes
        m = GLM.glm(X, yb, GLM.Bernoulli(), GLM.LogitLink())
        @test f.design.theta ≈ GLM.coef(m) atol = 1e-6
        @test [q.stderr for q in f.parameters] ≈ GLM.stderror(m) atol = 1e-5
        @test f.neg_ll_full ≈ -GLM.loglikelihood(m) atol = 1e-6
        @test f.neg_ll_reduced ≈ -GLM.nullloglikelihood(m) atol = 1e-6
        @test f.chisq ≈ 2 * (GLM.loglikelihood(m) - GLM.nullloglikelihood(m)) atol = 1e-5
        @test f.df == 3 && 0 < f.p < 1
        @test 0 < f.rsquare_u < 1
        @test f.parameters[1].block == "For log odds of no/yes"
        @test size(f.confusion) == (2, 2) && sum(f.confusion) == n
        @test length(f.odds_ratios) == 1 && f.odds_ratios[1].term == "x"
        @test f.odds_ratios[1].unit ≈ exp(f.design.theta[2])
        @test f.odds_ratios[1].range ≈ exp(f.design.theta[2] * (maximum(x) - minimum(x)))
        @test [t.source for t in f.lr_tests] == ["x", "g"]
        @test f.lr_tests[1].df == 1 && f.lr_tests[2].df == 2 && f.lr_tests[1].p < 0.01
        @test all(t -> 0 <= t.p <= 1, f.wald_tests) && f.wald_tests[2].nparm == 2
        @test f.lack_of_fit === nothing                              # unique continuous profiles
        P = predict_probabilities(f, dt)
        @test P[f.rows, :] ≈ f.probabilities atol = 1e-10
        @test all(abs.(sum(P; dims = 2) .- 1) .< 1e-10)
        @test isfinite(f.aicc) && isfinite(f.bic) && f.n == n
    end

    @testset "ordinal with two levels equals the binary fit" begin
        o = fit_logistic(dt, :y, ["x", "g"]; personality = :ordinal)
        b = fit_logistic(dt, :y, ["x", "g"])
        @test o.personality === :ordinal && o.terms == ["Intercept[1]", "x", "g[a]", "g[b]"]
        @test o.design.theta ≈ b.design.theta atol = 1e-5
        @test o.neg_ll_full ≈ b.neg_ll_full atol = 1e-6
        @test o.rsquare_u ≈ b.rsquare_u atol = 1e-6
        @test [t.chisq for t in o.lr_tests] ≈ [t.chisq for t in b.lr_tests] atol = 1e-4
    end

    @testset "frequency column equals duplicated rows" begin
        m = 40
        xs = x[1:m]; ys = y[1:m]
        small = DataTable("s"; columns = [Column("y", ys), Column("x", xs), Column("f", fill(2, m))])
        dup = DataTable("d"; columns = [Column("y", vcat(ys, ys)), Column("x", vcat(xs, xs))])
        a = fit_logistic(small, :y, ["x"]; freq = :f)
        b = fit_logistic(dup, :y, ["x"])
        @test a.design.theta ≈ b.design.theta atol = 1e-6
        @test a.neg_ll_full ≈ b.neg_ll_full atol = 1e-6
        @test a.n == 2m && a.n_rows == m
        @test a.lr_tests[1].chisq ≈ a.chisq atol = 1e-8          # single effect: LR test = whole model test
        @test_throws ArgumentError fit_logistic(small, :y, ["x"]; freq = :nope)
    end

    @testset "three-level nominal" begin
        rng3 = MersenneTwister(42)
        x3 = randn(rng3, 300)
        lev = ["low", "mid", "high"]
        y3 = [begin
                  p1 = exp(0.8 * x3[i]); p2 = exp(-0.5 * x3[i]); s = 1 + p1 + p2
                  u = rand(rng3)
                  u < p1 / s ? "high" : u < (p1 + p2) / s ? "low" : "mid"
              end for i in 1:300]
        d3 = DataTable("t3"; columns = [Column("y", y3), Column("x", x3)])
        f = fit_logistic(d3, :y, ["x"])
        @test f.levels == ["high", "low", "mid"] && f.converged
        @test length(f.parameters) == 4 && f.df == 2
        @test [q.block for q in f.parameters[[1, 3]]] == ["For log odds of high/mid", "For log odds of low/mid"]
        @test f.lr_tests[1].chisq ≈ f.chisq atol = 1e-8
        @test f.lr_tests[1].df == 2
        @test all(abs.(sum(f.probabilities; dims = 2) .- 1) .< 1e-10)
        @test size(f.confusion) == (3, 3) && sum(f.confusion) == 300
        @test isapprox(f.parameters[2].estimate, 0.8; atol = 0.5)          # slope of high vs mid ≈ 0.8
        @test_throws ArgumentError fit_logistic(d3, :y, ["y"])
        @test_throws ArgumentError fit_logistic(d3, :y, ["x"]; personality = :nope)
    end

    @testset "ordinal three levels, auto personality, lack of fit on grouped data" begin
        rng4 = MersenneTwister(43)
        x4 = randn(rng4, 300)
        y4 = [begin
                  z = -1.0 * x4[i] + 0.3 * randn(rng4) * 3
                  z < -0.8 ? "A" : z < 0.8 ? "B" : "C"
              end for i in 1:300]
        d4 = DataTable("t4"; columns = [Column("y", y4), Column("x", x4)])
        set_modeling_type!(d4, "y", :Ordinal)
        f = fit_logistic(d4, :y, ["x"])
        @test f.personality === :ordinal && f.terms == ["Intercept[1]", "Intercept[2]", "x"]
        @test f.design.theta[1] < f.design.theta[2]                          # increasing intercepts
        @test f.design.theta[3] > 0                                          # P(Y ≤ A) rises with x? (x ↓ → z ↑) — sign check below
        @test f.converged && f.df == 1
        @test f.lr_tests[1].chisq ≈ f.chisq atol = 1e-8
        @test all(abs.(sum(f.probabilities; dims = 2) .- 1) .< 1e-10)
        @test f.lack_of_fit === nothing

        xs = repeat([1.0, 2.0, 3.0], inner = 20)
        ys = vcat(fill("no", 15), fill("yes", 5), fill("no", 10), fill("yes", 10), fill("no", 4), fill("yes", 16))
        gd = DataTable("g"; columns = [Column("y", ys), Column("x", xs)])
        h = fit_logistic(gd, :y, ["x"])
        lof = h.lack_of_fit
        @test lof !== nothing && lof.df == 1 && lof.chisq >= 0 && 0 <= lof.p <= 1
        @test lof.neg_ll_saturated <= lof.neg_ll_fitted + 1e-9
    end
end
