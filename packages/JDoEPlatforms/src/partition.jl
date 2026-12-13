# ---------------------------------------------------------------------------
# Partition platform (P3 §7): the Decision Tree method on the `partition`
# kernel.
#
# Observed (sample tables): Partition( Y( :y ), X( … ), Validation( :col ),
# Split History( 1 ), Informative Missing( 1 ), Show Split Prob( 1 ),
# Criterion( "Maximize Significance" ), Initial Splits( :LTG < 4.6444,
# {:BMI < 24.6}, {:BMI < 30.8, {}, {:BMI < 32.3}} ), Method( "Decision Tree"
# | "K Nearest Neighbors" | "Naive Bayes" ) ); string table: "Partition for
# ^COLNAME", Split Best, Prune Worst, Minimum Size Split, Candidates (Term,
# Candidate SS | Candidate G^2, LogWorth, Cut Point), Leaf Report (Response
# Prob, Response Counts), Column Contributions (Term, Number of Splits, SS |
# G^2, Portion), Split History, Validation Portion, Entropy RSquare,
# Misclassification Rate, RMSE, N, Number of Splits, All Rows, Leaf Label.
# Inferred: the nominal condition form `:g = {"a", "b"}` in Initial Splits,
# the node table and the Fit Details subset.
# ---------------------------------------------------------------------------

function _part_condition(res, node)
    nd = res.nodes[node.left]
    if node.cut isa AbstractVector
        return ":$(node.term) = {" * join(["\"$l\"" for l in node.cut], ", ") * "}"
    end
    return ":$(node.term) < $(node.cut)"
end

# Initial Splits text for the subtree rooted at `node` (the reference's recursive braces).
function _part_tree_script(res, node)
    node.left == 0 && return ""
    cond = _part_condition(res, node)
    lt = _part_tree_script(res, res.nodes[node.left])
    rt = _part_tree_script(res, res.nodes[node.right])
    (isempty(lt) && isempty(rt)) && return cond
    return cond * ", {" * lt * "}, {" * rt * "}"
end

_part_cut_text(nd) = nd.cut === nothing ? missing : nd.cut isa AbstractVector ? join(nd.cut, ", ") : nd.cut

function _part_summary(res)
    cont = res.kind === :continuous
    hasv = !isempty(res.valid_rows)
    lead = hasv ? ["", ] : String[]
    if cont
        cols = vcat(lead, ["RSquare", "RMSE", "N", "Number of Splits"])
        rows = Vector{Any}[vcat(hasv ? Any["Training"] : Any[],
                                Any[_val(res.rsquare), _val(res.rmse), length(res.train_rows), res.splits])]
        hasv && push!(rows, Any["Validation", _val(res.rsquare_validation), _val(res.rmse_validation),
                                length(res.valid_rows), res.splits])
    else
        cols = vcat(lead, ["RSquare", "N", "Number of Splits"])
        rows = Vector{Any}[vcat(hasv ? Any["Training"] : Any[], Any[_val(res.rsquare), length(res.train_rows), res.splits])]
        hasv && push!(rows, Any["Validation", _val(res.rsquare_validation), length(res.valid_rows), res.splits])
    end
    return TableNode(cols, rows)
end

function _part_tree_table(res)
    cont = res.kind === :continuous
    cols = ["Node", "Parent", "Label", "Count"]
    cont ? append!(cols, ["Mean", "Std Dev"]) : append!(cols, ["Prob: $l" for l in res.levels])
    append!(cols, ["Split", "Cut Point", cont ? "Candidate SS" : "Candidate G^2", "LogWorth", "Imputes"])
    rows = Vector{Any}[]
    for nd in res.nodes
        row = Any[nd.id, nd.parent == 0 ? missing : nd.parent, nd.label, nd.n]
        cont ? append!(row, Any[_val(nd.mean), _val(nd.std)]) : append!(row, Any[_val(p) for p in nd.probs])
        append!(row, Any[nd.term === nothing ? missing : String(nd.term), _part_cut_text(nd), _val(nd.statistic),
                         _val(nd.logworth), nd.imputes])
        push!(rows, row)
    end
    return TableNode(cols, rows; meta = Dict("leaf_of" => res.leaf_of, "predicted" => res.predicted))
