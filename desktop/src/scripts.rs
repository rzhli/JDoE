//! Independent, saveable JSL and Julia documents. The session log is a separate window.
use crate::{files::FilePicker, i18n::t, preferences::Prefs};
use eframe::egui::{self, Color32, RichText};
use std::path::{Path, PathBuf};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Language {
    Jsl,
    Julia,
}
impl Language {
    pub fn extension(self) -> &'static str {
        if self == Self::Julia { "jl" } else { "jsl" }
    }
    pub fn label(self) -> &'static str {
        if self == Self::Julia {
            t("Julia Script", "Julia 脚本")
        } else {
            t("QingFeng Script", "QingFeng 脚本")
        }
    }
    pub fn operation(self) -> &'static str {
        if self == Self::Julia {
            "run_julia_script"
        } else {
            "run_script"
        }
    }
}

pub enum Action {
    Run {
        id: u64,
        language: Language,
        source: String,
    },
    QuitReady,
    SetScale(f32),
}

struct Document {
    id: u64,
    language: Language,
    text: String,
    saved: String,
    path: Option<PathBuf>,
    output: String,
    error: String,
    close: bool,
    confirm: bool,
    focus: bool,
    last_used: std::time::Instant,
    opened: std::time::Instant,
    hidden: bool,
    minimize: Option<bool>,
    minimized: bool,
    was_focused: bool,
    picker: Option<FilePicker>,
    close_after_save: bool,
}
impl Document {
    fn dirty(&self) -> bool {
        self.text != self.saved
    }
    fn title(&self) -> String {
        self.path
            .as_ref()
            .and_then(|p| p.file_name())
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_else(|| {
                format!(
                    "{} {}.{}",
                    t("Untitled", "无标题"),
                    self.id,
                    self.language.extension()
                )
            })
    }
    fn save(&mut self) -> bool {
        let Some(path) = &self.path else {
            return false;
        };
        match std::fs::write(path, &self.text) {
            Ok(()) => {
                self.saved = self.text.clone();
                self.error.clear();
                true
            }
            Err(error) => {
                self.error = error.to_string();
                false
            }
        }
    }
    fn save_as(&mut self, directory: &Path) {
        let mut picker = FilePicker::new(true, directory, &self.title());
        picker.for_code(self.language.extension(), &self.title());
        self.picker = Some(picker);
    }
    fn request_close(&mut self) {
        if self.dirty() {
            self.confirm = true;
            self.focus = true;
        } else {
            self.close = true;
        }
    }
    fn ui(
        &mut self,
        ctx: &egui::Context,
        busy: bool,
        prefs: &Prefs,
        actions: &mut Vec<Action>,
        quitting: &mut bool,
    ) {
        if let Some(minimized) = self.minimize.take() {
            ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(minimized));
        }
        self.minimized = ctx.input(|i| i.viewport().minimized).unwrap_or(false);
        let focused = ctx.input(|i| i.focused);
        if self.focus || (focused && !self.was_focused) {
            self.last_used = std::time::Instant::now();
        }
        self.was_focused = focused;
        let directory = self
            .path
            .as_ref()
            .and_then(|p| p.parent())
            .map(Path::to_path_buf)
            .unwrap_or_else(|| {
                if prefs.default_directory.is_empty() {
                    std::env::current_dir().unwrap_or_default()
                } else {
                    PathBuf::from(&prefs.default_directory)
                }
            });
        if self.focus {
            ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
            self.focus = false;
        }
        if ctx.input(|i| i.viewport().close_requested()) {
            ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
            self.request_close();
        }
        let blocked = self.confirm || self.picker.is_some();
        let mut save = false;
        let mut save_as = false;
        let mut close = false;
        let mut run = false;
        if let Some(scale) = crate::preferences::zoom_shortcut(ctx, prefs.ui_scale) {
            actions.push(Action::SetScale(scale));
        }
        if !blocked {
            save = ctx.input_mut(|i| i.consume_key(egui::Modifiers::CTRL, egui::Key::S));
            close = ctx.input_mut(|i| i.consume_key(egui::Modifiers::CTRL, egui::Key::W));
            run = ctx.input_mut(|i| i.consume_key(egui::Modifiers::CTRL, egui::Key::R));
        }
        egui::TopBottomPanel::top(egui::Id::new(("script_commands", self.id))).show(ctx, |ui| {
            ui.add_enabled_ui(!blocked, |ui| {
                egui::MenuBar::new().ui(ui, |ui| {
                    ui.menu_button(t("File", "文件(F)"), |ui| {
                        if ui.button(t("Save", "保存(S)")).clicked() {
                            save = true;
                            ui.close();
                        }
                        if ui.button(t("Save As...", "另存为(A)...")).clicked() {
                            save_as = true;
                            ui.close();
                        }
                        ui.separator();
                        if ui.button(t("Close", "关闭(C)")).clicked() {
                            close = true;
                            ui.close();
                        }
                    });
                    ui.menu_button(t("Edit", "编辑(E)"), |ui| {
                        if ui.button(t("Copy All", "复制全部")).clicked() {
                            ctx.copy_text(self.text.clone());
                            ui.close();
                        }
                    });
                });
                ui.horizontal(|ui| {
                    let (rect, _) =
                        ui.allocate_exact_size(egui::vec2(18.0, 18.0), egui::Sense::hover());
                    crate::icons::paint(
                        ui.painter(),
                        rect,
                        if self.language == Language::Julia {
                            crate::icons::Icon::Julia
                        } else {
                            crate::icons::Icon::Script
                        },
                    );
                    ui.label(self.language.label());
                    if ui
                        .add_enabled(!busy, egui::Button::new(t("Run Script", "运行脚本")))
                        .on_hover_text("Ctrl+R")
                        .clicked()
                    {
                        run = true;
                    }
                    if ui.button(t("Save", "保存")).clicked() {
                        save = true;
                    }
                });
            });
        });
        egui::TopBottomPanel::bottom(egui::Id::new(("script_output", self.id)))
            .resizable(true)
            .default_height(130.0)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    ui.strong(t("Output", "输出"));
                    if ui.small_button(t("Copy", "复制")).clicked() {
                        ctx.copy_text(self.output.clone());
                    }
                });
                if !self.error.is_empty() {
                    ui.colored_label(Color32::DARK_RED, &self.error);
                }
                egui::ScrollArea::both().show(ui, |ui| {
                    ui.monospace(&self.output);
                });
            });
        egui::CentralPanel::default().show(ctx, |ui| {
            ui.add_enabled_ui(!blocked, |ui| {
                egui::ScrollArea::both().show(ui, |ui| {
                    ui.horizontal_top(|ui| {
                        if prefs.script_line_numbers {
                            let numbers = (1..=self.text.lines().count().max(1)
                                + usize::from(self.text.ends_with('\n')))
                                .map(|i| i.to_string())
                                .collect::<Vec<_>>()
                                .join("\n");
                            ui.label(
                                RichText::new(numbers)
                                    .monospace()
                                    .size(prefs.script_font_size)
                                    .color(Color32::GRAY),
                            );
                        }
                        ui.add(
                            egui::TextEdit::multiline(&mut self.text)
                                .code_editor()
                                .font(egui::FontId::monospace(prefs.script_font_size))
                                .desired_width(f32::INFINITY)
                                .desired_rows(28),
                        );
                    });
                });
            });
        });
        if run && !busy && !blocked {
            actions.push(Action::Run {
                id: self.id,
                language: self.language,
                source: self.text.clone(),
            });
        }
        if save {
            if self.path.is_none() {
                self.save_as(&directory);
            } else {
                self.save();
            }
        }
        if save_as {
            self.save_as(&directory);
        }
        if close {
            self.request_close();
        }
        if self.confirm {
            let mut choice = None;
            let response =
                egui::Modal::new(egui::Id::new(("script_close", self.id))).show(ctx, |ui| {
                    ui.strong(t("Save Changes", "保存更改"));
                    ui.label(self.title());
                    ui.horizontal(|ui| {
                        if ui.button(t("Save", "保存")).clicked() {
                            choice = Some(0);
                        }
                        if ui.button(t("Don't Save", "不保存")).clicked() {
                            choice = Some(1);
                        }
                        if ui.button(t("Cancel", "取消")).clicked() {
                            choice = Some(2);
                        }
                    });
                });
            if response.should_close() && choice.is_none() {
                choice = Some(2);
            }
            match choice {
                Some(0) => {
                    self.confirm = false;
                    if self.path.is_some() {
                        self.close = self.save();
                        if !self.close {
                            *quitting = false;
                        }
                    } else {
                        self.close_after_save = true;
                        self.save_as(&directory);
                    }
                }
                Some(1) => {
                    self.confirm = false;
                    self.close = true;
                }
                Some(2) => {
                    self.confirm = false;
                    *quitting = false;
                }
                _ => {}
            }
        }
        if let Some(mut picker) = self.picker.take() {
            let mut open = true;
            if let Some(path) = picker.show(ctx, &mut open) {
                let old = self.path.replace(PathBuf::from(path));
                if self.save() {
                    if self.close_after_save {
                        self.close = true;
                    }
                } else {
                    self.path = old;
                    *quitting = false;
                }
                self.close_after_save = false;
            } else if !open {
                self.close_after_save = false;
                *quitting = false;
            }
            if open {
                self.picker = Some(picker);
            }
        }
    }
}

