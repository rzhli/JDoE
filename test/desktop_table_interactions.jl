using Test, QingFeng, QFCore, QFData

@testset "Table filter views preserve source rows and analysis state" begin
    mktempdir() do directory
        withenv("XDG_CONFIG_HOME"=>directory) do
            block=Union{Missing,String}["1" for _ in 1:48]
            append!(block, fill("2",23)); append!(block,fill("0",3)); append!(block,fill("Validation",4))
            table=DataTable("Rows";columns=[Column("Block",block),Column("Value",Union{Missing,Float64}[1:78;]),Column("Text",Union{Missing,String}["a" for _ in 1:78])])
            table.row_states.selected[16]=true; table.row_states.excluded[2]=true
            QingFeng.SESSION[]=Session(table,"",String[])
            QingFeng._DESKTOP_OFFSET[]=0  # an earlier suite in the same process may have paged
            call(req)=QingFeng.desktop_dispatch(QingFeng._desktop_native(req))
            gen=call(Dict("op"=>"refresh"))["snapshot"]["table_generation"]
            report=AnalysisReport(:Distribution,Dict(),OutlineNode("Existing",[TextNode("Preserve while viewing.")]))
            QingFeng.LAST_REPORT[]=report
            base=Dict{String,Any}("op"=>"table_filter","table_generation"=>gen,"terms"=>[Dict("column"=>"Block","values"=>String[])])
            initial=call(base)
            @test initial["ok"] && !haskey(initial,"snapshot")
            @test Dict(x["label"]=>x["count"] for x in initial["data"]["groups"][1]["levels"])==Dict("0"=>3,"1"=>48,"2"=>23,"Validation"=>4)
            selected=merge(base,Dict("terms"=>[Dict("column"=>"Block","values"=>["v:Validation"])]))
            view=call(selected)["data"]
            @test view["row_ids"]==[75,76,77,78] && view["page"]["total"]==4
            @test call(merge(selected,Dict("invert"=>true)))["data"]["page"]["total"]==74
            combined=merge(base,Dict("terms"=>[Dict("column"=>"Block","values"=>["v:Validation"]),Dict("column"=>"Value","values"=>["v:1.0"])],"join"=>"and"))
            @test call(combined)["data"]["page"]["total"]==0
            @test call(merge(combined,Dict("join"=>"or")))["data"]["page"]["total"]==5
            @test call(merge(selected,Dict("offset"=>2,"limit"=>2)))["data"]["row_ids"]==[77,78]
            @test QingFeng._DESKTOP_OFFSET[]==0 && count(table.row_states.excluded)==1 && count(table.row_states.selected)==1
            @test isempty(QingFeng.SESSION[].script) && QingFeng.LAST_REPORT[] === report
            @test call(merge(selected,Dict("op"=>"table_filter_save","name"=>"Validation view")))["ok"]
            @test QingFeng.LAST_REPORT[] === report
            path=joinpath(directory,"view.qf")
            @test call(Dict("op"=>"save","path"=>path))["ok"]
            reopened=call(Dict("op"=>"open","path"=>path))
            @test reopened["snapshot"]["filter_views"][1]["name"]=="Validation view"
            @test reopened["snapshot"]["page"]["total"]==78 && reopened["snapshot"]["rows_panel"]["excluded"]==1
            @test !call(selected)["ok"] # stale table version
            gen=reopened["snapshot"]["table_generation"]
            table=QingFeng.SESSION[].table
            editor=Dict{String,Any}("op"=>"row_editor","table_generation"=>gen,"row"=>16)
            data=call(editor)["data"]
            @test data["cells"]==["1","16.0","a"] && data["selected_rows"]==[16]
            QingFeng.LAST_REPORT[]=report
            script=copy(QingFeng.SESSION[].script)
            changes=[Dict("column"=>"Text","before"=>"a","value"=>"edited"),Dict("column"=>"Value","before"=>"16.0","value"=>"not numeric")]
            @test !call(merge(editor,Dict("action"=>"save","changes"=>changes)))["ok"]
            @test table["Text"][16]=="a" && table["Value"][16]==16.0 && QingFeng.SESSION[].script==script
            @test QingFeng.LAST_REPORT[] === report
            changes[2]["value"]="23.5"
            edited=call(merge(editor,Dict("action"=>"save","changes"=>changes,"target"=>17)))
            @test edited["ok"] && edited["data"]["changed"] && edited["data"]["row"]==17
            @test table["Text"][16]=="edited" && table["Value"][16]==23.5 && QingFeng.LAST_REPORT[] === nothing
            @test !call(merge(editor,Dict("action"=>"save","changes"=>changes)))["ok"] # conflict
            @test call(merge(editor,Dict("action"=>"add")))["data"]["row"]==79
            @test n_rows(table)==79 && ismissing(table["Value"][79])
            @test count(table.row_states.excluded)==1 && count(table.row_states.selected)==1
            for bad in [Dict("row"=>0),Dict("row"=>80),Dict("table_generation"=>gen-1)]
                @test !call(merge(editor,bad))["ok"]
            end
            table["Text"][1]=missing;table["Text"][2]=""
            base["table_generation"]=gen
            for (key,expected) in [("m:",[1,79]),("v:",[2])]
                result=call(merge(base,Dict("terms"=>[Dict("column"=>"Text","values"=>[key])])))
                @test result["ok"] && result["data"]["row_ids"]==expected
            end
            @test call(Dict("op"=>"save","path"=>path))["ok"]
            @test call(Dict("op"=>"open","path"=>path))["ok"]
            @test QingFeng.SESSION[].table["Value"][16]==23.5 && QingFeng.SESSION[].table["Text"][16]=="edited"
            table=QingFeng.SESSION[].table
            gen=QingFeng._DESKTOP_TABLE_GENERATION[]
            set_property!(table,"Value",Formula(":missing_column + 1"))
            request=Dict{String,Any}("op"=>"row_editor","table_generation"=>gen,"row"=>16,"action"=>"save",
                "changes"=>[Dict("column"=>"Value","before"=>"23.5","value"=>"8")])
            @test !call(request)["ok"] && table["Value"][16]==23.5
            request["changes"]=[Dict("column"=>"Text","before"=>"edited","value"=>"must not commit")]
            script=copy(QingFeng.SESSION[].script)
            @test !call(request)["ok"] && table["Text"][16]=="edited" && QingFeng.SESSION[].script==script
        end
    end
end
