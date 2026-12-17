@testset "Graph suite (Priority 2A): all 11 new Graph platforms + CairoMakie PNG rendering" begin
    dt = DataTable("GraphData"; columns = [
        Column("X1", Float64[0.1, 0.2, 0.3, 0.5, 0.6, 0.7, 0.8, 0.9, 0.4, 0.25]),
        Column("X2", Float64[0.2, 0.5, 0.3, 0.4, 0.1, 0.2, 0.1, 0.05, 0.4, 0.5]),
        Column("X3", Float64[0.7, 0.3, 0.4, 0.1, 0.3, 0.1, 0.1, 0.05, 0.2, 0.25]),
        Column("Y",  Float64[10.2, 12.5, 11.8, 15.1, 14.3, 16.0, 17.2, 18.4, 13.5, 11.9]),
        Column("Sz", Float64[5.0, 10.0, 8.0, 15.0, 12.0, 20.0, 18.0, 22.0, 9.0, 7.0]),
        Column("Grp", String["A", "A", "A", "A", "A", "B", "B", "B", "B", "B"]),
    ])
    QingFeng.SESSION[] = Session(dt, "GraphData", String[])

    # 1. GraphBuilder across all elements
    for elem in ("points", "line", "smoother", "bar", "boxplot", "histogram", "heatmap", "contour")
        roles = elem in ("bar", "boxplot") ? Dict("x" => ["Grp"], "y" => ["Y"]) :
                elem == "histogram" ? Dict("y" => ["Y"]) :
                Dict("x" => ["X1"], "y" => ["Y"], "group" => ["Grp"])
        r = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "launch", "platform" => "GraphBuilder", "roles" => roles,
            "options" => Dict("element" => elem, "title" => "GB $elem", "show_legend" => true),
        ))
        @test r["ok"] && !isempty(r["snapshot"]["plot_paths"])
    end

    # 2–11. All 10 standalone Graph platforms
    cases = [
        ("BubblePlot", Dict("x" => ["X1"], "y" => ["Y"], "weight" => ["Sz"], "group" => ["Grp"]), Dict()),
        ("ScatterplotMatrix", Dict("y" => ["X1", "X2", "Y"]), Dict("density_ellipses" => true)),
        ("ParallelPlot", Dict("y" => ["X1", "X2", "Y"], "group" => ["Grp"]), Dict("scale" => "standardized")),
        ("CellPlot", Dict("y" => ["X1", "X2", "Y"], "x" => ["Grp"]), Dict("scale" => "standardized")),
        ("Scatterplot3D", Dict("y" => ["X1", "X2", "Y"], "group" => ["Grp"]), Dict()),
        ("ContourPlot", Dict("x" => ["X1", "X2"], "y" => ["Y"]), Dict()),
        ("TernaryPlot", Dict("x" => ["X1", "X2", "X3"], "y" => ["Y"]), Dict()),
        ("SurfacePlot", Dict("x" => ["X1", "X2"], "y" => ["Y"]), Dict()),
        ("MixtureProfiler", Dict("x" => ["X1", "X2", "X3"], "y" => ["Y"]), Dict()),
        ("CustomProfiler", Dict("x" => ["X1", "X2"], "y" => ["Y"]), Dict()),
    ]
    for (plat, roles, opts) in cases
        r = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "launch", "platform" => plat, "roles" => roles, "options" => opts,
        ))
        r["ok"] || println("FAILED $plat: ", r["error"])
        @test r["ok"]
        @test !isempty(r["snapshot"]["plot_paths"])
    end
end
