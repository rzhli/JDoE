use crate::{
    i18n::{Locale, current_locale, t},
    model::Snapshot,
    native,
    payload::Value,
};
use eframe::egui;

pub struct Factor {
    pub name: String,
    pub selected: bool,
    pub eligible: bool,
    pub low: String,
    pub high: String,
}

pub struct EvaluateDesign {
    pub generation: u64,
    pub factors: Vec<Factor>,
    pub block: String,
    pub model: String,
    pub magnitude: String,
    pub rmse: String,
    pub alpha: String,
    pub power_mode: String,
    pub samples: u32,
    pub seed: u32,
    pub save_setup: bool,
    loaded: bool,
    search: String,
}

impl EvaluateDesign {
    pub fn new(snapshot: &Snapshot) -> Self {
        Self {
            generation: snapshot.table_generation,
            factors: vec![],
            block: String::new(),
            model: "rsm".into(),
            magnitude: "3".into(),
            rmse: "1".into(),
            alpha: "0.05".into(),
            power_mode: "effect".into(),
            samples: 4096,
            seed: 321,
            save_setup: false,
            loaded: false,
            search: String::new(),
        }
    }

    pub fn receive_source(&mut self, data: &Value) {
        if data["table_generation"].as_u64() != Some(self.generation) {
            return;
        }
        self.factors = data["columns"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|c| c["numeric"] == true)
            .map(|c| Factor {
                name: c["name"].to_string(),
                selected: false,
                eligible: c["eligible"] == true,
                low: c["low"].to_string(),
                high: c["high"].to_string(),
            })
            .collect();
        let setup = &data["saved_setup"];
        if !setup.is_null() {
            for f in &mut self.factors {
                if let Some(old) = setup["factors"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .find(|c| c["name"] == f.name.as_str())
                {
                    f.selected = true;
                    f.low = old["low"].to_string();
                    f.high = old["high"].to_string();
                }
            }
            for (field, key) in [
                (&mut self.block, "block"),
                (&mut self.model, "model"),
                (&mut self.power_mode, "power_mode"),
                (&mut self.magnitude, "magnitude"),
                (&mut self.rmse, "rmse"),
                (&mut self.alpha, "alpha"),
            ] {
                if !setup[key].is_null() {
                    *field = setup[key].to_string();
                }
            }
            if let Some(n) = setup["samples"].as_u64() {
                self.samples = n.clamp(128, 65536) as u32;
            }
            if let Some(n) = setup["seed"].as_u64() {
                self.seed = n.min(i32::MAX as u64) as u32;
            }
        }
        self.loaded = true;
    }

    pub fn request(&self) -> Value {
        native!({"op":"evaluate_design_run","table_generation":self.generation,
            "factors":self.factors.iter().filter(|c| c.selected).map(|c| native!({"name":c.name,"low":c.low,"high":c.high})).collect::<Vec<_>>(),
            "block":self.block,"model":self.model,"magnitude":self.magnitude,"rmse":self.rmse,"alpha":self.alpha,
            "power_mode":self.power_mode,"samples":self.samples,"seed":self.seed,"save_setup":self.save_setup,
            "language":if current_locale() == Locale::SimplifiedChinese {"zh"} else {"en"}})
    }

    pub fn show(
        &mut self,
        ctx: &egui::Context,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        if snapshot.table_generation != self.generation {
            return (None, false);
        }
        let mut request = None;
        let mut open = true;
        let modal = egui::Modal::new(egui::Id::new("evaluate_existing_design")).show(ctx, |ui| {
            ui.set_width(640.0);
            ui.heading(t("Evaluate Existing Design", "评估已有设计"));
            ui.label(format!("{} · {} {} · {} {}", snapshot.title, t("Rows", "总行数"), snapshot.page.total,
                t("Excluded", "已排除"), snapshot.rows_panel.excluded));
            ui.small(t("Uses complete, non-excluded factor and Block rows. No response column is required.",
                "使用因子和区组完整且未排除的行，无需响应列。"));
            if !self.loaded { ui.label(t("Loading columns…", "正在读取列…")); }
            ui.add_enabled_ui(!busy && self.loaded, |ui| {
                ui.horizontal(|ui| {
                    ui.label(t("Find factors", "查找因子"));
                    ui.add(egui::TextEdit::singleline(&mut self.search).desired_width(190.0));
                    if ui.button(t("Selected bounds: −1 to +1", "选中因子范围设为 −1 至 +1")).clicked() {
                        for f in self.factors.iter_mut().filter(|f| f.selected) { f.low="-1".into(); f.high="1".into(); }
                    }
                });
                egui::ScrollArea::vertical().id_salt("evaluate_factors").max_height(255.0).show(ui, |ui| {
                    egui::Grid::new("evaluate_factor_grid").num_columns(3).striped(true).min_col_width(150.0).show(ui, |ui| {
                        ui.strong(t("Continuous factor", "连续因子")); ui.strong(t("Low (coded −1)", "低值（编码 −1）")); ui.strong(t("High (coded +1)", "高值（编码 +1）")); ui.end_row();
                        for f in &mut self.factors {
                            if !f.name.to_lowercase().contains(&self.search.to_lowercase()) { continue; }
                            ui.add_enabled(f.eligible && f.name != self.block, egui::Checkbox::new(&mut f.selected, &f.name));
                            ui.add_enabled(f.selected, egui::TextEdit::singleline(&mut f.low).desired_width(140.0));
                            ui.add_enabled(f.selected, egui::TextEdit::singleline(&mut f.high).desired_width(140.0)); ui.end_row();
                        }
                    });
                });
                let count = self.factors.iter().filter(|f| f.selected).count();
                ui.label(format!("{}: {count}", t("Selected factors", "已选因子")));
                egui::Grid::new("evaluate_options").num_columns(2).spacing([15.0, 6.0]).show(ui, |ui| {
                    ui.label(t("Fixed Block", "固定区组"));
                    egui::ComboBox::from_id_salt("evaluate_block").selected_text(if self.block.is_empty() {t("None", "无")} else {&self.block}).show_ui(ui, |ui| {
                        ui.selectable_value(&mut self.block, String::new(), t("None", "无"));
                        for c in &snapshot.columns { ui.selectable_value(&mut self.block, c.name.clone(), &c.name); }
                    }); ui.end_row();
                    for f in &mut self.factors { if f.name == self.block { f.selected=false; } }
                    ui.label(t("Model", "模型"));
                    let models = [("main",t("Main effects", "主效应")), ("interactions",t("Main effects + two-factor interactions", "主效应＋两因子交互")), ("rsm",t("Full quadratic response surface", "完整二阶响应面"))];
                    egui::ComboBox::from_id_salt("evaluate_model").selected_text(models.iter().find(|m| m.0==self.model).map_or("", |m| m.1)).show_ui(ui, |ui| {
                        for (key,label) in models { ui.selectable_value(&mut self.model,key.into(),label); }
                    }); ui.end_row();
                    ui.label(t("Power input", "功效输入"));
                    ui.horizontal(|ui| {
                        ui.radio_value(&mut self.power_mode,"effect".into(),t("Effect magnitude", "效应大小"));
                        ui.radio_value(&mut self.power_mode,"coefficient".into(),t("Coefficient", "系数"));
                        ui.add(egui::TextEdit::singleline(&mut self.magnitude).desired_width(65.0));
                    }); ui.end_row();
                    ui.label(t("Anticipated RMSE / alpha", "预期 RMSE / 显著性水平"));
                    ui.horizontal(|ui| {
                        ui.add(egui::TextEdit::singleline(&mut self.rmse).desired_width(90.0));
                        ui.add(egui::TextEdit::singleline(&mut self.alpha).desired_width(90.0));
                    }); ui.end_row();
                    ui.label(t("FDS samples / seed", "FDS 抽样点数 / 随机种子"));
                    ui.horizontal(|ui| {
                        ui.add(egui::DragValue::new(&mut self.samples).range(128..=65536));
                        ui.add(egui::DragValue::new(&mut self.seed).range(0..=i32::MAX as u32));
                    }); ui.end_row();
                });
                ui.small(t("Effect mode: main/interaction β = effect/2; square β = effect. Block predictions use the equal-block mean.",
                    "效应模式：主效应/交互项 β=效应÷2，平方项 β=效应。预测方差使用区组等权平均。"));
                ui.checkbox(&mut self.save_setup, t("Save evaluation settings with the table", "将评价设置保存在表中"));
                ui.horizontal(|ui| {
                    if ui.add_enabled(count > 0, egui::Button::new(t("Evaluate Design", "评估设计"))).clicked() { request=Some(self.request()); }
                    if ui.button(t("Cancel", "取消")).clicked() { open=false; }
                });
            });
        });
        if !busy && modal.should_close() {
            open = false;
        }
        (request, open)
    }
}

pub struct CompareDesignsDialog {
    pub second_path: String,
    pub model: String,
}

impl Default for CompareDesignsDialog {
    fn default() -> Self {
        Self {
            second_path: String::new(),
            model: "main".into(),
        }
    }
}

impl CompareDesignsDialog {
    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut request = None;
        let modal = egui::Modal::new(egui::Id::new("compare_designs_modal")).show(ctx, |ui| {
            ui.set_min_width(420.0);
            ui.strong(t("Compare Designs", "比较设计"));
            ui.separator();
            ui.add_enabled_ui(!busy, |ui| {
                egui::Grid::new("compare_designs_grid")
                    .num_columns(2)
                    .spacing([12.0, 6.0])
                    .show(ui, |ui| {
                        ui.label(t("Model:", "模型:"));
                        let models = [
                            ("main", t("Main effects", "主效应")),
                            ("interactions", t("Main + 2FI", "主效应＋两因子交互")),
                            ("rsm", t("Response surface (RSM)", "二阶响应面 (RSM)")),
                        ];
                        let sel = models
                            .iter()
                            .find(|m| m.0 == self.model)
                            .map_or("", |m| m.1);
                        egui::ComboBox::from_id_salt("compare_design_model")
                            .selected_text(sel)
                            .show_ui(ui, |ui| {
                                for (k, l) in models {
                                    ui.selectable_value(&mut self.model, k.into(), l);
                                }
                            });
                        ui.end_row();
                        ui.label(t("Reference File (optional):", "对比设计文件（可选）:"));
                        ui.add(
                            egui::TextEdit::singleline(&mut self.second_path)
                                .desired_width(240.0)
                                .hint_text(t("Leave blank for D-Optimal reference", "留空则与 D-最优参考设计比较")),
                        );
                        ui.end_row();
                    });
                ui.add_space(6.0);
                ui.horizontal(|ui| {
                    if ui.button(t("Compare", "比较")).clicked() {
                        request = Some(native!({
                            "op": "compare_designs",
                            "model": self.model.clone(),
                            "second_path": self.second_path.trim(),
                        }));
                        open = false;
                    }
                    if ui.button(t("Cancel", "取消")).clicked() {
                        open = false;
                    }
                });
            });
        });
        if !busy && modal.should_close() {
            open = false;
        }
        (request, open)
    }
}
