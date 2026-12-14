using Test
using DataFrames
using Random
using JDoEData

include("jmp_import.jl")

@testset "JDoEData" begin
    @testset "column inference" begin
        @test modeling_type(Column("x", [1.0, 2.0])) == :Continuous
        @test modeling_type(Column("x", [1, 2])) == :Continuous
        @test modeling_type(Column("x", [true, false])) == :Nominal
        @test modeling_type(Column("x", ["a", "b"])) == :Nominal
        @test data_type(Column("x", [1.0])) == :Numeric
        @test data_type(Column("x", ["a"])) == :Character
        @test data_type(Column("x", [:a, :b])) == :RowState
        @test_throws ArgumentError Column("x", [1.0]; modeling_type = :Nope)
    end

    @testset "column kinds (legacy classification)" begin
        dt = DataTable("t"; columns = [
            Column("a", [1.0, 2.0]),
            Column("b", [1, 2]),
            Column("c", ["x", "y"]),
            Column("d", [true, false]),
            Column("e", [1, missing]),
            Column("f", [missing, missing]),
        ])
        @test numeric_columns(dt) == [:a, :b, :e]
        @test categorical_columns(dt) == [:c, :d]
        @test column_kind(column(dt, :f)) == :empty
        @test Dict(column_kinds(dt))[:d] == :categorical
    end

    @testset "properties" begin
        c = Column("y", [1.0, 2.0])
        c = set_property(c, Units("°C"))
        c = set_property(c, SpecLimits(lsl = 0, usl = 10, target = 5))
        @test get_property(c, Units).text == "°C"
        sl = get_property(c, SpecLimits)
        @test sl.lsl == 0.0 && sl.usl == 10.0 && sl.target == 5.0
        @test has_property(c, Units)
        @test !has_property(c, Notes)
        # replacing the same property type keeps exactly one copy
        c = set_property(c, Units("K"))
        @test count(p -> p isa Units, c.properties) == 1
        @test get_property(c, Units).text == "K"
        @test SpecLimits(lsl = nothing, usl = 5).lsl === nothing
        @test ValueLabels(Dict(1 => "low")).labels == Dict("1" => "low")
    end

    @testset "table validation and operations" begin
        dt = DataTable("t"; columns = [Column("a", [1, 2]), Column("b", [3, 4])])
        @test n_rows(dt) == 2 && n_cols(dt) == 2
        @test column_names(dt) == ["a", "b"]
        @test dt[:a] == [1, 2]
        @test to_dataframe(dt).a == [1, 2]

        add_column!(dt, "c", [5, 6])
        @test n_cols(dt) == 3
        @test_throws ArgumentError add_column!(dt, "c", [1, 2])
        @test_throws ArgumentError add_column!(dt, "d", [1, 2, 3])
        @test_throws ArgumentError DataTable("bad"; columns = [
            Column("a", [1, 2]), Column("a", [3, 4])])
        @test_throws ArgumentError DataTable("bad"; columns = [
            Column("a", [1, 2]), Column("b", [3])])

        delete_columns!(dt, ["b"])
        @test column_names(dt) == ["a", "c"]
        @test_throws ArgumentError delete_columns!(dt, ["zzz"])

        set_modeling_type!(dt, :a, :Ordinal)
        @test modeling_type(column(dt, :a)) == :Ordinal
        set_property!(dt, :a, Units("kg"))
        @test get_property(column(dt, :a), Units).text == "kg"
        @test_throws ArgumentError column(dt, :nope)
    end

    @testset "conversions and preview" begin
        df = DataFrame(x = [1, 2], y = ["a", "b"])
        dt = from_dataframe(df; name = "from df")
        @test dt.name == "from df"
        @test modeling_type(column(dt, :x)) == :Continuous
        @test to_dataframe(dt) == df

        dtm = DataTable("m"; columns = [Column("a", [1, missing]), Column("b", ["x", "y"])])
        pv = table_preview(dtm)
        @test pv.columns == ["a", "b"]
        @test pv.rows == [["1", "x"], ["", "y"]]
        @test pv.total == 2
        @test length(table_preview(dtm; maxrows = 1).rows) == 1
    end

    @testset "reading tables" begin
        mktempdir() do dir
            p = joinpath(dir, "my data.csv")
            write(p, "Temp (C),Yield %\n1,2\n3,4\n")
            dt = read_table(p)
            @test dt.name == "my data"
            @test n_rows(dt) == 2 && n_cols(dt) == 2
            @test all(n -> Base.isidentifier(n), column_names(dt))
        end
        @test_throws ArgumentError read_table("")
        @test_throws ArgumentError read_table("/no/such/file.csv")
        s = sample_table()
        @test n_rows(s) == 8
        @test column_names(s) == ["Temperature", "Yield", "Replicate"]
    end

    @testset ".jdoe round-trip" begin
        dt = DataTable("Round Trip"; columns = [
            Column("temp", [21.5, missing, 23.0]),
            Column("count", [1, 2, 3]),
            Column("grade", ["A", "B", "A"]),
            Column("ok", [true, false, true]),
            Column("state", [:sel, :hid, :sel]),
        ])
        set_modeling_type!(dt, :grade, :Ordinal)
        set_property!(dt, :temp, Units("°C"))
        set_property!(dt, :temp, SpecLimits(lsl = 20, usl = 25))      # target = nothing
        set_property!(dt, :temp, Notes("thermocouple #2"))
        set_property!(dt, :temp, Formula(:(2 * count)))
        set_property!(dt, :grade, ValueLabels(Dict("A" => "pass", "B" => "fail")))
        set_property!(dt, :grade, ValueOrder(["B", "A"]))
        set_property!(dt, :grade, ValueColors(Dict("A" => "#0a0", "B" => "#a00")))
        dt.table_variables["run_id"] = 42
        dt.table_variables["operator"] = "rz"
        push!(dt.table_scripts, TableScript("Distribution", "Distribution( Y( :temp ) );"))
        dt.metadata["source"] = "unit test"

        mktempdir() do dir
            # extension is appended when absent
            written = save_table(dt, joinpath(dir, "rt"))
            @test endswith(written, JDOE_EXTENSION)
            @test isfile(written)

            back = load_table(written)
            @test back.name == "Round Trip"
            @test column_names(back) == column_names(dt)
            for n in column_names(dt)
                @test isequal(back[n], dt[n])
                @test eltype(back[n]) == eltype(dt[n])
                @test modeling_type(column(back, n)) == modeling_type(column(dt, n))
                @test data_type(column(back, n)) == data_type(column(dt, n))
            end
            @test modeling_type(column(back, :grade)) == :Ordinal
            @test data_type(column(back, :state)) == :RowState

            t = column(back, :temp)
            @test get_property(t, Units).text == "°C"
            sl = get_property(t, SpecLimits)
            @test sl.lsl == 20.0 && sl.usl == 25.0 && sl.target === nothing
            @test get_property(t, Notes).text == "thermocouple #2"
            @test get_property(t, Formula).expr == "2count"   # stored as source text

            g = column(back, :grade)
            @test get_property(g, ValueLabels).labels == Dict("A" => "pass", "B" => "fail")
            @test get_property(g, ValueOrder).order == ["B", "A"]
            @test get_property(g, ValueColors).colors == Dict("A" => "#0a0", "B" => "#a00")
            @test isempty(column(back, :count).properties)

            @test back.table_variables["run_id"] == 42
            @test back.table_variables["operator"] == "rz"
            @test length(back.table_scripts) == 1
            @test back.table_scripts[1].name == "Distribution"
            @test back.table_scripts[1].source == "Distribution( Y( :temp ) );"
            @test back.metadata["source"] == "unit test"

            # saving the loaded table reproduces an identical table again
            twice = load_table(save_table(back, joinpath(dir, "rt2.jdoe")))
            @test isequal(to_dataframe(twice), to_dataframe(dt))

            # explicit extension is kept as given
            @test save_table(dt, joinpath(dir, "x.jdoe")) == joinpath(dir, "x.jdoe")
        end
    end

    @testset ".jdoe rejects what it cannot read" begin
        mktempdir() do dir
            # a plain Arrow file carries no JDoE metadata
            plain = joinpath(dir, "plain.jdoe")
            JDoEData.Arrow.write(plain, to_dataframe(sample_table()))
            @test_throws ArgumentError load_table(plain)

            # a future format version fails closed instead of guessing
            future = joinpath(dir, "future.jdoe")
            JDoEData.Arrow.write(future, to_dataframe(sample_table());
                                 metadata = ["jdoe.format_version" => "999"])
            @test_throws ArgumentError load_table(future)

            @test_throws ArgumentError load_table(joinpath(dir, "missing.jdoe"))
            @test_throws ArgumentError load_table("")
            @test_throws ArgumentError save_table(DataTable("empty"), joinpath(dir, "e"))
        end
    end

    @testset "TextImportOptions validation and script form" begin
        o = TextImportOptions()
        @test o.labels && o.column_names_start == 1 && o.end_of_field === :auto
        @test resolved_data_starts(o) == 2
        @test resolved_data_starts(TextImportOptions(labels = false)) == 1
        @test resolved_data_starts(TextImportOptions(column_names_start = 3)) == 4
        @test resolved_data_starts(TextImportOptions(column_names_start = 1, data_starts = 5)) == 5

        @test_throws ArgumentError TextImportOptions(end_of_field = :pipe)
        @test_throws ArgumentError TextImportOptions(end_of_field = :none)      # fixed width
        @test_throws ArgumentError TextImportOptions(end_of_field = :other)     # needs char
        @test_throws ArgumentError TextImportOptions(end_of_field = :other, end_of_field_other = "||")
        @test_throws ArgumentError TextImportOptions(end_of_line = :other)
        @test_throws ArgumentError TextImportOptions(charset = :latin1)
        @test_throws ArgumentError TextImportOptions(column_names_start = 0)
        # the dialog's own rule: data must start after the column headers
        @test_throws ArgumentError TextImportOptions(column_names_start = 2, data_starts = 2)
        @test_throws ArgumentError TextImportOptions(column_names_start = 2, data_starts = 1)
        @test_throws ArgumentError TextImportOptions(labels = true, column_names = ["a"])
        @test TextImportOptions(labels = false, data_starts = 1).data_starts == 1

        @test import_settings_script(TextImportOptions()) ==
            "Import Settings( Strip Quotes( 1 ), Labels( 1 ), Column Names Start( 1 ), " *
            "Data Starts( 2 ), Lines To Read( \"All\" ) )"
        full = TextImportOptions(labels = false, column_names = ["a", "b"],
                                 end_of_field = :other, end_of_field_other = '|',
                                 end_of_line = :semicolon, strip_quotes = false,
                                 lines_to_read = 10, footer_skip = 2,
                                 missing_strings = [".", "NA"])
        @test import_settings_script(full) ==
            "Import Settings( End Of Line( Semicolon ), End Of Field( Other ), " *
            "EOFOther( \"|\" ), Strip Quotes( 0 ), Labels( 0 ), Column Names Start( 1 ), " *
            "Data Starts( 1 ), Lines To Read( 10 ), Footer Skip( 2 ), " *
            "Column Names( {\"a\", \"b\"} ), Missing Strings( {\".\", \"NA\"} ) )"
        @test occursin("End Of Field( Spaces )",
                       import_settings_script(TextImportOptions(end_of_field = :spaces)))
    end

    @testset "text import: synthetic fixtures" begin
        mktempdir() do dir
            w(name, s) = (p = joinpath(dir, name); write(p, s); p)

            # bare CR and bare LF line endings (the reference samples named
            # EOL_cr/EOL_lf are really CRLF, so these are synthesized here)
            for (label, eol, choice) in (("CR", "\r", :cr), ("LF", "\n", :lf), ("CRLF", "\r\n", :crlf))
                p = w("eol_$label.txt", join(["a,b", "1,2", "3,4"], eol) * eol)
                dt = read_table(p, TextImportOptions(end_of_line = choice))
                @test n_rows(dt) == 2 && column_names(dt) == ["a", "b"]
                @test dt[:b] == [2, 4]
                @test occursin("End Of Line( $label )", dt.metadata["import_settings"])
            end

            # semicolon as record separator, dual-terminated like the reference file
            p = w("semi.txt", "x\ty;1\t2;3\t4\r\n5\t6;\r\n")
            dt = read_table(p, TextImportOptions(end_of_line = :semicolon, end_of_field = :tab))
            @test n_rows(dt) == 3 && column_names(dt) == ["x", "y"]
            @test dt[:y] == [2, 4, 6]

            # arbitrary record separator and arbitrary field delimiter
            p = w("other.txt", "a|b#1|2#3|4#")
            dt = read_table(p, TextImportOptions(end_of_line = :other, end_of_line_other = '#',
                                                 end_of_field = :other, end_of_field_other = "|"))
            @test n_rows(dt) == 2 && dt[:a] == [1, 3]

            # runs of spaces as one delimiter
            p = w("spaces.txt", "n   v\nAL    1\nBO  22\n")
            dt = read_table(p, TextImportOptions(end_of_field = :spaces))
            @test column_names(dt) == ["n", "v"] && dt[:v] == [1, 22]

            # headerless with explicit names, and headerless with generated names
            p = w("nohdr.csv", "1,2\n3,4\n")
            dt = read_table(p, TextImportOptions(labels = false, column_names = ["p", "q"]))
            @test column_names(dt) == ["p", "q"] && n_rows(dt) == 2
            dt = read_table(p, TextImportOptions(labels = false))
            @test n_rows(dt) == 2 && n_cols(dt) == 2

            # title line + blank line, names on line 3
            p = w("line3.txt", "My Data\n\nk\tv\n1\t2\n")
            dt = read_table(p, TextImportOptions(column_names_start = 3))
            @test column_names(dt) == ["k", "v"] && dt[:v] == [2]

            # explicit data start skipping a comment line under the header
            p = w("skip.csv", "a,b\nunits,units\n1,2\n")
            dt = read_table(p, TextImportOptions(column_names_start = 1, data_starts = 3))
            @test dt[:a] == [1]

            # footer, line limit, missing tokens, quote handling
            p = w("footer.csv", "a,b\n1,2\n3,4\n,,\n\"note, with comma\",,\n")
            dt = read_table(p, TextImportOptions(footer_skip = 2))
            @test n_rows(dt) == 2 && all(!ismissing, dt[:a])
            dt = read_table(p, TextImportOptions(footer_skip = 2, lines_to_read = 1))
            @test n_rows(dt) == 1
            p = w("na.csv", "a,b\n1,.\nNA,4\n")
            dt = read_table(p, TextImportOptions(missing_strings = [".", "NA"]))
            @test ismissing(dt[:b][1]) && ismissing(dt[:a][2]) && dt[:b][2] == 4
            p = w("quotes.csv", "s\n\"x\"\n\"y\"\n")
            @test read_table(p, TextImportOptions())[:s] == ["x", "y"]
            @test read_table(p, TextImportOptions(strip_quotes = false))[:s] == ["\"x\"", "\"y\""]

            # the zero-option call is unchanged
            p = w("plain.csv", "Temp (C),Yield %\n1,2\n")
            dt = read_table(p)
            @test n_cols(dt) == 2 && all(Base.isidentifier, column_names(dt))
            @test dt.metadata["source_path"] == p
            @test startswith(dt.metadata["import_settings"], "Import Settings(")
        end
    end

    # The reference vault is machine-local and gitignored; its 22 Import Data
    # samples form a conformance matrix (header/no header, tab/comma/space/
    # spaces, semicolon records, title lines, footers, UTF-8 names, denormal
    # floats). Skip, do not fail, when it is absent.
    IMPORT_DIR = normpath(joinpath(@__DIR__, "..", "..", "..",
                                   "JMP", "Samples", "Import Data"))
    if isdir(IMPORT_DIR)
        @testset "text import: reference Import Data samples" begin
            at(f) = joinpath(IMPORT_DIR, f)
            BIG = ["name", "age", "sex", "height", "weight"]
            function check_bigclass(dt)
                @test n_rows(dt) == 40 && column_names(dt) == BIG
                @test eltype(dt[:age]) == Int64 && eltype(dt[:weight]) == Int64
                @test dt[:name][1] == "KATIE" && dt[:weight][1] == 95
                @test dt[:name][end] == "LAWRENCE" && dt[:weight][end] == 172
            end
            headerless = TextImportOptions(labels = false, column_names = BIG)
            check_bigclass(read_table(at("Bigclass.txt"), headerless))
            check_bigclass(read_table(at("Bigclass_L.txt"), TextImportOptions(end_of_field = :tab)))
            check_bigclass(read_table(at("EOF_comma.txt"),
                                      TextImportOptions(labels = false, column_names = BIG, end_of_field = :comma)))
            check_bigclass(read_table(at("EOF_space.txt"),
                                      TextImportOptions(labels = false, column_names = BIG, end_of_field = :space)))
            check_bigclass(read_table(at("EOF_spaces.txt"),
                                      TextImportOptions(labels = false, column_names = BIG, end_of_field = :spaces)))
            # these two are CRLF on disk; the selection must not break parsing
            check_bigclass(read_table(at("EOL_cr.txt"),
                                      TextImportOptions(labels = false, column_names = BIG, end_of_line = :cr)))
            check_bigclass(read_table(at("EOL_lf.txt"),
                                      TextImportOptions(labels = false, column_names = BIG, end_of_line = :lf)))
            check_bigclass(read_table(at("EOL_semicolon.txt"),
                                      TextImportOptions(labels = false, column_names = BIG,
                                                        end_of_line = :semicolon, end_of_field = :tab)))

            nlines(f) = countlines(at(f))
            ANIMALS = ["species", "subject", "miles", "season"]
            dt = read_table(at("Animals.txt"), TextImportOptions(labels = false, column_names = ANIMALS))
            @test n_rows(dt) == nlines("Animals.txt") && column_names(dt) == ANIMALS
            dt = read_table(at("Animals_L.txt"), TextImportOptions())
            @test n_rows(dt) == nlines("Animals_L.txt") - 1 && column_names(dt) == ANIMALS
            dt = read_table(at("Animals_line3.txt"), TextImportOptions(column_names_start = 3))
            @test n_rows(dt) == nlines("Animals_line3.txt") - 3 && column_names(dt) == ANIMALS

            dt = read_table(at("Test.txt"), TextImportOptions(labels = false))
            @test n_rows(dt) == nlines("Test.txt") && n_cols(dt) == 3
            dt = read_table(at("Test_L.txt"), TextImportOptions())
            @test column_names(dt) == ["batch", "yield", "rating"]
            @test eltype(dt[:rating]) == Float64

            dt = read_table(at("Round.txt"), TextImportOptions(labels = false))
            @test n_cols(dt) == 2 && eltype(dt[column_names(dt)[2]]) == Float64
            dt = read_table(at("Round_L.txt"), TextImportOptions())
            @test n_cols(dt) == 2 && all(Base.isidentifier, column_names(dt))

            dt = read_table(at("Cowboy.txt"), TextImportOptions(labels = false))
            @test n_cols(dt) == 5 && all(c -> eltype(dt[c]) <: Real, column_names(dt))
            @test all(c -> all(isfinite, dt[c]), column_names(dt))   # includes 7.58e-305
            dt = read_table(at("Cowboy_L.txt"), TextImportOptions())
            @test n_cols(dt) == 5 && all(Base.isidentifier, column_names(dt))

            dt = read_table(at("Book1.csv"), TextImportOptions(labels = false))
            @test n_rows(dt) == 8 && n_cols(dt) == 3 && dt[column_names(dt)[1]] == collect(1:8)

            for y in ("2009", "2010", "2011", "2012")
                f = "UN Malaria $y.csv"
                dt = read_table(at(f), TextImportOptions(footer_skip = 2))
                @test n_cols(dt) == 3
                @test n_rows(dt) == nlines(f) - 1 - 2
                @test all(!ismissing, dt[:Year]) && all(==(parse(Int, y)), dt[:Year])
                @test eltype(dt[:Number_of_Incidents]) == Int64
                @test "Côte d’Ivoire" in dt[:Country_or_Area]
            end
        end
    else
        @warn "reference Import Data samples not found; skipping conformance tests" IMPORT_DIR
    end

    @testset "row state" begin
        dt = sample_table()
        @test length(row_states(dt)) == 8
        @test n_selected(dt) == 0 && isempty(selected_rows(dt))

        s = select_where!(dt, r -> r.Temperature > 35; script = ":Temperature > 35")
        @test selected_rows(dt) == [4, 5, 6, 7, 8]
        @test s == "Data Table( \"Sample Data\" ) << Select Where( :Temperature > 35 );"
        # missing counts as not selected; non-Bool results are rejected
        @test select_where!(dt, r -> r.Yield > 50 ? true : missing; script = "x") isa String
        @test selected_rows(dt) == [5, 6, 7, 8]
        @test_throws ArgumentError select_where!(dt, r -> 1; script = "x")
        @test_throws ArgumentError select_where!(dt, r -> true; script = "")

        @test set_selected!(dt, [1, 2]) == "Data Table( \"Sample Data\" ) << Set Selected( [1, 2] );"
        @test selected_rows(dt) == [1, 2]
        @test select_rows!(dt, [4]) == "Data Table( \"Sample Data\" ) << Select Rows( [4] );"
        @test selected_rows(dt) == [1, 2, 4]
        @test invert_selection!(dt) == "Data Table( \"Sample Data\" ) << Invert Row Selection();"
        @test selected_rows(dt) == [3, 5, 6, 7, 8]
        @test clear_selection!(dt) == "Data Table( \"Sample Data\" ) << Clear Select();"
        @test n_selected(dt) == 0
        @test_throws ArgumentError set_selected!(dt, [9])
        @test_throws ArgumentError set_selected!(dt, trues(3))
        set_selected!(dt, BitVector([true, false, true, false, false, false, false, false]))
        @test selected_rows(dt) == [1, 3]

        @test exclude!(dt, [2]) == "Data Table( \"Sample Data\" ) << Exclude( [2], 1 );"
        @test excluded_rows(dt) == [2]
        exclude!(dt, [2]; on = false)
        @test isempty(excluded_rows(dt))
        hide!(dt, [7, 8]); label!(dt, [1])
        @test hidden_rows(dt) == [7, 8] && labeled_rows(dt) == [1]

        # default-state detection and copy/equality
        fresh = RowStates(3)
        @test JDoEData.is_default(fresh)
        @test !JDoEData.is_default(row_states(dt))
        c = copy(row_states(dt)); @test c == row_states(dt)
        c.selected[2] = true;      @test c != row_states(dt)
    end

    @testset "in-place edits: set_name!, add_rows!, move_rows!" begin
        dt = sample_table()
        @test set_name!(dt, "Renamed") == "Data Table( \"Sample Data\" ) << Set Name( \"Renamed\" );"
        @test dt.name == "Renamed"
        @test_throws ArgumentError set_name!(dt, "  ")

        s = add_rows!(dt, 2)
        @test s == "Data Table( \"Renamed\" ) << Add Rows( 2 );"
        @test n_rows(dt) == 10 && length(row_states(dt)) == 10
        @test ismissing(dt[:Yield][9]) && ismissing(dt[:Replicate][10])
        @test eltype(dt[:Yield]) == Union{Missing,Float64}
        @test modeling_type(column(dt, :Yield)) == :Continuous    # metadata kept

        ss = add_rows!(dt, [Dict("Temperature" => 50.0, "Yield" => 60.0),
                            Dict(:Replicate => 11)])
        @test length(ss) == 2 && n_rows(dt) == 12
        @test dt[:Temperature][11] == 50.0 && ismissing(dt[:Replicate][11])
        @test dt[:Replicate][12] == 11 && ismissing(dt[:Yield][12])
        @test occursin("Add Rows( {", ss[1]) && occursin(":Temperature = 50.0", ss[1])
        @test_throws ArgumentError add_rows!(dt, [Dict("nope" => 1)])
        @test_throws ArgumentError add_rows!(dt, -1)

        mv = sample_table()
        set_selected!(mv, [7, 8])
        s = move_rows!(mv, [7, 8]; to = :start)
        @test s == "Data Table( \"Sample Data\" ) << Move Rows( [7, 8], At Start );"
        @test mv[:Replicate] == [7, 8, 1, 2, 3, 4, 5, 6]
        @test selected_rows(mv) == [1, 2]           # row state moved with the rows
        move_rows!(mv, [1, 2]; to = :end)
        @test mv[:Replicate] == collect(1:8)
        @test occursin("After( 3 )", move_rows!(mv, [1]; to = 3))
        @test mv[:Replicate] == [2, 3, 1, 4, 5, 6, 7, 8]
        @test_throws ArgumentError move_rows!(mv, [1]; to = :middle)
        @test_throws ArgumentError move_rows!(mv, [1]; to = 99)
    end

    @testset "delete_rows!: data, formulas, metadata and row states" begin
        dt = sample_table()
        add_formula_column!(dt, "Index", "Row()")
        set_property!(dt, :Temperature, Units("°C"))
        dt.metadata["note"] = "keep"
        dt.table_variables["setting"] = 12
        push!(dt.table_scripts, TableScript("Example", "1 + 1;"))
        set_selected!(dt, [2, 5, 6])
        exclude!(dt, [3]); hide!(dt, [7]); label!(dt, [8])
        dt.row_states.color[5] = 4; dt.row_states.marker[8] = 3
        states = copy(dt.row_states)
        expected = [1, 3, 4, 5, 7, 8]
        statement = delete_rows!(dt, [6, 2, 2])
        @test occursin("Delete Rows( [2, 6] )", statement)
        @test dt[:Replicate] == expected
        @test dt[:Index] == collect(1:6)
        for field in (:selected, :excluded, :hidden, :labeled, :color, :marker)
            @test getfield(dt.row_states, field) == getfield(states, field)[expected]
        end
        @test get_property(column(dt, :Temperature), Units).text == "°C"
        @test dt.metadata["note"] == "keep"
        @test dt.table_variables["setting"] == 12
        @test dt.table_scripts[end].name == "Example"
        previous = copy(dt[:Replicate]); states = copy(dt.row_states)
        @test_throws ArgumentError delete_rows!(dt, [1, 999])
        @test_throws ArgumentError delete_rows!(dt, Int[])
        @test dt[:Replicate] == previous && dt.row_states == states
        set_property!(dt, :Index, Formula("UnsupportedFunction()"))
        @test_throws Exception delete_rows!(dt, [2])
        @test dt[:Replicate] == previous && dt.row_states == states
        set_property!(dt, :Index, Formula("Row()"))
        names = column_names(dt)
        delete_rows!(dt, collect(1:6))
        @test n_rows(dt) == 0 && length(dt.row_states) == 0
        @test column_names(dt) == names
        @test all(isempty(c.data) for c in dt.columns)
        @test get_property(column(dt, :Index), Formula).expr == "Row()"
        @test data_type(column(dt, :Index)) == :Numeric
        @test Base.nonmissingtype(eltype(dt[:Index])) <: Number
    end

    @testset "subset_table" begin
        dt = sample_table()
        set_property!(dt, :Temperature, Units("°C"))
        select_where!(dt, r -> r.Temperature > 35; script = ":Temperature > 35")

        s = subset_table(dt)                                   # rows = :selected
        @test n_rows(s) == 5 && column_names(s) == column_names(dt)
        @test s.name == "Subset of Sample Data"
        @test s[:Temperature] == [36.0, 38.0, 40.0, 42.0, 44.0]
        @test get_property(column(s, :Temperature), Units).text == "°C"   # metadata carried
        @test source_script(s) ==
            "Data Table( \"Sample Data\" ) << Subset( Output Table Name( \"Subset of Sample Data\" ) );"
        @test s.metadata["source_table"] == "Sample Data"
        @test n_selected(s) == 0                                # fresh row state
        @test source_script(dt) === nothing

        a = subset_table(dt; rows = :all, columns = [:Yield], name = "Y only", invisible = true)
        @test n_rows(a) == 8 && column_names(a) == ["Yield"]
        @test source_script(a) ==
            "Data Table( \"Sample Data\" ) << Subset( Columns( :Yield ), All Rows, Output Table Name( \"Y only\" ), Invisible );"

        e = subset_table(dt; rows = [2, 4], columns = ["Replicate"])
        @test e[:Replicate] == [2, 4]
        @test occursin("Rows( [2, 4] )", source_script(e))
        m = subset_table(dt; rows = BitVector([1, 0, 0, 0, 0, 0, 0, 1]))
        @test m[:Replicate] == [1, 8]

        clear_selection!(dt)
        @test n_rows(subset_table(dt)) == 8                     # nothing selected → all rows
        @test_throws ArgumentError subset_table(dt; columns = [:nope])
        @test_throws ArgumentError subset_table(dt; rows = [0])
        @test_throws ArgumentError subset_table(dt; name = "")
    end

    @testset "concatenate / concatenate!" begin
        a = DataTable("A"; columns = [Column("id", [1, 2]), Column("x", [1.0, 2.0])])
        b = DataTable("B"; columns = [Column("id", [3]), Column("y", ["q"])])
        set_property!(a, :x, Units("mm"))

        c = concatenate(a, b)
        @test c.name == "A Concatenated" && n_rows(c) == 3
        @test column_names(c) == ["id", "x", "y"]
        @test isequal(c[:x], [1.0, 2.0, missing]) && isequal(c[:y], [missing, missing, "q"])
        @test get_property(column(c, :x), Units).text == "mm"
        @test source_script(c) ==
            "Data Table( \"A\" ) << Concatenate( Data Table( \"B\" ), Output Table( \"A Concatenated\" ) );"
        @test_throws ArgumentError concatenate(a)

        set_selected!(a, [1])
        s = concatenate!(a, b)
        @test s == "Data Table( \"A\" ) << Concatenate( Data Table( \"B\" ), \"Append to first table\" );"
        @test n_rows(a) == 3 && column_names(a) == ["id", "x", "y"]
        @test selected_rows(a) == [1] && length(row_states(a)) == 3
        @test get_property(column(a, :x), Units).text == "mm"
    end

    @testset "stack_table / split_table / transpose_table" begin
        dt = sample_table()
        st = stack_table(dt, [:Temperature, :Yield])
        @test n_rows(st) == 16 && column_names(st) == ["Label", "Data"]
        @test st[:Label][1:2] == ["Temperature", "Temperature"] && st[:Label][9] == "Yield"
        @test st[:Data][1] == 30.0 && st[:Data][9] == 41.2
        @test occursin("Stack( columns( :Temperature, :Yield ), Source Label Column( \"Label\" ), " *
                       "Stacked Data Column( \"Data\" ), Output Table( \"Sample Data Stacked\" ), " *
                       "Drop All Other Columns( 1 ) )", source_script(st))
        keep = stack_table(dt, [:Temperature, :Yield]; drop_other_columns = false,
                           source_label = "Var", stacked_data = "Val")
        @test column_names(keep) == ["Replicate", "Var", "Val"]
        @test_throws ArgumentError stack_table(dt, Symbol[])

        long = DataTable("L"; columns = [Column("id", [1, 1, 2, 2]),
                                        Column("k", ["a", "b", "a", "b"]),
                                        Column("v", [1, 2, 3, 4])])
        w = split_table(long; split_by = :k, split = :v, group = :id)
        @test column_names(w) == ["id", "a", "b"]
        @test w[:id] == [1, 2] && isequal(w[:a], [1, 3]) && isequal(w[:b], [2, 4])
        @test source_script(w) ==
            "Data Table( \"L\" ) << Split( Split By( :k ), Split( :v ), Group( :id ), " *
            "Remaining Columns( Drop All ), Output Table( \"L Split by k\" ) );"
        w2 = split_table(long; split_by = :k, split = :v)            # group = all other columns
        @test column_names(w2) == ["id", "a", "b"]
        dup = DataTable("D"; columns = [Column("id", [1, 1]), Column("k", ["a", "a"]),
                                       Column("v", [1, 2])])
        @test_throws ArgumentError split_table(dup; split_by = :k, split = :v, group = :id)
        @test_throws ArgumentError split_table(long; split_by = :k, split = :v, remaining = :sometimes)

        mat = DataTable("M"; columns = [Column("item", ["w", "h"]),
                                       Column("plastic", [1, 2]), Column("tin", [3, 4])])
        t = transpose_table(mat, [:plastic, :tin]; label = :item)
        @test column_names(t) == ["Label", "w", "h"]
        @test t[:Label] == ["plastic", "tin"] && t[:w] == [1, 3] && t[:h] == [2, 4]
        @test source_script(t) ==
            "Data Table( \"M\" ) << Transpose( columns( :plastic, :tin ), Label( :item ), Output Table( \"Transpose of M\" ) );"
        t2 = transpose_table(mat, [:plastic, :tin])
        @test column_names(t2) == ["Label", "Row 1", "Row 2"]
        grp = DataTable("G"; columns = [Column("species", ["fox", "fox", "owl", "owl"]),
                                       Column("season", ["s", "w", "s", "w"]),
                                       Column("miles", [1, 2, 3, 4])])
        tb = transpose_table(grp, [:miles]; by = :species, label = :season)
        @test column_names(tb) == ["species", "Label", "s", "w"]
        @test tb[:species] == ["fox", "owl"] && tb[:s] == [1, 3] && tb[:w] == [2, 4]
        @test occursin("By( :species )", source_script(tb))
        baddup = DataTable("X"; columns = [Column("item", ["a", "a"]), Column("v", [1, 2])])
        @test_throws ArgumentError transpose_table(baddup, [:v]; label = :item)
    end

    @testset "join_tables" begin
        a = DataTable("A"; columns = [Column("id", [1, 2, 3]), Column("x", [10, 20, 30])])
        b = DataTable("B"; columns = [Column("id", [2, 3, 4]), Column("y", [200, 300, 400])])

        j = join_tables(a, b; on = :id)
        @test j.name == "A Join B" && n_rows(j) == 2
        @test j[:id] == [2, 3] && j[:x] == [20, 30] && j[:y] == [200, 300]
        @test source_script(j) ==
            "Data Table( \"A\" ) << Join( With( Data Table( \"B\" ) ), By Matching Columns( :id = :id ), " *
            "Drop multiples( 0, 0 ), \"Include non-matches\"n( 0, 0 ), Preserve main table order( 1 ), " *
            "Output Table( \"A Join B\" ) );"
        @test n_rows(join_tables(a, b; on = :id, include_nonmatches = (true, false))) == 3
        @test n_rows(join_tables(a, b; on = :id, include_nonmatches = (false, true))) == 3
        @test n_rows(join_tables(a, b; on = :id, include_nonmatches = (true, true))) == 4

        b2 = DataTable("B2"; columns = [Column("key", [2, 2, 3]), Column("y", [1, 2, 3])])
        @test n_rows(join_tables(a, b2; on = :id => :key)) == 3
        @test n_rows(join_tables(a, b2; on = :id => :key, drop_multiples = (false, true))) == 2
        @test occursin(":id = :key", source_script(join_tables(a, b2; on = [:id => :key])))

        c = join_tables(a, b; kind = :cartesian)
        @test n_rows(c) == 9 && column_names(c) == ["id", "x", "id_1", "y"]
        @test occursin("Cartesian Join", source_script(c))

        r = join_tables(a, b; kind = :by_row_number)
        @test n_rows(r) == 3 && column_names(r) == ["id", "x", "id_1", "y"]
        @test r[:id] == [1, 2, 3] && r[:id_1] == [2, 3, 4]
        short = DataTable("S"; columns = [Column("z", [7])])
        rr = join_tables(a, short; kind = :by_row_number)
        @test isequal(rr[:z], [7, missing, missing])
        @test occursin("By Row Number", source_script(rr))

        @test_throws ArgumentError join_tables(a, b)                    # :matching needs on
        @test_throws ArgumentError join_tables(a, b; on = :nope)
        @test_throws ArgumentError join_tables(a, b; kind = :fuzzy, on = :id)
    end

    @testset "summarize / missing_data_pattern" begin
        dt = sample_table()
        s = summarize(dt; stats = [:mean => :Yield, :n => :Yield, :range => :Temperature])
        @test n_rows(s) == 1 && column_names(s) == ["N Rows", "Mean(Yield)", "N(Yield)", "Range(Temperature)"]
        @test s["N Rows"] == [8]
        @test s["Mean(Yield)"][1] ≈ sum(dt[:Yield]) / 8
        @test s["Range(Temperature)"][1] == 14.0
        @test s.name == "Sample Data Summary"
        @test source_script(s) ==
            "Data Table( \"Sample Data\" ) << Summary( Mean( :Yield ), N( :Yield ), Range( :Temperature ), " *
            "Output Table Name( \"Sample Data Summary\" ) );"

        g = DataTable("G"; columns = [Column("grp", ["b", "a", "b", "a"]),
                                     Column("v", [1.0, 2.0, 3.0, missing])])
        gs = summarize(g; group = :grp, stats = [:mean => :v, :nmissing => :v, :std => :v])
        @test gs[:grp] == ["a", "b"]                                   # sorted groups
        @test gs["N Rows"] == [2, 2]
        @test isequal(gs["Mean(v)"], [2.0, 2.0])
        @test gs["N Missing(v)"] == [1, 0]
        @test ismissing(gs["Std Dev(v)"][1]) && gs["Std Dev(v)"][2] ≈ sqrt(2.0)
        @test gs.name == "G By (grp)"
        @test occursin("Group( :grp )", source_script(gs))
        @test_throws ArgumentError summarize(g; stats = [:mode => :v])
        @test_throws ArgumentError summarize(g; stats = [:mean => :nope])

        m = DataTable("M"; columns = [Column("a", [1, missing, 3, missing]),
                                     Column("b", [missing, missing, 1, 2])])
        p = missing_data_pattern(m, [:a, :b])
        @test column_names(p) == ["Count", "Number of columns missing", "Patterns", "a", "b"]
        @test p[:Patterns] == ["01", "11", "00", "10"]
        @test p[:Count] == [1, 1, 1, 1] && sum(p[:Count]) == n_rows(m)
        @test p["Number of columns missing"] == [1, 2, 0, 1]
        @test p[:a] == [0, 1, 0, 1] && p[:b] == [1, 1, 0, 0]
        @test source_script(p) ==
            "Data Table( \"M\" ) << Missing Data Pattern( Columns( :a, :b ), Output Table( \"Missing Data Pattern of M\" ) );"
    end

    @testset "row state persists in .jdoe" begin
        dt = sample_table()
        select_where!(dt, r -> r.Replicate in (2, 5); script = ":Replicate == 2 | :Replicate == 5")
        exclude!(dt, [8]); hide!(dt, [1]); label!(dt, [3])
        row_states(dt).color[4] = 0x07
        row_states(dt).marker[6] = 0x02
        mktempdir() do dir
            back = load_table(save_table(dt, joinpath(dir, "rs")))
            @test row_states(back) == row_states(dt)
            @test selected_rows(back) == [2, 5] && excluded_rows(back) == [8]
            @test row_states(back).color[4] == 0x07 && row_states(back).marker[6] == 0x02
            # a table with default state writes no row-state metadata and reads back default
            plain = load_table(save_table(sample_table(), joinpath(dir, "plain")))
            @test JDoEData.is_default(row_states(plain))
        end
    end

    if isdir(IMPORT_DIR)
        @testset "table operations: Bigclass goldens" begin
            BIG = ["name", "age", "sex", "height", "weight"]
            dt = read_table(joinpath(IMPORT_DIR, "Bigclass.txt"),
                            TextImportOptions(labels = false, column_names = BIG))
            @test n_rows(dt) == 40
            select_where!(dt, r -> r.age > 14; script = ":age > 14")
            @test n_selected(dt) == 13
            @test n_rows(subset_table(dt)) == 13
            select_where!(dt, r -> r.age >= 14; script = ":age >= 14")
            @test n_selected(dt) == 25
            s = summarize(dt; group = :sex, stats = [:mean => :height, :n => :height])
            @test s[:sex] == ["F", "M"] && s["N Rows"] == [18, 22] && s["N(height)"] == [18, 22]
            @test s["Mean(height)"][1] ≈ sum(dt[:height][dt[:sex] .== "F"]) / 18
        end
    end

    @testset "formula: lexer and parser" begin
        P = parse_formula
        @test P("1 + 2 * 3") == Expr(:call, :add, 1.0, Expr(:call, :multiply, 2.0, 3.0))
        @test P("(1 + 2) * 3") == Expr(:call, :multiply, Expr(:call, :add, 1.0, 2.0), 3.0)
        @test P("2 ^ 3 ^ 2") == Expr(:call, :power, 2.0, Expr(:call, :power, 3.0, 2.0))   # right-assoc
        @test P("-2 ^ 2") == Expr(:call, :minus, Expr(:call, :power, 2.0, 2.0))
        @test P("N Row()") == Expr(:call, :nrow)
        @test P("nrow()") == P("N ROW()") == P("N  Row ()")                         # name rules
        @test P(":BP PM - :BP AM") == Expr(:call, :subtract, Expr(:col, "BP PM"), Expr(:col, "BP AM"))
        @test P(":\"-neutral\"n") == Expr(:col, "-neutral")
        @test P("-:x") == Expr(:call, :minus, Expr(:col, "x"))
        @test P("t Density(:X, 5)") == Expr(:call, :tdensity, Expr(:col, "X"), 5.0)
        @test P("a = 1") == Expr(:call, :assign, :a, 1.0)
        lst = P("{1, \"two\", .}")        # `==` on Expr args would yield `missing` here
        @test lst.head === :list && lst.args[1] == 1.0 && lst.args[2] == "two" && lst.args[3] === missing
        @test P(":x[2]") == Expr(:index, Expr(:col, "x"), 2.0)
        @test P("If(1, 2, 3)") == Expr(:call, :if, 1.0, 2.0, 3.0)
        @test P("a == b & !c") == Expr(:call, :and, Expr(:call, :equal, :a, :b), Expr(:call, :not, :c))
        @test P("x || \"s\"") == Expr(:call, :concat, :x, "s")
        @test P("j = 2; j * 3") == Expr(:block, Expr(:call, :assign, :j, 2.0), Expr(:call, :multiply, :j, 3.0))
        @test P("1e-3") == 0.001 && P(".5") == 0.5 && P("\"a\\!\"b\"") == "a\"b"
        @test P("1 /* c */ + 2 // tail") == Expr(:call, :add, 1.0, 2.0)
        @test normalize_name("Col  Standardize") === :colstandardize

        for bad in ("", "1 +", "Foo(", "[1 2]", "1 2", ":", "\"open", "(1", "{1,", "1 +* 2", "Sqrt(1,,2)")
            @test_throws ArgumentError P(bad)
        end
        @test_throws ArgumentError P(":\"x\"")          # quoted name needs trailing n
    end

    @testset "formula: evaluation" begin
        T = DataTable("T"; columns = [
            Column("x", [1.0, 2.0, missing, 4.0]),
            Column("s", ["a b", "c d", "e f", "g h"]),
            Column("Dose", [1, 10, 100, 1000]),
            Column("BP PM", [120.0, 130.0, 125.0, 140.0]),
            Column("BP AM", [118.0, 128.0, 126.0, 135.0]),
        ])
        ev(t) = evaluate_formula(T, t)

        # arithmetic, precedence, missing propagation
        @test ev("2 + 3 * 4 ^ 2") == fill(50.0, 4)
        @test ev("-2 ^ 2") == fill(-4.0, 4)
        @test isequal(ev(":x + 1"), [2.0, 3.0, missing, 5.0])
        @test ev(":BP PM - :BP AM") == [2.0, 2.0, -1.0, 5.0]
        @test ev("100 / :Dose") == [100.0, 10.0, 1.0, 0.1]
        @test isequal(ev("1 / 0"), fill(missing, 4))                 # Inferred: division by zero → missing
        @test ev("Modulo(7, 3)") == fill(1.0, 4)
        @test ev("Round(2.567, 2)") == fill(2.57, 4)
        @test ev("Floor(2.7) + Ceiling(2.2)") == fill(5.0, 4)
        @test ev("Sqrt(16) + Exp(0) + Abs(-1)") == fill(6.0, 4)
        @test all(isapprox.(ev("Pi()"), π))
        @test isapprox(ev("Log(:Dose)")[2], log(10.0))
        @test isapprox(ev("Log(8, 2)")[1], 3.0) && ev("Log10(100)") == fill(2.0, 4)
        @test isequal(ev("Log(0)"), fill(missing, 4)) && isequal(ev("Sqrt(-1)"), fill(missing, 4))
        @test ev("Maximum(1, 5, 3) + Minimum(4, 2) + Mean(1, 2, 3) + Sum(1, 1)") == fill(11.0, 4)
        @test isapprox(ev("ArcSinH(0) + TanH(0) + Sin(0) + Cos(0)")[1], 1.0)

        # comparisons and logic yield 1/0; missing stays missing
        @test ev("1 < 2 & 2 < 1") == fill(0.0, 4)
        @test ev("0 | 1") == fill(1.0, 4) && ev("!0") == fill(1.0, 4)
        @test ev("\"a\" == \"a\"") == fill(1.0, 4) && ev("1 != 1") == fill(0.0, 4)
        @test isequal(ev(":x > 1"), [0.0, 1.0, missing, 1.0])
        @test ev("Is Missing(:x)") == [0.0, 0.0, 1.0, 0.0]
        @test isequal(ev("0 & :x"), fill(0.0, 4))                   # short-circuit beats missing
        @test isequal(ev("1 | :x"), fill(1.0, 4))
        @test isequal(ev("1 & :x"), [1.0, 1.0, missing, 1.0])
        @test isequal(ev("Empty()"), fill(missing, 4))

        # If / IfMZ / Match / MatchMZ (verified semantics: MZ treats a missing condition as 0)
        @test isequal(ev("If(:x > 1, \"big\", \"small\")"), ["small", "big", missing, "big"])
        @test isequal(ev("IfMZ(:x > 1, \"big\", \"small\")"), ["small", "big", "small", "big"])
        @test isequal(ev("If(:x > 3, \"huge\", :x > 1, \"big\", \"small\")"), ["small", "big", missing, "huge"])
        @test isequal(ev("If(:x > 10, 1)"), fill(missing, 4))      # no else → missing
        @test ev("Match(:s, \"a b\", 1, \"c d\", 2, 0)") == [1.0, 2.0, 0.0, 0.0]
        @test isequal(ev("Match(:x, 1, \"one\", 4, \"four\")"), ["one", missing, missing, "four"])
        @test ev("MatchMZ(:x, 0, 99, 4, 44, 0)") == [0.0, 0.0, 99.0, 44.0]
        @test isequal(ev("Match(:x, ., \"m\", \"n\")"), ["n", "n", "m", "n"])   # `.` literal matches missing

        # row context, indexing, Lag, Summation, Local, assignment
        @test ev("Row()") == [1.0, 2.0, 3.0, 4.0] && ev("N Row()") == fill(4.0, 4)
        @test isequal(ev(":x[2] + 0"), fill(2.0, 4)) && isequal(ev(":x[3]"), fill(missing, 4))
        @test isequal(ev("Lag(:x, 1)"), [missing, 1.0, 2.0, missing])
        @test isequal(ev("Lag(:x)"), ev("Lag(:x, 1)")) && isequal(ev("Lag(:x, -1)"), [2.0, missing, 4.0, missing])
        @test ev("Summation(i = 1, 3, i)") == fill(6.0, 4)
        @test ev("Summation(i = 1, 2, :x[i])") == fill(3.0, 4)
        @test isequal(ev("Summation(i = 1, 3, :x[i])"), fill(missing, 4))   # a missing term
        @test ev("Product(i = 1, 4, i)") == fill(24.0, 4)
        @test ev("Local({j}, j = 2; j * 3)") == fill(6.0, 4)
        @test ev("Local({j = 5}, j + Row())") == [6.0, 7.0, 8.0, 9.0]
        @test ev("a = 3; a * a") == fill(9.0, 4)

        # column aggregates (cached per evaluation)
        @test all(isapprox.(ev("Col Mean(:x)"), 7 / 3))
        @test ev("Col N(:x)") == fill(3.0, 4) && ev("Col N Missing(:x)") == fill(1.0, 4)
        @test ev("Col Sum(:x)") == fill(7.0, 4) && ev("Col Min(:x)") == fill(1.0, 4) && ev("Col Max(:x)") == fill(4.0, 4)
        @test ev("Col Quantile(:x, 0.5)") == fill(2.0, 4)
        @test isapprox(ev("Col Std Dev(:x)")[1], sqrt(((1 - 7/3)^2 + (2 - 7/3)^2 + (4 - 7/3)^2) / 2))
        z = ev("Col Standardize(:x)")
        @test ismissing(z[3])
        @test isapprox(sum(skipmissing(z)), 0; atol = 1e-12)
        @test isapprox(sqrt(sum(v^2 for v in skipmissing(z)) / 2), 1.0)

        # strings
        @test ev("Word(1, :s)") == ["a", "c", "e", "g"] && ev("Word(2, :s)") == ["b", "d", "f", "h"]
        @test ev("Word(-1, :s)") == ["b", "d", "f", "h"] && ev("Word(5, :s)") == fill("", 4)
        @test ev("Word(2, \"x.y\", \".\")") == fill("y", 4)
        @test ev("Char(:Dose)") == ["1", "10", "100", "1000"] && ev("Char(2.5)") == fill("2.5", 4)
        @test ev("Char(:x) || \"!\"")[3] == ".!"
        @test ev("Num(\"3.5\") + 1") == fill(4.5, 4) && isequal(ev("Num(\"abc\")"), fill(missing, 4))
        @test ev("\"a\" || \"b\"") == fill("ab", 4)
        @test ev("Format(3.14159, \"Fixed Dec\", 2)") == fill("3.14", 4)
        @test ev("Format(2, \"Best\")") == fill("2", 4)
        @test ev("Char(\"abcdef\", 3)") == fill("abc", 4)

        # random: explicit RNG makes columns reproducible
        r1 = evaluate_formula(T, "Random Uniform()"; rng = MersenneTwister(1))
        r2 = evaluate_formula(T, "Random Uniform()"; rng = MersenneTwister(1))
        @test r1 == r2 && all(0 .<= r1 .< 1) && length(unique(r1)) == 4
        @test ev("Random Uniform(5, 5)") == fill(5.0, 4) && ev("Random Normal(10, 0)") == fill(10.0, 4)
        @test all(ev("Random Weibull(2, 3)") .> 0)

        # errors
        @test_throws ArgumentError ev("Foo(1)")
        @test_throws ArgumentError ev(":nope")
        @test_throws ArgumentError ev("zz + 1")
        @test_throws ArgumentError ev("If(\"x\", 1)")
        @test_throws ArgumentError ev("Sqrt()")
        @test_throws ArgumentError ev(":x[9]")
        @test_throws ArgumentError ev("Lag(:x, \"a\")")
        @test_throws ArgumentError ev("Summation(1, 3, 1)")
        @test_throws ArgumentError ev("Col Mean(1)")
        @test_throws ArgumentError ev("Col Quantile(:x, 2)")
        @test_throws ArgumentError ev("Col Mean(:s)")
        @test_throws ArgumentError ev("1 == \"a\"")
        @test_throws ArgumentError ev("Format(1, \"Currency\")")
        @test_throws ArgumentError ev(":x[1, 2]")
        @test "Col Quantile" in list_formula_functions() && "If" in list_formula_functions()
    end

    @testset "formula columns, select_where! by text, .jdoe round-trip" begin
        T = DataTable("T"; columns = [Column("x", [1.0, 2.0, missing, 4.0])])
        s = add_formula_column!(T, "y", ":x * 2")
        @test s == "Data Table( \"T\" ) << New Column( \"y\", Formula( :x * 2 ) );"
        @test isequal(T[:y], [2.0, 4.0, missing, 8.0])
        @test get_property(column(T, :y), Formula).expr == ":x * 2"
        @test modeling_type(column(T, :y)) == :Continuous
        @test_throws ArgumentError add_formula_column!(T, "y", "1")
        @test_throws ArgumentError add_formula_column!(T, "z", ":nope")

        @test select_where!(T, ":x >= 2") == "Data Table( \"T\" ) << Select Where( :x >= 2 );"
        @test selected_rows(T) == [2, 4]
        select_where!(T, "Is Missing(:x)")
        @test selected_rows(T) == [3]

        # formula columns re-evaluate from stored text, left to right
        add_formula_column!(T, "z", ":y + 1")
        T.columns[1] = Column("x", [10.0, 20.0, 30.0, 40.0])
        refresh_formulas!(T)
        @test T[:y] == [20.0, 40.0, 60.0, 80.0] && T[:z] == [21.0, 41.0, 61.0, 81.0]

        mktempdir() do dir
            back = load_table(save_table(T, joinpath(dir, "f")))
            @test get_property(column(back, :y), Formula).expr == ":x * 2"
            back.columns[1] = Column("x", [1.0, 1.0, 1.0, 1.0])
            refresh_formulas!(back)
            @test back[:y] == fill(2.0, 4) && back[:z] == fill(3.0, 4)
        end

        # a formula column survives subset_table and keeps its property
        sub = subset_table(T; rows = [1, 2])
        @test get_property(column(sub, :y), Formula).expr == ":x * 2"
    end

    if isdir(IMPORT_DIR)
        @testset "formula: Bigclass goldens" begin
            BIG = ["name", "age", "sex", "height", "weight"]
            bc = read_table(joinpath(IMPORT_DIR, "Bigclass.txt"),
                            TextImportOptions(labels = false, column_names = BIG))
            add_formula_column!(bc, "old", "If(:age > 14, 1, 0)")
            @test sum(bc[:old]) == 13
            @test select_where!(bc, ":age > 14 & :sex == \"F\"") isa String
            @test n_selected(bc) == count(i -> bc[:age][i] > 14 && bc[:sex][i] == "F", 1:40)
            z = evaluate_formula(bc, "Col Standardize(:height)")
            @test isapprox(sum(z), 0; atol = 1e-9)
            @test evaluate_formula(bc, "Col N(:height)") == fill(40.0, 40)
            @test evaluate_formula(bc, "Word(1, :name)") == bc[:name]
        end
    end

    @testset "rename_column! / sort_rows!" begin
        dt = DataTable("S"; columns = [Column("a", [3.0, missing, 1.0, 2.0]),
                                       Column("b", ["x", "y", "z", "w"])])
        dt.row_states.selected[2] = true
        dt.row_states.excluded[1] = true

        @test occursin("Set Name", rename_column!(dt, "b", "B 2"))
        @test column_names(dt) == ["a", "B 2"]
        @test dt[Symbol("B 2")] == ["x", "y", "z", "w"]
        @test modeling_type(column(dt, Symbol("B 2"))) == :Nominal
        @test rename_column!(dt, "a", "a") isa String          # no-op rename
        @test column_names(dt) == ["a", "B 2"]
        @test_throws ArgumentError rename_column!(dt, "nope", "q")
        @test_throws ArgumentError rename_column!(dt, "a", "B 2")
        @test_throws ArgumentError rename_column!(dt, "a", "   ")
        @test column_names(dt) == ["a", "B 2"]

        @test sort_rows!(dt, "a") ==
              "Data Table( \"S\" ) << Sort( By( :a ), Order( Ascending ), Replace Table );"
        @test isequal(dt[:a], [1.0, 2.0, 3.0, missing])        # missing sorts last
        @test dt[Symbol("B 2")] == ["z", "w", "x", "y"]
        @test dt.row_states.selected == Bool[0, 0, 0, 1]        # states follow rows
        @test dt.row_states.excluded == Bool[0, 0, 1, 0]

        @test occursin("Descending", sort_rows!(dt, ["a", Symbol("B 2")]; descending = true))
        @test isequal(dt[:a], [3.0, 2.0, 1.0, missing])
        @test dt[Symbol("B 2")] == ["x", "w", "z", "y"]
        @test_throws ArgumentError sort_rows!(dt, "nope")
        @test_throws ArgumentError sort_rows!(dt, Symbol[])
    end

    @testset "file URLs" begin
        @test url_to_path("file:///home/u/my%20data.csv") == "/home/u/my data.csv"
        @test url_to_path("file:///C:/data/a.csv") == "C:/data/a.csv"
        @test url_to_path("file:///tmp/%E4%B8%AD.csv") == "/tmp/中.csv"
        @test url_to_path("  /plain/path.csv ") == "/plain/path.csv"
        @test url_to_path("file:///100%/x.csv") == "/100%/x.csv"
    end
end
