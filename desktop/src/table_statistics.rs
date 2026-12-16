use crate::{i18n::t, payload::Value};
use eframe::egui::{self, Align2, Color32, Rect, Ui};

#[derive(Default)]
pub struct HeaderSummary {
    pub data: Value,
    pub query: Value,
    pub data_query: Value,
    pub dirty: bool,
    pub error: String,
    pub track_selection: bool,
    pub include_excluded: bool,
}
impl HeaderSummary {
    pub fn new() -> Self {
        Self { dirty: true, include_excluded: true, ..Default::default() }
    }
    pub fn request(&mut self, query: Value) -> Option<Value> {
        if self.dirty || self.query != query {
            self.query = query.clone();
            self.dirty = false;
            self.error.clear();
            Some(query)
        } else { None }
    }
    pub fn receive(&mut self, request: &Value, current: &Value, data: Value) {
        if request == current && data["table_generation"] == current["table_generation"] {
            self.data = data;
            self.data_query = current.clone();
            self.error.clear();
        } else { self.dirty = true; }
    }
    pub fn column(&self, name: &str) -> &Value {
        self.data["columns"].as_array().into_iter().flatten()
            .find(|c| c["name"] == name).unwrap_or(&Value::Null)
    }
}

pub fn number(value: &Value, decimals: bool) -> String {
    if let Some(x) = value.as_f64().filter(|x| x.is_finite()) {
        if decimals {
            if x.abs() >= 1e8 { format!("{x:.2e}") }
            else { format!("{:.2}",if x.abs()<0.005 {0.0} else {x}) }
        } else { format!("{x}") }
    } else { value.as_str().unwrap_or("·").to_owned() }
}

pub fn graph_height(ui: &Ui) -> f32 { line_height(ui) * 6.0 }
pub fn line_height(ui: &Ui) -> f32 { ui.text_style_height(&egui::TextStyle::Small).max(14.0) + 2.0 }
pub fn extra_height(ui: &Ui, graphs: bool, stats: bool) -> f32 {
    (if graphs { graph_height(ui) } else { 0.0 }) + (if stats { line_height(ui)*4.0 } else { 0.0 })
}

/// Rule separating the header graphs from the statistics rows below them.
pub fn divider(ui: &Ui, rect: Rect, y: f32) {
    ui.painter().hline(rect.x_range(), y - 0.5, egui::Stroke::new(1.0_f32, Color32::from_gray(210)));
}

pub fn labels(ui: &Ui, rect: Rect) {
    let font = egui::TextStyle::Small.resolve(ui.style());
    for (i, label) in ["NCat", "Mode"].iter().enumerate() {
        ui.painter().text(rect.left_top()+egui::vec2(3.0,(i as f32+0.5)*line_height(ui)),
            Align2::LEFT_CENTER,label,font.clone(),Color32::DARK_GRAY);
    }
    for (i, label) in [t("N", "数目"), "Mean", "Std", "Med"].iter().enumerate() {
        ui.painter().text(rect.right_top()+egui::vec2(-3.0,(i as f32+0.5)*line_height(ui)),
            Align2::RIGHT_CENTER,label,font.clone(),Color32::DARK_GRAY);
    }
}

#[derive(Clone, Debug)]
pub enum BarClick {
    Continuous { low: f64, high: f64, is_top: bool },
    Categorical { label: String },
}

