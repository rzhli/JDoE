use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;

pub struct RowFilter {
    generation: u64,
    pub column: String,
    pub comparison: String,
    pub value: String,
    pub result: Option<Value>,
    result_condition: Option<Value>,
}

impl RowFilter {
    pub fn new(snapshot: &Snapshot, selected: &str) -> Self {
        Self {
            generation: snapshot.table_generation,
            column: snapshot.columns.iter().find(|c| c.name == selected)
                .or_else(|| snapshot.columns.first()).map(|c| c.name.clone()).unwrap_or_default(),
            comparison: "eq".into(),
            value: String::new(),
            result: None,
            result_condition: None,
        }
    }

    fn condition(&self) -> Value {
        native!({"column":self.column,"comparison":self.comparison,"value":self.value,
            "table_generation":self.generation})
    }

    pub fn request(&self, action: Option<&str>) -> Value {
        let mut request = self.condition();
        request["op"] = Value::String(if action.is_some() {"row_filter_apply"} else {"row_filter_preview"}.into());
        if let Some(action) = action { request["action"] = Value::String(action.into()); }
        request
    }

    pub fn receive(&mut self, request: &Value, data: Value) {
        let condition = self.condition();
        if ["column", "comparison", "value", "table_generation"].iter().all(|key| request[*key] == condition[*key]) {
            self.result = Some(data);
            self.result_condition = Some(condition);
        }
    }

    pub fn invalidate_if_changed(&mut self) {
        if self.result_condition.as_ref().is_some_and(|c| *c != self.condition()) {
            self.result = None;
            self.result_condition = None;
        }
    }

    /// Returns a request and whether the dialog remains open.
    pub fn show(&mut self, ctx: &egui::Context, snapshot: &Snapshot, busy: bool) -> (Option<Value>, bool) {
        if self.generation != snapshot.table_generation { return (None, false); }
        let mut request = None;
        let mut open = true;
        let modal = egui::Modal::new(egui::Id::new("row_filter")).show(ctx, |ui| {
            ui.set_width(480.0);
            ui.heading(t("Select / Exclude Where", "按条件选择/排除"));
            ui.label(t("Match rows across the entire table. Excluded rows remain in the table.",
                "条件作用于整张表。排除的行仍保留在表中。"));
            ui.add_enabled_ui(!busy, |ui| {
                egui::Grid::new("row_filter_condition").num_columns(2).spacing([12.0, 8.0]).show(ui, |ui| {
                    ui.label(t("Column", "列"));
                    egui::ComboBox::from_id_salt("row_filter_column").selected_text(&self.column).width(310.0).show_ui(ui, |ui| {
                        for column in &snapshot.columns {
                            ui.selectable_value(&mut self.column, column.name.clone(), &column.name);
                        }
                    });
                    ui.end_row();
                    ui.label(t("Condition", "条件"));
                    let comparisons = [
                        ("eq", t("Equals", "等于")), ("ne", t("Does not equal", "不等于")),
                        ("lt", t("Less than", "小于")), ("le", t("Less than or equal", "小于或等于")),
                        ("gt", t("Greater than", "大于")), ("ge", t("Greater than or equal", "大于或等于")),
                        ("contains", t("Contains text", "包含文本")),
                        ("is_missing", t("Is missing", "为缺失值")), ("not_missing", t("Is not missing", "非缺失值")),
                    ];
                    egui::ComboBox::from_id_salt("row_filter_comparison")
                        .selected_text(comparisons.iter().find(|c| c.0 == self.comparison).map_or("", |c| c.1))
                        .width(310.0).show_ui(ui, |ui| {
                            for (key, label) in comparisons { ui.selectable_value(&mut self.comparison, key.into(), label); }
                        });
                    ui.end_row();
                    ui.label(t("Value", "值"));
                    ui.add_enabled(!matches!(self.comparison.as_str(), "is_missing" | "not_missing"),
                        egui::TextEdit::singleline(&mut self.value).id_salt("row_filter_value").desired_width(310.0));
                    ui.end_row();
                });
                self.invalidate_if_changed();
                ui.small(t("Text comparisons preserve spaces and case. Other comparisons skip missing values.",
                    "文本比较区分大小写并保留空格；除缺失值条件外均跳过缺失值。"));
                if ui.button(t("Preview Matches", "预览匹配行")).clicked() { request = Some(self.request(None)); }
                ui.separator();
                if let Some(data) = &self.result {
                    let matched = data["matched_count"].as_u64().unwrap_or(0);
                    let total = data["total_rows"].as_u64().unwrap_or(0);
                    let excluded = data["excluded_matches"].as_u64().unwrap_or(0);
                    ui.strong(format!("{}: {matched} / {total}   {}: {excluded}",
                        t("Matched", "匹配"), t("Already excluded", "已排除")));
                    let rows = data["matching_rows"].as_array().into_iter().flatten().map(ToString::to_string).collect::<Vec<_>>().join(", ");
                    if !rows.is_empty() {
                        ui.label(format!("{}: {rows}{}", t("Table row numbers", "表中行号"),
                            if data["truncated"] == true { " …" } else { "" }));
                    }
                    if let Some(changed) = data["changed_count"].as_u64() {
                        let action = match data["action"].as_str().unwrap_or("") {
                            "select" => t("Selection updated", "已更新选择"),
                            "exclude" => t("Exclusion applied", "已应用排除"),
                            _ => t("Exclusion removed", "已取消排除"),
                        };
                        ui.label(format!("{action} · {}: {changed}", t("Changed rows", "实际变动行数")));
                    }
                    if matched == 0 {
                        ui.label(t("No matches. Exclude changes no rows; Select clears the selection.",
                            "没有匹配行。排除不会更改任何行；选择会清空已有选择。"));
                    }
                } else { ui.label(t("Preview the matching rows before applying an action.", "先预览匹配行，再执行操作。")); }
                ui.horizontal(|ui| {
                    ui.add_enabled_ui(self.result.is_some(), |ui| {
                        for (label, action) in [(t("Select Matches", "选择匹配行"), "select"),
                            (t("Exclude Matches", "排除匹配行"), "exclude"),
                            (t("Unexclude Matches", "取消排除匹配行"), "unexclude")] {
                            if ui.button(label).clicked() { request = Some(self.request(Some(action))); }
                        }
                    });
                    if ui.button(t("Close", "关闭")).clicked() { open = false; }
                });
            });
        });
        if !busy && modal.should_close() { open = false; }
        (request, open)
    }
}
