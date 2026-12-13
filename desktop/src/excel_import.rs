//! Excel import settings and preview. Layout and Chinese labels follow the
//! two JMP Pro 19 wizard pages supplied by the user on 2026-11-11. This is an
//! independent egui implementation; no JMP executable is loaded or called.
use crate::{i18n::t, native, payload::Value};
use eframe::egui;
use egui_extras::{Column, TableBuilder};

#[derive(Clone, Debug, PartialEq, Eq)]
struct Settings {
    headers: bool,
    header_start: u32,
    header_rows: u32,
    data_start: u32,
    data_column: u32,
    data_end: u32,
    column_end: u32,
    replicate_merged: bool,
    skip_hidden_rows: bool,
    skip_hidden_columns: bool,
    suppress_empty_columns: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            headers: true,
            header_start: 1,
            header_rows: 1,
            data_start: 2,
            data_column: 1,
            data_end: 0,
            column_end: 0,
            replicate_merged: true,
            skip_hidden_rows: true,
            skip_hidden_columns: true,
            suppress_empty_columns: true,
        }
    }
}

impl Settings {
    fn value(&self) -> Value {
        native!({
            "headers":self.headers,"header_start":self.header_start,
            "header_rows":self.header_rows,"data_start":self.data_start,
            "data_column":self.data_column,"data_end":self.data_end,
            "column_end":self.column_end,"replicate_merged":self.replicate_merged,
            "skip_hidden_rows":self.skip_hidden_rows,"skip_hidden_columns":self.skip_hidden_columns,
            "suppress_empty_columns":self.suppress_empty_columns
        })
    }

    fn error(&self) -> Option<&'static str> {
        if self.headers && self.header_start.saturating_add(self.header_rows) > self.data_start {
            Some(t(
                "The data must start after the column header rows.",
                "数据起始行必须位于列标题行之后。",
            ))
        } else if self.data_end != 0 && self.data_end < self.data_start {
            Some(t(
                "The last data row must be at or after the first data row.",
                "数据结束行不能早于数据起始行。",
            ))
        } else if self.column_end != 0 && self.column_end < self.data_column {
            Some(t(
                "The last data column must be at or after the first data column.",
                "数据结束列不能早于数据起始列。",
            ))
        } else {
            None
        }
    }
}

struct Preview {
    columns: Vec<String>,
    rows: Vec<Vec<String>>,
    total_rows: u64,
    total_columns: u64,
    source_rows: Vec<u64>,
    truncated: bool,
    revision: u64,
}

/// Keep discrete factors compact while allowing space for decimal responses.
/// Only a bounded sample affects the initial size; users can resize every column.
fn preview_column_widths(ui: &egui::Ui, preview: &Preview) -> Vec<f32> {
    let font = egui::TextStyle::Body.resolve(ui.style());
    let measure = |text: &str| {
        ui.painter()
            .layout_no_wrap(text.into(), font.clone(), ui.visuals().text_color())
            .size()
            .x
    };
    let units = |text: &str| {
        text.chars()
            .map(|c| if c.is_ascii() { 1 } else { 2 })
            .sum::<usize>()
    };
    preview
        .columns
        .iter()
        .enumerate()
        .map(|(column, name)| {
            // A title such as "Culture Day" can occupy two lines. Avoid
            // forcing short data columns to the width of that whole title.
            let header = name
                .split_whitespace()
                .max_by_key(|word| units(word))
                .unwrap_or(name);
            let sample = preview
                .rows
                .iter()
                .take(50)
                .filter_map(|row| row.get(column))
                .map(|value| {
                    value
                        .chars()
                        .take(if value.parse::<f64>().is_ok() { 18 } else { 24 })
                        .collect::<String>()
                })
                .max_by_key(|value| units(value))
                .unwrap_or_default();
            let minimum = if header.chars().count() >= 4 {
                60.0
            } else {
                52.0
            };
            let width = (measure(header).max(measure(&sample)) + 18.0).clamp(minimum, 140.0);
            (width / 4.0).ceil() * 4.0
        })
        .collect()
}

pub struct ExcelImport {
    pub path: String,
    pub generation: u64,
    sheets: Vec<String>,
    sheet: String,
    settings: Settings,
    page: usize,
    loaded: bool,
    auto_update: bool,
    show_all_rows: bool,
    revision: u64,
    pending_preview: Option<u64>,
    queue_preview: bool,
    manual_refresh: bool,
    preview: Option<Preview>,
    error: Option<String>,
    help: bool,
    column_widths: std::collections::HashMap<(String, String), f32>,
}

