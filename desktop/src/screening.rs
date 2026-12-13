//! Definitive screening creation and fitting; Julia owns all calculations.
use crate::{custom_design::CustomDesign, i18n::t};
use eframe::egui::{self, Ui};
use crate::{native, payload::Value};
use std::collections::HashSet;

pub struct ScreeningDesign {
    editor: CustomDesign,
    pub stage: usize,
    orders: Vec<u64>,
    order: u64,
    seed: u64,
    run_order: String,
    pub preview: Option<Value>,
}
impl Default for ScreeningDesign {
    fn default() -> Self {
        Self {
            editor: CustomDesign::screening_defaults(),
            stage: 0,
            orders: vec![],
            order: 6,
            seed: 12345,
            run_order: "randomize".into(),
            preview: None,
        }
    }
}
impl ScreeningDesign {
    fn request(&self, op: &str) -> Value {
        let mut request = self.editor.request(op);
        request["order"] = native!(self.order);
        request["seed"] = native!(self.seed);
        request["run_order"] = native!(self.run_order);
        request
    }
    pub fn receive(&mut self, op: &str, data: Value) {
        match op {
            "dsd_spec" => {
                self.orders = data["orders"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_u64)
                    .collect();
                self.order = self.orders.first().copied().unwrap_or(6);
                self.preview = None;
                self.stage = 1;
            }
            "dsd_preview" => self.preview = Some(data),
            _ => {}
        }
    }
    pub fn show(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut action = None;
        ui.heading(t("Definitive Screening Design", "确定性筛选设计"));
        ui.separator();
        egui::ScrollArea::both().id_salt("screening_design").show(ui, |ui| {
            ui.add_enabled_ui(!busy, |ui| {
                if self.stage == 0 {
                    self.editor.screening_definition(ui);
                    ui.weak(t("2–30 continuous factors. For categorical factors, use Custom Design.", "支持 2–30 个连续因子；分类因子请使用定制设计。"));
                    if ui.button(t("Continue", "继续")).clicked() {
                        action = Some(self.request("dsd_spec"));
                    }
                } else {
                    let before = self.request("dsd_preview");
                    ui.strong(t("Design Options", "设计选项"));
                    ui.horizontal(|ui| {
                        ui.label(t("Number of Runs", "试验次数"));
                        egui::ComboBox::from_id_salt("dsd_runs").selected_text((2*self.order+1).to_string()).show_ui(ui, |ui| {
                            for &order in &self.orders {
                                ui.selectable_value(&mut self.order, order, (2*order+1).to_string());
                            }
                        });
                        ui.label(t("Random Seed", "随机种子"));
                        ui.add(egui::DragValue::new(&mut self.seed).range(0..=i32::MAX as u64));
                    });
                    ui.horizontal(|ui| {
                        ui.label(t("Run Order", "试验顺序"));
                        for (key, label) in [("randomize", t("Randomize", "随机化")), ("keep_the_same", t("Keep the Same", "保持原样")), ("sort_left_to_right", t("Sort", "排序"))] {
                            ui.selectable_value(&mut self.run_order, key.into(), label);
                        }
                    });
                    ui.label(t("Three levels per factor, with foldover pairs and a center run. Offered run counts use exact orthogonal main-effect constructions.",
                        "每个因子有三个水平，包含折叠配对试验和中心试验；可选次数均使用主效应正交的构造。"));
                    ui.weak(t("Second-order terms may be mutually aliased; a minimal design cannot estimate a full quadratic model.",
                        "二阶项之间可能存在混杂，最小设计不能同时估计完整二次模型。"));
                    if before != self.request("dsd_preview") { self.preview = None; }
                    ui.horizontal(|ui| {
                        if ui.button(t("Back", "后退")).clicked() { self.stage = 0; self.preview = None; }
                        if ui.button(t("Make Design", "生成设计")).clicked() {
                            self.preview = None;
                            action = Some(self.request("dsd_preview"));
                        }
                    });
                    if let Some(preview) = &self.preview {
                        ui.separator();
                        ui.strong(format!("{}: {}    {}: {} / {}", t("Runs", "试验次数"), preview["runs"],
                            t("Main-effect rank", "主效应模型秩"), preview["rank"], preview["parameters"]));
                        crate::custom_design::preview_table(ui, preview);
                        if ui.button(t("Make Data Table", "生成数据表")).clicked() {
                            action = Some(native!({"op":"dsd_table", "preview_id":preview["preview_id"]}));
                        }
                        ui.weak(t("Enter measured responses in the table, then choose DOE → Definitive Screening → Fit Definitive Screening.",
                            "在数据表中填写实测响应，再选择“实验设计 → 确定性筛选 → 拟合确定性筛选”。"));
                    }
                }
            });
        });
        action
    }
}

