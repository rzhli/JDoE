using Test, QingFeng, QFCore, QFData

restore_dispatch(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k, v) in kwargs)...)))

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "saved Custom Design dialog restores without replaying its script" begin
        factors = [Dict("name" => "Temperature", "kind" => "continuous", "low" => "-1", "high" => "1", "units" => "°C")]
        responses = [Dict("name" => "Yield", "goal" => "maximize", "lower" => "0", "upper" => "100",
            "importance" => "2", "detection_lower" => "0.1", "detection_upper" => "99.9", "units" => "%")]
        preview = restore_dispatch("custom_design_preview"; factors, responses, terms = [[0], [1]],
            alias_terms = [[2]], runs = 4, starts = 2, seed = 719, criterion = "d",
            coefficient = "2", rmse = "1.5", alpha = "0.1")
        @test preview["ok"]
        @test restore_dispatch("custom_design_table"; preview_id = preview["data"]["preview_id"],
            run_order = "sort_right_to_left", save_x = true, include_order = true)["ok"]
        path = joinpath(mktempdir(), "saved custom design.qf")
        @test restore_dispatch("save"; path)["ok"]
        @test restore_dispatch("open"; path)["ok"]
        @test restore_dispatch("set_cell"; row = 1, column = "Yield", value = "42")["ok"]
        @test restore_dispatch("select_row_range"; first = 2, last = 3)["ok"]
        report = AnalysisReport(:Distribution, Dict(), OutlineNode("Existing report", [TextNode("Keep this report.")]))
        QingFeng.LAST_REPORT[] = report
        before = restore_dispatch("refresh")["snapshot"]
        session = QingFeng.SESSION[]
        table = session.table
        definition = deepcopy(table.metadata["custom_design_spec"])
        output = deepcopy(table.metadata["custom_design_output"])
        scripts = deepcopy(table.table_scripts)
        log = copy(session.script)
        saved_preview = QingFeng._DESKTOP_DESIGN[]
        preview_id = QingFeng._DESKTOP_DESIGN_ID[]
        for op in ("custom_design_restore", "run_table_script")
            result = restore_dispatch(op; name = "DOE Dialog")
            @test result["ok"]
            @test result["data"]["dialog"] == "custom_design"
            @test result["data"]["definition"] == definition
            @test result["data"]["output"] == output
            @test result["data"]["specification"]["parameters"] == 2
            @test result["data"]["specification"]["minimum_runs"] == 2
            @test result["snapshot"] == before
            @test QingFeng.SESSION[] === session && session.table === table
            @test session.source == path && session.script == log
            @test table.table_scripts == scripts
            @test column(table, "Yield").data[1] == 42
            @test selected_rows(table) == [2, 3]
            @test QingFeng.LAST_REPORT[] === report
            @test QingFeng._DESKTOP_DESIGN[] === saved_preview
            @test QingFeng._DESKTOP_DESIGN_ID[] == preview_id
        end

        # The returned definition is detached from the document metadata.
        restored = QingFeng._desktop_restore_custom_design(table)
        restored["definition"]["factors"][1]["name"] = "Changed in editor"
        restored["output"]["save_x"] = false
        @test table.metadata["custom_design_spec"] == definition
        @test table.metadata["custom_design_output"] == output

        for invalid in ("broken", Dict("run_order" => "invalid"), Dict("save_x" => "yes"))
            table.metadata["custom_design_output"] = invalid
            failed = restore_dispatch("run_table_script"; name = "DOE Dialog")
            @test !failed["ok"]
            @test failed["data"]["dialog"] == "custom_design"
            @test session.table === table && session.script == log
            @test QingFeng.LAST_REPORT[] === report
            @test QingFeng._DESKTOP_DESIGN[] === saved_preview
        end
        table.metadata["custom_design_output"] = output
        table.metadata["custom_design_spec"] = Dict("factors" => [])
        @test !restore_dispatch("custom_design_restore")["ok"]
        table.metadata["custom_design_spec"] = definition
        delete!(table.metadata, "custom_design_output")
        @test isempty(restore_dispatch("custom_design_restore")["data"]["output"])
        table.metadata["custom_design_output"] = output

        # An inherited Custom Design definition must not capture other DOE dialogs.
        table.table_scripts = [TableScript("DOE Dialog", ":Yield[1] = 73;"), TableScript("Model", ":Yield[1] = 19;")]
        for key in ("easy_doe_spec", "augment_design_spec", "augmentation", "definitive_screening_spec")
            table.metadata[key] = Dict()
            @test !restore_dispatch("custom_design_restore")["ok"]
            result = restore_dispatch("run_table_script"; name = "DOE Dialog")
            @test result["ok"] && !haskey(result, "data")
            @test column(table, "Yield").data[1] == 73
            delete!(table.metadata, key)
        end
        @test restore_dispatch("run_table_script"; name = "Model")["ok"]
        @test column(table, "Yield").data[1] == 19
        @test !restore_dispatch("run_table_script"; name = "Missing")["ok"]
        delete!(table.metadata, "custom_design_spec")
        @test restore_dispatch("run_table_script"; name = "DOE Dialog")["ok"]
        @test column(table, "Yield").data[1] == 73
        @test restore_dispatch("close")["ok"]
        @test !restore_dispatch("custom_design_restore")["ok"]
    end
end
