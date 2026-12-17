using Test, QingFeng, QFCore, QFData

@testset "Column width scan: full column, bounded batches, read-only" begin
    mktempdir() do directory
        withenv("XDG_CONFIG_HOME"=>directory) do
            texts = Union{Missing,String}["row $i" for i in 1:2050]
            texts[2] = missing
            texts[end] = "培养阶段 🧪\0long identifier on the last page"
            table = DataTable("Sizing"; columns=[Column("Name", texts),Column("Numeric",collect(1.0:2050.0))])
            table.row_states.excluded[end]=true
            table.row_states.selected[4]=true
            QingFeng.SESSION[]=Session(table,"",String[])
            call(req)=QingFeng.desktop_dispatch(QingFeng._desktop_native(req))
            snapshot=call(Dict("op"=>"refresh"))["snapshot"]
            generation=snapshot["table_generation"]
            @test call(Dict("op"=>"page","offset"=>100))["ok"]
            request=Dict{String,Any}("op"=>"column_width_values","column"=>"Name","table_generation"=>generation,"limit"=>1000)
            gathered=String[]
            for (offset,expected) in [(0,1000),(1000,1000),(2000,50)]
                result=call(merge(request,Dict("offset"=>offset)))
                @test result["ok"] && !haskey(result,"snapshot")
                data=result["data"]
                @test length(data["values"])==expected
                @test data["next_offset"]==offset+expected && data["total"]==2050
                append!(gathered,data["values"])
            end
            @test gathered[2]=="" && gathered[end]==texts[end]
            @test call(merge(request,Dict("offset"=>2050)))["data"]["values"]==String[]
            @test call(merge(request,Dict("column"=>"Numeric","offset"=>2049)))["data"]["values"]==["2050.0"]
            for bad in [Dict("offset"=>2051),Dict("limit"=>1001),Dict("limit"=>0),Dict("column"=>"absent"),Dict("table_generation"=>generation+1)]
                @test !call(merge(request,bad))["ok"]
            end
            @test QingFeng.SESSION[].table===table && isequal(table["Name"],texts)
            @test table.row_states.excluded[end] && table.row_states.selected[4]
            @test QingFeng._DESKTOP_OFFSET[]==100 && isempty(QingFeng.SESSION[].script)
        end
    end
end
