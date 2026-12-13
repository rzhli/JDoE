//! Parameter dialogs for the 9 implemented Tables menu operations:
//! Summary, Subset, Sort, Stack, Split, Transpose, Join, Concatenate, Missing Data Pattern.
use crate::{i18n::t, model::Snapshot, native, payload::Value, table_menu::Command};
use eframe::egui;
use std::collections::HashSet;

pub fn supports_dialog(cmd: Command) -> bool {
    matches!(
        cmd,
        Command::Summary
            | Command::Subset
            | Command::Sort
            | Command::Stack
            | Command::Split
            | Command::Transpose
            | Command::Join
            | Command::Update
            | Command::Concatenate
            | Command::QueryBuilder
            | Command::MissingPattern
            | Command::Compare
            | Command::Anonymize
    )
}

pub struct TablesDialog {
    pub command: Command,
    pub generation: u64,
    pub output_name: String,
    pub pending: bool,
    pub error: String,
    selected: HashSet<String>,
    // Summary
    pub group: Vec<String>,
    pub stats: Vec<(String, String)>,
    stat_kind: String,
    // Subset
    pub rows_mode: String,
    pub columns_mode: String,
    pub columns: Vec<String>,
    // Sort
    pub by: Vec<String>,
    pub descending: bool,
    pub replace_table: bool,
    // Stack
    pub source_label: String,
    pub stacked_data: String,
    pub drop_other_columns: bool,
    // Split
    pub split_by: String,
    pub split_col: String,
    pub remaining: String,
    // Transpose
    pub label_col: String,
    // Join / Concatenate
    pub other_path: String,
    pub other_name: String,
    pub other_columns: Vec<String>,
    pub other_selected: String,
    pub join_kind: String,
    pub on_pairs: Vec<(String, String)>,
    pub drop_multiples_left: bool,
    pub drop_multiples_right: bool,
    pub include_nonmatches_left: bool,
    pub include_nonmatches_right: bool,
    pub preserve_order: bool,
    pub append_first: bool,
    pub ignore_missing: bool,
    pub seed: String,
    // Query Builder
    pub qb_where: String,
    pub qb_order_by: String,
    pub qb_distinct: bool,
    pub qb_limit: String,
    pub qb_sql: String,
    pub qb_preview_cols: Vec<String>,
    pub qb_preview_rows: Vec<Vec<String>>,
    pub qb_preview_total: usize,
}

impl TablesDialog {
    pub fn new(command: Command, snapshot: &Snapshot) -> Self {
        let all_cols: Vec<String> = snapshot.columns.iter().map(|c| c.name.clone()).collect();
        let initial_cols = if matches!(command, Command::MissingPattern | Command::Anonymize) {
            all_cols.clone()
        } else {
            Vec::new()
        };
        Self {
            command,
            generation: snapshot.table_generation,
            output_name: String::new(),
            pending: false,
            error: String::new(),
            selected: HashSet::new(),
            group: Vec::new(),
            stats: Vec::new(),
            stat_kind: "mean".into(),
            rows_mode: if snapshot.rows_panel.selected > 0 {
                "selected".into()
            } else {
                "all".into()
            },
            columns_mode: "all".into(),
            columns: initial_cols,
            by: Vec::new(),
            descending: false,
            replace_table: false,
            source_label: "Label".into(),
            stacked_data: "Data".into(),
            drop_other_columns: true,
            split_by: String::new(),
            split_col: String::new(),
            remaining: "drop_all".into(),
            label_col: String::new(),
            other_path: String::new(),
            other_name: String::new(),
            other_columns: Vec::new(),
            other_selected: String::new(),
            join_kind: "matching".into(),
            on_pairs: Vec::new(),
            drop_multiples_left: false,
            drop_multiples_right: false,
            include_nonmatches_left: false,
            include_nonmatches_right: false,
            preserve_order: true,
            append_first: false,
            ignore_missing: true,
            seed: String::new(),
            qb_where: String::new(),
            qb_order_by: String::new(),
            qb_distinct: false,
            qb_limit: String::new(),
            qb_sql: String::new(),
            qb_preview_cols: Vec::new(),
            qb_preview_rows: Vec::new(),
            qb_preview_total: 0,
        }
    }

    pub fn receive_preview(&mut self, data: &Value) {
        self.pending = false;
        self.error.clear();
        self.qb_sql = data["sql"].as_str().unwrap_or("").into();
        self.qb_preview_total = data["total_rows"].as_u64().unwrap_or(0) as usize;
        self.qb_preview_cols = data["columns"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str().map(str::to_owned))
            .collect();
        self.qb_preview_rows = data["rows"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|r| {
                r.as_array()
                    .into_iter()
                    .flatten()
                    .map(|c| c.as_str().unwrap_or("").to_owned())
                    .collect()
            })
            .collect();
    }

    pub fn receive_inspect(&mut self, data: &Value) {
        self.pending = false;
        self.error.clear();
        if let Some(p) = data["path"].as_str() {
            self.other_path = p.into();
        }
        if let Some(n) = data["name"].as_str() {
            self.other_name = n.into();
        }
        self.other_columns = data["columns"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str().map(str::to_owned))
            .collect();
        self.other_selected = self.other_columns.first().cloned().unwrap_or_default();
    }

