# ---------------------------------------------------------------------------
# Bayes Opt Simulator desktop service (Run Simulation, Clear/Reset,
# Multi-Run Monte Carlo, Compare Results, Example Dataset).
# Supports both fast profiled GP and lazy-loaded Turing.jl MAP/NUTS backends.
# ---------------------------------------------------------------------------

function _ensure_turing_if_requested(inference::Symbol)
    if inference in (:turing_map, :turing_nuts)
        _optional_module(:Turing)
    end
end

function _bayesopt_example_table()
    # Multi-response formulation example with pre-built prediction formula columns
    silica = Float64[0.7, 1.2, 1.7, 0.9, 1.5, 1.1]
    silane = Float64[40.0, 50.0, 60.0, 55.0, 45.0, 52.0]
    sulfur = Float64[1.8, 2.3, 2.8, 2.1, 2.6, 2.2]
    abrasion = Float64[120.0 + 32.0 * silica[i] - 18.0 * (silica[i] - 1.35)^2 + 0.6 * silane[i] - 0.02 * (silane[i] - 54.0)^2 + 12.0 * sulfur[i] - 9.0 * (sulfur[i] - 2.35)^2 for i in 1:6]
    modulus = Float64[1100.0 + 420.0 * silica[i] + 15.0 * silane[i] + 280.0 * sulfur[i] - 180.0 * (silica[i] - 1.4)^2 for i in 1:6]
    dt = DataTable("BayesOpt Example"; columns = [
        Column("Silica", silica),
        Column("Silane", silane),
        Column("Sulfur", sulfur),
        Column("Abrasion", abrasion),
        Column("Modulus", modulus),
    ])
    add_formula_column!(dt, "Pred Abrasion",
        "120 + 32 * :Silica - 18 * (:Silica - 1.35)^2 + 0.6 * :Silane - 0.02 * (:Silane - 54)^2 + 12 * :Sulfur - 9 * (:Sulfur - 2.35)^2")
    add_formula_column!(dt, "Pred Modulus",
        "1100 + 420 * :Silica + 15 * :Silane + 280 * :Sulfur - 180 * (:Silica - 1.4)^2")
    return dt
end

