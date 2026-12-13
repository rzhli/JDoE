# Reliability: the Freireich 6-MP leukemia trial (textbook values: log-rank
# 16.79, Gehan-Wilcoxon 13.46, 6-MP median 23 with limits [13, ∞), restricted
# mean 23.29 (2.83); survreg Weibull intercept 2.248 / treatment 1.267 /
# scale 0.732; coxph Efron -1.572 (se 0.412, LR 16.35, Wald 14.5) and Breslow
# -1.509), closed forms (exponential MLE, Clopper-Pearson demonstration bound,
# complete-data Fisher information of the SEV / normal / logistic kernels), the
# reference builtin's lognormal information closed forms, and Survival.jl as an
# independent implementation of the product-limit estimate and the Efron Cox fit.
using Distributions
using Survival

@testset "golden: reliability" begin
    tm = [6, 6, 6, 6, 7, 9, 10, 10, 11, 13, 16, 17, 19, 20, 22, 23, 25, 32, 32, 34, 35]
    cm = [0, 0, 0, 1, 0, 1, 0, 1, 1, 0, 0, 1, 1, 1, 0, 0, 1, 1, 1, 1, 1]
    tc = [1, 1, 2, 2, 3, 4, 4, 5, 5, 8, 8, 8, 8, 11, 11, 12, 12, 15, 17, 22, 23]
    gehan = DataTable("gehan"; columns = [
        Column("time", vcat(tm, tc)), Column("censor", vcat(cm, zeros(Int, 21))),
        Column("group", vcat(fill("6-MP", 21), fill("Control", 21))),
        Column("trt", vcat(ones(21), zeros(21)))])
    mp = DataTable("mp"; columns = [Column("time", tm), Column("censor", cm)])

    @testset "censored data" begin
        cs = reliability_data(mp, :time; censor = :censor)
        @test length(cs.time) == 21
        @test count(==(:right), cs.kind) == 12
        @test all(==(1), cs.freq)
        dti = DataTable("iv"; columns = [Column("lo", [1.0, 2.0, missing, 5.0, 4.0]),
                                         Column("hi", [2.0, 3.0, 1.5, missing, 4.0])])
        ci = reliability_data(dti, (:lo, :hi))
        @test ci.kind == [:interval, :interval, :left, :right, :exact]
        @test ci.lower[3] == -Inf && ci.upper[4] == Inf
        @test_throws ArgumentError reliability_data(mp, :nope)
        @test_throws ArgumentError reliability_data(mp, :time; censor = :nope)
        dtf = DataTable("f"; columns = [Column("t", [1.0, 2.0]), Column("f", [1.5, 1.0])])
        @test_throws ArgumentError reliability_data(dtf, :t; freq = :f)
        dtc = DataTable("c"; columns = [Column("t", [1.0, 2.0, 3.0]),
                                        Column("c", ["Censored", "Failed", "Censored"])])
        @test reliability_data(dtc, :t; censor = :c, censor_code = "Censored").kind == [:right, :exact, :right]
        bad = DataTable("b"; columns = [Column("lo", [3.0]), Column("hi", [2.0])])
        @test_throws ArgumentError reliability_data(bad, (:lo, :hi))
    end

    @testset "product-limit" begin
        pl = product_limit(gehan, :time; censor = :censor, by = :group)
        @test [g.name for g in pl.groups] == ["6-MP", "Control"]
        g1, g2 = pl.groups
        @test g1.n == 21 && g1.n_failed == 9 && g1.n_censored == 12
        @test g2.n_failed == 21 && g2.n_censored == 0
        r6 = g1.rows[1]
        @test r6.time == 6 && r6.at_risk == 21 && r6.nevents == 3 && r6.ncensored == 1
        @test r6.survival ≈ 18 / 21
        @test r6.stderr ≈ (18 / 21) * sqrt(3 / (21 * 18))          # SurvStdErr = S·sqrt(Greenwood sum)
        @test g1.rows[2].survival ≈ (18 / 21) * (16 / 17)
        @test g2.rows[6].time == 8
        @test g2.rows[6].survival ≈ 8 / 21
        @test g2.rows[end].survival == 0 && g2.rows[end].ci_low == 0
        # quantile summary (R: 6-MP median 23, limits 13 / NA; control median 8)
        @test g1.median == 23 && g1.median_lower == 13 && isnan(g1.median_upper)
        @test g2.median == 8 && g1.q25 == 13 && isnan(g1.q75)
        @test g2.q25 == 4 && g2.q75 == 12
        # restricted mean with the Klein-Moeschberger standard error; Biased flag
        @test g1.mean ≈ 23.2874 atol = 1e-3
        @test g1.mean_stderr ≈ 2.8275 atol = 1e-3
        @test g1.mean_biased && !g2.mean_biased
        @test g2.mean ≈ 8.6667 atol = 1e-3
        @test isfinite(g2.mean_stderr)
        @test g1.mean_lower < g1.mean < g1.mean_upper
        # tests between groups (textbook 16.79 and 13.46)
        @test pl.tests[1].test == "Log-Rank" && pl.tests[2].test == "Wilcoxon"
        @test pl.tests[1].chisq ≈ 16.793 atol = 1e-2
        @test pl.tests[2].chisq ≈ 13.458 atol = 1e-2
        @test pl.tests[1].df == 1 && pl.tests[1].p < 1e-4
        # Survival.jl: estimates, Greenwood standard error of log S, log-log limits
        km = fit(KaplanMeier, Float64.(tm), cm .== 0)
        @test [r.survival for r in g1.rows] ≈ km.survival
        @test [r.stderr / r.survival for r in g1.rows] ≈ km.stderr
        cis = confint(km)
        @test [r.ci_low for r in g1.rows] ≈ first.(cis)
        @test [r.ci_high for r in g1.rows] ≈ last.(cis)
        # simultaneous band: Nair's critical value z(1 - α/4) widens every interval
        @test all(r.s_low <= r.ci_low && r.s_high >= r.ci_high for r in g1.rows if 0 < r.survival < 1)
        @test quantile(Normal(), 1 - 0.05 / 4) ≈ 2.2414 atol = 1e-4
        sim = product_limit(gehan, :time; censor = :censor, by = :group, interval_type = :simultaneous)
        @test sim.interval_type === :simultaneous
        @test sim.groups[1].rows[1].s_low ≈ g1.rows[1].s_low
        # frequency counts reproduce replication
        dtw = DataTable("w"; columns = [Column("t", [1.0, 2.0, 3.0]), Column("c", [0, 1, 0]), Column("f", [2, 1, 3])])
        dtr = DataTable("r"; columns = [Column("t", [1.0, 1.0, 2.0, 3.0, 3.0, 3.0]), Column("c", [0, 0, 1, 0, 0, 0])])
        pw = product_limit(dtw, :t; censor = :c, freq = :f).groups[1]
        pr = product_limit(dtr, :t; censor = :c).groups[1]
        @test [r.survival for r in pw.rows] ≈ [r.survival for r in pr.rows]
        @test [r.at_risk for r in pw.rows] == [r.at_risk for r in pr.rows]
        @test pw.n == 6 && pw.mean ≈ pr.mean
        # three groups → 2 degrees of freedom; missing group values are excluded
        dt3 = DataTable("g3"; columns = [Column("t", Float64.(1:12)), Column("g", repeat(["a", "b", "c"], 4))])
        p3 = product_limit(dt3, :t; by = :g)
        @test length(p3.groups) == 3 && p3.tests[1].df == 2
        dtm = DataTable("gm"; columns = [Column("t", [1.0, 2.0, 3.0, 4.0]), Column("g", ["a", missing, "b", "b"])])
        pm = product_limit(dtm, :t; by = :g)
        @test sum(g.n for g in pm.groups) == 3 && length(pm.warnings) == 1
        @test_throws ArgumentError product_limit(gehan, :time; censor = :censor, interval_type = :bands)
        @test_throws ArgumentError product_limit(gehan, :time; censor = :censor, by = :nope)
        dti = DataTable("iv"; columns = [Column("lo", [1.0, 2.0]), Column("hi", [2.0, 3.0])])
        @test_throws ArgumentError product_limit(dti, (:lo, :hi))
    end

    @testset "life distribution" begin
        ex = life_distribution(mp, :time; censor = :censor, distribution = :exponential)
        f = ex.fits[1]
        @test f.family === :exponential && f.n_params == 1
        @test f.parameters[1].parameter == "Scale"
        @test f.parameters[1].estimate ≈ 359 / 9 atol = 1e-6             # Σt / r
        @test f.parameters[1].stderr ≈ (359 / 9) / 3 atol = 1e-5          # θ / sqrt(r)
        @test f.loglik ≈ -9 * log(359 / 9) - 9 atol = 1e-8
        @test f.mttf ≈ 359 / 9 atol = 1e-6
        @test ex.n == 21 && ex.n_failed == 9 && ex.n_censored == 12
        @test length(ex.nonparametric) == 16
        # profile-likelihood limits solve 2(ℓ̂ - ℓ(θ)) = χ²₁(0.95)
        exl = life_distribution(mp, :time; censor = :censor, distribution = :exponential,
                                ci_method = :likelihood).fits[1]
        p = exl.parameters[1]
        @test p.lower < p.estimate < p.upper
        @test p.upper - p.estimate > p.estimate - p.lower
        ℓθ(θ) = -9 * log(θ) - 359 / θ
        @test 2 * (ℓθ(359 / 9) - ℓθ(p.lower)) ≈ quantile(Chisq(1), 0.95) atol = 1e-5
        @test 2 * (ℓθ(359 / 9) - ℓθ(p.upper)) ≈ quantile(Chisq(1), 0.95) atol = 1e-5
        # Weibull: a stationary point of the censored likelihood; derived parameters
        wb = life_distribution(mp, :time; censor = :censor, distribution = :weibull).fits[1]
        nll(mu, sg) = -sum(c == 1 ? -exp((log(t) - mu) / sg) :
                           ((log(t) - mu) / sg - exp((log(t) - mu) / sg) - log(sg) - log(t))
                           for (t, c) in zip(tm, cm))
        @test nll(wb.mu, wb.sigma) ≈ -wb.loglik
        for (dm, ds) in ((1e-3, 0.0), (-1e-3, 0.0), (0.0, 1e-3), (0.0, -1e-3))
            @test nll(wb.mu + dm, wb.sigma + ds) > nll(wb.mu, wb.sigma)
        end
        α, β = wb.parameters
        @test α.parameter == "Weibull α" && β.parameter == "Weibull β"
        @test α.estimate ≈ exp(wb.mu) && β.estimate ≈ 1 / wb.sigma
        @test α.stderr ≈ α.estimate * sqrt(wb.covariance[1, 1])
        @test β.stderr ≈ sqrt(wb.covariance[2, 2]) / wb.sigma^2
        @test α.lower < α.estimate < α.upper
        @test β.lower < β.estimate < β.upper
        @test wb.mttf ≈ mean(Weibull(1 / wb.sigma, exp(wb.mu)))
        @test isfinite(wb.mttf_stderr) && wb.mttf_stderr > 0
        @test wb.aicc ≈ -2wb.loglik + 4 + 12 / (21 - 3)
        @test wb.bic ≈ -2wb.loglik + 2log(21)
        @test wb.covariance_names == ["Location", "Scale"]
        wbl = life_distribution(mp, :time; censor = :censor, distribution = :weibull,
                                ci_method = :likelihood).fits[1]
        @test wbl.parameters[2].lower < β.estimate < wbl.parameters[2].upper
        @test !(wbl.parameters[2].lower ≈ β.lower)
        @test f.loglik <= wb.loglik                      # Exponential is the Weibull with σ = 1
        # Fit All: every family, sorted by the criterion, comparison aligned
        all_ = life_distribution(mp, :time; censor = :censor, distribution = :all)
        @test length(all_.fits) == 9
        @test issorted([c.aicc for c in all_.comparison])
        @test [c.family for c in all_.comparison] == [g.family for g in all_.fits]
        @test best_fit(all_) === all_.fits[1]
        @test isempty(all_.warnings)
        bic_ = life_distribution(mp, :time; censor = :censor, distribution = [:weibull, "lognormal"],
                                 criterion = :bic)
        @test length(bic_.fits) == 2 && issorted([c.bic for c in bic_.comparison])
        # positive-support families refuse non-positive data; Fit All skips them with a note
        neg = DataTable("n"; columns = [Column("t", [-1.0, 0.5, 1.0, 2.0, 3.0])])
        @test_throws ArgumentError life_distribution(neg, :t; distribution = :weibull)
        rn = life_distribution(neg, :t; distribution = :all)
        @test Set(g.family for g in rn.fits) == Set([:normal, :sev, :logistic, :lev])
        @test length(rn.warnings) == 5
        # estimates and profilers
        q10 = life_quantile(wb, 0.1)
        @test life_probability(wb, q10.estimate).estimate ≈ 0.1
        @test q10.lower < q10.estimate < q10.upper
        @test life_survival(wb, 10.0).estimate ≈ 1 - life_probability(wb, 10.0).estimate
        hz = life_hazard(wb, 10.0)
        @test hz.estimate ≈ life_density(wb, 10.0).estimate / life_survival(wb, 10.0).estimate
        @test life_mttf(wb).estimate == wb.mttf
        @test life_mttf(wb).lower < wb.mttf < life_mttf(wb).upper
        prof = life_profiler(wb; kind = :quantile)
        @test length(prof.argument) == 15 && issorted(prof.estimate)
        dp = life_profiler(wb; at = [5.0, 10.0, 20.0])
        @test dp.estimate ≈ [life_probability(wb, t).estimate for t in (5.0, 10.0, 20.0)]
        @test length(life_profiler(wb; kind = :hazard).argument) == 50
        @test_throws ArgumentError life_quantile(wb, 1.5)
        @test_throws ArgumentError life_profiler(wb; kind = :nope)
        # the Frechet mean does not exist for σ ≥ 1
        fr = life_distribution(mp, :time; censor = :censor, distribution = :frechet).fits[1]
        @test fr.sigma < 1 ? isfinite(fr.mttf) : fr.mttf == Inf
        # interval censoring: the likelihood of a known interval sample
        dti = DataTable("iv"; columns = [Column("lo", [1.0, 2.0, missing, 5.0, 4.0]),
                                         Column("hi", [2.0, 3.0, 1.5, missing, 4.0])])
        li = life_distribution(dti, (:lo, :hi); distribution = :lognormal)
        fi = li.fits[1]
        d = LogNormal(fi.mu, fi.sigma)
        ll = log(cdf(d, 2.0) - cdf(d, 1.0)) + log(cdf(d, 3.0) - cdf(d, 2.0)) + log(cdf(d, 1.5)) +
             log(ccdf(d, 5.0)) + logpdf(d, 4.0)
        @test fi.loglik ≈ ll
        @test li.n_interval == 2 && li.n_left == 1 && li.n_censored == 1 && li.n_failed == 4
        @test isempty(li.nonparametric) && isempty(li.warnings) && !isempty(li.turnbull)
        # frequency counts equal replication
        dtw = DataTable("w"; columns = [Column("t", [1.0, 2.0, 5.0]), Column("c", [0, 0, 1]), Column("f", [2, 3, 4])])
        dtr = DataTable("r"; columns = [Column("t", vcat(fill(1.0, 2), fill(2.0, 3), fill(5.0, 4))),
                                        Column("c", vcat(zeros(Int, 5), ones(Int, 4)))])
        fw = life_distribution(dtw, :t; censor = :c, freq = :f, distribution = :weibull).fits[1]
        fr2 = life_distribution(dtr, :t; censor = :c, distribution = :weibull).fits[1]
        @test fw.mu ≈ fr2.mu atol = 1e-6
        @test fw.loglik ≈ fr2.loglik atol = 1e-8
        @test fw.n == 9
        allc = DataTable("ac"; columns = [Column("t", [1.0, 2.0]), Column("c", [1, 1])])
        @test_throws ArgumentError life_distribution(allc, :t; censor = :c)
        @test_throws ArgumentError life_distribution(mp, :time; distribution = :gamma)
        @test_throws ArgumentError life_distribution(mp, :time; ci_method = :bootstrap)
        @test life_families() == [:lognormal, :weibull, :loglogistic, :frechet, :exponential,
                                  :normal, :sev, :logistic, :lev]
    end

    @testset "parametric survival and life by x" begin
        ps = fit_parametric_survival(gehan, :time, ["group"]; censor = :censor, distribution = :weibull)
        @test ps.terms == ["Intercept", "group[6-MP]"]
        @test ps.estimate[1] - ps.estimate[2] ≈ 2.248 atol = 2e-3        # survreg control intercept
        @test 2 * ps.estimate[2] ≈ 1.267 atol = 2e-3                      # survreg treatment effect
        @test ps.sigma ≈ 0.732 atol = 1e-3
        @test ps.n == 42 && ps.n_failed == 30 && ps.n_censored == 12
        @test ps.whole_model.df == 1
        @test ps.whole_model.chisq ≈ ps.lr_tests[1].chisq
        @test ps.lr_tests[1].source == "group" && ps.lr_tests[1].df == 1
        @test ps.wald_tests[1].chisq ≈ ps.chisq[2]
        @test ps.lower[2] < ps.estimate[2] < ps.upper[2]
        @test ps.sigma_lower < ps.sigma < ps.sigma_upper
        @test !any(ps.zeroed) && ps.converged
        q = parametric_survival_quantile(ps, Dict(:group => "6-MP"), 0.5)
        mu6 = ps.estimate[1] + ps.estimate[2]
        @test q.estimate ≈ exp(mu6 + ps.sigma * log(-log(0.5)))
        @test q.lower < q.estimate < q.upper
        pr = parametric_survival_probability(ps, Dict("group" => "Control"), 10.0)
        @test pr.estimate ≈ 1 - exp(-exp((log(10) - (ps.estimate[1] - ps.estimate[2])) / ps.sigma))
        @test_throws ArgumentError parametric_survival_quantile(ps, Dict(:nope => 1), 0.5)
        @test_throws ArgumentError fit_parametric_survival(gehan, :time, ["time"]; censor = :censor)
        @test_throws ArgumentError fit_parametric_survival(gehan, :time, String[]; censor = :censor)
        pe = fit_parametric_survival(gehan, :time, ["group"]; censor = :censor, distribution = :exponential)
        @test pe.sigma == 1 && pe.sigma_stderr == 0
        @test pe.loglik <= ps.loglik
        # a collinear effect is zeroed
        pz = fit_parametric_survival(gehan, :time, ["group", "trt"]; censor = :censor)
        @test pz.zeroed == [false, false, true]
        @test pz.loglik ≈ ps.loglik atol = 1e-6
        @test pz.lr_tests[2].df == 0 && isnan(pz.lr_tests[2].chisq)
        # the same model through Fit Life by X with a numeric 0/1 regressor
        lx = fit_life_by_x(gehan, :time, :trt; censor = :censor, distribution = :weibull)
        @test lx.loglik ≈ ps.loglik atol = 1e-6
        @test lx.estimates[1].estimate ≈ 2.248 atol = 2e-3
        @test lx.estimates[2].estimate ≈ 1.267 atol = 2e-3
        @test lx.estimates[2].parameter == "Linear(trt)"
        @test lx.estimates[3].parameter == "Scale"
        @test lx.sigma ≈ ps.sigma atol = 1e-5
        @test [m.model for m in lx.nested_models] == ["No Effect", "Regression", "Location", "Location and Scale"]
        @test lx.nested_models[2].neg_loglik ≈ lx.nested_models[3].neg_loglik atol = 1e-6   # 2 levels
        @test lx.nested_tests[1].source == "Regression vs No Effect"
        @test lx.nested_tests[1].chisq ≈ ps.whole_model.chisq atol = 1e-6
        @test lx.nested_tests[end].source == "Location and Scale vs Location"
        @test lx.nested_tests[end].df == 1
        af = acceleration_factor(lx, 1.0, 0.0)
        @test af.estimate ≈ exp(lx.estimates[2].estimate)
        @test af.lower < af.estimate < af.upper
        @test life_by_x_quantile(lx, 1.0, 0.5).estimate ≈ q.estimate atol = 1e-4
        @test life_by_x_probability(lx, 0.0, 10.0).estimate ≈ pr.estimate atol = 1e-6
        # relationships
        @test :arrhenius_celsius in relationships() && :custom in relationships()
        la = fit_life_by_x(gehan, :time, :trt; censor = :censor, relationship = :custom, transform = x -> 2x)
        @test la.estimates[2].estimate ≈ lx.estimates[2].estimate / 2 atol = 1e-4
        @test la.loglik ≈ lx.loglik atol = 1e-6
        dtk = DataTable("k"; columns = [Column("t", [10.0, 12.0, 15.0, 30.0, 40.0, 55.0]),
                                        Column("temp", [100.0, 100.0, 100.0, 50.0, 50.0, 50.0])])
        lk = fit_life_by_x(dtk, :t, :temp; distribution = :lognormal, relationship = :arrhenius_celsius)
        lc = fit_life_by_x(dtk, :t, :temp; distribution = :lognormal, relationship = :custom,
                           transform = x -> 11604.5181 / (x + 273.15))
        @test lk.estimates[2].estimate ≈ lc.estimates[2].estimate atol = 1e-6
        @test lk.relationship_label == "Arrhenius Celsius"
        @test acceleration_factor(lk, 50.0, 100.0).estimate > 1
        lb = fit_life_by_x(dtk, :t, :temp; distribution = :lognormal, relationship = :box_cox, lambda = 0.0)
        ll2 = fit_life_by_x(dtk, :t, :temp; distribution = :lognormal, relationship = :log)
        @test lb.estimates[2].estimate ≈ ll2.estimates[2].estimate atol = 1e-6
        @test_throws ArgumentError fit_life_by_x(gehan, :time, :trt; censor = :censor, relationship = :log)   # log 0
        @test_throws ArgumentError fit_life_by_x(gehan, :time, :trt; censor = :censor, relationship = :eyring)
        @test_throws ArgumentError fit_life_by_x(gehan, :time, :trt; censor = :censor, relationship = :custom)
        @test_throws ArgumentError fit_life_by_x(gehan, :time, :trt; censor = :censor, model = :both)
        @test_throws ArgumentError life_by_x_quantile(lx, 1.0, 0.0)
        # a level without failures suppresses the per-level models (reference message)
        dtl = DataTable("lv"; columns = [Column("t", [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]),
                                         Column("c", [0, 0, 0, 1, 1, 1]),
                                         Column("x", [1.0, 1.0, 1.0, 2.0, 2.0, 2.0])])
        lw = fit_life_by_x(dtl, :t, :x; censor = :c)
        @test any(occursin("all right censored", w) for w in lw.warnings)
        @test [m.model for m in lw.nested_models] == ["No Effect", "Regression"]
        @test_throws ArgumentError fit_life_by_x(dtl, :t, :x; censor = :c, model = :location)
    end

    @testset "proportional hazards" begin
        ph = fit_proportional_hazards(gehan, :time, ["group"]; censor = :censor, ties = :efron)
        @test ph.terms == ["group[6-MP]"]
        @test 2 * ph.estimate[1] ≈ -1.5721 atol = 1e-3                  # coxph, Efron
        @test 2 * ph.stderr[1] ≈ 0.4124 atol = 1e-3
        @test ph.whole_model.chisq ≈ 16.35 atol = 1e-2                  # likelihood ratio test
        @test ph.wald_tests[1].chisq ≈ 14.53 atol = 1e-2
        @test ph.lr_tests[1].chisq ≈ ph.whole_model.chisq
        @test ph.whole_model.df == 1 && ph.whole_model.p < 1e-4
        @test ph.n == 42 && ph.n_events == 30 && ph.n_censored == 12
        @test ph.converged && ph.iterations <= 10
        @test ph.lower[1] < ph.estimate[1] < ph.upper[1]
        rr = ph.risk_ratios
        @test length(rr) == 1 && rr[1].kind === :levels && rr[1].label == "group[6-MP/Control]"
        @test rr[1].ratio ≈ exp(-1.5721) atol = 1e-3
        @test rr[1].lower < rr[1].ratio < rr[1].upper
        # Survival.jl (Efron) agrees to optimizer precision
        X = reshape(Float64[g == "6-MP" ? 1.0 : -1.0 for g in gehan["group"]], :, 1)
        ets = [EventTime(Float64(t), c == 0) for (t, c) in zip(gehan["time"], gehan["censor"])]
        sj = coxph(X, ets; tol = 1e-10)
        @test ph.estimate[1] ≈ coef(sj)[1] atol = 1e-6
        @test ph.stderr[1] ≈ stderror(sj)[1] atol = 1e-6
        @test ph.loglik ≈ loglikelihood(sj) atol = 1e-8
        @test ph.null_loglik ≈ nullloglikelihood(sj) atol = 1e-8
        # Breslow ties (default)
        pb = fit_proportional_hazards(gehan, :time, ["group"]; censor = :censor)
        @test pb.ties === :breslow
        @test 2 * pb.estimate[1] ≈ -1.5092 atol = 1e-3
        @test pb.loglik < ph.loglik
        # continuous coding gives the same hazard ratio and the unit / range rows
        pc = fit_proportional_hazards(gehan, :time, ["trt"]; censor = :censor, ties = :efron)
        @test pc.estimate[1] ≈ 2 * ph.estimate[1] atol = 1e-6
        @test pc.risk_ratios[1].kind === :unit && pc.risk_ratios[2].kind === :range
        @test pc.risk_ratios[1].ratio ≈ exp(pc.estimate[1])
        @test pc.risk_ratios[2].ratio ≈ pc.risk_ratios[1].ratio          # range of trt is 1
        # baseline survival at the mean: decreasing over the 17 distinct event times
        @test length(ph.baseline) == 17
        @test issorted([b.time for b in ph.baseline])
        @test issorted([b.survival for b in ph.baseline]; rev = true)
        @test ph.baseline[1].at_risk == 42 && ph.baseline[1].nevents == 2
        @test ph.baseline[1].cum_hazard ≈ -log(ph.baseline[1].survival)
        # frequency counts equal replication for both tie methods
        dtw = DataTable("w"; columns = [Column("t", [1.0, 2.0, 3.0, 4.0]), Column("c", [0, 0, 1, 0]),
                                        Column("x", [0.0, 1.0, 0.0, 1.0]), Column("f", [2, 1, 3, 1])])
        dtr = DataTable("r"; columns = [Column("t", [1.0, 1.0, 2.0, 3.0, 3.0, 3.0, 4.0]),
                                        Column("c", [0, 0, 0, 1, 1, 1, 0]),
                                        Column("x", [0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0])])
        for ties in (:breslow, :efron)
            fw = fit_proportional_hazards(dtw, :t, ["x"]; censor = :c, freq = :f, ties = ties)
            fr = fit_proportional_hazards(dtr, :t, ["x"]; censor = :c, ties = ties)
            @test fw.estimate ≈ fr.estimate atol = 1e-6
            @test fw.loglik ≈ fr.loglik atol = 1e-8
            @test fw.n == 7 && fw.n_events == 4
        end
        # a collinear effect is zeroed; two effects give two tests
        pz = fit_proportional_hazards(gehan, :time, ["group", "trt"]; censor = :censor)
        @test pz.zeroed == [false, true]
        @test length(pz.lr_tests) == 2 && pz.lr_tests[2].df == 0
        @test pz.loglik ≈ pb.loglik atol = 1e-8
        @test_throws ArgumentError fit_proportional_hazards(gehan, :time, ["group"]; censor = :censor, ties = :exact)
        @test_throws ArgumentError fit_proportional_hazards(gehan, :time, ["time"]; censor = :censor)
        dti = DataTable("iv"; columns = [Column("lo", [1.0, 2.0]), Column("hi", [2.0, 3.0]), Column("x", [0.0, 1.0])])
        @test_throws ArgumentError fit_proportional_hazards(dti, (:lo, :hi), ["x"])
        allc = DataTable("ac"; columns = [Column("t", [1.0, 2.0]), Column("c", [1, 1]), Column("x", [0.0, 1.0])])
        @test_throws ArgumentError fit_proportional_hazards(allc, :t, ["x"]; censor = :c)
    end

    @testset "reliability planning" begin
        d = reliability_demonstration(10)
        @test d.method === :nonparametric && d.failures == 0
        @test d.reliability ≈ 0.1^(1 / 10)                              # zero failures: α^(1/n)
        d2 = reliability_demonstration(20; failures = 1, alpha = 0.05)
        @test d2.reliability ≈ quantile(Beta(19, 2), 0.05)               # Clopper-Pearson lower bound
        @test reliability_demonstration_sample_size(reliability = 0.9) == 22
        @test reliability_demonstration(22).reliability >= 0.9 > reliability_demonstration(21).reliability
        pw = reliability_demonstration(10; reliability = 0.9, demo_time = 1000.0, distribution = :weibull, shape = 2.0)
        @test pw.method === :parametric && pw.distribution === :weibull
        @test pw.test_time ≈ 1000 * (log(0.1^0.1) / log(0.9))^(1 / 2)
        pe = reliability_demonstration(10; reliability = 0.9, demo_time = 1000.0, distribution = :weibull, shape = 1.0)
        @test pe.test_time ≈ 1000 * log(0.1^0.1) / log(0.9)
        pl = reliability_demonstration(10; reliability = 0.9, demo_time = 1000.0, distribution = :lognormal, shape = 0.5)
        @test pl.test_time ≈ 1000 * exp((quantile(Normal(), 1 - 0.1^0.1) - quantile(Normal(), 0.1)) / 0.5)
        @test reliability_demonstration(10; reliability = 0.1^0.1, demo_time = 1000.0, distribution = :weibull,
                                        shape = 2.0).test_time ≈ 1000
        @test reliability_demonstration_sample_size(reliability = 0.9, test_time = 1000.0, demo_time = 1000.0,
                                                    distribution = :weibull, shape = 2.0) == 22
        @test_throws ArgumentError reliability_demonstration(1)
        @test_throws ArgumentError reliability_demonstration(10; failures = 10)
        @test_throws ArgumentError reliability_demonstration(10; reliability = 0.9, distribution = :frechet, shape = 1.0)
        @test_throws ArgumentError reliability_demonstration(10; reliability = 0.9)
        @test_throws ArgumentError reliability_demonstration_sample_size(reliability = 0.9999999, max_n = 50)
        # expected information: classical complete-data values of the kernels
        γ = Base.MathConstants.eulergamma
        A = JDoEStats._expected_information(JDoEStats._LIFE_FAMILIES[:weibull], Inf)
        @test A[1, 1] ≈ 1 atol = 1e-6
        @test A[1, 2] ≈ 1 - γ atol = 1e-6
        @test A[2, 2] ≈ π^2 / 6 + (1 - γ)^2 atol = 1e-6
        @test JDoEStats._expected_information(JDoEStats._LIFE_FAMILIES[:lognormal], Inf) ≈ [1 0; 0 2] atol = 1e-6
        @test JDoEStats._expected_information(JDoEStats._LIFE_FAMILIES[:logistic], Inf) ≈ [1 / 3 0; 0 (π^2 + 3) / 9] atol = 1e-6
        # the reference builtin's lognormal closed forms at ρ = 0.5
        ρ = 0.5
        Φ = cdf(Normal(), ρ); φ = pdf(Normal(), ρ); R = 1 - Φ; HF = φ / R
        M0 = HF * (HF - ρ); M1 = ρ * M0 + HF; M2 = ρ^2 * M0 + 2ρ * HF
        Iref = [Φ + R * M0 -2φ + R * M1; -2φ + R * M1 3 * (Φ - ρ * φ) - Φ + R * M2]
        @test JDoEStats._expected_information(JDoEStats._LIFE_FAMILIES[:lognormal], ρ) ≈ Iref atol = 1e-6
        # Weibull: the commented derivation gives I11 = F(ρ)
        Aw = JDoEStats._expected_information(JDoEStats._LIFE_FAMILIES[:weibull], 0.3)
        @test Aw[1, 1] ≈ 1 - exp(-exp(0.3)) atol = 1e-6
        # test plan: the Observed response formulas
        kw = (distribution = :weibull, alpha = 1000.0, beta = 2.0, censor_time = 500.0)
        tp = reliability_test_plan(50; probability = 0.1, kw...)
        @test tp.location ≈ log(1000) && tp.scale ≈ 0.5
        @test tp.expected_fraction_failing ≈ 1 - exp(-(500 / 1000)^2)
        @test tp.estimate ≈ 1000 * (-log(0.9))^(1 / 2)
        Σ = inv(tp.information)
        zq = log(-log(0.9))
        s = sqrt(0.25 * (Σ[1, 1] + 2Σ[1, 2] * zq + Σ[2, 2] * zq^2) / 50)
        @test tp.sigma_approx ≈ s
        @test tp.precision ≈ exp(quantile(Normal(), 0.975) * s)
        @test tp.lower ≈ tp.estimate / tp.precision
        @test tp.upper ≈ tp.estimate * tp.precision
        tl = reliability_test_plan(50; probability = 0.1, direction = :lower, kw...)
        @test tl.precision ≈ 1 - exp(-quantile(Normal(), 0.95) * s)
        tu = reliability_test_plan(50; probability = 0.1, direction = :upper, kw...)
        @test tu.precision ≈ exp(quantile(Normal(), 0.95) * s) - 1
        td = reliability_test_plan(50; probability = 0.1, interval_type = :difference, kw...)
        @test td.precision ≈ tp.precision - 1 / tp.precision
        tpp = reliability_test_plan(50; response = :probability, time = 300.0, kw...)
        zt = (log(300) - log(1000)) / 0.5
        sp = sqrt((Σ[1, 1] + 2Σ[1, 2] * zt + Σ[2, 2] * zt^2) / 50)
        F(z) = 1 - exp(-exp(z))
        @test tpp.sigma_approx ≈ sp
        @test tpp.estimate ≈ F(zt)
        @test tpp.precision ≈ sqrt(F(zt + quantile(Normal(), 0.975) * sp) / F(zt - quantile(Normal(), 0.975) * sp))
        @test tpp.lower ≈ F(zt - quantile(Normal(), 0.975) * sp)
        tpl = reliability_test_plan(50; response = :probability, time = 300.0, direction = :lower, kw...)
        @test tpl.precision ≈ F(zt) - F(zt - quantile(Normal(), 0.95) * sp)
        @test reliability_test_plan(100; probability = 0.1, kw...).precision < tp.precision
        @test reliability_test_plan_sample_size(tp.precision; probability = 0.1, kw...) == 50
        # exponential plan: Var(log θ̂) = 1 / (n F(τ)); a location-scale plan reports absolute widths
        te = reliability_test_plan(30; distribution = :exponential, location = log(100.0), censor_time = 50.0)
        @test te.sigma_approx ≈ sqrt(1 / (30 * (1 - exp(-0.5))))
        tn = reliability_test_plan(30; distribution = :normal, location = 10.0, scale = 2.0, censor_time = 12.0,
                                   direction = :lower, probability = 0.5)
        @test tn.estimate ≈ 10 && tn.precision ≈ quantile(Normal(), 0.95) * tn.sigma_approx
        @test_throws ArgumentError reliability_test_plan(1; probability = 0.1, kw...)
        @test_throws ArgumentError reliability_test_plan(10; distribution = :weibull, alpha = 1.0, censor_time = 1.0)
        @test_throws ArgumentError reliability_test_plan(10; response = :probability, kw...)
        @test_throws ArgumentError reliability_test_plan(10; direction = :sideways, kw...)
    end
end
