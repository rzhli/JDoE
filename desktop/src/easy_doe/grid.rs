//! Spreadsheet views for the guided design and response entry pages.
use super::{CellKey, DataTable, finite};
use crate::i18n::t;
use eframe::egui::{self, Color32, RichText, Ui};
use egui_extras::{Column, TableBuilder};
use std::collections::{BTreeMap, VecDeque};

const ROW: f32 = 25.0;
const HEADER: f32 = 38.0;
const COLUMN: f32 = 105.0;
const GUTTER: f32 = 56.0;
const TEAL: Color32 = Color32::from_rgb(51, 119, 133);

#[derive(Default)]
pub(super) struct State {
    pub y: f32,
    pub pan: bool,
    x: f32,
    pub selected_row: Option<usize>,
    selected_column: Option<usize>,
    goto: Option<bool>,
    goto_number: usize,
    row_target: Option<usize>,
    focused: Option<CellKey>,
}

impl State {
    pub fn go_to_row(&mut self) {
        self.goto = Some(true);
        self.goto_number = 1;
    }
}

pub(super) fn band(ui: &mut Ui, title: &str) {
    let (rect, _) =
        ui.allocate_exact_size(egui::vec2(ui.available_width(), 28.0), egui::Sense::hover());
    ui.painter().rect_filled(rect, 0.0, Color32::from_gray(222));
    ui.painter().rect_stroke(
        rect,
        0.0,
        egui::Stroke::new(1.0_f32, Color32::from_gray(185)),
        egui::StrokeKind::Inside,
    );
    ui.painter().text(
        rect.center(),
        egui::Align2::CENTER_CENTER,
        title,
        egui::TextStyle::Body.resolve(ui.style()),
        Color32::BLACK,
    );
}

fn cell(ui: &Ui, heading: bool, selected: bool, blanks: bool) {
    let rect = ui.max_rect();
    let painter = ui.painter();
    painter.rect_filled(
        rect,
        0.0,
        if selected {
            Color32::from_rgb(226, 239, 242)
        } else if heading {
            Color32::from_gray(247)
        } else {
            Color32::WHITE
        },
    );
    let stroke = egui::Stroke::new(1.0_f32, Color32::from_gray(211));
    painter.hline(rect.x_range(), rect.bottom() - 0.6, stroke);
    painter.vline(rect.right() - 0.6, rect.y_range(), stroke);
    if blanks {
        for i in 1..=(rect.width() / COLUMN).ceil() as usize {
            painter.vline(rect.left() + i as f32 * COLUMN, rect.y_range(), stroke);
        }
    }
}

