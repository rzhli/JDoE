//! Home window Recent Files pane: filter grammar, pinning, ordering, selection
//! and menus. Behaviour follows the reference shell (see
//! docs/evidence/home-recent-files-20261127.md).
use crate::{
    i18n::t,
    icons::{self, Icon},
};
use eframe::egui::{self, Color32, RichText, Ui};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeSet, HashMap};
use std::path::Path;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Sort {
    /// Most recently used first: the order Julia keeps the list in.
    #[default]
    Recent,
    Name,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub sort: Sort,
    pub large_icons: bool,
    pub pinned: Vec<String>,
}

pub const DATA_TABLE: u32 = 1;
pub const EXCEL: u32 = 2;
pub const TEXT: u32 = 8;
pub const OTHER_DATA: u32 = 16;
pub const SCRIPT: u32 = 32;
pub const OTHER: u32 = 1 << 20;
pub const ALL_DATA: u32 = DATA_TABLE | EXCEL | TEXT | OTHER_DATA;
pub const ALL: u32 = ALL_DATA | SCRIPT | OTHER;

/// File kind by extension, limited to what QingFeng opens.
pub fn kind(path: &str) -> u32 {
    let extension = Path::new(path)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_lowercase();
    match extension.as_str() {
        "qf" | "jmp" => DATA_TABLE,
        "xlsx" | "xlsm" | "xls" => EXCEL,
        "csv" | "txt" | "tsv" | "dat" => TEXT,
        "sqlite" | "sqlite3" | "db" | "parquet" | "h5" | "hdf5" | "arrow" | "json" => OTHER_DATA,
        "jl" | "jsl" => SCRIPT,
        _ => OTHER,
    }
}

fn kind_icon(path: &str) -> Icon {
    match kind(path) {
        SCRIPT => Icon::Script,
        OTHER_DATA => Icon::Database,
        OTHER => Icon::Open,
        _ => Icon::NewTable,
    }
}

/// Checking a kind while everything is shown narrows to that kind; otherwise
/// the kind is toggled. An empty mask means everything again.
pub fn toggle_mask(all: u32, mask: u32, kind: u32) -> u32 {
    let next = if kind == all || mask == all {
        kind
    } else if mask & kind == kind {
        mask & !kind
    } else {
        mask | kind
    };
    if next == 0 { all } else { next }
}

pub fn toggle_kind(mask: u32, kind: u32) -> u32 {
    toggle_mask(ALL, mask, kind)
}

/// Search box grammar, words separated by blanks, case-insensitive:
/// `word` name contains, `-word` name excludes, `.word` name starts with,
/// `word.` name without extension ends with, `/word` folder contains,
/// `-/word` folder excludes (`\` works like `/`).
#[derive(Debug, Default, PartialEq)]
pub struct Search {
    starts: Option<String>,
    ends: Option<String>,
    contains: Vec<String>,
    excludes: Vec<String>,
    dir_contains: Vec<String>,
    dir_excludes: Vec<String>,
}

impl Search {
    pub fn parse(text: &str) -> Self {
        let mut search = Self::default();
        let slash = |c: char| c == '/' || c == '\\';
        for word in text.to_lowercase().split([' ', '\t']).filter(|w| !w.is_empty()) {
            let mut chars = word.chars();
            let first = chars.next().unwrap();
            let rest = chars.as_str();
            if first == '.' {
                if !rest.is_empty() {
                    search.starts = Some(rest.into());
                }
            } else if first == '-' {
                if rest.len() > 1 && rest.starts_with(slash) {
                    search.dir_excludes.push(rest[1..].into());
                } else if !rest.is_empty() {
                    search.excludes.push(rest.into());
                }
            } else if slash(first) {
                if !rest.is_empty() {
                    search.dir_contains.push(rest.into());
                }
            } else if let Some(stem) = word.strip_suffix('.') {
                search.ends = Some(stem.into());
            } else {
                search.contains.push(word.into());
            }
        }
        search
    }

    pub fn is_empty(&self) -> bool {
        *self == Self::default()
    }

    pub fn accepts(&self, path: &str) -> bool {
        let lower = path.to_lowercase();
        let path = Path::new(&lower);
        let text = |part: Option<&std::ffi::OsStr>| {
            part.map(|s| s.to_string_lossy().into_owned()).unwrap_or_default()
        };
        let name = text(path.file_name());
        let stem = text(path.file_stem());
        let dir = text(path.parent().map(Path::as_os_str));
        self.starts.as_ref().is_none_or(|s| name.starts_with(s))
            && self.ends.as_ref().is_none_or(|s| stem.ends_with(s))
            && !self.excludes.iter().any(|s| name.contains(s))
            && self.contains.iter().all(|s| name.contains(s))
            && self.dir_contains.iter().all(|s| dir.contains(s))
            && !self.dir_excludes.iter().any(|s| dir.contains(s))
    }
}

