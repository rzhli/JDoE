using Test, QingFeng, QFCore, QFData, QFStats

row_filter_dispatch(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k, v) in kwargs)...)))

@testset "regression models honor exclusions without changing source data" begin
    table = DataTable("row identity"; columns = [
        Column("x", collect(1.0:8.0)),
        Column("y", Union{Missing,Float64}[2, 900, 7, missing, 9, 13, -500, 15]),
    ])
    exclude!(table, [2, 7])
    hide!(table, [1, 5])
    set_selected!(table, [6])
    values = copy(table["y"])
    states = copy(table.row_states)
    fit = fit_model(table, "y", ["x"])
    expected = fit_model(subset_table(table; rows = [1, 3, 5, 6, 8]), "y", ["x"])
    @test fit.rows == [1, 3, 5, 6, 8]
    @test fit.n == 5 && fit.df_error == 3
    @test fit.estimate ≈ expected.estimate
    @test fit.stderr ≈ expected.stderr
    @test fit.press ≈ expected.press
    @test isequal(table["y"], values) && table.row_states == states
    predicted = predict(fit, table)
    @test length(predicted) == 8 && all(isfinite, predicted)
    glm = fit_glm(table, "y", ["x"])
    @test glm.rows == fit.rows
    @test glm.estimate ≈ fit.estimate
    exclude!(table, collect(1:8))
    error = try
        fit_model(table, "y", ["x"])
    catch err
        err
    end
    @test error isa ArgumentError
    @test occursin("non-excluded rows, got 0", sprint(showerror, error))

    binary = DataTable("logistic"; columns = [
        Column("x", repeat([-2., -1, 0, 1, 2, 3], 2)),
        Column("response", ["yes", "no", "no", "yes", "no", "yes", "no", "yes", "yes", "no", "yes", "no"]),
    ])
    exclude!(binary, [2, 7])
    hide!(binary, [1])
    keep = [1, 3, 4, 5, 6, 8, 9, 10, 11, 12]
    logistic = fit_logistic(binary, "response", ["x"])
    direct = fit_logistic(subset_table(binary; rows = keep), "response", ["x"])
    @test logistic.rows == keep
    @test getfield.(logistic.parameters, :estimate) ≈ getfield.(direct.parameters, :estimate)
