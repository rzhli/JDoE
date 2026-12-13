//! Formula editing follows the recording's functions / columns / expression panes.
//! Expressions are editable text; the catalog comes from the actual evaluator.
use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;
use std::ops::Range;

pub struct FormulaEditor {
    pub generation: u64,
    pub column: String,
    pub name: String,
    pub formula: String,
    pub data_type: String,
    pub modeling_type: String,
    pub seed: u32,
    pub source: Value,
    pub preview: Value,
    pub pending: bool,
    pub error: String,
    search: String,
    column_search: String,
    selection: Range<usize>,
    selected_reference: String,
    focus_editor: bool,
    close_after_apply: bool,
    applied: bool,
}

fn group_label(group: &str) -> &str {
    match group {
        "Arithmetic" => t("Arithmetic", "算术"),
        "Mathematical" => t("Mathematical", "数学"),
        "Conditional" => t("Conditional", "条件"),
        "Statistics" => t("Statistics", "统计"),
        "Column" => t("Column", "列"),
        "Row" => t("Row", "行"),
        "Missing" => t("Missing Values", "缺失值"),
        "Character" => t("Character", "字符"),
        "Random" => t("Random", "随机"),
        "Probability" => t("Probability", "概率"),
        "Iteration" => t("Iteration", "迭代"),
        _ => group,
    }
}

fn replace_chars(text: &mut String, range: Range<usize>, insertion: &str) -> Range<usize> {
    let len = text.chars().count();
    let start = range.start.min(len);
    let end = range.end.max(start).min(len);
    let byte = |index| {
        text.char_indices()
            .nth(index)
            .map_or(text.len(), |(i, _)| i)
    };
    let bytes = byte(start)..byte(end);
    text.replace_range(bytes, insertion);
    let cursor = start + insertion.chars().count();
    cursor..cursor
}

impl FormulaEditor {
    pub fn new(snapshot: &Snapshot, column: Option<&str>) -> Self {
        Self {
            generation: snapshot.table_generation,
            column: column.unwrap_or("").into(),
            name: column.unwrap_or("").into(),
            formula: String::new(),
            data_type: "Numeric".into(),
            modeling_type: "Continuous".into(),
            seed: 1,
            source: Value::Null,
            preview: Value::Null,
            pending: true,
            error: String::new(),
            search: String::new(),
            column_search: String::new(),
            selection: 0..0,
            selected_reference: String::new(),
            focus_editor: false,
            close_after_apply: false,
            applied: false,
        }
    }

    pub fn source_request(&self) -> Value {
        native!({"op":"formula_source", "table_generation":self.generation, "column":self.column})
    }

