//! Augment an existing design selected through the data-file picker.
use crate::i18n::t;
use eframe::egui::{self, Ui};
use crate::{native, payload::Value};

struct SourceColumn {
    name: String,
    numeric: bool,
    role: String,
    kind: String,
    low: String,
    high: String,
    levels: String,
}

#[derive(Default)]
pub struct AugmentDesign {
    source: Value,
    columns: Vec<SourceColumn>,
    model: String,
    saved_terms: Value,
    added_runs: usize,
    criterion: String,
    starts: usize,
    seed: u64,
    order: String,
    search: String,
    pub preview: Option<Value>,
}

fn value_text(v: &Value) -> String {
    if v.is_null() {
        String::new()
    } else {
        v.as_str()
            .map(str::to_owned)
            .unwrap_or_else(|| v.to_string())
    }
}

fn number(v: &Value) -> String {
    v.as_f64()
        .map(|n| format!("{n:.5}"))
        .unwrap_or_else(|| "—".into())
}

impl AugmentDesign {
    pub fn receive(&mut self, op: &str, data: Value) {
        if op == "augment_design_open" {
            self.columns = data["columns"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|c| SourceColumn {
                    name: value_text(&c["name"]),
                    numeric: c["numeric"].as_bool().unwrap_or(false),
                    role: value_text(&c["role"]),
                    kind: value_text(&c["kind"]),
                    low: value_text(&c["low"]),
                    high: value_text(&c["high"]),
                    levels: c["levels"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .map(value_text)
                        .collect::<Vec<_>>()
                        .join("\n"),
                })
                .collect();
            self.saved_terms = data["saved_terms"].clone();
            self.model = if self.saved_terms.is_array() {
                "saved"
            } else {
                "main"
            }
            .into();
            self.source = data;
            self.added_runs = 4;
            self.criterion = "d".into();
            self.starts = 10;
            self.seed = 12345;
            self.order = "randomize".into();
            self.search.clear();
            self.preview = None;
        } else if op == "augment_design_preview" {
            self.preview = Some(data);
        }
    }

    pub fn request(&self) -> Value {
        native!({"op":"augment_design_preview", "source_id":self.source["source_id"],
            "factors":self.columns.iter().filter(|c| c.role == "factor").map(|c| native!({
                "name":c.name,"kind":c.kind,"low":c.low,"high":c.high,
                "levels":c.levels.lines().map(str::to_owned).collect::<Vec<_>>(),"changes":"easy"
            })).collect::<Vec<_>>(),
            "responses":self.columns.iter().filter(|c| c.role == "response").map(|c| native!({"name":c.name,"goal":"none"})).collect::<Vec<_>>(),
            "model":self.model,"terms":self.saved_terms,"added_runs":self.added_runs,
            "criterion":self.criterion,"starts":self.starts,"seed":self.seed,"run_order":self.order})
    }

    pub fn show(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut action = None;
        ui.heading(t("Augment Design", "扩充设计"));
        ui.horizontal(|ui| {
            ui.strong(value_text(&self.source["title"]));
            ui.label(format!(
                "{} {}  ·  {} {}",
                t("Original runs:", "原试验："),
                self.source["runs"],
                t("Excluded:", "已排除："),
                self.source["excluded"]
            ));
            if ui
                .add_enabled(
                    !busy,
                    egui::Button::new(t("Open Data File…", "打开数据文件…")),
                )
                .clicked()
            {
                action = Some(native!({"op":"augment_design_choose"}));
            }
        });
        ui.label(value_text(&self.source["path"]));
        ui.weak(t(
            "Uses the data as opened. Reopen the file to load subsequent changes.",
            "使用打开时的数据；文件修改后请重新打开。",
        ));
        for warning in self.source["warnings"].as_array().into_iter().flatten() {
            ui.colored_label(egui::Color32::DARK_RED, value_text(warning));
        }
        ui.separator();
        egui::ScrollArea::both().id_salt("augmentation").show(ui, |ui| {
            let previous = self.request();
            let factor_names = self.columns.iter().filter(|c| c.role == "factor").map(|c| (c.name.clone(), c.kind.clone())).collect::<Vec<_>>();
            ui.add_enabled_ui(!busy, |ui| {
                ui.strong(t("1. Assign Columns", "1. 分配数据列"));
                ui.weak(t("Choose the experimental factors. All other columns are retained; responses are optional.",
                    "选择实验因子，可选响应列；其余数据列也会保留。"));
                ui.horizontal(|ui| {
                    ui.label(t("Filter columns", "筛选列"));
                    ui.text_edit_singleline(&mut self.search);
                });
                egui::ScrollArea::vertical().id_salt("augment_columns").max_height(210.0).show(ui, |ui| {
                    egui::Grid::new("augment_roles").striped(true).min_col_width(140.0).show(ui, |ui| {
                        ui.strong(t("Column", "数据列")); ui.strong(t("Role", "角色")); ui.end_row();
                        for c in self.columns.iter_mut().filter(|c| c.name.to_lowercase().contains(&self.search.to_lowercase())) {
                            ui.label(&c.name);
                            let label = match c.role.as_str() { "factor" => t("Factor", "因子"), "response" => t("Response", "响应"), _ => t("Retain only", "仅保留") };
                            egui::ComboBox::from_id_salt(("augment_role", &c.name)).selected_text(label).show_ui(ui, |ui| {
                                ui.selectable_value(&mut c.role, "none".into(), t("Retain only", "仅保留"));
                                if !matches!(c.name.as_str(), "Pattern" | "Run Order") {
                                    ui.selectable_value(&mut c.role, "factor".into(), t("Factor", "因子"));
                                    if c.numeric { ui.selectable_value(&mut c.role, "response".into(), t("Response", "响应")); }
                                }
                            });
                            ui.end_row();
                        }
                    });
                });
                ui.separator();
                ui.strong(t("2. Factor Ranges and Model", "2. 因子范围与模型"));
                egui::Grid::new("augment_factors").striped(true).show(ui, |ui| {
                    for c in self.columns.iter_mut().filter(|c| c.role == "factor") {
                        ui.label(&c.name);
                        if c.numeric {
                            egui::ComboBox::from_id_salt(("augment_kind", &c.name)).selected_text(if c.kind == "continuous" { t("Continuous", "连续") } else { t("Discrete Numeric", "离散数值") }).show_ui(ui, |ui| {
                                ui.selectable_value(&mut c.kind, "continuous".into(), t("Continuous", "连续"));
                                ui.selectable_value(&mut c.kind, "discrete_numeric".into(), t("Discrete Numeric", "离散数值"));
                            });
                        } else { ui.label(t("Categorical", "分类")); }
                        if c.kind == "continuous" {
                            ui.horizontal(|ui| {
                                ui.label(t("Low", "下限"));
                                ui.add(egui::TextEdit::singleline(&mut c.low).desired_width(85.0));
                                ui.label(t("High", "上限"));
                                ui.add(egui::TextEdit::singleline(&mut c.high).desired_width(85.0));
                            });
                        } else {
                            ui.horizontal(|ui| {
                                ui.label(t("One level per line", "每行一个水平"));
                                ui.add(egui::TextEdit::multiline(&mut c.levels).desired_rows(2).desired_width(180.0));
                            });
                        }
                        ui.end_row();
                    }
                });
                let updated_factors = self.columns.iter().filter(|c| c.role == "factor").map(|c| (c.name.clone(), c.kind.clone())).collect::<Vec<_>>();
                if updated_factors != factor_names {
                    self.saved_terms = Value::Null;
                    if self.model == "saved" { self.model = "main".into(); }
                }
                ui.horizontal(|ui| {
                    ui.label(t("Model", "模型"));
                    for (key, label) in [("main", t("Main Effects", "主效应")), ("interactions", t("Two-Factor Interactions", "二阶交互")), ("rsm", t("Response Surface", "响应曲面"))] {
                        ui.selectable_value(&mut self.model, key.into(), label);
                    }
                    if self.saved_terms.is_array() { ui.selectable_value(&mut self.model, "saved".into(), t("Saved Model", "已保存模型")); }
                });
                ui.separator();
                ui.strong(t("3. Add Runs", "3. 追加试验"));
                ui.horizontal(|ui| {
                    ui.label(t("Additional runs", "追加次数"));
                    ui.add(egui::DragValue::new(&mut self.added_runs).range(1..=2000));
                    ui.label(t("Criterion", "准则"));
                    ui.selectable_value(&mut self.criterion, "d".into(), t("D-optimal", "D 最优"));
                    ui.selectable_value(&mut self.criterion, "i".into(), t("I-optimal", "I 最优"));
                });
                ui.horizontal(|ui| {
                    ui.label(t("Starts", "随机起点数")); ui.add(egui::DragValue::new(&mut self.starts).range(1..=50));
                    ui.label(t("Seed", "随机种子")); ui.add(egui::DragValue::new(&mut self.seed).range(0..=i32::MAX as u64));
                    ui.label(t("New run order", "新增试验顺序"));
                    for (key, label) in [("randomize", t("Randomize", "随机化")), ("keep_the_same", t("Keep", "保持")), ("sort_left_to_right", t("Sort", "排序"))] {
                        ui.selectable_value(&mut self.order, key.into(), label);
                    }
                });
                ui.weak(t("Original runs stay fixed. Excluded runs are retained but do not contribute to optimization.",
                    "原试验保持不变；已排除行保留在表中，不参与优化。"));
                if self.request() != previous { self.preview = None; }
                if ui.add_enabled(self.columns.iter().any(|c| c.role == "factor"), egui::Button::new(t("Make Augmentation", "生成扩充设计"))).clicked() {
                    self.preview = None;
                    action = Some(self.request());
                }
            });
            if let Some(preview) = &self.preview {
                ui.separator();
                ui.strong(format!("{} + {} = {} {}", preview["original_runs"], preview["added_runs"], preview["total_runs"], t("runs", "次试验")));
                egui::Grid::new("augment_comparison").striped(true).show(ui, |ui| {
                    ui.label(t("Same model, same factor ranges", "相同模型与因子范围")); ui.strong(t("Before", "扩充前")); ui.strong(t("After", "扩充后")); ui.end_row();
                    for (key, label) in [("runs", t("Runs used in evaluation", "参与评价的试验数")), ("parameters", t("Model parameters", "模型参数数")), ("rank", t("Model rank", "模型秩")), ("d_efficiency", t("D efficiency (%)", "D 效率（%）")), ("average_variance", t("Grid mean prediction variance / σ²", "网格平均预测方差 / σ²"))] {
                        ui.label(label);
                        for state in ["before", "after"] {
                            ui.label(if matches!(key, "runs" | "parameters" | "rank") { value_text(&preview[state][key]) } else { number(&preview[state][key]) });
                        }
                        ui.end_row();
                    }
                });
                if preview["before"]["rank"] != preview["before"]["parameters"] {
                    ui.label(t("The original runs cannot estimate all terms in this model.", "原试验不足以估计当前模型的全部项。"));
                }
                if ui.add_enabled(!busy, egui::Button::new(t("Make Data Table", "生成数据表"))).clicked() {
                    action = Some(native!({"op":"augment_design_table", "source_id":self.source["source_id"], "preview_id":preview["preview_id"]}));
                }
                ui.weak(t("Added response cells are blank until measured.", "新增行的响应值留空，待实验后填写。"));
                let n = preview["original_runs"].as_u64().unwrap_or(0) as usize;
                egui::ScrollArea::both().id_salt("augment_preview").max_height(300.0).show(ui, |ui| {
                    egui::Grid::new("augment_rows").striped(true).min_col_width(70.0).show(ui, |ui| {
                        ui.strong(t("Run", "试验")); ui.strong(t("Stage", "阶段"));
                        for name in preview["columns"].as_array().into_iter().flatten() { ui.strong(value_text(name)); }
                        ui.end_row();
                        for (i, row) in preview["rows"].as_array().into_iter().flatten().enumerate() {
                            ui.label((i + 1).to_string());
                            let excluded = preview["excluded_rows"].as_array().is_some_and(|rs| rs.contains(&native!(i+1)));
                            ui.label(if i >= n { t("Added", "新增") } else if excluded { t("Excluded", "已排除") } else { t("Original", "原始") });
                            for v in row.as_array().into_iter().flatten() { ui.label(value_text(v)); }
                            ui.end_row();
                        }
                    });
                });
            }
        });
        action
    }
}
