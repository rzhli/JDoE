#!/usr/bin/env julia
# Reproducible builder for examples/depth-filtration.jdoe
# Case study: Y. Pan et al., Chem. Eng. Res. Des. 218 (2025) 281-288, Table 10.

using JDoEData

path = joinpath(dirname(@__DIR__), "examples", "depth-filtration.jdoe")
old = load_table(path)

col_notes = Dict{String,String}(
    "Pattern" => "Full-factorial coded run pattern (- / + / 0 for Feed Flux, Primary and Secondary filter levels).",
    "Primary Depth Filter" => "Discrete 2-level primary depth filter grade: 4070PC (40 um, charge 1.0) vs S870PC (1 um, charge 1.67).",
    "Secondary Depth Filter" => "Discrete 3-level secondary depth filter grade: H0HP (4 um, charge 0), H2HP (2 um, charge 1.0), H4HP (1 um, charge 1.2).",
    "Feed Flux" => "Continuous feed flux (100-200 LMH; center points at 150 LMH).",
    "Primary filter charge" => "Proportional surface charge of primary depth filter (4070PC = 1.0, S870PC = 1.67; collinear with primary pore size).",
    "Primary filter pore size" => "Nominal pore size of primary depth filter (4070PC = 40 um, S870PC = 1 um). Mapped from 2 discrete grades to Continuous per Table 10.",
    "Secondary filter charge" => "Proportional surface charge of secondary depth filter (H0HP = 0, H2HP = 1.0, H4HP = 1.2). Mapped from 3 discrete grades to Continuous per Table 10.",
    "Secondary filter pore size" => "Nominal pore size of secondary depth filter (H0HP = 4 um, H2HP = 2 um, H4HP = 1 um). Physically 3 discrete filter grades, modeled as Continuous per Table 10 for Fig. 3 Prediction Profiler & Fig. 4 2D Design Space.",
    "Primary filter Δ pressure" => "Type-I Design Space response. Acceptance limit: <= 0.8 bar (Minimize).",
    "Secondary filter Δ pressure" => "Type-I Design Space response. Acceptance limit: <= 1.0 bar (Minimize).",
    "Capacity" => "Type-I Design Space response (throughput loading capacity). Acceptance limit: >= 150 L/m^2 (Maximize).",
    "HCPs Reduction" => "Type-I Design Space response (host cell protein clearance). Acceptance limit: >= 50% (Maximize).",
    "Time" => "Type-I Design Space response (total filtration feed time). Acceptance limit: <= 120 min (Minimize).",
    "HMW" => "Product quality attribute: high-molecular-weight aggregate content (%).",
    "Monomer" => "Product quality attribute: bispecific antibody monomer purity (%).",
    "Yield" => "Product recovery yield (%). Acceptance target: >= 85%.",
)

new_cols = Column[]
for c in old.columns
    cname = c.name == "Group" ? "Pattern" : c.name
    props = ColumnProperty[p for p in c.properties if !(p isa Notes)]
    if haskey(col_notes, cname)
        push!(props, Notes(col_notes[cname]))
    end
    push!(new_cols, Column(cname, copy(c.data);
        data_type = c.data_type,
        modeling_type = c.modeling_type,
        properties = props))
end

notes_text = """QbD Case Study — Dual-Stage Depth Filtration Clarification (Bispecific Antibody, CHO Harvest)
Source: Y. Pan et al., Chemical Engineering Research and Design 218 (2025) 281–288, Table 10 (18 runs: 2×2×3 full factorial + 6 center points).

Factor Encoding Note (Discrete vs. Continuous):
• Primary Depth Filter (4070PC, S870PC) and Secondary Depth Filter (H0HP, H2HP, H4HP) are physically discrete filter grades (kept as Nominal columns).
• Following Table 10 of the paper, each grade is also mapped to its proportional physical pore size and surface charge (Continuous columns: Primary pore size 40/1 μm, charge 1/1.67; Secondary pore size 4/2/1 μm, charge 0/1/1.2) so Fit Model, Prediction Profiler (Fig. 3), and Contour Profiler Design Space (Fig. 4) can evaluate continuous response surfaces across Feed Flux × Secondary filter pore size.
• Run "Model (Design Space - 5 Type-I Responses)" to reproduce Fig. 3 & Fig. 4, or "Model (Discrete Filter Types)" to compare a purely discrete categorical factor model.

Design Space Limits (Type-I Responses):
Primary ΔP ≤ 0.8 bar | Secondary ΔP ≤ 1.0 bar | Capacity ≥ 150 L/m² | HCPs Reduction ≥ 50% | Time ≤ 120 min (Yield ≥ 85%)."""

table_vars = Dict{String,Any}(
    "Design" => "Full Factorial 2×2×3 + 6 Center Points (18 runs)",
    "Source" => "Y. Pan et al., Chem. Eng. Res. Des. 218 (2025) 281–288 (Table 10)",
    "Notes" => notes_text,
)

scripts = TableScript[
    TableScript("Model (Design Space - 5 Type-I Responses)",
        """Fit Model(Y(:"Primary filter Δ pressure"n, :"Secondary filter Δ pressure"n, :Capacity, :"HCPs Reduction"n, :Time), Effects(:"Feed Flux"n, :"Primary filter pore size"n, :"Secondary filter pore size"n, :"Secondary filter charge"n, :"Feed Flux"n * :"Secondary filter pore size"n), Personality("Standard Least Squares"), Run);"""),
    TableScript("Model (All 8 Responses)",
        """Fit Model(Y(:"Primary filter Δ pressure"n, :"Secondary filter Δ pressure"n, :Capacity, :"HCPs Reduction"n, :Time, :HMW, :Monomer, :Yield), Effects(:"Feed Flux"n, :"Primary filter pore size"n, :"Secondary filter pore size"n, :"Secondary filter charge"n, :"Feed Flux"n * :"Secondary filter pore size"n), Personality("Standard Least Squares"), Run);"""),
    TableScript("Model (Discrete Filter Types)",
        """Fit Model(Y(:"Primary filter Δ pressure"n, :"Secondary filter Δ pressure"n, :Capacity, :"HCPs Reduction"n, :Time), Effects(:"Feed Flux"n, :"Primary Depth Filter"n, :"Secondary Depth Filter"n, :"Feed Flux"n * :"Secondary Depth Filter"n), Personality("Standard Least Squares"), Run);"""),
    TableScript("Distribution (Responses)",
        """Distribution(Continuous Distribution(Column(:"Primary filter Δ pressure"n)), Continuous Distribution(Column(:"Secondary filter Δ pressure"n)), Continuous Distribution(Column(:Capacity)), Continuous Distribution(Column(:"HCPs Reduction"n)), Continuous Distribution(Column(:Time)));"""),
]
for s in old.table_scripts
    if s.name == "DOE Dialog"
        push!(scripts, s)
    end
end

dt = DataTable("Depth Filtration (Table 10)";
    columns = new_cols,
    table_variables = table_vars,
    table_scripts = scripts,
    metadata = copy(old.metadata))

save_table(dt, path)

dt2 = load_table(path)
println("Saved & verified: ", dt2.name, " (", n_rows(dt2), " x ", n_cols(dt2), ")")
println("Col 1: ", dt2.columns[1].name, " | Table vars: ", sort!(collect(keys(dt2.table_variables))))
println("Scripts: ", [s.name for s in dt2.table_scripts])
