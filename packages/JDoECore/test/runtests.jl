using Test
using JDoECore

@testset "JDoECore" begin
    @testset "report tree" begin
        t = TableNode(["A", "B"], [[1, 2.5], [3, missing]])
        @test t.columns == ["A", "B"]
        @test t.rows[2][1] == 3
        @test ismissing(t.rows[2][2])
        o = OutlineNode("Section", ReportNode[t])
        @test o.text == "Section"
        @test length(o.children) == 1
        p = PlotNode(PlotSpec(:scatter; data = Dict("x" => [1, 2])))
        @test p.spec.kind === :scatter
    end

    @testset "rendering" begin
        r = AnalysisReport(:Distribution, Dict(:Y => [:x]),
                           OutlineNode("Distribution", ReportNode[
                               TitleNode("Distribution"),
                               TableNode(["Col", "Mean"], [[:x, 3.0]]),
                               OutlineNode("Nested", ReportNode[TextNode("hi")]),
                           ]); script = ["Distribution( Y( :x ) );"])
        txt = render_text(r)
        @test occursin("Platform: Distribution", txt)
        @test occursin("Col", txt)
        @test occursin("x", txt)
        @test occursin("Nested", txt)
        @test occursin("  hi", txt)
        @test startswith(sprint(show, MIME"text/plain"(), r),
                         "Platform: Distribution")
        @test startswith(sprint(show, r), "AnalysisReport(Distribution")
    end

    @testset "number formatting" begin
        @test format_number(3) == "3"
        @test format_number(3.0) == "3"
        @test format_number(1 / 3) == "0.333333"
        @test format_number(missing) == "."
        @test format_number(NaN) == "."
        @test format_number(Inf) == "."
        @test format_pvalue(0.00001) == "<0.0001"
        @test format_pvalue(0.0421) == "0.0421"
        @test format_pvalue(missing) == "."
    end

    @testset "session" begin
        s = Session()
        @test_throws ArgumentError require_table(s)
        record!(s, "Open( \"a.csv\" );")
        record!(s, ["Distribution( Y( :x ) );", "Done;"])
        @test length(script_log(s)) == 3
        @test script_log(s)[2] == "Distribution( Y( :x ) );"
        s.table = :a_table
        @test require_table(s) === :a_table
    end
end