pub struct ScreeningFit {
    source: Option<Value>,
    response: String,
    factors: HashSet<String>,
    method: String,
    max_added: usize,
    pub result: Option<Value>,
}
impl Default for ScreeningFit {
    fn default() -> Self {
        Self {
            source: None,
            response: String::new(),
            factors: HashSet::new(),
            method: "main".into(),
            max_added: 4,
            result: None,
        }
    }
}
impl ScreeningFit {
    pub fn invalidate(&mut self) {
        self.result = None;
    }
    pub fn clear_source(&mut self) {
        self.source = None;
        self.result = None;
    }
    pub fn receive(&mut self, op: &str, data: Value) {
        if op == "dsd_fit_source" {
            self.response = data["responses"][0].as_str().unwrap_or("").into();
            self.factors = data["factors"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
                .map(str::to_owned)
                .collect();
            self.result = None;
            self.source = Some(data);
        } else if op == "dsd_fit" {
            self.result = Some(data);
        }
    }
    fn request(&self) -> Value {
        let names: Vec<_> = self
            .source
            .as_ref()
            .into_iter()
            .flat_map(|s| s["columns"].as_array().into_iter().flatten())
            .filter_map(|c| c["name"].as_str())
            .filter(|n| self.factors.contains(*n) && *n != self.response)
            .collect();
        native!({"op":"dsd_fit", "source_id":self.source.as_ref().map(|s| &s["source_id"]),
            "response":self.response,"factors":names,"method":self.method,"max_added":self.max_added})
    }
    pub fn show(&mut self, ui: &mut Ui, busy: bool, loaded: bool) -> Option<Value> {
        let mut action = None;
        ui.heading(t("Fit Definitive Screening", "拟合确定性筛选"));
        ui.horizontal(|ui| {
            if ui
                .add_enabled(
                    !busy && loaded,
                    egui::Button::new(t("Reload Columns", "重新加载数据列")),
                )
                .clicked()
            {
                self.clear_source();
                action = Some(native!({"op":"dsd_fit_source"}));
            }
            if let Some(source) = &self.source {
                ui.label(source["title"].as_str().unwrap_or(""));
            }
        });
        let Some(source) = self.source.clone() else {
            ui.label(t(
                "Open a data table with measured responses, then load its columns.",
                "打开含有实测响应的数据表，再加载数据列。",
            ));
            return action;
        };
        egui::ScrollArea::both().id_salt("screening_fit").show(ui, |ui| {
            ui.add_enabled_ui(!busy && loaded, |ui| {
                let before = self.request();
                ui.horizontal(|ui| {
                    ui.label(t("Response", "响应"));
                    egui::ComboBox::from_id_salt("dsd_response").selected_text(if self.response.is_empty() { t("Choose a column", "选择数据列") } else { &self.response }).show_ui(ui, |ui| {
                        for column in source["columns"].as_array().into_iter().flatten() {
                            let name = column["name"].as_str().unwrap_or("");
                            if ui.selectable_value(&mut self.response, name.into(), name).changed() { self.factors.remove(name); }
                        }
                    });
                });
                ui.strong(t("Continuous Factors", "连续因子"));
                egui::ScrollArea::vertical().id_salt("dsd_fit_columns").max_height(180.0).show(ui, |ui| {
                    for column in source["columns"].as_array().into_iter().flatten() {
                        let name = column["name"].as_str().unwrap_or("");
                        if name == self.response || column["continuous"] != true { continue; }
                        let mut selected = self.factors.contains(name);
                        if ui.checkbox(&mut selected, name).changed() {
                            if selected { self.factors.insert(name.into()); } else { self.factors.remove(name); }
                        }
                    }
                });
                ui.horizontal(|ui| {
                    ui.label(t("Model", "模型"));
                    for (key, label) in [("main", t("Main Effects", "主效应")), ("quadratic", t("Main Effects + Squares", "主效应和平方项")), ("bic", t("Add Second-Order Terms by BIC", "按 BIC 加入二阶项"))] {
                        ui.selectable_value(&mut self.method, key.into(), label);
                    }
                });
                if self.method == "bic" {
                    ui.horizontal(|ui| {
                        ui.label(t("Maximum added terms", "最多加入项数"));
                        ui.add(egui::DragValue::new(&mut self.max_added).range(0..=20));
                    });
                    ui.weak(t("Retains all main effects; adds squares/interactions only when BIC decreases and at least two error degrees of freedom remain. Inference after selection is exploratory.",
                        "保留全部主效应；仅在 BIC 降低且剩余误差自由度至少为 2 时加入平方项或交互项。筛选后的统计推断用于探索。"));
                }
                ui.weak(t("Uses complete, non-excluded rows from the current table. Fitting is available for imported numeric data as well.",
                    "使用当前表中完整且未排除的行；也可拟合导入的数值数据。"));
                if before != self.request() { self.result = None; }
                if ui.add_enabled(!self.response.is_empty() && self.factors.len() >= 2, egui::Button::new(t("Fit Model", "拟合模型"))).clicked() {
                    self.result = None;
                    action = Some(self.request());
                }
            });
            if let Some(result) = &self.result {
                ui.separator();
                ui.strong(format!("{}: {}    {}: {}    {}: {}", t("Used runs", "使用行数"), result["n"],
                    t("Omitted", "忽略行数"), result["omitted"], t("Error DF", "误差自由度"), result["df_error"]));
                ui.label(format!("R²: {}    RMSE: {}    BIC: {}", number(&result["rsquare"]), number(&result["rmse"]), number(&result["bic"])));
                egui::CollapsingHeader::new(t("Selection Path", "选项过程")).show(ui, |ui| {
                    for step in result["selection"].as_array().into_iter().flatten() {
                        ui.label(format!("{}    BIC = {}", step["term"].as_str().unwrap_or(""), number(&step["bic"])));
                    }
                });
                if ui.button(t("Copy Report", "复制报告")).clicked() {
                    ui.ctx().copy_text(result["report_text"].as_str().unwrap_or("").into());
                }
                ui.label(egui::RichText::new(result["report_text"].as_str().unwrap_or("")).monospace());
                egui::CollapsingHeader::new(t("Fitted Values and Residuals", "拟合值与残差")).show(ui, |ui| {
                    egui::Grid::new("dsd_residuals").striped(true).show(ui, |ui| {
                        ui.strong(t("Row", "行")); ui.strong(t("Fitted", "拟合值")); ui.strong(t("Residual", "残差")); ui.end_row();
                        for (i, row) in result["rows"].as_array().into_iter().flatten().enumerate() {
                            ui.label(row.to_string()); ui.label(number(&result["fitted"][i])); ui.label(number(&result["residuals"][i])); ui.end_row();
                        }
                    });
                });
            }
        });
        action
    }
}
fn number(value: &Value) -> String {
    value
        .as_f64()
        .map(|n| format!("{n:.5}"))
        .unwrap_or_else(|| "—".into())
}
