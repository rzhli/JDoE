//! Rows red-triangle menu and parameter dialogs from the supplied recording.
use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RowDialogKind {
    GoTo,
    Random,
    Dominant,
    Duplicates,
    NameSelection,
    ColorByColumn,
    Move,
}

pub enum RowMenuAction {
    Request(Value),
    Dialog(RowDialogKind),
    RowEditor,
    AddRows,
    DeleteRows,
    RowFilter,
    DataFilter,
    RowStatistics,
    TableFilter,
}

pub fn color(index: usize) -> egui::Color32 {
    let palette = [
        [75, 117, 177],
        [214, 70, 61],
        [58, 148, 95],
        [171, 100, 190],
        [224, 151, 43],
        [58, 165, 176],
        [207, 107, 153],
        [129, 119, 72],
        [100, 100, 100],
        [65, 75, 150],
        [155, 57, 77],
        [72, 134, 133],
    ];
    if index == 0 {
        return egui::Color32::from_gray(95);
    }
    let c = palette[(index - 1) % palette.len()];
    egui::Color32::from_rgb(c[0], c[1], c[2])
}
pub fn marker(index: usize) -> &'static str {
    if index == 0 {
        ""
    } else if index == 9 {
        "✳"
    } else {
        ["●", "■", "▲", "◆", "+", "×", "○", "□"][(index - 1) % 8]
    }
}

fn choose(ui: &mut egui::Ui, filter: &str, label: &str, enabled: bool) -> bool {
    if !filter.is_empty() && !label.to_lowercase().contains(&filter.to_lowercase()) {
        return false;
    }
    if ui
        .add_enabled(
            enabled,
            egui::Button::new(label)
                .frame(false)
                .min_size(egui::vec2(200.0, 23.0)),
        )
        .clicked()
    {
        ui.close();
        true
    } else {
        false
    }
}

