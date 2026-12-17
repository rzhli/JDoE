//! Editable preferences with explicit Apply / OK / Cancel semantics.

use crate::i18n::{Locale, tr};
use eframe::egui::{self, Color32, RichText};
use serde::{Deserialize, Serialize};
use std::{
    fs::{self, OpenOptions},
    io::Write,
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
};

/// Handle zoom ourselves: egui's default +/- handlers clamp to 20%–500%.
/// Keep this usable even while a dialog is open so Ctrl+0 can recover the UI.
pub fn zoom_shortcut(ctx: &egui::Context, current: f32) -> Option<f32> {
    use egui::gui_zoom::kb_shortcuts;
    ctx.input_mut(|input| {
        if input.consume_shortcut(&kb_shortcuts::ZOOM_RESET) {
            Some(1.0)
        } else if input.consume_shortcut(&kb_shortcuts::ZOOM_IN)
            || input.consume_shortcut(&kb_shortcuts::ZOOM_IN_SECONDARY)
            || input.consume_key(
                egui::Modifiers::COMMAND | egui::Modifiers::SHIFT,
                egui::Key::Plus,
            )
        {
            Some(current * 1.1)
        } else if input.consume_shortcut(&kb_shortcuts::ZOOM_OUT)
            || input.consume_key(
                egui::Modifiers::COMMAND | egui::Modifiers::SHIFT,
                egui::Key::Minus,
            )
        {
            Some(current / 1.1)
        } else {
            None
        }
    })
    .filter(|scale| scale.is_finite() && *scale > 0.0)
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Prefs {
    pub locale: Locale,
    pub ui_scale: f32,
    pub ui_font_size: f32,
    pub script_font_size: f32,
    pub start_log: bool,
    pub show_column_stats: bool,
    pub show_header_graphs: bool,
    pub script_line_numbers: bool,
    pub log_wrap: bool,
    pub default_directory: String,
    // Extended preference categories matching `文件.mp4`:
    pub default_alpha: f64,
    pub default_plot_width: f32,
    pub expand_outlines: bool,
    pub text_delimiter: String,
    pub text_labels_row: i32,
    pub text_data_row: i32,
    pub excel_wizard: bool,
    pub paper_size: String,
    pub landscape: bool,
    pub print_scale_pct: i32,
    pub print_margin_in: f32,
    pub print_header: String,
    pub print_footer: String,
    pub window_list: crate::window_list::Settings,
    pub recent_files: crate::recent_files::Settings,
}

impl Default for Prefs {
    fn default() -> Self {
        Self {
            locale: Locale::English,
            ui_scale: 1.0,
            ui_font_size: 13.0,
            script_font_size: 13.0,
            start_log: false,
            show_column_stats: false,
            show_header_graphs: false,
            script_line_numbers: true,
            log_wrap: true,
            default_directory: String::new(),
            default_alpha: 0.05,
            default_plot_width: 650.0,
            expand_outlines: true,
            text_delimiter: "auto".into(),
            text_labels_row: 1,
            text_data_row: 2,
            excel_wizard: true,
            paper_size: "A4".into(),
            landscape: false,
            print_scale_pct: 100,
            print_margin_in: 0.75,
            print_header: "QingFeng Report".into(),
            print_footer: "Page 1".into(),
            window_list: crate::window_list::Settings::default(),
            recent_files: crate::recent_files::Settings::default(),
        }
    }
}

impl Prefs {
    pub fn path() -> Result<PathBuf, String> {
        let base = match std::env::var_os("XDG_CONFIG_HOME").filter(|p| !p.is_empty()) {
            Some(path) => PathBuf::from(path),
            None => PathBuf::from(
                std::env::var_os("HOME")
                    .ok_or("Cannot locate preferences: neither XDG_CONFIG_HOME nor HOME is set.")?,
            )
            .join(".config"),
        };
        Ok(base.join("qingfeng").join("desktop.json"))
    }

    /// A missing file is the first-run case. Invalid files and read errors are
    /// returned to the caller so the UI can show them instead of losing settings.
    pub fn load() -> Result<Self, String> {
        Self::load_from(&Self::path()?)
    }

    fn load_from(path: &Path) -> Result<Self, String> {
        let bytes = match fs::read(path) {
            Ok(bytes) => bytes,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                return Ok(Self::default());
            }
            Err(error) => {
                return Err(format!(
                    "Could not read preferences {}: {error}",
                    path.display()
                ));
            }
        };
        let prefs: Self = serde_json::from_slice(&bytes)
            .map_err(|error| format!("Invalid preferences {}: {error}", path.display()))?;
        prefs.validate()?;
        Ok(prefs)
    }

    pub fn validate(&self) -> Result<(), String> {
        for (value, english, chinese) in [
            (self.ui_scale, "Interface scale", "界面缩放"),
            (self.ui_font_size, "Interface font size", "界面字号"),
            (self.script_font_size, "Script font size", "脚本字号"),
        ] {
            if !value.is_finite() || value <= 0.0 {
                return Err(format!(
                    "{}{}",
                    tr(self.locale, english, chinese),
                    tr(
                        self.locale,
                        " must be a positive finite number.",
                        "必须是大于零的有限数值。"
                    )
                ));
            }
        }
        let directory = self.default_directory.trim();
        if !directory.is_empty() {
            let path = Path::new(directory);
            if !path.is_absolute() {
                return Err(tr(
                    self.locale,
                    "Default directory must be an absolute path.",
                    "默认目录必须是绝对路径。",
                )
                .into());
            }
            // A disconnected drive should not invalidate all saved preferences.
            // New paths are accepted; the file picker can report availability.
            if path.exists() && !path.is_dir() {
                return Err(tr(
                    self.locale,
                    "Default directory points to a file, not a folder.",
                    "默认目录指向了文件，请选择文件夹。",
                )
                .into());
            }
        }
        Ok(())
    }

    pub fn save(&self) -> Result<(), String> {
        self.save_to(&Self::path()?)
    }

    pub(crate) fn save_to(&self, path: &Path) -> Result<(), String> {
        self.validate()?;
        let parent = path
            .parent()
            .ok_or("Preferences path has no parent directory.")?;
        fs::create_dir_all(parent).map_err(|error| {
            format!(
                "Could not create preferences directory {}: {error}",
                parent.display()
            )
        })?;
        let bytes = serde_json::to_vec_pretty(self).map_err(|error| error.to_string())?;
        static NEXT_TEMP: AtomicU64 = AtomicU64::new(0);
        let temporary = parent.join(format!(
            ".desktop-{}-{}.tmp",
            std::process::id(),
            NEXT_TEMP.fetch_add(1, Ordering::Relaxed)
        ));
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut file = options
            .open(&temporary)
            .map_err(|error| format!("Could not write preferences {}: {error}", path.display()))?;
        let result = (|| -> std::io::Result<()> {
            file.write_all(&bytes)?;
            file.write_all(b"\n")?;
            file.sync_all()?;
            drop(file);
            fs::rename(&temporary, path)
        })();
        if let Err(error) = result {
            let _ = fs::remove_file(&temporary);
            return Err(format!(
                "Could not save preferences {}: {error}",
                path.display()
            ));
        }
        Ok(())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Page {
    General,
    Reports,
    Graphs,
    Fonts,
    Tables,
    Platforms,
    TextDataFiles,
    ThirdPartyData,
    ScriptEditor,
    Log,
    Print,
    FileLocations,
}

/// The dialog edits its own draft. Only a successful Apply or OK is returned
/// to the application; Cancel preserves the most recently applied preferences.
pub struct PrefsDialog {
    applied: Prefs,
    draft: Prefs,
    page: Page,
    filter: String,
    scale_percent: String,
    ui_font_size: String,
    script_font_size: String,
    error: String,
}

impl PrefsDialog {
    pub fn new(current: &Prefs) -> Self {
        Self {
            applied: current.clone(),
            draft: current.clone(),
            page: Page::General,
            filter: String::new(),
            scale_percent: scale_text(current.ui_scale),
            ui_font_size: current.ui_font_size.to_string(),
            script_font_size: current.script_font_size.to_string(),
            error: String::new(),
        }
    }

    fn candidate(&self) -> Result<Prefs, String> {
        let mut candidate = self.draft.clone();
        let locale = candidate.locale;
        let parse = |source: &str, name: &str, divisor: f64| -> Result<f32, String> {
            let value = source.trim().parse::<f64>().map_err(|_| {
                format!(
                    "{}{}",
                    name,
                    tr(
                        locale,
                        " must be a positive finite number.",
                        "必须是大于零的有限数值。"
                    )
                )
            })?;
            let result = (value / divisor) as f32;
            if !value.is_finite() || !result.is_finite() || result <= 0.0 {
                return Err(format!(
                    "{}{}",
                    name,
                    tr(
                        locale,
                        " must be a positive finite number.",
                        "必须是大于零的有限数值。"
                    )
                ));
            }
            Ok(result)
        };
        candidate.ui_scale = parse(
            &self.scale_percent,
            tr(locale, "Interface scale", "界面缩放"),
            100.0,
        )?;
        candidate.ui_font_size = parse(
            &self.ui_font_size,
            tr(locale, "Interface font size", "界面字号"),
            1.0,
        )?;
        candidate.script_font_size = parse(
            &self.script_font_size,
            tr(locale, "Script font size", "脚本字号"),
            1.0,
        )?;
        candidate.default_directory = candidate.default_directory.trim().into();
        candidate.validate()?;
        Ok(candidate)
    }

    fn commit_to(&mut self, path: &Path) -> Result<Prefs, String> {
        let candidate = self.candidate()?;
        candidate.save_to(path)?;
        self.applied = candidate.clone();
        self.draft = candidate.clone();
        self.error.clear();
        Ok(candidate)
    }

    fn discard_unapplied(&mut self) {
        self.draft = self.applied.clone();
        self.reset_numbers();
        self.error.clear();
    }

    fn reset_numbers(&mut self) {
        self.scale_percent = scale_text(self.draft.ui_scale);
        self.ui_font_size = self.draft.ui_font_size.to_string();
        self.script_font_size = self.draft.script_font_size.to_string();
    }

    pub fn set_page(&mut self, page: Page) {
        self.page = page;
    }

    fn reset_page(&mut self) {
        let defaults = Prefs::default();
        match self.page {
            Page::General => {
                self.draft.locale = defaults.locale;
                self.draft.ui_scale = defaults.ui_scale;
                self.draft.start_log = defaults.start_log;
                self.scale_percent = scale_text(defaults.ui_scale);
            }
            Page::Reports => self.draft.expand_outlines = defaults.expand_outlines,
            Page::Graphs => self.draft.default_plot_width = defaults.default_plot_width,
            Page::Fonts => {
                self.draft.ui_font_size = defaults.ui_font_size;
                self.draft.script_font_size = defaults.script_font_size;
                self.ui_font_size = defaults.ui_font_size.to_string();
                self.script_font_size = defaults.script_font_size.to_string();
            }
            Page::Tables => {
                self.draft.show_column_stats = defaults.show_column_stats;
                self.draft.show_header_graphs = defaults.show_header_graphs;
            }
            Page::Platforms => self.draft.default_alpha = defaults.default_alpha,
            Page::TextDataFiles => {
                self.draft.text_delimiter = defaults.text_delimiter;
                self.draft.text_labels_row = defaults.text_labels_row;
                self.draft.text_data_row = defaults.text_data_row;
            }
            Page::ThirdPartyData => self.draft.excel_wizard = defaults.excel_wizard,
            Page::ScriptEditor => self.draft.script_line_numbers = defaults.script_line_numbers,
            Page::Log => self.draft.log_wrap = defaults.log_wrap,
            Page::Print => {
                self.draft.paper_size = defaults.paper_size;
                self.draft.landscape = defaults.landscape;
                self.draft.print_scale_pct = defaults.print_scale_pct;
                self.draft.print_margin_in = defaults.print_margin_in;
                self.draft.print_header = defaults.print_header;
                self.draft.print_footer = defaults.print_footer;
            }
            Page::FileLocations => self.draft.default_directory = defaults.default_directory,
        }
        self.error.clear();
    }

    fn reset_all(&mut self) {
        self.draft = Prefs::default();
        self.reset_numbers();
        self.error.clear();
    }

    pub fn show(&mut self, ctx: &egui::Context, open: &mut bool) -> Option<Prefs> {
        if !*open {
            return None;
        }
        let locale = self.draft.locale;
        let mut action = None;
        egui::Window::new(tr(locale, "Preferences", "首选项"))
            .id(egui::Id::new("preferences_dialog"))
            .open(open)
            .collapsible(false)
            .resizable(true)
            .default_size([820.0, 680.0])
            .min_size([610.0, 380.0])
            .show(ctx, |ui| {
                let footer_height = if self.error.is_empty() { 48.0 } else { 100.0 };
                let body_height = (ui.available_height() - footer_height).max(250.0);
                ui.allocate_ui_with_layout(
                    egui::vec2(ui.available_width(), body_height),
                    egui::Layout::top_down(egui::Align::Min),
                    |ui| {
                        ui.horizontal_top(|ui| {
                            ui.vertical(|ui| {
                                ui.set_width(175.0);
                                ui.add(
                                    egui::TextEdit::singleline(&mut self.filter)
                                        .hint_text(tr(locale, "Filter", "过滤器"))
                                        .desired_width(165.0),
                                );
                                egui::ScrollArea::vertical()
                                    .id_salt("preferences_categories")
                                    .max_height((body_height - 62.0).max(120.0))
                                    .show(ui, |ui| {
                                        // Order, separators and wording from the reference
                                        // Preferences window; labels from its string table.
                                        let query = self.filter.trim().to_lowercase();
                                        for (page, english, chinese) in [
                                            (Some(Page::General), "General", "常规"),
                                            (Some(Page::Reports), "Reports", "报表"),
                                            (Some(Page::Graphs), "Graphs", "图形"),
                                            (None, "Styles", "样式"),
                                            (Some(Page::Fonts), "Fonts", "字体"),
                                            (None, "Menu", "菜单"),
                                            (None, "", ""),
                                            (None, "Projects", "项目"),
                                            (None, "", ""),
                                            (Some(Page::Tables), "Tables", "表"),
                                            (None, "Data Filter", "数据过滤器"),
                                            (None, "Column Switcher", "列切换器"),
                                            (None, "Columns Manager", "列管理器"),
                                            (None, "Recode", "重新编码"),
                                            (None, "Value Order", "值顺序"),
                                            (None, "Column Tags", "列标记"),
                                            (None, "", ""),
                                            (Some(Page::Platforms), "Platforms", "平台"),
                                            (None, "Platform Presets", "平台预设"),
                                            (None, "", ""),
                                            (Some(Page::TextDataFiles), "Text Data Files", "文本数据文件"),
                                            (Some(Page::ThirdPartyData), "Third Party Data", "第三方数据"),
                                            (None, "Query Builder", "查询生成器"),
                                            (None, "", ""),
                                            (
                                                Some(Page::ScriptEditor),
                                                "Script Editor",
                                                "脚本编辑器",
                                            ),
                                            (None, "Notebook", "笔记本"),
                                            (None, "Workflow Builder", "工作流生成器"),
                                            (None, "JSL Debugger", "脚本调试器"),
                                            (Some(Page::Log), "Log", "日志"),
                                            (None, "", ""),
                                            (None, "Windows Specific", "Windows 特定"),
                                            (None, "Communications", "通信"),
                                            (None, "Internet Options", "Internet 选项"),
                                            (Some(Page::Print), "Print", "打印"),
                                            (
                                                Some(Page::FileLocations),
                                                "File Locations",
                                                "文件位置",
                                            ),
                                            (None, "", ""),
                                            (None, "QingFeng Updates", "QingFeng 更新"),
                                        ] {
                                            if !query.is_empty()
                                                && (english.is_empty()
                                                    || !(english.to_lowercase().contains(&query)
                                                        || chinese.contains(query.as_str())))
                                            {
                                                continue;
                                            }
                                            if let Some(page) = page {
                                                ui.selectable_value(
                                                    &mut self.page,
                                                    page,
                                                    tr(locale, english, chinese),
                                                );
                                            } else if english.is_empty() {
                                                ui.separator();
                                            } else {
                                                ui.add_enabled(
                                                    false,
                                                    egui::Button::new(tr(locale, english, chinese))
                                                        .frame(false),
                                                );
                                            }
                                        }
                                    });
                                ui.horizontal(|ui| {
                                    if ui.button(tr(locale, "Apply", "应用")).clicked() {
                                        action = Some(Action::Apply);
                                    }
                                    if ui
                                        .button(tr(locale, "Reset to Defaults", "重置为默认值"))
                                        .clicked()
                                    {
                                        self.reset_page();
                                    }
                                });
                            });
                            ui.separator();
                            ui.vertical(|ui| {
                                ui.set_min_width(380.0);
                                ui.set_min_height(355.0);
                                egui::ScrollArea::vertical()
                                    .id_salt("preferences_page")
                                    .max_height(body_height)
                                    .show(ui, |ui| self.form(ui, locale));
                            });
                        });
                    },
                );
                ui.separator();
                if !self.error.is_empty() {
                    ui.colored_label(Color32::DARK_RED, &self.error);
                }
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.add_enabled(false, egui::Button::new(tr(locale, "Help", "帮助")));
                    if ui.button(tr(locale, "Reset All", "全部重置")).clicked() {
                        self.reset_all();
                    }
                    if ui.button(tr(locale, "Cancel", "取消")).clicked() {
                        action = Some(Action::Cancel);
                    }
                    if ui.button(tr(locale, "OK", "确定")).clicked() {
                        action = Some(Action::Ok);
                    }
                });
            });
        if !*open || matches!(action, Some(Action::Cancel)) {
            self.discard_unapplied();
            *open = false;
            return None;
        }
        if matches!(action, Some(Action::Apply | Action::Ok)) {
            match Prefs::path().and_then(|path| self.commit_to(&path)) {
                Ok(prefs) => {
                    if matches!(action, Some(Action::Ok)) {
                        *open = false;
                    }
                    return Some(prefs);
                }
                Err(error) => self.error = error,
            }
        }
        None
    }

    fn form(&mut self, ui: &mut egui::Ui, locale: Locale) {
        match self.page {
            Page::General => {
                // The reference General page, in its order. Options this
                // application does not act on yet are shown disabled at the
                // reference default instead of pretending to work.
                ui.link(tr(locale, "Version", "版本"))
                    .on_hover_text(concat!("QingFeng ", env!("CARGO_PKG_VERSION")));
                let fixed = |ui: &mut egui::Ui, on: bool, english: &'static str, chinese: &'static str| {
                    let mut value = on;
                    ui.add_enabled(false, egui::Checkbox::new(&mut value, tr(locale, english, chinese)));
                };
                let choice = |ui: &mut egui::Ui, english: &'static str, chinese: &'static str,
                              value: (&'static str, &'static str)| {
                    ui.horizontal(|ui| {
                        ui.label(tr(locale, english, chinese));
                        ui.add_enabled_ui(false, |ui| {
                            egui::ComboBox::from_id_salt(("preferences_choice", english))
                                .selected_text(tr(locale, value.0, value.1))
                                .show_ui(ui, |_| {});
                        });
                    });
                };
                let number = |ui: &mut egui::Ui, english: &'static str, chinese: &'static str, value: &str| {
                    ui.horizontal(|ui| {
                        ui.label(tr(locale, english, chinese));
                        let mut text = value.to_owned();
                        ui.add_enabled(false, egui::TextEdit::singleline(&mut text)
                            .desired_width(90.0).horizontal_align(egui::Align::RIGHT));
                    });
                };
                fixed(ui, true, "Show the Quick Start at startup", "启动时显示快速入门");
                fixed(ui, true, "Initial Splash Window", "初始启动画面窗口");
                ui.checkbox(&mut self.draft.start_log, tr(locale, "Initial Log Window", "初始日志窗口"));
                choice(ui, "Initial QingFeng Window", "初始 QingFeng 窗口", ("Home Window", "主窗口"));
                fixed(ui, true, "Reopen the initial QingFeng window on last window close",
                    "在最后一个窗口关闭后重新打开初始 QingFeng 窗口");
                fixed(ui, true, "Show menu tips", "显示菜单提示");
                fixed(ui, true, "Report script warnings and errors interactively", "交互式报告脚本警告和错误");
                choice(ui, "Allow Unquoted Strings in scripts", "脚本中允许字符串不带引号",
                    ("Yes (no warning)", "是（无警告）"));
                fixed(ui, false, "Save Journals GZ Compressed", "将记录保存为 GZ 压缩文件");
                fixed(ui, false, "Save Data Table Columns GZ Compressed", "将数据表列保存为 GZ 压缩文件");
                fixed(ui, true, "Parallel Data Table Column Decompression", "并行数据表列解压缩");
                fixed(ui, true, "Allow 16 Bit List Check Compression", "允许 16 位列表检查压缩");
                fixed(ui, false, "Open character columns as compact columns", "将字符列作为紧凑列打开");
                fixed(ui, false, "New character columns default to compact", "新字符列默认为紧凑列");
                fixed(ui, false, "Allow Compress Selected Columns to create compact columns",
                    "允许“压缩选定列”创建紧凑列");
                number(ui, "Maximum Auto Size Column List Width", "最大自动大小列列表宽度", "280");
                fixed(ui, true, "Save Scripts in English", "以英语保存脚本");
                fixed(ui, false, "Use column references in Dispatch", "在“调度”中使用列引用");
                fixed(ui, true, "Script save column groups with group name", "脚本使用组名保存列组");
                fixed(ui, true, "Display indexes in English", "以英语显示索引");
                fixed(ui, false, "Report Invalid Display Box Messages", "报告无效的显示框消息");
                fixed(ui, true, "Add files opened by scripts to the Recent Files list",
                    "将脚本打开的文件添加到“最近使用的文件”列表");
                fixed(ui, true, "Enable Advanced Linear Algebra Routines", "启用高级线性代数例程");
                number(ui, "Autosave timeout", "自动保存超时", "0");
                number(ui, "Autosave maximum data table rows", "自动保存最大数据表行数", "10000");
                number(ui, "Autosave maximum data table columns", "自动保存最大数据表列数", "1000");
                choice(ui, "Save the session when exiting", "退出时保存会话", ("Prompt", "提示"));
                ui.separator();
                // Application settings without a counterpart on the reference page.
                egui::Grid::new("preferences_general")
                    .spacing([16.0, 8.0])
                    .show(ui, |ui| {
                        ui.label(tr(locale, "Language", "语言"));
                        egui::ComboBox::from_id_salt("preferences_language")
                            .selected_text(self.draft.locale.label())
                            .show_ui(ui, |ui| {
                                for language in [Locale::English, Locale::SimplifiedChinese] {
                                    ui.selectable_value(
                                        &mut self.draft.locale,
                                        language,
                                        language.label(),
                                    );
                                }
                            });
                        ui.end_row();
                        ui.label(tr(locale, "Interface scale", "界面缩放"));
                        ui.horizontal(|ui| {
                            ui.add(
                                egui::TextEdit::singleline(&mut self.scale_percent)
                                    .desired_width(100.0),
                            );
                            ui.label("%");
                            if ui.button(tr(locale, "Restore 100%", "恢复 100%")).clicked() {
                                self.draft.ui_scale = 1.0;
                                self.scale_percent = "100".into();
                            }
                        });
                        ui.end_row();
                    });
            }
            Page::Fonts => {
                egui::Grid::new("preferences_fonts")
                    .spacing([16.0, 12.0])
                    .show(ui, |ui| {
                        ui.label(tr(locale, "Interface font size", "界面字号"));
                        ui.horizontal(|ui| {
                            ui.add(
                                egui::TextEdit::singleline(&mut self.ui_font_size)
                                    .desired_width(85.0),
                            );
                            ui.label("pt");
                        });
                        ui.end_row();
                        ui.label(tr(locale, "Script font size", "脚本字号"));
                        ui.horizontal(|ui| {
                            ui.add(
                                egui::TextEdit::singleline(&mut self.script_font_size)
                                    .desired_width(85.0),
                            );
                            ui.label("pt");
                        });
                        ui.end_row();
                    });
                ui.add_space(18.0);
                ui.label(RichText::new(tr(
                    locale,
                    "The quick brown fox — 0123456789",
                    "字号示例：数据分析 — 0123456789",
                )));
            }
            Page::Reports => {
                ui.checkbox(
                    &mut self.draft.expand_outlines,
                    tr(locale, "Expand report outlines by default", "默认展开报表大纲"),
                );
            }
            Page::Graphs => {
                ui.horizontal(|ui| {
                    ui.label(tr(locale, "Default plot max width (px):", "默认图形最大宽度 (px):"));
                    ui.add(egui::DragValue::new(&mut self.draft.default_plot_width).range(320.0..=1600.0));
                });
            }
            Page::Tables => {
                ui.checkbox(&mut self.draft.show_header_graphs, tr(locale,"Show Header Graphs","显示标题图形"));
                ui.checkbox(
                    &mut self.draft.show_column_stats,
                    tr(locale, "Show Header Statistics", "显示标题统计量"),
                );
            }
            Page::Platforms => {
                ui.horizontal(|ui| {
                    ui.label(tr(locale, "Default significance level (alpha):", "默认显著性水平 (α):"));
                    ui.add(egui::DragValue::new(&mut self.draft.default_alpha).speed(0.005).range(0.001..=0.5));
                });
            }
            Page::TextDataFiles => {
                egui::Grid::new("pref_text_grid").num_columns(2).spacing([10.0, 6.0]).show(ui, |ui| {
                    ui.label(tr(locale, "Default delimiter:", "默认分隔符:"));
                    egui::ComboBox::from_id_salt("pref_delim")
                        .selected_text(&self.draft.text_delimiter)
                        .show_ui(ui, |ui| {
                            for d in ["auto", "comma", "tab", "semicolon", "space"] {
                                ui.selectable_value(&mut self.draft.text_delimiter, d.into(), d);
                            }
                        });
                    ui.end_row();
                    ui.label(tr(locale, "Column names line:", "列名起始行:"));
                    ui.add(egui::DragValue::new(&mut self.draft.text_labels_row).range(0..=50));
                    ui.end_row();
                    ui.label(tr(locale, "Data starts on line:", "数据起始行:"));
                    ui.add(egui::DragValue::new(&mut self.draft.text_data_row).range(1..=100));
                    ui.end_row();
                });
            }
            Page::ThirdPartyData => {
                ui.checkbox(
                    &mut self.draft.excel_wizard,
                    tr(locale, "Use Excel Import Wizard when opening .xlsx files", "打开 .xlsx 文件时使用 Excel 导入向导"),
                );
            }
            Page::Print => {
                egui::Grid::new("pref_print_grid").num_columns(2).spacing([10.0, 6.0]).show(ui, |ui| {
                    ui.label(tr(locale, "Paper size:", "纸张大小:"));
                    egui::ComboBox::from_id_salt("pref_paper")
                        .selected_text(&self.draft.paper_size)
                        .show_ui(ui, |ui| {
                            for p in ["A4", "Letter", "Legal"] {
                                ui.selectable_value(&mut self.draft.paper_size, p.into(), p);
                            }
                        });
                    ui.end_row();
                    ui.label(tr(locale, "Orientation:", "方向:"));
                    ui.horizontal(|ui| {
                        ui.radio_value(&mut self.draft.landscape, false, tr(locale, "Portrait", "纵向"));
                        ui.radio_value(&mut self.draft.landscape, true, tr(locale, "Landscape", "横向"));
                    });
                    ui.end_row();
                    ui.label(tr(locale, "Margins (in):", "页边距 (英寸):"));
                    ui.add(egui::DragValue::new(&mut self.draft.print_margin_in).speed(0.05).range(0.1..=3.0));
                    ui.end_row();
                    ui.label(tr(locale, "Print scale (%):", "打印缩放 (%):"));
                    ui.add(egui::DragValue::new(&mut self.draft.print_scale_pct).range(25..=200));
                    ui.end_row();
                    ui.label(tr(locale, "Header:", "页眉:"));
                    ui.add(egui::TextEdit::singleline(&mut self.draft.print_header).desired_width(240.0));
                    ui.end_row();
                    ui.label(tr(locale, "Footer:", "页脚:"));
                    ui.add(egui::TextEdit::singleline(&mut self.draft.print_footer).desired_width(240.0));
                    ui.end_row();
                });
            }
            Page::ScriptEditor => {
                ui.checkbox(
                    &mut self.draft.script_line_numbers,
                    tr(locale, "Show line numbers", "显示行号"),
                );
            }
            Page::Log => {
                ui.checkbox(
                    &mut self.draft.log_wrap,
                    tr(locale, "Wrap long lines", "长行自动换行"),
                );
            }
            Page::FileLocations => {
                ui.label(tr(
                    locale,
                    "Default folder for opening and saving files",
                    "打开和保存文件的默认目录",
                ));
                ui.add(
                    egui::TextEdit::singleline(&mut self.draft.default_directory)
                        .desired_width(f32::INFINITY),
                );
                ui.add_space(8.0);
                ui.weak(tr(
                    locale,
                    "Enter an absolute folder path, or leave blank to use the application default.",
                    "输入文件夹的绝对路径，留空则使用应用默认目录。",
                ));
                let path = Path::new(self.draft.default_directory.trim());
                if !self.draft.default_directory.trim().is_empty() && !path.exists() {
                    ui.label(tr(
                        locale,
                        "This folder is currently unavailable.",
                        "此文件夹当前不可用。",
                    ));
                }
            }
        }
    }
}

