//! File menu dialogs from `文件.mp4`:
//!   - `ImportMultipleDialog` (File > Import Multiple Files...)
//!   - `PublishFileDialog` (File > Publish > Publish to File...)
//!   - `PrintPreviewDialog` (File > Print Preview)
use crate::{i18n::t, model::Snapshot, native, payload::Value, preferences::Prefs};
use eframe::egui;

pub struct ImportMultipleDialog {
    pub directory: String,
    pub pattern: String,
    pub include_subfolders: bool,
    pub stack_files: bool,
    pub add_filename: bool,
    pub files: Vec<(String, String, u64, bool)>,
    pub status: String,
    pub error: String,
}

impl ImportMultipleDialog {
    pub fn new(default_dir: &str) -> Self {
        let dir = if default_dir.trim().is_empty() {
            std::env::var("JDOE_ROOT")
                .map(|r| format!("{r}/examples"))
                .unwrap_or_else(|_| "examples".into())
        } else {
            default_dir.to_owned()
        };
        Self {
            directory: dir,
            pattern: "*.csv,*.txt,*.xlsx,*.jdoe".into(),
            include_subfolders: false,
            stack_files: true,
            add_filename: true,
            files: Vec::new(),
            status: String::new(),
            error: String::new(),
        }
    }

    pub fn receive_scan(&mut self, data: &Value) {
        self.error.clear();
        self.files = data["files"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|f| {
                Some((
                    f["path"].as_str()?.to_owned(),
                    f["name"].as_str()?.to_owned(),
                    f["size"].as_u64().unwrap_or(0),
                    true,
                ))
            })
            .collect();
        self.status = format!("Found {} matching file(s).", self.files.len());
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut close = false;
        let mut request = None;
        egui::Window::new(t("Import Multiple Files", "导入多个文件"))
            .id(egui::Id::new("import_multiple_files_window"))
            .open(&mut open)
            .default_size([620.0, 440.0])
            .resizable(true)
            .show(ctx, |ui| {
                ui.add_enabled_ui(!busy, |ui| {
                    egui::Grid::new("imf_grid").num_columns(2).spacing([8.0, 6.0]).show(ui, |ui| {
                        ui.label(t("Folder:", "文件夹:"));
                        ui.add(egui::TextEdit::singleline(&mut self.directory).desired_width(420.0));
                        ui.end_row();
                        ui.label(t("File Filter:", "文件过滤器:"));
                        ui.add(egui::TextEdit::singleline(&mut self.pattern).desired_width(260.0));
                        ui.end_row();
                    });
                    ui.horizontal(|ui| {
                        ui.checkbox(&mut self.include_subfolders, t("Include subfolders", "包含子文件夹"));
                        ui.checkbox(&mut self.stack_files, t("Stack similar files", "堆叠类似文件"));
                        ui.checkbox(&mut self.add_filename, t("Add File Name column", "添加文件名列"));
                    });
                    ui.horizontal(|ui| {
                        if ui.button(t("Scan Folder", "扫描文件夹")).clicked() {
                            self.error.clear();
                            request = Some(native!({
                                "op": "import_multiple_scan",
                                "directory": self.directory.trim(),
                                "pattern": self.pattern.trim(),
                                "include_subfolders": self.include_subfolders,
                            }));
                        }
                        let selected: Vec<String> = self
                            .files
                            .iter()
                            .filter(|f| f.3)
                            .map(|f| f.0.clone())
                            .collect();
                        if ui
                            .add_enabled(!selected.is_empty(), egui::Button::new(t("Import", "导入")))
                            .clicked()
                        {
                            self.error.clear();
                            request = Some(native!({
                                "op": "import_multiple_run",
                                "files": selected,
                                "stack_files": self.stack_files,
                                "add_filename": self.add_filename,
                            }));
                            close = true;
                        }
                        if ui.button(t("Close", "关闭")).clicked() {
                            close = true;
                        }
                    });
                    if !self.error.is_empty() {
                        ui.colored_label(egui::Color32::DARK_RED, &self.error);
                    } else if !self.status.is_empty() {
                        ui.small(&self.status);
                    }
                    ui.separator();
                    egui::ScrollArea::vertical()
                        .auto_shrink([false, true])
                        .id_salt("imf_file_list")
                        .max_height(220.0)
                        .show(ui, |ui| {
                            for (_, name, size, checked) in &mut self.files {
                                ui.horizontal(|ui| {
                                    ui.checkbox(checked, name.as_str());
                                    ui.weak(format!("({size} B)"));
                                });
                            }
                        });
                });
            });
        (request, open && !close)
    }
}

pub struct PublishFileDialog {
    pub path: String,
    pub title: String,
    pub include_table: bool,
    pub status: String,
    pub error: String,
}