pub(super) fn sheet(
    ui: &mut Ui,
    id: &str,
    data: &DataTable,
    columns: &[String],
    height: f32,
    state: &mut State,
    edits: Option<(&mut BTreeMap<CellKey, String>, &mut VecDeque<CellKey>)>,
) -> bool {
    let mut edits = edits;
    let mut changed = false;
    let body_height = (height - HEADER - 12.0).max(65.0);
    let count = data.rows.len().max((body_height / ROW).ceil() as usize);
    let selected = state.selected_row;
    let mut focused_visible = false;
    let out = egui::ScrollArea::horizontal()
        .id_salt((id, "horizontal"))
        .horizontal_scroll_offset(state.x)
        .max_height(height)
        .auto_shrink([false, false])
        .show(ui, |ui| {
            ui.spacing_mut().item_spacing = egui::Vec2::ZERO;
            let mut table = TableBuilder::new(ui)
                .id_salt((id, "sheet"))
                .striped(false)
                .resizable(false)
                .auto_shrink([false, false])
                .drag_to_scroll(state.pan)
                .min_scrolled_height(body_height)
                .max_scroll_height(body_height)
                .vertical_scroll_offset(state.y)
                .cell_layout(egui::Layout::left_to_right(egui::Align::Center))
                .column(Column::exact(GUTTER));
            for _ in columns {
                table = table.column(Column::exact(COLUMN).clip(true));
            }
            table = table.column(Column::remainder().at_least(10.0).clip(true));
            if let Some(row) = state.row_target.take() {
                table = table.scroll_to_row(row, Some(egui::Align::Center));
            }
            let output = table
                .header(HEADER, |mut header| {
                    header.col(|ui| {
                        cell(ui, true, false, false);
                        let rect = ui.max_rect();
                        ui.painter().line_segment(
                            [rect.left_top(), rect.right_bottom()],
                            egui::Stroke::new(0.7_f32, Color32::from_gray(215)),
                        );
                        ui.scope_builder(
                            egui::UiBuilder::new().max_rect(egui::Rect::from_min_size(
                                rect.left_bottom() - egui::vec2(0.0, 22.0),
                                egui::vec2(30.0, 22.0),
                            )),
                            |ui| {
                                ui.menu_button(
                                    RichText::new("▼").color(Color32::from_rgb(180, 30, 30)),
                                    |ui| {
                                        if ui.button(t("Go to Row...", "转至行...")).clicked() {
                                            state.goto = Some(true);
                                            state.goto_number = 1;
                                            ui.close();
                                        }
                                    },
                                );
                            },
                        );
                        ui.scope_builder(
                            egui::UiBuilder::new().max_rect(egui::Rect::from_min_size(
                                rect.right_top() - egui::vec2(23.0, 0.0),
                                egui::vec2(23.0, 20.0),
                            )),
                            |ui| {
                                ui.menu_button(
                                    RichText::new("▼").color(Color32::from_rgb(180, 30, 30)),
                                    |ui| {
                                        if ui.button(t("Go to...", "转至...")).clicked() {
                                            state.goto = Some(false);
                                            state.goto_number = 1;
                                            ui.close();
                                        }
                                    },
                                );
                            },
                        );
                        ui.painter().text(
                            rect.left_bottom() + egui::vec2(33.0, -10.0),
                            egui::Align2::CENTER_CENTER,
                            "Σ",
                            egui::FontId::proportional(14.0),
                            Color32::GRAY,
                        );
                    });
                    for (i, name) in columns.iter().enumerate() {
                        header.col(|ui| {
                            cell(ui, true, state.selected_column == Some(i), false);
                            let rect = ui.max_rect();
                            ui.painter().text(
                                rect.center() + egui::vec2(0.0, 6.0),
                                egui::Align2::CENTER_CENTER,
                                name,
                                egui::FontId::proportional(14.0),
                                Color32::BLACK,
                            );
                            if ui
                                .interact(
                                    rect,
                                    ui.id().with((id, "column", i)),
                                    egui::Sense::click(),
                                )
                                .clicked()
                            {
                                state.selected_column = Some(i);
                            }
                        });
                    }
                    header.col(|ui| cell(ui, true, false, true));
                })
                .body(|body| {
                    body.rows(ROW, count, |mut row| {
                        let index = row.index();
                        let real = index < data.rows.len();
                        row.col(|ui| {
                            cell(ui, true, real && selected == Some(index), false);
                            let rect = ui.max_rect();
                            if real {
                                ui.painter().text(
                                    rect.right_center() - egui::vec2(7.0, 0.0),
                                    egui::Align2::RIGHT_CENTER,
                                    (index + 1).to_string(),
                                    egui::FontId::proportional(13.0),
                                    Color32::from_gray(90),
                                );
                                if ui
                                    .interact(
                                        rect,
                                        ui.id().with((id, "row", index)),
                                        egui::Sense::click(),
                                    )
                                    .clicked()
                                {
                                    state.selected_row = Some(index);
                                }
                            }
                        });
                        for name in columns {
                            row.col(|ui| {
                                cell(ui, false, real && selected == Some(index), false);
                                if !real {
                                    return;
                                }
                                let original = data.cell(index, name);
                                if let Some((drafts, commits)) = edits.as_mut() {
                                    let key = (index, name.clone());
                                    let mut value = drafts
                                        .get(&key)
                                        .cloned()
                                        .unwrap_or_else(|| original.into());
                                    let edit = ui.add_sized(
                                        ui.available_size(),
                                        egui::TextEdit::singleline(&mut value)
                                            .id(egui::Id::new((id, "easy_cell", index, name)))
                                            .frame(false)
                                            .interactive(!state.pan)
                                            .margin(egui::vec2(4.0, 0.0))
                                            .horizontal_align(egui::Align::RIGHT)
                                            .hint_text("·"),
                                    );
                                    if edit.has_focus() {
                                        state.focused = Some(key.clone());
                                        focused_visible = true;
                                    }
                                    if edit.changed() {
                                        if value == original {
                                            drafts.remove(&key);
                                        } else {
                                            drafts.insert(key.clone(), value);
                                        }
                                        changed = true;
                                    }
                                    if (edit.has_focus() || edit.lost_focus())
                                        && ui.input(|i| i.key_pressed(egui::Key::Escape)) {
                                        drafts.remove(&key);
                                        commits.retain(|queued| queued != &key);
                                        edit.surrender_focus();
                                        changed = true;
                                    }
                                    if drafts.contains_key(&key) {
                                        ui.painter().hline(
                                            edit.rect.x_range(),
                                            edit.rect.bottom(),
                                            egui::Stroke::new(
                                                1.0_f32,
                                                Color32::from_rgb(175, 120, 45),
                                            ),
                                        );
                                        if (edit.lost_focus()
                                            || edit.has_focus()
                                                && ui.input(|i| i.key_pressed(egui::Key::Enter)))
                                            && !commits.contains(&key)
                                        {
                                            commits.push_back(key);
                                        }
                                    }
                                } else {
                                    let value = finite(original)
                                        .map(|n| n.to_string())
                                        .unwrap_or_else(|| original.into());
                                    ui.painter().text(
                                        ui.max_rect().right_center() - egui::vec2(6.0, 0.0),
                                        egui::Align2::RIGHT_CENTER,
                                        value,
                                        egui::FontId::proportional(14.0),
                                        Color32::BLACK,
                                    );
                                }
                            });
                        }
                        row.col(|ui| cell(ui, false, false, true));
                    });
                });
            state.y = output.state.offset.y;
        });
    state.x = out.state.offset.x;
    ui.painter().line_segment(
        [out.inner_rect.left_top(), out.inner_rect.right_top()],
        egui::Stroke::new(2.0_f32, TEAL),
    );
    if !focused_visible {
        if let (Some(key), Some((drafts, commits))) = (state.focused.take(), edits.as_mut()) {
            if drafts.contains_key(&key) && !commits.contains(&key) {
                commits.push_back(key);
            }
        }
    }
    if let Some(rows) = state.goto {
        let mut open = true;
        let mut go = false;
        let max = if rows { data.rows.len() } else { columns.len() };
        egui::Window::new(if rows {
            t("Go to Row", "转至行")
        } else {
            t("Go to Column", "转至列")
        })
        .id(egui::Id::new((id, "goto")))
        .open(&mut open)
        .collapsible(false)
        .resizable(false)
        .show(ui.ctx(), |ui| {
            ui.horizontal(|ui| {
                ui.label(if rows {
                    t("Row Number", "行号")
                } else {
                    t("Column Number", "列号")
                });
                ui.add(egui::DragValue::new(&mut state.goto_number).range(1..=max.max(1)));
            });
            if !rows {
                for (i, name) in columns.iter().enumerate() {
                    ui.selectable_value(&mut state.goto_number, i + 1, name);
                }
            }
            go = ui
                .add_enabled(max > 0, egui::Button::new(t("Go", "转至")))
                .clicked();
        });
        if go {
            let index = state
                .goto_number
                .saturating_sub(1)
                .min(max.saturating_sub(1));
            if rows {
                state.row_target = Some(index);
                state.selected_row = Some(index);
            } else {
                state.x = index as f32 * COLUMN;
                state.selected_column = Some(index);
            }
            open = false;
            ui.ctx().request_repaint();
        }
        if !open {
            state.goto = None;
        }
    }
    changed
}
