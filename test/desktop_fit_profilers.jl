using Test
using QingFeng
using QFData
using QFStats

@testset "Multi-Response SLS Profilers, Optimization, Uncoded Estimates & Save Columns" begin
    # 18-run 3×2×3 depth-filtration-style multi-response factorial table
    flux = Float64[]
    pore1 = Float64[]
    pore2 = Float64[]
    dp1 = Float64[]
    cap = Float64[]
    yld = Float64[]
    for f in (100.0, 150.0, 200.0), p1 in (1.0, 40.0), p2 in (1.0, 2.0, 4.0)
        push!(flux, f); push!(pore1, p1); push!(pore2, p2)
        xf = (f - 150.0) / 50.0
        xp1 = (p1 - 20.5) / 19.5
        xp2 = (p2 - 2.5) / 1.5
        push!(dp1, 0.72 + 0.14 * xf - 0.18 * xp1 - 0.08 * xp2 + 0.03 * xf * xp1 + 0.01 * sin(f + p1 + p2))
        push!(cap, 185.0 - 22.0 * xf + 30.0 * xp1 + 14.0 * xp2 - 5.0 * xf * xp2 + 1.5 * cos(f + p2))
        push!(yld, 91.5 - 1.2 * xf + 0.9 * xp1 + 0.6 * xp2 + 0.4 * xp1 * xp2 + 0.1 * sin(p1 * p2))
    end
    c_f = Column("Feed Flux", flux; data_type = :Numeric, modeling_type = :Continuous,
                 properties = ColumnProperty[Coding(100.0, 200.0)])
    c_p1 = Column("Pore Primary", pore1; data_type = :Numeric, modeling_type = :Continuous,
                  properties = ColumnProperty[Coding(1.0, 40.0)])
    c_p2 = Column("Pore Secondary", pore2; data_type = :Numeric, modeling_type = :Continuous,
                  properties = ColumnProperty[Coding(1.0, 4.0)])
    c_dp = Column("Delta P", dp1; data_type = :Numeric, modeling_type = :Continuous,
                  properties = ColumnProperty[Units("bar"),
                      ResponseLimits(; goal = "Minimize", lower = 0.3, middle = 0.6, upper = 0.9, importance = 1.0)])
    c_cap = Column("Capacity", cap; data_type = :Numeric, modeling_type = :Continuous,
                   properties = ColumnProperty[Units("L/m2"),
                       ResponseLimits(; goal = "Maximize", lower = 140.0, middle = 180.0, upper = 230.0, importance = 1.0)])
    c_yld = Column("Yield", yld; data_type = :Numeric, modeling_type = :Continuous,
                   properties = ColumnProperty[Units("%"),
                       ResponseLimits(; goal = "Maximize", lower = 88.0, middle = 91.5, upper = 95.0, importance = 1.0)])

    dt = DataTable("Depth Filtration Demo"; columns = [c_f, c_p1, c_p2, c_dp, c_cap, c_yld])
    QingFeng.SESSION[] = QingFeng.Session(dt, "Depth Filtration Demo", String[])
    gen = QingFeng.desktop_dispatch(Dict("op" => "refresh"))["snapshot"]["table_generation"]

    # 1. Fit Model with 3 simultaneous Y responses, Emphasis = effect_screening, Uncoded Estimates
    r = QingFeng.desktop_dispatch(Dict(
        "op" => "fit_model_run",
        "table_generation" => gen,
        "y" => ["Delta P", "Capacity", "Yield"],
        "effects" => [["Feed Flux"], ["Pore Primary"], ["Pore Secondary"],
                      ["Feed Flux", "Pore Primary"], ["Pore Primary", "Pore Secondary"]],
        "emphasis" => "effect_screening",
        "report_options" => Dict("uncoded_estimates" => true, "vif" => true),
        "save_setup" => false,
    ))
    @test r["ok"] == true
    rep = QingFeng.LAST_REPORT[]
    @test rep !== nothing
    txt = QingFeng.render_text(rep)
    @test occursin("Uncoded Estimate", txt)
    @test occursin("Studentized Residuals", txt)
    # Multi-response combined Effect Summary should appear first inside Fit Group
    @test rep.root.children[1].text == "Effect Summary"

    # 2. Interactive Prediction Profiler & 2D Contour Profiler grid evaluation
    prof = QingFeng.desktop_dispatch(Dict(
        "op" => "fit_model_profile",
        "table_generation" => gen,
        "current_x" => Dict("Feed Flux" => 150.0, "Pore Primary" => 20.5, "Pore Secondary" => 2.5),
        "x_factor" => "Feed Flux",
        "y_factor" => "Pore Primary",
    ))
    @test prof["ok"] == true
    pdata = prof["data"]
    @test length(pdata["factors"]) == 3
    @test length(pdata["responses"]) == 3
    @test length(pdata["curves"]) == 3
    @test pdata["contour"]["available"] == true
    @test pdata["contour"]["nx"] == 29
    @test length(pdata["contour"]["grids"]) == 3
    @test length(pdata["contour"]["grids"][1]) == 29 * 29

    # 3. Multi-Response Desirability Optimization with factor lock + linear constraint
    opt = QingFeng.desktop_dispatch(Dict(
        "op" => "fit_model_optimize",
        "table_generation" => gen,
        "current_x" => Dict("Feed Flux" => 150.0, "Pore Primary" => 20.5, "Pore Secondary" => 2.5),
        "locked" => ["Pore Secondary"],
        "linear_constraints" => [Dict("coeffs" => Dict("Feed Flux" => 1.0, "Pore Primary" => 2.0), "rhs" => 180.0)],
        "trips" => 6,
        "max_iter" => 100,
    ))
    @test opt["ok"] == true
    odata = opt["data"]
    @test odata["overall_desirability"] > 0.0
    @test odata["feasible"] == true
    fvals = Dict(f["name"] => Float64(f["current"]) for f in odata["factors"])
    @test isapprox(fvals["Pore Secondary"], 2.5; atol = 1e-6)
    @test fvals["Feed Flux"] + 2.0 * fvals["Pore Primary"] <= 180.0 + 1e-4

    # 4. Save Columns (Prediction Formula, Residuals, Studentized Residuals, Hats, Cook's D, Mean CI)
    for kind in ("prediction_formula", "residuals", "studentized_residuals", "hats", "cooks_d", "mean_ci")
        sv = QingFeng.desktop_dispatch(Dict(
            "op" => "fit_model_save_column",
            "table_generation" => gen,
            "response" => "Yield",
            "kind" => kind,
        ))
        @test sv["ok"] == true
        @test sv["data"]["count"] >= 1
    end
    @test has_column(dt, "Pred Formula Yield")
    @test has_property(column(dt, "Pred Formula Yield"), Formula)
    @test all(v -> v isa Float64 && isfinite(v), column(dt, "Pred Formula Yield").data)

    # 5. Inline Edit Effects on multi-response Fit Group
    ed = QingFeng.desktop_dispatch(Dict(
        "op" => "fit_model_edit_effects",
        "table_generation" => gen,
        "response" => "",
        "effects" => [["Feed Flux"], ["Pore Primary"], ["Pore Secondary"]],
    ))
    @test ed["ok"] == true

    # 6. Data Table interactive UX: header bar brushing + Σ recompute, color_cells, and column properties (✳)
    sb = QingFeng.desktop_dispatch(Dict(
        "op" => "select_summary_bar",
        "table_generation" => gen,
        "column" => "Feed Flux",
        "kind" => "continuous",
        "low" => 190.0,
        "high" => 200.0,
        "is_top" => true,
        "add" => false,
    ))
    @test sb["ok"] == true
    @test sb["data"]["matched"] == 6
    @test sb["data"]["selected"] == 6

    ts = QingFeng.desktop_dispatch(Dict("op" => "table_summary", "table_generation" => gen))
    @test ts["ok"] == true
    @test ts["data"]["selected_rows"] == 6
    flux_sum = first(c for c in ts["data"]["columns"] if c["name"] == "Feed Flux")
    @test flux_sum["has_selection"] == true
    @test flux_sum["selected_n"] == 6
    @test any(b -> b["selected"] == 6, flux_sum["bars"])
    ts_sel = QingFeng.desktop_dispatch(Dict("op" => "table_summary", "table_generation" => gen, "track_selection" => true))
    flux_sel = first(c for c in ts_sel["data"]["columns"] if c["name"] == "Feed Flux")
    @test flux_sel["n"] == 6
    @test isapprox(flux_sel["mean"], 200.0; atol = 1e-6)

    cc = QingFeng.desktop_dispatch(Dict(
        "op" => "color_cells",
        "table_generation" => gen,
        "columns" => ["Feed Flux"],
        "row" => 1,
        "color" => "#FFF3B0",
    ))
    @test cc["ok"] == true
    @test cc["snapshot"]["column_options"]["cell_colors"]["1:Feed Flux"] == "#FFF3B0"
    props = cc["snapshot"]["column_options"]["properties"]
    @test "coding" in props["Feed Flux"]
    @test "units" in props["Delta P"]
    @test "response_limits" in props["Delta P"]

    # 7. Full Factorial Design (3×2×3 = 18 runs, multi-level continuous + categorical + Units + ResponseLimits)
    ff_prev = QingFeng.desktop_dispatch(Dict(
        "op" => "classical_doe_preview",
        "kind" => "full_factorial",
        "factors" => [
            Dict("name" => "Feed Flux", "kind" => "continuous", "levels" => ["100", "150", "200"], "units" => "LMH"),
            Dict("name" => "Pore Primary", "kind" => "continuous", "levels" => ["1", "40"], "units" => "um"),
            Dict("name" => "Filter Type", "kind" => "categorical", "levels" => ["A", "B", "C"], "units" => ""),
        ],
        "responses" => [
            Dict("name" => "Yield", "goal" => "Maximize", "lower" => "85", "upper" => "98", "importance" => "1"),
            Dict("name" => "Delta P", "goal" => "Minimize", "lower" => ".", "upper" => "1.0", "importance" => "."),
        ],
        "run_order" => "sort_left_to_right",
        "replicates" => 0,
        "center_points" => 0,
        "include_order" => true,
    ))
    @test ff_prev["ok"] == true
    @test ff_prev["data"]["rows"] == 18
    ff_tbl = QingFeng.desktop_dispatch(Dict("op" => "classical_doe_table"))
    @test ff_tbl["ok"] == true
    ff_dt = QingFeng.SESSION[].table
    @test n_rows(ff_dt) == 18
    @test has_column(ff_dt, "Pattern")
    @test has_column(ff_dt, "Run Order")
    @test get_property(column(ff_dt, "Feed Flux"), Units).text == "LMH"
    @test get_property(column(ff_dt, "Feed Flux"), Coding).low == 100.0
    @test get_property(column(ff_dt, "Yield"), ResponseLimits).goal == "Maximize"
end
