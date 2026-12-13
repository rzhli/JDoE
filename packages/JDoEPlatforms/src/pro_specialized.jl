# ---------------------------------------------------------------------------
# Pro Specialized, Reliability Simulation, Uplift & Life Sciences platforms
# (13 platforms):
#   :FunctionalDataExplorer, :ProcessHistoryExplorer, :StructuralEquationModels,
#   :ReliabilityBlockDiagram, :RepairableSystemsSimulation, :Uplift,
#   :MarkerStatistics, :MarkerSimulation, :MarkerRelatedness, :MarkerAdmixture,
#   :MarkerImputation, :LifeSciencesNormalization, :DistanceMatrix.
# ---------------------------------------------------------------------------

function _run(::Val{:FunctionalDataExplorer}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true)
    (length(roles.y) == 1 && length(roles.x) == 1 && length(roles.group) == 1) ||
        throw(ArgumentError("Functional Data Explorer requires Output (Y), Input/Time (X), and Function ID (Group)."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.functional_pca_fit(sub, roles.y[1], roles.x[1], roles.group[1])
        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict("x" => Float64[], "y" => Float64[], "gx" => res.grid,
                        "curve_names" => String["Mean Function"], "curves" => Vector{Float64}[res.mean_curve]),
            options = Dict("xlabel" => String(roles.x[1]), "ylabel" => String(roles.y[1]),
                           "title" => "Functional Mean Curve ($(length(res.ids)) functions)")))
        fpc_tab = TableNode(["FPC", "Eigenvalue", "% Variance"],
                            Any[Any["FPC $i", res.eigenvalues[i], res.pct_var[i]] for i in eachindex(res.eigenvalues)])
        sc_rows = Any[vcat(Any[res.ids[i]], Any[res.scores[i, j] for j in 1:size(res.scores, 2)]) for i in 1:min(length(res.ids), 100)]
        sc_hdr = vcat(["ID"], ["FPC $j" for j in 1:size(res.scores, 2)])
        kids = ReportNode[plot, OutlineNode("Functional PCA Eigenvalues", fpc_tab), OutlineNode("FPC Scores", TableNode(sc_hdr, sc_rows))]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("FDE " * suffix, kids))
    end
    return AnalysisReport(:FunctionalDataExplorer, Dict(:Y => roles.y, :X => roles.x, :Group => roles.group, :By => roles.by),
                          OutlineNode("Functional Data Explorer", children);
                          script = [string("Functional Data Explorer( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:ProcessHistoryExplorer}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    rep = _run(Val(:ResponseScreening), dt, roles; options = options)
    return AnalysisReport(:ProcessHistoryExplorer, rep.input,
                          OutlineNode("Process History Explorer", rep.root.children);
                          script = [string("Process History Explorer( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:StructuralEquationModels}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 3 || throw(ArgumentError("Structural Equation Models requires at least 3 continuous indicator Y columns."))
    all(c -> _is_continuous(dt, c), roles.y) || throw(ArgumentError("SEM indicators must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.sem_fit(sub, roles.y)
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => res.names, "counts" => res.loadings),
            options = Dict("column" => "Standardized Factor Loadings (1-Factor CFA)")))
        fit_tab = TableNode(["Fit Index", "Value"], Any[
            Any["Observations (N)", res.n], Any["ChiSquare", res.chisq], Any["DF", res.df],
            Any["Prob > ChiSq", _val(res.p_value)], Any["CFI", res.cfi],
            Any["RMSEA", res.rmsea], Any["SRMR", res.srmr],
        ])
        ltab = TableNode(["Indicator", "Loading (λ)", "Unique Variance (ψ)", "R-Square"],
                         Any[Any[res.names[j], res.loadings[j], res.unique_var[j], res.loadings[j]^2] for j in eachindex(res.names)])
        kids = ReportNode[plot, OutlineNode("Model Fit Summary", fit_tab), OutlineNode("Parameter Estimates", ltab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("SEM " * suffix, kids))
    end
    return AnalysisReport(:StructuralEquationModels, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Structural Equation Models", children);
                          script = [string("Structural Equation Models( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:ReliabilityBlockDiagram}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Reliability Block Diagram requires at least one component failure-time Y column."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    topo = Symbol(get(opts, :topology, :series))
    k_of_n = Int(get(opts, :k_of_n, 1))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.reliability_block_diagram(sub, roles.y; topology = topo, k_of_n = k_of_n)
        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict("x" => Float64[], "y" => Float64[], "gx" => res.time,
                        "curve_names" => String["System Reliability ($(res.topology))"],
                        "curves" => Vector{Float64}[res.reliability]),
            options = Dict("xlabel" => "Time", "ylabel" => "Reliability R(t)",
                           "title" => "Reliability Block Diagram ($(res.topology), MTTF = $(round(res.mttf; sigdigits=4)))")))
        ctab = TableNode(["Component", "Weibull Shape (β)", "Weibull Scale (α)", "Component MTTF"],
                         Any[Any[c.name, c.shape, c.scale, c.mttf] for c in res.components])
        kids = ReportNode[plot, TextNode("Topology: $(res.topology)   Components: $(length(res.components))   System MTTF: $(round(res.mttf; sigdigits=5))"),
                          OutlineNode("Component Weibull Fits", ctab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("RBD " * suffix, kids))
    end
    return AnalysisReport(:ReliabilityBlockDiagram, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Reliability Block Diagram", children);
                          script = [string("Reliability Block Diagram( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:RepairableSystemsSimulation}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Repairable Systems Simulation requires at least one failure-time Y column."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    horizon = Float64(get(opts, :horizon, 1000.0))
    mttr = Float64(get(opts, :mttr, 5.0))
    n_sims = Int(get(opts, :n_sims, 200))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.repairable_systems_sim(sub, roles.y; horizon = horizon, mttr = mttr, n_sims = n_sims)
        plot = PlotNode(PlotSpec(:histogram;
            data = Dict("values" => res.availabilities),
            options = Dict("column" => "Simulated System Availability", "bins" => 15)))
        tab = TableNode(["Metric", "Value"], Any[
            Any["Simulations", res.n_sims], Any["Mission Horizon", res.horizon], Any["Mean Repair Time (MTTR)", res.mttr],
            Any["Mean Availability", res.mean_availability], Any["5th Percentile Availability", res.availability_q05],
            Any["Expected Failures", res.mean_failures], Any["Expected Total Downtime", res.mean_downtime],
        ])
        kids = ReportNode[plot, OutlineNode("Simulation Summary", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("RSS " * suffix, kids))
    end
    return AnalysisReport(:RepairableSystemsSimulation, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Repairable Systems Simulation", children);
                          script = [string("Repairable Systems Simulation( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:Uplift}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true)
    (length(roles.y) == 1 && !isempty(roles.x) && length(roles.group) == 1) ||
        throw(ArgumentError("Uplift requires one Response (Y), at least one Predictor (X), and one binary Treatment (Group) column."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = JDoEStats.uplift_fit(sub, roles.y[1], roles.group[1], roles.x)
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => String[l.subgroup for l in res.leaves],
                        "counts" => Float64[l.uplift for l in res.leaves]),
            options = Dict("column" => "Subgroup Uplift ($(res.treatment_level) - $(res.control_level))")))
        ltab = TableNode(["Subgroup", "N", "Treated", "Control", "Estimated Uplift"],
                         Any[Any[l.subgroup, l.n, l.n_treat, l.n_ctrl, l.uplift] for l in res.leaves])
        kids = ReportNode[plot, TextNode("Overall Average Uplift = $(round(res.overall_uplift; sigdigits=4)) (N = $(res.n))"),
                          OutlineNode("Uplift Subgroups", ltab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Uplift " * suffix, kids))
    end
    return AnalysisReport(:Uplift, Dict(:Y => roles.y, :X => roles.x, :Group => roles.group, :By => roles.by),
                          OutlineNode("Uplift", children);
                          script = [string("Uplift( ", join(roles_script(roles), ", "), " );")])
end

# Life Sciences Suite (7 platforms) -------------------------------------------

function _run(::Val{:MarkerStatistics}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Marker Statistics requires at least one genotype marker column."))
    rows = JDoEStats.marker_statistics(dt, roles.y)
    plot = PlotNode(PlotSpec(:bar_chart;
        data = Dict("levels" => String[r.marker for r in rows[1:min(end, 20)]],
                    "counts" => Float64[r.maf for r in rows[1:min(end, 20)]]),
        options = Dict("column" => "Minor Allele Frequency (MAF)")))
    tab = TableNode(["Marker", "N", "Missing %", "MAF", "Obs Het", "Exp Het", "HWE ChiSq", "HWE p-Value"],
                    Any[Any[r.marker, r.n, r.missing_pct, r.maf, r.het_obs, r.het_exp, r.hwe_chisq, _val(r.hwe_p)] for r in rows])
    return AnalysisReport(:MarkerStatistics, Dict(:Y => roles.y),
                          OutlineNode("Marker Statistics", ReportNode[plot, OutlineNode("Summary by Marker", tab)]);
                          script = [string("Marker Statistics( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:MarkerSimulation}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles)
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    ns = Int(get(opts, :n_samples, 50)); nm = Int(get(opts, :n_markers, 10))
    res = JDoEStats.marker_simulation(; n_samples = ns, n_markers = nm)
    plot = PlotNode(PlotSpec(:bar_chart;
        data = Dict("levels" => String["M$i" for i in 1:nm], "counts" => res.mafs),
        options = Dict("column" => "Simulated Marker Allele Frequencies")))
    tab = TableNode(["Marker", "Simulated Allele Frequency (p)", "Expected Heterozygosity"],
                    Any[Any["M$i", res.mafs[i], 2 * res.mafs[i] * (1 - res.mafs[i])] for i in 1:nm])
    return AnalysisReport(:MarkerSimulation, Dict(:Samples => ns, :Markers => nm, :table => res.table),
                          OutlineNode("Marker Simulation", ReportNode[plot, TextNode("Simulated $ns samples × $nm diploid HWE markers."),
                                                                      OutlineNode("Simulated Marker Parameters", tab)]);
                          script = ["Marker Simulation( Samples( $ns ), Markers( $nm ) );"])
end

function _run(::Val{:MarkerRelatedness}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles)
    length(roles.y) >= 2 || throw(ArgumentError("Marker Relatedness requires at least two marker columns."))
    res = JDoEStats.marker_relatedness(dt, roles.y)
    k = min(res.n, 20)
    plot = PlotNode(PlotSpec(:cell_plot;
        data = Dict{String,Any}("matrix" => res.grm[1:k, 1:k], "columns" => String["S$i" for i in 1:k],
                                "row_labels" => String["S$i" for i in 1:k]),
        options = Dict{String,Any}("standardized" => false, "title" => "Genomic Relationship Matrix (VanRaden)")))
    tab = TableNode(["Metric", "Value"], Any[
        Any["Samples (N)", res.n], Any["Markers (M)", res.m],
        Any["Mean Diagonal (1 + F)", res.mean_diag], Any["Max Off-Diagonal Kinship", res.max_offdiag],
    ])
    return AnalysisReport(:MarkerRelatedness, Dict(:Y => roles.y),
                          OutlineNode("Marker Relatedness", ReportNode[plot, OutlineNode("GRM Summary", tab)]);
                          script = [string("Marker Relatedness( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:MarkerAdmixture}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles)
    length(roles.y) >= 2 || throw(ArgumentError("Marker Admixture requires at least two marker columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    k = Int(get(opts, :k, 2))
    res = JDoEStats.marker_admixture(dt, roles.y; k = k)
    cnts = Float64[count(==(c), res.assignments) for c in 1:res.k]
    plot = PlotNode(PlotSpec(:bar_chart;
        data = Dict("levels" => String["Pop $c" for c in 1:res.k], "counts" => cnts),
        options = Dict("column" => "Assigned Ancestral Population Sizes (K=$(res.k))")))
    qrows = Any[vcat(Any["S$i", "Pop $(res.assignments[i])"], Any[res.proportions[i, c] for c in 1:res.k]) for i in 1:min(res.n, 100)]
    qhdr = vcat(["Sample", "Primary Pop"], ["Q$c" for c in 1:res.k])
    return AnalysisReport(:MarkerAdmixture, Dict(:Y => roles.y),
                          OutlineNode("Marker Admixture", ReportNode[plot, OutlineNode("Ancestry Proportions (Q Matrix)", TableNode(qhdr, qrows))]);
                          script = [string("Marker Admixture( ", join(roles_script(roles; include_x = false), ", "), ", K( $k ) );")])
end

function _run(::Val{:MarkerImputation}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles)
    isempty(roles.y) && throw(ArgumentError("Marker Imputation requires at least one marker column."))
    res = JDoEStats.marker_imputation(dt, roles.y)
    plot = PlotNode(PlotSpec(:bar_chart;
        data = Dict("levels" => String[r.marker for r in res.summary[1:min(end, 20)]],
                    "counts" => Float64[r.missing_imputed for r in res.summary[1:min(end, 20)]]),
        options = Dict("column" => "Missing Genotypes Imputed per Marker")))
    tab = TableNode(["Marker", "Imputed Count", "Modal Genotype"],
                    Any[Any[r.marker, r.missing_imputed, r.mode_value] for r in res.summary])
    return AnalysisReport(:MarkerImputation, Dict(:Y => roles.y),
                          OutlineNode("Marker Imputation", ReportNode[plot, TextNode("Total Imputed Cells: $(res.total_imputed) across $(res.n) samples × $(res.m) markers."),
                                                                      OutlineNode("Imputation Summary", tab)]);
                          script = [string("Marker Imputation( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:LifeSciencesNormalization}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles)
    length(roles.y) >= 2 || throw(ArgumentError("Normalization requires at least two continuous columns."))
    all(c -> _is_continuous(dt, c), roles.y) || throw(ArgumentError("Normalization requires continuous numeric columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    meth = Symbol(get(opts, :method, :quantile))
    res = JDoEStats.life_sciences_normalize(dt, roles.y; method = meth)
    plot = PlotNode(PlotSpec(:parallel_plot;
        data = Dict{String,Any}("matrix" => res.normalized[1:min(end, 40), :], "columns" => String.(roles.y)),
        options = Dict{String,Any}("standardized" => false, "title" => "Normalized Profiles ($(res.method))")))
    tab = TableNode(["Column", "Mean Before", "SD Before", "Mean After", "SD After"],
                    Any[Any[s.column, s.mean_before, s.sd_before, s.mean_after, s.sd_after] for s in res.summary])
    return AnalysisReport(:LifeSciencesNormalization, Dict(:Y => roles.y),
                          OutlineNode("Normalization ($(res.method))", ReportNode[plot, OutlineNode("Normalization Summary", tab)]);
                          script = [string("Normalization( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:DistanceMatrix}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles)
    length(roles.y) >= 2 || throw(ArgumentError("Distance Matrix requires at least two continuous columns."))
    all(c -> _is_continuous(dt, c), roles.y) || throw(ArgumentError("Distance Matrix requires continuous numeric columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    metric = Symbol(get(opts, :metric, :euclidean))
    res = JDoEStats.distance_matrix_compute(dt, roles.y; metric = metric)
    k = min(res.n, 20)
    plot = PlotNode(PlotSpec(:cell_plot;
        data = Dict{String,Any}("matrix" => res.matrix[1:k, 1:k], "columns" => String["R$(res.rows[i])" for i in 1:k],
                                "row_labels" => String["R$(res.rows[i])" for i in 1:k]),
        options = Dict{String,Any}("standardized" => false, "title" => "Pairwise Distance Matrix ($(res.metric))")))
    tab = TableNode(["Metric", "Value"], Any[
        Any["Distance Metric", String(res.metric)], Any["Observations (N)", res.n],
        Any["Min Distance", res.min_dist], Any["Mean Distance", res.mean_dist], Any["Max Distance", res.max_dist],
    ])
    return AnalysisReport(:DistanceMatrix, Dict(:Y => roles.y),
                          OutlineNode("Distance Matrix", ReportNode[plot, OutlineNode("Distance Summary", tab)]);
                          script = [string("Distance Matrix( ", join(roles_script(roles; include_x = false), ", "), " );")])
end