fn display_name(path: &str) -> String {
    Path::new(path)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| path.to_owned())
}

/// Visible rows: pinned files first, then the rest; each group keeps recent
/// order or is sorted by name. The flag marks pinned rows.
pub fn arrange(
    files: &[String],
    settings: &Settings,
    search: &Search,
    kinds: u32,
) -> Vec<(String, bool)> {
    let mut rows: Vec<(String, bool)> = files
        .iter()
        .filter(|p| (kinds == ALL || kind(p) & kinds != 0) && search.accepts(p))
        .map(|p| (p.clone(), settings.pinned.contains(p)))
        .collect();
    if settings.sort == Sort::Name {
        rows.sort_by_key(|(p, _)| display_name(p).to_lowercase());
    }
    rows.sort_by_key(|(_, pinned)| !pinned);
    rows
}

pub enum Action {
    Open(Vec<String>),
    Remove(Vec<String>),
    CopyPath(String),
    OpenFolder(String),
    ToggleLayout,
    FocusFilter,
}

pub struct Pane {
    selected: BTreeSet<String>,
    anchor: Option<String>,
    kinds: u32,
    /// Existence is checked once per list and on Refresh, not every frame.
    exists: HashMap<String, bool>,
    confirm_remove: Option<Vec<String>>,
    /// Where the Settings tool was last drawn.
    pub(crate) gear: egui::Rect,
}

impl Default for Pane {
    fn default() -> Self {
        Self {
            selected: BTreeSet::new(),
            anchor: None,
            kinds: ALL,
            exists: HashMap::new(),
            confirm_remove: None,
            gear: egui::Rect::NOTHING,
        }
    }
}

fn menu_item(ui: &mut Ui, text: impl Into<egui::WidgetText>) -> bool {
    let clicked = ui.button(text).clicked();
    if clicked {
        ui.close();
    }
    clicked
}

fn pin_glyph(painter: &egui::Painter, rect: egui::Rect, pinned: bool, color: Color32) {
    let s = rect.width() / 12.0;
    let p = |x: f32, y: f32| rect.min + egui::vec2(x * s, y * s);
    let stroke = egui::Stroke::new(1.2_f32, color);
    let head = vec![p(4.0, 1.0), p(8.0, 1.0), p(8.0, 5.0), p(10.0, 7.0), p(2.0, 7.0), p(4.0, 5.0)];
    if pinned {
        painter.add(egui::Shape::convex_polygon(head, color, stroke));
    } else {
        painter.add(egui::Shape::closed_line(head, stroke));
    }
    painter.line_segment([p(6.0, 7.0), p(6.0, 11.5)], stroke);
}

impl Pane {
    pub fn selected(&self) -> Vec<String> {
        self.selected.iter().cloned().collect()
    }

    fn refresh(&mut self, files: &[String]) {
        self.exists = files.iter().map(|p| (p.clone(), Path::new(p).exists())).collect();
    }

    fn missing(&self, path: &str) -> bool {
        self.exists.get(path) == Some(&false)
    }

    fn any_missing(&self, files: &[String]) -> bool {
        files.iter().any(|p| self.missing(p))
    }

    fn remove(&mut self, paths: Vec<String>, actions: &mut Vec<Action>) {
        if paths.len() > 1 {
            self.confirm_remove = Some(paths);
        } else if !paths.is_empty() {
            actions.push(Action::Remove(paths));
        }
    }

    /// Sorting, icon size, refresh and missing-item entries shared by the
    /// settings menu and the row menu.
    fn view_items(
        &mut self,
        ui: &mut Ui,
        files: &[String],
        settings: &mut Settings,
        layout: bool,
        actions: &mut Vec<Action>,
    ) {
        for (order, label) in [
            (Sort::Name, t("Sort by Name", "按名称排序(N)")),
            (Sort::Recent, t("Sort by Recently Used", "按最近使用排序")),
        ] {
            if menu_item(ui, label) {
                settings.sort = order;
            }
        }
        if layout {
            ui.separator();
            if menu_item(ui, t("Toggle Layout", "切换布局")) {
                actions.push(Action::ToggleLayout);
            }
        }
        let size = if settings.large_icons {
            t("Show Small Icons", "显示小图标")
        } else {
            t("Show Large Icons", "显示大图标")
        };
        if menu_item(ui, size) {
            settings.large_icons = !settings.large_icons;
        }
        ui.separator();
        if menu_item(ui, t("Refresh", "刷新")) {
            self.refresh(files);
        }
        if self.any_missing(files) && menu_item(ui, t("Remove Missing Items", "删除缺失项")) {
            let gone = files.iter().filter(|p| self.missing(p)).cloned().collect();
            actions.push(Action::Remove(gone));
        }
    }