pub fn paint(ui: &mut Ui, rect: Rect, col: &Value, graphs: bool, stats: bool) -> Option<BarClick> {
    let continuous = col["kind"] == "continuous";
    let has_selection = col["has_selection"] == true;
    let font = egui::TextStyle::Small.resolve(ui.style());
    let mut top = rect.top();
    let mut clicked_bar = None;
    if graphs {
        let graph = Rect::from_min_size(rect.min, egui::vec2(rect.width(),graph_height(ui))).shrink(2.0);
        if let Some(bars) = col["bars"].as_array().filter(|bars|!bars.is_empty()) {
            let max = bars.iter().filter_map(|b|b["count"].as_u64()).max().unwrap_or(1).max(1) as f32;
            let step = graph.height()/bars.len() as f32;
            for (i, bar) in bars.iter().enumerate() {
                let count = bar["count"].as_u64().unwrap_or(0);
                let sel_count = bar["selected"].as_u64().unwrap_or(0);
                let band = Rect::from_min_size(graph.min+egui::vec2(0.0,i as f32*step),egui::vec2(graph.width(),step));
                let bar_h = (step-1.0).max(1.0);
                let fill = Rect::from_min_size(band.min,egui::vec2(graph.width()*count as f32/max, bar_h));
                ui.painter().rect_filled(fill,0.0,Color32::from_rgb(214,223,221));
                if sel_count > 0 {
                    let sfill = Rect::from_min_size(band.min,egui::vec2(graph.width()*sel_count as f32/max, bar_h));
                    ui.painter().rect_filled(sfill,0.0,Color32::from_rgb(48,128,148));
                }
                let label = if bar["others"].as_u64().unwrap_or(0)>0 {
                    format!("{} {}",bar["others"],t("others","个其他"))
                } else { bar["label"].as_str().unwrap_or("").to_owned() };
                if !continuous {
                    ui.painter().text(band.left_center()+egui::vec2(2.0,0.0),Align2::LEFT_CENTER,&label,font.clone(),Color32::DARK_GRAY);
                }
                let hint = if continuous {
                    if sel_count > 0 {
                        format!("{} – {}: {sel_count} / {count}",number(&bar["low"],false),number(&bar["high"],false))
                    } else {
                        format!("{} – {}: {count}",number(&bar["low"],false),number(&bar["high"],false))
                    }
                } else if sel_count > 0 {
                    format!("{label}: {sel_count} / {count}")
                } else {
                    format!("{label}: {count}")
                };
                let resp = ui.interact(band,ui.id().with(("summary_bar",i)),egui::Sense::click()).on_hover_text(hint);
                if resp.clicked() && bar["others"].as_u64().unwrap_or(0) == 0 {
                    if continuous {
                        if let (Some(lo), Some(hi)) = (bar["low"].as_f64(), bar["high"].as_f64()) {
                            clicked_bar = Some(BarClick::Continuous { low: lo, high: hi, is_top: bar["is_top"] == true });
                        }
                    } else {
                        clicked_bar = Some(BarClick::Categorical { label });
                    }
                }
            }
            if continuous {
                ui.painter().text(graph.right_top(),Align2::RIGHT_TOP,number(&col["max"],true),font.clone(),Color32::DARK_GRAY);
                ui.painter().text(graph.right_bottom(),Align2::RIGHT_BOTTOM,number(&col["min"],true),font.clone(),Color32::DARK_GRAY);
            }
        }
        top += graph_height(ui);
    }
    if stats {
        if graphs { divider(ui, rect, top); }
        let use_sel = has_selection && !col[if continuous { "sel_n" } else { "sel_ncat" }].is_null();
        let fields: &[&str] = if continuous {
            if use_sel { &["sel_n","sel_mean","sel_std","sel_median"] } else { &["n","mean","std","median"] }
        } else if use_sel {
            &["sel_ncat","sel_mode"]
        } else {
            &["ncat","mode"]
        };
        let stat_color = if has_selection { Color32::from_rgb(24, 96, 152) } else { Color32::DARK_GRAY };
        for (i,key) in fields.iter().enumerate() {
            let text = number(&col[*key],continuous && i>0);
            ui.painter().text(egui::pos2(if continuous {rect.right()-4.0} else {rect.left()+4.0},top+(i as f32+0.5)*line_height(ui)),
                if continuous {Align2::RIGHT_CENTER} else {Align2::LEFT_CENTER},text,font.clone(),stat_color);
        }
        let valid_v = if use_sel { &col["sel_n"] } else { &col["n"] };
        let miss_v = if use_sel { &col["sel_missing"] } else { &col["missing"] };
        let tip = if use_sel {
            format!("{} ({}): {} / {}\n{}: {}",
                t("Valid","有效"), t("Selected","已选定"), number(valid_v,false), number(&col["n"],false),
                t("Missing / non-finite","缺失／非有限值"), number(miss_v,false))
        } else {
            format!("{}: {}\n{}: {}",t("Valid","有效"),number(valid_v,false),t("Missing / non-finite","缺失／非有限值"),number(miss_v,false))
        };
        ui.interact(Rect::from_min_max(egui::pos2(rect.left(),top),rect.max),ui.id().with("summary_stats"),egui::Sense::hover())
            .on_hover_text(tip);
    }
    clicked_bar
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::native;
    #[test]
    fn stale_scope_replies_cannot_be_displayed_as_the_current_scope() {
        let mut cache=HeaderSummary::new();
        let first=native!({"table_generation":1,"track_selection":false});
        let second=native!({"table_generation":1,"track_selection":true});
        assert!(cache.request(first.clone()).is_some());
        cache.receive(&first,&first,native!({"table_generation":1,"rows":78}));
        assert!(cache.request(first.clone()).is_none());
        assert!(cache.request(second.clone()).is_some());
        assert_ne!(cache.data_query,second);
        cache.receive(&first,&second,native!({"table_generation":1,"rows":78}));
        assert!(cache.dirty);
        cache.receive(&second,&second,native!({"table_generation":1,"rows":0}));
        assert_eq!(cache.data_query,second);assert_eq!(cache.data["rows"],0);
        assert_eq!(number(&Value::Float(-1e-15),true),"0.00");
    }
}
