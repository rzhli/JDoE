# Reliability pass 2: Recurrence Analysis (Nelson's MCF with the Lawless-Nadeau
# variance, worked by hand), Reliability Growth (Crow-AMSAA closed forms, the
# MIL-HDBK-189 unbiased β, continuity of the piecewise model, interval counts
# whose fitted total equals the observed one, the Cramer-von Mises statistic by
# formula) and Degradation (exact linear paths, pseudo failure times, scales,
# the ICH stability test).
using Distributions
using Random

@testset "golden: reliability pass 2" begin
    @testset "recurrence analysis" begin
        dt = DataTable("rec"; columns = [Column("sys", ["A", "A", "A", "B", "B"]),
                                         Column("age", [1.0, 3.0, 5.0, 2.0, 4.0]),
                                         Column("cost", [1.0, 1.0, 0.0, 1.0, 0.0])])
        r = recurrence_analysis(dt, :age; label = :sys, cost = :cost)
        g = r.groups[1]
        @test g.systems == ["A", "B"] && g.end_ages == [5.0, 4.0]
        @test g.n_events == 3 && g.total_cost == 3
        @test [row.age for row in g.rows] == [1.0, 2.0, 3.0]
        @test [row.at_risk for row in g.rows] == [2, 2, 2]
        @test [row.mcf for row in g.rows] ≈ [0.5, 1.0, 1.5]
        @test [row.stderr for row in g.rows] ≈ [sqrt(0.125), 0.0, sqrt(0.125)]
        @test g.rows[1].lower ≈ 0.5 - quantile(Normal(), 0.975) * sqrt(0.125)
        @test isempty(r.warnings) && isempty(r.differences) && r.model === nothing
        # costs weight the increments; a system without an end row ends at its last age
        dtc = DataTable("rc"; columns = [Column("sys", ["A", "A", "B"]), Column("age", [1.0, 2.0, 1.0]),
                                         Column("cost", [3.0, 0.0, 1.0])])
        rc = recurrence_analysis(dtc, :age; label = :sys, cost = :cost)
        @test rc.groups[1].rows[1].increment ≈ 2.0                   # (3 + 1) / 2
        @test any(occursin("did not end service", w) for w in rc.warnings)
        # end-of-service column; recurrences after the end are dropped
        dte = DataTable("re"; columns = [Column("sys", ["A", "A", "B"]), Column("age", [1.0, 6.0, 2.0]),
                                         Column("end", [5.0, 5.0, 4.0])])
        re = recurrence_analysis(dte, :age; label = :sys, end_of_service = :end)
        @test re.groups[1].n_events == 2                                # A@1 and B@2 kept, A@6 dropped
        @test any(occursin("after end of service", w) for w in re.warnings)
        @test re.groups[1].rows[1].at_risk == 2
        # grouping and differences
        dtg = DataTable("rg"; columns = [Column("sys", ["A", "A", "A", "B", "B", "C", "C"]),
                                         Column("age", [1.0, 3.0, 5.0, 2.0, 4.0, 1.5, 6.0]),
                                         Column("cost", [1.0, 1.0, 0.0, 1.0, 0.0, 2.0, 0.0]),
                                         Column("g", ["x", "x", "x", "x", "x", "y", "y"])])
        rg = recurrence_analysis(dtg, :age; label = :sys, cost = :cost, by = :g)
        @test [gr.name for gr in rg.groups] == ["x", "y"]
        @test length(rg.differences) == 1 && rg.differences[1].a == "x" && rg.differences[1].b == "y"
        d = rg.differences[1].rows
        @test [row.age for row in d] == [1.0, 1.5, 2.0, 3.0]
        @test [row.difference for row in d] ≈ [0.5, -1.5, -1.0, -0.5]
        @test d[2].stderr ≈ sqrt(0.125)                               # one system in y: variance 0
        # parametric models on the pooled events (exposure = end ages)
        rh = recurrence_analysis(dt, :age; label = :sys, cost = :cost, model = :homogeneous).model
        @test rh.estimate[1] ≈ 3 / 9 && rh.exposure == 9 && rh.n_events == 3
        @test rh.loglik ≈ 3 * log(3 / 9) - 3
        rp = recurrence_analysis(dt, :age; label = :sys, cost = :cost, model = :power).model
        @test rp.parameters == ["λ", "β"] && rp.homogeneity.df == 1
        @test rp.loglik >= rh.loglik - 1e-9
        @test rp.homogeneity.chisq ≈ 2 * (rp.loglik - rh.loglik) atol = 1e-8
        λ, β = rp.estimate
        @test λ ≈ 3 / (5^β + 4^β) atol = 1e-5                          # λ̂ = N / Σ τ^β
        rl = recurrence_analysis(dt, :age; label = :sys, cost = :cost, model = :loglinear).model
        @test rl.loglik >= rh.loglik - 1e-9 && rl.homogeneity.chisq >= 0
        @test_throws ArgumentError recurrence_analysis(dt, :age; label = :sys, model = :weibull)
        @test_throws ArgumentError recurrence_analysis(dt, :nope; label = :sys)
        @test_throws ArgumentError recurrence_analysis(dt, :age; label = :sys, cost = :nope)
    end

    @testset "reliability growth" begin
        tms = [0.0, 1.0, 3.0, 7.0, 15.0, 25.0, 40.0, 60.0, 90.0, 100.0]
        cts = [0, 1, 1, 1, 1, 1, 1, 1, 1, 0]
        dtr = DataTable("g"; columns = [Column("t", tms), Column("n", cts)])
        g = reliability_growth(dtr, :t; event_count = :n, bootstrap = 200)
        ts = tms[2:9]
        β = 8 / sum(log(100 / t) for t in ts)
        @test g.n_events == 8 && g.truncation === :time && g.end_time == 100
        @test g.beta ≈ β atol = 1e-6
        @test g.lambda ≈ 8 / 100^β atol = 1e-6
        @test g.loglik ≈ sum(log(g.lambda * g.beta * t^(g.beta - 1)) for t in ts) - g.lambda * 100^g.beta atol = 1e-8
        @test g.achieved_mtbf ≈ 1 / (g.lambda * g.beta * 100^(g.beta - 1))
        @test g.achieved_mtbf_lower < g.achieved_mtbf < g.achieved_mtbf_upper
        @test g.growth_slope ≈ 1 - g.beta
        @test g.beta_lower < g.beta < g.beta_upper
        @test growth_cumulative_events(g, 100.0).estimate ≈ 8 atol = 1e-6
        @test growth_mtbf(g, 100.0).estimate ≈ g.achieved_mtbf
        @test growth_intensity(g, 100.0).estimate ≈ 1 / g.achieved_mtbf
        @test [r.cumulative_events for r in g.rows] == collect(1:8)
        @test g.rows[end].cumulative_mtbf ≈ 90 / 8
        @test g.gof.method == "Cramer von Mises" && g.gof.df == 8
        βu = β * 7 / 8
        @test g.gof.statistic ≈ 1 / 96 + sum(((ts[i] / 100)^βu - (2i - 1) / 16)^2 for i in 1:8)
        @test 0 <= g.gof.p <= 1
        gm = reliability_growth(dtr, :t; event_count = :n, model = :crow_amsaa_modified, gof = false)
        @test gm.beta ≈ βu atol = 1e-6
        @test gm.lambda ≈ 8 / 100^βu atol = 1e-6
        gf = reliability_growth(dtr, :t; event_count = :n, model = :fixed_parameter, fixed_beta = 0.5, gof = false)
        @test gf.beta == 0.5
        @test gf.lambda ≈ 0.8 atol = 1e-6
        gl = reliability_growth(dtr, :t; event_count = :n, model = :fixed_parameter, fixed_lambda = 0.8, gof = false)
        @test gl.lambda == 0.8
        @test 8 / gl.beta + sum(log, ts) - 0.8 * 100^gl.beta * log(100) ≈ 0 atol = 1e-4   # score in β at fixed λ
        @test gl.loglik <= g.loglik + 1e-9
        # failure-truncated data: the last row carries an event
        dtf = DataTable("f"; columns = [Column("t", tms[1:9]), Column("n", cts[1:9])])
        gft = reliability_growth(dtf, :t; event_count = :n, bootstrap = 100)
        @test gft.truncation === :failure && gft.end_time == 90
        @test gft.beta ≈ 8 / sum(log(90 / t) for t in ts) atol = 1e-6
        @test gft.gof.df == 7
        gfm = reliability_growth(dtf, :t; event_count = :n, model = :crow_amsaa_modified, gof = false)
        @test gfm.beta ≈ gft.beta * 6 / 8 atol = 1e-6
        # piecewise: one phase is the Crow-AMSAA fit; two phases keep Λ continuous
        gp1 = reliability_growth(dtr, :t; event_count = :n, model = :piecewise)
        @test gp1.phases[1].beta ≈ g.beta atol = 1e-5
        @test gp1.loglik ≈ g.loglik atol = 1e-8
        dtp = DataTable("p"; columns = [Column("t", [0.0, 1.0, 3.0, 7.0, 15.0, 25.0, 25.0, 40.0, 60.0, 90.0, 100.0]),
                                        Column("n", [0, 1, 1, 1, 1, 1, 0, 1, 1, 1, 0]),
                                        Column("ph", vcat(fill("I", 6), fill("II", 5)))])
        gp = reliability_growth(dtp, :t; event_count = :n, phase = :ph, model = :piecewise)
        @test [p.name for p in gp.phases] == ["I", "II"]
        @test [p.n_events for p in gp.phases] == [5, 3]
        @test gp.phases[1].lambda * 25^gp.phases[1].beta ≈ gp.phases[2].lambda * 25^gp.phases[2].beta
        @test gp.loglik >= g.loglik - 1e-9
        @test gp.growth_slope ≈ 1 - gp.phases[2].beta
        @test isfinite(gp.achieved_mtbf) && isnan(gp.lambda)
        gr = reliability_growth(dtp, :t; event_count = :n, phase = :ph, model = :reinitialized)
        @test gr.phases[1].beta ≈ 5 / sum(log(25 / t) for t in [1.0, 3.0, 7.0, 15.0]) atol = 1e-5
        @test gr.phases[2].beta ≈ 3 / sum(log(75 / t) for t in [15.0, 35.0, 65.0]) atol = 1e-5
        @test gr.phases[2].start == 25 && gr.phases[2].stop == 100
        gc = reliability_growth(dtr, :t; event_count = :n, model = :change_point)
        @test gc.change_point in tms[4:8]
        @test gc.loglik >= gp1.loglik - 1e-9
        @test length(gc.phases) == 2 && gc.phases[2].start == gc.change_point
        # interval counts: the fitted total equals the observed one; chi-square goodness of fit
        dti = DataTable("i"; columns = [Column("a", [0.0, 20.0, 50.0]), Column("b", [20.0, 50.0, 100.0]),
                                        Column("n", [3, 3, 2])])
        gi = reliability_growth(dti, (:a, :b); event_count = :n)
        @test gi.lambda * 100^gi.beta ≈ 8 atol = 1e-6
        @test gi.gof.method == "Chi-Square" && gi.gof.df == 1
        E = [gi.lambda * (b^gi.beta - a^gi.beta) for (a, b) in zip([0.0, 20.0, 50.0], [20.0, 50.0, 100.0])]
        @test gi.gof.statistic ≈ sum(([3, 3, 2] .- E) .^ 2 ./ E)
        # average MTBF tables
        ga = reliability_growth(dtr, :t; event_count = :n, gof = false, interval_size = 25.0)
        @test [(r.events, r.mtbf) for r in ga.average_mtbf] == [(4, 6.25), (2, 12.5), (1, 25.0), (1, 25.0)]
        gcut = reliability_growth(dtr, :t; event_count = :n, gof = false, cutpoints = [50.0])
        @test [r.events for r in gcut.average_mtbf] == [6, 2]
        @test_throws ArgumentError reliability_growth(dtr, :t; event_count = :n, model = :duane)
        @test_throws ArgumentError reliability_growth(dtr, :t; event_count = :n, model = :fixed_parameter)
        @test_throws ArgumentError reliability_growth(dti, (:a, :b); event_count = :n, model = :piecewise)
        dt0 = DataTable("z"; columns = [Column("t", [0.0, 2.0]), Column("n", [1, 1])])
        @test_throws ArgumentError reliability_growth(dt0, :t; event_count = :n)
        @test_throws ArgumentError growth_mtbf(gp, 10.0)
    end

    @testset "degradation" begin
        t = repeat([0.0, 1.0, 2.0, 3.0, 4.0], 3)
        u = vcat(fill("A", 5), fill("B", 5), fill("C", 5))
        y = vcat(10 .- 0.5 .* t[1:5], 10 .- 1.0 .* t[6:10], 10 .- 0.25 .* t[11:15])
        dd = DataTable("deg"; columns = [Column("y", y), Column("t", t), Column("unit", u)])
        r = degradation(dd, :y, :t; label = :unit, lower_spec = 5.0, censoring_time = 15.0, interval = :confidence)
        @test r.units == ["A", "B", "C"] && r.nparm == 6 && r.df_error == 9
        @test [p.slope for p in r.paths] ≈ [-0.5, -1.0, -0.25]
        @test [p.intercept for p in r.paths] ≈ [10.0, 10.0, 10.0]
        @test [p.crossing for p in r.paths] ≈ [10.0, 5.0, 15.0] atol = 1e-6
        @test [p.censored for p in r.paths] == [false, false, true]
        @test [p.limit for p in r.paths] == [:lower, :lower, :none]
        @test r.paths[1].crossing_lower ≈ 10.0 atol = 1e-6              # exact fit: zero-width interval
        @test r.sigma ≈ 0 atol = 1e-10
        @test all(abs.(r.residuals) .< 1e-10)
        pt = pseudo_failure_table(r)
        @test pt.name == "Pseudo Failure Data"
        @test pt["Pseudo Failure Time"] ≈ [10.0, 5.0, 15.0] atol = 1e-6
        @test pt["Censor"] == [0, 0, 1]
        ld = life_distribution(pt, "Pseudo Failure Time"; censor = "Censor", distribution = :weibull)
        @test ld.n_failed == 2 && ld.n_censored == 1
        # without a censoring time the unit is censored at its last observation (upper limit never reached)
        ru = degradation(dd, :y, :t; label = :unit, upper_spec = 12.0)
        @test all(p.censored for p in ru.paths) && ru.paths[1].crossing == 4.0
        # common slope: the pooled least-squares slope; zero intercept
        rc = degradation(dd, :y, :t; label = :unit, slope = :common)
        @test all(p.slope ≈ -0.5833333333333334 for p in rc.paths)
        @test rc.nparm == 4 && rc.df_error == 11
        rz = degradation(dd, :y, :t; label = :unit, intercept = :zero, slope = :common)
        @test rz.nparm == 1 && all(p.intercept == 0 for p in rz.paths)
        # scales: log(y) linear in t
        yl = 100 .* exp.(-0.1 .* t[1:5])
        dl = DataTable("dl"; columns = [Column("y", yl), Column("t", t[1:5]), Column("unit", fill("A", 5))])
        rl = degradation(dl, :y, :t; label = :unit, lower_spec = 50.0, y_scale = :log)
        @test rl.paths[1].intercept ≈ log(100) && rl.paths[1].slope ≈ -0.1
        @test rl.paths[1].crossing ≈ log(2) / 0.1 atol = 1e-6
        @test degradation_scales() == [:linear, :log, :sqrt, :square, :reciprocal, :exp]
        @test_throws ArgumentError degradation(dd, :y, :t; label = :unit, y_scale = :cube)
        @test_throws ArgumentError degradation(dd, :y, :t; label = :unit, time_scale = :log)    # log(0)
        @test_throws ArgumentError degradation(dd, :y, :t; label = :unit, application = :destructive)
        @test_throws ArgumentError pseudo_failure_table(degradation(dd, :y, :t; label = :unit))
        # stability test: equal slopes are pooled, distinct intercepts kept; the
        # expiration precedes every point crossing
        rng = MersenneTwister(7)
        tt = repeat([0.0, 3.0, 6.0, 9.0, 12.0, 18.0, 24.0], 3)
        bb = vcat(fill("1", 7), fill("2", 7), fill("3", 7))
        yy = vcat(100.5 .- 0.2 .* tt[1:7], 100.0 .- 0.2 .* tt[8:14], 99.8 .- 0.2 .* tt[15:21]) .+ 0.15 .* randn(rng, 21)
        ds = DataTable("stab"; columns = [Column("conc", yy), Column("month", tt), Column("batch", bb)])
        rs = degradation(ds, :conc, :month; label = :batch, lower_spec = 95.0, application = :stability)
        st = rs.stability
        @test st.slope_test.df == 2 && st.slope_test.p > 0.25
        @test st.intercept_test !== nothing && st.intercept_test.p < 0.25
        @test st.n_intercepts == 3 && st.n_slopes == 1
        @test st.model == "Different intercepts, common slope"
        @test st.expiration < minimum(p.crossing for p in rs.paths)
        @test st.batch in ("1", "2", "3") && st.alpha == 0.25 && st.confidence == 0.95
        # identical batches (same deterministic deviations) pool completely
        dev = repeat([0.1, -0.1, 0.0, 0.1, -0.1, 0.0, 0.0], 3)
        y1 = 100.0 .- 0.2 .* tt .+ dev
        dp = DataTable("pool"; columns = [Column("conc", y1), Column("month", tt), Column("batch", bb)])
        sp = degradation(dp, :conc, :month; label = :batch, lower_spec = 95.0, application = :stability).stability
        @test sp.n_intercepts == 1 && sp.n_slopes == 1 && sp.batch == "1"
        @test sp.slope_test.f ≈ 0 atol = 1e-8
        @test_throws ArgumentError degradation(ds, :conc, :month; label = :batch, application = :stability)
    end
end
