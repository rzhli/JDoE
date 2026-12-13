# Descriptive values for the data grid. Row scope is supplied by the caller;
# finite numeric observations are counted, and standard deviation is sampled.
function table_column_summary(c::Column, rows; bins::Int=10, levels::Int=5,
                              selected::Union{Nothing,AbstractVector{Bool}}=nothing)
    raw = c.data[rows]
    sel_flags = selected === nothing ? falses(length(rows)) : Bool[selected[r] for r in rows]
    has_sel = any(sel_flags)
    continuous = c.data_type == :Numeric && c.modeling_type == :Continuous
    result = Dict{String,Any}("name"=>c.name, "kind"=>continuous ? "continuous" : "categorical",
                              "has_selection"=>has_sel)
    if continuous
        values = Float64[]
        sel_values = Float64[]
        for (i, x) in enumerate(raw)
            if x isa Real && isfinite(x)
                fx = Float64(x)
                push!(values, fx)
                sel_flags[i] && push!(sel_values, fx)
            end
        end
        n = length(values)
        stat_vals = has_sel ? sel_values : values
        sn = length(stat_vals)
        merge!(result, Dict("n"=>sn, "total_n"=>n, "missing"=>length(raw)-n,
            "mean"=>sn == 0 ? nothing : mean(stat_vals),
            "std"=>sn < 2 ? nothing : std(stat_vals),
            "median"=>sn == 0 ? nothing : median(stat_vals)))
        bars = Any[]
        if n > 0
            lo, hi = extrema(values)
            result["min"], result["max"] = lo, hi
            if lo == hi
                push!(bars, Dict("low"=>lo, "high"=>hi, "count"=>n, "selected"=>length(sel_values), "is_top"=>true))
            else
                scale = max(abs(lo), abs(hi))
                a, b = lo/scale, hi/scale
                counts = zeros(Int, bins)
                scounts = zeros(Int, bins)
                for (i, x) in enumerate(raw)
                    (x isa Real && isfinite(x)) || continue
                    fx = Float64(x)
                    index = clamp(floor(Int, ((fx/scale-a)/(b-a))*bins)+1, 1, bins)
                    counts[index] += 1
                    sel_flags[i] && (scounts[index] += 1)
                end
                edge(i) = ((1-i/bins)*a + (i/bins)*b)*scale
                for i in bins:-1:1
                    push!(bars, Dict("low"=>edge(i-1), "high"=>edge(i), "count"=>counts[i],
                                     "selected"=>scounts[i], "is_top"=>(i == bins)))
                end
            end
        end
        result["bars"] = bars
    else
        counts = Dict{String,Int}()
        scounts = Dict{String,Int}()
        order = String[]
        for (i, x) in enumerate(raw)
            ismissing(x) && continue
            key = string(x)
            haskey(counts, key) || push!(order, key)
            counts[key] = get(counts, key, 0) + 1
            sel_flags[i] && (scounts[key] = get(scounts, key, 0) + 1)
        end
        sort!(order; by=k -> -counts[k], alg=MergeSort)
        shown = first(order, levels)
        bars = Any[Dict("label"=>k, "count"=>counts[k], "selected"=>get(scounts, k, 0), "others"=>0) for k in shown]
        if length(order) > levels
            rest = order[levels+1:end]
            push!(bars, Dict("label"=>"", "count"=>sum(counts[k] for k in rest),
                             "selected"=>sum(get(scounts, k, 0) for k in rest), "others"=>length(rest)))
        end
        if has_sel
            sel_keys = [k for k in order if get(scounts, k, 0) > 0]
            sort!(sel_keys; by=k -> -scounts[k], alg=MergeSort)
            merge!(result, Dict("n"=>sum(values(scounts); init=0), "missing"=>count(ismissing, raw),
                "ncat"=>length(sel_keys), "mode"=>isempty(sel_keys) ? nothing : first(sel_keys), "bars"=>bars))
        else
            merge!(result, Dict("n"=>count(!ismissing, raw), "missing"=>count(ismissing, raw),
                "ncat"=>length(order), "mode"=>isempty(order) ? nothing : first(order), "bars"=>bars))
        end
    end
    result
end
