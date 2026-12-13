@testset "bounded JMP import" begin
    fixture = joinpath(@__DIR__, "fixtures", "jmp_format7_subset.jmp")
    dt = read_jmp(fixture)
    @test n_rows(dt) == 78 && n_cols(dt) == 6
    @test column_names(dt) == ["Block", "Type", "Bioreactor", "T1", "HMW", "Pred Formula Lactate_pd"]
    @test dt["Block"][75:78] == fill("Validation", 4)
    @test dt["Type"][1:74] == fill("Model building", 74)
    @test dt["Type"][75:78] == fill("Validation", 4)
    @test dt["Bioreactor"][[1, 51, 52, 78]] == ["1", "51", "53", "79"]
    @test dt["T1"][1:4] == [-1, 1, 1, 1]
    @test dt["HMW"][1:4] ≈ [-0.34506463881012683, 0.9228858495898735, 2.1705565663898736, 0.6774468892898731]
    @test count(ismissing, dt["HMW"]) == 3
    @test dt["Pred Formula Lactate_pd"][1] ≈ 1.1009847558065042
    @test modeling_type(column(dt, "Block")) == :Nominal
    @test modeling_type(column(dt, "T1")) == :Continuous
    @test !has_property(column(dt, "Pred Formula Lactate_pd"), Formula)
    @test any(s -> startswith(s, "Formula("), dt.metadata["jmp"]["columns"][6]["properties"])
    @test length(dt.table_scripts) == 1 && dt.table_scripts[1].name == "Source"
    @test source_script(dt) == "Data Table(\"TREM_iDOE_long_pubV2\") << Subset(Visible Rows, Selected columns only(0))"
    @test dt.metadata["jmp"]["scripts_executed"] === false
    @test dt.metadata["jmp"]["row_states_applied"] === false
    @test !isempty(dt.metadata["import_warnings"])
    @test "JMP formulas are stored as cached values and are not recalculated." in dt.metadata["import_warnings"]
    @test all(isempty, (excluded_rows(dt), hidden_rows(dt), selected_rows(dt)))
    @test isequal(read_table(fixture)["HMW"], dt["HMW"])
    @test_throws ArgumentError read_table(fixture, TextImportOptions())
    @test_throws ArgumentError read_jmp(fixture; max_bytes = 100)
    @test_throws ArgumentError read_jmp(fixture; max_cells = 100)
    @test_throws ArgumentError read_jmp(fixture; max_cells = -1)

    # The stored prediction formula is retained without attempting to run its
    # unsupported JSL functions; cached measurements and metadata round-trip.
    mktempdir() do dir
        back = load_table(save_table(dt, joinpath(dir, "case.jdoe")))
        @test isequal(back["HMW"], dt["HMW"])
        @test back.metadata["jmp"] == dt.metadata["jmp"]
        @test !has_property(column(back, "Pred Formula Lactate_pd"), Formula)
        @test refresh_formulas!(back) === back

        original = read(fixture)
        function rejects(change)
            bytes = copy(original)
            change(bytes)
            path = joinpath(dir, "broken.jmp")
            write(path, bytes)
            @test_throws ArgumentError read_jmp(path)
        end
        rejects(b -> resize!(b, 363))
        rejects(b -> resize!(b, length(b) - 1))
        rejects(b -> (b[1] = 0x00))                         # different compatibility profile
        rejects(b -> (b[365] = 0x08))                      # unknown format version
        rejects(b -> (b[383:384] .= 0xff))                 # TLV count exceeds section
        rejects(b -> (b[385:388] .= 0xff))                 # oversized table metadata
        directory = dt.metadata["jmp"]["column_directory_offset"]
        rejects(b -> (b[directory+5:directory+12] .= 0xff)) # invalid first column offset
        cols = dt.metadata["jmp"]["columns"]
        rejects(b -> (b[cols[1]["data_offset"]+1] = 0xff)) # invalid UTF-8
        rejects(b -> (b[cols[2]["data_offset"]+9] = 0x02)) # unknown variable-length encoding
        rejects(b -> (b[cols[2]["data_offset"]+14] = 0xff)) # row length exceeds maximum
        rejects(b -> (b[cols[4]["offset"]+5] = 0x03))       # unknown numeric storage
    end
end

# Operator-supplied original is optional: the checked-in subset above exercises
# all observed data encodings without requiring the user's home directory.
if haskey(ENV, "JDOE_JMP_CASE_PATH")
    @testset "original bioprocess JMP case" begin
        dt = read_jmp(ENV["JDOE_JMP_CASE_PATH"])
        @test dt.metadata["jmp"]["sha256"] == "312d46829aa5be65a8407d922c19093c374fa95e07a7483a9e789ded3bcf15d8"
        @test n_rows(dt) == 78 && n_cols(dt) == 99
        @test dt["Culture Day"] == fill(14.0, 78)
        @test length(dt.table_scripts) == 9
        @test dt.table_scripts[6].name == "Profiler: Phase_dependent"
        @test dt.table_scripts[8].name == "Profiler: Static"
        @test all(c -> !has_property(c, Formula), dt.columns)
        @test count(c -> any(s -> startswith(s, "Formula("), c["properties"]),
                    dt.metadata["jmp"]["columns"]) == 76
        @test count(ismissing, dt["HMW"]) == 3 && count(ismissing, dt["Oligo"]) == 3
        @test dt["Viability"][1] ≈ -21.274390243902445
        @test dt["Titer"][1] ≈ -3283.3048780487807
        @test dt.metadata["jmp"]["column_directory_offset"] == 41855
        @test dt.metadata["jmp"]["columns"][1]["offset"] == 42651
    end
end
