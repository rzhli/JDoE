# ---------------------------------------------------------------------------
# Pearson correlation
# ---------------------------------------------------------------------------

"""
    CorrelationResult

`counts[i, j]` is the number of pairwise-complete observations used for
`matrix[i, j]`.
"""
struct CorrelationResult
    names::Vector{Symbol}
    matrix::Matrix{Float64}
    counts::Matrix{Int}
end

"""
    correlation_matrix(dt, cols = numeric_columns(dt)) -> CorrelationResult

Pearson correlations using pairwise-complete observations. An entry is `NaN`
when fewer than two observations remain or either variable is constant.
"""
function correlation_matrix(dt::DataTable,
                            cols::AbstractVector{Symbol} = JDoEData.numeric_columns(dt))
    length(cols) >= 2 ||
        throw(ArgumentError("Need at least two numeric columns for a correlation matrix."))
    k = length(cols)
    r = fill(NaN, k, k)
    counts = zeros(Int, k, k)
    for i in 1:k, j in i:k
        a = column(dt, cols[i]).data
        b = column(dt, cols[j]).data
        xs = Float64[]
        ys = Float64[]
        for (u, v) in zip(a, b)
            (ismissing(u) || ismissing(v)) && continue
            (u isa Real && v isa Real) || continue
            push!(xs, Float64(u))
            push!(ys, Float64(v))
        end
        counts[i, j] = counts[j, i] = length(xs)
        val = (length(xs) > 1 && std(xs) > 0 && std(ys) > 0) ? cor(xs, ys) : NaN
        r[i, j] = r[j, i] = val
    end
    return CorrelationResult(collect(cols), r, counts)
end