    fn settings_menu(
        &mut self,
        ui: &mut Ui,
        files: &[String],
        settings: &mut Settings,
        actions: &mut Vec<Action>,
    ) {
        ui.set_min_width(200.0);
        ui.menu_button(t("Show", "显示"), |ui| {
            let present = files.iter().fold(0, |mask, p| mask | kind(p));
            let mut entry = |ui: &mut Ui, mask: u32, label: &str| {
                let mut on = if self.kinds == ALL { mask == ALL } else { self.kinds & mask == mask };
                if ui.checkbox(&mut on, label).clicked() {
                    self.kinds = toggle_kind(self.kinds, mask);
                    ui.close();
                }
            };
            entry(ui, ALL, t("All Files", "全部文件(F)"));
            if present != 0 {
                ui.separator();
            }
            for (mask, label) in [
                (DATA_TABLE, t("Data Tables", "数据表(D)")),
                (EXCEL, t("Excel Files", "Excel 文件(E)")),
                (TEXT, t("Text Files", "文本文件(T)")),
                (OTHER_DATA, t("Other Data Files", "其他数据文件(O)")),
            ] {
                if present & mask != 0 {
                    entry(ui, mask, label);
                }
            }
            if present & ALL_DATA != 0 {
                entry(ui, ALL_DATA, t("All Data Files", "所有数据文件(A)"));
                ui.separator();
            }
            if present & SCRIPT != 0 {
                entry(ui, SCRIPT, t("Scripts", "脚本(C)"));
            }
            if present & OTHER != 0 {
                entry(ui, OTHER, t("Other Files", "其他文件(H)"));
            }
        });
        ui.separator();
        self.view_items(ui, files, settings, true, actions);
    }

    fn row_menu(
        &mut self,
        ui: &mut Ui,
        files: &[String],
        settings: &mut Settings,
        actions: &mut Vec<Action>,
    ) {
        ui.set_min_width(210.0);
        let chosen = self.selected();
        if !chosen.is_empty() {
            if menu_item(ui, RichText::new(t("Open", "打开(O)")).strong()) {
                actions.push(Action::Open(chosen.clone()));
            }
            ui.separator();
            let many = chosen.len() > 1;
            if chosen.iter().any(|p| !settings.pinned.contains(p)) {
                let label = if many { t("Pin Files", "固定多个文件") } else { t("Pin File", "固定文件") };
                if menu_item(ui, label) {
                    for path in &chosen {
                        if !settings.pinned.contains(path) {
                            settings.pinned.push(path.clone());
                        }
                    }
                }
            }
            if chosen.iter().any(|p| settings.pinned.contains(p)) {
                let label = if many {
                    t("Unpin Files", "取消固定多个文件")
                } else {
                    t("Unpin File", "取消固定文件")
                };
                if menu_item(ui, label) {
                    settings.pinned.retain(|p| !chosen.contains(p));
                }
            }
            if menu_item(ui, t("Remove From List", "从列表中删除(M)")) {
                self.remove(chosen.clone(), actions);
            }
            if !many {
                if menu_item(ui, t("Copy As Path", "复制为路径(C)")) {
                    actions.push(Action::CopyPath(chosen[0].clone()));
                }
                if menu_item(ui, t("Open Containing Folder", "打开包含文件夹")) {
                    actions.push(Action::OpenFolder(chosen[0].clone()));
                }
            }
            ui.separator();
        }
        self.view_items(ui, files, settings, false, actions);
    }

    fn click(&mut self, path: &str, order: &[String], modifiers: egui::Modifiers) {
        if modifiers.shift {
            let at = |p: &str| order.iter().position(|q| q == p);
            if let (Some(a), Some(b)) = (self.anchor.as_deref().and_then(at), at(path)) {
                self.selected = order[a.min(b)..=a.max(b)].iter().cloned().collect();
                return;
            }
        }
        if modifiers.command {
            if !self.selected.remove(path) {
                self.selected.insert(path.to_owned());
            }
        } else {
            self.selected = BTreeSet::from([path.to_owned()]);
        }
        self.anchor = Some(path.to_owned());
    }