function _bo_run_sequence(base_dt::DataTable, ys::Vector{Symbol}, preds::Vector{Symbol}, xs::Vector{Symbol};
                          iterations::Int = 5, batch_size::Int = 1, seed::Int = 42,
                          add_purpose::Bool = true, random_start::Bool = false, init_n::Int = 4,
                          noise_sd::Float64 = 0.0, inference::Symbol = :fast,
                          goals::Dict{Symbol,Symbol} = Dict{Symbol,Symbol}())
    _ensure_turing_if_requested(inference)
    dt = deepcopy(base_dt)
    n_orig = n_rows(dt)
    n_orig >= 3 || throw(ArgumentError("Bayes Opt Simulator needs at least 3 historical rows."))
    rng = JDoEStats.Random.MersenneTwister(seed)
    # Optional random starting subset
    if random_start && init_n < n_orig
        k_init = max(3, min(init_n, n_orig))
        keep_idx = sort!(JDoEStats.Random.randperm(rng, n_orig)[1:k_init])
        dt = subset_table(dt; rows = keep_idx)
    end
    # Bounds from full base_dt factor ranges
    bounds = Tuple{Float64,Float64}[]
    for x in xs
        v = Float64[Float64(val) for val in column(base_dt, x).data if val isa Real && isfinite(val)]
        lo, hi = extrema(v)
        lo == hi && (lo -= 1.0; hi += 1.0)
        push!(bounds, (lo, hi))
    end
    # Fit fallback GP oracles on base_dt if prediction formula columns are not provided
    oracles = Dict{Symbol,Any}()
    use_formulas = length(preds) == length(ys) && all(p -> has_column(dt, String(p)), preds)
    if !use_formulas
        Xbase = hcat([Float64[Float64(v) for v in column(base_dt, x).data] for x in xs]...)
        Xsc_b = hcat([bounds[j][2] > bounds[j][1] ? (Xbase[:, j] .- bounds[j][1]) ./ (bounds[j][2] - bounds[j][1]) : fill(0.5, size(Xbase, 1)) for j in eachindex(xs)]...)
        for y in ys
            yb = Float64[Float64(v) for v in column(base_dt, y).data]
            oracles[y] = (Xsc = Xsc_b, y = yb, gp = gaussian_process_fit(base_dt, y, xs))
        end
    end

    n0 = n_rows(dt)
    reasons = fill("Historical", n0)
    iters = fill(0, n0)
    loo_hist = Dict(y => fill(NaN, n0) for y in ys)
    err_hist = Dict(y => fill(NaN, n0) for y in ys)
    des_hist = fill(NaN, n0)

    # Initial desirability
    step0 = bayesian_optimization_step(dt, ys, xs; batch_size = 1, goals = goals, bounds = bounds,
                                       inference = inference, seed = seed)
    for (idx, r) in enumerate(step0.rows)
        des_hist[r] = step0.obs_des[idx]
    end
    for d in step0.diagnostics
        y_sym = Symbol(d.y)
        loo_hist[y_sym][end] = d.loo_r2
        err_hist[y_sym][end] = d.meas_error
    end

    # Main Auto-Run BO loop
    for it in 1:iterations
        st = bayesian_optimization_step(dt, ys, xs; batch_size = batch_size, goals = goals,
                                        bounds = bounds, inference = inference, seed = seed + it * 17)
        for prop in st.proposals
            add_rows!(dt, 1)
            r = n_rows(dt)
            for (j, x) in enumerate(xs)
                column(dt, x).data[r] = prop.x[j]
            end
            if use_formulas
                refresh_formulas!(dt)
                for (yi, y) in enumerate(ys)
                    pv = column(dt, preds[yi]).data[r]
                    val = (pv isa Real && isfinite(pv)) ? Float64(pv) : JDoEStats.mean(Float64[Float64(v) for v in column(dt, y).data[1:(r - 1)] if v isa Real && isfinite(v)])
                    noise_sd > 0 && (val += noise_sd * randn(rng))
                    column(dt, y).data[r] = val
                end
            else
                for y in ys
                    o = oracles[y]
                    mu_o, _ = JDoEStats._gp_predict_point(o.Xsc, o.y, o.gp, prop.x,
                                                          [b[1] for b in bounds], [b[2] for b in bounds])
                    noise_sd > 0 && (mu_o += noise_sd * randn(rng))
                    column(dt, y).data[r] = mu_o
                end
            end
            push!(reasons, prop.reason)
            push!(iters, it)
            push!(des_hist, NaN)
            for y in ys
                push!(loo_hist[y], NaN)
                push!(err_hist[y], NaN)
            end
        end
        # Recompute desirability & diagnostics after batch completes
        st_after = bayesian_optimization_step(dt, ys, xs; batch_size = 1, goals = goals,
                                              bounds = bounds, inference = inference, seed = seed + it * 31)
        for (idx, r) in enumerate(st_after.rows)
            des_hist[r] = st_after.obs_des[idx]
        end
        for d in st_after.diagnostics
            y_sym = Symbol(d.y)
            loo_hist[y_sym][end] = d.loo_r2
            err_hist[y_sym][end] = d.meas_error
        end
    end

    # Attach/update standard simulator tracking columns
    n_tot = n_rows(dt)
    function set_or_add!(name::String, data; dtype = :Numeric, mtype = :Continuous)
        if has_column(dt, name)
            delete_columns!(dt, [name])
        end
        add_column!(dt, Column(name, data; data_type = dtype, modeling_type = mtype))
    end
    set_or_add!("Experiment Number", collect(1:n_tot); dtype = :Numeric, mtype = :Continuous)
    set_or_add!("Iteration", iters; dtype = :Numeric, mtype = :Nominal)
    set_or_add!("Reason Added", reasons; dtype = :Character, mtype = :Nominal)
    if add_purpose
        purposes = String[JDoEStats._bo_purpose(r) for r in reasons]
        set_or_add!("Purpose", purposes; dtype = :Character, mtype = :Nominal)
    end
    set_or_add!("Observed Joint Desirability", des_hist; dtype = :Numeric, mtype = :Continuous)
    for y in ys
        set_or_add!("LOO RSq - $(y)", loo_hist[y]; dtype = :Numeric, mtype = :Continuous)
        set_or_add!("Meas Error - $(y)", err_hist[y]; dtype = :Numeric, mtype = :Continuous)
    end
    dt.metadata["Batch Size"] = batch_size
    dt.metadata["bayesopt_historical_rows"] = n0

    # Attach visualization & simulation table scripts
    vis_scripts = [
        ("Desirability vs Experiment", "Graph Builder( Variables( X( :Name(\"Experiment Number\") ), Y( :Name(\"Observed Joint Desirability\") ) ) );"),
        ("Y Responses vs Experiment", "Graph Builder( Variables( X( :Name(\"Experiment Number\") ), Y( :$(ys[1]) ) ) );"),
        ("Model Diagnostics vs Experiment", "Graph Builder( Variables( X( :Name(\"Experiment Number\") ), Y( :Name(\"LOO RSq - $(ys[1])\") ) ) );"),
        ("X Factor Scatterplot Matrix", "Scatterplot Matrix( Y( $(join([":$x" for x in xs], ", ")) ) );"),
    ]
    if length(xs) >= 3
        push!(vis_scripts, ("X Factor 3D Scatterplot", "Scatterplot 3D( Y( :$(xs[1]), :$(xs[2]), :$(xs[3]) ) );"))
    end
    for (sname, ssrc) in vis_scripts
        idx = findfirst(s -> s.name == sname, dt.table_scripts)
        if idx === nothing
            push!(dt.table_scripts, TableScript(sname, ssrc))
        else
            dt.table_scripts[idx] = TableScript(sname, ssrc)
        end
    end
    return (table = dt, n_hist = n0, n_total = n_tot, best_des = maximum(filter(isfinite, des_hist)),
            des_hist = des_hist, reasons = reasons, loo_hist = loo_hist, err_hist = err_hist,
            backend = step0.backend)
