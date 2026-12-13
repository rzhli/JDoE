# Graphics layer (P4) — `PlotSpec` and the CairoMakie backend (`JDoEGraph`)

The platform layer (P3) records *intent to draw* as `JDoECore.PlotSpec`
placeholders inside the report tree: `PlotSpec(kind; data, options)` with a
`Symbol` kind and string-keyed `Dict`s of plain numbers, strings, vectors and
matrices. The tree itself carries no plotting dependency. `JDoEGraph` is the
one package that knows a plotting library; it renders specs to figures and to
PNG / SVG / PDF files. Per-platform plot inventories are in `Platforms.md`
§1–§9; this document covers the rendering layer. Where the installed tree is
silent the choice is marked *Inferred*.

## 1. Backend and conventions

### Evidence (Observed)

- **Vocabulary.** The reference's string table (`Resources/JMP-en.xstr`) and
  the scripts embedded in its sample tables name the graphs the platforms
  emit — Outlier Box Plot, Quantile Box Plot, Normal Quantile Plot, CDF Plot,
  Mosaic Plot, Density Ellipse, Scatterplot Matrix, and control-chart titles
  of the form `"^CHARTTYPE of ^COLNAME"`. The 41 kinds in `JDoEGraph` are
  exactly the union of the `PlotSpec`s the P3 platforms emit (census per
  platform in `Platforms.md`).
- **Makie API facts** were read from the vendored checkout
  `julia依赖包/Makie.jl` (0.24 dev; reference only, never a `[sources]`
  entry): `Figure`/`Axis`/`Label`; primitives `hist!`, `boxplot!`, `qqnorm!`,
  `ecdfplot!`, `barplot!`, `stairs!`, `scatter!`, `scatterlines!`, `lines!`,
  `band!`, `heatmap!`, `contour!`, `contourf!`, `poly!`, `text!`;
  `axislegend`/`Legend`/`PolyElement`/`Colorbar`; `linkxaxes!`/`linkyaxes!`;
  `hidedecorations!`/`hidespines!`; `Makie.wong_colors()`; and
  `save(path, fig; px_per_unit)`.
- **CairoMakie from the registry** (`compat = "0.15"`). The root and package
  environments record their resolved versions in their respective manifests.
- `Makie` exports its own `PlotSpec`; `JDoEGraph` imports the report types
  explicitly (`using JDoECore: PlotSpec, PlotNode, …`) so the names resolve
  to the report's ones.

### Decisions (Inferred where the tree is silent)

