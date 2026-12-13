"""
    evaluate_existing_design(table, factors; block="", model=:rsm,
        magnitude=3, power_mode=:effect, rmse=1, alpha=.05, samples=4096,
        seed=321, block_level=nothing)

Evaluate observed continuous-factor runs, omitting excluded and incomplete
factor/block rows. Fixed Block adds only its main effect with sum-to-zero
coding, in first-observed level order. No response is consumed or changed.

Continuous factors are coded at the specified low/high region bounds; products
use this coding without sample-mean centering. In :effect mode main and
two-factor terms use coefficient=magnitude/2, squares use magnitude. :coefficient
mode supplies the same coefficient to each experimental term. Intercept/Block
power is not computed. Prediction variance is divided by error variance;
block_level=nothing predicts the equal-weight average over fixed blocks.
"""
function evaluate_existing_design(table::DataTable, factors::AbstractVector{DOEFactor};
        block::AbstractString = "", model::Symbol = :rsm, magnitude::Real = 3,
        power_mode::Symbol = :effect, rmse::Real = 1, alpha::Real = .05,
        samples::Integer = 4096, seed::Integer = 321, block_level = nothing)
    1 <= length(factors) <= 30 || throw(ArgumentError("Specify 1–30 continuous factors."))
    all(f -> f.kind == :continuous && isfinite(f.low) && isfinite(f.high) && f.low < f.high, factors) ||
        throw(ArgumentError("Continuous factors require finite low < high bounds."))
    names = [f.name for f in factors]
    allunique(names) && !(block in names) || throw(ArgumentError("Factor names and fixed Block must be distinct."))
    required = isempty(block) ? names : vcat(names, [String(block)])
    all(c -> has_column(table, c), required) || throw(ArgumentError("A requested design column is missing."))
    all(c -> column(table, c).data_type == :Numeric, names) || throw(ArgumentError("Continuous factors must be numeric columns."))
    model in (:main, :interactions, :rsm) || throw(ArgumentError("Model must be main, interactions or rsm."))
    power_mode in (:effect, :coefficient) || throw(ArgumentError("Power mode must be effect or coefficient."))
    all(isfinite, (magnitude, rmse, alpha)) && rmse > 0 && 0 < alpha < 1 || throw(ArgumentError("Supply finite magnitude, RMSE > 0 and 0 < alpha < 1."))
    128 <= samples <= 65536 || throw(ArgumentError("Use 128–65536 region samples."))
    seed >= 0 || throw(ArgumentError("Seed must be nonnegative."))
    rows = Int[]; incomplete = Int[]; settings = Vector{Float64}[]
    block_values = String[]
    for i in 1:n_rows(table)
        table.row_states.excluded[i] && continue
        raw = [column(table, name).data[i] for name in names]
        b = isempty(block) ? "" : column(table, block).data[i]
        if any(v -> !(v isa Real) || v isa Bool || !isfinite(v), raw) || ismissing(b) || b isa Real && !isfinite(b)
            push!(incomplete, i); continue
        end
        coded = Float64[code_value(f, raw[j]) for (j, f) in enumerate(factors)]
        all(v -> -1 - 1e-9 <= v <= 1 + 1e-9, coded) ||
            throw(ArgumentError("Row $i is outside the specified factor region. Adjust bounds or exclude the row."))
        push!(rows, i); push!(settings, coded); push!(block_values, string(b))
    end
    isempty(rows) && throw(ArgumentError("No complete, non-excluded design rows."))
    levels = isempty(block) ? String[] : unique(block_values)
    isempty(block) || length(levels) >= 2 || throw(ArgumentError("Fixed Block needs at least two levels among included, complete rows."))
    fs = collect(factors)
    terms = model == :main ? main_effects_model(length(fs)) : model == :interactions ? interactions_model(length(fs)) : rsm_model(fs)
    base_parameters = length(terms) # Experimental factors are all continuous.
    if !isempty(block)
        push!(fs, categorical_factor(block, levels)); push!(terms, main_effect(length(fs)))
        for (i, row) in enumerate(settings); push!(row, Float64(findfirst(==(block_values[i]), levels))); end
    end
    X, term_names = model_matrix(settings, fs, terms)
    n, p = size(X)
    p <= 150 || throw(ArgumentError("At most 150 expanded parameters are supported in this evaluator."))
    r = rank(X)
    r == p || throw(ArgumentError("The design model has rank $r for $p parameters ($n usable rows). Choose a simpler model or add runs."))
    F = cholesky(Symmetric(X'X))
    V = Matrix(inv(F)); se = sqrt.(diag(V)); df = n - p
    coefficients = fill(NaN, p); power = fill(NaN, p)
    critical = df > 0 ? quantile(TDist(df), 1 - alpha / 2) : NaN
    for j in 2:base_parameters
        term = terms[j]
        square = length(term.factors) == 1 && only(term.powers) == 2
        coefficients[j] = power_mode == :coefficient || square ? Float64(magnitude) : magnitude / 2
        if df > 0
            distribution = NoncentralT(df, coefficients[j] / (rmse * se[j]))
            power[j] = ccdf(distribution, critical) + cdf(distribution, -critical)
        end
    end
    centered = X .- mean(X; dims=1)
    vif = diag(V) .* vec(sum(abs2, centered; dims=1)); vif[1] = NaN
    ri2 = 1 .- 1 ./ vif
    correlation = V ./ (se * se')
    leverage = vec(sum((X * V) .* X; dims=2))

    # Exact uniform-region moments for the treatment model. Fixed block
    # contribution is either zero (equal-block mean) or a specified effect code.
    constants = ones(p)
    if !isempty(block)
        if block_level === nothing
            constants[base_parameters+1:end] .= 0
        else
            idx = findfirst(==(string(block_level)), levels)
            idx === nothing && throw(ArgumentError("Unknown prediction Block level."))
            constants[base_parameters+1:end] .= _effect_code(length(levels), idx)
        end
    elseif block_level !== nothing
        throw(ArgumentError("A prediction Block level requires a fixed Block column."))
    end
    exponents = zeros(Int, p, length(factors))
    for j in 1:base_parameters, (factor, degree) in zip(terms[j].factors, terms[j].powers)
        factor > 0 && (exponents[j, factor] = degree)
    end
    moments = constants * constants'
    for a in 1:p, b in 1:p, k in 1:length(factors)
        exponent = exponents[a,k] + exponents[b,k]
        moments[a,b] *= isodd(exponent) ? 0.0 : 1 / (exponent + 1)
    end
    rng = MersenneTwister(seed)
    region = [vcat(2 .* rand(rng, length(factors)) .- 1, isempty(block) ? Float64[] : [1.0]) for _ in 1:samples]
    Z, _ = model_matrix(region, fs, terms)
    for j in base_parameters+1:p; Z[:,j] .= constants[j]; end
    variances = sort!(vec(sum((Z * V) .* Z; dims=2)))
    fractions = collect(0:.01:1)
    fds = quantile(variances, fractions)
    average = tr(V * moments)
    return (; factors=fs, terms, term_names, rows, incomplete, excluded=count(table.row_states.excluded),
        total_rows=n_rows(table), n, parameters=p, rank=r, df_error=df, model, block=String(block), block_levels=levels,
        block_level, magnitude=Float64(magnitude), power_mode, rmse=Float64(rmse), alpha=Float64(alpha),
        X, covariance=V, relative_std_error=se, standard_error=rmse .* se,
        coefficients, power, vif, ri2, correlation, leverage,
        average_variance=average, fds_fractions=fractions, fds_variance=fds,
        variance_at_80=quantile(variances, .8), sampled_maximum_variance=last(variances), samples, seed,
        d_efficiency=100 * exp(2sum(log, diag(F.U)) / p) / n,
        a_efficiency=100 * p / (n * tr(V)))
end