impl ExcelImport {
    pub fn new(path: String, generation: u64) -> Self {
        Self {
            path,
            generation,
            sheets: vec![],
            sheet: String::new(),
            settings: Settings::default(),
            page: 0,
            loaded: false,
            auto_update: true,
            show_all_rows: true,
            revision: 0,
            pending_preview: None,
            queue_preview: false,
            manual_refresh: false,
            preview: None,
            error: None,
            help: false,
            column_widths: Default::default(),
        }
    }

    pub fn request_source(&self) -> Value {
        native!({"op":"excel_import_source","path":self.path,"table_generation":self.generation})
    }

    /// Accept only the workbook requested for this table generation. The first
    /// idle show() then requests its initial preview.
    pub fn receive_source(&mut self, data: &Value) -> bool {
        if self.loaded
            || data["path"] != self.path.as_str()
            || data["table_generation"].as_u64() != Some(self.generation)
        {
            return false;
        }
        let Some(sheets) = data["sheets"].as_array() else {
            return false;
        };
        self.sheets = sheets
            .iter()
            .filter_map(|s| s.as_str().map(str::to_owned))
            .collect();
        self.sheet = self.sheets.first().cloned().unwrap_or_default();
        self.loaded = true;
        self.changed();
        self.error = if self.sheets.is_empty() {
            Some(
                t(
                    "This workbook contains no worksheets.",
                    "该工作簿中没有工作表。",
                )
                .into(),
            )
        } else {
            None
        };
        true
    }

    fn changed(&mut self) {
        self.revision += 1;
        self.pending_preview = None;
        self.queue_preview = true;
        self.error = None;
    }

    fn request(&self, op: &str) -> Value {
        native!({"op":op,"path":self.path,"sheet":self.sheet,
            "settings":self.settings.value(),"show_all_rows":self.show_all_rows,
            "table_generation":self.generation,"revision":self.revision})
    }

    pub fn request_preview(&mut self) -> Option<Value> {
        if !self.loaded || self.sheet.is_empty() || self.settings.error().is_some() {
            return None;
        }
        // Even an explicit refresh receives a fresh token, so a late reply to
        // a previous request cannot replace the current preview.
        self.revision += 1;
        self.pending_preview = Some(self.revision);
        self.queue_preview = false;
        self.manual_refresh = false;
        self.error = None;
        Some(self.request("excel_import_preview"))
    }

    pub fn receive_preview(&mut self, data: &Value) -> bool {
        if data["path"] != self.path.as_str()
            || data["sheet"] != self.sheet.as_str()
            || data["table_generation"].as_u64() != Some(self.generation)
            || data["revision"].as_u64() != self.pending_preview
            || self.pending_preview != Some(self.revision)
            || data["settings"] != self.settings.value()
        {
            return false;
        }
        // Older bridges need not echo this preview-only flag; when supplied it
        // must agree. Revision matching still makes changing the flag safe.
        if !data["show_all_rows"].is_null() && data["show_all_rows"] != self.show_all_rows {
            return false;
        }
        let (Some(columns), Some(rows), Some(total_rows), Some(total_columns)) = (
            data["columns"].as_array(),
            data["rows"].as_array(),
            data["total_rows"].as_u64(),
            data["total_columns"].as_u64(),
        ) else {
            return false;
        };
        if columns.iter().any(|c| c.as_str().is_none())
            || total_columns != columns.len() as u64
            || total_rows < rows.len() as u64
            || rows.iter().any(|r| {
                r.as_array().is_none_or(|cells| {
                    cells.len() != columns.len() || cells.iter().any(|c| c.as_str().is_none())
                })
            })
        {
            return false;
        }
        let source_rows = if data["source_rows"].is_null() {
            vec![]
        } else {
            let Some(source) = data["source_rows"].as_array() else {
                return false;
            };
            if source.len() != rows.len()
                || source.iter().any(|row| row.as_u64().is_none_or(|n| n == 0))
            {
                return false;
            }
            source.iter().map(|row| row.as_u64().unwrap()).collect()
        };
        if !data["preview_truncated"].is_null() && data["preview_truncated"].as_bool().is_none() {
            return false;
        }
        self.preview = Some(Preview {
            columns: columns.iter().map(ToString::to_string).collect(),
            rows: rows
                .iter()
                .map(|r| {
                    r.as_array()
                        .unwrap()
                        .iter()
                        .map(ToString::to_string)
                        .collect()
                })
                .collect(),
            total_rows,
            total_columns,
            source_rows,
            truncated: data["preview_truncated"]
                .as_bool()
                .unwrap_or(total_rows > rows.len() as u64),
            revision: self.revision,
        });
        self.pending_preview = None;
        self.error = None;
        true
    }

