# JDoE Roadmap

[Website](https://jdoe.dpdns.org) · [中文路线图](ROADMAP_CN.md) · [README](../README.md)

Current release target: **`v0.0.1`** (first public open-source preview).

---

## Architecture Phases (`P0`–`P8`)

```text
P0  Package split & report/script contracts   [████████████████████] 100%  Complete
P1  JDoEData (table, .jdoe, ops, formulas)    [████████████████████] 100%  Complete
P2  JDoEStats (9 statistical domains + DOE)   [████████████████████] 100%  Complete
P3  JDoEPlatforms (102 analysis/graph/DOE)    [████████████████████] 100%  Complete
P4  JDoEGraph (60 CairoMakie plot renderers)  [████████████████████] 100%  Complete
P5  JDoEScript (interpreter, replay, debug)   [████████████████████] 100%  Complete
P6  JDoEDoc (jrn/prj/flow/nb/app/addin I/O)   [████████████████████] 100%  Complete
P7  JDoEConnectors (CSV/XLSX/SQLite/PG/ODBC)  [████████████████████] 100%  Complete
P8  JDoE Desktop (Rust/egui + jlrs native)    [███████████████████░] ~95%  Active
```

## Implemented Functional Coverage (`v0.0.1`)

| Domain | Status | Highlights |
| --- | --- | --- |
| **DOE (Experimental Design)** | Complete | Custom Design (D/I-optimal, linear constraints, covariates), Easy DOE, Augment, Definitive Screening & Fit, Full Factorial (multi-level continuous & categorical, Units, Response Limits), Screening, RSM (CCD/BBD), Mixture, Taguchi, Choice, MaxDiff, Covering Array, Space Filling, ALT, Nonlinear, BIBD, MSA, GO-SSD, 18 Sample Size & Power Explorers |
| **Analyze (102 Platforms)** | Complete | Distribution (25+ families), Fit Y by X, Fit Model (SLS with interactive Multi-Response Prediction/Contour Profilers, Desirability Optimizer, Studentized Residuals, Uncoded Estimates, Save Columns; Stepwise; MANOVA; Logistic; GLM; Survival), Neural, Partition, Bootstrap Forest, Boosted Tree, KNN, Naive Bayes, SVM, Functional Data, GP, Bayesian Optimization (`Turing.jl` lazy ext + Bayes Opt Simulator), Time Series, SEM, Multivariate & Clustering, Quality & Control Charts, Reliability, Consumer Research, Life Sciences |
| **Graph & Visualization** | 93% | 60 CairoMakie 2D/3D/Ternary plot renderers + Graph Builder, Bubble, Scatterplot Matrix, Parallel, Cell, 3D Scatter, Contour, Ternary, Surface, Interactive Prediction & Contour Profilers with shaded Design Space |
| **Tables, Rows & Cols** | Complete | 13 table ops incl. visual **JDoE Query Builder** (`SELECT/WHERE/GROUP BY/ORDER BY/LIMIT`), full Row & Column management, column properties (`Coding`, `DesignRole`, `ResponseLimits`, `Units`, `SpecLimits`, `Formula`), OS clipboard multi-row paste (`Ctrl+V` / `Ctrl+Shift+V`) |
| **Scripts, Docs & Connectors** | Complete | JDoE Script & Julia Script editors, live Scripting Index, Snippets, Bracket Balance, Folding, Step Debugger; Journal/Project/Workflow/Notebook/Dashboard/Add-In I/O; Excel Wizard, Import Multiple Files, SQLite, PostgreSQL, ODBC, HDF5, Parquet, HTML publish |
| **Multi-Window Desktop Shell** | Active | True OS native windows (minimize/maximize/4-edge resize) for Home, Data Table, Reports, Custom/Easy/Screening/Classical DOE, Fit Model, Tables/Query Builder, Bayes Opt Simulator, Sample Size, Documents, and Script Editors; EN/ZH bilingual UI |

---

## Upcoming Milestones & To-Do Features

### `v0.0.2` — Packaging, Cross-Platform Polish & UX Refinements
- [ ] **Automated CI/CD & Installers**: GitHub Actions Linux (`.tar.gz`, `.deb`) & Windows (`.zip`, NSIS `.exe`) builds + optional bundled Julia runtime / dependency sysimage
- [ ] **macOS Support**: Universal / Apple Silicon `.app` + `.dmg` build and testing
- [ ] **Report & Graph Interactivity**:
  - [ ] Live linked row brushing between Data Table and rendered plots (click/lasso points in plots to select table rows)
  - [ ] Interactive Graph Builder drag-and-drop drop zones (X, Y, Overlay, Color, Wrap, Page)
  - [ ] Per-cell custom background color picker (`Color Cells...`) in Data Table right-click menu
  - [ ] Additional Column Info format presets (Fixed Dec decimals, Percent, Scientific, Currency, Date/Time) & `Factor Changes` (`Easy` / `Hard` / `Very Hard`)
- [ ] **Notebook & Project Top-Level Windows**:
  - [ ] Dedicated OS viewport for `JDoE Notebook` with rich inline plot/table cell outputs
  - [ ] Dedicated OS viewport for `JDoE Project` multi-tab workspace container

### `v0.1.0` — Visual App / Dashboard Builder & Script Ecosystem
- [ ] **Visual Dashboard & Application Layout Designer**: drag-and-drop report/graph layout composer with alignment, formatting, and sizing tools
- [ ] **Script & Formula Tier-2 Expansion**:
  - [ ] Additional date/time, matrix, and financial formula functions
  - [ ] Script breakpoint toggling, step-into function debugging, and syntax highlighting
  - [ ] Optional encrypted/signed add-in distribution packages (`.jdoeaddin`)
- [ ] **External Language Bridges**:
  - [ ] Optional Python (`PythonCall.jl`) and R (`RCall.jl`) script blocks and data-table exchange
  - [ ] Local HTTP/CSV URL & cloud object-storage (S3/HTTP) read-only data connectors

### `v1.0.0` — Production Stability & Documentation
- [ ] Comprehensive user manual, tutorials, and DOE worked examples published at **[https://jdoe.dpdns.org](https://jdoe.dpdns.org)**
- [ ] Stable `.jdoe` v1 schema compatibility guarantee and public Julia API freeze
- [ ] Full accessibility, keyboard navigation, HiDPI scaling, and additional UI locales
- [ ] Large-table performance benchmarks (1M+ rows virtualized grid & streaming Arrow/Parquet I/O)