end
flush(stdout)

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "typed row filters validate and apply atomically" begin
        table = DataTable("filter cases"; columns = [
            Column("Text", Union{Missing,String}["Validation", "Model building", " Validation", "validation", "", missing]),
            Column("Value", Union{Missing,Float64}[1, 2, 3, 4, 5, missing]),
            Column("Exact integer", Int64[9007199254740992, 9007199254740993, 2, 3, 4, 5]),
        ])
        QingFeng.SESSION[] = Session(table, "unchanged source", ["unchanged script"])
        QingFeng._desktop_clear_report!()
        report = AnalysisReport(:Distribution, Dict(), OutlineNode("Existing report", [TextNode("Keep until exclusions change.")]))
        QingFeng.LAST_REPORT[] = report
        before = row_filter_dispatch("refresh")["snapshot"]
        preview = row_filter_dispatch("row_filter_preview"; column = "Text", comparison = "eq", value = "Validation")
        @test preview["ok"]
        @test preview["data"]["matched_count"] == 1
        @test preview["data"]["matching_rows"] == [1]
        @test preview["snapshot"] == before
        @test QingFeng.LAST_REPORT[] === report
        @test row_filter_dispatch("row_filter_preview"; column = "Text", comparison = "eq", value = "Validation",
            table_generation = before["table_generation"])["ok"]
        stale = row_filter_dispatch("row_filter_apply"; column = "Text", comparison = "eq", value = "Validation", action = "exclude",
            table_generation = before["table_generation"] - 1)
        @test !stale["ok"] && isempty(excluded_rows(table)) && QingFeng.LAST_REPORT[] === report
        @test occursin("table has changed", stale["error"])
        exact = row_filter_dispatch("row_filter_preview"; column = "Exact integer", comparison = "eq", value = "9007199254740993")
        @test exact["ok"] && exact["data"]["matching_rows"] == [2]
        for (comparison, value, rows) in [
            ("eq", "Validation", [1]), ("ne", "Validation", [2, 3, 4, 5]),
            ("contains", "Validation", [1, 3]), ("eq", " Validation", [3]),
            ("eq", "", [5]), ("is_missing", nothing, [6]), ("not_missing", nothing, collect(1:5)),
        ]
            result = row_filter_dispatch("row_filter_preview"; column = "Text", comparison, value)
            @test result["ok"]
            @test result["data"]["matching_rows"] == rows
        end
        for (comparison, rows) in [("eq", [3]), ("ne", [1, 2, 4, 5]), ("lt", [1, 2]),
                                  ("le", [1, 2, 3]), ("gt", [4, 5]), ("ge", [3, 4, 5])]
            result = row_filter_dispatch("row_filter_preview"; column = "Value", comparison, value = "3")
            @test result["ok"]
            @test result["data"]["matching_rows"] == rows
        end
        original = copy(table.row_states)
        for request in [
            (;column = "Missing", comparison = "eq", value = "x", action = "exclude"),
            (;column = "Text", comparison = "bad", value = "x", action = "exclude"),
            (;column = "Text", comparison = "lt", value = "x", action = "exclude"),
            (;column = "Text", comparison = "eq", value = 1, action = "exclude"),
            (;column = "Value", comparison = "eq", value = "Inf", action = "exclude"),
            (;column = "Value", comparison = "eq", value = true, action = "exclude"),
            (;column = "Value", comparison = "contains", value = "1", action = "exclude"),
            (;column = "Text", comparison = "eq", value = "Validation", action = "delete"),
        ]
            @test !row_filter_dispatch("row_filter_apply"; request...)["ok"]
            @test table.row_states == original && QingFeng.LAST_REPORT[] === report
        end
        @test row_filter_dispatch("row_filter_apply"; column = "Text", comparison = "eq", value = "Model building", action = "select")["ok"]
        @test selected_rows(table) == [2] && QingFeng.LAST_REPORT[] === report
        unmatched = row_filter_dispatch("row_filter_apply"; column = "Text", comparison = "eq", value = "absent", action = "exclude")
        @test unmatched["ok"] && unmatched["data"]["changed_count"] == 0
        @test isempty(excluded_rows(table)) && QingFeng.LAST_REPORT[] === report
        @test row_filter_dispatch("row_filter_apply"; column = "Text", comparison = "eq", value = "absent", action = "select")["ok"]
        @test isempty(selected_rows(table)) && isempty(excluded_rows(table))
        applied = row_filter_dispatch("row_filter_apply"; column = "Text", comparison = "eq", value = "Validation", action = "exclude")
        @test applied["ok"] && applied["data"]["changed_count"] == 1
        @test excluded_rows(table) == [1] && QingFeng.LAST_REPORT[] === nothing
        QingFeng.LAST_REPORT[] = report
        repeated = row_filter_dispatch("row_filter_apply"; column = "Text", comparison = "eq", value = "Validation", action = "exclude")
        @test repeated["ok"] && repeated["data"]["changed_count"] == 0
        @test QingFeng.LAST_REPORT[] === report
        cleared = row_filter_dispatch("row_filter_apply"; column = "Text", comparison = "eq", value = "Validation", action = "unexclude")
        @test cleared["ok"] && cleared["data"]["changed_count"] == 1
        @test isempty(excluded_rows(table))
        @test QingFeng.SESSION[].source == "unchanged source" && QingFeng.SESSION[].script == ["unchanged script"]
        @test QingFeng.SESSION[].table === table && n_rows(table) == 6
    end
    flush(stdout)

    @testset "JMP validation rows remain saved while fitting the 74 training rows" begin
        fixture = joinpath(@__DIR__, "..", "packages", "QFData", "test", "fixtures", "jmp_format7_subset.jmp")
        @test row_filter_dispatch("open"; path = fixture)["ok"]
        table = QingFeng.SESSION[].table
        data = [copy(c.data) for c in table.columns]
        metadata = deepcopy(table.metadata)
        preview = row_filter_dispatch("row_filter_preview"; column = "Type", comparison = "eq", value = "Validation")
        @test preview["ok"] && preview["data"]["matched_count"] == 4
        @test preview["data"]["matching_rows"] == collect(75:78)
        matched = row_filter_dispatch("row_filter_apply"; column = "Type", comparison = "eq", value = "Validation", action = "exclude")
        @test matched["ok"] && matched["data"]["excluded_matches"] == 4
        @test n_rows(table) == 78 && excluded_rows(table) == collect(75:78)
        # This fit checks training-row membership, not a model from the paper.
        fit = fit_model(table, "T1", ["Block"])
        @test fit.n == 74 && fit.rows == collect(1:74)
        @test !any(occursin("Validation"), fit.terms)
        # Exercise the generic launch/role path without rendering Makie report images.
        @test QingFeng._desktop_launch(Dict("platform" => "FitModel", "roles" => Dict("y" => ["T1"], "x" => ["Block"]))) == "Completed Fit Model."
        @test occursin("74", render_text(QingFeng.LAST_REPORT[]))
        QingFeng._desktop_clear_report!()
        @test all(isequal(c.data, old) for (c, old) in zip(table.columns, data))
        @test table.metadata == metadata
        path = joinpath(mktempdir(), "validation held out.qf")
        @test row_filter_dispatch("save"; path)["ok"]
        @test row_filter_dispatch("open"; path)["ok"]
        reopened = QingFeng.SESSION[].table
        @test n_rows(reopened) == 78 && excluded_rows(reopened) == collect(75:78)
        @test all(isequal(c.data, old) for (c, old) in zip(reopened.columns, data))
        @test reopened.metadata == metadata
        many = row_filter_dispatch("row_filter_preview"; column = "Type", comparison = "eq", value = "Model building")
        @test many["data"]["matched_count"] == 74 && many["data"]["truncated"]
        @test many["data"]["matching_rows"] == collect(1:20)
        stale = row_filter_dispatch("row_filter_apply"; column = "Type", comparison = "eq", value = "Model building", action = "exclude",
            table_generation = matched["snapshot"]["table_generation"])
        @test !stale["ok"] && excluded_rows(reopened) == collect(75:78)
    end
    flush(stdout)
end

if haskey(ENV, "QF_JMP_CASE_PATH")
    @testset "original paper table: exact validation holdout and Titer training rows" begin
        table = read_jmp(ENV["QF_JMP_CASE_PATH"])
        original = copy(table["Titer"])
        QingFeng.SESSION[] = Session(table, "original case", String[])
        result = row_filter_dispatch("row_filter_apply"; column = "Type", comparison = "eq", value = "Validation", action = "exclude")
        @test result["ok"] && result["data"]["matched_count"] == 4
        fit = fit_model(table, "Titer", ["T1", "Block"])
        @test fit.n == 74
        @test all(table["Type"][i] == "Model building" for i in fit.rows)
        @test n_rows(table) == 78 && isequal(table["Titer"], original)
    end
end