    pub fn receive_source(&mut self, data: &Value) -> bool {
        if data["table_generation"].as_u64() != Some(self.generation)
            || data["column"] != self.column
        {
            return false;
        }
        for (target, key) in [
            (&mut self.name, "name"),
            (&mut self.formula, "formula"),
            (&mut self.data_type, "data_type"),
            (&mut self.modeling_type, "modeling_type"),
        ] {
            *target = data[key].as_str().unwrap_or("").into();
        }
        self.source = data.clone();
        self.pending = false;
        self.error.clear();
        self.selection = self.formula.chars().count()..self.formula.chars().count();
        self.selected_reference = data["columns"]
            .as_array()
            .into_iter()
            .flatten()
            .find(|col| col["type"] == "Numeric" && col["name"] != self.column)
            .or_else(|| {
                data["columns"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .find(|col| col["name"] != self.column)
            })
            .and_then(|col| col["reference"].as_str())
            .unwrap_or(".")
            .into();
        self.focus_editor = true;
        true
    }

    pub fn request(&mut self, apply: bool) -> Value {
        self.pending = true;
        self.error.clear();
        self.applied = false;
        native!({"op":if apply {"formula_apply"} else {"formula_preview"},
            "table_generation":self.generation,"column":self.column,"name":self.name.trim(),
            "formula":self.formula,"data_type":self.data_type,"modeling_type":self.modeling_type,"seed":self.seed})
    }

    /// Return true only when a successful OK request should close the editor.
    pub fn receive(&mut self, data: &Value) -> bool {
        if data["table_generation"].as_u64() != Some(self.generation)
            || data["column"] != self.column
            || data["formula"] != self.formula
            || data["name"] != self.name.trim()
            || data["data_type"] != self.data_type
            || data["modeling_type"] != self.modeling_type
        {
            return false;
        }
        self.pending = false;
        self.error.clear();
        self.preview = data.clone();
        self.applied = data["applied"] == true;
        if self.applied {
            self.column = self.name.trim().into();
            self.name = self.column.clone();
        }
        self.applied && self.close_after_apply
    }

    pub fn fail(&mut self, error: &str) {
        self.pending = false;
        self.close_after_apply = false;
        self.error = error.into();
    }

    fn changed(&mut self) {
        self.preview = Value::Null;
        self.error.clear();
        self.applied = false;
    }

    fn insert(&mut self, template: &str) {
        let selected: String = self
            .formula
            .chars()
            .skip(self.selection.start)
            .take(self.selection.end.saturating_sub(self.selection.start))
            .collect();
        let value = if selected.is_empty() {
            self.selected_reference.as_str()
        } else {
            selected.as_str()
        };
        let expression = template.replace("«x»", if value.is_empty() { "." } else { value });
        self.selection = replace_chars(&mut self.formula, self.selection.clone(), &expression);
        self.focus_editor = true;
        self.changed();
    }

    pub fn show(
        &mut self,
        ctx: &egui::Context,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        let mut open = true;
        let mut close = false;
        let mut action = None;
        let stale = snapshot.table_generation != self.generation;
        egui::Window::new(t("Formula Editor", "公式编辑器"))
            .id(egui::Id::new("formula_editor")).open(&mut open)
            .default_size([1100.0, 700.0]).min_size([680.0, 500.0]).resizable(true)
            .show(ctx, |ui| {
                ui.add_enabled_ui(!busy && !self.pending && !stale && !self.source.is_null(), |ui| {
                    let mut changed = false;
                    ui.horizontal_wrapped(|ui| {
                        ui.label(t("Column", "列"));
                        changed |= ui.add_enabled(self.column.is_empty(), egui::TextEdit::singleline(&mut self.name).desired_width(180.0)).changed();
                        let old_kind = self.data_type.clone();
                        egui::ComboBox::from_id_salt("formula_type").selected_text(if self.data_type == "Numeric" {t("Numeric","数值")} else {t("Character","字符")})
                            .show_ui(ui, |ui| {
                                ui.selectable_value(&mut self.data_type,"Numeric".into(),t("Numeric","数值"));
                                ui.selectable_value(&mut self.data_type,"Character".into(),t("Character","字符"));
                            });
                        if old_kind != self.data_type {
                            self.modeling_type = if self.data_type == "Character" {"Nominal"} else {"Continuous"}.into(); changed = true;
                        }
                        let old_model = self.modeling_type.clone();
                        egui::ComboBox::from_id_salt("formula_modeling").selected_text(match self.modeling_type.as_str() {
                            "Continuous"=>t("Continuous","连续"), "Ordinal"=>t("Ordinal","有序"), _=>t("Nominal","名义")})
                            .show_ui(ui, |ui| {
                                if self.data_type == "Numeric" { ui.selectable_value(&mut self.modeling_type,"Continuous".into(),t("Continuous","连续")); }
                                ui.selectable_value(&mut self.modeling_type,"Nominal".into(),t("Nominal","名义"));
                                ui.selectable_value(&mut self.modeling_type,"Ordinal".into(),t("Ordinal","有序"));
                            });
                        changed |= old_model != self.modeling_type;
                    });
                    if changed { self.changed(); }
                    ui.separator();
                    let height = (ui.available_height() - 115.0).clamp(270.0, 480.0);
                    let width = ui.available_width();
                    let catalog = self.source["catalog"].as_array().cloned().unwrap_or_default();
                    let columns = self.source["columns"].as_array().cloned().unwrap_or_default();
                    ui.horizontal_top(|ui| {
                        ui.allocate_ui_with_layout(egui::vec2(width * 0.25, height),egui::Layout::top_down(egui::Align::Min),|ui| {
                            ui.strong(t("Functions", "函数"));
                            ui.add(egui::TextEdit::singleline(&mut self.search).hint_text(t("Search functions", "搜索函数")).desired_width(f32::INFINITY));
                            let query = self.search.to_lowercase();
                            egui::ScrollArea::vertical().id_salt("formula_functions").max_height(height - 48.0).show(ui, |ui| {
                                for group in ["Arithmetic","Mathematical","Conditional","Statistics","Column","Row","Missing","Character","Random","Probability","Iteration"] {
                                    let matches: Vec<_> = catalog.iter().filter(|entry| entry["group"] == group &&
                                        (query.is_empty() || entry["name"].as_str().unwrap_or("").to_lowercase().contains(&query)
                                            || group_label(group).to_lowercase().contains(&query))).collect();
                                    if matches.is_empty() { continue; }
                                    egui::CollapsingHeader::new(group_label(group)).id_salt(("formula_group", group, !query.is_empty()))
                                        .default_open(!query.is_empty() || group == "Mathematical" || group == "Arithmetic")
                                        .show(ui, |ui| {
                                            for entry in matches {
                                                if ui.selectable_label(false, entry["name"].as_str().unwrap_or(""))
                                                    .on_hover_text(entry["help"].as_str().unwrap_or("")).clicked() {
                                                    self.insert(entry["template"].as_str().unwrap_or(""));
                                                }
                                            }
                                        });
                                }
                            });
                        });
                        let (divider, _) = ui.allocate_exact_size(egui::vec2(8.0,height),egui::Sense::hover());
                        ui.painter().vline(divider.center().x,divider.y_range(),ui.visuals().widgets.noninteractive.bg_stroke);
                        ui.allocate_ui_with_layout(egui::vec2(width * 0.19, height),egui::Layout::top_down(egui::Align::Min),|ui| {
                            ui.strong(t("Columns", "列"));
                            ui.add(egui::TextEdit::singleline(&mut self.column_search).hint_text(t("Search columns", "搜索列")).desired_width(f32::INFINITY));
                            let query = self.column_search.to_lowercase();
                            egui::ScrollArea::vertical().id_salt("formula_columns").max_height(height - 48.0).show(ui, |ui| {
                                for col in &columns {
                                    let name = col["name"].as_str().unwrap_or("");
                                    if !name.to_lowercase().contains(&query) { continue; }
                                    let reference = col["reference"].as_str().unwrap_or("");
                                    if ui.add_enabled(name != self.column, egui::Button::new(name).frame(false))
                                        .on_hover_text(reference).clicked() {
                                        self.selected_reference = reference.into(); self.insert(reference);
                                    }
                                }
                            });
                        });
                        let (divider, _) = ui.allocate_exact_size(egui::vec2(8.0,height),egui::Sense::hover());
                        ui.painter().vline(divider.center().x,divider.y_range(),ui.visuals().widgets.noninteractive.bg_stroke);
                        ui.vertical(|ui| {
                            ui.set_min_width((width * 0.5).max(220.0));
                            ui.strong(t("Expression", "表达式"));
                            ui.horizontal_wrapped(|ui| {
                                for (label, template) in [("+","(«x» + 1)"),("−","(«x» - 1)"),("×","(«x» * 1)"),("÷","(«x» / 1)"),
                                    ("^","(«x» ^ 2)"),("√","Sqrt(«x»)"),("( )","(«x»)"),("π","Pi()"),(".",".")] {
                                    if ui.button(label).clicked() { self.insert(template); }
                                }
                            });
                            let id = ui.id().with("formula_expression");
                            if self.focus_editor {
                                let mut state = egui::TextEdit::load_state(ctx,id).unwrap_or_default();
                                state.cursor.set_char_range(Some(egui::text::CCursorRange::two(
                                    egui::text::CCursor::new(self.selection.start),egui::text::CCursor::new(self.selection.end))));
                                state.store(ctx,id); ctx.memory_mut(|m|m.request_focus(id)); self.focus_editor = false;
                            }
                            let output = egui::TextEdit::multiline(&mut self.formula).id(id)
                                .code_editor().desired_rows(8).desired_width(f32::INFINITY)
                                .hint_text(t("Example: Log(:x) + :y", "示例：Log(:x) + :y")).show(ui);
                            if let Some(range) = output.cursor_range { self.selection = range.as_sorted_char_range(); }
                            if output.response.changed() { self.changed(); }
                            ui.weak(t("Select text before inserting a function to wrap the selection.","选中表达式后插入函数，可将该表达式作为参数。"));
                            ui.horizontal(|ui| {
                                ui.label(t("Random seed", "随机种子"));
                                if ui.add(egui::DragValue::new(&mut self.seed).range(0..=i32::MAX as u32)).changed() { self.changed(); }
                            });
                            ui.weak(t("Preview and Apply use the same seed. Recalculation draws new random values.",
                                "预览与应用使用相同种子；重新计算时生成新的随机值。"));
                            if !self.preview.is_null() {
                                ui.separator();
                                ui.strong(t("Preview", "预览"));
                                ui.label(format!("{}: {}  ·  {}: {}",t("Rows","行数"),self.preview["rows"],t("Missing","缺失"),self.preview["missing"]));
                                egui::ScrollArea::vertical().id_salt("formula_preview").max_height((height - 310.0).max(80.0)).show(ui,|ui| {
                                    egui::Grid::new("formula_preview_values").striped(true).show(ui, |ui| {
                                        for row in self.preview["preview"].as_array().into_iter().flatten() {
                                            ui.label(row["row"].to_string());
                                            ui.label(crate::table_statistics::number(&row["value"],false));ui.end_row();
                                        }
                                    });
                                });
                            }
                        });
                    });
                    ui.separator();
                    ui.horizontal(|ui| {
                        let valid = !self.name.trim().is_empty() && !self.formula.trim().is_empty();
                        if ui.add_enabled(valid,egui::Button::new(t("Preview","预览"))).clicked() {
                            self.close_after_apply = false; action = Some(false);
                        }
                        if ui.add_enabled(valid,egui::Button::new(t("Apply","应用"))).clicked() {
                            self.close_after_apply = false; action = Some(true);
                        }
                        if ui.add_enabled(valid,egui::Button::new(t("OK","确定"))).clicked() {
                            self.close_after_apply = true; action = Some(true);
                        }
                        if ui.button(t("Cancel","取消")).clicked() { close = true; }
                        if self.applied { ui.label(t("Formula saved.","公式已保存。")); }
                    });
                });
                if stale { ui.colored_label(egui::Color32::DARK_RED,t("The source table has changed. Reopen the Formula Editor.","源数据表已更换，请重新打开公式编辑器。")); }
                if self.source["suppressed"] == true {
                    ui.label(t("Formula evaluation is suppressed. Apply saves the formula; use Rerun Formulas to update cells.",
                        "当前已禁止公式计算。应用会保存公式；使用“重新计算公式”更新单元格。"));
                }
                if self.pending { ui.label(t("Calculating…","正在计算…")); }
                if !self.error.is_empty() { ui.colored_label(egui::Color32::DARK_RED,&self.error); }
            });
        (action.map(|apply| self.request(apply)), open && !close)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unicode_insertion_wraps_selection_and_keeps_valid_character_offsets() {
        let mut text = "Log(:温度) + 1".to_string();
        let range = replace_chars(&mut text, 4..7, ":Name( \"细胞 数\" )");
        assert_eq!(text, "Log(:Name( \"细胞 数\" )) + 1");
        assert_eq!(range.start, 19); // 4-character prefix + 15 inserted characters
        let mut editor = FormulaEditor::new(&Snapshot::default(), None);
        editor.formula = ":温度 + :时间".into();
        editor.selection = 0..3;
        editor.insert("Log(«x»)");
        assert_eq!(editor.formula, "Log(:温度) + :时间");
    }

    #[test]
    fn stale_replies_do_not_install_preview_or_replace_the_editor() {
        let snapshot = Snapshot {
            table_generation: 7,
            ..Default::default()
        };
        let mut editor = FormulaEditor::new(&snapshot, None);
        let source = native!({"table_generation":7,"column":"","name":"Result","formula":"",
            "data_type":"Numeric","modeling_type":"Continuous","columns":[],"catalog":[]});
        assert!(editor.receive_source(&source));
        editor.formula = "Row()".into();
        let mut request = editor.request(false);
        assert_eq!(request["formula"], "Row()");
        request["formula"] = native!("N Row()");
        assert!(!editor.receive(&request));
        assert!(editor.preview.is_null());
        request["formula"] = native!("Row()");
        request["applied"] = native!(true);
        editor.close_after_apply = true;
        assert!(editor.receive(&request));
        assert_eq!(editor.column, "Result");
        assert!(!editor.pending);
    }
}
