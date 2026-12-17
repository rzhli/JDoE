module QFExcelExt

using QingFeng, QFConnectors, QFCore, QFData
using PrecompileTools: @setup_workload, @compile_workload

# This extension is loaded only when connectors are requested. Capture the
# native desktop request types without loading Excel/database packages on Home.
# Workloads run only when building the cache, never in a live user's session.
@setup_workload begin
    let directory = mktempdir(),
        saved_session = isassigned(QingFeng.SESSION) ? QingFeng.SESSION[] : Session(),
        saved_source = QingFeng._DESKTOP_EXCEL_SOURCE[],
        saved_preview = QingFeng._DESKTOP_EXCEL_PREVIEW[],
        saved_report = QingFeng.LAST_REPORT[],
        saved_plot_report = QingFeng._DESKTOP_PLOT_REPORT[],
        saved_plot_paths = QingFeng._DESKTOP_PLOT_PATHS[],
        saved_plot_error = QingFeng._DESKTOP_PLOT_ERROR[],
        saved_identity = QingFeng._DESKTOP_TABLE_IDENTITY[],
        saved_generation = QingFeng._DESKTOP_TABLE_GENERATION[],
        saved_offset = QingFeng._DESKTOP_OFFSET[],
        saved_limit = QingFeng._DESKTOP_LIMIT[],
        saved_modules = copy(QingFeng._OPTIONAL_MODULES)
        try
            path = joinpath(directory, "preview.xlsx")
            write_excel(DataTable("Preview"; columns=[
                Column("Group", ["Batch A", "Validation"]),
                Column("Response", Union{Missing,Float64}[1.25, missing]),
                Column("Factor", [-1.0, 1.0]),
            ]), path)
            QingFeng.SESSION[] = Session()
            withenv("XDG_CONFIG_HOME"=>directory) do
                @compile_workload begin
                    # The connector methods invalidate compiled cell entry and
                    # column statistics. Compile them again here, with those
                    # methods present, so a session that loads the connectors
                    # (first Excel/database use, or the background preload)
                    # does not pause on its next edit.
                    for edit in (
                        Dict{String,Any}("op"=>"new"),
                        Dict{String,Any}("op"=>"set_cell", "row"=>1, "column"=>"Column 1", "value"=>"12.5", "grow"=>true),
                        Dict{String,Any}("op"=>"set_cell", "row"=>1, "column"=>"Column 1", "value"=>"13.5"),
                        Dict{String,Any}("op"=>"column_stats", "column"=>"Column 1"),
                        Dict{String,Any}("op"=>"close"),
                    )
                        result = QingFeng.desktop_dispatch(QingFeng._desktop_native(edit))
                        result["ok"] || error(result["error"])
                    end
                    request = Dict{String,Any}("op"=>"excel_import_source", "path"=>path,
                        "table_generation"=>QingFeng._DESKTOP_TABLE_GENERATION[])
                    result = QingFeng.desktop_dispatch(QingFeng._desktop_native(request))
                    result["ok"] || error(result["error"])
                    request["op"] = "excel_import_preview"
                    request["sheet"] = "Preview"
                    request["revision"] = 1
                    request["show_all_rows"] = true
                    request["settings"] = Dict{String,Any}(
                        "headers"=>true, "header_start"=>1, "header_rows"=>1,
                        "data_start"=>2, "data_column"=>1, "data_end"=>0, "column_end"=>0,
                        "replicate_merged"=>true, "skip_hidden_rows"=>true,
                        "skip_hidden_columns"=>true, "suppress_empty_columns"=>true)
                    for suppress in (true, false, true)
                        request["settings"]["suppress_empty_columns"] = suppress
                        result = QingFeng.desktop_dispatch(QingFeng._desktop_native(request))
                        result["ok"] || error(result["error"])
                    end
                end
            end
        finally
            QingFeng.SESSION[] = saved_session
            QingFeng._DESKTOP_EXCEL_SOURCE[] = saved_source
            QingFeng._DESKTOP_EXCEL_PREVIEW[] = saved_preview
            QingFeng.LAST_REPORT[] = saved_report
            QingFeng._DESKTOP_PLOT_REPORT[] = saved_plot_report
            QingFeng._DESKTOP_PLOT_PATHS[] = saved_plot_paths
            QingFeng._DESKTOP_PLOT_ERROR[] = saved_plot_error
            QingFeng._DESKTOP_TABLE_IDENTITY[] = saved_identity
            QingFeng._DESKTOP_TABLE_GENERATION[] = saved_generation
            QingFeng._DESKTOP_OFFSET[] = saved_offset
            QingFeng._DESKTOP_LIMIT[] = saved_limit
            empty!(QingFeng._OPTIONAL_MODULES)
            merge!(QingFeng._OPTIONAL_MODULES, saved_modules)
            rm(directory; recursive=true, force=true)
        end
    end
end

end
