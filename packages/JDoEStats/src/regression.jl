# ---------------------------------------------------------------------------
# Linear regression (least squares)
# ---------------------------------------------------------------------------

"""
    RegressionResult

Plain numbers and names plus the underlying GLM `model` for diagnostics and
prediction.
"""
Base.@kwdef struct RegressionResult
    response::Symbol
    predictors::Vector{Symbol}
    nobs::Int
    dof_residual::Int
    coefnames::Vector{String}
    estimate::Vector{Float64}
    stderror::Vector{Float64}
    tstat::Vector{Float64}
    pvalue::Vector{Float64}
    ci_low::Vector{Float64}
    ci_high::Vector{Float64}
    r2::Float64
    adjr2::Float64
    rmse::Float64
    fstat::Float64
    f_pvalue::Float64
    warnings::Vector{String} = String[]
    model::Any = nothing
end

"""
    fit_linear(dt, response, predictors) -> RegressionResult

Ordinary least squares with an intercept, using the real column names (no
renaming). Rows with a missing value in any used column are dropped. All used
columns must be numeric. Throws `ArgumentError` with a readable message for
invalid input.
"""
function fit_linear(dt::DataTable, response::Symbol,
                    predictors::AbstractVector{Symbol})
    isempty(predictors) && throw(ArgumentError("Select at least one predictor."))
    response in predictors &&
        throw(ArgumentError("The response cannot also be a predictor."))
    allunique(predictors) || throw(ArgumentError("Predictors must be distinct."))

    used = vcat([response], collect(predictors))
    for c in used
        JDoEData.has_column(dt, c) || throw(ArgumentError("Unknown column: $c"))
    end
    numeric = JDoEData.numeric_columns(dt)
    for c in used
        c in numeric || throw(ArgumentError(
            "Column $c is not numeric (categorical predictors are not supported yet)."))
    end

    df = to_dataframe(dt)
    sub = dropmissing(select(df, used))
    n = nrow(sub)
    p = length(predictors) + 1
    n > p || throw(ArgumentError(
        "Need more than $p complete observations for this model (found $n)."))
    for c in used
        all(isfinite, sub[!, c]) ||
            throw(ArgumentError("Column $c contains non-finite values."))
        length(unique(sub[!, c])) >= 2 ||
            throw(ArgumentError("Column $c is constant; it needs at least two distinct values."))
    end

    f = Term(response) ~ sum(term.(predictors))
    model = lm(f, sub)

    est = Float64.(coef(model))
    se = Float64.(stderror(model))
    dfr = round(Int, dof_residual(model))
    tdist = Distributions.TDist(dfr)
    t = est ./ se
    pval = Float64[isnan(x) ? NaN : 2 * Distributions.ccdf(tdist, abs(x)) for x in t]
    crit = Distributions.quantile(tdist, 0.975)

    r2v = Float64(r2(model))
    k = length(predictors)
    fstat = (r2v / k) / ((1 - r2v) / dfr)
    fp = if isnan(fstat)
        NaN
    elseif isinf(fstat)
        0.0
    else
        Distributions.ccdf(Distributions.FDist(k, dfr), fstat)
    end

    warnings = String[]
    any(isnan, se) && push!(warnings,
        "Some terms are collinear with others and were dropped; their estimates are not reliable.")

    return RegressionResult(
        response = response,
        predictors = collect(predictors),
        nobs = n,
        dof_residual = dfr,
        coefnames = String.(coefnames(model)),
        estimate = est,
        stderror = se,
        tstat = t,
        pvalue = pval,
        ci_low = est .- crit .* se,
        ci_high = est .+ crit .* se,
        r2 = r2v,
        adjr2 = Float64(adjr2(model)),
        rmse = sqrt(deviance(model) / dfr),
        fstat = fstat,
        f_pvalue = fp,
        warnings = warnings,
        model = model,
    )
end

fit_linear(dt::DataTable, response::Symbol, predictor::Symbol) =
    fit_linear(dt, response, [predictor])
