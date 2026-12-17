using Test, QingFeng, QFData, QFCore

# Can run alone before the bridge integration is loaded, or as part of runtests.
isdefined(QingFeng, :_desktop_row_menu) || Base.include(QingFeng, joinpath(@__DIR__, "..", "src", "desktop_row_menu.jl"))

@testset "row triangle: selection, states, navigation and table changes" begin
    table = DataTable("row menu"; columns=[
        Column("Name", Union{Missing,String}["a", "b", "a", "c", missing, missing]),
        Column("x", Union{Missing,Float64}[1, 3, 1, 2, 9, missing]),
        Column("y", [3., 1, 3, 2, 0, 9]),
    ])
    QingFeng.SESSION[] = Session(table, "", String[])
    snapshot = QingFeng._desktop_snapshot()
    generation = snapshot["table_generation"]
    command(action; kwargs...) = QingFeng._desktop_row_menu(Dict{String,Any}(
        "action"=>action,"table_generation"=>generation,(String(k)=>v for (k,v) in kwargs)...))

    @test command("select_all")["selected_count"] == 6
    @test !command("clear_select")["persistent_changed"]
    set_selected!(table,[2,4])
    @test command("hide_exclude")["model_changed"]
    @test excluded_rows(table) == hidden_rows(table) == [2,4]
    @test command("select_excluded")["selected_count"] == 2
    @test command("toggle_exclude")["model_changed"]
    @test isempty(excluded_rows(table)) && hidden_rows(table)==[2,4]
    command("toggle_label")
    command("color";value=3)
    command("marker";value=4)
    @test table.row_states.color == [0,3,0,3,0,0]
    @test table.row_states.marker == [0,4,0,4,0,0]
    @test command("next_selected";row=4)["focus_row"] == 2
    @test command("previous_selected";row=2)["focus_row"] == 4
    @test command("goto";row=6)["focus_row"] == 6
    @test command("clear_selected_states")["persistent_changed"]
    @test selected_rows(table) == [2,4]
    @test isempty(hidden_rows(table)) && isempty(labeled_rows(table))
    @test all(iszero,table.row_states.color) && all(iszero,table.row_states.marker)

    set_selected!(table,[1])
    command("matching";columns=["Name","x"])
    @test selected_rows(table)==[1,3]
    command("duplicates";columns=["Name"])
    @test selected_rows(table)==[3,6]
    command("duplicates";columns=["Name"],include_first=true)
    @test selected_rows(table)==[1,3,5,6]
    command("dominant";columns=["x","y"],directions=["min","min"])
    @test selected_rows(table)==[1,2,3,4,5]
    command("dominant";columns=["x","y"],directions=["max","min"])
    @test selected_rows(table)==[5]
    command("random";count=3,seed=42)
    picked=selected_rows(table)
    command("random";count=3,seed=42)
    @test picked == selected_rows(table) && length(picked)==3
    command("random";count=0)
    @test isempty(selected_rows(table))
    command("color_by_column";column="Name",color=true,marker=true)
    @test table.row_states.color[1]==table.row_states.color[3]
    @test table.row_states.color[5]==table.row_states.color[6]
    @test table.row_states.color[1]!=table.row_states.color[2]
    @test table.row_states.marker[5]==table.row_states.marker[6]
    set_selected!(table,[1,3])
    @test command("name_selection";name="Tagged",selected_label="yes",unselected_label="no")["persistent_changed"]
    @test table["Tagged"]==["yes","no","yes","no","no","no"]
    original=deepcopy(table)
    @test_throws ArgumentError command("name_selection";name="Tagged")
    @test column_names(table)==column_names(original)
    @test_throws ArgumentError command("color";value=256)
    @test_throws ArgumentError command("duplicates";columns=["absent"])
    @test_throws ArgumentError command("dominant";columns=["Name"],directions=["min"])
    @test_throws ArgumentError command("random";count=7)
    @test_throws ArgumentError QingFeng._desktop_row_menu(Dict{String,Any}("action"=>"clear_states","table_generation"=>generation-1))
    @test table.row_states == original.row_states
    @test command("move";where="end")["focus_row"]==5
    @test selected_rows(table)==[5,6]
    @test table["Name"][[5,6]]==["a","a"]
    @test table.row_states.color[[5,6]]==original.row_states.color[[1,3]]
    clear_selection!(table)
    # Moving an active cell without selected rows must also work.
    @test command("move";where="start",row=5)["focus_row"]==1
    @test table["Name"][1]=="a"
    @test command("clear_states")["persistent_changed"]
    @test all(iszero,table.row_states.color) && all(iszero,table.row_states.marker)
end
