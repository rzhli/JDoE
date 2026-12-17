using Test, QingFeng, QFData, QFStats
sim_call(op; kwargs...) = QingFeng.desktop_dispatch(QingFeng._desktop_native(Dict{String,Any}("op"=>op,(String(k)=>v for (k,v) in kwargs)...)))
function sim_ok(op; kwargs...)
    result=sim_call(op;kwargs...)
    result["ok"] || error(result["error"])
    return get(result,"data",nothing)
end
withenv("XDG_CONFIG_HOME"=>mktempdir()) do
    @testset "Easy DOE simulation calculations, validation and provenance" begin
        sim_ok("new");active=QingFeng.SESSION[].table
        factors=[Dict("name"=>"X1","kind"=>"continuous","low"=>10,"high"=>20),
            Dict("name"=>"X2","kind"=>"continuous","low"=>-1,"high"=>1)]
        responses=[Dict("name"=>"Y","goal"=>"maximize"),Dict("name"=>"Z","goal"=>"minimize")]
        p=sim_ok("easy_doe_preview";factors,responses,model="partial_interactions",runs=12,starts=2,seed=37)
        id=p["preview_id"];d=sim_ok("easy_doe_data";preview_id=id)
        @test d["simulation"]["terms"]==["Intercept","X1","X2","X1*X2"]
        @test isempty(d["simulated_responses"])
        coefficients=Dict("Y"=>[10,2,-3,8],"Z"=>[4,0,0,0])
        d=sim_ok("easy_doe_simulate";preview_id=id,coefficients,sigma=0,seed=13)
        rows=QingFeng._EASY_DESIGN[].result.rows
        @test column(QingFeng._EASY_DATA[].table,"Y").data ≈ [10+2x[1]-3x[2]+8x[1]*x[2] for x in rows]
        @test column(QingFeng._EASY_DATA[].table,"Z").data == fill(4.,12)
        @test d["simulated_responses"]==["Y","Z"]
        @test QingFeng.SESSION[].table === active
        before=deepcopy(d["rows"])
        @test !sim_call("easy_doe_simulate";preview_id=id,coefficients,sigma=1,seed=13)["ok"]
        for args in [(sigma=-1,coefficients=coefficients),(sigma=1,coefficients=Dict("Y"=>[0,1],"Z"=>[0,0,0,0])),
                     (sigma=1,coefficients=Dict("Y"=>[1,2,3,4],"Z"=>[0,Inf,0,0]))]
            @test !sim_call("easy_doe_simulate";preview_id=id,args...,seed=13,overwrite=true)["ok"]
            @test sim_ok("easy_doe_data";preview_id=id)["rows"]==before
        end
        noisy=sim_ok("easy_doe_simulate";preview_id=id,coefficients,sigma=0.25,seed=13,overwrite=true)
        @test noisy["rows"]!=before
        @test sim_ok("easy_doe_simulate";preview_id=id,coefficients,sigma=0.25,seed=13,overwrite=true)["rows"]==noisy["rows"]
        random=sim_ok("easy_doe_random_coefficients";preview_id=id,seed=91)
        @test random==sim_ok("easy_doe_random_coefficients";preview_id=id,seed=91)
        @test length(random["coefficients"]["Y"])==4
        @test sim_ok("easy_doe_data";preview_id=id)["rows"]==noisy["rows"]
        fit=sim_ok("easy_doe_analyze";preview_id=id,response="Y")
        @test occursin("simulated data",fit["report_text"])
        sim_ok("easy_doe_set_cell";preview_id=id,row=1,column="Y",value="25")
        @test QingFeng._EASY_DATA[].table.metadata["easy_doe_response_sources"]["Y"][1]=="measured"
        @test !sim_call("easy_doe_predict";preview_id=id,response="Y",settings=Dict("X1"=>15,"X2"=>0))["ok"]
        sim_ok("easy_doe_export";preview_id=id)
        path=joinpath(mktempdir(),"simulated.qf");sim_ok("save";path)
        loaded=sim_ok("easy_doe_load_design";path)
        @test loaded["data"]["simulation"]["coefficients"]==coefficients
        @test loaded["data"]["simulation"]["seed"]==13
        @test loaded["data"]["simulated_responses"]==["Y","Z"]
        @test loaded["data"]["rows"][1][1]=="25.0"
    end
    @testset "Simulation uses quadratic and complete nominal contrast terms" begin
        factors=[Dict("name"=>"X","kind"=>"continuous","low"=>-2,"high"=>2),
            Dict("name"=>"C","kind"=>"categorical","levels"=>["a","b","c"])]
        responses=[Dict("name"=>"Y","goal"=>"maximize")]
        p=sim_ok("easy_doe_preview";factors,responses,model="rsm",runs=16,starts=2)
        id=p["preview_id"];d=sim_ok("easy_doe_data";preview_id=id)
        @test length(d["simulation"]["terms"])==7
        terms=QingFeng._easy_simulation_terms(QingFeng._EASY_DESIGN[])
        X,_=model_matrix(QingFeng._EASY_DESIGN[].result.rows,QingFeng._EASY_DESIGN[].result.factors,terms)
        coefficients=Dict("Y"=>[2,1,3,-2,4,-3,5])
        sim_ok("easy_doe_simulate";preview_id=id,coefficients,sigma=0)
        @test column(QingFeng._EASY_DATA[].table,"Y").data ≈ X*coefficients["Y"]
    end
end
