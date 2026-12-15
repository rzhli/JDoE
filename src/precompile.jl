# Keep the root package's precompile workload focused on startup and immediate
# grid interaction (init, New Table, first cell edits, paging, column stats and
# preload checks). Heavier workflows (Arrow save/open, Data Filter, Row Editor,
# Easy DOE and report plotting) are cached in `ext/graph_data_filter_precompile.jl`
# and `ext/JDoEExcelExt.jl`, which load asynchronously after startup under the
# dependency system image without bloating `JDoE.so` on the startup critical path.
@setup_workload begin
    let directory = mktempdir()
        try
            withenv("XDG_CONFIG_HOME" => directory) do
                @compile_workload begin
                    sample_csv = joinpath(directory, "precompile.csv")
                    sample_jdoe = joinpath(directory, "precompile.jdoe")
                    write(sample_csv, "X,G,Y\n1.0,A,10.5\n2.0,B,14.2\n3.0,A,18.9\n")
                    for request in (
                        Dict{String,Any}("op" => "init"),
                        Dict{String,Any}("op" => "new"),
                        Dict{String,Any}("op" => "set_cell", "row" => 1, "column" => "Column 1", "value" => "12.5", "grow" => true),
                        Dict{String,Any}("op" => "new_column", "name" => "Label", "type" => "Character"),
                        Dict{String,Any}("op" => "set_cell", "row" => 2, "column" => "Label", "value" => "Batch A", "grow" => true),
                        Dict{String,Any}("op" => "paste_cells", "text" => "1.0\tA\n2.0\tB", "with_column_names" => false, "row" => 1, "col" => 0),
                        Dict{String,Any}("op" => "column_stats", "column" => "Column 1"),
                        Dict{String,Any}("op" => "save", "path" => sample_jdoe),
                        Dict{String,Any}("op" => "open", "path" => sample_jdoe),
                        Dict{String,Any}("op" => "open", "path" => sample_csv),
                        Dict{String,Any}("op" => "page", "offset" => 0),
                        Dict{String,Any}(
                            "op" => "classical_doe_preview",
                            "kind" => "full_factorial",
                            "factors" => Any[
                                Dict{String,Any}("name" => "X1", "kind" => "continuous", "levels" => Any["-1", "0", "1"], "units" => ""),
                                Dict{String,Any}("name" => "X2", "kind" => "categorical", "levels" => Any["L1", "L2"], "units" => ""),
                            ],
                            "responses" => Any[
                                Dict{String,Any}("name" => "Y", "goal" => "Maximize", "lower" => ".", "upper" => ".", "importance" => ".", "units" => ""),
                            ],
                            "run_order" => "randomize",
                            "seed" => "1",
                            "replicates" => 0,
                            "center_points" => 0,
                            "include_order" => false,
                        ),
                        Dict{String,Any}("op" => "classical_doe_table"),
                        Dict{String,Any}("op" => "run_table_script", "name" => "DOE Dialog"),
                        Dict{String,Any}("op" => "sample"),
                    )
                        response = desktop_dispatch(_desktop_native(request))
                        response["ok"] || error(response["error"])
                    end
                    let rsum = desktop_dispatch(_desktop_native(Dict{String,Any}(
                        "op" => "table_summary", "table_generation" => _DESKTOP_TABLE_GENERATION[])))
                        rsum["ok"] || error(rsum["error"])
                    end
                    # Precompile Fit Model script replay + SLS interactive profiler (pure stats, zero CairoMakie)
                    let dt = DataTable("PrecompileFit"; columns = [
                            Column("X1", [1.0, 2.0, 3.0, 4.0, 1.0, 4.0]),
                            Column("X2", [1.0, 2.0, 1.0, 2.0, 2.0, 1.0]),
                            Column("Y",  [10.2, 14.8, 19.5, 25.1, 12.1, 22.4]),
                        ])
                        SESSION[] = Session(dt, dt.name, String[])
                        _DESKTOP_TABLE_IDENTITY[] = dt
                        _DESKTOP_TABLE_GENERATION[] += 1
                        res = JDoEScript.run_script(
                            "Fit Model(Y(:Y), Effects(:X1, :X2), Personality(\"Standard Least Squares\"), Run);";
                            table = dt,
                        )
                        rep = res[end]
                        if rep isa AnalysisReport
                            LAST_REPORT[] = rep
                            _desktop_fit_model(Dict{String,Any}(
                                "table_generation" => _DESKTOP_TABLE_GENERATION[],
                            ), "fit_model_profile")
                            _desktop_clear_report!()
                        end
                    end
                    desktop_dispatch(_desktop_native(Dict{String,Any}("op" => "close")))
                    desktop_dispatch(Dict{String,Any}("op" => "set_cell", "row" => 0))
                    # Precompile preload checks without spawning worker threads during precompile.
                    for pkg in _OPTIONAL_PACKAGES
                        _dependencies_loaded(pkg)
                    end
                    string(Symbol[])
                    precompile(desktop_preload!, ())
                end
            end
        finally
            SESSION[] = Session()
            _desktop_clear_report!()
            _DESKTOP_TABLE_IDENTITY[] = nothing
            _DESKTOP_TABLE_GENERATION[] = 0
            _DESKTOP_OFFSET[] = 0
            _DESKTOP_LIMIT[] = 100
            rm(directory; recursive = true, force = true)
        end
    end
end
