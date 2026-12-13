"""
    fit_definitive_screening(table, response, factors; method=:main, max_added=4)

Fit continuous screening factors by least squares. `:bic` retains every main
effect and adds squares/two-factor interactions by forward BIC, with at least
two residual degrees of freedom for every added term. All candidates use the
same complete, non-excluded rows. This is an explicit hierarchical selection
method, not the proprietary JMP Fit Definitive Screening algorithm.
"""
function fit_definitive_screening(table::DataTable, response, factors;
                                  method::Symbol = :main, max_added::Integer = 4)
    names = String.(factors); response = String(response)
    2 <= length(names) <= 30 && allunique(names) || throw(ArgumentError("Choose 2–30 distinct continuous factors."))
    response in names && throw(ArgumentError("The response cannot also be a factor."))
    method in (:main, :quadratic, :bic) || throw(ArgumentError("Unknown screening fit method."))
    0 <= max_added <= 20 || throw(ArgumentError("Specify 0–20 additional terms."))
    for name in vcat(names, [response])
        has_column(table, name) && column(table, name).data_type == :Numeric || throw(ArgumentError("$name must be a numeric column."))
        name == response || column(table, name).modeling_type == :Continuous || throw(ArgumentError("$name must have continuous modeling type."))
    end
    valid(v) = v isa Real && !(v isa Bool) && isfinite(v)
    rows = [i for i in 1:n_rows(table) if !table.row_states.excluded[i] &&
            all(name -> valid(column(table, name).data[i]), vcat(names, [response]))]
    n = length(rows); k = length(names)
    n > k + 1 || throw(ArgumentError("More than $(k + 1) complete, non-excluded runs are needed to estimate main effects and error."))
    y = Float64[column(table, response).data[i] for i in rows]
    Z = hcat([Float64[column(table, name).data[i] for i in rows] for name in names]...)
    for j in 1:k
        lo, hi = extrema(Z[:, j])
        lo < hi || throw(ArgumentError("$(names[j]) is constant in the measured runs."))
        Z[:, j] = 2 .* ((Z[:, j] .- lo) ./ (hi - lo)) .- 1
    end
    terms = vcat(main_effects_model(k), [quadratic(i) for i in 1:k],
                 [interaction(i, j) for i in 1:k for j in (i+1):k])
    fs = [continuous_factor(name, -1, 1) for name in names]
    X, labels = model_matrix([collect(row) for row in eachrow(Z)], fs, terms)
    chosen = collect(1:k+1)
    # The floor prevents exact fits from winning through floating-point noise.
    floor_variance = eps(Float64) * max(sum(abs2, y .- mean(y)) / n, 1.0)
    function score(indices)
        A = X[:, indices]
        _rank(A) == length(indices) || return Inf
        residual = y - A * (A \ y)
        return n * log(max(sum(abs2, residual) / n, floor_variance)) + length(indices) * log(n)
    end
    current = score(chosen)
    isfinite(current) || throw(ArgumentError("The measured runs cannot estimate every main effect independently."))
    path = [(term = "Main effects", bic = current)]
    if method == :quadratic
        chosen = collect(1:2k+1)
        n > length(chosen) || throw(ArgumentError("Main effects and all squares require more than $(2k+1) complete runs."))
        current = score(chosen)
        isfinite(current) || throw(ArgumentError("The measured runs cannot estimate every square independently; use main effects or BIC selection."))
        push!(path, (term = "All squares", bic = current))
    elseif method == :bic
        for _ in 1:max_added
            n - length(chosen) > 2 || break
            best = 0; best_score = current
            for candidate in (k+2):length(terms)
                candidate in chosen && continue
                value = score(vcat(chosen, candidate))
                if value < best_score - 1e-8
                    best = candidate; best_score = value
                end
            end
            best == 0 && break
            push!(chosen, best); current = best_score
            push!(path, (term = labels[best], bic = current))
        end
    end
    effects = [Effect([Symbol(names[i]) for (i,p) in zip(t.factors, t.powers) for _ in 1:p], Symbol[], Symbol[])
               for t in terms[chosen[2:end]]]
    # fit_model consumes missing values; masking the response preserves original
    # row numbers and prevents excluded rows from re-entering the final fit.
    keep = Set(rows)
    columns = [Column(name, copy(column(table, name).data)) for name in names]
    push!(columns, Column(response, Union{Missing,Float64}[i in keep ? column(table, response).data[i] : missing for i in 1:n_rows(table)]))
    fit = fit_model(DataTable(table.name; columns), response, effects)
    fit.rank == length(chosen) && fit.df_error > 0 || throw(ArgumentError("The fitted model is singular or has no residual degrees of freedom."))
    return (; fit, method, bic = current, path, terms = terms[chosen], factors = names,
            omitted = n_rows(table) - n, selected = labels[chosen])
end
