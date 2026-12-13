//! Bayes Opt Simulator dialog (Run Simulation, Multi-Run, Compare Results, Guided Tour & Example Data).
use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum SimTab {
    Run,
    Compare,
    Guide,
}

pub struct BayesOptSimDialog {
    pub tab: SimTab,
    pub selected_col: Option<String>,
    pub responses: Vec<String>,
    pub predictors: Vec<String>,
    pub factors: Vec<String>,
    pub iterations: i32,
    pub batch_size: i32,
    pub seed: i32,
    pub n_runs: i32,
    pub init_n: i32,
    pub noise_sd: String,
    pub inference: String,
    pub add_purpose: bool,
    pub random_start: bool,
    pub clone_table: bool,
    pub keep_open: bool,
    // Compare tab
    pub compare_batches: String,
    pub compare_files: String,
    pub status: String,
    pub error: String,
}

impl BayesOptSimDialog {
    pub fn new(snapshot: &Snapshot) -> Self {
        let mut responses = Vec::new();
        let mut predictors = Vec::new();
        let mut factors = Vec::new();
        for c in &snapshot.columns {
            if c.kind != "continuous" {
                continue;
            }
            if !c.editable || c.name.starts_with("Pred ") {
                predictors.push(c.name.clone());
            } else if c.name.starts_with("LOO ") || c.name.starts_with("Meas ") || c.name == "Experiment Number" || c.name == "Observed Joint Desirability" {
                continue;
            } else if matches!(c.name.as_str(), "Abrasion" | "Modulus" | "Y" | "Yield" | "Response") {
                responses.push(c.name.clone());
            } else {
                factors.push(c.name.clone());
            }
        }
        Self {
            tab: SimTab::Run,
            selected_col: snapshot.columns.first().map(|c| c.name.clone()),
            responses,
            predictors,
            factors,
            iterations: 5,
            batch_size: 1,
            seed: 42,
            n_runs: 5,
            init_n: 4,
            noise_sd: "0.0".into(),
            inference: "fast".into(),
            add_purpose: true,
            random_start: false,
            clone_table: false,
            keep_open: true,
            compare_batches: "1, 2, 3".into(),
            compare_files: String::new(),
            status: String::new(),
            error: String::new(),
        }
    }

    pub fn sync_from_snapshot(&mut self, snapshot: &Snapshot) {
        let fresh = Self::new(snapshot);
        self.selected_col = fresh.selected_col;
        self.responses = fresh.responses;
        self.predictors = fresh.predictors;
        self.factors = fresh.factors;
    }

    pub fn show(&mut self, ctx: &egui::Context, snapshot: &Snapshot, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut keep = true;
        let mut request = None;
        egui::Window::new(t("Bayes Opt Simulator", "贝叶斯优化模拟器"))
            .id(egui::Id::new("bayesopt_sim_window"))
            .open(&mut open)
            .default_size([720.0, 560.0])
            .resizable(true)
            .show(ctx, |ui| {
                let (r, k) = self.show_ui(ui, snapshot, busy);
                request = r;
                keep = k;
            });
        (request, open && keep)
    }

