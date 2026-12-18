// Shared red-triangle menus and their window integration.
impl Workbench {
    fn menu_columns(&self) -> Vec<String> {
        self.snapshot
            .columns
            .iter()
            .filter(|c| {
                self.selected_columns.contains(&c.name)
                    || self.selected_columns.is_empty() && c.name == self.selected_column
            })
            .map(|c| c.name.clone())
            .collect()
    }
    fn rows_menu(&mut self, ui: &mut Ui) {
        let columns = self.menu_columns();
        let row = self.selected_cell.map_or(0, |(r, _)| r);
        let mut action = None;
        ui.add_enabled_ui(!self.busy, |ui| {
            action =
                crate::row_menu::menu(ui, &self.snapshot, row, &columns, &mut self.row_menu_filter);
        });
        if let Some(action) = action {
            self.apply_row_action(action);
        }
    }
    /// Carry out a Rows command chosen from the menu bar or a red-triangle menu.
    fn apply_row_action(&mut self, action: crate::row_menu::RowMenuAction) {
        use crate::row_menu::RowMenuAction::*;
        let columns = self.menu_columns();
        let row = self.selected_cell.map_or(0, |(r, _)| r);
        self.modal_view = self.tab;
        match action {
            Request(request) => self.submit(request),
            Dialog(kind) => {
                self.row_menu_dialog = Some(crate::row_menu::RowMenuDialog::new(
                    kind,
                    &self.snapshot,
                    row,
                    &columns,
                ))
            }
            RowEditor => self.open_row_editor(row.max(1)),
            AddRows => self.add_rows = Some(1),
            DeleteRows => self.submit(if self.snapshot.rows_panel.selected > 0 {
                native!({"op":"delete_rows","selected":true})
            } else {
                native!({"op":"delete_rows","rows":[row.max(1)]})
            }),
            RowFilter => {
                self.row_filter = Some(crate::row_filter::RowFilter::new(
                    &self.snapshot,
                    &self.selected_column,
                ))
            }
            DataFilter => self.open_data_filter(),
            RowStatistics => self.open_row_statistics(),
            TableFilter => self.open_table_filter(&self.selected_column.clone()),
        }
    }
    fn columns_menu(&mut self, ui: &mut Ui) {
        let names = self.menu_columns();
        let mut action = None;
        ui.add_enabled_ui(!self.busy, |ui| {
            action =
                crate::column_menu::menu(ui, &self.snapshot, &names, &mut self.column_menu_filter);
        });
        if let Some(action) = action {
            self.apply_column_action(action);
        }
    }
    /// Carry out a Cols command chosen from the menu bar or a red-triangle menu.
    fn apply_column_action(&mut self, action: crate::column_menu::Action) {
        use crate::column_menu::Action::*;
        let names = self.menu_columns();
        self.modal_view = self.tab;
        match action {
            Request(r) => self.submit(r),
            Dialog(kind) => {
                let names = if matches!(kind, "manager" | "goto") {
                    self.snapshot
                        .columns
                        .iter()
                        .map(|c| c.name.clone())
                        .collect()
                } else {
                    names
                };
                let dialog = crate::column_menu::Dialog::new(kind, &self.snapshot, names);
                let request = dialog.source_request();
                self.column_dialog = Some(dialog);
                self.submit(request);
            }
            Select(action) => {
                if action == "invert" {
                    self.selected_columns = self
                        .snapshot
                        .columns
                        .iter()
                        .filter(|c| !names.contains(&c.name))
                        .map(|c| c.name.clone())
                        .collect();
                    self.selected_column = self
                        .snapshot
                        .columns
                        .iter()
                        .find(|c| self.selected_columns.contains(&c.name))
                        .map(|c| c.name.clone())
                        .unwrap_or_default();
                    self.selected_cell = None;
                } else if !names.is_empty() {
                    let index = names
                        .iter()
                        .position(|n| n == &self.selected_column)
                        .unwrap_or(0);
                    let next = if action == "next" {
                        (index + 1) % names.len()
                    } else {
                        (index + names.len() - 1) % names.len()
                    };
                    self.focus_column(&names[next]);
                }
            }
            New => self.new_column = Some((String::new(), true)),
            Formula => self.open_formula_editor(),
            Delete => self.submit(native!({"op":"delete_columns","columns":names})),
            ResetWidth => {
                for name in names {
                    self.column_width_apply.insert(name, TABLE_COLUMN_WIDTH);
                }
            }
        }
    }
    fn focus_column(&mut self, name: &str) {
        if let Some(index) = self.snapshot.columns.iter().position(|c| c.name == name) {
            self.selected_column = name.into();
            self.selected_cell = Some((self.selected_cell.map_or(1, |(r, _)| r), index));
            self.grid_scroll_column = Some(name.into());
            self.focus_grid = true;
        }
    }
    fn open_formula_editor(&mut self) {
        self.modal_view = self.tab;
        let editor = crate::formula_editor::FormulaEditor::new(
            &self.snapshot,
            if self.selected_column.is_empty() {
                None
            } else {
                Some(self.selected_column.as_str())
            },
        );
        let request = editor.source_request();
        self.formula_editor = Some(editor);
        self.submit(request);
    }
    fn table_option(&mut self, key: &str, value: bool) {
        self.submit(native!({"op":"table_options","action":"set","table_generation":self.snapshot.table_generation,"key":key,"value":value}));
    }
    fn table_options_menu(&mut self, ui: &mut Ui) {
        ui.set_min_width(235.0);
        ui.add(
            egui::TextEdit::singleline(&mut self.table_menu_filter)
                .hint_text(t("Filter", "过滤器"))
                .desired_width(220.0),
        );
        let filter = self.table_menu_filter.to_lowercase();
        let visible = |label: &str| filter.is_empty() || label.to_lowercase().contains(&filter);
        ui.add_enabled_ui(!self.busy, |ui| {
            ui.menu_button(t("Tables","表"), |ui| {
                for command in crate::table_menu::Command::ALL {
                    if visible(command.label()) && menu(ui,command.label(),"") {self.open_table_command(command);}
                }
            });
            ui.separator();
            for (key,label) in [("suppress_formulas",t("Suppress Formula Evaluation","禁止公式计算")),
                ("locked",t("Lock Data Table","锁定数据表")),("compress",t("Compress File When Saved","保存时压缩文件"))] {
                let mut value=self.snapshot.table_options[key]==true;
                if visible(label) && ui.checkbox(&mut value,label).changed() {self.table_option(key,value);}
            }
            ui.menu_button(t("Display Options","显示选项"), |ui| {
                self.summary_controls(ui);
                ui.separator();
                for (key,label) in [("header_tags",t("Show Header Tags","显示标题标记")),
                    ("header_groups",t("Show Header Groups","显示标题组")),
                    ("filter_icons",t("Show Header Filter Icons","显示标题过滤器图标"))] {
                    let mut value=self.snapshot.table_options[key].as_bool().unwrap_or(true);
                    if ui.checkbox(&mut value,label).changed() {self.table_option(key,value);}
                }
            });
            let label=t("Disable Undo","禁用撤销"); let mut value=self.snapshot.table_options["disable_undo"]==true;
            if visible(label) && ui.checkbox(&mut value,label).changed() {self.table_option("disable_undo",value);}
            ui.separator();
            for (data,label) in [(true,t("Copy Table Script","复制表脚本")),(false,t("Copy Table Script (No Data)","复制表脚本（无数据）"))] {
                if visible(label) && menu(ui,label,"") {self.submit(native!({"op":"table_options","action":"copy_script","table_generation":self.snapshot.table_generation,"data":data}));}
            }
            let label=t("Rerun Formulas","重新运行公式");
            if visible(label) && menu(ui,label,"") {self.submit(native!({"op":"table_options","action":"rerun_formulas","table_generation":self.snapshot.table_generation}));}
        });
    }
    fn table_command_dialogs(&mut self, ctx: &egui::Context) {
        if let Some(mut dialog) = self.column_dialog.take() {
            let (request, focus, open) = dialog.show(ctx, &self.snapshot, self.busy);
            if open {
                self.column_dialog = Some(dialog);
            }
            if let Some(name) = focus {
                self.selected_columns = HashSet::from([name.clone()]);
                self.focus_column(&name);
            }
            if let Some(request) = request {
                self.submit(request);
            }
        }
        if let Some(mut dialog) = self.row_menu_dialog.take() {
            let (request, open) = dialog.show(ctx, &self.snapshot, self.busy);
            if open {
                self.row_menu_dialog = Some(dialog);
            }
            if let Some(request) = request {
                self.submit(request);
            }
        }
        if cfg!(test) {
            if let Some(mut editor) = self.formula_editor.take() {
                let (request, open) = editor.show(ctx, &self.snapshot, self.busy);
                if open {
                    self.formula_editor = Some(editor);
                }
                if let Some(request) = request {
                    self.submit(request);
                }
            }
        }
    }
}