    pub fn fail(&mut self, error: &str) {
        self.pending = false;
        self.error = error.into();
    }

    fn chosen(&self, snapshot: &Snapshot) -> Vec<String> {
        snapshot
            .columns
            .iter()
            .filter(|c| self.selected.contains(&c.name))
            .map(|c| c.name.clone())
            .collect()
    }

    fn kind_id(&self) -> &'static str {
        match self.command {
            Command::Summary => "summary",
            Command::Subset => "subset",
            Command::Sort => "sort",
            Command::Stack => "stack",
            Command::Split => "split",
            Command::Transpose => "transpose",
            Command::Join => "join",
            Command::Update => "update",
            Command::Concatenate => "concatenate",
            Command::QueryBuilder => "query_builder",
            Command::MissingPattern => "missing_pattern",
            Command::Compare => "compare",
            Command::Anonymize => "anonymize",
        }
    }

    fn stat_label(id: &str) -> &'static str {
        match id {
            "mean" => t("Mean", "均值"),
            "std" => t("Std Dev", "标准差"),
            "min" => t("Min", "最小值"),
            "max" => t("Max", "最大值"),
            "sum" => t("Sum", "合计"),
            "median" => t("Median", "中位数"),
            "range" => t("Range", "极差"),
            "n" => "N",
            "nmissing" => t("N Missing", "缺失数"),
            _ => "Mean",
        }
    }

    fn list_box(ui: &mut egui::Ui, id: &str, items: &mut Vec<String>, height: f32) {
        egui::Frame::group(ui.style())
            .fill(egui::Color32::WHITE)
            .show(ui, |ui| {
                egui::ScrollArea::vertical()
                    .auto_shrink([false, true])
                    .id_salt(id)
                    .max_height(height)
                    .show(ui, |ui| {
                        ui.set_min_size(egui::vec2(190.0, height.min(48.0)));
                        if items.is_empty() {
                            ui.weak(t("(empty)", "（空）"));
                        }
                        let mut remove = None;
                        for (i, item) in items.iter().enumerate() {
                            if ui.selectable_label(false, format!("{item}  ×")).clicked() {
                                remove = Some(i);
                            }
                        }
                        if let Some(i) = remove {
                            items.remove(i);
                        }
                    });
            });
    }

    pub fn build_request(&self) -> Value {
        let mut req = native!({
            "op": "table_op_run",
            "kind": self.kind_id(),
            "table_generation": self.generation,
        });
        if !self.output_name.trim().is_empty() {
            req["output_name"] = native!(self.output_name.trim().to_owned());
        }
        match self.command {
            Command::Summary => {
                req["group"] = native!(self.group.clone());
                let stats: Vec<Value> = self
                    .stats
                    .iter()
                    .map(|(s, c)| native!({"stat": s.clone(), "column": c.clone()}))
                    .collect();
                req["stats"] = Value::Array(stats);
            }
            Command::Subset => {
                req["rows_mode"] = native!(self.rows_mode.clone());
                req["columns_mode"] = native!(self.columns_mode.clone());
                if self.columns_mode == "selected" {
                    req["columns"] = native!(self.columns.clone());
                }
            }
            Command::Sort => {
                req["by"] = native!(self.by.clone());
                req["descending"] = native!(self.descending);
                req["replace"] = native!(self.replace_table);
            }
            Command::Stack => {
                req["columns"] = native!(self.columns.clone());
                req["source_label"] = native!(self.source_label.clone());
                req["stacked_data"] = native!(self.stacked_data.clone());
                req["drop_other_columns"] = native!(self.drop_other_columns);
            }
            Command::Split => {
                req["split_by"] = native!(self.split_by.clone());
                req["split"] = native!(self.split_col.clone());
                req["group"] = native!(self.group.clone());
                req["remaining"] = native!(self.remaining.clone());
            }
            Command::Transpose => {
                req["columns"] = native!(self.columns.clone());
                req["by"] = native!(self.by.clone());
                if !self.label_col.is_empty() {
                    req["label"] = native!(self.label_col.clone());
                }
            }
            Command::Join => {
                req["other_path"] = native!(self.other_path.clone());
                req["join_kind"] = native!(self.join_kind.clone());
                let pairs: Vec<Value> = self
                    .on_pairs
                    .iter()
                    .map(|(l, r)| native!({"left": l.clone(), "right": r.clone()}))
                    .collect();
                req["on"] = Value::Array(pairs);
                req["drop_multiples_left"] = native!(self.drop_multiples_left);
                req["drop_multiples_right"] = native!(self.drop_multiples_right);
                req["include_nonmatches_left"] = native!(self.include_nonmatches_left);
                req["include_nonmatches_right"] = native!(self.include_nonmatches_right);
                req["preserve_order"] = native!(self.preserve_order);
            }
            Command::Concatenate => {
                req["other_path"] = native!(self.other_path.clone());
                req["append"] = native!(self.append_first);
            }
            Command::MissingPattern => {
                req["columns"] = native!(self.columns.clone());
            }
            Command::Update => {
                req["other_path"] = native!(self.other_path.clone());
                let pairs: Vec<Value> = self
                    .on_pairs
                    .iter()
                    .map(|(l, r)| native!({"left": l.clone(), "right": r.clone()}))
                    .collect();
                req["on"] = Value::Array(pairs);
                req["ignore_missing"] = native!(self.ignore_missing);
            }
            Command::Compare => {
                req["other_path"] = native!(self.other_path.clone());
            }
            Command::Anonymize => {
                req["columns"] = native!(self.columns.clone());
                if !self.seed.trim().is_empty() {
                    req["seed"] = native!(self.seed.trim().to_owned());
                }
            }
            Command::QueryBuilder => {
                req["columns"] = native!(self.columns.clone());
                req["where"] = native!(self.qb_where.trim().to_owned());
                req["group"] = native!(self.group.clone());
                let stats: Vec<Value> = self
                    .stats
                    .iter()
                    .map(|(s, c)| native!({"stat": s.clone(), "column": c.clone()}))
                    .collect();
                req["stats"] = Value::Array(stats);
                req["order_by"] = native!(self.qb_order_by.clone());
                req["descending"] = native!(self.descending);
                req["distinct"] = native!(self.qb_distinct);
                let lim = self.qb_limit.trim().parse::<u64>().unwrap_or(0);
                req["limit"] = native!(lim);
                req["preview_only"] = native!(false);
            }
        }
        req
    }

    fn can_run(&self) -> bool {
        match self.command {
            Command::Summary => !self.group.is_empty() || !self.stats.is_empty(),
            Command::Subset => self.columns_mode == "all" || !self.columns.is_empty(),
            Command::Sort => !self.by.is_empty(),
            Command::Stack => !self.columns.is_empty(),
            Command::Split => !self.split_by.is_empty() && !self.split_col.is_empty(),
            Command::Transpose => !self.columns.is_empty(),
            Command::Join => {
                !self.other_path.trim().is_empty()
                    && (self.join_kind != "matching" || !self.on_pairs.is_empty())
            }
            Command::Update | Command::Concatenate | Command::Compare => {
                !self.other_path.trim().is_empty()
            }
            Command::QueryBuilder => true,
            Command::MissingPattern | Command::Anonymize => !self.columns.is_empty(),
        }
    }

    pub fn show(
        &mut self,
        ctx: &egui::Context,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        let mut open = true;
        let mut keep = true;
        let mut request = None;
        let title = format!("{} — {}", t("Tables", "表"), self.command.label());
        egui::Window::new(title)
            .id(egui::Id::new("tables_op_dialog"))
            .open(&mut open)
            .default_width(640.0)
            .resizable(true)
            .show(ctx, |ui| {
                let (r, k) = self.show_ui(ui, snapshot, busy);
                request = r;
                keep = k;
            });
        (request, open && keep)
    }

    pub fn show_ui(
        &mut self,
        ui: &mut egui::Ui,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        let mut close = false;
        let mut request = None;
        let stale = self.generation != snapshot.table_generation;
        ui.add_enabled_ui(!self.pending && !busy && !stale, |ui| {
                    let chosen = self.chosen(snapshot);
                    ui.horizontal_top(|ui| {
                        // Left column picker (used by every operation except Concatenate)
                        if self.command != Command::Concatenate {
                            ui.vertical(|ui| {
                                ui.set_width(180.0);
                                ui.strong(t("Select Columns", "选择列"));
                                egui::Frame::group(ui.style())
                                    .fill(egui::Color32::WHITE)
                                    .show(ui, |ui| {
                                        egui::ScrollArea::vertical()
                                            .auto_shrink([false, true])
                                            .id_salt("tables_op_cols")
                                            .max_height(250.0)
                                            .show(ui, |ui| {
                                                ui.set_min_width(166.0);
                                                for col in &snapshot.columns {
                                                    let sel = self.selected.contains(&col.name);
                                                    if ui.selectable_label(sel, &col.name).clicked()
                                                    {
                                                        if !self.selected.remove(&col.name) {
                                                            self.selected.insert(col.name.clone());
                                                        }
                                                    }
                                                }
                                            });
                                    });
                                ui.horizontal(|ui| {
                                    if ui.small_button(t("All", "全选")).clicked() {
                                        self.selected = snapshot
                                            .columns
                                            .iter()
                                            .map(|c| c.name.clone())
                                            .collect();
                                    }
                                    if ui.small_button(t("Clear", "清除")).clicked() {
                                        self.selected.clear();
                                    }
                                });
                            });
                            ui.add_space(10.0);
                        }

                        // Right operation-specific controls
                        ui.vertical(|ui| {
                            ui.set_min_width(360.0);
                            match self.command {
                                Command::Summary => {
                                    ui.horizontal_top(|ui| {
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("Group", "分组"))
                                                    .min_size(egui::vec2(105.0, 26.0)),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                if !self.group.contains(c) {
                                                    self.group.push(c.clone());
                                                }
                                            }
                                        }
                                        Self::list_box(ui, "sum_group", &mut self.group, 70.0);
                                    });
                                    ui.add_space(4.0);
                                    ui.horizontal(|ui| {
                                        egui::ComboBox::from_id_salt("sum_stat_kind")
                                            .width(105.0)
                                            .selected_text(Self::stat_label(&self.stat_kind))
                                            .show_ui(ui, |ui| {
                                                for id in [
                                                    "mean", "std", "min", "max", "sum", "median",
                                                    "range", "n", "nmissing",
                                                ] {
                                                    if ui
                                                        .selectable_label(
                                                            self.stat_kind == id,
                                                            Self::stat_label(id),
                                                        )
                                                        .clicked()
                                                    {
                                                        self.stat_kind = id.into();
                                                    }
                                                }
                                            });
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("Add Statistic", "添加统计量")),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                let pair = (self.stat_kind.clone(), c.clone());
                                                if !self.stats.contains(&pair) {
                                                    self.stats.push(pair);
                                                }
                                            }
                                        }
                                    });
                                    let mut labels: Vec<String> = self
                                        .stats
                                        .iter()
                                        .map(|(s, c)| format!("{}({})", Self::stat_label(s), c))
                                        .collect();
                                    let prev_len = labels.len();
                                    egui::Frame::group(ui.style())
                                        .fill(egui::Color32::WHITE)
                                        .show(ui, |ui| {
                                            egui::ScrollArea::vertical()
                                                .auto_shrink([false, true])
                                                .id_salt("sum_stats")
                                                .max_height(100.0)
                                                .show(ui, |ui| {
                                                    ui.set_min_size(egui::vec2(290.0, 56.0));
                                                    if labels.is_empty() {
                                                        ui.weak(t(
                                                            "Optional (N Rows is always included)",
                                                            "可选（始终包含 N Rows）",
                                                        ));
                                                    }
                                                    let mut rm = None;
                                                    for (i, lbl) in labels.iter().enumerate() {
                                                        if ui
                                                            .selectable_label(
                                                                false,
                                                                format!("{lbl}  ×"),
                                                            )
                                                            .clicked()
                                                        {
                                                            rm = Some(i);
                                                        }
                                                    }
                                                    if let Some(i) = rm {
                                                        self.stats.remove(i);
                                                        labels.remove(i);
                                                    }
                                                });
                                        });
                                    let _ = prev_len;
                                }
                                Command::Subset => {
                                    ui.strong(t("Rows", "行"));
                                    ui.horizontal(|ui| {
                                        ui.radio_value(
                                            &mut self.rows_mode,
                                            "selected".into(),
                                            t("Selected rows", "选定行"),
                                        );
                                        ui.radio_value(
                                            &mut self.rows_mode,
                                            "all".into(),
                                            t("All rows", "所有行"),
                                        );
                                    });
                                    ui.add_space(4.0);
                                    ui.strong(t("Columns", "列"));
                                    ui.horizontal(|ui| {
                                        ui.radio_value(
                                            &mut self.columns_mode,
                                            "all".into(),
                                            t("All columns", "所有列"),
                                        );
                                        ui.radio_value(
                                            &mut self.columns_mode,
                                            "selected".into(),
                                            t("Selected columns", "选定列"),
                                        );
                                    });
                                    if self.columns_mode == "selected" {
                                        ui.horizontal_top(|ui| {
                                            if ui
                                                .add_enabled(
                                                    !chosen.is_empty(),
                                                    egui::Button::new(t("Columns", "列"))
                                                        .min_size(egui::vec2(105.0, 26.0)),
                                                )
                                                .clicked()
                                            {
                                                for c in &chosen {
                                                    if !self.columns.contains(c) {
                                                        self.columns.push(c.clone());
                                                    }
                                                }
                                            }
                                            Self::list_box(ui, "sub_cols", &mut self.columns, 90.0);
                                        });
                                    }
                                }
                                Command::Sort => {
                                    ui.horizontal_top(|ui| {
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("By", "排序依据"))
                                                    .min_size(egui::vec2(105.0, 26.0)),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                if !self.by.contains(c) {
                                                    self.by.push(c.clone());
                                                }
                                            }
                                        }
                                        Self::list_box(ui, "sort_by", &mut self.by, 110.0);
                                    });
                                    ui.horizontal(|ui| {
                                        ui.radio_value(
                                            &mut self.descending,
                                            false,
                                            t("Ascending", "升序"),
                                        );
                                        ui.radio_value(
                                            &mut self.descending,
                                            true,
                                            t("Descending", "降序"),
                                        );
                                    });
                                    ui.checkbox(
                                        &mut self.replace_table,
                                        t("Replace table", "替换表"),
                                    );
                                }
                                Command::Stack => {
                                    ui.horizontal_top(|ui| {
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("Stack Columns", "堆叠列"))
                                                    .min_size(egui::vec2(115.0, 26.0)),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                if !self.columns.contains(c) {
                                                    self.columns.push(c.clone());
                                                }
                                            }
                                        }
                                        Self::list_box(ui, "stack_cols", &mut self.columns, 100.0);
                                    });
                                    egui::Grid::new("stack_opts")
                                        .num_columns(2)
                                        .spacing([8.0, 4.0])
                                        .show(ui, |ui| {
                                            ui.label(t("Stacked Data Column:", "堆叠数据列:"));
                                            ui.text_edit_singleline(&mut self.stacked_data);
                                            ui.end_row();
                                            ui.label(t("Source Label Column:", "源标签列:"));
                                            ui.text_edit_singleline(&mut self.source_label);
                                            ui.end_row();
                                        });
                                    ui.checkbox(
                                        &mut self.drop_other_columns,
                                        t("Drop all other columns", "删除所有其他列"),
                                    );
                                }
                                Command::Split => {
                                    egui::Grid::new("split_roles")
                                        .num_columns(2)
                                        .spacing([8.0, 6.0])
                                        .show(ui, |ui| {
                                            if ui
                                                .add_enabled(
                                                    !chosen.is_empty(),
                                                    egui::Button::new(t("Split By", "拆分依据"))
                                                        .min_size(egui::vec2(105.0, 26.0)),
                                                )
                                                .clicked()
                                            {
                                                self.split_by = chosen[0].clone();
                                            }
                                            ui.label(if self.split_by.is_empty() {
                                                t("(required)", "（必需）")
                                            } else {
                                                self.split_by.as_str()
                                            });
                                            ui.end_row();

                                            if ui
                                                .add_enabled(
                                                    !chosen.is_empty(),
                                                    egui::Button::new(t("Split Columns", "拆分列"))
                                                        .min_size(egui::vec2(105.0, 26.0)),
                                                )
                                                .clicked()
                                            {
                                                self.split_col = chosen[0].clone();
                                            }
                                            ui.label(if self.split_col.is_empty() {
                                                t("(required)", "（必需）")
                                            } else {
                                                self.split_col.as_str()
                                            });
                                            ui.end_row();
                                        });
                                    ui.horizontal_top(|ui| {
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("Group", "分组"))
                                                    .min_size(egui::vec2(105.0, 26.0)),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                if !self.group.contains(c) {
                                                    self.group.push(c.clone());
                                                }
                                            }
                                        }
                                        Self::list_box(ui, "split_grp", &mut self.group, 70.0);
                                    });
                                    ui.horizontal(|ui| {
                                        ui.label(t("Remaining columns:", "其余列:"));
                                        ui.radio_value(
                                            &mut self.remaining,
                                            "drop_all".into(),
                                            t("Drop All", "全部删除"),
                                        );
                                        ui.radio_value(
                                            &mut self.remaining,
                                            "keep_all".into(),
                                            t("Keep All", "全部保留"),
                                        );
                                    });
                                }
                                Command::Transpose => {
                                    ui.horizontal_top(|ui| {
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("Transpose Columns", "转置列"))
                                                    .min_size(egui::vec2(120.0, 26.0)),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                if !self.columns.contains(c) {
                                                    self.columns.push(c.clone());
                                                }
                                            }
                                        }
                                        Self::list_box(ui, "tr_cols", &mut self.columns, 90.0);
                                    });
                                    ui.horizontal(|ui| {
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("Label", "标签"))
                                                    .min_size(egui::vec2(120.0, 26.0)),
                                            )
                                            .clicked()
                                        {
                                            self.label_col = chosen[0].clone();
                                        }
                                        ui.label(if self.label_col.is_empty() {
                                            t("(optional)", "（可选）")
                                        } else {
                                            self.label_col.as_str()
                                        });
                                        if !self.label_col.is_empty()
                                            && ui.small_button("×").clicked()
                                        {
                                            self.label_col.clear();
                                        }
                                    });
                                    ui.horizontal_top(|ui| {
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("By", "依据"))
                                                    .min_size(egui::vec2(120.0, 26.0)),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                if !self.by.contains(c) {
                                                    self.by.push(c.clone());
                                                }
                                            }
                                        }
                                        Self::list_box(ui, "tr_by", &mut self.by, 60.0);
                                    });
                                }
                                Command::Join => {
                                    ui.label(t("Join With (file path):", "连接数据表路径:"));
                                    ui.horizontal(|ui| {
                                        ui.add(
                                            egui::TextEdit::singleline(&mut self.other_path)
                                                .hint_text(t(
                                                    "Path to .jdoe/.csv/.xlsx",
                                                    ".jdoe/.csv/.xlsx 路径",
                                                ))
                                                .desired_width(240.0),
                                        );
                                        if ui
                                            .add_enabled(
                                                !self.other_path.trim().is_empty(),
                                                egui::Button::new(t("Load Columns", "读取列")),
                                            )
                                            .clicked()
                                        {
                                            self.pending = true;
                                            self.error.clear();
                                            request = Some(native!({
                                                "op": "table_op_inspect",
                                                "path": self.other_path.clone(),
                                            }));
                                        }
                                    });
                                    if !self.other_name.is_empty() {
                                        ui.weak(format!(
                                            "{}: {} ({} {})",
                                            t("Loaded", "已读取"),
                                            self.other_name,
                                            self.other_columns.len(),
                                            t("columns", "列")
                                        ));
                                    }
                                    ui.horizontal(|ui| {
                                        ui.radio_value(
                                            &mut self.join_kind,
                                            "matching".into(),
                                            t("By Matching Columns", "按匹配列"),
                                        );
                                        ui.radio_value(
                                            &mut self.join_kind,
                                            "by_row_number".into(),
                                            t("By Row Number", "按行号"),
                                        );
                                        ui.radio_value(
                                            &mut self.join_kind,
                                            "cartesian".into(),
                                            t("Cartesian", "笛卡尔积"),
                                        );
                                    });
                                    if self.join_kind == "matching" {
                                        ui.horizontal(|ui| {
                                            ui.label(t("With column:", "右表列:"));
                                            egui::ComboBox::from_id_salt("join_right_col")
                                                .width(130.0)
                                                .selected_text(if self.other_selected.is_empty() {
                                                    t("(load table)", "（先读取列）")
                                                } else {
                                                    self.other_selected.as_str()
                                                })
                                                .show_ui(ui, |ui| {
                                                    for c in &self.other_columns {
                                                        if ui
                                                            .selectable_label(
                                                                self.other_selected == *c,
                                                                c,
                                                            )
                                                            .clicked()
                                                        {
                                                            self.other_selected = c.clone();
                                                        }
                                                    }
                                                });
                                            if ui
                                                .add_enabled(
                                                    !chosen.is_empty()
                                                        && !self.other_selected.is_empty(),
                                                    egui::Button::new(t("Match", "匹配")),
                                                )
                                                .clicked()
                                            {
                                                let pair = (
                                                    chosen[0].clone(),
                                                    self.other_selected.clone(),
                                                );
                                                if !self.on_pairs.contains(&pair) {
                                                    self.on_pairs.push(pair);
                                                }
                                            }
                                        });
                                        egui::Frame::group(ui.style())
                                            .fill(egui::Color32::WHITE)
                                            .show(ui, |ui| {
                                                ui.set_min_size(egui::vec2(290.0, 50.0));
                                                let mut rm = None;
                                                for (i, (l, r)) in self.on_pairs.iter().enumerate()
                                                {
                                                    if ui
                                                        .selectable_label(
                                                            false,
                                                            format!("{l} = {r}  ×"),
                                                        )
                                                        .clicked()
                                                    {
                                                        rm = Some(i);
                                                    }
                                                }
                                                if let Some(i) = rm {
                                                    self.on_pairs.remove(i);
                                                }
                                            });
                                        ui.horizontal(|ui| {
                                            ui.checkbox(
                                                &mut self.include_nonmatches_left,
                                                t("Non-matches (Main)", "含主表未匹配"),
                                            );
                                            ui.checkbox(
                                                &mut self.include_nonmatches_right,
                                                t("Non-matches (With)", "含右表未匹配"),
                                            );
                                        });
                                        ui.horizontal(|ui| {
                                            ui.checkbox(
                                                &mut self.drop_multiples_left,
                                                t("Drop multiples (Main)", "主表去重"),
                                            );
                                            ui.checkbox(
                                                &mut self.drop_multiples_right,
                                                t("Drop multiples (With)", "右表去重"),
                                            );
                                        });
                                        ui.checkbox(
                                            &mut self.preserve_order,
                                            t("Preserve main table order", "保持主表行序"),
                                        );
                                    }
                                }
                                Command::Concatenate => {
                                    ui.label(t(
                                        "Table to Concatenate (file path):",
                                        "待拼接数据表路径:",
                                    ));
                                    ui.horizontal(|ui| {
                                        ui.add(
                                            egui::TextEdit::singleline(&mut self.other_path)
                                                .hint_text(t(
                                                    "Path to .jdoe/.csv/.xlsx",
                                                    ".jdoe/.csv/.xlsx 路径",
                                                ))
                                                .desired_width(270.0),
                                        );
                                        if ui
                                            .add_enabled(
                                                !self.other_path.trim().is_empty(),
                                                egui::Button::new(t("Inspect", "检查")),
                                            )
                                            .clicked()
                                        {
                                            self.pending = true;
                                            self.error.clear();
                                            request = Some(native!({
                                                "op": "table_op_inspect",
                                                "path": self.other_path.clone(),
                                            }));
                                        }
                                    });
                                    if !self.other_name.is_empty() {
                                        ui.weak(format!(
                                            "{}: {} ({} {})",
                                            t("Found", "已读取"),
                                            self.other_name,
                                            self.other_columns.len(),
                                            t("columns", "列")
                                        ));
                                    }
                                    ui.checkbox(
                                        &mut self.append_first,
                                        t("Append to first table", "追加到第一个表"),
                                    );
                                }
                                Command::MissingPattern | Command::Anonymize => {
                                    ui.horizontal_top(|ui| {
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("Add Columns", "添加列"))
                                                    .min_size(egui::vec2(105.0, 26.0)),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                if !self.columns.contains(c) {
                                                    self.columns.push(c.clone());
                                                }
                                            }
                                        }
                                        Self::list_box(ui, "miss_cols", &mut self.columns, 140.0);
                                    });
                                    if self.command == Command::Anonymize {
                                        ui.horizontal(|ui| {
                                            ui.label(t(
                                                "Random Seed (optional):",
                                                "随机种子（可选）:",
                                            ));
                                            ui.add(
                                                egui::TextEdit::singleline(&mut self.seed)
                                                    .desired_width(100.0),
                                            );
                                        });
                                    }
                                }
                                Command::Update => {
                                    ui.label(t("Update With (file path):", "更新来源数据表路径:"));
                                    ui.horizontal(|ui| {
                                        ui.add(
                                            egui::TextEdit::singleline(&mut self.other_path)
                                                .hint_text(t(
                                                    "Path to .jdoe/.csv/.xlsx",
                                                    ".jdoe/.csv/.xlsx 路径",
                                                ))
                                                .desired_width(240.0),
                                        );
                                        if ui
                                            .add_enabled(
                                                !self.other_path.trim().is_empty(),
                                                egui::Button::new(t("Load Columns", "读取列")),
                                            )
                                            .clicked()
                                        {
                                            self.pending = true;
                                            self.error.clear();
                                            request = Some(native!({
                                                "op": "table_op_inspect",
                                                "path": self.other_path.clone(),
                                            }));
                                        }
                                    });
                                    ui.horizontal(|ui| {
                                        ui.label(t("Match column (optional):", "匹配列（可选）:"));
                                        egui::ComboBox::from_id_salt("upd_right_col")
                                            .width(120.0)
                                            .selected_text(if self.other_selected.is_empty() {
                                                t("(by row)", "（按行号）")
                                            } else {
                                                self.other_selected.as_str()
                                            })
                                            .show_ui(ui, |ui| {
                                                for c in &self.other_columns {
                                                    if ui
                                                        .selectable_label(
                                                            self.other_selected == *c,
                                                            c,
                                                        )
                                                        .clicked()
                                                    {
                                                        self.other_selected = c.clone();
                                                    }
                                                }
                                            });
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty()
                                                    && !self.other_selected.is_empty(),
                                                egui::Button::new(t("Match", "匹配")),
                                            )
                                            .clicked()
                                        {
                                            let pair =
                                                (chosen[0].clone(), self.other_selected.clone());
                                            if !self.on_pairs.contains(&pair) {
                                                self.on_pairs.push(pair);
                                            }
                                        }
                                    });
                                    if !self.on_pairs.is_empty() {
                                        let mut rm = None;
                                        for (i, (l, r)) in self.on_pairs.iter().enumerate() {
                                            if ui
                                                .selectable_label(false, format!("{l} = {r}  ×"))
                                                .clicked()
                                            {
                                                rm = Some(i);
                                            }
                                        }
                                        if let Some(i) = rm {
                                            self.on_pairs.remove(i);
                                        }
                                    }
                                    ui.checkbox(
                                        &mut self.ignore_missing,
                                        t("Ignore missing values", "忽略缺失值"),
                                    );
                                }
                                Command::Compare => {
                                    ui.label(t("Compare With (file path):", "对比数据表路径:"));
                                    ui.horizontal(|ui| {
                                        ui.add(
                                            egui::TextEdit::singleline(&mut self.other_path)
                                                .hint_text(t(
                                                    "Path to .jdoe/.csv/.xlsx",
                                                    ".jdoe/.csv/.xlsx 路径",
                                                ))
                                                .desired_width(270.0),
                                        );
                                        if ui
                                            .add_enabled(
                                                !self.other_path.trim().is_empty(),
                                                egui::Button::new(t("Inspect", "检查")),
                                            )
                                            .clicked()
                                        {
                                            self.pending = true;
                                            self.error.clear();
                                            request = Some(native!({
                                                "op": "table_op_inspect",
                                                "path": self.other_path.clone(),
                                            }));
                                        }
                                    });
                                    if !self.other_name.is_empty() {
                                        ui.weak(format!(
                                            "{}: {}",
                                            t("Loaded", "已读取"),
                                            self.other_name
                                        ));
                                    }
                                }
                                Command::QueryBuilder => {
                                    ui.horizontal(|ui| {
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("SELECT Col", "加入输出列")),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                if !self.columns.contains(c) {
                                                    self.columns.push(c.clone());
                                                }
                                            }
                                        }
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("GROUP BY", "分组列")),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                if !self.group.contains(c) {
                                                    self.group.push(c.clone());
                                                }
                                            }
                                        }
                                        egui::ComboBox::from_id_salt("qb_stat_kind")
                                            .width(78.0)
                                            .selected_text(Self::stat_label(&self.stat_kind))
                                            .show_ui(ui, |ui| {
                                                for id in ["mean", "sum", "min", "max", "std", "median", "n"] {
                                                    if ui.selectable_label(self.stat_kind == id, Self::stat_label(id)).clicked() {
                                                        self.stat_kind = id.into();
                                                    }
                                                }
                                            });
                                        if ui
                                            .add_enabled(
                                                !chosen.is_empty(),
                                                egui::Button::new(t("+ Agg", "+ 聚合")),
                                            )
                                            .clicked()
                                        {
                                            for c in &chosen {
                                                let p = (self.stat_kind.clone(), c.clone());
                                                if !self.stats.contains(&p) {
                                                    self.stats.push(p);
                                                }
                                            }
                                        }
                                    });
                                    ui.horizontal(|ui| {
                                        ui.small(t("SELECT (empty = *):", "输出列（空为 *）:"));
                                        Self::list_box(ui, "qb_cols", &mut self.columns, 46.0);
                                    });
                                    if !self.group.is_empty() || !self.stats.is_empty() {
                                        ui.horizontal(|ui| {
                                            ui.small(t("GROUP BY:", "分组:"));
                                            Self::list_box(ui, "qb_grp", &mut self.group, 40.0);
                                        });
                                        let mut rm = None;
                                        ui.horizontal_wrapped(|ui| {
                                            ui.small(t("Aggregations:", "聚合:"));
                                            for (i, (s, c)) in self.stats.iter().enumerate() {
                                                if ui.small_button(format!("{}({c}) ×", Self::stat_label(s))).clicked() {
                                                    rm = Some(i);
                                                }
                                            }
                                        });
                                        if let Some(i) = rm {
                                            self.stats.remove(i);
                                        }
                                    }
                                    ui.horizontal(|ui| {
                                        ui.label("WHERE:");
                                        ui.add(
                                            egui::TextEdit::singleline(&mut self.qb_where)
                                                .hint_text(t("e.g. :Height > 60 & :Sex == \"M\"", "例: :Height > 60"))
                                                .desired_width(260.0),
                                        );
                                    });
                                    ui.horizontal(|ui| {
                                        ui.label("ORDER BY:");
                                        egui::ComboBox::from_id_salt("qb_order_by")
                                            .width(120.0)
                                            .selected_text(if self.qb_order_by.is_empty() {
                                                t("(none)", "（无）")
                                            } else {
                                                self.qb_order_by.as_str()
                                            })
                                            .show_ui(ui, |ui| {
                                                if ui.selectable_label(self.qb_order_by.is_empty(), t("(none)", "（无）")).clicked() {
                                                    self.qb_order_by.clear();
                                                }
                                                for col in &snapshot.columns {
                                                    if ui.selectable_label(self.qb_order_by == col.name, &col.name).clicked() {
                                                        self.qb_order_by = col.name.clone();
                                                    }
                                                }
                                            });
                                        ui.checkbox(&mut self.descending, t("DESC", "降序"));
                                        ui.checkbox(&mut self.qb_distinct, "DISTINCT");
                                        ui.label("LIMIT:");
                                        ui.add(egui::TextEdit::singleline(&mut self.qb_limit).desired_width(48.0));
                                    });
                                    if !self.qb_sql.is_empty() {
                                        egui::Frame::group(ui.style()).show(ui, |ui| {
                                            ui.small(egui::RichText::new(&self.qb_sql).monospace());
                                            if !self.qb_preview_cols.is_empty() {
                                                ui.weak(format!(
                                                    "{}: {} {}",
                                                    t("Matched rows", "匹配行数"),
                                                    self.qb_preview_total,
                                                    t("(showing up to 50)", "（预览前 50 行）")
                                                ));
                                                egui::ScrollArea::both().id_salt("qb_preview_tbl").max_height(110.0).show(ui, |ui| {
                                                    egui::Grid::new("qb_preview_grid").striped(true).show(ui, |ui| {
                                                        for h in &self.qb_preview_cols {
                                                            ui.strong(h);
                                                        }
                                                        ui.end_row();
                                                        for row in self.qb_preview_rows.iter().take(12) {
                                                            for cell in row {
                                                                ui.label(cell);
                                                            }
                                                            ui.end_row();
                                                        }
                                                    });
                                                });
                                            }
                                        });
                                    }
                                }
                            }
                            ui.add_space(6.0);
                            ui.horizontal(|ui| {
                                ui.label(t("Output table name:", "输出表名称:"));
                                ui.add(
                                    egui::TextEdit::singleline(&mut self.output_name)
                                        .hint_text(t("(default)", "（默认）"))
                                        .desired_width(180.0),
                                );
                            });
                        });
                    });
                    if stale {
                        ui.colored_label(
                            egui::Color32::DARK_RED,
                            t(
                                "The table changed. Reopen this dialog.",
                                "数据表已更换，请重新打开对话框。",
                            ),
                        );
                    }
                    if !self.error.is_empty() {
                        ui.colored_label(egui::Color32::DARK_RED, &self.error);
                    }
                    ui.separator();
                    ui.horizontal(|ui| {
                        if self.command == Command::QueryBuilder
                            && ui.button(t("Preview SQL & Rows", "预览 SQL 与结果")).clicked()
                        {
                            self.pending = true;
                            self.error.clear();
                            let mut req = self.build_request();
                            req["preview_only"] = native!(true);
                            request = Some(req);
                        }
                        if ui
                            .add_enabled(
                                self.can_run(),
                                egui::Button::new(if self.command == Command::QueryBuilder {
                                    t("Run Query", "运行查询")
                                } else {
                                    t("OK", "确定")
                                }),
                            )
                            .clicked()
                        {
                            self.pending = true;
                            self.error.clear();
                            request = Some(self.build_request());
                        }
                        if ui.button(t("Cancel", "取消")).clicked() {
                            close = true;
                        }
                    });
                });
        (request, !close)
    }
}