end

function _part_fit(sub::DataTable, y::Symbol, xs::Vector{Symbol}, opts::Dict{Symbol,Any})
    vrows = nothing
    if haskey(opts, :validation)
        vcol = column(sub, Symbol(opts[:validation])).data
        vrows = Int[i for i in eachindex(vcol)
                    if vcol[i] !== missing && (vcol[i] == 1 || string(vcol[i]) == "Validation")]
    end
    res = JDoEStats.partition(sub, y, xs; splits = Int(get(opts, :splits, 0)),
                              minimum_size = get(opts, :minimum_size, 5),
                              validation_portion = Float64(get(opts, :validation_portion, 0.0)),
                              seed = get(opts, :seed, nothing), validation_rows = vrows,
                              missing_rule = get(opts, :informative_missing, true) ? :informative : :exclude,
                              ordinal_restricts_order = get(opts, :ordinal_restricts_order, true),
                              criterion = get(opts, :criterion, :significance))
    for _ in 1:Int(get(opts, :prune, 0))
        res = JDoEStats.prune_worst(res, sub)
    end
    return res
end

function _part_kids(sub::DataTable, res, opts::Dict{Symbol,Any})
    cont = res.kind === :continuous
    kids = ReportNode[_part_summary(res)]
    if !cont
        push!(kids, OutlineNode("Fit Details", TableNode(["Measure", "Training", "Validation"],
            Any[Any["Entropy RSquare", _val(res.rsquare), _val(res.rsquare_validation)],
                Any["Misclassification Rate", _val(res.misclassification), _val(res.misclassification_validation)]])))
    end
    push!(kids, OutlineNode("Decision Tree", ReportNode[
        PlotNode(PlotSpec(:partition_tree;
                          data = Dict("id" => [nd.id for nd in res.nodes], "parent" => [nd.parent for nd in res.nodes],
                                      "label" => [nd.label for nd in res.nodes], "count" => [nd.n for nd in res.nodes],
                                      "mean" => [nd.mean for nd in res.nodes],
                                      "probs" => [nd.probs for nd in res.nodes]),
                          options = Dict("show_split_prob" => get(opts, :show_split_prob, false),
                                         "levels" => res.levels))),
        _part_tree_table(res)]))
    if get(opts, :candidates, false)
        stat = cont ? "Candidate SS" : "Candidate G^2"
        for nd in res.nodes
            nd.left == 0 || continue
            cands = JDoEStats.partition_candidates(res, sub, nd.id)
            rows = Vector{Any}[Any[String(c.term), c.statistic, c.logworth,
                                   c.cut isa AbstractVector ? join(c.cut, ", ") : c.cut] for c in cands]
            push!(kids, OutlineNode("Candidates: $(nd.label)",
                                    isempty(rows) ? TextNode("Constrained by minimum size") :
                                    TableNode(["Term", stat, "LogWorth", "Cut Point"], rows)))
        end
    end
    if get(opts, :leaf_report, false)
        leaves = JDoEStats.leaf_report(res)
        if cont
            push!(kids, OutlineNode("Leaf Report", TableNode(["Leaf Label", "Mean", "Count", "Std Dev"],
                Any[Any[l.label, _val(l.mean), l.count, _val(l.std)] for l in leaves])))
        else
            push!(kids, OutlineNode("Leaf Report", ReportNode[
                OutlineNode("Response Prob", TableNode(vcat(["Leaf Label"], res.levels),
                    Any[Any[l.label, Any[_val(p) for p in l.probs]...] for l in leaves])),
                OutlineNode("Response Counts", TableNode(vcat(["Leaf Label"], res.levels),
                    Any[Any[l.label, Any[c for c in l.counts]...] for l in leaves]))]))
        end
    end
    if get(opts, :column_contributions, false)
        push!(kids, OutlineNode("Column Contributions",
            TableNode(["Term", "Number of Splits", cont ? "SS" : "G^2", "Portion"],
                      Any[Any[String(c.term), c.splits, c.statistic, c.portion] for c in res.contributions])))
    end
    if get(opts, :split_history, false)
        hasv = !isempty(res.valid_rows)
        cols = hasv ? ["Number of Splits", "RSquare", "Validation RSquare"] : ["Number of Splits", "RSquare"]
        push!(kids, OutlineNode("Split History", TableNode(cols,
            Any[hasv ? Any[h.splits, _val(h.rsquare), _val(h.rsquare_validation)] : Any[h.splits, _val(h.rsquare)]
                for h in res.history])))
    end
    return kids
