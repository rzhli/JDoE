# Run in a fresh process: the regular suite intentionally imports rendering
# and connector packages, which would mask eager-loading regressions here.
using Test
using QingFeng

loaded(name) = any(id -> id.name == name, keys(Base.loaded_modules))
request(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k, v) in kwargs)...)))

mktempdir() do directory
    withenv("XDG_CONFIG_HOME" => directory, "XDG_CACHE_HOME" => directory) do
        @testset "startup cache and lazy desktop services" begin
            for name in ("QFGraph", "CairoMakie", "QFConnectors", "HDF5", "ODBC", "Turing")
                @test !loaded(name)
            end
            # Without the dependency system image the optional back ends bring
            # CairoMakie and the file drivers with them, so nothing is preloaded.
            @test !QingFeng._dependencies_loaded(:QFGraph)
            @test !QingFeng._dependencies_loaded(:QFConnectors)
            @test isempty(QingFeng.desktop_preload!())
            @test QingFeng._PRELOAD[] === nothing
            initial = request("init")
            @test initial["ok"]
            @test !initial["snapshot"]["loaded"]
            @test isempty(QingFeng.SESSION[].script)
            @test initial["snapshot"]["table_generation"] == 0
            @test isempty(initial["snapshot"]["recent_files"])
            @test request("new")["ok"]
            @test request("set_cell"; row = 1, column = "Column 1", value = "12.5", grow = true)["ok"]
            native = joinpath(directory, "entry.qf")
            @test request("save"; path = native)["ok"]
            @test request("open"; path = native)["snapshot"]["page"]["rows"] == [["12.5"]]
            csv = joinpath(directory, "sample.csv")
            write(csv, "Value,Group\n1,A\n2,B\n3,A\n4,B\n")
            @test request("open"; path = csv)["snapshot"]["page"]["total"] == 4
            @test !loaded("QFGraph")
            @test !loaded("QFConnectors")
            # Keep one task alive while dependencies become available, as jlrs
            # does. First-use methods must cross the world-age boundary.
            fetch(@async begin
                plot = request("launch"; platform = "Distribution", roles = Dict("y" => ["Value"]))
                @test plot["ok"]
                @test plot["snapshot"]["plot_error"] == ""
                @test !isempty(plot["snapshot"]["plot_paths"])
                @test loaded("QFGraph")
                @test !loaded("QFConnectors")
                excel = joinpath(directory, "data.xlsx")
                @test request("export"; path = excel)["ok"]
                @test loaded("QFConnectors")
                @test request("open"; path = excel)["snapshot"]["page"]["total"] == 4
            end)
        end
    end
end
