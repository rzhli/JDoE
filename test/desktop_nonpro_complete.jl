using Test
using QingFeng
using QFData

@testset "Complete Non-Pro DOE (50/51) & Analyze (90/111)" begin
    # 1. All 7 Special Purpose & Consumer Studies DOE designers
    for (kind, extra) in [
        ("choice", Dict("factors" => [Dict("name" => "Price", "low" => 10, "high" => 20),
                                      Dict("name" => "Speed", "low" => 1, "high" => 5)],
                        "n_sets" => 6, "profiles_per_set" => 2, "seed" => 7)),
        ("maxdiff", Dict("n_items" => 6, "set_size" => 3, "n_sets" => 6, "seed" => 7)),
        ("constant_stress_alt", Dict("factors" => [Dict("name" => "Temp", "low" => 60, "high" => 120)],
                                     "total_units" => 28, "n_levels" => 3, "allocation" => "compromise")),
        ("alt", Dict("factors" => [Dict("name" => "Temp", "low" => 60, "high" => 120),
                                   Dict("name" => "Volt", "low" => 5, "high" => 15)],
                     "total_units" => 36, "n_levels" => 2, "allocation" => "equal")),
        ("nonlinear", Dict("factors" => [Dict("name" => "Conc", "low" => 0.5, "high" => 10.0)],
                           "nl_model" => "michaelis_menten", "runs" => 10, "seed" => 7)),
        ("msa", Dict("parts" => 4, "operators" => 2, "replicates" => 2, "nested" => false, "seed" => 7)),
        ("go_ssd", Dict("factors" => [Dict("name" => "X$i", "low" => -1, "high" => 1) for i in 1:6],
                        "group_size" => 3)),
    ]
        req = merge(Dict{String,Any}("op" => "classical_doe_preview", "kind" => kind), extra)
        pv = QingFeng.desktop_dispatch(req)
        @test pv["ok"] == true
        @test pv["data"]["rows"] >= 3
        mk = QingFeng.desktop_dispatch(Dict("op" => "classical_doe_table"))
        @test mk["ok"] == true
    end

    # 2. Fit Group Orthogonal Supersaturated on the generated GO-SSD table
    dt_go = QingFeng.SESSION[].table
    for i in 1:n_rows(dt_go)
        x1 = Float64(column(dt_go, :X1).data[i]); x2 = Float64(column(dt_go, :X2).data[i])
        column(dt_go, :Y).data[i] = 10.0 + 4.5 * x1 - 3.0 * x2 + 0.1 * sin(i)
    end
    QingFeng.desktop_dispatch(Dict("op" => "refresh"))
    res_go = QingFeng.desktop_dispatch(Dict("op" => "launch", "platform" => "FitGroupOrthogonal",
        "roles" => Dict("y" => ["Y"], "x" => ["X1", "X2", "X3", "X4", "X5", "X6"])))
    @test res_go["ok"] == true
    @test res_go["snapshot"]["report"]["ok"] == true

    # 3. All 15 newly wired non-Pro Analyze platforms
    n = 24
    x1 = Float64[0.5 * i for i in 1:n]
    x2 = Float64[cos(0.4 * i) + 3.0 for i in 1:n]
    x3 = Float64[sin(0.3 * i) + 2.0 for i in 1:n]
    y_cont = Float64[2.0 + 1.5 * x1[i] - 0.8 * x2[i] + 0.3 * sin(i) for i in 1:n]
    pred1 = Float64[y_cont[i] + 0.2 * cos(i) for i in 1:n]
    pred2 = Float64[y_cont[i] + 0.9 * sin(i) for i in 1:n]
    cls = String[i <= 12 ? "ClassA" : "ClassB" for i in 1:n]
    subgrp = String["G$(fld(i - 1, 4) + 1)" for i in 1:n]
    rare = Float64[3, 7, 2, 11, 5, 4, 9, 6, 2, 8, 12, 3, 5, 4, 7, 10, 6, 3, 8, 5, 4, 9, 2, 6]
    stress = Float64[100.0 + 20.0 * mod(i - 1, 4) for i in 1:n]
    cycles = Float64[1e6 * (stress[i] / 100.0)^(-3.2) * (1.0 + 0.05 * sin(i)) for i in 1:n]
    time_d = Float64[mod(i - 1, 6) * 10.0 + 1.0 for i in 1:n]
    unit_d = String["U$(fld(i - 1, 6) + 1)" for i in 1:n]
    deg_y = Float64[100.0 - 0.5 * time_d[i] + 0.2 * sin(i) for i in 1:n]
    parent = String[mod(i, 3) == 0 ? "Machine" : mod(i, 3) == 1 ? "Method" : "Material" for i in 1:n]
    child = String["Cause_$i" for i in 1:n]
    tx_id = String["T$(fld(i - 1, 3) + 1)" for i in 1:n]
    item = String[["Milk", "Bread", "Butter", "Eggs", "Cheese"][mod1(i, 5)] for i in 1:n]
    ch_set = Int[fld(i - 1, 2) + 1 for i in 1:n]
    ch_y = Float64[isodd(i) ? 1.0 : 0.0 for i in 1:n]
    md_y = Float64[mod(i, 3) == 1 ? 1.0 : (mod(i, 3) == 2 ? -1.0 : 0.0) for i in 1:n]

    dt = DataTable("NonProAnalyze"; columns = [
        Column("X1", x1), Column("X2", x2), Column("X3", x3), Column("Y", y_cont),
        Column("Pred1", pred1), Column("Pred2", pred2),
        Column("Cls", cls; data_type = :Character, modeling_type = :Nominal),
        Column("Subgroup", subgrp; data_type = :Character, modeling_type = :Nominal),
        Column("Rare", rare), Column("Stress", stress), Column("Cycles", cycles),
        Column("TimeD", time_d),
        Column("UnitD", unit_d; data_type = :Character, modeling_type = :Nominal),
        Column("DegY", deg_y),
        Column("Parent", parent; data_type = :Character, modeling_type = :Nominal),
        Column("Child", child; data_type = :Character, modeling_type = :Nominal),
        Column("TxID", tx_id; data_type = :Character, modeling_type = :Nominal),
        Column("Item", item; data_type = :Character, modeling_type = :Nominal),
        Column("ChoiceSet", ch_set), Column("Chosen", ch_y), Column("MaxDiffScore", md_y),
    ])
    QingFeng.SESSION[].table = dt
    QingFeng.desktop_dispatch(Dict("op" => "refresh"))

    function check_plat(platform::String, roles::Dict)
        r = QingFeng.desktop_dispatch(Dict("op" => "launch", "platform" => platform, "roles" => roles))
        @test r["ok"] == true
        @test r["snapshot"]["report"]["ok"] == true
        @test !isempty(r["snapshot"]["plot_paths"])
    end

    check_plat("Neural", Dict("y" => ["Y"], "x" => ["X1", "X2"]))
    check_plat("Neural", Dict("y" => ["Cls"], "x" => ["X1", "X2"]))
    check_plat("NaiveBayes", Dict("y" => ["Cls"], "x" => ["X1", "X2", "Parent"]))
    check_plat("ModelComparison", Dict("y" => ["Y"], "x" => ["Pred1", "Pred2"]))
    check_plat("AssociationAnalysis", Dict("y" => ["Item"], "x" => ["TxID"]))
    check_plat("MultivariateEmbedding", Dict("y" => ["X1", "X2", "X3", "Y"]))
    check_plat("ThreeWayChart", Dict("y" => ["Y"], "x" => ["Subgroup"]))
    check_plat("RareEventChart", Dict("y" => ["Rare"]))
    check_plat("Diagram", Dict("y" => ["Child"], "x" => ["Parent"]))
    check_plat("CumulativeDamage", Dict("y" => ["Cycles"], "x" => ["Stress"]))
    check_plat("FatigueModel", Dict("y" => ["Cycles"], "x" => ["Stress"]))
    check_plat("RepeatedMeasuresDegradation", Dict("y" => ["DegY"], "x" => ["TimeD"], "group" => ["UnitD"]))
    check_plat("DestructiveDegradation", Dict("y" => ["DegY"], "x" => ["TimeD"]))
    check_plat("Choice", Dict("y" => ["Chosen"], "x" => ["X1", "X2"], "group" => ["ChoiceSet"]))
    check_plat("MaxDiff", Dict("y" => ["MaxDiffScore"], "x" => ["Item"]))
    check_plat("MultipleFactorAnalysis", Dict("y" => ["X1", "X2", "X3", "Y"]))
end
