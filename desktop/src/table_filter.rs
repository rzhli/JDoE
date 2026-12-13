use crate::{
    i18n::t,
    model::{Page, Snapshot},
    native,
    payload::{FromValue, Value},
};
use eframe::egui;

#[derive(Default)]
pub struct Term {
    pub column: String,
    pub values: Vec<String>,
    search: String,
}

pub struct TableFilter {
    pub generation: u64,
    pub terms: Vec<Term>,
    pub page: Option<Page>,
    pub row_ids: Vec<usize>,
    groups: Vec<Value>,
    pub refresh: bool,
    pub offset: usize,
    pub join: String,
    pub invert: bool,
    pub name: String,
    pub saving: bool,
    pub error: String,
}
impl TableFilter {
    pub fn new(snapshot: &Snapshot, column: &str) -> Self {
        let mut view = Self {
            generation: snapshot.table_generation,
            terms: vec![],
            page: None,
            row_ids: vec![],
            groups: vec![],
            refresh: true,
            offset: 0,
            join: "and".into(),
            invert: false,
            name: t("Filter View", "过滤器视图").into(),
            saving: false,
            error: String::new(),
        };
        view.add(column);
        view
    }
    pub fn add(&mut self, column: &str) {
        if !column.is_empty() && !self.terms.iter().any(|c| c.column == column) {
            self.terms.push(Term {
                column: column.into(),
                ..Default::default()
            });
            self.changed();
        }
    }
    pub fn restore(snapshot: &Snapshot, saved: &Value) -> Self {
        let mut view = Self::new(snapshot, "");
        view.name = saved["name"].as_str().unwrap_or("").into();
        view.join = saved["join"].as_str().unwrap_or("and").into();
        view.invert = saved["invert"] == true;
        for term in saved["terms"].as_array().into_iter().flatten() {
            let name = term["column"].as_str().unwrap_or("");
            if snapshot.columns.iter().any(|c| c.name == name) {
                view.add(name);
                view.terms.last_mut().unwrap().values = term["values"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect();
            }
        }
        view
    }
    fn changed(&mut self) {
        self.refresh = true;
        self.offset = 0;
    }
    pub fn request(&mut self, save: bool) -> Value {
        self.refresh = false;
        native!({"op":if save {"table_filter_save"} else {"table_filter"}, "table_generation":self.generation,
            "terms":self.terms.iter().map(|term| native!({"column":term.column,"values":term.values,"search":term.search})).collect::<Vec<_>>(),
            "join":self.join,"invert":self.invert,"name":self.name,"offset":self.offset,"limit":100})
    }
    pub fn receive(&mut self, data: &Value) {
        if data["table_generation"].as_u64() != Some(self.generation) {
            return;
        }
        match Page::from_value(data["page"].clone()) {
            Ok(page) => {
                self.offset = page.offset;
                self.row_ids = data["row_ids"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_u64().map(|v| v as usize))
                    .collect();
                self.page = Some(page);
                self.groups = data["groups"].as_array().cloned().unwrap_or_default();
                self.error.clear();
            }
            Err(error) => self.error = error,
        }
    }
    pub fn header(&mut self, ui: &mut egui::Ui, busy: bool) -> (bool, bool) {
        let mut close = false;
        let mut save = false;
        ui.horizontal(|ui| {
            ui.label(t("Temporary Filter View", "临时过滤器视图"));
            if let Some(page) = &self.page {
                ui.weak(format!("{}: {}", t("Visible rows", "可见行"), page.total));
            }
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                close = ui
                    .add_enabled(!busy, egui::Button::new("×"))
                    .on_hover_text(t("Close Filter View", "关闭过滤视图"))
                    .clicked();
                if ui
                    .add_enabled(!busy, egui::Button::new(t("Save View", "保存视图")))
                    .clicked()
                {
                    self.saving = !self.saving;
                }
                if self.saving {
                    if ui
                        .add_enabled(
                            !busy && !self.name.trim().is_empty(),
                            egui::Button::new(t("Save", "保存")),
                        )
                        .clicked()
                    {
                        save = true;
                        self.saving = false;
                    }
                    ui.add(egui::TextEdit::singleline(&mut self.name).desired_width(150.0));
                }
            });
        });
        (close, save)
    }
    pub fn show(&mut self, ui: &mut egui::Ui, snapshot: &Snapshot, busy: bool) -> Option<Value> {
        ui.label(t("Table Filter", "表过滤器"));
        ui.separator();
        let mut changed = false;
        ui.add_enabled_ui(!busy, |ui| {
            ui.horizontal(|ui| {
                if ui.button(t("Clear", "清除")).clicked() {
                    for term in &mut self.terms {
                        term.values.clear();
                    }
                    self.invert = false;
                    changed = true;
                }
                changed |= ui
                    .checkbox(&mut self.invert, t("Inverse", "反转"))
                    .changed();
            });
            let mut remove = None;
            egui::ScrollArea::vertical()
                .id_salt("table_filter_levels")
                .max_height((ui.available_height() - 90.0).max(100.0))
                .show(ui, |ui| {
                    for (i, term) in self.terms.iter_mut().enumerate() {
                        ui.push_id(&term.column, |ui| {
                            let group = self
                                .groups
                                .iter()
                                .find(|v| v["column"] == term.column.as_str());
                            ui.group(|ui| {
                                ui.set_min_width(ui.available_width());
                                ui.horizontal(|ui| {
                                    ui.strong(format!(
                                        "{} ({})",
                                        term.column,
                                        group.and_then(|g| g["count"].as_u64()).unwrap_or(0)
                                    ));
                                    if ui.small_button("×").clicked() {
                                        remove = Some(i);
                                    }
                                });
                                if group.is_some_and(|g| g["count"].as_u64().unwrap_or(0) > 16) {
                                    changed |= ui
                                        .add(
                                            egui::TextEdit::singleline(&mut term.search)
                                                .hint_text(t("Find levels", "搜索水平"))
                                                .desired_width(ui.available_width()),
                                        )
                                        .changed();
                                }
                                let max_count = group
                                    .into_iter()
                                    .flat_map(|g| g["levels"].as_array().into_iter().flatten())
                                    .filter_map(|v| v["count"].as_u64())
                                    .max()
                                    .unwrap_or(1)
                                    .max(1) as f32;
                                for level in group
                                    .into_iter()
                                    .flat_map(|g| g["levels"].as_array().into_iter().flatten())
                                {
                                    let key = level["key"].as_str().unwrap_or("");
                                    let raw = level["label"].as_str().unwrap_or("");
                                    let label = if level["missing"] == true {
                                        t("(Missing)", "（缺失）")
                                    } else if raw.is_empty() {
                                        t("(Empty)", "（空字符串）")
                                    } else {
                                        raw
                                    };
                                    let count = level["count"].as_u64().unwrap_or(0);
                                    let selected = term.values.iter().any(|v| v == key);
                                    let (rect, response) = ui.allocate_exact_size(
                                        egui::vec2(ui.available_width(), 21.0),
                                        egui::Sense::click(),
                                    );
                                    let bar = egui::Rect::from_min_size(
                                        rect.min,
                                        egui::vec2(
                                            (rect.width() - 30.0) * count as f32 / max_count,
                                            rect.height(),
                                        ),
                                    );
                                    ui.painter().rect_filled(
                                        bar,
                                        0.0,
                                        if selected {
                                            egui::Color32::from_rgb(150, 198, 210)
                                        } else {
                                            egui::Color32::from_gray(218)
                                        },
                                    );
                                    ui.painter()
                                        .with_clip_rect(rect.shrink2(egui::vec2(2.0, 0.0)))
                                        .text(
                                            rect.left_center() + egui::vec2(2.0, 0.0),
                                            egui::Align2::LEFT_CENTER,
                                            label,
                                            egui::TextStyle::Body.resolve(ui.style()),
                                            egui::Color32::BLACK,
                                        );
                                    ui.painter().text(
                                        rect.right_center(),
                                        egui::Align2::RIGHT_CENTER,
                                        count.to_string(),
                                        egui::TextStyle::Body.resolve(ui.style()),
                                        egui::Color32::BLACK,
                                    );
                                    if response.on_hover_text(label).clicked() {
                                        if selected {
                                            term.values.retain(|v| v != key);
                                        } else {
                                            term.values.push(key.into());
                                        }
                                        changed = true;
                                    }
                                }
                                if group.is_some_and(|g| g["truncated"] == true) {
                                    ui.weak(t(
                                        "First 1000 levels; use search.",
                                        "显示前 1000 个水平，可搜索。",
                                    ));
                                }
                            });
                        });
                    }
                });
            if let Some(i) = remove {
                self.terms.remove(i);
                changed = true;
            }
            ui.horizontal(|ui| {
                changed |= ui
                    .selectable_value(&mut self.join, "and".into(), t("AND", "与"))
                    .changed();
                changed |= ui
                    .selectable_value(&mut self.join, "or".into(), t("OR", "或"))
                    .changed();
                ui.menu_button(t("Add", "添加"), |ui| {
                    for col in &snapshot.columns {
                        if !self.terms.iter().any(|term| term.column == col.name)
                            && ui.button(&col.name).clicked()
                        {
                            self.add(&col.name);
                            changed = true;
                            ui.close();
                        }
                    }
                });
            });
        });
        if !self.error.is_empty() {
            ui.colored_label(egui::Color32::DARK_RED, &self.error);
        }
        if changed {
            self.changed();
        }
        if self.refresh && !busy {
            Some(self.request(false))
        } else {
            None
        }
    }
}

pub fn funnel(ui: &mut egui::Ui, rect: egui::Rect, active: bool) -> egui::Response {
    let response = ui.interact(
        rect,
        ui.id().with("column_filter_funnel"),
        egui::Sense::click(),
    );
    let p = rect.center();
    let color = if active {
        egui::Color32::from_rgb(20, 95, 112)
    } else {
        egui::Color32::DARK_GRAY
    };
    ui.painter().add(egui::Shape::convex_polygon(
        vec![
            p + egui::vec2(-5.0, -4.0),
            p + egui::vec2(5.0, -4.0),
            p + egui::vec2(1.0, 1.0),
            p + egui::vec2(1.0, 5.0),
            p + egui::vec2(-1.0, 4.0),
            p + egui::vec2(-1.0, 1.0),
        ],
        color,
        egui::Stroke::NONE,
    ));
    response.on_hover_text(t("Filter this column", "过滤此列"))
}