#[derive(Default)]
pub struct Scripts {
    documents: Vec<Document>,
    next_id: u64,
    quitting: bool,
}
impl Scripts {
    pub fn window_entries(&self) -> Vec<crate::window_list::Entry> {
        self.documents
            .iter()
            .filter(|d| !d.close)
            .map(|doc| crate::window_list::Entry {
                target: crate::window_list::Target::Script(doc.id),
                title: format!("{}{}", if doc.dirty() { "* " } else { "" }, doc.title()),
                icon: if doc.language == Language::Julia {
                    crate::icons::Icon::Julia
                } else {
                    crate::icons::Icon::Script
                },
                used: Some(doc.last_used),
                opened: Some(doc.opened),
                parent: None,
                hidden: doc.hidden,
                minimized: doc.minimized,
            })
            .collect()
    }

    pub fn focus(&mut self, id: u64) {
        if let Some(doc) = self.documents.iter_mut().find(|d| d.id == id && !d.close) {
            doc.focus = true;
            doc.hidden = false;
            doc.minimize = Some(false);
            doc.last_used = std::time::Instant::now();
        }
    }

    /// Hidden documents keep their text and state but have no window.
    pub fn set_hidden(&mut self, id: u64, hidden: bool) {
        if let Some(doc) = self.documents.iter_mut().find(|d| d.id == id && !d.close) {
            doc.hidden = hidden;
        }
    }