    pub fn show_ui(&mut self, ui: &mut egui::Ui, snapshot: &Snapshot, busy: bool) -> (Option<Value>, bool) {
        let mut close = false;
        let mut request = None;
        ui.add_enabled_ui(!busy, |ui| {
                    ui.horizontal(|ui| {
                        ui.selectable_value(&mut self.tab, SimTab::Run, t("Run Simulation", "运行模拟"));
                        ui.selectable_value(&mut self.tab, SimTab::Compare, t("Compare Results", "对比结果"));
                        ui.selectable_value(&mut self.tab, SimTab::Guide, t("Guided Tour & Example", "引导教程与示例"));
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            if ui.button(t("Load Example Dataset", "加载示例数据集")).clicked() {
                                self.error.clear();
                                request = Some(native!({"op": "bayesopt_sim_example"}));
                            }
                        });
                    });
                    ui.separator();

                    match self.tab {
                        SimTab::Run => {
                            ui.horizontal_top(|ui| {
                                // Left: available columns
                                ui.vertical(|ui| {
                                    ui.set_width(175.0);
                                    ui.strong(t("Select Columns", "选择列"));
                                    egui::ScrollArea::vertical()
                                        .auto_shrink([false, true])
                                        .id_salt("bo_sim_cols")
                                        .max_height(210.0)
                                        .show(ui, |ui| {
                                            for c in &snapshot.columns {
                                                let sel = self.selected_col.as_deref() == Some(c.name.as_str());
                                                if ui.selectable_label(sel, &c.name).clicked() {
                                                    self.selected_col = Some(c.name.clone());
                                                }
                                            }
                                        });
                                });
                                ui.add_space(8.0);
                                // Right: role buckets
                                ui.vertical(|ui| {
                                    let role_row = |ui: &mut egui::Ui, label: &str, bucket: &mut Vec<String>| {
                                        ui.horizontal(|ui| {
                                            if ui.button(label).clicked() {
                                                if let Some(col) = &self.selected_col {
                                                    if !bucket.contains(col) {
                                                        bucket.push(col.clone());
                                                    }
                                                }
                                            }
                                            if ui.small_button(t("Clear", "清空")).clicked() {
                                                bucket.clear();
                                            }
                                            ui.small(bucket.join(", "));
                                        });
                                    };
                                    role_row(ui, t("Response (Y)", "响应列 (Y)"), &mut self.responses);
                                    role_row(ui, t("Prediction Formula", "预测公式列"), &mut self.predictors);
                                    role_row(ui, t("Factor (X)", "因子列 (X)"), &mut self.factors);
                                    ui.separator();
                                    ui.strong(t("Run Settings & Advanced Options", "运行设置与高级选项"));
                                    egui::Grid::new("bo_sim_opts").num_columns(4).spacing([8.0, 4.0]).show(ui, |ui| {
                                        ui.label(t("Iterations (N):", "迭代轮数:"));
                                        ui.add(egui::DragValue::new(&mut self.iterations).range(1..=100));
                                        ui.label(t("Batch Size:", "批次大小:"));
                                        ui.add(egui::DragValue::new(&mut self.batch_size).range(1..=20));
                                        ui.end_row();
                                        ui.label(t("Seed:", "随机种子:"));
                                        ui.add(egui::DragValue::new(&mut self.seed).range(0..=999999));
                                        ui.label(t("Noise SD:", "观测噪声 SD:"));
                                        ui.add(egui::TextEdit::singleline(&mut self.noise_sd).desired_width(60.0));
                                        ui.end_row();
                                        ui.label(t("GP Backend:", "GP 推理引擎:"));
                                        egui::ComboBox::from_id_salt("bo_sim_inf")
                                            .width(130.0)
                                            .selected_text(&self.inference)
                                            .show_ui(ui, |ui| {
                                                ui.selectable_value(&mut self.inference, "fast".into(), "Fast Profiled GP");
                                                ui.selectable_value(&mut self.inference, "turing_map".into(), "Turing.jl MAP");
                                                ui.selectable_value(&mut self.inference, "turing_nuts".into(), "Turing.jl NUTS");
                                            });
                                        ui.label(t("Multi-Run Count:", "多次运行次数:"));
                                        ui.add(egui::DragValue::new(&mut self.n_runs).range(2..=50));
                                        ui.end_row();
                                    });
                                    ui.horizontal(|ui| {
                                        ui.checkbox(&mut self.add_purpose, t("Add Purpose column", "添加 Purpose 列"));
                                        ui.checkbox(&mut self.random_start, t("Random start", "随机初始子集"));
                                        if self.random_start {
                                            ui.add(egui::DragValue::new(&mut self.init_n).range(3..=500));
                                        }
                                        ui.checkbox(&mut self.clone_table, t("Clone table", "克隆原表"));
                                        ui.checkbox(&mut self.keep_open, t("Keep open", "保持打开"));
                                    });
                                });
                            });
                            ui.separator();
                            let valid = snapshot.loaded && !self.responses.is_empty() && !self.factors.is_empty();
                            ui.horizontal(|ui| {
                                if ui.add_enabled(valid, egui::Button::new(t("Run Bayes Opt", "运行贝叶斯优化"))).clicked() {
                                    self.error.clear();
                                    request = Some(native!({
                                        "op": "bayesopt_sim_run",
                                        "responses": self.responses.clone(),
                                        "predictors": self.predictors.clone(),
                                        "factors": self.factors.clone(),
                                        "iterations": self.iterations as i64,
                                        "batch_size": self.batch_size as i64,
                                        "seed": self.seed as i64,
                                        "add_purpose": self.add_purpose,
                                        "random_start": self.random_start,
                                        "init_n": self.init_n as i64,
                                        "clone_table": self.clone_table,
                                        "noise_sd": self.noise_sd.trim().parse::<f64>().unwrap_or(0.0),
                                        "inference": self.inference.clone(),
                                    }));
                                    if !self.keep_open { close = true; }
                                }
                                if ui.add_enabled(valid, egui::Button::new(t("Multi-Run Bayes Opt", "多次蒙特卡洛模拟"))).clicked() {
                                    self.error.clear();
                                    request = Some(native!({
                                        "op": "bayesopt_sim_multirun",
                                        "responses": self.responses.clone(),
                                        "predictors": self.predictors.clone(),
                                        "factors": self.factors.clone(),
                                        "iterations": self.iterations as i64,
                                        "batch_size": self.batch_size as i64,
                                        "n_runs": self.n_runs as i64,
                                        "seed": self.seed as i64,
                                        "noise_sd": self.noise_sd.trim().parse::<f64>().unwrap_or(0.0),
                                    }));
                                }
                                if ui.add_enabled(snapshot.loaded, egui::Button::new(t("Clear / Reset", "清除/重置历史"))).clicked() {
                                    self.error.clear();
                                    request = Some(native!({"op": "bayesopt_sim_reset"}));
                                }
                                if ui.button(t("Close", "关闭")).clicked() {
                                    close = true;
                                }
                            });
                        }
                        SimTab::Compare => {
                            ui.label(t(
                                "Compare multiple BayesOpt approaches (e.g. Batch Size 1 vs 2 vs 3) or concatenate saved result files.",
                                "对比多种贝叶斯优化策略（如批次大小 1 vs 2 vs 3），或合并多个已保存结果文件。",
                            ));
                            egui::Grid::new("bo_cmp_grid").num_columns(2).spacing([10.0, 6.0]).show(ui, |ui| {
                                ui.label(t("Batch Sizes to Compare:", "对比批次列表:"));
                                ui.add(egui::TextEdit::singleline(&mut self.compare_batches).desired_width(220.0));
                                ui.end_row();
                                ui.label(t("Result Files (optional, 1 path/line):", "结果文件路径（可选，每行一个）:"));
                                ui.add(egui::TextEdit::multiline(&mut self.compare_files).desired_rows(3).desired_width(360.0));
                                ui.end_row();
                            });
                            let valid = snapshot.loaded && !self.responses.is_empty() && !self.factors.is_empty();
                            ui.add_space(6.0);
                            if ui.add_enabled(valid, egui::Button::new(t("Compare Approaches", "执行对比分析"))).clicked() {
                                let batches: Vec<i64> = self
                                    .compare_batches
                                    .split(',')
                                    .filter_map(|s| s.trim().parse::<i64>().ok())
                                    .filter(|&b| (1..=20).contains(&b))
                                    .collect();
                                let paths: Vec<String> = self
                                    .compare_files
                                    .lines()
                                    .map(|l| l.trim().to_owned())
                                    .filter(|l| !l.is_empty())
                                    .collect();
                                request = Some(native!({
                                    "op": "bayesopt_sim_compare",
                                    "responses": self.responses.clone(),
                                    "predictors": self.predictors.clone(),
                                    "factors": self.factors.clone(),
                                    "iterations": self.iterations as i64,
                                    "seed": self.seed as i64,
                                    "batch_sizes": batches,
                                    "file_paths": paths,
                                }));
                            }
                        }
                        SimTab::Guide => {
                            ui.strong(t("Bayesian Optimization Simulator — Interactive Guide", "贝叶斯优化模拟器 — 交互式指南"));
                            ui.label(t(
                                "1. Click 'Load Example Dataset' (top right) or open your own table with Response (Y), Factor (X), and optional Prediction Formula columns.",
                                "1. 点击右上角“加载示例数据集”，或打开包含响应列 (Y)、因子列 (X) 与可选预测公式列的数据表。",
                            ));
                            ui.label(t(
                                "2. In 'Run Simulation', assign Y / Prediction Formula / X roles, choose Iterations, Batch Size, and GP Backend (Fast GP, Turing.jl MAP, or Turing.jl NUTS).",
                                "2. 在“运行模拟”页签分配角色，设置迭代轮数、批次大小与 GP 引擎（Fast GP、Turing.jl MAP 或 Turing.jl NUTS）。",
                            ));
                            ui.label(t(
                                "3. Click 'Run Bayes Opt' to iterate automatically and track Purpose (Historical / Exploration / Exploitation / Repeat Best), Observed Joint Desirability, LOO RSq, and Measurement Error.",
                                "3. 点击“运行贝叶斯优化”自动循环迭代，实时追踪 Purpose 分类、联合满意度、LOO R² 与测量误差，并生成全套可视化脚本。",
                            ));
                            ui.label(t(
                                "4. Use 'Multi-Run Bayes Opt' for Monte Carlo convergence bands, or switch to 'Compare Results' to benchmark Batch Size 1 vs 2 vs 3 side-by-side.",
                                "4. 使用“多次蒙特卡洛模拟”观察收敛区间，或在“对比结果”中并排对比不同批次大小或结果文件。",
                            ));
                        }
                    }

                    if !self.error.is_empty() {
                        ui.colored_label(egui::Color32::DARK_RED, &self.error);
                    } else if !self.status.is_empty() {
                        ui.small(&self.status);
                    }
                });
        (request, !close)
    }
}
