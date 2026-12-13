# Generalized linear model personality: identities with fit_model (Normal /
# identity), fit_logistic (Binomial / logit), direct GLM.jl calls (Poisson
# with offset), hand Pearson χ², overdispersion scaling, Exponential likelihood.
using Distributions
using GLM
using Random

@testset "golden: generalized linear model" begin
    rng = MersenneTwister(51)
    n = 150
    x = randn(rng, n)
    g = rand(rng, ["a", "b"], n)

    @testset "Normal / identity equals least squares" begin
        y = 1 .+ 2 .* x .+ (g .== "a") .* 0.5 .+ randn(rng, n)
        dt = DataTable("t"; columns = [Column("y", y), Column("x", x), Column("g", g)])
        r = fit_glm(dt, :y, ["x", "g"])
        f = fit_model(dt, :y, ["x", "g"])
        @test r.distribution === :normal && r.link === :identity
        @test r.terms == f.terms
        @test r.estimate ≈ f.estimate atol = 1e-8
        @test r.stderr ≈ f.stderr atol = 1e-8
        @test r.deviance ≈ f.ss_error
        @test r.df_gof == f.df_error && r.whole_df == 2
        @test r.whole_chisq > 0 && 0 <= r.whole_p <= 1
        @test [t.source for t in r.effect_tests] == ["x", "g"]
        @test all(t -> t.df == 1 && t.chisq >= 0, r.effect_tests)
        @test isfinite(r.aicc) && isfinite(r.bic) && r.n == n
    end

    @testset "Binomial / logit equals nominal logistic" begin
        η = 0.3 .+ 1.1 .* x .- (g .== "a") .* 0.6
        yb = [rand(rng) < 1 / (1 + exp(-η[i])) ? "yes" : "no" for i in 1:n]
        dt = DataTable("t"; columns = [Column("y", yb), Column("x", x), Column("g", g)])
        r = fit_glm(dt, :y, ["x", "g"]; distribution = :binomial)
        l = fit_logistic(dt, :y, ["x", "g"])
        @test r.link === :logit && r.levels == ["no", "yes"]
        @test r.estimate ≈ l.design.theta atol = 1e-6
        @test r.stderr ≈ [q.stderr for q in l.parameters] atol = 1e-5
        @test r.neg_ll_full ≈ l.neg_ll_full atol = 1e-6
        @test r.neg_ll_reduced ≈ l.neg_ll_reduced atol = 1e-6
        @test [t.chisq for t in r.effect_tests] ≈ [t.chisq for t in l.lr_tests] atol = 1e-5
        num = DataTable("u"; columns = [Column("y", Float64[v == "no" ? 1 : 0 for v in yb]), Column("x", x)])
        @test fit_glm(num, :y, ["x"]; distribution = :binomial).estimate ≈ fit_logistic(dt, :y, ["x"]).design.theta atol = 1e-4   # IRLS vs Newton tolerances
        bad = DataTable("b"; columns = [Column("y", [0.5, 1.0, 0.0, 1.0]), Column("x", [1.0, 2, 3, 4])])
        @test_throws ArgumentError fit_glm(bad, :y, ["x"]; distribution = :binomial)
        @test_throws ArgumentError fit_glm(dt, :y, ["x"]; distribution = :poisson)
    end

    @testset "Poisson / log with offset, Pearson, overdispersion" begin
        t = rand(rng, 1.0:0.5:5.0, n)
        μ = t .* exp.(0.2 .+ 0.5 .* x)
        y = Float64[rand(rng, Distributions.Poisson(m)) for m in μ]
        dt = DataTable("t"; columns = [Column("y", y), Column("x", x), Column("logt", log.(t))])
        r = fit_glm(dt, :y, ["x"]; distribution = :poisson, offset = :logt)
        X = r.design.X
        m = GLM.glm(X, y, GLM.Poisson(), GLM.LogLink(); offset = log.(t))
        @test r.estimate ≈ GLM.coef(m) atol = 1e-8
        @test r.neg_ll_full ≈ -GLM.loglikelihood(m) atol = 1e-8
        @test r.deviance ≈ GLM.deviance(m) atol = 1e-8
        @test r.pearson ≈ sum((y .- r.fitted) .^ 2 ./ r.fitted) atol = 1e-8
        @test r.effect_tests[1].chisq ≈ r.whole_chisq atol = 1e-8           # single effect
        @test isapprox(r.estimate[2], 0.5; atol = 0.2)
        @test r.dispersion == 1.0
        od = fit_glm(dt, :y, ["x"]; distribution = :poisson, offset = :logt, overdispersion = true)
        @test od.dispersion ≈ od.pearson / od.df_gof
        @test od.stderr ≈ r.stderr .* sqrt(od.dispersion) atol = 1e-10
        @test od.estimate ≈ r.estimate
        fr = DataTable("f"; columns = [Column("y", y[1:50]), Column("x", x[1:50]), Column("w", fill(2, 50))])
        dup = DataTable("d"; columns = [Column("y", vcat(y[1:50], y[1:50])), Column("x", vcat(x[1:50], x[1:50]))])
        a = fit_glm(fr, :y, ["x"]; distribution = :poisson, freq = :w)
        b = fit_glm(dup, :y, ["x"]; distribution = :poisson)
        @test a.estimate ≈ b.estimate atol = 1e-8
        @test a.neg_ll_full ≈ b.neg_ll_full atol = 1e-6
        @test_throws ArgumentError fit_glm(dt, :y, ["x"]; distribution = :nope)
        @test_throws ArgumentError fit_glm(dt, :y, ["x"]; distribution = :poisson, link = :nope)
    end

    @testset "Exponential / reciprocal likelihood" begin
        y = Float64[rand(rng, Distributions.Exponential(exp(0.5 + 0.3 * xi))) for xi in x]
        dt = DataTable("t"; columns = [Column("y", y), Column("x", x)])
        r = fit_glm(dt, :y, ["x"]; distribution = :exponential, link = :log)
        @test r.link === :log
        @test r.neg_ll_full ≈ sum(log.(r.fitted) .+ y ./ r.fitted) atol = 1e-8
        μ0 = mean(y)
        @test r.neg_ll_reduced ≈ n * (log(μ0) + 1) atol = 1e-8
        @test r.whole_chisq ≈ 2 * (r.neg_ll_reduced - r.neg_ll_full) atol = 1e-8
        @test isapprox(r.estimate[2], 0.3; atol = 0.25)
        @test fit_glm(dt, :y, ["x"]; distribution = :exponential).link === :reciprocal
        neg = DataTable("n"; columns = [Column("y", [-1.0, 2, 3]), Column("x", [1.0, 2, 3])])
        @test_throws ArgumentError fit_glm(neg, :y, ["x"]; distribution = :exponential)
    end
end