/// A shared menu body for the menu bar, row panel, and grid corner marker.
pub fn menu(
    ui: &mut egui::Ui,
    snapshot: &Snapshot,
    active_row: usize,
    columns: &[String],
    filter: &mut String,
) -> Option<RowMenuAction> {
    ui.set_min_width(210.0);
    ui.add(
        egui::TextEdit::singleline(filter)
            .hint_text(t("Filter", "过滤器"))
            .desired_width(190.0),
    );
    let mut output = None;
    let loaded = snapshot.page.total > 0;
    let selected = snapshot.rows_panel.selected > 0;
    let request = |action: &str| {
        native!({"op":"row_menu", "action":action,
        "table_generation":snapshot.table_generation, "row":active_row.max(1), "columns":columns})
    };
    for (label, action) in [
        (t("Hide and Exclude", "隐藏和排除"), "hide_exclude"),
        (t("Exclude / Unexclude", "排除/撤销排除"), "toggle_exclude"),
        (t("Hide / Unhide", "隐藏/撤销隐藏"), "toggle_hide"),
        (t("Label / Unlabel", "添加标签/撤销标签"), "toggle_label"),
    ] {
        if choose(ui, filter, label, selected) {
            output = Some(RowMenuAction::Request(request(action)));
        }
    }
    ui.add_enabled_ui(selected, |ui| {
        for (title, action, count) in [
            (t("Colors", "着色"), "color", 12),
            (t("Markers", "标记"), "marker", 9),
        ] {
            ui.menu_button(title, |ui| {
                if choose(ui, filter, t("Default", "默认"), true) {
                    let mut data = request(action);
                    data["value"] = native!(0);
                    output = Some(RowMenuAction::Request(data));
                }
                for index in 1..=count {
                    let label = if action == "color" {
                        format!("■ {index}")
                    } else {
                        format!("{} {index}", marker(index))
                    };
                    let text = if action == "color" {
                        egui::RichText::new(label).color(color(index))
                    } else {
                        egui::RichText::new(label)
                    };
                    if ui.button(text).clicked() {
                        let mut data = request(action);
                        data["value"] = native!(index);
                        output = Some(RowMenuAction::Request(data));
                        ui.close();
                    }
                }
            });
        }
    });
    ui.separator();
    for (label, action) in [
        (t("Next Selected Row", "下一选定行"), "next_selected"),
        (
            t("Previous Selected Row", "上一选定行"),
            "previous_selected",
        ),
    ] {
        if choose(ui, filter, label, selected) {
            output = Some(RowMenuAction::Request(request(action)));
        }
    }
    ui.menu_button(t("Row Selection", "行选择"), |ui| {
        if choose(ui, filter, t("Go To Row...", "转至行..."), loaded) {
            output = Some(RowMenuAction::Dialog(RowDialogKind::GoTo));
        }
        if choose(ui, filter, t("Invert Row Selection", "反转行选择"), loaded) {
            output = Some(RowMenuAction::Request(request("invert_select")));
        }
        ui.separator();
        for (label, action, enabled) in [
            (t("Select All Rows", "选择所有行"), "select_all", loaded),
            (
                t("Select Excluded Rows", "选择排除行"),
                "select_excluded",
                snapshot.rows_panel.excluded > 0,
            ),
            (
                t("Select Hidden Rows", "选择隐藏行"),
                "select_hidden",
                snapshot.rows_panel.hidden > 0,
            ),
            (
                t("Select Labeled Rows", "选择已添加标签行"),
                "select_labeled",
                snapshot.rows_panel.labeled > 0,
            ),
        ] {
            if choose(ui, filter, label, enabled) {
                output = Some(RowMenuAction::Request(request(action)));
            }
        }
        ui.separator();
        if choose(
            ui,
            filter,
            t("Select Where...", "选择符合条件的行..."),
            loaded,
        ) {
            output = Some(RowMenuAction::RowFilter);
        }
        for (label, action) in [
            (t("Select Matching Cells", "选择匹配单元格"), "matching"),
            (
                t("Select All Matching Cells", "选择所有匹配单元格"),
                "matching_any",
            ),
        ] {
            if choose(ui, filter, label, loaded && (selected || active_row > 0)) {
                output = Some(RowMenuAction::Request(request(action)));
            }
        }
        for (label, kind) in [
            (
                t("Select Randomly...", "随机选择..."),
                RowDialogKind::Random,
            ),
            (
                t("Select Dominant...", "选择占优..."),
                RowDialogKind::Dominant,
            ),
            (
                t("Select Duplicate Rows...", "选择重复行..."),
                RowDialogKind::Duplicates,
            ),
            (
                t("Name Selection in Column...", "在列中指明选择项..."),
                RowDialogKind::NameSelection,
            ),
        ] {
            if choose(ui, filter, label, loaded) {
                output = Some(RowMenuAction::Dialog(kind));
            }
        }
        if choose(ui, filter, t("Clear Selection", "清除选择"), selected) {
            output = Some(RowMenuAction::Request(request("clear_select")));
        }
    });
    ui.separator();
    for (label, action, enabled) in [
        (t("Clear Row States", "清除行状态"), "clear_states", loaded),
        (
            t("Clear Selected Row States", "清除选定行状态"),
            "clear_selected_states",
            selected,
        ),
    ] {
        if choose(ui, filter, label, enabled) {
            output = Some(RowMenuAction::Request(request(action)));
        }
    }
    if choose(
        ui,
        filter,
        t("Color or Mark by Column...", "按列设定颜色或标记..."),
        loaded,
    ) {
        output = Some(RowMenuAction::Dialog(RowDialogKind::ColorByColumn));
    }
    if choose(ui, filter, t("Row Editor...", "行编辑器"), loaded) {
        output = Some(RowMenuAction::RowEditor);
    }
    ui.separator();
    if choose(
        ui,
        filter,
        t("Delete Rows", "删除行"),
        loaded && (selected || active_row > 0),
    ) {
        output = Some(RowMenuAction::DeleteRows);
    }
    if choose(ui, filter, t("Add Rows...", "添加行..."), snapshot.loaded) {
        output = Some(RowMenuAction::AddRows);
    }
    if choose(
        ui,
        filter,
        t("Move Rows...", "移动行..."),
        loaded && (selected || active_row > 0),
    ) {
        output = Some(RowMenuAction::Dialog(RowDialogKind::Move));
    }
    ui.separator();
    for (label, action) in [
        (t("Data Filter", "数据过滤器"), RowMenuAction::DataFilter),
        (t("Table Filter", "表过滤器"), RowMenuAction::TableFilter),
        (
            t("Row Statistics...", "行统计..."),
            RowMenuAction::RowStatistics,
        ),
    ] {
        if choose(ui, filter, label, snapshot.loaded) {
            output = Some(action);
        }
    }
    output
}