    /// An engine failure leaves the settings and any previous preview visible.
    /// It does not schedule an automatic retry loop.
    pub fn receive_error(&mut self, message: &str) {
        self.pending_preview = None;
        self.queue_preview = false;
        self.manual_refresh = false;
        self.error = Some(message.into());
    }

    /// Controls remain usable during a read. Ignore errors from a superseded
    /// request just as we ignore its preview, so the latest edit still refreshes.
    pub fn receive_request_error(&mut self, request: Option<&Value>, message: &str) {
        let Some(request) = request else { return; };
        if request["path"] != self.path.as_str()
            || request["table_generation"].as_u64() != Some(self.generation)
            || (request["op"] == "excel_import_preview"
                && (request["revision"].as_u64() != Some(self.revision)
                    || self.pending_preview != Some(self.revision)))
        {
            return;
        }
        self.receive_error(message);
    }

    pub fn is_ready(&self) -> bool {
        self.error.is_none()
            && self.pending_preview.is_none()
            && self.settings.error().is_none()
            && self.preview.as_ref().is_some_and(|p| {
                p.revision == self.revision && p.total_rows > 0 && p.total_columns > 0
            })
    }

    pub fn request_import(&self) -> Option<Value> {
        self.is_ready().then(|| self.request("excel_import_run"))
    }

    fn sheet_list(&mut self, ui: &mut egui::Ui, height: f32) {
        ui.label(t("Worksheets", "工作表"));
        ui.group(|ui| {
            ui.set_min_width(200.0);
            ui.strong(t("Select a worksheet to open", "选择要打开的工作表"));
            egui::ScrollArea::vertical()
                .id_salt("excel_worksheets")
                .max_height(height.max(50.0))
                .show(ui, |ui| {
                    for sheet in &self.sheets {
                        ui.selectable_value(&mut self.sheet, sheet.clone(), sheet);
                    }
                });
            ui.small(t("Import one worksheet at a time.", "每次导入一个工作表。"));
        });
    }

