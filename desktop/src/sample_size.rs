//! Standalone Sample Size Explorers dialog covering all 27 DOE > Sample Size Explorers:
//! Power (12), Confidence Intervals (8), Reliability (5), Quality (2).
use crate::{i18n::t, native, payload::Value};
use eframe::egui;

pub const ALL_EXPLORERS: &[(&str, &str, &str)] = &[
    // Power (12)
    (
        "power_one_mean",
        "Power for One Sample Mean",
        "单样本均值的功效",
    ),
    (
        "power_one_proportion",
        "Power for One Sample Proportion",
        "单样本比例的功效",
    ),
    (
        "power_one_variance",
        "Power for One Sample Variance",
        "单样本方差的功效",
    ),
    (
        "power_equivalence_one_mean",
        "Power for One Sample Equivalence of Means",
        "单样本均值等价性的功效",
    ),
    (
        "power_counts_per_unit",
        "Power for One Sample Counts Per Unit",
        "单样本每单元计数的功效",
    ),
    (
        "power_two_means",
        "Power for Two Independent Sample Means",
        "两个独立样本均值的功效",
    ),
    (
        "power_two_proportions",
        "Power for Two Independent Sample Proportions",
        "两个独立样本比例的功效",
    ),
    (
        "power_two_variances",
        "Power for Two Independent Sample Variances",
        "两个独立样本方差的功效",
    ),
    (
        "power_equivalence_two_means",
        "Power for Two Independent Sample Equivalence",
        "两个独立样本等价性的功效",
    ),
    (
        "power_two_counts_per_unit",
        "Power for Two Independent Sample Counts Per Unit",
        "两个独立样本每单元计数的功效",
    ),
    (
        "power_paired_means",
        "Power for Two Correlated Sample Means",
        "两个相关样本均值的功效",
    ),
    ("power_anova", "Power for ANOVA", "方差分析的功效"),
    // Confidence Intervals (8)
    (
        "ci_one_mean",
        "Confidence Interval for One Sample Mean",
        "单样本均值的置信区间",
    ),
    (
        "ci_one_proportion",
        "Confidence Interval for One Sample Proportion",
        "单样本比例的置信区间",
    ),
    (
        "ci_one_variance",
        "Confidence Interval for One Sample Variance",
        "单样本方差的置信区间",
    ),
    (
        "ci_one_counts",
        "Confidence Interval for One Sample Counts per Unit",
        "单样本每单元计数的置信区间",
    ),
    (
        "ci_two_means",
        "Confidence Interval for Two Independent Sample Means",
        "两个独立样本均值的置信区间",
    ),
    (
        "ci_two_proportions",
        "Confidence Interval for Two Independent Sample Proportions",
        "两个独立样本比例的置信区间",
    ),
    (
        "ci_two_variances",
        "Confidence Interval for Two Independent Sample Variances",
        "两个独立样本方差的置信区间",
    ),
    (
        "ci_two_counts",
        "Confidence Interval for Two Independent Sample Counts per Unit",
        "两个独立样本每单位计数的置信区间",
    ),
    // Reliability (5)
    (
        "rel_param_demo",
        "Parametric Reliability Demonstration",
        "参数可靠性验证",
    ),
    (
        "rel_nonparam_demo",
        "Nonparametric Reliability Demonstration",
        "非参数可靠性验证",
    ),
    (
        "rel_life_test",
        "Reliability Life Testing",
        "可靠性寿命检验",
    ),
    (
        "rel_param_ti",
        "Parametric Tolerance Intervals",
        "参数容许区间",
    ),
    (
        "rel_nonparam_ti",
        "Nonparametric Tolerance Intervals",
        "非参数容许区间",
    ),
    // Quality (2)
    (
        "qual_accept_single",
        "Acceptance Single Sampling Plan",
        "单次抽样验收计划",
    ),
    ("qual_sigma_level", "Sigma Quality Level", "Sigma 质量水平"),
];

pub struct SampleSizeDialog {
    pub calculator: String,
    pub solve_for: String, // "metric" or "n"
    pub alpha: String,
    pub sides: i32,
    pub target_power: String,
    pub n: String,
    pub n1: String,
    pub n2: String,
    pub delta: String,
    pub sigma: String,
    pub sigma1: String,
    pub sigma2: String,
    pub sigma0: String,
    pub rho: String,
    pub p0: String,
    pub p1: String,
    pub p2: String,
    pub ratio: String,
    pub margin: String,
    pub lambda0: String,
    pub lambda1: String,
    pub lambda2: String,
    pub means: String,
    pub failures: String,
    pub reliability: String,
    pub demo_time: String,
    pub shape: String,
    pub censor_time: String,
    pub probability: String,
    pub location: String,
    pub scale: String,
    pub target_precision: String,
    pub proportion: String,
    pub aql: String,
    pub rql: String,
    pub beta: String,
    pub defects: String,
    pub headline: String,
    pub summary: Vec<(String, String)>,
    pub pending: bool,
    pub error: String,
}