end

function _bayesopt_report(res, ys::Vector{Symbol}, xs::Vector{Symbol}, batch_size::Int)
    exp_n = collect(1.0:res.n_total)
    best_so_far = Float64[maximum(filter(isfinite, res.des_hist[1:i])) for i in 1:res.n_total]
    des_plot = PlotNode(PlotSpec(:time_series_plot;
        data = Dict("t" => exp_n, "y" => res.des_hist, "ft" => exp_n, "fy" => best_so_far),
        options = Dict("ylabel" => "Observed Joint Desirability",
                       "title" => "Desirability vs Experiment (Batch Size = $batch_size, $(res.backend))")))
    y1 = ys[1]
    y1_vals = Float64[Float64(v) for v in column(res.table, y1).data]
    y_plot = PlotNode(PlotSpec(:time_series_plot;
        data = Dict("t" => exp_n, "y" => y1_vals, "ft" => Float64[], "fy" => Float64[]),
        options = Dict("ylabel" => String(y1), "title" => "Y Responses vs Experiment: $(y1)")))
    diag_t = Float64[Float64(i) for i in 1:res.n_total if isfinite(res.loo_hist[y1][i])]
    diag_r2 = Float64[res.loo_hist[y1][i] for i in 1:res.n_total if isfinite(res.loo_hist[y1][i])]
    diag_plot = PlotNode(PlotSpec(:time_series_plot;
        data = Dict("t" => diag_t, "y" => diag_r2, "ft" => Float64[], "fy" => Float64[]),
        options = Dict("ylabel" => "LOO RSquare", "title" => "Model Diagnostics vs Experiment: LOO RSq - $(y1)")))
    purposes = [JDoEStats._bo_purpose(r) for r in res.reasons]
    p_lvls = ["Historical", "Exploration", "Exploitation", "Repeat Best"]
    p_cnts = Float64[count(==(l), purposes) for l in p_lvls]
    p_plot = PlotNode(PlotSpec(:bar_chart;
        data = Dict("levels" => p_lvls, "counts" => p_cnts),
        options = Dict("column" => "Experiment Purpose Breakdown")))
    kids = ReportNode[
        des_plot, y_plot, diag_plot, p_plot,
        TextNode("Backend: $(res.backend)   Historical Runs: $(res.n_hist)   Total Runs: $(res.n_total)   Best Joint Desirability: $(round(res.best_des; digits=4))"),
        OutlineNode("Purpose Summary", TableNode(["Purpose", "Count", "Percent (%)"],
            Any[Any[p_lvls[i], Int(p_cnts[i]), 100.0 * p_cnts[i] / res.n_total] for i in eachindex(p_lvls)])),
    ]
    if length(xs) >= 3
        x1 = Float64[Float64(v) for v in column(res.table, xs[1]).data]
        x2 = Float64[Float64(v) for v in column(res.table, xs[2]).data]
        x3 = Float64[Float64(v) for v in column(res.table, xs[3]).data]
        push!(kids, OutlineNode("X Factor 3D Scatterplot",
            PlotNode(PlotSpec(:scatterplot_3d;
                data = Dict("x" => x1, "y" => x2, "z" => x3),
                options = Dict("xlabel" => String(xs[1]), "ylabel" => String(xs[2]),
                               "zlabel" => String(xs[3]), "title" => "Factor Space Exploration (3D)")))))
    end
    return AnalysisReport(:BayesOptSimulator, Dict(:Y => ys, :X => xs, :BatchSize => batch_size),
                          OutlineNode("Bayes Opt Simulator", kids);
                          script = ["Bayes Opt Simulator( Y( $(join([":$y" for y in ys], ", ")) ), X( $(join([":$x" for x in xs], ", ")) ), Batch Size( $batch_size ) );"])
