using Test
using JDoECore
using JDoEData
using JDoEScript
using JDoEPlatforms
using JDoEDoc

const VAULT = "/home/custompkgs/JDoE/JMP"

_has_item(f, items) = any(i -> f(i) || (i isa OutlineNode && _has_item(f, i.children)), items)

@testset "JDoEDoc" begin
    @testset "journal: synthetic" begin
        dt = sample_table()
        rep = run_platform(:Distribution, dt, RoleSpec(y = [:Yield]))
        j = Journal(title = "Demo")
        append!(j, rep)
        append!(j, "Some note")
        txt = journal_text(j)
        @test startswith(txt, "// JDoE journal")
        j2 = journal_from_text(txt)
        @test length(j2.items) == 2
        @test j2.items[1] isa OutlineNode
        @test j2.items[1].text == "Distribution"
        @test j2.items[2] isa TextNode && j2.items[2].text == "Some note"

        j3 = Journal()
        append!(j3, TableNode(["a", "b"], Any[Any[1.0, "x"], Any[missing, 2.0]]))
        t = journal_from_text(journal_text(j3)).items[1]
        @test t isa TableNode
        @test t.columns == ["a", "b"]
        @test t.rows[1][2] == "x"
        @test t.rows[2][1] === missing

        dir = mktempdir()
        path = joinpath(dir, "demo.jdoejrn")
        save_journal(j2, path)
        j5 = load_journal(path)
        @test length(j5.items) == length(j2.items)
        @test j5.items[1].text == j2.items[1].text

        j6 = Journal()
        append!(j6, PictureNode(UInt8[0x89, 0x50, 0x4e, 0x47]))
        j7 = journal_from_text(journal_text(j6))
        @test j7.items[1] isa PictureNode
        @test j7.items[1].png == UInt8[0x89, 0x50, 0x4e, 0x47]
    end

    @testset "journal: reference sample" begin
        path = joinpath(VAULT, "Samples/STIPS/White_Polymer.jrn")
        isfile(path) || return
        j = load_journal(path)
        @test length(j.items) > 5
        @test _has_item(i -> i isa PictureNode, j.items)
        @test j.items[1] isa PictureNode
        @test length(j.items[1].png) == 47907        # nbytes = decompressed size
        @test j.items[1].png[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        @test String(j.items[1].png[end-11:end]) == "\0\0\0\0IEND\xae\x42\x60\x82"
        @test _has_item(i -> i isa OpaqueNode, j.items)
        j2 = journal_from_text(journal_text(j))
        @test length(j2.items) == length(j.items)
        @test _has_item(i -> i isa PictureNode, j2.items)
        @test _has_item(i -> i isa OutlineNode, j2.items)
    end

    @testset "project: synthetic" begin
        p = Project(name = "Demo")
        add_table!(p, "/tmp/a.csv"; window_id = "w1")     # the name derives from the path
        add_table!(p, "/tmp/b.jdoe"; window_id = "w2")
        p.layout = SplitterBox(:vertical, ProjectLayout[TabPageBox("A", "w1"),
                                                      TabBox([TabPageBox("B", "w2")])];
                               sizes = [0.4, 0.6])
        txt = project_script(p)
        @test startswith(txt, "// JDoE project")
        p2 = project_from_text(txt)
        @test p2.tables == p.tables
        @test p2.layout == p.layout

        dir = mktempdir()
        path = joinpath(dir, "demo.jdoeprj")
        save_project(p, path)
        p3 = load_project(path)
        @test p3.tables == p.tables
        @test p3.layout == p.layout
        @test p3.name == "demo"
    end

    @testset "project: reference samples" begin
        dirp = joinpath(VAULT, "Samples/Projects")
        isdir(dirp) || return
        for f in sort(readdir(dirp; join = true))
            endswith(f, ".jmpprj") || continue
            p = load_project(f)
            @test !isempty(p.tables) || p.layout !== nothing
            p2 = project_from_text(project_script(p))
            @test p2.tables == p.tables
            @test p2.layout == p.layout
            @test p2.extra_script == p.extra_script
        end
    end

    @testset "workflow: reference samples" begin
        dirw = joinpath(VAULT, "Samples/Workflows")
        isdir(dirw) || return
        for f in sort(readdir(dirw; join = true))
            endswith(f, ".jmpflow") || continue
            w = load_workflow(f)
            steps = workflow_steps(w)
            @test length(steps) >= 4
            for st in steps
                if !isempty(st.script)
                    @test parse_script(st.script) isa Expr
                end
            end
            w2 = workflow_from_text(workflow_text(w))
            @test w2.steps == w.steps
            @test w2.references == w.references
            @test w2.assets == w.assets
        end
    end

    @testset "workflow: run" begin
        w = Workflow(; steps = [WorkflowStep(; display_name = "one", script = "x = 1;"),
                                WorkflowStep(; display_name = "two", script = "y = x + 2;")])
        env = ScriptEnv()
        res = run_workflow(w; env = env)
        @test length(res) == 2
        @test env.globals[:x] == 1
        @test env.globals[:y] == 3
    end

    @testset "add-in: reference sample" begin
        p = joinpath(VAULT, "Samples/Scripts/Simple Calculator.jmpaddin")
        isfile(p) || return
        a = load_addin(p)
        @test a.id == "com.jmp.sample.calculator"
        @test a.name == "Simple Calculator"
        @test length(a.files) == 4
        @test occursin("Simple Calculator Add-In", String(a.files["calculator.jsl"]))
        cmds = addin_commands(a)
        @test length(cmds) == 1
        @test cmds[1][2] == "Simple Calculator"
        @test occursin("calculator.jsl", cmds[1][3])
        dir = mktempdir()
        out = joinpath(dir, "calc.jdoeaddin")
        save_addin(a, out)
        b = load_addin(out)
        @test b.id == a.id && b.name == a.name
        @test b.files == a.files
    end

    @testset "app: reference samples" begin
        n = 0
        for d in [joinpath(VAULT, "Samples/Apps"), joinpath(VAULT, "Samples/Dashboards")]
            isdir(d) || continue
            for f in sort(readdir(d; join = true))
                endswith(f, ".jmpappsource") || continue
                n += 1
                a = load_app(f)
                @test !isempty(a.name)
                for t in a.tables
                    @test !isempty(t.name) && !isempty(t.kind)
                end
                t1 = app_text(a)
                a2 = app_from_text(t1)
                @test a2.name == a.name
                @test a2.description == a.description
                @test a2.settings == a.settings
                @test a2.parameters == a.parameters
                @test a2.tables == a.tables
                @test a2.thumbnail == a.thumbnail
                @test a2.body == a.body
                @test app_text(a2) == t1
            end
        end
        @test n >= 12
    end

    @testset "dashboard templates" begin
        keys = first.(dashboard_templates())
        @test keys == [Symbol("2x1"), Symbol("2x2"), Symbol("3x1+1"), Symbol("3x2"),
                       :selection_filter, :hierarchical_filter, :blank]
        @test [dashboard_cells(k) for k in keys] == [2, 4, 4, 6, 2, 3, 1]
        for key in keys
            a = new_dashboard(key; name = "Line 3", description = "Weekly", title = "Overview")
            t1 = app_text(a)
            b = app_from_text(t1)
            @test b.name == "Line 3" && b.description == "Weekly"
            # Loading keeps call names in their normalized (case- and
            # space-insensitive) form, as it does for the reference samples.
            @test "layoutmode( \"Dock\" )" in b.settings
            @test length(b.settings) == 6 && !b.has_parameters || b.parameters == ""
            @test occursin("MainTabPage << Title( \"Overview\" )", only(b.body))
            @test count("Placeholder(", only(b.body)) == dashboard_cells(key)
            t2 = app_text(b)
            @test app_text(app_from_text(t2)) == t2
        end
        filtered = only(new_dashboard(:hierarchical_filter).body)
        @test count("Data Filter Source Box()", filtered) == 2
        @test occursin("Relocate( DataFilterContext1( 0, 0 ) )", filtered)
        @test_throws ArgumentError new_dashboard(:nope)
    end

    @testset "notebook" begin
        nb = Notebook(; title = "Demo")
        add_block!(nb, :text, "Analysis notes")
        add_block!(nb, :script,
                   "res = Distribution( Continuous Distribution( Column( :Yield ) ) );")
        add_block!(nb, :script, "k = 40 + 2;")
        run_all!(nb; table = sample_table())
        @test occursin("Distribution", nb.blocks[2].output)
        @test occursin("42", nb.blocks[3].output)
        t = notebook_text(nb)
        @test startswith(t, "// JDoE notebook")
        nb2 = notebook_from_text(t)
        @test nb2.title == "Demo"
        @test length(nb2.blocks) == 3
        @test nb2.blocks == nb.blocks
        @test occursin("Distribution(", notebook_script(nb))
        dir = mktempdir()
        path = joinpath(dir, "demo.jdoenb")
        save_notebook(nb, path)
        @test load_notebook(path).blocks == nb.blocks
    end
end
