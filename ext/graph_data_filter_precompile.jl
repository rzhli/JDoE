# CairoMakie invalidates desktop dispatch methods when graphics is first loaded.
# Cache this native boundary in the graphics extension, after those methods are
# present, rather than loading graphics on Home or warming a live user's table.
@setup_workload begin
    let directory = mktempdir(),
        saved_config_home = get(ENV, "XDG_CONFIG_HOME", nothing),
        saved_session = isassigned(QingFeng.SESSION) ? QingFeng.SESSION[] : Session(),
        saved_report = QingFeng.LAST_REPORT[],
        saved_plot_report = QingFeng._DESKTOP_PLOT_REPORT[],
        saved_plot_paths = QingFeng._DESKTOP_PLOT_PATHS[],
        saved_plot_error = QingFeng._DESKTOP_PLOT_ERROR[],
        saved_identity = QingFeng._DESKTOP_TABLE_IDENTITY[],
        saved_generation = QingFeng._DESKTOP_TABLE_GENERATION[],
        saved_offset = QingFeng._DESKTOP_OFFSET[],
        saved_limit = QingFeng._DESKTOP_LIMIT[],
        saved_filter = QingFeng._DESKTOP_DATA_FILTER_SESSION[],
        saved_modules = copy(QingFeng._OPTIONAL_MODULES)
        try
            QingFeng.SESSION[] = Session(DataTable("Filter cache"; columns = [
                Column("Group", Union{Missing,String}["Training", "Training", "Validation", missing]),
                Column("Value", Union{Missing,Float64}[1, 2, 3, missing]),
                Column("Score", Float64[1.0, 2.0, 3.0, 4.0]),
                Column("Rep", Int64[1, 2, 1, 2]),
                Column("Tag", String["A", "A", "B", "B"]),
            ]), "", String[])
            QingFeng._desktop_clear_report!()
            QingFeng._DESKTOP_TABLE_IDENTITY[] = nothing
            QingFeng._DESKTOP_OFFSET[] = 0
            QingFeng._DESKTOP_LIMIT[] = 100
            QingFeng._DESKTOP_DATA_FILTER_SESSION[] = nothing
            ENV["XDG_CONFIG_HOME"] = directory
            @compile_workload begin
                for request in (
                    Dict{String,Any}("op" => "refresh"),
                    Dict{String,Any}("op" => "column_width_values", "column" => "Value", "offset" => 0, "limit" => 1000),
                    Dict{String,Any}("op" => "table_filter", "terms" => Any[Dict("column" => "Group", "values" => Any["v:Training"])]),
                    Dict{String,Any}("op" => "row_editor", "row" => 2),
                    Dict{String,Any}("op" => "row_editor", "row" => 2, "action" => "save",
                        "changes" => Any[Dict("column" => "Group", "before" => "Training", "value" => "Validation")]),
                    Dict{String,Any}("op" => "data_filter", "action" => "read"),
                    Dict{String,Any}("op" => "data_filter", "action" => "apply",
                        # The native Rust bridge boxes string arrays.
                        "terms" => Any[Dict("column" => "Group", "values" => Any["v:Training"], "search" => "")],
                        "select" => true, "show" => true, "include" => true, "restore" => true),
                    Dict{String,Any}("op" => "data_filter", "action" => "close"),
                    Dict{String,Any}("op" => "easy_doe_spec", "factors" => Any[
                        Dict("name" => "X1", "kind" => "continuous", "low" => "-1", "high" => "1", "levels" => String[]),
                        Dict("name" => "X2", "kind" => "categorical", "levels" => String["L1", "L2", "L3"])],
                        "responses" => Any[Dict("name" => "Y", "goal" => "maximize", "lower" => "", "upper" => "", "importance" => "")]),
                    Dict{String,Any}("op" => "save", "path" => joinpath(directory, "filter.qf")),
                    Dict{String,Any}("op" => "open", "path" => joinpath(directory, "filter.qf")),
                    # Actual native persistence supplies JSON.Object terms
                    # and Vector{Any} values, unlike in-memory dictionaries.
                    Dict{String,Any}("op" => "data_filter", "action" => "read"),
                    Dict{String,Any}("op" => "data_filter", "action" => "apply", "restore" => true),
                    Dict{String,Any}("op" => "data_filter", "action" => "close"),
                )
                    request["op"] in ("column_width_values", "table_filter", "data_filter", "row_editor") &&
                        (request["table_generation"] = UInt64(QingFeng._DESKTOP_TABLE_GENERATION[]))
                    response = QingFeng.desktop_dispatch(QingFeng._desktop_native(request))
                    response["ok"] || error(response["error"])
                end
                _report_cache_launches()
            end
        finally
            if saved_config_home === nothing
                pop!(ENV, "XDG_CONFIG_HOME", nothing)
            else
                ENV["XDG_CONFIG_HOME"] = saved_config_home
            end
            QingFeng.SESSION[] = saved_session
            QingFeng.LAST_REPORT[] = saved_report
            QingFeng._DESKTOP_PLOT_REPORT[] = saved_plot_report
            QingFeng._DESKTOP_PLOT_PATHS[] = saved_plot_paths
            QingFeng._DESKTOP_PLOT_ERROR[] = saved_plot_error
            QingFeng._DESKTOP_TABLE_IDENTITY[] = saved_identity
            QingFeng._DESKTOP_TABLE_GENERATION[] = saved_generation
            QingFeng._DESKTOP_OFFSET[] = saved_offset
            QingFeng._DESKTOP_LIMIT[] = saved_limit
            QingFeng._DESKTOP_DATA_FILTER_SESSION[] = saved_filter
            empty!(QingFeng._OPTIONAL_MODULES)
            merge!(QingFeng._OPTIONAL_MODULES, saved_modules)
            rm(directory; recursive = true, force = true)
        end
    end
end