    fn preview_grid(&mut self, ui: &mut egui::Ui, height: f32) {
        ui.label(t("Data Preview", "数据预览"));
        ui.group(|ui| {
            ui.set_min_width(ui.available_width());
            ui.set_min_height(height);
            let Some(preview) = &self.preview else {
                ui.label(if self.loaded {
                    t("Preparing preview…", "正在准备预览…")
                } else {
                    t("Reading workbook…", "正在读取工作簿…")
                });
                return;
            };
            let text_height = ui.text_style_height(&egui::TextStyle::Body);
            let row_height = (text_height + 3.0).max(21.0);
            let header_height = if preview.columns.iter().any(|name| name.split_whitespace().count() > 1) {
                text_height * 2.0 + 4.0
            } else {row_height + 4.0};
            let widths = preview_column_widths(ui, preview);
            egui::ScrollArea::horizontal()
                .id_salt("excel_preview_horizontal")
                .auto_shrink([false, false])
                .max_height(height)
                .show(ui, |ui| {
                    let table_salt = ("excel_preview_table", &self.sheet);
                    let table_id = ui.id().with(egui::Id::new(table_salt));
                    let fitted: Vec<_> = preview.columns.iter().enumerate().map(|(i, name)| {
                        crate::table_layout::header_boundary_double_clicked(ui, table_id, i + 1, header_height)
                            .then(|| crate::table_layout::fit_values(ui.ctx(), crate::table_layout::fit_header(ui.ctx(), name),
                                preview.rows.iter().filter_map(|row| row.get(i)).map(String::as_str), false))
                    }).collect();
                    let mut table = TableBuilder::new(ui)
                        .id_salt(table_salt)
                        .striped(true)
                        .resizable(true)
                        .auto_shrink([false, false])
                        .min_scrolled_height((height - header_height - 18.0).max(50.0))
                        .max_scroll_height((height - header_height - 18.0).max(50.0))
                        .cell_layout(egui::Layout::left_to_right(egui::Align::Center))
                        .column(Column::exact(45.0).resizable(false));
                    for (i, width) in widths.into_iter().enumerate() {
                        let width = self.column_widths.get(&(self.sheet.clone(), preview.columns[i].clone())).copied().unwrap_or(width);
                        table = table.column(if let Some(width) = fitted[i] {
                            Column::exact(width).resizable(true)
                        } else { Column::initial(width).at_least(42.0).clip(true) });
                    }
                    table
                        .header(header_height, |mut header| {
                            header.col(|ui| {
                                ui.strong("#").on_hover_text(t(
                                    "Imported row number. Hover over a row number to see its source Excel row.",
                                    "导入后的行号；悬停在行号上可查看 Excel 原始行号。",
                                ));
                            });
                            for name in &preview.columns {
                                header.col(|ui| {
                                    // Preserve existing widths even when an option adds/removes columns.
                                    self.column_widths.insert((self.sheet.clone(), name.clone()), ui.max_rect().width());
                                    ui.add(egui::Label::new(egui::RichText::new(name).strong()).wrap()).on_hover_text(name);
                                });
                            }
                        })
                        .body(|body| {
                            body.rows(row_height, preview.rows.len(), |mut row| {
                                let i = row.index();
                                row.col(|ui| {
                                    let number = ui.weak((i + 1).to_string());
                                    if let Some(source_row) = preview.source_rows.get(i) {
                                        number.on_hover_text(format!(
                                            "{}: {source_row}",
                                            t("Source Excel row", "Excel 原始行号")
                                        ));
                                    }
                                });
                                for cell in &preview.rows[i] {
                                    row.col(|ui| {
                                        ui.add(egui::Label::new(cell).truncate()).on_hover_text(cell);
                                    });
                                }
                            });
                        });
                });
        });
        let footer_height = ui.text_style_height(&egui::TextStyle::Body) * 2.0 + ui.spacing().item_spacing.y;
        ui.allocate_ui_with_layout(egui::vec2(ui.available_width(), footer_height),
            egui::Layout::top_down(egui::Align::Min), |ui| {
            ui.set_min_height(footer_height);
            if let Some(p) = &self.preview {
            ui.add(egui::Label::new(format!(
                "{}: {} / {}    {}: {}",
                t("Rows shown", "显示的行"),
                p.rows.len(),
                p.total_rows,
                t("Columns", "列数"),
                p.total_columns
            )).truncate());
            if p.truncated {
                let note = format!(
                    "{} {} {} {} {}",
                    t("Preview shows the first", "预览仅显示前"),
                    p.rows.len(),
                    t("rows; import will include all", "行；导入仍包含全部"),
                    p.total_rows,
                    t("rows.", "行。")
                );
                ui.add(egui::Label::new(egui::RichText::new(&note).small()).truncate()).on_hover_text(note);
            }
            }
        });
    }

