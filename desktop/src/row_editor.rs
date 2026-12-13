use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;

pub struct RowEditor {
    pub generation: u64,
    pub row: usize,
    pub values: Vec<String>,
    original: Vec<String>,
    selected_rows: Vec<usize>,
    pub loading: bool,
    pub closing: bool,
    pub error: String,
    jump: usize,
}
impl RowEditor {
    pub fn new(snapshot: &Snapshot, row: usize) -> Self {
        Self {
            generation: snapshot.table_generation,
            row,
            values: vec![],
            original: vec![],
            selected_rows: vec![],
            loading: true,
            closing: false,
            error: String::new(),
            jump: row,
        }
    }
    pub fn read_request(&self) -> Value {
        native!({"op":"row_editor","action":"read","row":self.row,"table_generation":self.generation})
    }
    pub fn receive(&mut self, data: &Value) {
        if data["table_generation"].as_u64() != Some(self.generation) {
            return;
        }
        self.row = data["row"].as_u64().unwrap_or(self.row as u64) as usize;
        self.jump = self.row;
        self.values = data["cells"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|v| v.as_str().unwrap_or("").to_owned())
            .collect();
        self.original = self.values.clone();
        self.selected_rows = data["selected_rows"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_u64().map(|v| v as usize))
            .collect();
        self.loading = false;
        self.error.clear();
    }
    pub fn fail(&mut self, error: &str) {
        self.loading = false;
        self.closing = false;
        self.error = error.into();
    }
    pub fn dirty(&self) -> bool {
        self.values != self.original
    }
    fn request(&mut self, snapshot: &Snapshot, target: usize, add: bool) -> Value {
        let changes = snapshot
            .columns
            .iter()
            .zip(self.values.iter().zip(&self.original))
            .filter(|(_, (value, before))| value != before)
            .map(
                |(col, (value, before))| native!({"column":col.name,"value":value,"before":before}),
            )
            .collect::<Vec<_>>();
        self.loading = true;
        native!({"op":"row_editor","table_generation":self.generation,"row":self.row,"target":target,
            "action":if add {"add"} else if changes.is_empty() {"read"} else {"save"},"changes":changes})
    }
    pub fn show(
        &mut self,
        ctx: &egui::Context,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        let mut open = true;
        let mut target = None;
        let mut add = false;
        let mut apply = false;
        let mut discard = false;
        let enabled = !busy && !self.loading;
        egui::Window::new(format!(
            "{} — {}",
            snapshot.title,
            t("Row Editor", "行编辑器")
        ))
        .id(egui::Id::new("row_editor"))
        .open(&mut open)
        .default_size([550.0, 580.0])
        .default_pos(ctx.viewport_rect().center() - egui::vec2(275.0, 290.0))
        .resizable(true)
        .show(ctx, |ui| {
            ui.add_enabled_ui(enabled, |ui| {
                ui.horizontal(|ui| {
                    for (label, hint, row) in [
                        ("|◀", t("First Row", "第一行"), Some(1)),
                        (
                            "◀",
                            t("Previous Row", "上一行"),
                            self.row.checked_sub(1).filter(|r| *r > 0),
                        ),
                        (
                            "◀S",
                            t("Previous Selected Row", "上一个选定行"),
                            self.selected_rows
                                .iter()
                                .copied()
                                .filter(|r| *r < self.row)
                                .next_back(),
                        ),
                        (
                            "S▶",
                            t("Next Selected Row", "下一个选定行"),
                            self.selected_rows.iter().copied().find(|r| *r > self.row),
                        ),
                        (
                            "▶",
                            t("Next Row", "下一行"),
                            (self.row < snapshot.page.total).then_some(self.row + 1),
                        ),
                        ("▶|", t("Last Row", "最后一行"), Some(snapshot.page.total)),
                    ] {
                        if ui
                            .add_enabled(row.is_some(), egui::Button::new(label))
                            .on_hover_text(hint)
                            .clicked()
                        {
                            target = row;
                        }
                    }
                    if ui
                        .button("+")
                        .on_hover_text(t("Add Row", "添加行"))
                        .clicked()
                    {
                        add = true;
                    }
                    ui.label(t("Row:", "行："));
                    let response = ui.add(
                        egui::DragValue::new(&mut self.jump)
                            .range(1..=snapshot.page.total.max(1))
                            .speed(1.0),
                    );
                    if response.changed() && !response.has_focus()
                        || response.lost_focus() && self.jump != self.row
                    {
                        target = Some(self.jump);
                    }
                    if ui.small_button(t("Go", "转到")).clicked() {
                        target = Some(self.jump);
                    }
                });
                ui.separator();
                egui::ScrollArea::vertical()
                    .id_salt("row_editor_fields")
                    .max_height(470.0)
                    .show(ui, |ui| {
                        egui::Grid::new("row_editor_grid")
                            .spacing([8.0, 2.0])
                            .show(ui, |ui| {
                                for (i, col) in snapshot.columns.iter().enumerate() {
                                    ui.label(&col.name);
                                    if let Some(value) = self.values.get_mut(i) {
                                        let response = ui
                                            .add_enabled_ui(col.editable, |ui| {
                                                ui.add_sized(
                                                    [240.0, 21.0],
                                                    egui::TextEdit::singleline(value)
                                                        .id(egui::Id::new(("row_editor_value", i)))
                                                        .desired_width(240.0),
                                                )
                                            })
                                            .inner;
                                        if response.lost_focus() {
                                            apply = true;
                                        }
                                    } else {
                                        ui.add_sized([240.0, 21.0], egui::Label::new("…"));
                                    }
                                    ui.end_row();
                                }
                            });
                    });
                ui.horizontal(|ui| {
                    if ui
                        .add_enabled(self.dirty(), egui::Button::new(t("Apply", "应用")))
                        .clicked()
                    {
                        apply = true;
                    }
                    if ui
                        .add_enabled(
                            self.dirty(),
                            egui::Button::new(t("Revert Draft", "还原未提交修改")),
                        )
                        .clicked()
                    {
                        discard = true;
                    }
                });
            });
            // Always reserve a line so asynchronous status never moves fields.
            ui.add(
                egui::Label::new(if !self.error.is_empty() {
                    self.error.as_str()
                } else if self.loading {
                    t("Loading row…", "正在读取行…")
                } else {
                    " "
                })
                .truncate(),
            )
            .on_hover_text(&self.error);
        });
        if discard {
            self.values = self.original.clone();
            self.error.clear();
            apply = false;
        }
        if !open && !enabled {
            open = true;
        }
        if enabled && (!open || target.is_some() || add || apply) {
            if self.dirty() || target.is_some() || add {
                self.closing = !open;
                return (
                    Some(self.request(snapshot, target.unwrap_or(self.row), add)),
                    true,
                );
            }
        }
        (None, open)
    }
}