end

function _desktop_bayesopt(request::AbstractDict, operation::String)
    if operation == "bayesopt_sim_example"
        dt = _bayesopt_example_table()
        SESSION[] = Session(dt, dt.name, copy(SESSION[].script))
        _desktop_clear_report!()
        _DESKTOP_OFFSET[] = 0
        return Dict{String,Any}("created_table" => true, "name" => dt.name,
                                "rows" => n_rows(dt), "cols" => n_cols(dt))
    elseif operation == "bayesopt_sim_reset"
        table = require_table(SESSION[])
        if has_column(table, "Reason Added")
            keep = [i for i in 1:n_rows(table) if string(column(table, "Reason Added").data[i]) == "Historical"]
            if !isempty(keep) && length(keep) < n_rows(table)
                table = subset_table(table; rows = keep)
            end
        end
        drop = [c.name for c in table.columns if c.name in ("Experiment Number", "Iteration", "Reason Added", "Purpose", "Observed Joint Desirability") ||
                startswith(c.name, "LOO RSq - ") || startswith(c.name, "Meas Error - ")]
        isempty(drop) || delete_columns!(table, drop)
        SESSION[] = Session(table, table.name, copy(SESSION[].script))
        _desktop_clear_report!()
        _DESKTOP_OFFSET[] = 0
        return Dict{String,Any}("reset" => true, "rows" => n_rows(table))
    elseif operation == "bayesopt_sim_run"
        table = require_table(SESSION[])
        ys = Symbol.(_desktop_names(request, "responses"))
        xs = Symbol.(_desktop_names(request, "factors"))
        preds = Symbol.(_desktop_names(request, "predictors"; default = String[]))
        iters = _desktop_integer(request, "iterations"; default = 5, min = 1, max = 100)
        bs = _desktop_integer(request, "batch_size"; default = 1, min = 1, max = 20)
        seed = _desktop_integer(request, "seed"; default = 42, min = 0, max = 1_000_000)
        add_purpose = _desktop_boolean(request, "add_purpose"; default = true)
        random_start = _desktop_boolean(request, "random_start"; default = false)
        init_n = _desktop_integer(request, "init_n"; default = 4, min = 3, max = 500)
        clone = _desktop_boolean(request, "clone_table"; default = false)
        noise_sd = _doe_number(request, "noise_sd"; default = 0.0)
        inf = Symbol(lowercase(_desktop_string(request, "inference"; default = "fast")))
        res = _bo_run_sequence(table, ys, preds, xs; iterations = iters, batch_size = bs, seed = seed,
                               add_purpose = add_purpose, random_start = random_start, init_n = init_n,
                               noise_sd = noise_sd, inference = inf)
        res.table.name = clone ? "$(table.name) (BayesOpt B$bs)" : table.name
        SESSION[] = Session(res.table, res.table.name, copy(SESSION[].script))
        _DESKTOP_OFFSET[] = 0
        rep = _bayesopt_report(res, ys, xs, bs)
        _record_report!(SESSION[], rep)
        return Dict{String,Any}("report_opened" => true, "rows" => res.n_total,
                                "best_desirability" => res.best_des, "backend" => res.backend)
    elseif operation == "bayesopt_sim_multirun"
        table = require_table(SESSION[])
        ys = Symbol.(_desktop_names(request, "responses"))
        xs = Symbol.(_desktop_names(request, "factors"))
        preds = Symbol.(_desktop_names(request, "predictors"; default = String[]))
        iters = _desktop_integer(request, "iterations"; default = 5, min = 1, max = 50)
        bs = _desktop_integer(request, "batch_size"; default = 1, min = 1, max = 10)
        n_runs = _desktop_integer(request, "n_runs"; default = 5, min = 2, max = 50)
        seed = _desktop_integer(request, "seed"; default = 42, min = 0, max = 1_000_000)
        noise_sd = _doe_number(request, "noise_sd"; default = 0.0)
        trajectories = Vector{Float64}[]
        finals = Float64[]
        run_rows = Any[]
        for r in 1:n_runs
            sim = _bo_run_sequence(table, ys, preds, xs; iterations = iters, batch_size = bs,
                                   seed = seed + r * 101, noise_sd = noise_sd, inference = :fast)
            best_curve = Float64[maximum(filter(isfinite, sim.des_hist[1:i])) for i in 1:sim.n_total]
            push!(trajectories, best_curve)
            push!(finals, sim.best_des)
            push!(run_rows, Any["Run $r", seed + r * 101, sim.n_total, sim.best_des])
        end
        m_len = minimum(length, trajectories)
        gx = collect(1.0:m_len)
        mean_curve = Float64[JDoEStats.mean(tr[i] for tr in trajectories) for i in 1:m_len]
        min_curve = Float64[minimum(tr[i] for tr in trajectories) for i in 1:m_len]
        max_curve = Float64[maximum(tr[i] for tr in trajectories) for i in 1:m_len]
        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict("x" => Float64[], "y" => Float64[], "gx" => gx,
                        "curve_names" => String["Mean Best Desirability", "Max Across Runs", "Min Across Runs"],
                        "curves" => Vector{Float64}[mean_curve, max_curve, min_curve]),
            options = Dict("xlabel" => "Experiment Number", "ylabel" => "Best Joint Desirability",
                           "title" => "Multi-Run Bayes Opt Convergence ($n_runs runs, Batch Size = $bs)")))
        sum_tab = TableNode(["Metric", "Value"], Any[
            Any["Monte Carlo Runs", n_runs], Any["Iterations × Batch Size", "$iters × $bs"],
            Any["Mean Final Desirability", JDoEStats.mean(finals)], Any["Median Final Desirability", JDoEStats.median(finals)],
            Any["Min / Max Final Desirability", "$(round(minimum(finals); digits=4)) / $(round(maximum(finals); digits=4))"],
        ])
        rep = AnalysisReport(:BayesOptMultiRun, Dict(:Y => ys, :X => xs, :Runs => n_runs),
            OutlineNode("Multi-Run Bayes Opt Simulation", ReportNode[
                plot, OutlineNode("Convergence Summary", sum_tab),
                OutlineNode("Per-Run Results", TableNode(["Run", "Seed", "Total Experiments", "Final Best Desirability"], run_rows)),
            ]);
            script = ["Multi-Run Bayes Opt( Runs( $n_runs ), Iterations( $iters ), Batch Size( $bs ) );"])
        _record_report!(SESSION[], rep)
        return Dict{String,Any}("report_opened" => true, "runs" => n_runs,
                                "mean_final_desirability" => JDoEStats.mean(finals))
    elseif operation == "bayesopt_sim_compare"
        table = require_table(SESSION[])
        ys = Symbol.(_desktop_names(request, "responses"))
        xs = Symbol.(_desktop_names(request, "factors"))
        preds = Symbol.(_desktop_names(request, "predictors"; default = String[]))
        iters = _desktop_integer(request, "iterations"; default = 5, min = 1, max = 50)
        seed = _desktop_integer(request, "seed"; default = 42, min = 0, max = 1_000_000)
        raw_paths = get(request, "file_paths", Any[])
        raw_batches = get(request, "batch_sizes", Any[1, 2, 3])
        tables_to_cmp = Tuple{String,Int,DataTable}[]
        if raw_paths isa AbstractVector && length(raw_paths) >= 2
            for p in raw_paths
                ps = strip(String(p))
                isempty(ps) && continue
                t_load = read_document(url_to_path(ps))
                bs_v = Int(get(t_load.metadata, "Batch Size", 1))
                push!(tables_to_cmp, (isempty(t_load.name) ? basename(ps) : t_load.name, bs_v, t_load))
            end
        else
            batches = Int[Int(b) for b in raw_batches if b isa Integer && 1 <= b <= 20]
            isempty(batches) && (batches = [1, 2, 3])
            for bs in batches
                sim = _bo_run_sequence(table, ys, preds, xs; iterations = iters, batch_size = bs,
                                       seed = seed, inference = :fast)
                push!(tables_to_cmp, ("Batch Size $bs", bs, sim.table))
            end
        end
        length(tables_to_cmp) >= 2 || throw(ArgumentError("Compare Results requires at least 2 approaches or tables."))

        # Build concatenated comparison table with Source Table & Source Batch Size
        src_col = String[]; bs_col = Int[]; exp_col = Int[]; purp_col = String[]; des_col = Float64[]
        ycols = Dict(y => Float64[] for y in ys)
        xcols = Dict(x => Float64[] for x in xs)
        curve_names = String[]; curves = Vector{Float64}[]; sum_rows = Any[]
        max_len = 0
        for (lbl, bsv, dt_i) in tables_to_cmp
            nr = n_rows(dt_i)
            max_len = max(max_len, nr)
            des_v = has_column(dt_i, "Observed Joint Desirability") ?
                Float64[v isa Real && isfinite(v) ? Float64(v) : NaN for v in column(dt_i, "Observed Joint Desirability").data] :
                fill(NaN, nr)
            purp_v = has_column(dt_i, "Purpose") ? String[string(v) for v in column(dt_i, "Purpose").data] : fill("Historical", nr)
            for i in 1:nr
                push!(src_col, lbl); push!(bs_col, bsv); push!(exp_col, i)
                push!(purp_col, purp_v[i]); push!(des_col, des_v[i])
                for y in ys; push!(ycols[y], Float64(column(dt_i, y).data[i])); end
                for x in xs; push!(xcols[x], Float64(column(dt_i, x).data[i])); end
            end
            best_c = Float64[let f = filter(isfinite, des_v[1:i]); isempty(f) ? NaN : maximum(f) end for i in 1:nr]
            push!(curve_names, lbl); push!(curves, best_c)
            n_expl = count(==("Exploration"), purp_v); n_expt = count(==("Exploitation"), purp_v)
            push!(sum_rows, Any[lbl, bsv, nr, maximum(filter(isfinite, des_v); init = NaN), n_expl, n_expt])
        end
        # Pad shorter curves with their final value for overlay plotting
        gx = collect(1.0:max_len)
        padded = [length(c) == max_len ? c : vcat(c, fill(last(c), max_len - length(c))) for c in curves]
        cmp_cols = Column[
            Column("Source Table", src_col; data_type = :Character, modeling_type = :Nominal),
            Column("Source Batch Size", bs_col; data_type = :Numeric, modeling_type = :Nominal),
            Column("Experiment Number", exp_col; data_type = :Numeric, modeling_type = :Continuous),
            Column("Purpose", purp_col; data_type = :Character, modeling_type = :Nominal),
            Column("Observed Joint Desirability", des_col; data_type = :Numeric, modeling_type = :Continuous),
        ]
        for y in ys; push!(cmp_cols, Column(String(y), ycols[y])); end
        for x in xs; push!(cmp_cols, Column(String(x), xcols[x])); end
        cmp_dt = DataTable("BayesOpt Compare Results"; columns = cmp_cols)
        SESSION[] = Session(cmp_dt, cmp_dt.name, copy(SESSION[].script))
        _DESKTOP_OFFSET[] = 0

        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict("x" => Float64[], "y" => Float64[], "gx" => gx,
                        "curve_names" => curve_names, "curves" => padded),
            options = Dict("xlabel" => "Experiment Number", "ylabel" => "Best Joint Desirability",
                           "title" => "Compare Approaches: Desirability vs Experiment")))
        rep = AnalysisReport(:BayesOptCompare, Dict(:Approaches => curve_names),
            OutlineNode("Bayes Opt Compare Results", ReportNode[
                plot,
                OutlineNode("Approach Summary", TableNode(["Source Table", "Batch Size", "Total Runs", "Best Desirability", "Exploration Runs", "Exploitation Runs"], sum_rows)),
            ]);
            script = ["Bayes Opt Compare Results();"])
        _record_report!(SESSION[], rep)
        return Dict{String,Any}("report_opened" => true, "created_table" => true,
                                "approaches" => length(curve_names), "rows" => n_rows(cmp_dt))
    end
    throw(ArgumentError("Unknown Bayes Opt Simulator operation '$operation'."))
end
