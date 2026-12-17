using Test
using QingFeng
using QFData

@testset "All 22 Pro Platforms + Turing.jl Bayesian Optimization + Bayes Opt Simulator" begin
    # 1. DOE > Special Purpose > Covering Array (51/51 DOE!)
    ca = QingFeng.desktop_dispatch(Dict(
        "op" => "classical_doe_preview", "kind" => "covering_array",
        "factors" => [Dict("name" => "F$i", "low" => -1, "high" => 1) for i in 1:4],
        "strength" => 2, "levels" => 3, "seed" => 7,
    ))
    @test ca["ok"] == true
    @test ca["data"]["rows"] >= 9
    @test QingFeng.desktop_dispatch(Dict("op" => "classical_doe_table"))["ok"] == true

    # 2. All 21 Pro Analyze platforms
    n = 24
    x1 = Float64[0.5 * i for i in 1:n]
    x2 = Float64[cos(0.4 * i) + 3.0 for i in 1:n]
    x3 = Float64[sin(0.3 * i) + 2.0 for i in 1:n]
    y = Float64[5.0 + 1.8 * x1[i] - 0.9 * x2[i] + 0.4 * x3[i] + 0.2 * sin(i) for i in 1:n]
    cls = String[i <= 12 ? "ClassA" : "ClassB" for i in 1:n]
    treat = String[isodd(i) ? "Treatment" : "Control" for i in 1:n]
    fid = String["Curve_$(fld(i - 1, 6) + 1)" for i in 1:n]
    ftime = Float64[mod(i - 1, 6) * 2.0 + 1.0 for i in 1:n]
    ttf1 = Float64[50.0 + 10.0 * i + 3.0 * sin(i) for i in 1:n]
    ttf2 = Float64[80.0 + 8.0 * i + 2.0 * cos(i) for i in 1:n]
    m1 = Union{Missing,Float64}[i == 3 ? missing : Float64(mod(i, 3)) for i in 1:n]
    m2 = Float64[Float64(mod(i + 1, 3)) for i in 1:n]
    m3 = Float64[Float64(mod(2 * i, 3)) for i in 1:n]

    dt = DataTable("ProTest"; columns = [
        Column("X1", x1), Column("X2", x2), Column("X3", x3), Column("Y", y),
        Column("Cls", cls; data_type = :Character, modeling_type = :Nominal),
        Column("Treat", treat; data_type = :Character, modeling_type = :Nominal),
        Column("CurveID", fid; data_type = :Character, modeling_type = :Nominal),
        Column("FTime", ftime), Column("TTF1", ttf1), Column("TTF2", ttf2),
        Column("M1", m1), Column("M2", m2), Column("M3", m3),
    ])
    add_formula_column!(dt, "PredY", "5 + 1.8 * :X1 - 0.9 * :X2")
    QingFeng.SESSION[] = QingFeng.Session()
    QingFeng.SESSION[].table = dt
    QingFeng.desktop_dispatch(Dict("op" => "refresh"))

    function check_pro(platform::String, roles::Dict; options = nothing, expect_plot::Bool = true)
        req = Dict{String,Any}("op" => "launch", "platform" => platform, "roles" => roles)
        options === nothing || (req["options"] = options)
        r = QingFeng.desktop_dispatch(req)
        @test r["ok"] == true
        @test r["snapshot"]["report"]["ok"] == true
        expect_plot && @test !isempty(r["snapshot"]["plot_paths"])
        return r
    end

    check_pro("BootstrapForest", Dict("y" => ["Y"], "x" => ["X1", "X2", "X3"]))
    check_pro("BoostedTree", Dict("y" => ["Y"], "x" => ["X1", "X2", "X3"]))
    check_pro("KNearestNeighbors", Dict("y" => ["Y"], "x" => ["X1", "X2", "X3"]))
    check_pro("SupportVectorMachines", Dict("y" => ["Cls"], "x" => ["X1", "X2", "X3"]))
    check_pro("ModelScreening", Dict("y" => ["Y"], "x" => ["X1", "X2", "X3"]))
    check_pro("MakeValidationColumn", Dict("x" => ["Cls"]))
    @test any(c -> startswith(c.name, "Validation"), QingFeng.SESSION[].table.columns)
    check_pro("FormulaDepot", Dict(); expect_plot = false)

    # Bayesian Optimization using real Turing.jl MAP backend!
    bo = check_pro("BayesianOptimization", Dict("y" => ["Y"], "x" => ["X1", "X2"]);
                   options = Dict("batch_size" => 2, "inference" => "turing_map"))
    @test occursin("Turing.jl", bo["snapshot"]["report_text"])

    check_pro("FunctionalDataExplorer", Dict("y" => ["Y"], "x" => ["FTime"], "group" => ["CurveID"]))
    check_pro("ProcessHistoryExplorer", Dict("y" => ["Y"], "x" => ["X1", "X2", "Treat"]))
    check_pro("StructuralEquationModels", Dict("y" => ["X1", "X2", "X3", "Y"]))
    check_pro("ReliabilityBlockDiagram", Dict("y" => ["TTF1", "TTF2"]))
    check_pro("RepairableSystemsSimulation", Dict("y" => ["TTF1", "TTF2"]))
    check_pro("Uplift", Dict("y" => ["Y"], "x" => ["X1", "X2"], "group" => ["Treat"]))
    check_pro("MarkerStatistics", Dict("y" => ["M1", "M2", "M3"]))
    check_pro("MarkerSimulation", Dict())
    check_pro("MarkerRelatedness", Dict("y" => ["M1", "M2", "M3"]))
    check_pro("MarkerAdmixture", Dict("y" => ["M1", "M2", "M3"]))
    check_pro("MarkerImputation", Dict("y" => ["M1", "M2", "M3"]))
    check_pro("LifeSciencesNormalization", Dict("y" => ["X1", "X2", "X3"]))
    check_pro("DistanceMatrix", Dict("y" => ["X1", "X2", "X3"]))

    # 3. Bayes Opt Simulator: Example Dataset -> Run Simulation -> Multi-Run -> Reset -> Compare Approaches
    ex = QingFeng.desktop_dispatch(Dict("op" => "bayesopt_sim_example"))
    @test ex["ok"] == true
    @test ex["data"]["rows"] == 6

    sim = QingFeng.desktop_dispatch(Dict(
        "op" => "bayesopt_sim_run",
        "responses" => ["Abrasion", "Modulus"],
        "predictors" => ["Pred Abrasion", "Pred Modulus"],
        "factors" => ["Silica", "Silane", "Sulfur"],
        "iterations" => 3, "batch_size" => 2, "seed" => 42,
        "add_purpose" => true, "inference" => "turing_map",
    ))
    @test sim["ok"] == true
    @test sim["data"]["rows"] == 12
    @test occursin("Turing.jl", sim["data"]["backend"])
    @test has_column(QingFeng.SESSION[].table, "Purpose")
    @test has_column(QingFeng.SESSION[].table, "Observed Joint Desirability")
    @test has_column(QingFeng.SESSION[].table, "LOO RSq - Abrasion")
    @test has_column(QingFeng.SESSION[].table, "Meas Error - Abrasion")
    @test sim["snapshot"]["report"]["ok"] == true
    @test !isempty(sim["snapshot"]["plot_paths"])

    rst = QingFeng.desktop_dispatch(Dict("op" => "bayesopt_sim_reset"))
    @test rst["ok"] == true
    @test rst["data"]["rows"] == 6

    mr = QingFeng.desktop_dispatch(Dict(
        "op" => "bayesopt_sim_multirun",
        "responses" => ["Abrasion", "Modulus"],
        "predictors" => ["Pred Abrasion", "Pred Modulus"],
        "factors" => ["Silica", "Silane", "Sulfur"],
        "iterations" => 3, "batch_size" => 1, "n_runs" => 3, "seed" => 10,
    ))
    @test mr["ok"] == true
    @test mr["data"]["runs"] == 3
    @test mr["snapshot"]["report"]["ok"] == true

    cmp = QingFeng.desktop_dispatch(Dict(
        "op" => "bayesopt_sim_compare",
        "responses" => ["Abrasion", "Modulus"],
        "predictors" => ["Pred Abrasion", "Pred Modulus"],
        "factors" => ["Silica", "Silane", "Sulfur"],
        "iterations" => 3, "seed" => 7, "batch_sizes" => [1, 2],
    ))
    @test cmp["ok"] == true
    @test cmp["data"]["approaches"] == 2
    @test has_column(QingFeng.SESSION[].table, "Source Table")
    @test has_column(QingFeng.SESSION[].table, "Source Batch Size")
    @test cmp["snapshot"]["report"]["ok"] == true
end