    fn row(
        &mut self,
        ui: &mut Ui,
        path: &str,
        pinned: bool,
        order: &[String],
        files: &[String],
        settings: &mut Settings,
        enabled: bool,
        actions: &mut Vec<Action>,
    ) {
        let large = settings.large_icons;
        let (icon_size, font_size, pin_size) = if large { (32.0, 20.0, 24.0) } else { (16.0, 13.0, 12.0) };
        let height = (icon_size + 2.0_f32).max(font_size + 7.0);
        let (rect, response) =
            ui.allocate_exact_size(egui::vec2(ui.available_width(), height), egui::Sense::click());
        let name = display_name(path);
        response.widget_info(|| {
            egui::WidgetInfo::labeled(egui::WidgetType::Button, ui.is_enabled(), &name)
        });
        let selected = self.selected.contains(path);
        let pin_rect = egui::Rect::from_center_size(
            egui::pos2(rect.right() - 3.0 - pin_size / 2.0, rect.center().y),
            egui::vec2(pin_size, pin_size),
        );
        let over_pin = response.hovered()
            && ui.input(|i| i.pointer.hover_pos()).is_some_and(|p| pin_rect.expand(2.0).contains(p));
        if ui.is_rect_visible(rect) {
            let visuals = ui.visuals();
            if selected {
                ui.painter().rect_filled(rect, 4.0, visuals.selection.bg_fill);
            } else if response.hovered() {
                ui.painter().rect_filled(rect, 4.0, visuals.widgets.hovered.weak_bg_fill);
            }
            let mut painter = ui.painter().with_clip_rect(ui.clip_rect().intersect(rect));
            if self.missing(path) {
                painter.set_opacity(0.5);
            }
            icons::paint(
                &painter,
                egui::Rect::from_min_size(
                    egui::pos2(rect.left() + 2.0, rect.center().y - icon_size / 2.0),
                    egui::vec2(icon_size, icon_size),
                ),
                kind_icon(path),
            );
            let text_color = visuals.text_color();
            let text_clip = egui::Rect::from_min_max(
                rect.min,
                egui::pos2(pin_rect.left() - 3.0, rect.bottom()),
            );
            painter.with_clip_rect(text_clip).text(
                egui::pos2(rect.left() + icon_size + 6.0, rect.center().y),
                egui::Align2::LEFT_CENTER,
                &name,
                egui::FontId::proportional(font_size),
                text_color,
            );
            if pinned || response.hovered() {
                if over_pin {
                    ui.painter().rect_filled(pin_rect.expand(2.0), 2.0, Color32::from_black_alpha(24));
                }
                pin_glyph(ui.painter(), pin_rect, pinned, text_color);
            }
        }
        if response.secondary_clicked() && !selected {
            self.click(path, order, egui::Modifiers::NONE);
        }
        if response.clicked() && over_pin {
            if pinned {
                settings.pinned.retain(|p| p != path);
            } else {
                settings.pinned.push(path.to_owned());
            }
        } else if response.double_clicked() {
            if enabled {
                actions.push(Action::Open(vec![path.to_owned()]));
            }
        } else if response.clicked() {
            self.click(path, order, ui.input(|i| i.modifiers));
        }
        response.context_menu(|ui| self.row_menu(ui, files, settings, actions));
        if over_pin {
            let tip = if pinned { t("Unpin File", "取消固定文件") } else { t("Pin File", "固定文件") };
            response.on_hover_text(tip);
        } else {
            response.on_hover_text(path);
        }
    }