end

function _part_parts(y::Symbol, xs::Vector{Symbol}, roles::RoleSpec, opts::Dict{Symbol,Any}, res)
    parts = String[_role_call(:Y, [y]), _role_call(:X, xs)]
    if haskey(opts, :validation)
        push!(parts, "Validation( :$(Symbol(opts[:validation])) )")
    elseif get(opts, :validation_portion, 0.0) > 0
        push!(parts, "Validation Portion( $(opts[:validation_portion]) )")
    end
    get(opts, :criterion, :significance) === :statistic && push!(parts, "Criterion( \"Maximize Split Statistic\" )")
    haskey(opts, :minimum_size) && push!(parts, "Minimum Size Split( $(opts[:minimum_size]) )")
    push!(parts, "Informative Missing( $(get(opts, :informative_missing, true) ? 1 : 0) )")
    get(opts, :ordinal_restricts_order, true) || push!(parts, "Ordinal Restricts Order( 0 )")
    get(opts, :show_split_prob, false) && push!(parts, "Show Split Prob( 1 )")
    get(opts, :split_history, false) && push!(parts, "Split History( 1 )")
    get(opts, :leaf_report, false) && push!(parts, "Leaf Report( 1 )")
    get(opts, :column_contributions, false) && push!(parts, "Column Contributions( 1 )")
    get(opts, :candidates, false) && push!(parts, "Show Split Candidates( 1 )")
    if res !== nothing && res.splits > 0
        push!(parts, "Initial Splits( " * _part_tree_script(res, res.nodes[1]) * " )")
    elseif Int(get(opts, :splits, 0)) > 0
        push!(parts, "Split Best( $(Int(get(opts, :splits, 0))) )")
    end
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

"""
    _run(::Val{:Partition}, dt, roles; options) -> AnalysisReport

Decision tree for one Y on the X columns: `options[:splits]` Split Best steps, `minimum_size`,
`validation_portion` or a `validation` column, `informative_missing`, `ordinal_restricts_order`,
`criterion` (`:significance` | `:statistic`), `prune` (Prune Worst steps) and the report switches
`show_split_prob`, `candidates`, `leaf_report`, `column_contributions`, `split_history`.
"""
function _run(::Val{:Partition}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) == 1 || throw(ArgumentError("Partition needs exactly one Y column."))
    isempty(roles.x) && throw(ArgumentError("Partition needs at least one X column."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    method = get(opts, :method, :decision_tree)
    method === :decision_tree || throw(ArgumentError(
        "Only the Decision Tree method is implemented (Bootstrap Forest, Boosted Tree, K Nearest Neighbors and Naive Bayes are pending)."))
    y = roles.y[1]
    xs = roles.x
    last = Ref{Any}(nothing)
    root = _mv_by_root("Partition for $y", dt, roles, sub -> begin
        res = _part_fit(sub, y, xs, opts)
        last[] = res
        _part_kids(sub, res, opts)
    end)
    res = isempty(roles.by) ? last[] : nothing
    statements = [string("Partition( ", join(_part_parts(y, xs, roles, opts, res), ", "), " );")]
    return AnalysisReport(:Partition, Dict(:Y => roles.y, :X => xs, :By => roles.by, :result => last[]), root;
                          script = statements)
end