impl SampleSizeDialog {
    pub fn new(calculator: &str) -> Self {
        let mut d = Self {
            calculator: calculator.into(),
            solve_for: "metric".into(),
            alpha: "0.05".into(),
            sides: 2,
            target_power: "0.80".into(),
            n: "30".into(),
            n1: "30".into(),
            n2: "30".into(),
            delta: "1.0".into(),
            sigma: "2.0".into(),
            sigma1: "2.0".into(),
            sigma2: "2.0".into(),
            sigma0: "1.0".into(),
            rho: "0.5".into(),
            p0: "0.5".into(),
            p1: "0.65".into(),
            p2: "0.65".into(),
            ratio: "2.0".into(),
            margin: "0.5".into(),
            lambda0: "2.0".into(),
            lambda1: "3.0".into(),
            lambda2: "3.0".into(),
            means: "10, 11, 12.5".into(),
            failures: "0".into(),
            reliability: "0.90".into(),
            demo_time: "1000".into(),
            shape: "2.0".into(),
            censor_time: "1000".into(),
            probability: "0.10".into(),
            location: "7.5".into(),
            scale: "0.5".into(),
            target_precision: "2.0".into(),
            proportion: "0.90".into(),
            aql: "0.01".into(),
            rql: "0.05".into(),
            beta: "0.10".into(),
            defects: "3".into(),
            headline: String::new(),
            summary: Vec::new(),
            pending: false,
            error: String::new(),
        };
        d.reset_for(calculator);
        d
    }

    pub fn reset_for(&mut self, calc: &str) {
        self.calculator = calc.into();
        self.headline.clear();
        self.summary.clear();
        self.error.clear();
        if matches!(calc, "ci_one_proportion" | "ci_two_proportions") {
            self.margin = "0.05".into();
            self.n = "100".into();
            self.n1 = "100".into();
            self.n2 = "100".into();
            self.p1 = "0.5".into();
            self.p2 = "0.5".into();
        } else if calc == "power_two_proportions" {
            self.n1 = "100".into();
            self.n2 = "100".into();
            self.p1 = "0.5".into();
            self.p2 = "0.65".into();
        } else if calc == "power_one_variance" {
            self.sigma0 = "1.0".into();
            self.sigma1 = "1.5".into();
        } else if calc == "qual_sigma_level" {
            self.n = "1000".into();
            self.defects = "3".into();
        } else if matches!(calc, "rel_param_demo" | "rel_nonparam_demo") {
            self.alpha = "0.10".into();
            self.n = "22".into();
        } else {
            self.alpha = "0.05".into();
        }
    }

    pub fn receive(&mut self, data: &Value) {
        self.pending = false;
        self.error.clear();
        self.headline = data["headline"].as_str().unwrap_or_default().into();
        self.summary = data["summary"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|r| {
                Some((
                    r["label"].as_str()?.to_owned(),
                    r["value"].as_str()?.to_owned(),
                ))
            })
            .collect();
    }

    pub fn fail(&mut self, error: &str) {
        self.pending = false;
        self.error = error.into();
    }