pub struct RowMenuDialog {
    pub kind: RowDialogKind,
    generation: u64,
    row: usize,
    count: usize,
    percent: f64,
    use_percent: bool,
    seed: u64,
    columns: Vec<String>,
    directions: Vec<String>,
    name: String,
    selected_label: String,
    unselected_label: String,
    include_first: bool,
    assign_color: bool,
    assign_marker: bool,
    destination: String,
}
impl RowMenuDialog {
    pub fn new(
        kind: RowDialogKind,
        snapshot: &Snapshot,
        active_row: usize,
        columns: &[String],
    ) -> Self {
        let valid = snapshot
            .columns
            .iter()
            .filter(|c| kind != RowDialogKind::Dominant || c.data_type == "Numeric")
            .map(|c| c.name.clone())
            .collect::<Vec<_>>();
        let mut selected = columns
            .iter()
            .filter(|c| valid.contains(c))
            .cloned()
            .collect::<Vec<_>>();
        if selected.is_empty() {
            selected = if kind == RowDialogKind::ColorByColumn {
                valid.iter().take(1).cloned().collect()
            } else {
                valid
            };
        }
        let mut name = t("Selection", "选择项").to_owned();
        let mut suffix = 2;
        while snapshot.columns.iter().any(|c| c.name == name) {
            name = format!("{} {suffix}", t("Selection", "选择项"));
            suffix += 1;
        }
        Self {
            kind,
            generation: snapshot.table_generation,
            row: active_row.max(1).min(snapshot.page.total.max(1)),
            count: (snapshot.page.total / 10).max(1),
            percent: 10.0,
            use_percent: false,
            seed: 0,
            directions: vec!["max".into(); selected.len()],
            columns: selected,
            name,
            selected_label: t("Selected", "已选择").into(),
            unselected_label: String::new(),
            include_first: false,
            assign_color: true,
            assign_marker: false,
            destination: "start".into(),
        }
    }
    fn title(&self) -> &'static str {
        match self.kind {
            RowDialogKind::GoTo => t("Go To Row", "转至行"),
            RowDialogKind::Random => t("Select Randomly", "随机选择"),
            RowDialogKind::Dominant => t("Select Dominant", "选择占优"),
            RowDialogKind::Duplicates => t("Select Duplicate Rows", "选择重复行"),
            RowDialogKind::NameSelection => t("Name Selection in Column", "在列中指明选择项"),
            RowDialogKind::ColorByColumn => t("Color or Mark by Column", "按列设定颜色或标记"),
            RowDialogKind::Move => t("Move Rows", "移动行"),
        }
    }
    fn request(&self, snapshot: &Snapshot) -> Value {
        let action = match self.kind {
            RowDialogKind::GoTo => "goto",
            RowDialogKind::Random => "random",
            RowDialogKind::Dominant => "dominant",
            RowDialogKind::Duplicates => "duplicates",
            RowDialogKind::NameSelection => "name_selection",
            RowDialogKind::ColorByColumn => "color_by_column",
            RowDialogKind::Move => "move",
        };
        native!({"op":"row_menu","action":action,"table_generation":self.generation,"row":self.row,
            "count":if self.use_percent {(snapshot.page.total as f64*self.percent/100.0).round() as usize} else {self.count},
            "seed":self.seed,"columns":self.columns,"directions":self.directions,"name":self.name,
            "selected_label":self.selected_label,"unselected_label":self.unselected_label,"include_first":self.include_first,
            "column":self.columns.first().cloned().unwrap_or_default(),"color":self.assign_color,"marker":self.assign_marker,
            "where":self.destination,"after":self.row})
    }
    pub fn show(
        &mut self,
        ctx: &egui::Context,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        if self.generation != snapshot.table_generation {
            return (None, false);
        }
        let mut open = true;
        let mut request = None;
        let modal=egui::Modal::new(egui::Id::new("row_menu_parameters")).show(ctx,|ui| {
            ui.set_width(430.0);
            ui.heading(self.title());
            ui.add_enabled_ui(!busy,|ui| {
                match self.kind {
                    RowDialogKind::GoTo => { ui.label(t("Table row number", "表中行号")); ui.add(egui::DragValue::new(&mut self.row).range(1..=snapshot.page.total.max(1))); }
                    RowDialogKind::Random => {
                        ui.horizontal(|ui| {ui.radio_value(&mut self.use_percent,false,t("Number of rows", "行数"));ui.add_enabled(!self.use_percent,egui::DragValue::new(&mut self.count).range(0..=snapshot.page.total));});
                        ui.horizontal(|ui| {ui.radio_value(&mut self.use_percent,true,t("Percentage", "百分比"));ui.add_enabled(self.use_percent,egui::DragValue::new(&mut self.percent).range(0.0..=100.0).suffix("%"));});
                        ui.horizontal(|ui| {ui.label(t("Random seed", "随机种子"));ui.add(egui::DragValue::new(&mut self.seed).range(0..=i32::MAX as u64));});
                    }
                    RowDialogKind::Duplicates | RowDialogKind::Dominant => {
                        ui.label(if self.kind==RowDialogKind::Dominant {t("Select rows that no other row improves in every chosen direction. Missing values are omitted.", "选择没有其他行在所有指定方向上均更优的行；跳过缺失值。")} else {t("Compare these columns to find repeated rows.", "比较以下列，查找重复行。")});
                        egui::ScrollArea::vertical().max_height(260.0).show(ui,|ui| {
                            for col in &snapshot.columns {
                                if self.kind==RowDialogKind::Dominant && col.data_type!="Numeric" {continue;}
                                ui.horizontal(|ui| {
                                    let mut on=self.columns.contains(&col.name);
                                    if ui.checkbox(&mut on,&col.name).changed() {
                                        if on {self.columns.push(col.name.clone());self.directions.push("max".into());}
                                        else if let Some(i)=self.columns.iter().position(|c| *c==col.name) {self.columns.remove(i);self.directions.remove(i);}
                                    }
                                    if self.kind==RowDialogKind::Dominant {if let Some(i)=self.columns.iter().position(|c| *c==col.name) {
                                        egui::ComboBox::from_id_salt(("row_dominance",&col.name)).selected_text(if self.directions[i]=="max" {t("Maximize", "最大化")} else {t("Minimize", "最小化")}).show_ui(ui,|ui| {
                                            ui.selectable_value(&mut self.directions[i],"max".into(),t("Maximize", "最大化"));
                                            ui.selectable_value(&mut self.directions[i],"min".into(),t("Minimize", "最小化"));
                                        });
                                    }}
                                });
                            }
                        });
                        if self.kind==RowDialogKind::Duplicates {ui.checkbox(&mut self.include_first,t("Include the first row in each duplicate group", "包括每组重复行中的第一行"));}
                    }
                    RowDialogKind::NameSelection => {
                        for (label, value) in [(t("New column name", "新列名"),&mut self.name),(t("Selected rows", "选定行的值"),&mut self.selected_label),(t("Other rows", "其他行的值"),&mut self.unselected_label)] {
                            ui.horizontal(|ui| {ui.label(label);ui.text_edit_singleline(value);});
                        }
                    }
                    RowDialogKind::ColorByColumn => {
                        let mut column=self.columns.first().cloned().unwrap_or_default();
                        egui::ComboBox::from_id_salt("row_color_column").selected_text(&column).width(280.0).show_ui(ui,|ui| {
                            for col in &snapshot.columns {ui.selectable_value(&mut column,col.name.clone(),&col.name);}
                        });
                        self.columns=vec![column];
                        ui.checkbox(&mut self.assign_color,t("Colors", "颜色"));ui.checkbox(&mut self.assign_marker,t("Markers", "标记"));
                        ui.label(t("Rows with the same value receive the same color or marker.", "相同列值的行将获得相同颜色或标记。"));
                    }
                    RowDialogKind::Move => {
                        for (key,label) in [("start",t("At start", "移至开始")),("end",t("At end", "移至末尾")),("after",t("After row", "移至此行之后"))] {ui.radio_value(&mut self.destination,key.into(),label);}
                        ui.add_enabled(self.destination=="after",egui::DragValue::new(&mut self.row).range(1..=snapshot.page.total.max(1)));
                    }
                }
                ui.separator();
                let valid=match self.kind {
                    RowDialogKind::NameSelection=>!self.name.trim().is_empty() && !snapshot.columns.iter().any(|c| c.name==self.name),
                    RowDialogKind::Dominant|RowDialogKind::Duplicates=>!self.columns.is_empty(),
                    RowDialogKind::ColorByColumn=>!self.columns.is_empty() && (self.assign_color||self.assign_marker),
                    _=>true,
                };
                ui.horizontal(|ui| {
                    if ui.add_enabled(valid,egui::Button::new(t("OK", "确定"))).clicked() {request=Some(self.request(snapshot));open=false;}
                    if ui.button(t("Cancel", "取消")).clicked() {open=false;}
                });
            });
        });
        if !busy && modal.should_close() {
            open = false;
        }
        (request, open)
    }
}
