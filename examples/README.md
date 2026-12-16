# JDoE Sample Data Library / 示例数据目录

This directory contains self-contained `.jdoe` (Arrow IPC) example data tables with embedded column properties (`Units`, `Coding`, `DesignRole`, `ResponseLimits`, `Notes`), table variables (`Design`, `Source`, `Notes`), and reproducible analysis scripts — modeled after classical statistical workbench sample libraries.

本目录存放 JDoE 自包含 `.jdoe` 示例数据表，完整保留列属性（单位、编码、设计角色、响应限、列备注）、表变量（设计说明、文献来源、示例说明）以及可一键复现的内置脚本。

---

## 1. `depth-filtration.jdoe` — Dual-Stage Depth Filtration Characterization (QbD DoE)

- **Source / 文献来源**: Y. Pan et al., *"Application of the design of experiment to characterize depth filtration for clarification of bispecific antibody"*, *Chemical Engineering Research and Design* **218** (2025) 281–288, Table 10.
- **Design / 实验设计**: 2 × 2 × 3 Full Factorial Design + 6 Center Points = **18 runs** (`Feed Flux` × `Primary Depth Filter` × `Secondary Depth Filter`).
- **Domain / 应用背景**: Quality by Design (QbD) process characterization and Design Space establishment for CHO cell-culture harvest clarification using dual-stage depth filtration.

### Factors & Discrete-to-Continuous Encoding / 因子与离散—连续变量说明

| Column / 列名 | Type / 建模类型 | Levels / 取值 | Notes / 说明 |
|---|---|---|---|
| `Pattern` | Nominal | `-12`, `+23`, `+20`, ... | 全因子编码模式 |
| `Primary Depth Filter` | **Nominal (Discrete)** | `4070PC`, `S870PC` | 一级深层滤芯型号（2 水平离散变量） |
| `Secondary Depth Filter` | **Nominal (Discrete)** | `H0HP`, `H2HP`, `H4HP` | 二级深层滤芯型号（3 水平离散变量） |
| `Feed Flux` | Continuous | `100`, `150`, `200` LMH | 进料通量（2 水平连续 + 150 LMH 中心点） |
| `Primary filter pore size` | Continuous | `40`, `1` μm | 一级滤芯标称孔径（`4070PC = 40`, `S870PC = 1`） |
| `Primary filter charge` | Continuous | `1`, `1.67` | 一级滤芯比例表面电荷（与一级孔径共线） |
| `Secondary filter pore size` | Continuous | `4`, `2`, `1` μm | 二级滤芯标称孔径（`H0HP = 4`, `H2HP = 2`, `H4HP = 1`） |
| `Secondary filter charge` | Continuous | `0`, `1`, `1.2` | 二级滤芯比例表面电荷（`H0HP = 0`, `H2HP = 1`, `H4HP = 1.2`） |

> **Why is `Secondary filter pore size` set to `Continuous` when there are 3 discrete filter grades?**  
> **为什么二级滤芯物理上是 3 种离散滤芯，表中的 `Secondary filter pore size` 却设为 `Continuous`（连续）？**
>
> In Table 10 of Y. Pan et al. (2025), the authors deliberately mapped the 3 discrete secondary filter grades (`H0HP`, `H2HP`, `H4HP`) and 2 primary grades (`4070PC`, `S870PC`) onto their proportional physical parameters (nominal pore size and surface charge) as **Continuous** variables. Doing so enables fitting linear + interaction response surfaces (`Fit Model`), displaying continuous slopes and 95% confidence bands in the **Prediction Profiler (Fig. 3)**, and plotting the continuous 2D **Contour Profiler Design Space (`Feed Flux` × `Secondary filter pore size`, Fig. 4)**.
>
> 本示例同时保留了离散分类列（`Primary Depth Filter`、`Secondary Depth Filter`）与文献 Table 10 的连续物性列，并在内置脚本中额外提供了 **`Model (Discrete Filter Types)`** 以便对比纯离散因子拟合与连续物性响应面拟合的差异。

### Responses & Acceptance Criteria / 响应与设计空间指标

| Column / 列名 | Units / 单位 | Goal / 目标 | Design Space Limit / 接受限 | Category / 类型 |
|---|---|---|---|---|
| `Primary filter Δ pressure` | bar | Minimize | ≤ 0.8 | Type-I (Design Space) |
| `Secondary filter Δ pressure` | bar | Minimize | ≤ 1.0 | Type-I (Design Space) |
| `Capacity` | L/m² | Maximize | ≥ 150 | Type-I (Design Space) |
| `HCPs Reduction` | % | Maximize | ≥ 50 | Type-I (Design Space) |
| `Time` | min | Minimize | ≤ 120 | Type-I (Design Space) |
| `HMW` | % | Minimize | — | Product Quality Attribute |
| `Monomer` | % | Maximize | — | Product Quality Attribute |
| `Yield` | % | Maximize | ≥ 85 | Recovery Target |

### Guided Walkthrough / 推荐操作步骤

1. **Open Sample / 打开示例**: Open `examples/depth-filtration.jdoe` from **Home → Sample Data** or **File → Open**. Check the top-left table panel for `Design`, `Source`, and collapsible `Notes`.
2. **Interactive Header Graphs & `Σ` Brushing / 列分布与 `Σ` 联动统计**: Click the **Header Graphs** and **`Σ`** corner icons on the data grid; click any histogram bar (e.g., `Primary filter pore size = 40` or `1`) to highlight those runs across all columns and automatically recompute `N / Mean / Std / Med` for the selected subset.
3. **Fit Group Report / 多响应拟合报告**: Under **Scripts → Models**, click **`Model (Design Space - 5 Type-I Responses)`** to reproduce the paper's 5-response Standard Least Squares Fit Group (or **`Model (All 8 Responses)`** / **`Model (Discrete Filter Types)`**).
4. **Effect Summary & Inline Model Editing / 效应汇总与内联编辑**: Inspect `LogWorth` / `FDR LogWorth`, click **`Add`** to append columns or **`Edit`** to adjust interaction/polynomial/transform terms inline.
5. **Prediction Profiler & Desirability / 预测刻画器与意愿优化**: Open **Prediction Profiler** to drag red crosshairs dynamically, inspect the rightmost **Desirability** curve column and bottom **Overall Desirability** row, or run **Optimization → Maximize Desirability**.
6. **Contour Profiler & 3D Response Surfaces / 等高线设计空间与 3D 曲面**: Open **Contour Profiler** (auto-populated with all 5 Type-I acceptance limits), select `Feed Flux` (X) and `Secondary filter pore size` (Y) to view the white feasible **Design Space**, current setting `★`, and independently rotatable **3D Response Surface Plots**.
7. **Save Report / 保存报告**: Click **`Save Report...`** in the Report toolbar to export a self-contained HTML report with all tables and plots embedded.