    /// Title row: heading at the left, Open Selected and Settings at the right.
    fn header(
        &mut self,
        ui: &mut Ui,
        files: &[String],
        settings: &mut Settings,
        enabled: bool,
        actions: &mut Vec<Action>,
    ) {
        ui.horizontal(|ui| {
            ui.set_min_height(22.0);
            ui.add_space(10.0);
            ui.label(RichText::new(t("Recent Files", "最近使用的文件")).size(16.0));
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                let gear = icons::button(ui, Icon::Settings, "", true)
                    .on_hover_text(t("Settings", "设置"));
                self.gear = gear.rect;
                egui::Popup::menu(&gear).show(|ui| self.settings_menu(ui, files, settings, actions));
                if !self.selected.is_empty()
                    && icons::button(ui, Icon::Open, "", enabled)
                        .on_hover_text(t("Open Selected", "打开选定项"))
                        .clicked()
                {
                    actions.push(Action::Open(self.selected()));
                }
            });
        });
    }

    pub fn ui(
        &mut self,
        ui: &mut Ui,
        files: &[String],
        filter: &mut String,
        settings: &mut Settings,
        enabled: bool,
    ) -> Vec<Action> {
        let mut actions = Vec::new();
        if self.exists.len() != files.len() || files.iter().any(|p| !self.exists.contains_key(p)) {
            self.refresh(files);
        }
        self.selected.retain(|p| files.contains(p));
        let height = ui.available_height();
        self.header(ui, files, settings, enabled, &mut actions);
        let size = egui::vec2(ui.available_width(), (height - 29.0).max(120.0));
        egui::Frame::new()
            .stroke(egui::Stroke::new(1.0_f32, Color32::from_gray(231)))
            .corner_radius(4)
            .fill(Color32::from_gray(253))
            .show(ui, |ui| {
                ui.set_min_size(size);
                ui.set_max_size(size);
                let field = ui.add(
                    egui::TextEdit::singleline(filter)
                        .id(egui::Id::new("home_filter"))
                        .hint_text(RichText::new(t("Filter (Ctrl+F)", "过滤器 (Ctrl+F)")).italics())
                        .margin(egui::Margin { left: 4, right: 25, top: 3, bottom: 3 })
                        .desired_width(f32::INFINITY),
                );
                icons::paint(
                    ui.painter(),
                    egui::Rect::from_center_size(
                        field.rect.right_center() - egui::vec2(12.0, 0.0),
                        egui::vec2(15.0, 15.0),
                    ),
                    Icon::Search,
                );
                ui.add_space(5.0);
                if files.is_empty() {
                    ui.painter().text(
                        ui.available_rect_before_wrap().center(),
                        egui::Align2::CENTER_CENTER,
                        t(
                            "Open an existing data file or create a new one.",
                            "打开现有数据文件或创建一个新数据文件。",
                        ),
                        egui::FontId::new(16.0, egui::FontFamily::Proportional),
                        Color32::from_gray(85),
                    );
                    return;
                }
                let search = Search::parse(filter);
                let rows = arrange(files, settings, &search, self.kinds);
                let order: Vec<String> = rows.iter().map(|(p, _)| p.clone()).collect();
                let filtering = self.kinds != ALL || !search.is_empty();
                let footer = if filtering { 20.0 } else { 0.0 };
                let background = egui::ScrollArea::vertical()
                    .id_salt("recent_files")
                    .auto_shrink([false, false])
                    .max_height((ui.available_height() - footer).max(0.0))
                    .show(ui, |ui| {
                        ui.spacing_mut().item_spacing.y = 0.0;
                        let mut was_pinned = false;
                        for (path, pinned) in &rows {
                            if was_pinned && !pinned {
                                ui.separator();
                            }
                            was_pinned = *pinned;
                            self.row(ui, path, *pinned, &order, files, settings, enabled, &mut actions);
                        }
                        ui.allocate_response(ui.available_size(), egui::Sense::click())
                    })
                    .inner;
                if background.clicked() {
                    self.selected.clear();
                }
                background.context_menu(|ui| self.row_menu(ui, files, settings, &mut actions));
                if filtering {
                    let text = t("Showing ^N of ^MAX", "显示 ^N 个，共 ^MAX 个")
                        .replace("^N", &rows.len().to_string())
                        .replace("^MAX", &files.len().to_string());
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        ui.add_space(4.0);
                        ui.label(RichText::new(text).italics());
                    });
                }
                // Keys act on the list unless a text field is being edited.
                if !ui.ctx().wants_keyboard_input() || field.has_focus() {
                    let (enter, delete, escape, find) = ui.input(|i| {
                        (
                            i.modifiers.is_none() && i.key_pressed(egui::Key::Enter),
                            i.modifiers.is_none() && i.key_pressed(egui::Key::Delete),
                            i.modifiers.is_none() && i.key_pressed(egui::Key::Escape),
                            i.modifiers.command_only() && i.key_pressed(egui::Key::F),
                        )
                    });
                    if escape && !filter.is_empty() {
                        filter.clear();
                    }
                    if find {
                        actions.push(Action::FocusFilter);
                    }
                    if !field.has_focus() && !self.selected.is_empty() {
                        if enter && enabled {
                            actions.push(Action::Open(self.selected()));
                        } else if delete {
                            self.remove(self.selected(), &mut actions);
                        }
                    }
                }
            });
        self.confirm(ui.ctx(), &mut actions);
        actions
    }

    fn confirm(&mut self, ctx: &egui::Context, actions: &mut Vec<Action>) {
        let Some(paths) = self.confirm_remove.take() else { return };
        let mut answer = None;
        egui::Modal::new(egui::Id::new("recent_remove_confirm")).show(ctx, |ui| {
            ui.set_max_width(360.0);
            ui.label(t(
                "Remove all selected files from the Recent Files list?",
                "从最近打开的文件列表中删除所有选定的文件？",
            ));
            ui.add_space(8.0);
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if ui.button(t("No", "否")).clicked() {
                    answer = Some(false);
                }
                if ui.button(t("Yes", "是")).clicked() {
                    answer = Some(true);
                }
            });
        });
        match answer {
            Some(true) => actions.push(Action::Remove(paths)),
            Some(false) => {}
            None => self.confirm_remove = Some(paths),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn files() -> Vec<String> {
        ["/data/runs/Zinc.csv", "/data/old/alpha.xlsx", "/home/me/fit.jl", "/data/runs/beta_final.csv"]
            .map(String::from)
            .to_vec()
    }

    fn names(text: &str) -> Vec<String> {
        let search = Search::parse(text);
        files().iter().filter(|p| search.accepts(p)).map(|p| display_name(p)).collect()
    }

    #[test]
    fn search_grammar_matches_names_and_folders() {
        assert_eq!(names("").len(), 4);
        assert!(Search::parse("  \t ").is_empty());
        assert_eq!(names("ZINC"), ["Zinc.csv"]);
        assert_eq!(names("csv -zinc"), ["beta_final.csv"]);
        assert_eq!(names(".al"), ["alpha.xlsx"]);
        assert_eq!(names("final."), ["beta_final.csv"]);
        assert_eq!(names("/runs"), ["Zinc.csv", "beta_final.csv"]);
        assert_eq!(names("\\runs beta"), ["beta_final.csv"]);
        assert_eq!(names("-/runs"), ["alpha.xlsx", "fit.jl"]);
        assert_eq!(names("-\\runs -fit"), ["alpha.xlsx"]);
        // A lone marker carries no condition.
        assert_eq!(names(". - /").len(), 4);
    }

    #[test]
    fn kinds_toggle_like_the_show_menu() {
        assert_eq!(toggle_kind(ALL, TEXT), TEXT);
        assert_eq!(toggle_kind(TEXT, EXCEL), TEXT | EXCEL);
        assert_eq!(toggle_kind(TEXT | EXCEL, TEXT), EXCEL);
        assert_eq!(toggle_kind(TEXT, TEXT), ALL);
        assert_eq!(toggle_kind(SCRIPT, ALL), ALL);
        assert_eq!(kind("a.XLSX"), EXCEL);
        assert_eq!(kind("notes"), OTHER);
    }

    #[test]
    fn pinned_rows_lead_and_each_group_sorts() {
        let mut settings = Settings { pinned: vec!["/home/me/fit.jl".into()], ..Default::default() };
        let order = |settings: &Settings, kinds| -> Vec<String> {
            arrange(&files(), settings, &Search::default(), kinds)
                .iter()
                .map(|(p, _)| display_name(p))
                .collect()
        };
        assert_eq!(order(&settings, ALL), ["fit.jl", "Zinc.csv", "alpha.xlsx", "beta_final.csv"]);
        settings.sort = Sort::Name;
        assert_eq!(order(&settings, ALL), ["fit.jl", "alpha.xlsx", "beta_final.csv", "Zinc.csv"]);
        assert_eq!(order(&settings, ALL_DATA), ["alpha.xlsx", "beta_final.csv", "Zinc.csv"]);
        assert_eq!(order(&settings, SCRIPT), ["fit.jl"]);
    }

    #[test]
    fn selection_extends_with_shift_and_toggles_with_command() {
        let order = files();
        let mut pane = Pane::default();
        pane.click(&order[0], &order, egui::Modifiers::NONE);
        pane.click(&order[2], &order, egui::Modifiers::SHIFT);
        assert_eq!(pane.selected.len(), 3);
        pane.click(&order[1], &order, egui::Modifiers::COMMAND);
        assert_eq!(pane.selected, BTreeSet::from([order[0].clone(), order[2].clone()]));
        pane.click(&order[3], &order, egui::Modifiers::NONE);
        assert_eq!(pane.selected(), [order[3].clone()]);
    }
}