- **Backend.** CairoMakie (the build plan's choice): headless file output,
  pure Julia, no display needed. The render API (`figure`) is
  backend-agnostic; only `save_figure` / `render_report` are Cairo-specific.
- **One renderer per kind**, `_draw!(fig, ::Val{kind}, spec, data)`; the
  `_KINDS` list is the registry and `plot_kinds()` returns a copy. An unknown
  kind or a spec missing required keys renders a text placeholder
  ("No renderer for plot kind :x") instead of throwing; tests assert every
  known kind has a `_draw!` method.
- **Two data shapes.** Most specs embed their vectors (`"values" => v`,
  counts, grids). Specs that reference columns (scatterplot matrix, actual by
  predicted, degradation, Fit Life by X scatter) take the `DataTable` as
  `figure(spec; data = dt)`; when the table or column is missing the renderer
  throws the internal `NeedsData`, which `figure` converts into a
  placeholder.
- **Layout.** One figure per spec, default 640×420, titled by the outline
  path ("Distributions > Yield"). No faceting or multi-panel layouts yet.
- **Palette.** `Makie.wong_colors()` cycled by series index (colorblind-safe
  default; the reference's exact colors are not part of the observed record).
- **Element choices** (all Inferred): horizontal outlier box plot with hidden
  y decorations; normal quantile plot with a robust fit line
  (`qqline = :fitrobust`); histogram bins `clamp(round(√n), 5, 50)`;
  fitted density = pdf-normalized histogram plus the fit's
  `curve_x`/`curve_y` as a red line; density ellipse half-axes at
  `sqrt(-2 ln(1 − p))` (χ² with 2 df); Pareto bars (pooled order) with the
  cumulative-percent curve on a right axis; control charts with
  statistic / center / LCL / UCL lines, violation markers (×) and phase
  separators (vlines); CUSUM with high/low step lines, the decision band and
  the V-mask option; OC curve = detection probability vs the standardized
  shift; dendrogram drawn from `merges` (Box connectors, leaves in DFS order,
  cut coloring at `nclusters`); partition tree from the node table (depth
  from parent chains, node x at its mean), labeled with split, count and
  mean; profiler rows on linked x axes with confidence bands, the current-X
  marker and a desirability strip; contour profiler `contourf` surfaces plus
  one contour line per response at the requested value; correlation color map
  = |r| on `:Blues` with the y axis reversed; survival family as step curves
  (starting at 1) with censor marks, life profilers, MCF steps with a CI
  band, growth cumulative and MTBF lines, per-unit degradation paths with
  spec lines, forecast bars plus cumulative on a right axis.
- **Files.** `render_report(report, dir; format)` writes
  `plot_01_<kind>.<format>` in tree order and returns the paths; PNG defaults
  to `px_per_unit = 2`. Other formats raise `ArgumentError`.
- **Deferred (P4 scope cut):** interactive data filters (Local / Global),
  point marking and drill-down (build plan P4 item 4) → P8, where the report
  window exists; the report tree stays data-only so a filter becomes a
  row-state layer (like `JDoEData.RowStates`), not a graph dependency. Desktop
  embedding of figures → P8. 3D scatter, ternary plots, parallel coordinates
  and tree maps (build plan P4 item 3) → pending until a reference platform
  that emits those specs is built (reference-only scope; no P3 platform
  produces them). Bivariate fit-line overlays on `:scatter` → pending with
  the Fit Y by X item list (`Platforms.md` §2).

### API

- `figure(spec::PlotSpec; data = nothing, size = (640, 420), title = nothing)
  -> Figure`, and `figure(node::PlotNode; …)`.
- `plot_specs(report) -> [(path, spec)]` — every plot of a report with its
  outline path.
- `figures(report; data, size) -> [(path, kind, figure)]` — rendered, titled
  by path.
- `render_report(report, dir; format = :png, data, size) -> [path]` — one
  file per plot, `plot_01_<kind>.<fmt>`.
- `save_figure(path, fig; px_per_unit = 2) -> path` — format by extension
  (`.png` raster with `px_per_unit`, `.svg` / `.pdf` vector).
- `plot_kinds() -> Vector{Symbol}` — the 41 renderable kinds.

### Tests

`packages/JDoEGraph/test/runtests.jl` (55 assertions): all 41 kinds render to
non-empty figures; every kind has a `_draw!` method; data-dependent kinds
render both with a `DataTable` and as placeholders without one; unknown kinds
do not throw; the report walk yields the outline paths; `render_report`
writes nonempty PNG / SVG / PDF files named `plot_01_histogram.png`; `:gif`
is rejected. Root `test/runtests.jl` adds an integration testset (7
assertions): a Distribution report on the sample table renders its histogram,
outlier box plot and normal quantile plot to three-plus nonempty PNG files.

## 2. Plot kind catalog (41)

- **Distribution:** `histogram`, `outlier_box_plot`, `normal_quantile_plot`,
  `cdf_plot`, `fitted_density`, `bar_chart`, `mosaic_plot` (nominal column,
  levels in count or value order).
- **Fit Y by X:** `scatter` (with column labels), `density_ellipse`,
  `oneway_plot` (per-level box plots or points, spec option `box_plots`),
  `logistic_plot` (actual levels at 0/1 plus per-level fitted probability
  curves), `mosaic` (contingency mosaic, column widths by X counts).
- **Fit Model:** `actual_by_predicted`, `residual_by_predicted` (zero line),
  `outlier_distances` (distance vs row with a UCL line; shared with the
  multivariate outlier analysis).
- **Multivariate:** `scatterplot_matrix` (with optional lower-triangle
  density ellipses), `score_plot`, `loading_plot`, `factor_loading_plot`,
  `scree_plot`, `canonical_plot` (canonical scores by group),
  `cluster_biplot` (first two scores by cluster), `dendrogram`,
  `root_mean_press_plot`, `vip_plot` (with the VIP = 1 line),
  `color_map_correlations` (|r| heatmap; shared with the DOE Evaluate
  Design diagnostics).
- **Control Chart / Pareto:** `control_chart` (limits, violations, phases),
  `cusum`, `oc_curve`, `pareto`.
- **Partition:** `partition_tree` (split labels, counts, means, per-level
  bars).
- **Profiler / Contour Profiler:** `prediction_profiler` (linked rows,
  confidence bands, current X, desirability strip), `contour_profiler`.
- **Survival family:** `survival_plot`, `life_profiler`, `life_by_x_scatter`
  (censored rows marked), `mcf_plot` (CI band), `cumulative_events_plot`,
  `mtbf_plot`, `degradation_plot` (spec lines), `forecast_plot`.