#[derive(Clone, Copy)]
enum Action {
    Ok,
    Apply,
    Cancel,
}

fn scale_text(scale: f32) -> String {
    let percent = scale * 100.0;
    if percent.is_finite() {
        percent.to_string()
    } else {
        (scale as f64 * 100.0).to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn directory() -> PathBuf {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let path = std::env::temp_dir().join(format!(
            "qingfeng-prefs-test-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&path).unwrap();
        path
    }

    #[test]
    fn zoom_shortcuts_work_beyond_egui_default_limits_and_reset() {
        let ctx = egui::Context::default();
        ctx.options_mut(|options| options.zoom_with_keyboard = false);
        for (current, key, modifiers, expected) in [
            (9.0, egui::Key::Plus, egui::Modifiers::COMMAND, 9.9),
            (0.1, egui::Key::Minus, egui::Modifiers::COMMAND, 0.1 / 1.1),
            (9.0, egui::Key::Num0, egui::Modifiers::COMMAND, 1.0),
            (
                1.0,
                egui::Key::Plus,
                egui::Modifiers::COMMAND | egui::Modifiers::SHIFT,
                1.1,
            ),
            (
                1.0,
                egui::Key::Minus,
                egui::Modifiers::COMMAND | egui::Modifiers::SHIFT,
                1.0 / 1.1,
            ),
        ] {
            let mut result = None;
            let _ = ctx.run(
                egui::RawInput {
                    events: vec![egui::Event::Key {
                        key,
                        physical_key: None,
                        pressed: true,
                        repeat: false,
                        modifiers,
                    }],
                    ..Default::default()
                },
                |ctx| {
                    result = zoom_shortcut(ctx, current);
                },
            );
            assert!((result.unwrap() - expected).abs() < 0.0001);
        }
    }

    #[test]
    fn persistence_defaults_unknown_fields_and_errors() {
        let directory = directory();
        let path = directory.join("desktop.json");
        assert_eq!(Prefs::load_from(&path).unwrap(), Prefs::default());
        fs::write(
            &path,
            br#"{"locale":"simplified_chinese","future_option":true}"#,
        )
        .unwrap();
        let loaded = Prefs::load_from(&path).unwrap();
        assert_eq!(loaded.locale, Locale::SimplifiedChinese);
        assert_eq!(loaded.ui_scale, 1.0);
        loaded.save_to(&path).unwrap();
        assert_eq!(Prefs::load_from(&path).unwrap(), loaded);
        fs::write(&path, b"{bad json").unwrap();
        assert!(Prefs::load_from(&path).is_err());
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn scale_accepts_positive_finite_values_without_a_fixed_range() {
        let mut prefs = Prefs::default();
        for value in [f32::from_bits(1), 0.00001, 0.1, 1.0, 1000.0, f32::MAX] {
            prefs.ui_scale = value;
            assert!(prefs.validate().is_ok(), "valid scale {value}");
            assert!(
                PrefsDialog::new(&prefs).candidate().is_ok(),
                "round-trip scale {value}"
            );
        }
        for value in [0.0, -1.0, f32::INFINITY, f32::NAN] {
            prefs.ui_scale = value;
            assert!(prefs.validate().is_err());
        }
    }

    #[test]
    fn apply_then_cancel_preserves_only_applied_changes() {
        let directory = directory();
        let path = directory.join("desktop.json");
        let mut dialog = PrefsDialog::new(&Prefs::default());
        dialog.scale_percent = "350".into();
        dialog.draft.locale = Locale::SimplifiedChinese;
        let applied = dialog.commit_to(&path).unwrap();
        assert_eq!(applied.ui_scale, 3.5);
        dialog.scale_percent = "25".into();
        dialog.draft.start_log = true;
        dialog.discard_unapplied();
        assert_eq!(dialog.candidate().unwrap(), applied);
        assert_eq!(Prefs::load_from(&path).unwrap(), applied);
        dialog.scale_percent = "not a number".into();
        assert!(dialog.commit_to(&path).is_err());
        assert_eq!(Prefs::load_from(&path).unwrap(), applied);
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn resets_are_staged_and_page_reset_preserves_other_pages() {
        let prefs = Prefs {
            locale: Locale::SimplifiedChinese,
            show_column_stats: false,
            ui_font_size: 19.0,
            ..Prefs::default()
        };
        let mut dialog = PrefsDialog::new(&prefs);
        dialog.ui_font_size = "21".into();
        dialog.page = Page::Tables;
        dialog.reset_page();
        let candidate = dialog.candidate().unwrap();
        assert!(!candidate.show_column_stats);
        assert_eq!(candidate.ui_font_size, 21.0);
        assert_eq!(candidate.locale, Locale::SimplifiedChinese);
        assert_eq!(dialog.applied, prefs);
        dialog.reset_all();
        assert_eq!(dialog.candidate().unwrap(), Prefs::default());
        dialog.discard_unapplied();
        assert_eq!(dialog.candidate().unwrap(), prefs);
    }

    #[test]
    fn failed_save_does_not_mark_draft_applied() {
        let directory = directory();
        let obstruction = directory.join("not_a_directory");
        fs::write(&obstruction, "keep").unwrap();
        let mut dialog = PrefsDialog::new(&Prefs::default());
        dialog.draft.start_log = true;
        assert!(dialog.commit_to(&obstruction.join("desktop.json")).is_err());
        assert_eq!(dialog.applied, Prefs::default());
        assert!(dialog.draft.start_log);
        assert_eq!(fs::read_to_string(obstruction).unwrap(), "keep");
        fs::remove_dir_all(directory).unwrap();
    }
}
