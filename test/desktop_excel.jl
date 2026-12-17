using Test, QingFeng, QFData

isfile(joinpath(@__DIR__,"..","examples","bioprocess-timing","day14-raw.xlsx")) &&
@testset "Excel wizard preview, import and original-data preservation" begin
    mktempdir() do dir
        withenv("XDG_CONFIG_HOME"=>dir) do
            call(req) = QingFeng.desktop_dispatch(req)
            @test call(Dict("op"=>"new","title"=>"Original"))["ok"]
            current = QingFeng.SESSION[].table
            generation = call(Dict("op"=>"refresh"))["snapshot"]["table_generation"]
            source = joinpath(@__DIR__,"..","examples","bioprocess-timing","day14-raw.xlsx")
            path = joinpath(dir,"raw.xlsx"); cp(source,path)
            digest = bytes2hex(QFData.SHA.sha256(read(path)))
            base = Dict{String,Any}("path"=>path,"table_generation"=>generation)
            getsource = call(merge(base,Dict("op"=>"excel_import_source")))
            @test getsource["ok"]
            @test getsource["data"]["sheets"] == ["TREM_iDOE_long_pub(D14)"]
            @test QingFeng.SESSION[].table === current
            request = merge(base,Dict{String,Any}("sheet"=>"TREM_iDOE_long_pub(D14)",
                "settings"=>Dict{String,Any}(),"revision"=>1,"show_all_rows"=>true))
            @test !call(merge(request,Dict("op"=>"excel_import_run")))["ok"]
            preview = call(merge(request,Dict("op"=>"excel_import_preview")))
            @test preview["ok"]
            data = preview["data"]
            @test (data["total_rows"], data["total_columns"]) == (78,20)
            @test length(data["rows"]) == 78 && data["source_rows"] == collect(2:79)
            @test data["rows"][1][1:4] == ["1","1","14.0","-1.0"]
            @test data["columns"][end] == "Lactate"
            cached_source = QingFeng._DESKTOP_EXCEL_SOURCE[].source
            reviewed = QingFeng._DESKTOP_EXCEL_PREVIEW[].table
            display_only = call(merge(request, Dict("op"=>"excel_import_preview", "show_all_rows"=>false)))
            @test display_only["ok"] && length(display_only["data"]["rows"]) == 50
            @test QingFeng._DESKTOP_EXCEL_PREVIEW[].table === reviewed
            expanded = call(merge(request, Dict("op"=>"excel_import_preview", "settings"=>Dict("suppress_empty_columns"=>false))))
            @test expanded["ok"] && expanded["data"]["total_columns"] == 95
            @test QingFeng._DESKTOP_EXCEL_SOURCE[].source === cached_source
            @test call(merge(request, Dict("op"=>"excel_import_preview")))["ok"]
            @test QingFeng.SESSION[].table === current && n_rows(current) == 0
            @test isempty(QingFeng.qf_recent_files())
            @test !call(merge(request,Dict("op"=>"excel_import_run","revision"=>2)))["ok"]
            @test !call(merge(request,Dict("op"=>"excel_import_run","settings"=>Dict("headers"=>false))))["ok"]
            bad = call(merge(request,Dict("op"=>"excel_import_preview","settings"=>Dict("data_start"=>1))))
            @test !bad["ok"] && QingFeng.SESSION[].table === current
            @test !call(merge(request,Dict("op"=>"excel_import_run")))["ok"]
            @test call(merge(request,Dict("op"=>"excel_import_preview")))["ok"]
            # Import must revalidate the workbook reviewed, without publishing partial data.
            open(path,"a") do io; write(io,UInt8(0)); end
            @test !call(merge(request,Dict("op"=>"excel_import_run")))["ok"]
            @test QingFeng.SESSION[].table === current
            updated = deepcopy(reviewed)
            updated.columns[1].data[1] = "Modified"
            QingFeng._optional_call(:QFConnectors, :write_excel, updated, path)
            changed = call(merge(request, Dict("op"=>"excel_import_preview")))
            @test changed["ok"] && changed["data"]["rows"][1][1] == "Modified"
            @test QingFeng._DESKTOP_EXCEL_SOURCE[].source !== cached_source
            @test QingFeng._DESKTOP_EXCEL_PREVIEW[].digest != digest
            cp(source,path;force=true)
            small = call(merge(request,Dict("op"=>"excel_import_preview","show_all_rows"=>false)))
            @test small["ok"] && length(small["data"]["rows"]) == 50
            @test small["data"]["preview_truncated"] && small["data"]["total_rows"] == 78
            @test call(merge(request,Dict("op"=>"excel_import_preview")))["ok"]
            imported = call(merge(request,Dict("op"=>"excel_import_run")))
            @test imported["ok"]
            table = QingFeng.SESSION[].table
            @test table !== current && n_rows(table) == 78 && n_cols(table) == 20
            @test QingFeng._DESKTOP_EXCEL_SOURCE[] === nothing
            @test count(table.row_states.excluded) == 0
            @test table.columns[1].modeling_type == :Nominal && table.columns[2].modeling_type == :Nominal
            @test count(ismissing,table["HMW"]) == count(ismissing,table["Oligo"]) == 3
            original = read_jmp(joinpath(@__DIR__,"..","examples","bioprocess-timing","author-day14.jmp"))
            for name in ["T1","T2","T3","DO1","DO2","DO3","SCD","Feed","SCD_actual","Viability","Titer","LMW","HMW","APG","BPG","Oligo","Lactate"]
                @test isequal(table[name],original[name])
            end
            @test table.metadata["excel_import"]["source_sha256"] == digest
            @test bytes2hex(QFData.SHA.sha256(read(path))) == digest
            @test !call(merge(request,Dict("op"=>"excel_import_run")))["ok"]
            saved = joinpath(dir,"imported.qf")
            @test call(Dict("op"=>"save","path"=>saved))["ok"]
            @test call(Dict("op"=>"open","path"=>saved))["ok"]
            restored=QingFeng.SESSION[].table
            @test restored.metadata["excel_import"] == table.metadata["excel_import"]
            @test all(isequal(a.data,b.data) for (a,b) in zip(restored.columns,table.columns))
            @test !call(merge(base,Dict("op"=>"excel_import_source")))["ok"]
        end
    end
end