    pub fn set_minimized(&mut self, id: u64, minimized: bool) {
        if let Some(doc) = self.documents.iter_mut().find(|d| d.id == id && !d.close) {
            doc.minimize = Some(minimized);
        }
    }

    /// Close from the window list; unsaved documents ask first.
    pub fn close(&mut self, id: u64) {
        if let Some(doc) = self.documents.iter_mut().find(|d| d.id == id && !d.close) {
            doc.hidden = false;
            doc.request_close();
        }
    }

    pub fn new_document(&mut self, language: Language, source: String) -> u64 {
        self.next_id += 1;
        self.documents.push(Document {
            id: self.next_id,
            language,
            text: source,
            saved: String::new(),
            path: None,
            output: String::new(),
            error: String::new(),
            close: false,
            confirm: false,
            focus: true,
            last_used: std::time::Instant::now(),
            opened: std::time::Instant::now(),
            hidden: false,
            minimize: None,
            minimized: false,
            was_focused: false,
            picker: None,
            close_after_save: false,
        });
        self.next_id
    }
    pub fn open(&mut self, path: &Path) -> Result<(), String> {
        if let Some(doc) = self
            .documents
            .iter_mut()
            .find(|d| d.path.as_deref() == Some(path))
        {
            doc.focus = true;
            return Ok(());
        }
        let text = std::fs::read_to_string(path).map_err(|e| e.to_string())?;
        let language = if path
            .extension()
            .is_some_and(|e| e.eq_ignore_ascii_case("jl"))
        {
            Language::Julia
        } else {
            Language::Jsl
        };
        self.new_document(language, text.clone());
        let doc = self.documents.last_mut().unwrap();
        doc.path = Some(path.into());
        doc.saved = text;
        Ok(())
    }
    pub fn complete(&mut self, id: u64, output: String, error: String) {
        if let Some(doc) = self.documents.iter_mut().find(|d| d.id == id) {
            doc.output = output;
            doc.error = error;
            doc.focus = true;
        }
    }
    /// Ask about script edits before closing the application, one document at a time.
    pub fn request_quit(&mut self) -> bool {
        if self.documents.iter().any(|d| d.dirty()) {
            self.quitting = true;
            false
        } else {
            true
        }
    }
    pub fn show(&mut self, ctx: &egui::Context, busy: bool, prefs: &Prefs) -> Vec<Action> {
        if self.quitting
            && !self
                .documents
                .iter()
                .any(|d| d.confirm || d.close_after_save)
        {
            if let Some(doc) = self.documents.iter_mut().find(|d| d.dirty() && !d.close) {
                doc.request_close();
            }
        }
        let mut actions = vec![];
        for doc in &mut self.documents {
            if doc.close || doc.hidden {
                continue;
            }
            let title = format!(
                "{}{} — {} — QingFeng",
                if doc.dirty() { "* " } else { "" },
                doc.title(),
                doc.language.label()
            );
            ctx.show_viewport_immediate(
                egui::ViewportId::from_hash_of(("code_document", doc.id)),
                egui::ViewportBuilder::default()
                    .with_icon(crate::icons::application_icon())
                    .with_app_id("org.qingfeng.QingFeng")
                    .with_title(title)
                    .with_inner_size([950.0, 720.0]),
                |child, _| doc.ui(child, busy, prefs, &mut actions, &mut self.quitting),
            );
        }
        self.documents.retain(|d| !d.close);
        if self.quitting && !self.documents.iter().any(|d| d.dirty()) {
            self.quitting = false;
            actions.push(Action::QuitReady);
        }
        if self.quitting {
            ctx.request_repaint();
        }
        actions
    }
    pub fn render_preview(&mut self, ctx: &egui::Context, prefs: &Prefs) {
        if let Some(doc) = self.documents.last_mut() {
            doc.ui(ctx, false, prefs, &mut vec![], &mut false);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn different_script_languages_keep_independent_edits_and_block_quit() {
        let mut scripts = Scripts::default();
        scripts.new_document(Language::Jsl, ":x[1]=2;".into());
        scripts.new_document(Language::Julia, "println(2+3)".into());
        assert_eq!(scripts.documents.len(), 2);
        assert!(!scripts.request_quit());
        assert_eq!(scripts.documents[0].language.operation(), "run_script");
        assert_eq!(
            scripts.documents[1].language.operation(),
            "run_julia_script"
        );
        scripts.documents[0].saved = scripts.documents[0].text.clone();
        assert!(!scripts.request_quit());
        scripts.documents[1].saved = scripts.documents[1].text.clone();
        assert!(scripts.request_quit());
    }

    #[test]
    fn julia_document_round_trip_and_failed_save_preserve_edits() {
        let directory =
            std::env::temp_dir().join(format!("qingfeng-script-test-{}", std::process::id()));
        std::fs::create_dir_all(&directory).unwrap();
        let path = directory.join("测试.jl");
        let mut scripts = Scripts::default();
        scripts.new_document(Language::Julia, "println(\"你好\")\n".into());
        let doc = &mut scripts.documents[0];
        doc.path = Some(path.clone());
        assert!(doc.save());
        assert!(!doc.dirty());
        let mut reopened = Scripts::default();
        reopened.open(&path).unwrap();
        assert_eq!(reopened.documents[0].language, Language::Julia);
        assert_eq!(reopened.documents[0].text, doc.text);
        doc.text.push_str("error(\"test\")\n");
        doc.path = Some(directory.join("missing").join("cannot-save.jl"));
        assert!(!doc.save());
        assert!(doc.dirty());
        assert!(!doc.error.is_empty());
        assert_eq!(std::fs::read_to_string(&path).unwrap(), doc.saved);
        std::fs::remove_dir_all(directory).unwrap();
    }
}
