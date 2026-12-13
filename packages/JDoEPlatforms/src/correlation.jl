# ---------------------------------------------------------------------------
# Correlation platform (Multivariate → Correlations)
# ---------------------------------------------------------------------------

"""
    _run(::Val{:Correlation}, dt, roles) -> AnalysisReport

Pearson correlation matrix over the Y columns (default: all continuous
columns).
"""
function _run(::Val{:Correlation}, dt::DataTable, roles::RoleSpec)
    check_roles!(dt, roles)
    ys = isempty(roles.y) ? JDoEData.numeric_columns(dt) : roles.y
    length(ys) >= 2 || throw(ArgumentError(
        "Correlation needs at least two continuous Y columns."))

    res = JDoEStats.correlation_matrix(dt, ys)
    k = length(res.names)
    header = vcat(["Variable"], string.(res.names))
    rows = Vector{Any}[
        vcat(Any[string(res.names[i])],
             Any[res.matrix[i, j] for j in 1:k])
        for i in 1:k
    ]
    lo, hi = extrema(res.counts)
    note = if lo == hi
        "Observations per pair: $lo"
    else
        "Observations per pair (pairwise complete): $(lo)–$(hi)"
    end

    children = ReportNode[
        TitleNode("Correlations"),
        TableNode(header, rows; meta = Dict("matrix" => res.matrix,
                                            "counts" => res.counts)),
        TextNode(note),
    ]
    statements = [string("Multivariate( ",
                         join(roles_script(RoleSpec(y = ys)), ", "),
                         ", Correlation Matrix( 1 ) );")]
    return AnalysisReport(:Correlation, Dict(:Y => ys),
                          OutlineNode("Multivariate", children);
                          script = statements)
end