impl PublishFileDialog {
    pub fn new(snapshot: &Snapshot) -> Self {
        let base = if snapshot.report.ok && !snapshot.report.title.is_empty() {
            snapshot.report.title.clone()
        } else if snapshot.loaded && !snapshot.title.is_empty() {
            snapshot.title.clone()
        } else {
            "JDoE Report".into()
        };
        let safe: String = base
            .chars()
            .map(|c| if c.is_alphanumeric() || c == '-' || c == '_' { c } else { '_' })
            .collect();
        let path = std::env::temp_dir()
            .join(format!("{safe}.html"))
            .to_string_lossy()
            .into_owned();
        Self {
            path,
            title: base,
            include_table: true,
            status: String::new(),
            error: String::new(),
        }
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut close = false;
        let mut request = None;
        egui::Window::new(t("Publish to File", "发布至文件"))
            .id(egui::Id::new("publish_file_window"))
            .open(&mut open)
            .resizable(false)
            .default_width(480.0)
            .show(ctx, |ui| {
                ui.add_enabled_ui(!busy, |ui| {
                    egui::Grid::new("pub_grid").num_columns(2).spacing([8.0, 6.0]).show(ui, |ui| {
                        ui.label(t("Report Title:", "报告标题:"));
                        ui.add(egui::TextEdit::singleline(&mut self.title).desired_width(320.0));
                        ui.end_row();
                        ui.label(t("Output HTML File:", "输出 HTML 文件:"));
                        ui.add(egui::TextEdit::singleline(&mut self.path).desired_width(320.0));
                        ui.end_row();
                    });
                    ui.checkbox(&mut self.include_table, t("Include active data table preview (first 100 rows)", "包含当前数据表预览（前 100 行）"));
                    ui.add_space(6.0);
                    ui.horizontal(|ui| {
                        if ui.add_enabled(!self.path.trim().is_empty(), egui::Button::new(t("Publish HTML", "发布 HTML"))).clicked() {
                            self.error.clear();
                            request = Some(native!({
                                "op": "publish_to_file",
                                "path": self.path.trim(),
                                "title": self.title.trim(),
                                "include_table": self.include_table,
                            }));
                        }
                        if ui.button(t("Close", "关闭")).clicked() {
                            close = true;
                        }
                    });
                    if !self.error.is_empty() {
                        ui.colored_label(egui::Color32::DARK_RED, &self.error);
                    } else if !self.status.is_empty() {
                        ui.small(&self.status);
                    }
                });
            });
        (request, open && !close)
    }
}

pub enum PrintPreviewAction {
    OpenPageSetup,
    PublishHtml,
}

pub fn show_print_preview(
    ctx: &egui::Context,
    open: &mut bool,
    snapshot: &Snapshot,
    prefs: &Prefs,
) -> Option<PrintPreviewAction> {
    if !*open {
        return None;
    }
    let mut action = None;
    let mut close = false;
    egui::Window::new(t("Print Preview", "打印预览"))
        .id(egui::Id::new("print_preview_window"))
        .open(open)
        .default_size([660.0, 520.0])
        .resizable(true)
        .show(ctx, |ui| {
            ui.horizontal(|ui| {
                ui.label(format!(
                    "{}: {} | {}: {} | {}: {}%",
                    t("Paper", "纸张"),
                    prefs.paper_size,
                    t("Orientation", "方向"),
                    if prefs.landscape { t("Landscape", "横向") } else { t("Portrait", "纵向") },
                    t("Scale", "缩放"),
                    prefs.print_scale_pct
                ));
                if ui.button(t("Page Setup...", "页面设置...")).clicked() {
                    action = Some(PrintPreviewAction::OpenPageSetup);
                }
                if ui.button(t("Publish HTML...", "导出 HTML 打印...")).clicked() {
                    action = Some(PrintPreviewAction::PublishHtml);
                }
                if ui.button(t("Close", "关闭")).clicked() {
                    close = true;
                }
            });
            ui.separator();
            egui::Frame::canvas(ui.style())
                .fill(egui::Color32::WHITE)
                .inner_margin(egui::Margin::same(18))
                .show(ui, |ui| {
                    if !prefs.print_header.is_empty() {
                        ui.weak(&prefs.print_header);
                        ui.separator();
                    }
                    egui::ScrollArea::vertical().max_height(360.0).show(ui, |ui| {
                        if snapshot.report.ok {
                            ui.strong(&snapshot.report.title);
                            ui.monospace(&snapshot.report_text);
                        } else if snapshot.loaded {
                            ui.strong(format!("{} ({} × {})", snapshot.title, snapshot.page.total, snapshot.columns.len()));
                            for row in snapshot.page.rows.iter().take(25) {
                                ui.monospace(row.join(" | "));
                            }
                        } else {
                            ui.weak(t("No open table or report to preview.", "当前无可预览的数据表或报表。"));
                        }
                    });
                    if !prefs.print_footer.is_empty() {
                        ui.separator();
                        ui.weak(&prefs.print_footer);
                    }
                });
        });
    if close {
        *open = false;
    }
    action
}
