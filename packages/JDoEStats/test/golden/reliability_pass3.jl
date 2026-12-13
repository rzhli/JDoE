# Reliability pass 3: fixed parameters and Weibayes (closed forms), zero-inflated
# and defective-subpopulation mixtures, Turnbull = Kaplan-Meier on right-censored
# data, mean remaining life identities, competing causes (cause fit = censored
# fit, aggregate = product), recurrence models with system effects, loglinear
# sigma, and the Nevada / Time to Event forecasts checked by hand.
using Distributions
using Dates

@testset "golden: reliability pass 3" begin
    tm = [6, 6, 6, 6, 7, 9, 10, 10, 11, 13, 16, 17, 19, 20, 22, 23, 25, 32, 32, 34, 35]
    cm = [0, 0, 0, 1, 0, 1, 0, 1, 1, 0, 0, 1, 1, 1, 0, 0, 1, 1, 1, 1, 1]
    mp = DataTable("mp"; columns = [Column("time", tm), Column("censor", cm)])

    @testset "fixed parameters and Weibayes" begin
        fx = life_distribution(mp, :time; censor = :censor, distribution = :weibull, fixed = Dict(:scale => 1.5)).fits[1]
        @test fx.free == [:location] && fx.n_params == 1
        @test fx.sigma == 1.5 && fx.fixed == Dict(:scale => 1.5)
        β = 1 / 1.5
        @test fx.parameters[1].estimate ≈ (sum(Float64.(tm) .^ β) / 9)^(1 / β) atol = 1e-6   # α̂ = (Σ tᵢ^β / r)^(1/β)
        @test fx.parameters[2].parameter == "Weibull β" && fx.parameters[2].stderr == 0
        @test fx.parameters[2].lower == fx.parameters[2].upper == β
        @test size(fx.covariance) == (1, 1)
        fl = life_distribution(mp, :time; censor = :censor, distribution = :lognormal, fixed = Dict(:mu => 3.0)).fits[1]
        @test fl.mu == 3.0 && fl.free == [:scale]
        @test fl.parameters[1].stderr == 0 && fl.parameters[2].stderr > 0
        z = DataTable("z"; columns = [Column("t", fill(1000.0, 30)), Column("c", fill(1, 30))])
        wz = life_distribution(z, :t; censor = :c, distribution = :weibull, fixed = Dict(:scale => 1.5)).fits[1]
        Ssum = 30 * 1000^β
        @test wz.label == "Weibayes"
        @test wz.parameters[1].estimate ≈ Ssum^(1 / β)
        @test wz.parameters[1].lower ≈ (Ssum / (-log(0.05)))^(1 / β)
        @test wz.parameters[1].upper == Inf && isnan(wz.parameters[1].stderr)
        @test any(occursin("Zero-Failure", w) for w in wz.warnings)
        @test_throws ArgumentError life_distribution(z, :t; censor = :c, distribution = :weibull)
        @test_throws ArgumentError life_distribution(z, :t; censor = :c, distribution = :lognormal, fixed = Dict(:scale => 1.5))
        @test_throws ArgumentError life_distribution(mp, :time; censor = :censor, fixed = Dict(:scale => -1.0))
        @test_throws ArgumentError life_distribution(mp, :time; censor = :censor, fixed = Dict(:shape => 2.0))
        fxl = life_distribution(mp, :time; censor = :censor, distribution = :weibull, fixed = Dict(:scale => 1.5),
                                ci_method = :likelihood).fits[1]
        @test fxl.parameters[1].lower < fxl.parameters[1].estimate < fxl.parameters[1].upper
        @test fxl.parameters[2].lower == β
    end

    @testset "zero inflated and defective subpopulation" begin
        tz = vcat(zeros(5), [3.0, 5.0, 8.0, 12.0, 20.0, 30.0, 45.0, 60.0])
        dz = DataTable("zi"; columns = [Column("t", tz)])
        zi = life_distribution(dz, :t; distribution = :zi_weibull).fits[1]
        @test zi.mixture === :zi && zi.label == "Zero Inflated Weibull"
        @test zi.parameters[3].parameter == "Zero Inflation"
        @test zi.p ≈ 5 / 13 atol = 1e-6                               # the atom's MLE is the zero fraction
        @test zi.free == [:location, :scale, :p] && size(zi.covariance) == (3, 3)
        @test life_probability(zi, 0.0).estimate ≈ zi.p atol = 1e-6
        @test life_quantile(zi, 0.3).estimate == 0.0
        @test life_quantile(zi, 0.6).estimate > 0
        pos = life_distribution(DataTable("p"; columns = [Column("t", tz[6:end])]), :t; distribution = :weibull).fits[1]
        @test zi.mu ≈ pos.mu atol = 1e-4                               # the positive part is the plain fit
        @test zi.mttf ≈ (1 - zi.p) * pos.mttf atol = 1e-3
        @test_throws ArgumentError life_distribution(dz, :t; distribution = :weibull)
        @test_throws ArgumentError life_distribution(dz, :t; distribution = :zi_normal)
        allzi = life_distribution(dz, :t; distribution = :all_zi)
        @test length(allzi.fits) == 4 && all(f.mixture === :zi for f in allzi.fits)
        @test life_families(:zi) == [:zi_weibull, :zi_lognormal, :zi_loglogistic, :zi_frechet]
        @test life_families(:ds) == [:ds_weibull, :ds_lognormal, :ds_loglogistic, :ds_frechet]
        @test_throws ArgumentError life_families(:th)
        td = vcat([2.0, 3.0, 4.0, 5.0, 6.0, 8.0], fill(100.0, 14))
        dd = DataTable("ds"; columns = [Column("t", td), Column("c", vcat(zeros(Int, 6), ones(Int, 14)))])
        ds = life_distribution(dd, :t; censor = :c, distribution = :ds_weibull).fits[1]
        @test ds.mixture === :ds && ds.parameters[3].parameter == "Defective Proportion"
        @test 0 < ds.p < 1 && ds.mttf == Inf
        @test life_quantile(ds, 0.9).estimate == Inf
        @test life_probability(ds, 1e6).estimate ≈ ds.p atol = 1e-6
        @test ds.loglik > life_distribution(dd, :t; censor = :c, distribution = :weibull).fits[1].loglik
        fp = life_distribution(dd, :t; censor = :c, distribution = :ds_weibull, fixed = Dict(:p => 0.3)).fits[1]
        @test fp.p == 0.3 && fp.free == [:location, :scale]
    end

    @testset "Turnbull estimate" begin
        cs = reliability_data(mp, :time; censor = :censor)
        tb = turnbull_estimate(cs)
        km = JDoEStats._km_rows(cs.time, Bool[k === :right for k in cs.kind], cs.freq, 0.95, :pointwise)
        ev = filter(r -> r.nevents > 0, km)
        @test length(tb) == length(ev) + 1                            # plus the mass beyond the last censoring
        @test [r.failure for r in tb[1:(end - 1)]] ≈ [r.failure for r in ev]
        @test [r.stderr for r in tb[1:(end - 1)]] ≈ [r.stderr for r in ev] atol = 1e-5
        @test [r.start for r in tb[1:(end - 1)]] == [r.time for r in ev]
        @test sum(r.probability for r in tb) ≈ 1
        @test tb[end].failure ≈ 1 && tb[end].stop == Inf
        dti = DataTable("iv"; columns = [Column("lo", [1.0, 2.0, missing, 5.0, 4.0, 1.5]),
                                         Column("hi", [2.0, 3.0, 1.5, missing, 4.0, 6.0])])
        li = life_distribution(dti, (:lo, :hi); distribution = :lognormal)
        @test isempty(li.nonparametric) && !isempty(li.turnbull)
        @test sum(r.probability for r in li.turnbull) ≈ 1
        @test all(r.probability >= -1e-12 for r in li.turnbull)
        @test issorted([r.failure for r in li.turnbull])
        @test li.turnbull[end].stop == 6.0
        @test isempty(li.warnings)
    end

    @testset "mean remaining life" begin
        ex = life_distribution(mp, :time; censor = :censor, distribution = :exponential).fits[1]
        @test life_mrlf(ex, 0.0).estimate ≈ ex.mttf rtol = 1e-6
        @test life_mrlf(ex, 50.0).estimate ≈ ex.mttf rtol = 1e-6             # memoryless
        wb = life_distribution(mp, :time; censor = :censor, distribution = :weibull).fits[1]
        m0 = life_mrlf(wb, 0.0)
        @test m0.estimate ≈ wb.mttf rtol = 1e-6
        @test m0.lower < m0.estimate < m0.upper
        @test life_mrlf(wb, 20.0).kind === :mrlf
        @test isfinite(life_mrlf(wb, 20.0).estimate)
        dsd = DataTable("d"; columns = [Column("t", vcat([2.0, 3.0, 4.0], fill(50.0, 7))),
                                        Column("c", vcat(zeros(Int, 3), ones(Int, 7)))])
        ds = life_distribution(dsd, :t; censor = :c, distribution = :ds_weibull).fits[1]
        @test life_mrlf(ds, 1.0).estimate == Inf
    end

    @testset "competing cause" begin
        tA = [5.0, 8.0, 12.0, 15.0, 20.0, 22.0, 30.0]
        tB = [3.0, 9.0, 14.0, 25.0, 33.0]
        tc = fill(35.0, 4)
        dcc = DataTable("cc"; columns = [Column("t", vcat(tA, tB, tc)),
                                         Column("cause", vcat(fill("A", 7), fill("B", 5), fill("none", 4))),
                                         Column("c", vcat(zeros(Int, 12), ones(Int, 4)))])
        cc = competing_cause(dcc, :t; cause = :cause, censor = :c)
        @test [cf.cause for cf in cc.causes] == ["A", "B"]
        @test [cf.n_failed for cf in cc.causes] == [7, 5]
        @test cc.n == 16 && cc.n_failed == 12 && cc.n_censored == 4
        dA = DataTable("a"; columns = [Column("t", vcat(tA, tB, tc)), Column("c", vcat(zeros(Int, 7), ones(Int, 9)))])
        fA = life_distribution(dA, :t; censor = :c).fits[1]
        @test cc.causes[1].fit.mu ≈ fA.mu atol = 1e-8
        @test cc.causes[1].fit.sigma ≈ fA.sigma atol = 1e-8
        sA = life_survival(cc.causes[1].fit, 10.0).estimate
        sB = life_survival(cc.causes[2].fit, 10.0).estimate
        agg = competing_survival(cc, 10.0)
        @test agg.estimate ≈ sA * sB
        @test agg.lower < agg.estimate < agg.upper
        @test competing_survival(cc, 10.0; omit = ["B"]).estimate ≈ sA
        @test competing_probability(cc, 10.0).estimate ≈ 1 - sA * sB
        q = competing_quantile(cc, 0.5)
        @test competing_probability(cc, q.estimate).estimate ≈ 0.5 atol = 1e-8
        @test competing_hazard(cc, 10.0).estimate ≈
              life_hazard(cc.causes[1].fit, 10.0).estimate + life_hazard(cc.causes[2].fit, 10.0).estimate
        ccb = competing_cause(dcc, :t; cause = :cause, censor = :c, distribution = :best, omit = ["B"])
        @test ccb.omitted == ["B"] && ccb.causes[2].omitted
        @test competing_survival(ccb, 10.0).estimate ≈ life_survival(ccb.causes[1].fit, 10.0).estimate
        @test ccb.causes[1].fit.aicc <= fA.aicc + 1e-9
        ccd = competing_cause(dcc, :t; cause = :cause, censor = :c, distribution = Dict("A" => :lognormal, "B" => :weibull))
        @test [cf.fit.label for cf in ccd.causes] == ["Lognormal", "Weibull"]
        @test_throws ArgumentError competing_cause(dcc, :t; cause = :cause, censor = :c, omit = ["Z"])
        @test_throws ArgumentError competing_cause(dcc, :t; cause = :nope, censor = :c)
        @test_throws ArgumentError competing_quantile(cc, 0.5; omit = ["A", "B"])
    end

    @testset "recurrence effects and loglinear sigma" begin
        dtg = DataTable("rg"; columns = [Column("sys", ["A", "A", "A", "B", "B", "C", "C", "D", "D", "D"]),
                                         Column("age", [1.0, 3.0, 5.0, 2.0, 4.0, 1.5, 6.0, 1.0, 2.0, 6.0]),
                                         Column("cost", [1.0, 1.0, 0.0, 1.0, 0.0, 2.0, 0.0, 1.0, 1.0, 0.0]),
                                         Column("type", ["x", "x", "x", "x", "x", "y", "y", "y", "y", "y"])])
        r0 = recurrence_analysis(dtg, :age; label = :sys, cost = :cost, model = :power).model
        r1 = recurrence_analysis(dtg, :age; label = :sys, cost = :cost, model = :power, scale_effects = ["type"]).model
        @test r1.label == "Proportional Intensity Poisson Process"
        @test r1.parameters == ["λ", "β", "Scale: type[x]"] && r1.n_params == 3
        @test r1.loglik >= r0.loglik - 1e-9
        @test length(r1.lr_tests) == 1 && r1.lr_tests[1].df == 1
        @test r1.lr_tests[1].chisq ≈ 2 * (r1.loglik - r0.loglik) atol = 1e-6
        @test r1.homogeneity.df == 1 && length(r1.lower) == 3
        r2 = recurrence_analysis(dtg, :age; label = :sys, cost = :cost, model = :loglinear,
                                 scale_effects = ["type"], shape_effects = ["type"]).model
        @test r2.parameters == ["γ₀", "γ₁", "Scale: type[x]", "Shape: type[x]"]
        @test length(r2.lr_tests) == 2 && r2.homogeneity.df == 2
        rh = recurrence_analysis(dtg, :age; label = :sys, cost = :cost, model = :homogeneous, scale_effects = ["type"]).model
        @test rh.parameters == ["Intensity", "Scale: type[x]"] && rh.homogeneity === nothing
        @test_throws ArgumentError recurrence_analysis(dtg, :age; label = :sys, cost = :cost, model = :homogeneous, shape_effects = ["type"])
        tc2 = [1, 1, 2, 2, 3, 4, 4, 5, 5, 8, 8, 8, 8, 11, 11, 12, 12, 15, 17, 22, 23]
        gehan = DataTable("gehan"; columns = [Column("time", vcat(tm, tc2)), Column("censor", vcat(cm, zeros(Int, 21))),
                                              Column("trt", vcat(ones(21), zeros(21)))])
        lx = fit_life_by_x(gehan, :time, :trt; censor = :censor)
        ll = fit_life_by_x(gehan, :time, :trt; censor = :censor, loglinear_sigma = true)
        @test ll.loglinear_sigma && !lx.loglinear_sigma
        @test ll.loglik >= lx.loglik - 1e-9
        @test length(ll.estimates) == 4 && ll.estimates[3].parameter == "Log Scale Intercept"
        @test isnan(ll.sigma) && length(ll.gamma) == 2
        @test any(t.source == "Loglinear Sigma vs Regression" && t.df == 1 for t in ll.nested_tests)
        @test life_by_x_quantile(ll, 1.0, 0.5).estimate ≈
              exp(ll.beta[1] + ll.beta[2] + exp(ll.gamma[1] + ll.gamma[2]) * log(-log(0.5)))
    end

    @testset "reliability forecast" begin
        @test JDoEStats._period_index("08/2009") == 2009 * 12 + 7
        @test JDoEStats._period_index("2009-08") == JDoEStats._period_index(Date(2009, 8, 15))
        @test JDoEStats._period_index(12) == 12
        @test_throws ArgumentError JDoEStats._period_index("August")
        nev = DataTable("nevada"; columns = [Column("Sold Month", ["01/2020", "02/2020", "03/2020"]),
                                             Column("Sold Quantity", [100, 120, 80]),
                                             Column("01/2020", [1, 0, 0]), Column("02/2020", [2, 1, 0]),
                                             Column("03/2020", [3, 2, 1]), Column("04/2020", [3, 3, 2]),
                                             Column("05/2020", [4, 3, 2]), Column("06/2020", [4, 4, 3])])
        fcols = ["01/2020", "02/2020", "03/2020", "04/2020", "05/2020", "06/2020"]
        fc = reliability_forecast(nev; production = "Sold Quantity", timestamp = "Sold Month", failures = fcols,
                                  horizon = 3, contract = 12, future_production = [50.0])
        @test fc.format === :nevada && fc.cutoff_label == "06/2020"
        @test fc.n_units == 300 && fc.n_failed == 38 && fc.n_at_risk == 262
        @test fc.life.n == 300 && fc.life.n_interval == 38 && fc.life.n_censored == 262
        @test [r.label for r in fc.rows] == ["07/2020", "08/2020", "09/2020"]
        @test all(r.expected > 0 for r in fc.rows)
        @test issorted([r.cumulative for r in fc.rows])
        @test fc.rows[end].cumulative ≈ sum(r.expected for r in fc.rows)
        @test all(isfinite(r.stderr) && r.stderr > 0 for r in fc.rows)
        @test fc.rows[1].future_risk == 50 && fc.rows[1].existing_risk == 262
        fit = fc.life.fits[1]
        hand = 0.0
        for (n, p, fails) in zip([100, 120, 80], [2020 * 12, 2020 * 12 + 1, 2020 * 12 + 2], [17, 13, 8])
            a = Float64(fc.cutoff - p + 1)
            hand += (n - fails) * (life_probability(fit, a + 1).estimate - life_probability(fit, a).estimate) /
                    life_survival(fit, a).estimate
        end
        hand += 50 * life_probability(fit, 1.0).estimate
        @test fc.rows[1].expected ≈ hand atol = 1e-8
        f1 = reliability_forecast(nev; production = "Sold Quantity", timestamp = "Sold Month", failures = fcols,
                                  horizon = 2, contract = 1, future_production = [50.0])
        @test f1.rows[1].expected ≈ 50 * life_probability(f1.life.fits[1], 1.0).estimate atol = 1e-8
        @test f1.rows[2].expected ≈ 0 atol = 1e-12
        fx = reliability_forecast(nev; production = "Sold Quantity", timestamp = "Sold Month", failures = fcols,
                                  horizon = 1, interval_censored = false)
        @test fx.life.n_interval == 0 && fx.life.n_failed == 38
        @test_throws ArgumentError reliability_forecast(nev; production = "Sold Quantity", timestamp = "Sold Month")
        @test_throws ArgumentError reliability_forecast(nev; format = :dates)
        bad = DataTable("bad"; columns = [Column("m", ["01/2020"]), Column("n", [1]), Column("01/2020", [3])])
        @test_throws ArgumentError reliability_forecast(bad; production = "n", timestamp = "m", failures = ["01/2020"])
        ft = reliability_forecast(mp; format = :time_to_event, time_to_event = :time, censor = :censor, horizon = 2)
        @test ft.n_units == 21 && ft.n_failed == 9 && ft.n_at_risk == 12
        @test [r.period for r in ft.rows] == [1, 2] && [r.label for r in ft.rows] == ["1", "2"]
        fit2 = ft.life.fits[1]
        cs = reliability_data(mp, :time; censor = :censor)
        hand2 = sum((life_probability(fit2, cs.lower[i] + 1).estimate - life_probability(fit2, cs.lower[i]).estimate) /
                    life_survival(fit2, cs.lower[i]).estimate for i in eachindex(cs.kind) if cs.kind[i] === :right)
        @test ft.rows[1].expected ≈ hand2 atol = 1e-8
    end
end
