use super::{finite, strings};
use crate::{i18n::t, native, payload::Value};
use eframe::egui::{self, Ui};
use std::collections::BTreeMap;

pub(super) struct Simulation {
    pub visible: bool,
    terms: Vec<String>,
    coefficients: BTreeMap<String, Vec<String>>,
    sigma: String,
    seed: u64,
    initial: String,
    confirm: bool,
}
impl Default for Simulation {
    fn default() -> Self {
        Self {
            visible: true,
            terms: vec![],
            coefficients: BTreeMap::new(),
            sigma: "1".into(),
            seed: 12345,
            initial: "0".into(),
            confirm: false,
        }
    }
}
impl Simulation {
    pub fn receive(&mut self, value: &Value) {
        self.terms = strings(&value["terms"]);
        self.receive_coefficients(&value["coefficients"]);
        self.sigma = value["sigma"].to_string();
        self.seed = value["seed"].as_u64().unwrap_or(12345);
        self.confirm = false;
    }
    pub fn receive_coefficients(&mut self, value: &Value) {
        if let Value::Object(map) = value {
            self.coefficients = map
                .iter()
                .map(|(name, values)| (name.clone(), strings(values)))
                .collect();
        }
    }
    fn request(&self, id: &Value, overwrite: bool) -> Value {
        native!({"op":"easy_doe_simulate","preview_id":id,"coefficients":self.coefficients,
            "sigma":self.sigma,"seed":self.seed,"overwrite":overwrite})
    }
    pub fn show(
        &mut self,
        ui: &mut Ui,
        id: &Value,
        height: f32,
        has_values: bool,
        clean: bool,
    ) -> Option<Value> {
        let mut action = None;
        super::grid::band(ui, t("Simulation Panel", "模拟面板"));
        ui.add_space(10.0);
        egui::ScrollArea::both().id_salt("easy_simulation_options").max_height((height-40.0).max(150.0))
            .auto_shrink([false,false]).show(ui,|ui| {
            ui.label(t("Coefficients","系数"));
            egui::ScrollArea::both().id_salt("easy_simulation_coefficients").max_height((height*0.43).max(95.0))
                .show(ui,|ui| {
                egui::Grid::new("easy_simulation_coefficients_table").spacing([5.0,3.0]).striped(true).show(ui,|ui| {
                    ui.strong(t("Effect","效应"));
                    for name in self.coefficients.keys() { ui.strong(name); } ui.end_row();
                    for (i,term) in self.terms.iter().enumerate() {
                        ui.label(if term=="Intercept" {t("Intercept","截距")}else{term});
                        for (name,coefficients) in self.coefficients.iter_mut() {
                            if let Some(value)=coefficients.get_mut(i) {
                                ui.add(egui::TextEdit::singleline(value).id_salt(("simulation_coefficient",name,i)).desired_width(62.0).horizontal_align(egui::Align::RIGHT));
                            }
                        }
                        ui.end_row();
                    }
                });
            });
            ui.add_space(7.0);
            ui.horizontal(|ui| {
                if ui.add_enabled(finite(&self.initial).is_some(),egui::Button::new(t("Initialize Coefficients","初始化系数"))).clicked() {
                    for values in self.coefficients.values_mut() { values.fill(self.initial.clone()); }
                }
                ui.add(egui::TextEdit::singleline(&mut self.initial).desired_width(44.0));
            });
            if ui.button(t("Random Coefficients","随机系数")).clicked() {
                self.seed=(self.seed+1)%(i32::MAX as u64);
                action=Some(native!({"op":"easy_doe_random_coefficients","preview_id":id,"seed":self.seed}));
            }
            egui::CollapsingHeader::new(t("Show Advanced Options","显示高级项")).show(ui,|ui| {
                ui.label(t("Random Seed","随机种子"));
                ui.add(egui::DragValue::new(&mut self.seed).range(0..=i32::MAX as u64));
                ui.label(t("Continuous factors use [-1, 1] coding; categorical factors use effect coding.",
                    "连续因子按 [-1, 1] 编码；分类因子采用效应编码。"));
            });
            ui.add_space(8.0);
            ui.strong(t("Distribution","分布"));
            ui.horizontal(|ui| {
                ui.label(t("Normal","正态")); ui.label(t("Error σ","误差 σ"));
                ui.add(egui::TextEdit::singleline(&mut self.sigma).id_salt("simulation_sigma").desired_width(54.0));
            });
            let valid=!self.terms.is_empty() && finite(&self.sigma).is_some_and(|x|x>=0.0)
                && self.coefficients.values().all(|values|values.len()==self.terms.len()&&values.iter().all(|v|finite(v).is_some()));
            if ui.add_enabled(valid&&clean,egui::Button::new(t("Simulate Responses","模拟响应"))).clicked() {
                if has_values { self.confirm=true; } else { action=Some(self.request(id,false)); }
            }
            if self.confirm {
                ui.label(t("Replace the existing response values?","替换现有响应值？"));
                ui.horizontal_wrapped(|ui| {
                    if ui.add_enabled(valid&&clean,egui::Button::new(t("Replace and Simulate","替换并模拟"))).clicked() {
                        action=Some(self.request(id,true)); self.confirm=false;
                    }
                    if ui.button(t("Cancel","取消")).clicked() {self.confirm=false;}
                });
            }
            if !valid {ui.weak(t("Enter finite coefficients and a non-negative error σ.","请输入有限系数和非负误差 σ。"));}
            if !clean {ui.weak(t("Save response edits first.","请先保存响应编辑。"));}
        });
        action
    }
}