    fn label_for(id: &str) -> &'static str {
        ALL_EXPLORERS
            .iter()
            .find(|(k, _, _)| *k == id)
            .map(|(_, en, zh)| t(en, zh))
            .unwrap_or("Sample Size Explorer")
    }

    fn supports_solve_n(&self) -> bool {
        !matches!(
            self.calculator.as_str(),
            "rel_param_ti" | "qual_accept_single" | "qual_sigma_level"
        )
    }

    pub fn request(&self, open_report: bool) -> Value {
        let mut req = native!({
            "op": "sample_size_explorer",
            "calculator": self.calculator.clone(),
            "solve_for": self.solve_for.clone(),
            "open_report": open_report,
            "alpha": self.alpha.clone(),
            "sides": self.sides as i64,
            "target_power": self.target_power.clone(),
            "n": self.n.clone(),
            "n1": self.n1.clone(),
            "n2": self.n2.clone(),
            "delta": self.delta.clone(),
            "sigma": self.sigma.clone(),
            "sigma0": self.sigma0.clone(),
            "sigma1": self.sigma1.clone(),
            "sigma2": self.sigma2.clone(),
            "rho": self.rho.clone(),
            "p": self.p0.clone(),
            "p0": self.p0.clone(),
            "p1": self.p1.clone(),
            "p2": self.p2.clone(),
            "ratio": self.ratio.clone(),
            "margin": self.margin.clone(),
            "lambda": self.lambda0.clone(),
            "lambda0": self.lambda0.clone(),
            "lambda1": self.lambda1.clone(),
            "lambda2": self.lambda2.clone(),
            "means": self.means.clone(),
            "failures": self.failures.clone(),
            "reliability": self.reliability.clone(),
            "demo_time": self.demo_time.clone(),
            "shape": self.shape.clone(),
            "censor_time": self.censor_time.clone(),
            "probability": self.probability.clone(),
            "location": self.location.clone(),
            "scale": self.scale.clone(),
            "target_precision": self.target_precision.clone(),
            "proportion": self.proportion.clone(),
            "aql": self.aql.clone(),
            "rql": self.rql.clone(),
            "beta": self.beta.clone(),
            "defects": self.defects.clone(),
        });
        if self.calculator == "ci_one_proportion" {
            req["p"] = native!(self.p1.clone());
        }
        req
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut keep = true;
        let mut request = None;
        egui::Window::new(t("Sample Size Explorers", "样本大小分析器"))
            .id(egui::Id::new("sample_size_explorer_dialog"))
            .open(&mut open)
            .default_size([520.0, 500.0])
            .resizable(true)
            .show(ctx, |ui| {
                let (r, k) = self.show_ui(ui, busy);
                request = r;
                keep = k;
            });
        (request, open && keep)
    }

    pub fn show_ui(&mut self, ui: &mut egui::Ui, busy: bool) -> (Option<Value>, bool) {
        let mut close = false;
        let mut request = None;
        ui.add_enabled_ui(!self.pending && !busy, |ui| {
                    let current = self.calculator.clone();
                    ui.horizontal(|ui| {
                        ui.label(t("Explorer:", "分析器:"));
                        egui::ComboBox::from_id_salt("sse_calc_select")
                            .width(360.0)
                            .selected_text(Self::label_for(&current))
                            .show_ui(ui, |ui| {
                                for &(id, en, zh) in ALL_EXPLORERS {
                                    if ui.selectable_label(current == id, t(en, zh)).clicked() {
                                        self.reset_for(id);
                                    }
                                }
                            });
                    });

                    if self.supports_solve_n() {
                        ui.horizontal(|ui| {
                            ui.label(t("Solve for:", "求解目标:"));
                            ui.radio_value(
                                &mut self.solve_for,
                                "metric".into(),
                                t("Power / Width / Reliability", "功效 / 宽度 / 可靠性"),
                            );
                            ui.radio_value(
                                &mut self.solve_for,
                                "n".into(),
                                t("Sample Size (n)", "样本大小 (n)"),
                            );
                        });
                    }
                    ui.separator();

                    let calc = self.calculator.clone();
                    let solve_n = self.solve_for == "n" && self.supports_solve_n();
                    egui::Grid::new("sse_inputs_grid")
                        .num_columns(2)
                        .spacing([10.0, 5.0])
                        .show(ui, |ui| {
                            if calc != "qual_sigma_level" {
                                ui.label(t("Alpha (α):", "显著性水平 (α):"));
                                ui.add(
                                    egui::TextEdit::singleline(&mut self.alpha)
                                        .desired_width(160.0),
                                );
                                ui.end_row();
                            }
                            if calc.starts_with("power_")
                                && !calc.contains("equivalence")
                                && calc != "power_anova"
                                || matches!(calc.as_str(), "rel_param_ti" | "rel_nonparam_ti")
                            {
                                ui.label(t("Sides:", "侧检验:"));
                                ui.horizontal(|ui| {
                                    ui.radio_value(&mut self.sides, 2, t("Two-sided", "双侧"));
                                    ui.radio_value(&mut self.sides, 1, t("One-sided", "单侧"));
                                });
                                ui.end_row();
                            }
                            let mut field = |label: &str, buf: &mut String| {
                                ui.label(label);
                                ui.add(egui::TextEdit::singleline(buf).desired_width(160.0));
                                ui.end_row();
                            };

                            if calc.starts_with("power_") {
                                if solve_n {
                                    field(t("Target Power:", "目标功效:"), &mut self.target_power);
                                } else if calc.contains("_two_") {
                                    field(
                                        t("Group 1 Size (n1):", "组 1 样本量 (n1):"),
                                        &mut self.n1,
                                    );
                                    field(
                                        t("Group 2 Size (n2):", "组 2 样本量 (n2):"),
                                        &mut self.n2,
                                    );
                                } else {
                                    field(t("Sample Size (n):", "样本量 (n):"), &mut self.n);
                                }
                            } else if calc.starts_with("ci_") {
                                if solve_n {
                                    field(
                                        t("Target Margin / Width:", "目标误差限 / 宽度:"),
                                        &mut self.margin,
                                    );
                                } else if calc.contains("_two_") {
                                    field(
                                        t("Group 1 Size (n1):", "组 1 样本量 (n1):"),
                                        &mut self.n1,
                                    );
                                    field(
                                        t("Group 2 Size (n2):", "组 2 样本量 (n2):"),
                                        &mut self.n2,
                                    );
                                } else {
                                    field(t("Sample Size (n):", "样本量 (n):"), &mut self.n);
                                }
                            }

                            match calc.as_str() {
                                "power_one_mean" => {
                                    field(
                                        t("Difference (Delta):", "差值 (Delta):"),
                                        &mut self.delta,
                                    );
                                    field(
                                        t("Std Dev (Sigma):", "标准差 (Sigma):"),
                                        &mut self.sigma,
                                    );
                                }
                                "power_one_proportion" => {
                                    field(
                                        t("Null Proportion (p0):", "原假设比例 (p0):"),
                                        &mut self.p0,
                                    );
                                    field(
                                        t("Alt Proportion (p1):", "备择比例 (p1):"),
                                        &mut self.p1,
                                    );
                                }
                                "power_one_variance" => {
                                    field(
                                        t("Null Sigma (σ0):", "原假设标准差 (σ0):"),
                                        &mut self.sigma0,
                                    );
                                    field(
                                        t("Alt Sigma (σ1):", "备择标准差 (σ1):"),
                                        &mut self.sigma1,
                                    );
                                }
                                "power_equivalence_one_mean" => {
                                    field(t("Assumed Difference:", "假定差值:"), &mut self.delta);
                                    field(
                                        t("Equivalence Margin (±):", "等价界值 (±):"),
                                        &mut self.margin,
                                    );
                                    field(
                                        t("Std Dev (Sigma):", "标准差 (Sigma):"),
                                        &mut self.sigma,
                                    );
                                }
                                "power_counts_per_unit" => {
                                    field(
                                        t("Null Rate (λ0):", "原假设计数率 (λ0):"),
                                        &mut self.lambda0,
                                    );
                                    field(
                                        t("Alt Rate (λ1):", "备择计数率 (λ1):"),
                                        &mut self.lambda1,
                                    );
                                }
                                "power_two_means" => {
                                    field(
                                        t("Difference (Delta):", "差值 (Delta):"),
                                        &mut self.delta,
                                    );
                                    field(t("Sigma 1:", "标准差 1:"), &mut self.sigma1);
                                    field(t("Sigma 2:", "标准差 2:"), &mut self.sigma2);
                                }
                                "power_two_proportions" | "ci_two_proportions" => {
                                    field(t("Proportion 1 (p1):", "比例 1 (p1):"), &mut self.p1);
                                    field(t("Proportion 2 (p2):", "比例 2 (p2):"), &mut self.p2);
                                }
                                "power_two_variances" | "ci_two_variances" => {
                                    field(t("Variance Ratio:", "方差比:"), &mut self.ratio);
                                }
                                "power_equivalence_two_means" => {
                                    field(t("Assumed Difference:", "假定差值:"), &mut self.delta);
                                    field(
                                        t("Equivalence Margin (±):", "等价界值 (±):"),
                                        &mut self.margin,
                                    );
                                    field(t("Sigma 1:", "标准差 1:"), &mut self.sigma1);
                                    field(t("Sigma 2:", "标准差 2:"), &mut self.sigma2);
                                }
                                "power_two_counts_per_unit" | "ci_two_counts" => {
                                    field(t("Rate 1 (λ1):", "计数率 1 (λ1):"), &mut self.lambda1);
                                    field(t("Rate 2 (λ2):", "计数率 2 (λ2):"), &mut self.lambda2);
                                }
                                "power_paired_means" => {
                                    field(
                                        t("Difference (Delta):", "差值 (Delta):"),
                                        &mut self.delta,
                                    );
                                    field(t("Sigma 1:", "标准差 1:"), &mut self.sigma1);
                                    field(t("Sigma 2:", "标准差 2:"), &mut self.sigma2);
                                    field(t("Correlation (ρ):", "相关系数 (ρ):"), &mut self.rho);
                                }
                                "power_anova" => {
                                    field(
                                        t("Group Means (comma-sep):", "各组均值（逗号分隔）:"),
                                        &mut self.means,
                                    );
                                    field(
                                        t("Std Dev (Sigma):", "标准差 (Sigma):"),
                                        &mut self.sigma,
                                    );
                                }
                                "ci_one_mean" | "ci_one_variance" => {
                                    field(
                                        t("Std Dev (Sigma):", "标准差 (Sigma):"),
                                        &mut self.sigma,
                                    );
                                }
                                "ci_one_proportion" => {
                                    field(t("Proportion (p):", "比例 (p):"), &mut self.p1);
                                }
                                "ci_one_counts" => {
                                    field(t("Rate (λ):", "计数率 (λ):"), &mut self.lambda0);
                                }
                                "ci_two_means" => {
                                    field(t("Sigma 1:", "标准差 1:"), &mut self.sigma1);
                                    field(t("Sigma 2:", "标准差 2:"), &mut self.sigma2);
                                }
                                "rel_param_demo" | "rel_nonparam_demo" => {
                                    if !solve_n {
                                        field(t("Sample Size (n):", "样本量 (n):"), &mut self.n);
                                    }
                                    field(t("Reliability:", "可靠性目标:"), &mut self.reliability);
                                    field(t("Max Failures:", "允许失效数:"), &mut self.failures);
                                    field(t("Demo Time:", "验证时间:"), &mut self.demo_time);
                                    if calc == "rel_param_demo" {
                                        field(
                                            t("Weibull Shape (β):", "Weibull 形状参数 (β):"),
                                            &mut self.shape,
                                        );
                                    }
                                }
                                "rel_life_test" => {
                                    if solve_n {
                                        field(
                                            t("Target Precision Ratio:", "目标精度比:"),
                                            &mut self.target_precision,
                                        );
                                    } else {
                                        field(t("Sample Size (n):", "样本量 (n):"), &mut self.n);
                                    }
                                    field(t("Censor Time:", "删失时间:"), &mut self.censor_time);
                                    field(
                                        t("Quantile Prob:", "分位点概率:"),
                                        &mut self.probability,
                                    );
                                    field(
                                        t("Weibull Location (μ):", "位置参数 (μ):"),
                                        &mut self.location,
                                    );
                                    field(
                                        t("Weibull Scale (σ):", "尺度参数 (σ):"),
                                        &mut self.scale,
                                    );
                                }
                                "rel_param_ti" | "rel_nonparam_ti" => {
                                    if !solve_n {
                                        field(t("Sample Size (n):", "样本量 (n):"), &mut self.n);
                                    }
                                    field(
                                        t("Coverage Proportion:", "覆盖比例:"),
                                        &mut self.proportion,
                                    );
                                }
                                "qual_accept_single" => {
                                    field(t("AQL:", "可接收质量限 (AQL):"), &mut self.aql);
                                    field(t("RQL / LTPD:", "拒收质量限 (RQL):"), &mut self.rql);
                                    field(
                                        t("Consumer's Risk (β):", "使用方风险 (β):"),
                                        &mut self.beta,
                                    );
                                }
                                "qual_sigma_level" => {
                                    field(
                                        t("Units / Opportunities (n):", "总机会/单元数 (n):"),
                                        &mut self.n,
                                    );
                                    field(t("Defects:", "缺陷数:"), &mut self.defects);
                                }
                                _ => {}
                            }
                        });

                    ui.add_space(6.0);
                    ui.horizontal(|ui| {
                        if ui.button(t("Compute", "计算")).clicked() {
                            self.pending = true;
                            self.error.clear();
                            request = Some(self.request(false));
                        }
                        if ui.button(t("Open Report", "生成报告")).clicked() {
                            self.pending = true;
                            self.error.clear();
                            request = Some(self.request(true));
                        }
                        if ui.button(t("Close", "关闭")).clicked() {
                            close = true;
                        }
                    });
                    if !self.error.is_empty() {
                        ui.colored_label(egui::Color32::DARK_RED, &self.error);
                    }
                    if !self.headline.is_empty() {
                        ui.separator();
                        ui.strong(&self.headline);
                        egui::Grid::new("sse_res_grid")
                            .striped(true)
                            .num_columns(2)
                            .spacing([12.0, 3.0])
                            .show(ui, |ui| {
                                for (k, v) in &self.summary {
                                    ui.label(k);
                                    ui.strong(v);
                                    ui.end_row();
                                }
                            });
                    }
                });
        (request, !close)
    }
}