    fn settings_ui(&mut self, ui: &mut egui::Ui) {
        ui.label(t("Individual Worksheet Settings", "单个工作表设置"));
        ui.group(|ui| {
            ui.set_min_width(255.0);
            if self.page == 0 {
                ui.checkbox(
                    &mut self.settings.headers,
                    t("Worksheet has column headers", "工作表包含列标题"),
                );
                egui::Grid::new("excel_headers")
                    .spacing([8.0, 8.0])
                    .show(ui, |ui| {
                        ui.add_enabled_ui(self.settings.headers, |ui| {
                            ui.add(
                                egui::DragValue::new(&mut self.settings.header_start)
                                    .range(1..=1_048_576),
                            );
                        });
                        ui.label(t("Column headers start on row", "列标题起始于行"));
                        ui.end_row();
                        ui.add_enabled_ui(self.settings.headers, |ui| {
                            ui.add(
                                egui::DragValue::new(&mut self.settings.header_rows)
                                    .range(1..=1_048_576),
                            );
                        });
                        ui.label(t("Number of rows with column headers", "带列标题的行数"));
                        ui.end_row();
                        ui.add(
                            egui::DragValue::new(&mut self.settings.data_start)
                                .range(1..=1_048_576),
                        );
                        ui.label(t("Data starts on row", "数据起始于行"));
                        ui.end_row();
                        ui.add(
                            egui::DragValue::new(&mut self.settings.data_column).range(1..=16_384),
                        );
                        ui.label(t("Data starts on column", "数据起始于列"));
                        ui.end_row();
                    });
            } else {
                ui.checkbox(
                    &mut self.settings.replicate_merged,
                    t("Replicate data in spanned rows", "复制跨行中的数据"),
                )
                .on_hover_text(t(
                    "Fill merged cells using the top-left cell value.",
                    "用合并区域左上角单元格的值填充该区域。",
                ));
                ui.checkbox(
                    &mut self.settings.skip_hidden_rows,
                    t("Suppress hidden rows", "禁止隐藏行"),
                )
                .on_hover_text(t(
                    "Do not import rows hidden in Excel.",
                    "不导入 Excel 中已隐藏的行。",
                ));
                ui.checkbox(
                    &mut self.settings.skip_hidden_columns,
                    t("Suppress hidden columns", "禁止隐藏列"),
                )
                .on_hover_text(t(
                    "Do not import columns hidden in Excel.",
                    "不导入 Excel 中已隐藏的列。",
                ));
                ui.checkbox(
                    &mut self.settings.suppress_empty_columns,
                    t("Suppress empty columns", "隐藏空列"),
                )
                .on_hover_text(t(
                    "Do not import columns with no headers or data in the selected region.",
                    "不导入所选区域内既无列标题又无数据的列。",
                ));
                egui::Grid::new("excel_ends")
                    .spacing([8.0, 8.0])
                    .show(ui, |ui| {
                        ui.add(
                            egui::DragValue::new(&mut self.settings.data_end).range(0..=1_048_576),
                        );
                        ui.label(t("Data ends on row", "数据结束于行"));
                        ui.end_row();
                        ui.add(
                            egui::DragValue::new(&mut self.settings.column_end).range(0..=16_384),
                        );
                        ui.label(t("Data ends on column", "数据结束于列"));
                        ui.end_row();
                    });
                ui.small(t(
                    "0 = detect the last row or column automatically.",
                    "0 表示自动识别最后一行或列。",
                ));
            }
        });
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool, importing: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut request = None;
        let mut refresh = false;
        let mut import = false;
        let before = (
            self.settings.clone(),
            self.sheet.clone(),
            self.show_all_rows,
        );
        let area = ctx.content_rect();
        let width = (area.width() - 42.0).clamp(300.0, 1680.0);
        let height = (area.height() - 42.0).max(250.0);
        let status_height = egui::TextStyle::Body.resolve(&ctx.style()).size.max(16.0) + 8.0;
        let preview_height = (height - 420.0).clamp(145.0, 680.0);
        let modal = egui::Modal::new(egui::Id::new("excel_import_wizard")).show(ctx, |ui| {
            ui.set_width(width);
                ui.set_height(height);
            ui.heading(t("Excel Import Wizard", "Excel 导入向导"));
            ui.add(egui::Label::new(&self.path).truncate()).on_hover_text(&self.path);
            ui.separator();
            egui::ScrollArea::vertical()
                .id_salt("excel_wizard_body")
                    .auto_shrink([false, false])
                .max_height((height - 112.0 - status_height).max(110.0))
                .show(ui, |ui| {
                    ui.add_enabled_ui(!importing, |ui| {
                        if width >= 840.0 {
                            ui.horizontal_top(|ui| {
                                ui.allocate_ui_with_layout(
                                    egui::vec2(width - 258.0, preview_height + 65.0),
                                    egui::Layout::top_down(egui::Align::Min),
                                    |ui| self.preview_grid(ui, preview_height),
                                );
                                ui.vertical(|ui| self.sheet_list(ui, preview_height - 45.0));
                            });
                        } else {
                            self.sheet_list(ui, 80.0);
                            self.preview_grid(ui, preview_height);
                        }
                        ui.add_space(10.0);
                        ui.horizontal_wrapped(|ui| {
                            ui.vertical(|ui| self.settings_ui(ui));
                            ui.vertical(|ui| {
                                ui.label(t("Preview Grid Refresh", "预览窗格刷新"));
                                ui.group(|ui| {
                                    ui.checkbox(&mut self.auto_update, t("Update settings on any change", "对任意更改更新设置"));
                                    refresh = ui.add_enabled(self.loaded && self.settings.error().is_none(),
                                        egui::Button::new(t("Update Now", "立即更新"))).clicked();
                                    ui.checkbox(&mut self.show_all_rows, t("Show all rows", "显示所有行"));
                                });
                            });
                        });
                    });
                    if self.help {
                        ui.group(|ui| {
                            ui.label(t("Select a worksheet, set the header and data positions, then inspect the preview before importing.",
                                "选择工作表，设置列标题和数据位置，核对预览后点击“导入”。"));
                            ui.label(t("Next shows merged-cell, hidden-row/column and end-of-range settings. Cancelling keeps the current table.",
                                "“下一步”设置合并单元格、隐藏行列和数据结束位置。“取消”保留当前数据表。"));
                            ui.small(t("This wizard imports one worksheet. Worksheet concatenation and treating multiple column header lines as hierarchies are not available yet. Hierarchies reorganize header information into table rows.",
                                "当前每次导入一个工作表；暂未提供工作表拼接和“将多个列标题行按层次分开”。后者会将标题层次中的信息重组到数据行中。"));
                        });
                    }
                });
            // Refresh/error messages occupy a reserved line outside the body.
            // Their appearance must not shift settings or resize/recenter the modal.
            ui.allocate_ui_with_layout(egui::vec2(width, status_height),
                egui::Layout::left_to_right(egui::Align::Center), |ui| {
                ui.set_min_height(status_height);
                if let Some(error) = self.settings.error().or(self.error.as_deref()) {
                    ui.add(egui::Label::new(egui::RichText::new(error).color(ui.visuals().error_fg_color)).truncate())
                        .on_hover_text(error);
                } else if busy {
                    ui.spinner();
                    ui.add(egui::Label::new(if importing {
                        t("Importing Excel data…", "正在导入 Excel 数据…")
                    } else if self.loaded {
                        t("Updating preview…", "正在更新预览…")
                    } else {
                        t("Opening workbook…", "正在打开工作簿…")
                    }).truncate());
                } else if self.preview.is_some() && !self.is_ready() {
                    ui.add(egui::Label::new(t("Update the preview before importing.", "更新预览后才能导入。")).truncate());
                }
            });
            ui.separator();
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center).with_main_wrap(true), |ui| {
                if ui.button(t("Help", "帮助")).clicked() { self.help = !self.help; }
                if ui.add_enabled(!importing, egui::Button::new(t("Cancel", "取消"))).clicked() { open = false; }
                if ui.add_enabled(!busy && self.is_ready() && before == (self.settings.clone(), self.sheet.clone(), self.show_all_rows),
                    egui::Button::new(t("Import", "导入"))).clicked() { import = true; }
                if ui.add_enabled(!importing && self.page == 0, egui::Button::new(t("Next", "下一步"))).clicked() { self.page = 1; }
                if ui.add_enabled(!importing && self.page == 1, egui::Button::new(t("Back", "上一步"))).clicked() { self.page = 0; }
                if ui.add_enabled(!importing, egui::Button::new(t("Restore Default Settings", "恢复默认设置"))).clicked() {
                    self.settings = Settings::default();
                    self.auto_update = true;
                    self.show_all_rows = true;
                        refresh = true;
                }
            });
        });
        if before
            != (
                self.settings.clone(),
                self.sheet.clone(),
                self.show_all_rows,
            )
        {
            self.changed();
        }
        if !importing && modal.should_close() {
            open = false;
        }
        self.manual_refresh |= refresh;
        if open && !busy {
            if import {
                request = self.request_import();
            } else if self.manual_refresh || (self.queue_preview && self.auto_update) {
                request = self.request_preview();
            }
        }
        (request, open)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn source(wizard: &ExcelImport) -> Value {
        native!({"path":wizard.path,"table_generation":wizard.generation,
            "sheets":["TREM_iDOE_long_pub(D14)","Other"]})
    }

    fn preview(request: &Value) -> Value {
        let mut result = request.clone();
        result["columns"] = native!(["Block", "T1"]);
        result["rows"] = native!([["1", "-1"], ["Validation", "1"]]);
        result["total_rows"] = native!(2);
        result["total_columns"] = native!(2);
        result
    }

    fn loaded() -> ExcelImport {
        let mut wizard = ExcelImport::new("/data/day14.xlsx".into(), 19);
        assert!(wizard.receive_source(&source(&wizard)));
        wizard
    }

    #[test]
    fn requests_and_stale_workbook_or_table_replies() {
        let mut wizard = ExcelImport::new("/data/day14.xlsx".into(), 19);
        assert_eq!(wizard.request_source()["op"], "excel_import_source");
        let mut old = source(&wizard);
        old["table_generation"] = native!(18);
        assert!(!wizard.receive_source(&old));
        old = source(&wizard);
        old["path"] = native!("/other.xlsx");
        assert!(!wizard.receive_source(&old));
        assert!(wizard.receive_source(&source(&wizard)));
        assert!(!wizard.is_ready());
        let req = wizard.request_preview().unwrap();
        assert_eq!(req["sheet"], "TREM_iDOE_long_pub(D14)");
        assert_eq!(req["settings"]["headers"], true);
        assert_eq!(req["settings"]["data_start"], 2);
        assert_eq!(req["settings"]["suppress_empty_columns"], true);
        let good = preview(&req);
        for (key, value) in [
            ("path", native!("/other.xlsx")),
            ("sheet", native!("Other")),
            ("table_generation", native!(18)),
            ("revision", native!(0)),
            ("settings", native!({})),
            ("show_all_rows", native!(false)),
        ] {
            let mut bad = good.clone();
            bad[key] = value;
            assert!(!wizard.receive_preview(&bad), "accepted stale {key}");
        }
        assert!(wizard.receive_preview(&good));
        assert!(wizard.is_ready());
        let import = wizard.request_import().unwrap();
        assert_eq!(import["op"], "excel_import_run");
        assert_eq!(import["settings"], req["settings"]);
    }

    #[test]
    fn changed_settings_and_failed_refresh_cannot_import_old_preview() {
        let mut wizard = loaded();
        let req = wizard.request_preview().unwrap();
        assert!(wizard.receive_preview(&preview(&req)));
        // A failed import can invalidate the engine's cached preview without
        // changing any settings or revision on the UI side.
        wizard.receive_error("Workbook changed after preview");
        assert!(!wizard.is_ready());
        assert!(wizard.preview.is_some());
        assert!(wizard.request_import().is_none());
        let refreshed = wizard.request_preview().unwrap();
        assert!(wizard.receive_preview(&preview(&refreshed)));
        assert!(wizard.is_ready());
        wizard.settings.data_column = 2;
        wizard.changed();
        assert!(wizard.request_import().is_none());
        let next = wizard.request_preview().unwrap();
        assert!(next["revision"].as_u64() > req["revision"].as_u64());
        assert!(!wizard.receive_preview(&preview(&req)));
        wizard.receive_error("Test range error");
        assert_eq!(wizard.settings.data_column, 2);
        assert!(wizard.preview.is_some());
        assert!(!wizard.queue_preview);
        assert!(wizard.request_import().is_none());
        let retry = wizard.request_preview().unwrap();
        assert!(wizard.receive_preview(&preview(&retry)));
        assert!(wizard.is_ready());
    }

    #[test]
    fn validation_and_malformed_or_empty_preview_disable_import() {
        let mut wizard = loaded();
        wizard.settings.header_rows = 2;
        assert!(wizard.request_preview().is_none());
        wizard.settings.data_start = 3;
        wizard.settings.data_end = 2;
        assert!(wizard.request_preview().is_none());
        wizard.settings.data_end = 0;
        wizard.settings.data_column = 3;
        wizard.settings.column_end = 2;
        assert!(wizard.request_preview().is_none());
        wizard.settings.column_end = 0;
        let req = wizard.request_preview().unwrap();
        let mut bad = preview(&req);
        bad["rows"] = native!([["short"]]);
        assert!(!wizard.receive_preview(&bad));
        for invalid in [native!([2]), native!([0, 6]), native!(["2", "6"])] {
            let mut bad = preview(&req);
            bad["source_rows"] = invalid;
            assert!(!wizard.receive_preview(&bad));
        }
        let mut empty = preview(&req);
        empty["rows"] = native!([]);
        empty["total_rows"] = native!(0);
        assert!(wizard.receive_preview(&empty));
        assert!(!wizard.is_ready());
    }

    fn frame(
        wizard: &mut ExcelImport,
        ctx: &egui::Context,
        busy: bool,
    ) -> (Option<Value>, bool, String) {
        let mut result = (None, false);
        let output = ctx.run(
            egui::RawInput {
                screen_rect: Some(egui::Rect::from_min_size(
                    egui::Pos2::ZERO,
                    egui::vec2(1200.0, 900.0),
                )),
                ..Default::default()
            },
            |ctx| {
                result = wizard.show(ctx, busy, false);
            },
        );
        let text = output
            .shapes
            .iter()
            .filter_map(|shape| match &shape.shape {
                egui::Shape::Text(text) => Some(format!(
                    "{} at {:?} clip {:?}",
                    text.galley.text(),
                    text.pos,
                    shape.clip_rect
                )),
                _ => None,
            })
            .collect::<Vec<_>>()
            .join("\n");
        (result.0, result.1, text)
    }

    #[test]
    fn two_chinese_pages_keep_settings_and_manual_refresh_waits() {
        crate::i18n::set_locale(crate::i18n::Locale::SimplifiedChinese);
        let mut wizard = loaded();
        let ctx = egui::Context::default();
        let (req, open, _) = frame(&mut wizard, &ctx, false);
        assert!(open);
        let req = req.unwrap();
        let mut limited = preview(&req);
        limited["total_rows"] = native!(1200);
        limited["source_rows"] = native!([2, 6]);
        limited["preview_truncated"] = native!(true);
        assert!(wizard.receive_preview(&limited));
        assert_eq!(wizard.preview.as_ref().unwrap().source_rows, vec![2, 6]);
        let (_, _, first) = frame(&mut wizard, &ctx, false);
        assert!(first.contains("列标题起始于行"), "{first}");
        assert!(first.contains("数据起始于列"));
        assert!(first.contains("预览仅显示前 2 行；导入仍包含全部 1200 行。"));

        ctx.style_mut(|style| {
            style.interaction.tooltip_delay = 0.0;
            style.interaction.show_tooltips_only_when_still = false;
        });
        let screen = egui::Rect::from_min_size(egui::Pos2::ZERO, egui::vec2(1200.0, 900.0));
        let mut target = None;
        let mut tooltip_found = false;
        for step in 0..4 {
            let output = ctx.run(
                egui::RawInput {
                    screen_rect: Some(screen),
                    time: Some(2.0 + step as f64),
                    events: target
                        .map(|pos| vec![egui::Event::PointerMoved(pos)])
                        .unwrap_or_default(),
                    ..Default::default()
                },
                |ctx| {
                    wizard.show(ctx, false, false);
                },
            );
            let mut next_target = None;
            for shape in &output.shapes {
                if let egui::Shape::Text(text) = &shape.shape {
                    if text.galley.text() == "2" && text.pos.x < 100.0 && next_target.is_none() {
                        next_target = Some(text.galley.rect.translate(text.pos.to_vec2()).center());
                    }
                    tooltip_found |= text.galley.text() == "Excel 原始行号: 6";
                }
            }
            target = next_target;
        }
        assert!(tooltip_found, "the source Excel row was not shown on hover");
        wizard.page = 1;
        let (_, _, second) = frame(&mut wizard, &ctx, false);
        assert!(second.contains("隐藏空列"));
        assert!(second.contains("数据结束于列"));
        assert!(wizard.is_ready());
        wizard.auto_update = false;
        wizard.settings.data_column = 2;
        wizard.changed();
        assert!(frame(&mut wizard, &ctx, false).0.is_none());
        assert!(wizard.request_import().is_none());
        assert!(wizard.request_preview().is_some());
    }

    #[test]
    fn import_and_cancel_remain_visible_after_resizing() {
        crate::i18n::set_locale(crate::i18n::Locale::English);
        let mut wizard = loaded();
        let request = wizard.request_preview().unwrap();
        assert!(wizard.receive_preview(&preview(&request)));
        let ctx = egui::Context::default();
        for size in [
            egui::vec2(1600.0, 1050.0),
            egui::vec2(760.0, 600.0),
            egui::vec2(480.0, 440.0),
        ] {
            let screen = egui::Rect::from_min_size(egui::Pos2::ZERO, size);
            let mut output = egui::FullOutput::default();
            // Areas settle their centred position after size changes.
            for _ in 0..3 {
                output = ctx.run(
                    egui::RawInput {
                        screen_rect: Some(screen),
                        ..Default::default()
                    },
                    |ctx| {
                        wizard.show(ctx, false, false);
                    },
                );
            }
            for label in ["Import", "Cancel"] {
                let rect = output
                    .shapes
                    .iter()
                    .find_map(|shape| match &shape.shape {
                        egui::Shape::Text(text) if text.galley.text() == label => {
                            Some(text.galley.rect.translate(text.pos.to_vec2()))
                        }
                        _ => None,
                    })
                    .unwrap_or_else(|| panic!("{label} is missing at {size:?}"));
                assert!(
                    screen.contains_rect(rect),
                    "{label} is clipped at {size:?}: {rect:?}"
                );
            }
        }
    }
}
