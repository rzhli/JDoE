using Test, QingFeng, QFCore, QFData, QFStats

data_filter_dispatch(op; kwargs...) = QingFeng.desktop_dispatch(QingFeng._desktop_native(
    Dict{String,Any}("op" => op, (String(k) => v for (k, v) in kwargs)...)))

function data_filter_setup(table)
    QingFeng.SESSION[] = Session(table, "data filter source", ["unchanged script"])
    QingFeng._desktop_clear_report!()
    return data_filter_dispatch("refresh")["snapshot"]["table_generation"]
end

function data_filter_report!()
    report = AnalysisReport(:Distribution, Dict(), OutlineNode("Existing report", [TextNode("Keep until model rows change.")]))
    QingFeng.LAST_REPORT[] = report
    QingFeng._DESKTOP_PLOT_REPORT[] = report
    return report
end

data_filter_term(name, values; search = "") = Dict("column" => name, "values" => values, "search" => search)

# Saved terms also carry their filter-group number.
data_filter_plain(terms) = [Dict(k => v for (k, v) in term if k != "group") for term in terms]

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "global Data Filter modes change only their row-state flags" begin
        table = DataTable("filter modes"; columns = [
            Column("Text", Union{Missing,String}["A", "B", "A", "B", "", missing]),
            Column("x", collect(1.0:6.0)),
        ])
        table.row_states.selected[3] = true
        table.row_states.excluded[2] = true
        table.row_states.hidden[4] = true
        table.row_states.labeled[1] = true
        table.row_states.color[2] = 7
        table.row_states.marker[3] = 9
        generation = data_filter_setup(table)
        report = data_filter_report!()
        original = copy(table.row_states)
        data = [copy(c.data) for c in table.columns]
        call(; kwargs...) = data_filter_dispatch("data_filter"; table_generation = generation, kwargs...)
        initial = call()
        @test initial["ok"] && !haskey(initial, "snapshot")
        @test initial["data"]["config"] == QingFeng._desktop_data_filter_defaults()
        @test initial["data"]["matched_count"] == 6 && !initial["data"]["active"]
        @test initial["data"]["changed_count"] == 0 && !initial["data"]["metadata_changed"]
        @test table.row_states == original && !haskey(table.metadata, "desktop_data_filter")
        @test data_filter_dispatch("refresh")["snapshot"]["data_filter"] === nothing

        a = [data_filter_term("Text", ["v:A"])]
        b = [data_filter_term("Text", ["v:B"])]
        preview = call(; terms = a, include = true, restore = true)
        @test preview["data"]["matching_rows"] == [1, 3]
        @test table.row_states == original && QingFeng.LAST_REPORT[] === report
        @test QingFeng._DESKTOP_DATA_FILTER_SESSION[] === nothing
        selected = call(; action = "apply", terms = a)
        @test selected["ok"] && selected["data"]["changed_count"] == 1
        @test selected_rows(table) == [1, 3] && hidden_rows(table) == [4] && excluded_rows(table) == [2]
        @test !selected["data"]["model_changed"] && selected["data"]["metadata_changed"]
        @test QingFeng.LAST_REPORT[] === report

        shown = call(; action = "apply", terms = b, select = false, show = true)
        @test shown["ok"] && !shown["data"]["model_changed"]
        @test selected_rows(table) == [1, 3] && hidden_rows(table) == [1, 3, 5, 6] && excluded_rows(table) == [2]
        @test shown["snapshot"]["page"]["total"] == 6 && length(shown["snapshot"]["page"]["rows"]) == 6
        @test QingFeng.LAST_REPORT[] === report

        included = call(; action = "apply", terms = a, select = false, show = false, include = true)
        @test included["ok"] && included["data"]["model_changed"] && included["data"]["changed_count"] == 3
        @test selected_rows(table) == [1, 3] && hidden_rows(table) == [1, 3, 5, 6]
        @test excluded_rows(table) == [2, 4, 5, 6] && QingFeng.LAST_REPORT[] === nothing
        report = data_filter_report!()
        repeated = call(; action = "apply")
        @test repeated["data"]["changed_count"] == 0 && !repeated["data"]["metadata_changed"]
        @test !repeated["data"]["model_changed"] && QingFeng.LAST_REPORT[] === report
        disabled = call(; action = "apply", terms = b, include = false)
        @test disabled["data"]["changed_count"] == 0 && disabled["data"]["metadata_changed"]
        @test excluded_rows(table) == [2, 4, 5, 6] && QingFeng.LAST_REPORT[] === report
        @test table.row_states.labeled == original.labeled
        @test table.row_states.color == original.color && table.row_states.marker == original.marker
        @test all(isequal(c.data, old) for (c, old) in zip(table.columns, data))
        @test QingFeng.SESSION[].source == "data filter source" && QingFeng.SESSION[].script == ["unchanged script"]

        cleared = call(; action = "apply", terms = [data_filter_term("Text", String[])],
            select = true, show = true, include = true, invert = true)
        @test cleared["ok"] && !cleared["data"]["active"] && cleared["data"]["matched_count"] == 6
        @test isempty(selected_rows(table)) && isempty(hidden_rows(table)) && isempty(excluded_rows(table))
        @test QingFeng.LAST_REPORT[] === nothing
        @test table.row_states.labeled == original.labeled && table.row_states.color == original.color
    end
    flush(stdout)

    @testset "Data Filter previews, missing values, combinations and atomic validation" begin
        table = DataTable("conditions"; columns = [
            Column("Text", Union{Missing,String}["A", "B", "A", "B", "", missing]),
            Column("x", collect(1.0:6.0)),
        ])
        generation = data_filter_setup(table)
        report = data_filter_report!()
        call(; kwargs...) = data_filter_dispatch("data_filter"; table_generation = generation, kwargs...)
        terms = [data_filter_term("Text", ["v:A"]), data_filter_term("x", ["v:2.0"])]
        @test call(; terms)["data"]["matching_rows"] == Int[]
        @test call(; terms, join = "or")["data"]["matching_rows"] == [1, 2, 3]
        @test call(; terms, join = "or", invert = true)["data"]["matching_rows"] == [4, 5, 6]
        for (key, expected) in [("m:", [6]), ("v:", [5]), ("v:Absent", Int[])]
            result = call(; terms = [data_filter_term("Text", [key])])
            @test result["ok"] && result["data"]["matching_rows"] == expected
        end
        searched = call(; terms = [data_filter_term("Text", ["m:"]; search = "A")])
        @test Set(l["key"] for l in searched["data"]["groups"][1]["levels"]) == Set(["v:A", "m:"])
        @test searched["data"]["config"]["terms"][1]["search"] == "A"
        levels = call(; terms = [data_filter_term("Text", String[])])["data"]["groups"][1]["levels"]
        @test only(filter(l -> l["key"] == "m:", levels))["missing"]
        @test !only(filter(l -> l["key"] == "v:", levels))["missing"]
        @test table.row_states == RowStates(6) && isempty(table.metadata) && QingFeng.LAST_REPORT[] === report

        base = Dict{String,Any}("op" => "data_filter", "action" => "apply", "table_generation" => generation,
            "terms" => [data_filter_term("Text", ["v:A"])], "include" => true, "restore" => true)
        for bad in [
            Dict("action" => "delete"), Dict("join" => "xor"), Dict("invert" => 1), Dict("select" => "true"),
            Dict("show" => 0), Dict("include" => 1), Dict("restore" => "yes"), Dict("terms" => "Text"),
            Dict("terms" => [1]), Dict("terms" => [data_filter_term("absent", ["v:A"])]),
            Dict("terms" => [data_filter_term("Text", ["A"])]),
            Dict("terms" => [data_filter_term("Text", ["v:A", "v:A"])]),
            Dict("terms" => [data_filter_term("Text", ["v:A"]), data_filter_term("Text", ["v:B"])]),
            Dict("terms" => [data_filter_term("Text", ["v:A"]; search = 1)]),
            Dict("table_generation" => generation - 1), Dict("table_generation" => true),
        ]
            result = QingFeng.desktop_dispatch(QingFeng._desktop_native(merge(base, bad)))
            @test !result["ok"]
            @test table.row_states == RowStates(6) && isempty(table.metadata)
            @test QingFeng.LAST_REPORT[] === report && QingFeng._DESKTOP_DATA_FILTER_SESSION[] === nothing
        end
        @test !data_filter_dispatch("data_filter"; action = "apply", terms)["ok"]
    end
    flush(stdout)

    @testset "Data Filter settings and 74 training rows survive native save and reopen" begin
        fixture = joinpath(@__DIR__, "..", "packages", "QFData", "test", "fixtures", "jmp_format7_subset.jmp")
        @test data_filter_dispatch("open"; path = fixture)["ok"]
        table = QingFeng.SESSION[].table
        generation = QingFeng._DESKTOP_TABLE_GENERATION[]
        source_data = [copy(c.data) for c in table.columns]
        terms = [data_filter_term("Block", ["v:0", "v:1", "v:2"]; search = "val")]
        filtered = data_filter_dispatch("data_filter"; action = "apply", table_generation = generation,
            terms, select = true, show = true, include = true, restore = true)
        @test filtered["ok"] && filtered["data"]["matched_count"] == 74
        @test filtered["data"]["matching_rows"] == collect(1:20) && filtered["data"]["truncated"]
        @test n_rows(table) == 78 && selected_rows(table) == collect(1:74)
        @test hidden_rows(table) == collect(75:78) && excluded_rows(table) == collect(75:78)
        fit = fit_model(table, "T1", ["Block"])
        @test fit.n == 74 && fit.rows == collect(1:74)
        @test all(isequal(c.data, old) for (c, old) in zip(table.columns, source_data))
        # The independent table view does not replace or reapply global criteria.
        view = data_filter_dispatch("table_filter"; table_generation = generation,
            terms = [data_filter_term("Block", ["v:Validation"])])
        @test view["data"]["row_ids"] == collect(75:78)
        @test selected_rows(table) == collect(1:74) && excluded_rows(table) == collect(75:78)
        # Deliberately make saved states differ from the controls. Reopening must
        # preserve these states, not silently replay the persisted filter.
        table.row_states.excluded[1] = true
        states = copy(table.row_states)
        settings = deepcopy(table.metadata["desktop_data_filter"])
        path = joinpath(mktempdir(), "global data filter.qf")
        @test data_filter_dispatch("save"; path)["ok"]
        opened = data_filter_dispatch("open"; path)
        @test opened["ok"] && data_filter_plain(opened["snapshot"]["data_filter"]["terms"]) == terms
        @test !opened["snapshot"]["data_filter"]["restore"]
        reopened = QingFeng.SESSION[].table
        @test reopened.row_states == states && reopened.metadata["desktop_data_filter"] == settings
        @test all(isequal(c.data, old) for (c, old) in zip(reopened.columns, source_data))
        report = data_filter_report!()
        fresh_generation = opened["snapshot"]["table_generation"]
        readback = data_filter_dispatch("data_filter"; table_generation = fresh_generation)
        @test data_filter_plain(readback["data"]["config"]["terms"]) == terms && !readback["data"]["config"]["restore"]
        @test reopened.row_states == states && QingFeng.LAST_REPORT[] === report
        stale = data_filter_dispatch("data_filter"; action = "close", table_generation = generation, restore = true)
        @test !stale["ok"] && reopened.row_states == states && QingFeng.LAST_REPORT[] === report
        closed = data_filter_dispatch("data_filter"; action = "close", table_generation = fresh_generation)
        @test closed["data"]["closed"] && closed["data"]["changed_count"] == 0
        @test reopened.row_states == states && reopened.metadata["desktop_data_filter"] == settings
    end
    flush(stdout)

    @testset "Data Filter can reopen and close after a filtered column is renamed or removed" begin
        for edit in (:rename, :remove), restore in (false, true)
            table = DataTable("edited schema"; columns = [
                Column("x", [1, 2, 3, 4]), Column("keep", ["A", "A", "B", "B"])])
            generation = data_filter_setup(table)
            terms = [data_filter_term("x", ["v:1"]), data_filter_term("keep", ["v:A"])]
            applied = data_filter_dispatch("data_filter"; action = "apply", table_generation = generation,
                terms, include = true, restore)
            @test applied["ok"] && excluded_rows(table) == [2, 3, 4]
            edited = edit == :rename ? data_filter_dispatch("rename_column"; old = "x", new = "renamed") :
                data_filter_dispatch("delete_columns"; columns = ["x"])
            @test edited["ok"]
            report = data_filter_report!()
            states = copy(table.row_states)
            metadata = deepcopy(table.metadata)
            call(; kwargs...) = data_filter_dispatch("data_filter"; table_generation = generation, kwargs...)
            reopened = call()
            @test reopened["ok"] && data_filter_plain(reopened["data"]["config"]["terms"]) == terms[2:2]
            @test reopened["data"]["matched_count"] == 2 && reopened["data"]["changed_count"] == 0
            @test table.row_states == states && table.metadata == metadata && QingFeng.LAST_REPORT[] === report
            explicit = call(; terms)
            @test !explicit["ok"] && occursin("No column named 'x'", explicit["error"])
            if restore
                guarded = call(; action = "close")
                @test !guarded["ok"] && occursin("restore disabled", guarded["error"])
                @test QingFeng._DESKTOP_DATA_FILTER_SESSION[] !== nothing
            end
            closed = call(; action = "close", restore = false)
            @test closed["ok"] && closed["data"]["closed"] && closed["data"]["changed_count"] == 0
            @test table.row_states == states && table.metadata == metadata && QingFeng.LAST_REPORT[] === report
            @test data_filter_plain(call()["data"]["config"]["terms"]) == terms[2:2]

            # Persisted old names must also be harmless when opening a native
            # file: retain the saved states, return only usable filter controls.
            path = joinpath(mktempdir(), "edited filter columns.qf")
            @test data_filter_dispatch("save"; path)["ok"]
            @test data_filter_dispatch("open"; path)["ok"]
            generation = QingFeng._DESKTOP_TABLE_GENERATION[]
            loaded = QingFeng.SESSION[].table
            reopened = call()
            @test reopened["ok"] && data_filter_plain(reopened["data"]["config"]["terms"]) == terms[2:2]
            @test !reopened["data"]["config"]["restore"] && loaded.row_states == states
            @test loaded.metadata == metadata
        end
    end
    flush(stdout)

    @testset "table identity replacement releases the previous Data Filter session" begin
        old = DataTable("old table"; columns = [Column("x", [1, 2, 3])])
        generation = data_filter_setup(old)
        @test data_filter_dispatch("data_filter"; action = "apply", table_generation = generation,
            terms = [data_filter_term("x", ["v:1"])], include = true, restore = true)["ok"]
        @test QingFeng._DESKTOP_DATA_FILTER_SESSION[].table === old
        @test QingFeng._DESKTOP_DATA_FILTER_SESSION[].baseline !== nothing
        replacement = DataTable("replacement"; columns = [Column("x", [1, 2, 3])],
            metadata = deepcopy(old.metadata))
        replacement.row_states.selected[3] = true
        states = copy(replacement.row_states)
        QingFeng.SESSION[] = Session(replacement, "replacement", String[])
        snapshot = QingFeng._desktop_snapshot()
        @test snapshot["table_generation"] == generation + 1
        @test QingFeng._DESKTOP_TABLE_IDENTITY[] === replacement
        @test QingFeng._DESKTOP_DATA_FILTER_SESSION[] === nothing
        @test !snapshot["data_filter"]["restore"] && replacement.row_states == states
        closed = data_filter_dispatch("data_filter"; action = "close",
            table_generation = snapshot["table_generation"], restore = true)
        @test closed["ok"] && closed["data"]["changed_count"] == 0
        @test replacement.row_states == states
    end
    flush(stdout)

    @testset "Data Filter close restores only a valid in-memory baseline" begin
        table = DataTable("restore"; columns = [Column("x", [1, 2, 3, 4])])
        table.row_states.selected[2] = true
        table.row_states.excluded[3] = true
        table.row_states.hidden[4] = true
        table.row_states.labeled[1] = true
        table.row_states.color[2] = 5
        table.row_states.marker[3] = 6
        generation = data_filter_setup(table)
        call(; kwargs...) = data_filter_dispatch("data_filter"; table_generation = generation, kwargs...)
        first = [data_filter_term("x", ["v:1", "v:2"])]
        @test call(; action = "apply", terms = first)["ok"]
        # Enabling restore captures the state at that moment, not the state at
        # first open or the state after applying this next condition.
        baseline = copy(table.row_states)
        @test call(; action = "apply", terms = [data_filter_term("x", ["v:4"])],
            show = true, include = true, restore = true)["ok"]
        @test call(; action = "apply", terms = first)["ok"]
        table.row_states.labeled[2] = true
        table.row_states.color[2] = 8
        table.row_states.marker[3] = 9
        report = data_filter_report!()
        settings = deepcopy(table.metadata["desktop_data_filter"])
        restored = call(; action = "close")
        @test restored["ok"] && restored["data"]["closed"] && restored["data"]["model_changed"]
        @test table.row_states == baseline && QingFeng.LAST_REPORT[] === nothing
        @test table.metadata["desktop_data_filter"] == settings
        @test !call()["data"]["config"]["restore"]

        @test call(; action = "apply", terms = first, show = false, include = false, restore = true)["ok"]
        table.row_states.selected[4] = true
        report = data_filter_report!()
        selection_close = call(; action = "close")
        @test selection_close["data"]["changed_count"] == 1 && !selection_close["data"]["model_changed"]
        @test QingFeng.LAST_REPORT[] === report

        @test call(; action = "apply", terms = [data_filter_term("x", ["v:4"])], restore = true)["ok"]
        retained = copy(table.row_states)
        @test call(; action = "close", restore = false)["ok"]
        @test table.row_states == retained
        @test call(; action = "close", restore = true)["data"]["changed_count"] == 0
        @test table.row_states == retained

        for edit in (:sort, :delete_add, :cell)
            changing = DataTable("changing rows"; columns = [Column("x", Union{Missing,Int}[4, 3, 2, 1])])
            generation = data_filter_setup(changing)
            @test call(; action = "apply", terms = [data_filter_term("x", ["v:4"])], restore = true)["ok"]
            if edit == :sort
                sort_rows!(changing, "x")
            elseif edit == :delete_add
                delete_rows!(changing, [1])
                add_rows!(changing, 1)
            else
                changing["x"][1] = 8
            end
            before = copy(changing.row_states)
            metadata = deepcopy(changing.metadata)
            report = data_filter_report!()
            unsafe = call(; action = "close")
            @test !unsafe["ok"] && occursin("restore disabled", unsafe["error"])
            @test changing.row_states == before && changing.metadata == metadata && QingFeng.LAST_REPORT[] === report
            @test call(; action = "close", restore = false)["ok"]
            @test changing.row_states == before && QingFeng.LAST_REPORT[] === report
        end

        # Reordering identical records must also expire the old row mapping.
        identical = DataTable("identical records"; columns = [Column("x", [1, 1, 1])])
        identical.row_states.labeled[1] = true
        generation = data_filter_setup(identical)
        @test call(; action = "apply", terms = [data_filter_term("x", ["v:1"])], restore = true)["ok"]
        move_rows!(identical, [1]; to = :end)
        before = copy(identical.row_states)
        @test !call(; action = "close")["ok"]
        @test identical.row_states == before
        @test call(; action = "close", restore = false)["ok"]
    end

    @testset "filter groups, ranges, options and scripts" begin
        table = DataTable("filter script"; columns = [
            Column("Day", [7.0, 14.0, 14.0, 14.0, 14.0, 21.0]),
            Column("Block", ["0", "1", "2", "Validation", "1", "1"]),
            Column("Lot id", ["a", "a", "b", "b", "c", "c"]),
        ])
        generation = data_filter_setup(table)
        call(; kwargs...) = data_filter_dispatch("data_filter"; table_generation = generation, kwargs...)
        day = Dict("column" => "Day", "values" => String[], "group" => 1, "low" => 14.0, "high" => 14.0)
        block = Dict("column" => "Block", "values" => ["v:0", "v:1", "v:2"], "group" => 1)
        lot = Dict("column" => "Lot id", "values" => ["v:c"], "group" => 2)
        read = call(; terms = [day, block])
        @test read["data"]["matching_rows"] == [2, 3, 5]
        @test read["data"]["groups"][1]["kind"] == "range"
        @test read["data"]["groups"][1]["min"] == 7.0 && read["data"]["groups"][1]["max"] == 21.0
        @test sum(read["data"]["groups"][1]["bins"]) == 6
        @test read["data"]["script"] == "Current Data Table() << Data Filter(Add Filter(columns(:Day, :Block), " *
            "Where(:Day == 14), Where(:Block == {\"0\", \"1\", \"2\"})));"
        @test read["data"]["where"] == "Select Where(:Day == 14 & (:Block == \"0\" | :Block == \"1\" | :Block == \"2\"));"
        # Groups combine with OR; "Grouped by AND" swaps the two operators.
        either = call(; terms = [day, block, lot])
        @test either["data"]["matching_rows"] == [2, 3, 5, 6]
        @test occursin("Add Filter(columns(:Lot id), Where(:Lot id == \"c\"))", either["data"]["script"])
        swapped = call(; terms = [day, block, lot], grouped_by_and = true)
        @test swapped["data"]["matching_rows"] == [5, 6]
        # Conditional limits the levels of later columns to rows matching earlier ones.
        conditional = call(; terms = [day, Dict("column" => "Block", "values" => String[], "group" => 1)], conditional = true)
        @test [l["label"] for l in conditional["data"]["groups"][2]["levels"]] == ["1", "2", "Validation"]
        # Display options are saved without changing row states.
        before = copy(table.row_states)
        options = call(; action = "options", show_counts = false, terms = [day, block])
        @test options["ok"] && options["data"]["changed_count"] == 0 && table.row_states == before
        @test table.metadata["desktop_data_filter"]["show_counts"] == false
        @test isempty(table.metadata["desktop_data_filter"]["terms"])
        # Save Script stores a table script that replays to the same state.
        saved = call(; action = "save_script", script_name = "Training", terms = [day, block], show = true, include = true)
        @test saved["ok"] && table.table_scripts[end].name == "Training"
        @test table.row_states == before
        replay = data_filter_dispatch("run_table_script"; name = "Training")
        @test replay["ok"] && replay["snapshot"]["data_filter_open"]
        @test !data_filter_dispatch("refresh")["snapshot"]["data_filter_open"]
        @test selected_rows(table) == [2, 3, 5] && excluded_rows(table) == [1, 4, 6] && hidden_rows(table) == [1, 4, 6]
        config = replay["snapshot"]["data_filter"]
        @test config["show"] && config["include"] && config["select"]
        @test config["terms"][1]["low"] == 14.0 && config["terms"][2]["values"] == ["v:0", "v:1", "v:2"]
        # The reference's script-level restore option round-trips and restores on close.
        restoring = call(; terms = [day, block], include = true, restore = true)["data"]["script"]
        @test occursin("Save and restore current row states(1)", restoring)
        held = copy(table.row_states)
        @test data_filter_dispatch("run_script"; source = replace(restoring, "\"2\"" => "\"9\""))["ok"]
        @test table.row_states != held
        @test QingFeng._DESKTOP_DATA_FILTER_SESSION[].baseline !== nothing
        @test call(; action = "close")["ok"] && table.row_states == held
        clause = call(; action = "save_script", script_name = "Where", script_kind = "where", terms = [day, block])
        @test clause["ok"] && startswith(table.table_scripts[end].source, "Select Where(")
        favorite = call(; action = "options", favorites = [Dict("name" => "Train", "terms" => [day, block])])
        @test favorite["ok"] && favorite["data"]["config"]["favorites"][1]["name"] == "Train"
    end

    reference = joinpath(@__DIR__, "..", "examples", "bioprocess-timing", "author-day14.jmp")
    isfile(reference) && @testset "reference table filter scripts replay" begin
        table = read_table(reference)
        data_filter_setup(table)
        first_script = data_filter_dispatch("run_table_script"; name = "Data Filter:  - Validation")
        @test first_script["ok"] && first_script["snapshot"]["data_filter_open"]
        @test length(selected_rows(table)) == 74 && length(excluded_rows(table)) == 4 && length(hidden_rows(table)) == 4
        second = data_filter_dispatch("run_table_script"; name = "Data Filter:  -1, -17, -30 (Outliers) , -Validation")
        @test second["ok"] && length(selected_rows(table)) == 71 && length(excluded_rows(table)) == 7
    end
    flush(stdout)
end

if haskey(ENV, "QF_JMP_CASE_PATH")
    @testset "paper table global filter retains reactors 1, 17 and 30 in training" begin
        table = read_jmp(ENV["QF_JMP_CASE_PATH"])
        source_data = [copy(c.data) for c in table.columns]
        generation = data_filter_setup(table)
        applied = data_filter_dispatch("data_filter"; action = "apply", table_generation = generation,
            terms = [data_filter_term("Block", ["v:0", "v:1", "v:2"])], include = true)
        @test applied["ok"] && applied["data"]["matched_count"] == 74
        @test n_rows(table) == 78 && excluded_rows(table) == collect(75:78)
        @test string.(table["Bioreactor"][75:78]) == ["76", "77", "78", "79"]
        for reactor in ("1", "17", "30")
            row = findfirst(==(reactor), string.(table["Bioreactor"]))
            @test row !== nothing && !table.row_states.excluded[row]
        end
        fit = fit_model(table, "Titer", ["T1", "Block"])
        @test fit.n == 74 && fit.rows == collect(1:74)
        @test all(isequal(c.data, old) for (c, old) in zip(table.columns, source_data))
    end
end
