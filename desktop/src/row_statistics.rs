use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;
use std::collections::HashSet;

const STATISTICS: [(&str,&str,&str);8] = [
    ("mean","Mean","均值"),("sum","Sum","合计"),("min","Minimum","最小值"),
    ("max","Maximum","最大值"),("median","Median","中位数"),
    ("std","Sample standard deviation","样本标准差"),("n","Valid count","有效数"),("nmissing","Missing count","缺失数")];

fn default_name(statistic: &str) -> String {
    let entry=STATISTICS.iter().find(|s|s.0==statistic).unwrap();
    format!("{}{}",t("Row ","行"),t(entry.1,entry.2))
}

pub struct RowStatistics {
    pub generation: u64,
    pub columns: HashSet<String>,
    pub statistic: String,
    pub name: String,
    pub skip_missing: bool,
    pub preview: Value,
    pub pending: bool,
    pub error: String,
}
impl RowStatistics {
    pub fn new(snapshot: &Snapshot, selected: &HashSet<String>) -> Self {
        Self { generation:snapshot.table_generation,
            columns:snapshot.columns.iter().filter(|c|c.data_type=="Numeric" && selected.contains(&c.name)).map(|c|c.name.clone()).collect(),
            statistic:"mean".into(), name:default_name("mean"),skip_missing:true,
            preview:Value::Null,pending:false,error:String::new() }
    }
    pub fn request(&mut self, snapshot: &Snapshot, apply: bool) -> Value {
        self.pending=true; self.error.clear();
        let names: Vec<_> = snapshot.columns.iter().filter(|c|self.columns.contains(&c.name)).map(|c|c.name.clone()).collect();
        native!({"op":if apply {"row_statistics_apply"} else {"row_statistics_preview"},
            "table_generation":self.generation,"columns":names,"statistic":self.statistic,"name":self.name.trim(),"skip_missing":self.skip_missing})
    }
    pub fn fail(&mut self, error: &str) { self.pending=false; self.error=error.into(); }
    pub fn show(&mut self, ctx: &egui::Context, snapshot: &Snapshot, busy: bool) -> (Option<Value>, bool) {
        let mut open=true; let mut action=None;
        egui::Window::new(t("Row Statistics","行统计"))
            .id(egui::Id::new("row_statistics")).open(&mut open).default_size([560.0,600.0])
            .show(ctx,|ui| {
                ui.label(t("Calculate across numeric columns for every source row and create a formula column.",
                    "对原表每一行跨数值列计算，生成随源数据更新的公式列。"));
                ui.label(t("Includes excluded and hidden rows. Choose columns with compatible units.",
                    "包括已排除、已隐藏行；请选择单位适合一起计算的列。"));
                ui.separator();
                ui.add_enabled_ui(!busy && !self.pending,|ui| {
                    let mut changed=false;
                    ui.horizontal(|ui| {
                        if ui.button(t("Select All Numeric","选择全部数值列")).clicked() {
                            self.columns=snapshot.columns.iter().filter(|c|c.data_type=="Numeric").map(|c|c.name.clone()).collect(); changed=true;
                        }
                        if ui.button(t("Clear","清除")).clicked() {self.columns.clear();changed=true;}
                    });
                    egui::ScrollArea::vertical().id_salt("row_stat_columns").max_height(180.0).show(ui,|ui| {
                        for col in snapshot.columns.iter().filter(|c|c.data_type=="Numeric") {
                            let mut selected=self.columns.contains(&col.name);
                            if ui.checkbox(&mut selected,&col.name).changed() {
                                if selected {self.columns.insert(col.name.clone());} else {self.columns.remove(&col.name);}
                                changed=true;
                            }
                        }
                    });
                    ui.separator();
                    let old=self.statistic.clone();
                    let current=STATISTICS.iter().find(|s|s.0==self.statistic).unwrap();
                    egui::ComboBox::from_id_salt("row_stat_kind").selected_text(t(current.1,current.2)).show_ui(ui,|ui| {
                        for (key,en,zh) in STATISTICS {ui.selectable_value(&mut self.statistic,key.into(),t(en,zh));}
                    });
                    changed |= self.statistic != old;
                    if self.statistic != old && self.name == default_name(&old) { self.name=default_name(&self.statistic); }
                    ui.horizontal(|ui| {ui.label(t("Result column","结果列名"));changed |= ui.text_edit_singleline(&mut self.name).changed();});
                    ui.add_enabled_ui(!matches!(self.statistic.as_str(),"n"|"nmissing"),|ui| {
                        changed |= ui.checkbox(&mut self.skip_missing,t("Skip missing values","忽略缺失值")).changed();
                    });
                    ui.weak(t("All missing → missing; sample SD needs 2 values. Counts return 0 when appropriate.",
                        "全缺失返回缺失；样本标准差至少需要 2 个值。计数可返回 0。"));
                    if changed {self.preview=Value::Null;self.error.clear();}
                    ui.horizontal(|ui| {
                        let valid=!self.columns.is_empty() && !self.name.trim().is_empty();
                        if ui.add_enabled(valid,egui::Button::new(t("Preview","预览"))).clicked() {action=Some(false);}
                        if ui.add_enabled(valid,egui::Button::new(t("Create Formula Column","生成公式列"))).clicked() {action=Some(true);}
                    });
                });
                if self.pending {ui.label(t("Calculating…","正在计算…"));}
                if !self.error.is_empty() {ui.colored_label(egui::Color32::DARK_RED,&self.error);}
                if !self.preview.is_null() {
                    ui.separator();
                    ui.label(format!("{}: {}    {}: {}",t("Rows","行数"),self.preview["rows"],t("Missing results","缺失结果"),self.preview["missing"]));
                    egui::Grid::new("row_stat_preview").striped(true).show(ui,|ui| {
                        for row in self.preview["preview"].as_array().into_iter().flatten() {
                            ui.label(row["row"].to_string());ui.label(crate::table_statistics::number(&row["value"],false));ui.end_row();
                        }
                    });
                }
            });
        (action.map(|apply|self.request(snapshot,apply)),open)
    }
}
