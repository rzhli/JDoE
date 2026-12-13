//! A table-wide row-state filter. Its native window never limits the data grid.
use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;
use std::{
    collections::HashSet,
    sync::atomic::{AtomicU64, Ordering},
    time::Instant,
};

static NEXT_WINDOW: AtomicU64 = AtomicU64::new(1);

#[derive(Clone, Debug, Default)]
pub struct Term {
    pub column: String,
    pub values: Vec<String>,
    pub search: String,
    /// Columns of one group are combined with AND; groups with OR.
    pub group: u64,
    pub low: Option<f64>,
    pub high: Option<f64>,
    find: bool,
    by_count: bool,
    anchor: Option<usize>,
}

/// Work the hosting window performs after drawing the filter.
pub enum Action {
    Copy(String),
    ScriptWindow(String),
}

#[derive(Clone, Copy, PartialEq)]
enum PromptKind {
    Favorite,
    Script,
    Where,
}

struct Prompt {
    kind: PromptKind,
    name: String,
    focus: bool,
}

const TEAL: egui::Color32 = egui::Color32::from_rgb(33, 122, 142);
const RED: egui::Color32 = egui::Color32::from_rgb(190, 51, 44);

#[derive(Clone)]
struct InFlight {
    serial: u64,
    revision: u64,
    action: String,
}

pub struct DataFilter {
    pub generation: u64,
    pub terms: Vec<Term>,
    pub join: String,
    pub invert: bool,
    pub select: bool,
    pub show: bool,
    pub include: bool,
    pub restore: bool,
    pub auto_clear: bool,
    pub conditional: bool,
    pub grouped_by_and: bool,
    pub show_histograms: bool,
    pub show_counts: bool,
    pub floating: bool,
    pub show_controls: bool,
    pub show_modes: bool,
    pub favorites: Vec<Value>,
    pub actions: Vec<Action>,
    pub groups: Vec<Value>,
    pub result: Option<Value>,
    pub error: String,
    pub closing: bool,
    pub focus: bool,
    pub focused: bool,
    pub used: Instant,
    pub opened: Instant,
    pub hidden: bool,
    pub minimize: Option<bool>,
    pub minimized: bool,
    pub initialized: bool,
    pub pending_apply: bool,
    pub refresh: bool,
    pending_options: bool,
    pending_script: Option<(String, &'static str)>,
    /// Target group of the open column chooser.
    adding: Option<u64>,
    menu_search: String,
    prompt: Option<Prompt>,
    column_search: String,
    column_selection: HashSet<String>,
    revision: u64,
    serial: u64,
    window: u64,
    in_flight: Option<InFlight>,
    failed_action: Option<String>,
}

impl DataFilter {
    pub fn new(snapshot: &Snapshot) -> Self {
        let mut filter = Self {
            generation: snapshot.table_generation,
            terms: Vec::new(),
            join: "and".into(),
            invert: false,
            select: true,
            show: false,
            include: false,
            restore: false,
            auto_clear: false,
            conditional: false,
            grouped_by_and: false,
            show_histograms: true,
            show_counts: true,
            floating: false,
            show_controls: true,
            show_modes: true,
            favorites: Vec::new(),
            actions: Vec::new(),
            groups: Vec::new(),
            result: None,
            error: String::new(),
            closing: false,
            focus: true,
            focused: false,
            used: Instant::now(),
            opened: Instant::now(),
            hidden: false,
            minimize: None,
            minimized: false,
            initialized: false,
            pending_apply: false,
            refresh: true,
            pending_options: false,
            pending_script: None,
            adding: None,
            menu_search: String::new(),
            prompt: None,
            column_search: String::new(),
            column_selection: HashSet::new(),
            revision: 0,
            serial: 0,
            window: NEXT_WINDOW.fetch_add(1, Ordering::Relaxed),
            in_flight: None,
            failed_action: None,
        };
        if !snapshot.data_filter.is_null() {
            filter.restore_config(&snapshot.data_filter);
            // A new window starts a new optional restore baseline.
            filter.restore = false;
        }
        filter
    }

    fn terms_from(config: &Value, old: &[Term]) -> Vec<Term> {
        config
            .as_array()
            .into_iter()
            .flatten()
            .enumerate()
            .filter_map(|(index, term)| {
                let column: String = term["column"].as_str()?.into();
                let local = old.iter().find(|term| term.column == column);
                Some(Term {
                    values: term["values"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter_map(|v| v.as_str().map(str::to_owned))
                        .collect(),
                    search: term["search"].as_str().unwrap_or("").into(),
                    group: term["group"].as_u64().unwrap_or(index as u64 + 1),
                    low: term["low"].as_f64(),
                    high: term["high"].as_f64(),
                    find: local.is_some_and(|term| term.find),
                    by_count: local.is_some_and(|term| term.by_count),
                    anchor: local.and_then(|term| term.anchor),
                    column,
                })
            })
            .collect()
    }

    fn restore_config(&mut self, config: &Value) {
        self.terms = Self::terms_from(&config["terms"], &self.terms);
        // Saved settings from before filter groups carry a single AND / OR choice.
        if config["terms"].as_array().is_some_and(|terms| terms.iter().all(|term| term["group"].as_u64().is_none()))
            && config["join"] != "or"
        {
            for term in &mut self.terms { term.group = 1; }
        }
        self.join = if config["join"] == "or" { "or" } else { "and" }.into();
        self.invert = config["invert"] == true;
        self.select = config["select"].as_bool().unwrap_or(true);
        self.show = config["show"] == true;
        self.include = config["include"] == true;
        self.restore = config["restore"] == true;
        self.auto_clear = config["auto_clear"] == true;
        self.conditional = config["conditional"] == true;
        self.grouped_by_and = config["grouped_by_and"] == true;
        self.show_histograms = config["show_histograms"].as_bool().unwrap_or(true);
        self.show_counts = config["show_counts"].as_bool().unwrap_or(true);
        self.floating = config["floating"] == true;
        self.show_controls = config["show_controls"].as_bool().unwrap_or(true);
        self.show_modes = config["show_modes"].as_bool().unwrap_or(true);
        self.favorites = config["favorites"].as_array().cloned().unwrap_or_default();
    }

    fn terms_value(&self) -> Vec<Value> {
        self.terms.iter().map(|term| {
            let mut value = native!({"column":term.column,"values":term.values,
                "search":term.search,"group":term.group});
            if let Some(low) = term.low { value["low"] = native!(low); }
            if let Some(high) = term.high { value["high"] = native!(high); }
            value
        }).collect()
    }

    pub fn config(&self) -> Value {
        native!({"terms":self.terms_value(),
            "join":self.join,"invert":self.invert,"select":self.select,"show":self.show,
            "include":self.include,"restore":self.restore,"auto_clear":self.auto_clear,
            "conditional":self.conditional,"grouped_by_and":self.grouped_by_and,
            "show_histograms":self.show_histograms,"show_counts":self.show_counts,
            "floating":self.floating,"show_controls":self.show_controls,
            "show_modes":self.show_modes,"favorites":self.favorites.clone()})
    }

    /// Opening or adding an empty column only reads the levels; it must not clear row selection.
    pub fn add(&mut self, column: &str) {
        if !column.is_empty() && !self.terms.iter().any(|term| term.column == column) {
            let last = self.terms.last().map_or(1, |term| term.group);
            let group = self.adding.unwrap_or(last);
            let at = self.terms.iter().rposition(|term| term.group == group)
                .map_or(self.terms.len(), |index| index + 1);
            self.terms.insert(at, Term {
                column: column.into(),
                group,
                ..Default::default()
            });
            self.preview_changed();
        }
    }

    pub fn changed(&mut self) {
        self.revision += 1;
        self.pending_apply = true;
        self.refresh = false;
    }

    pub fn preview_changed(&mut self) {
        self.revision += 1;
        self.refresh = true;
    }

    pub fn clear(&mut self) {
        for term in &mut self.terms {
            term.values.clear();
            term.search.clear();
            term.low = None;
            term.high = None;
        }
        self.invert = false;
        self.changed();
    }

    pub fn request_close(&mut self) {
        self.closing = true;
    }

    /// At most one request is issued at a time. Edits made while Julia is busy stay
    /// local and the next request contains their latest combined configuration.
    pub fn take_request(&mut self, busy: bool) -> Option<Value> {
        if busy || self.in_flight.is_some() {
            return None;
        }
        let action = if self.pending_apply {
            "apply"
        } else if self.pending_options {
            "options"
        } else if self.pending_script.is_some() {
            "save_script"
        } else if self.closing {
            "close"
        } else if self.refresh {
            "read"
        } else {
            return None;
        };
        Some(self.request(action))
    }

    pub fn request(&mut self, action: &str) -> Value {
        self.serial += 1;
        self.in_flight = Some(InFlight {
            serial: self.serial,
            revision: self.revision,
            action: action.into(),
        });
        if action == "apply" {
            self.pending_apply = false;
        }
        if action == "options" {
            self.pending_options = false;
        }
        let script = if action == "save_script" { self.pending_script.take() } else { None };
        self.refresh = false;
        let mut request = if action == "read" && !self.initialized || action == "close" {
            // No configuration on the initial read: ask the backend to restore
            // saved settings without applying them. Close uses the live baseline.
            native!({})
        } else {
            self.config()
        };
        request["op"] = native!("data_filter");
        request["action"] = native!(action);
        request["table_generation"] = native!(self.generation);
        request["request_serial"] = native!(self.serial);
        request["filter_window"] = native!(self.window);
        if let Some((name, kind)) = script {
            request["script_name"] = native!(name);
            request["script_kind"] = native!(kind);
        }
        request
    }

    fn matches_request(&self, request: &Value) -> bool {
        request["table_generation"].as_u64() == Some(self.generation)
            && request["filter_window"].as_u64() == Some(self.window)
            && self.in_flight.as_ref().is_some_and(|pending| {
                request["request_serial"].as_u64() == Some(pending.serial)
                    && request["action"] == pending.action.as_str()
            })
    }

    /// Returns true only after the backend has successfully completed Close.
    pub fn receive(&mut self, request: &Value, data: &Value) -> bool {
        if !self.matches_request(request) {
            return false;
        }
        if data["table_generation"].as_u64() != Some(self.generation) {
            self.fail(
                request,
                t(
                    "The table changed. Reopen Data Filter.",
                    "数据表已更换，请重新打开数据过滤器。",
                ),
            );
            return false;
        }
        let pending = self.in_flight.take().unwrap();
        if pending.action == "close" {
            if data["closed"] == true {
                return true;
            }
            self.closing = false;
            self.error = t(
                "Data Filter could not be closed. Please retry.",
                "未能关闭数据过滤器，请重试。",
            )
            .into();
            self.failed_action = Some("close".into());
            return false;
        }
        // The completed operation may have applied an older choice to the table,
        // but it must not replace newer choices or counts in this window.
        if pending.revision != self.revision {
            return false;
        }
        self.initialized = true;
        self.restore_config(&data["config"]);
        self.groups = data["groups"].as_array().cloned().unwrap_or_default();
        self.result = Some(data.clone());
        self.error.clear();
        self.failed_action = None;
        false
    }

    pub fn fail(&mut self, request: &Value, error: &str) {
        if self.matches_request(request) {
            let pending = self.in_flight.take().unwrap();
            self.failed_action = Some(pending.action);
            self.error = error.into();
            self.closing = false;
        }
    }

    pub fn retry(&mut self) {
        match self.failed_action.as_deref() {
            Some("apply") => self.pending_apply = true,
            Some("options") => self.pending_options = true,
            Some("save_script") => {}
            Some("close") => self.closing = true,
            _ => self.refresh = true,
        }
    }

    pub fn is_updating(&self) -> bool {
        self.pending_apply || self.pending_options || self.pending_script.is_some()
            || self.refresh || self.in_flight.is_some() || self.closing
    }

    /// Refresh after other table edits without silently applying the filter again.
    pub fn table_changed(&mut self, snapshot: &Snapshot) {
        self.terms.retain(|term| {
            snapshot
                .columns
                .iter()
                .any(|column| column.name == term.column)
        });
        self.column_selection
            .retain(|name| snapshot.columns.iter().any(|column| &column.name == name));
        self.preview_changed();
    }

    pub fn title(snapshot: &Snapshot) -> String {
        t("Data Filter for {}", "“{}”的数据过滤器").replace("{}", &snapshot.title)
    }

    fn options_changed(&mut self) {
        self.revision += 1;
        self.pending_options = true;
    }

    /// One row of the red-triangle menu. Rows not matching the menu search are hidden.
    fn menu_item(&self, ui: &mut egui::Ui, checked: bool, enabled: bool, english: &str, chinese: &str) -> bool {
        let needle = self.menu_search.trim().to_lowercase();
        if !needle.is_empty() && !english.to_lowercase().contains(&needle) && !chinese.contains(&needle) {
            return false;
        }
        let response = ui.add_enabled(enabled, egui::Button::new(format!("      {}", t(english, chinese))));
        if checked {
            let c = egui::pos2(response.rect.left() + 12.0, response.rect.center().y);
            let stroke = egui::Stroke::new(1.5_f32, ui.visuals().text_color());
            ui.painter().line_segment([c + egui::vec2(-4.0, 0.0), c + egui::vec2(-1.0, 3.0)], stroke);
            ui.painter().line_segment([c + egui::vec2(-1.0, 3.0), c + egui::vec2(5.0, -4.0)], stroke);
        }
        let clicked = response.clicked();
        if clicked { ui.close(); }
        clicked
    }

    fn submenu_visible(&self, english: &str, chinese: &str, children: &[(&str, &str)]) -> bool {
        let needle = self.menu_search.trim().to_lowercase();
        needle.is_empty() || english.to_lowercase().contains(&needle) || chinese.contains(&needle)
            || children.iter().any(|(en, zh)| en.to_lowercase().contains(&needle) || zh.contains(&needle))
    }

    fn main_menu(&mut self, ui: &mut egui::Ui) {
        ui.set_min_width(190.0);
        ui.add(egui::TextEdit::singleline(&mut self.menu_search)
            .hint_text(t("Filter", "过滤")).desired_width(170.0));
        let ready = self.initialized && !self.closing;
        let mut options = false;
        let mut apply = false;
        if self.menu_item(ui, self.auto_clear, ready, "Auto clear", "自动清除") { self.auto_clear ^= true; options = true; }
        if self.menu_item(ui, self.conditional, ready, "Conditional", "条件") { self.conditional ^= true; apply = true; }
        if self.menu_item(ui, self.grouped_by_and, ready, "Grouped by AND", "按“与”分组") { self.grouped_by_and ^= true; apply = true; }
        if self.menu_item(ui, self.show_histograms, ready, "Show Histograms and Bars", "显示直方图和直条") { self.show_histograms ^= true; options = true; }
        if self.menu_item(ui, self.show_counts, ready, "Show Counts", "显示计数") { self.show_counts ^= true; options = true; }
        ui.separator();
        if self.menu_item(ui, self.floating, ready, "Use Floating Window", "使用浮动窗口") { self.floating ^= true; options = true; }
        ui.separator();
        if self.menu_item(ui, false, ready, "Start Over", "重新开始") {
            self.terms.clear();
            self.invert = false;
            self.adding = None;
            apply = true;
        }
        if self.menu_item(ui, self.show_controls, ready, "Show Controls", "显示控制项") { self.show_controls ^= true; options = true; }
        if self.menu_item(ui, self.show_modes, ready, "Show Modes", "显示模式") { self.show_modes ^= true; options = true; }
        ui.separator();
        // Not available yet: animation, a second table window, row-state formula columns, journals.
        self.menu_item(ui, false, false, "Animation", "动画");
        self.menu_item(ui, false, false, "Show Subset", "显示子集");
        let current = !self.is_updating();
        let text = |key: &str| self.result.as_ref().and_then(|result| result[key].as_str()).unwrap_or("").to_owned();
        let (script, clause) = (text("script"), text("where"));
        const WHERE: [(&str, &str); 5] = [("To Clipboard", "至剪贴板"), ("To Row State Column", "至行状态列"),
            ("To Data Table...", "至数据表..."), ("To Script Window", "至脚本窗口"), ("To Journal", "至记录")];
        const SCRIPT: [(&str, &str); 4] = [("To Clipboard", "至剪贴板"), ("To Data Table...", "至数据表..."),
            ("To Journal", "至记录"), ("To Script Window", "至脚本窗口")];
        let mut pick: Option<(PromptKind, &str)> = None;
        if self.submenu_visible("Save Where Clause", "保存 Where 子句", &WHERE) {
            ui.menu_button(format!("      {}", t("Save Where Clause", "保存 Where 子句")), |ui| {
                for (en, zh) in WHERE {
                    let enabled = current && !clause.is_empty() && !matches!(en, "To Row State Column" | "To Journal");
                    if ui.add_enabled(enabled, egui::Button::new(t(en, zh))).clicked() { pick = Some((PromptKind::Where, en)); ui.close(); }
                }
            });
        }
        if self.submenu_visible("Save Script", "保存脚本", &SCRIPT) {
            ui.menu_button(format!("      {}", t("Save Script", "保存脚本")), |ui| {
                for (en, zh) in SCRIPT {
                    let enabled = current && !script.is_empty() && en != "To Journal";
                    if ui.add_enabled(enabled, egui::Button::new(t(en, zh))).clicked() { pick = Some((PromptKind::Script, en)); ui.close(); }
                }
            });
        }
        if let Some((kind, target)) = pick {
            let source = if kind == PromptKind::Where { clause } else { script };
            match target {
                "To Clipboard" => self.actions.push(Action::Copy(source)),
                "To Script Window" => self.actions.push(Action::ScriptWindow(source)),
                _ => self.prompt = Some(Prompt {
                    kind,
                    name: if kind == PromptKind::Where { "Where Clause".into() } else { "Data Filter".into() },
                    focus: true,
                }),
            }
        }
        if apply { self.changed(); } else if options { self.options_changed(); }
    }

    fn favorites_menu(&mut self, ui: &mut egui::Ui) {
        let mut chosen = None;
        let mut removed = None;
        for (index, favorite) in self.favorites.iter().enumerate() {
            if ui.button(favorite["name"].as_str().unwrap_or("")).clicked() { chosen = Some(index); ui.close(); }
        }
        if !self.favorites.is_empty() { ui.separator(); }
        if ui.button(t("Add Favorites", "添加收藏夹")).clicked() {
            self.prompt = Some(Prompt { kind: PromptKind::Favorite, name: String::new(), focus: true });
            ui.close();
        }
        ui.add_enabled_ui(!self.favorites.is_empty(), |ui| {
            ui.menu_button(t("Remove Favorites", "删除收藏夹"), |ui| {
                for (index, favorite) in self.favorites.iter().enumerate() {
                    if ui.button(favorite["name"].as_str().unwrap_or("")).clicked() { removed = Some(index); ui.close(); }
                }
            });
        });
        if let Some(index) = chosen {
            self.terms = Self::terms_from(&self.favorites[index]["terms"], &self.terms);
            self.changed();
        }
        if let Some(index) = removed {
            self.favorites.remove(index);
            self.options_changed();
        }
    }

    fn prompt_ui(&mut self, ctx: &egui::Context) {
        let Some(mut prompt) = self.prompt.take() else { return; };
        let mut done = None;
        egui::Modal::new(egui::Id::new("data_filter_prompt")).show(ctx, |ui| {
            ui.set_width(260.0);
            ui.label(match prompt.kind {
                PromptKind::Favorite => t("Please give a name for the current filter selection.", "请为当前过滤器选择指定名称。"),
                _ => t("Script name", "脚本名称"),
            });
            let edit = ui.add(egui::TextEdit::singleline(&mut prompt.name).desired_width(f32::INFINITY));
            if prompt.focus { edit.request_focus(); prompt.focus = false; }
            let name = prompt.name.trim().to_owned();
            let taken = prompt.kind == PromptKind::Favorite && self.favorites.iter().any(|f| f["name"] == name.as_str());
            if taken { ui.colored_label(egui::Color32::DARK_RED, t("The specified name is already taken.", "指定的名称已记录。")); }
            let enter = edit.lost_focus() && ui.input(|input| input.key_pressed(egui::Key::Enter));
            ui.horizontal(|ui| {
                let ok = ui.add_enabled(!name.is_empty() && !taken, egui::Button::new(t("OK", "确定"))).clicked();
                if ok || enter && !name.is_empty() && !taken { done = Some(true); }
                if ui.button(t("Cancel", "取消")).clicked() { done = Some(false); }
            });
        });
        match done {
            None => self.prompt = Some(prompt),
            Some(false) => {}
            Some(true) => {
                let name = prompt.name.trim().to_owned();
                match prompt.kind {
                    PromptKind::Favorite => {
                        self.favorites.push(native!({"name":name,"terms":self.terms_value()}));
                        self.options_changed();
                    }
                    PromptKind::Script => self.pending_script = Some((name, "script")),
                    PromptKind::Where => self.pending_script = Some((name, "where")),
                }
            }
        }
    }

    fn triangle(ui: &egui::Ui, center: egui::Pos2) {
        ui.painter().add(egui::Shape::convex_polygon(
            vec![center + egui::vec2(-4.0, -2.0), center + egui::vec2(4.0, -2.0), center + egui::vec2(0.0, 3.0)],
            RED, egui::Stroke::NONE));
    }

    /// Returns true when the range changed.
    fn range_ui(ui: &mut egui::Ui, term: &mut Term, group: Option<&Value>, histograms: bool) -> bool {
        let Some(group) = group else { ui.weak(t("Loading…", "正在加载…")); return false; };
        let min = group["min"].as_f64().unwrap_or(0.0);
        let max = group["max"].as_f64().unwrap_or(0.0);
        let (mut low, mut high) = (term.low.unwrap_or(min), term.high.unwrap_or(max));
        let mut changed = false;
        let speed = if max > min { (max - min) / 200.0 } else { 0.1 };
        ui.horizontal(|ui| {
            changed |= ui.add(egui::DragValue::new(&mut low).speed(speed)).changed();
            ui.label(format!("≤ {} ≤", term.column));
            changed |= ui.add(egui::DragValue::new(&mut high).speed(speed)).changed();
        });
        let bins: Vec<f32> = group["bins"].as_array().into_iter().flatten()
            .map(|bin| bin.as_u64().unwrap_or(0) as f32).collect();
        let chart = if histograms && bins.len() > 1 { 32.0 } else { 0.0 };
        let (rect, response) = ui.allocate_exact_size(
            egui::vec2(ui.available_width(), chart + 16.0), egui::Sense::click_and_drag());
        let track = egui::Rect::from_min_max(
            egui::pos2(rect.left() + 6.0, rect.bottom() - 16.0), egui::pos2(rect.right() - 6.0, rect.bottom()));
        let x_of = |value: f64| if max > min {
            track.left() + track.width() * ((value - min) / (max - min)).clamp(0.0, 1.0) as f32
        } else { track.center().x };
        if max > min {
            if let Some(pos) = response.interact_pointer_pos() {
                let value = min + (max - min) * ((pos.x - track.left()) / track.width()).clamp(0.0, 1.0) as f64;
                let id = response.id.with("handle");
                if response.drag_started() || response.clicked() {
                    let upper = (pos.x - x_of(high)).abs() < (pos.x - x_of(low)).abs()
                        || low == high && pos.x > x_of(high);
                    ui.data_mut(|data| data.insert_temp(id, upper));
                }
                if ui.data(|data| data.get_temp::<bool>(id).unwrap_or(false)) { high = value; } else { low = value; }
                changed = true;
            }
        }
        if changed {
            if low > high { std::mem::swap(&mut low, &mut high); }
            (term.low, term.high) = if low <= min && high >= max { (None, None) } else { (Some(low), Some(high)) };
        }
        let painter = ui.painter().with_clip_rect(rect.intersect(ui.clip_rect()));
        if chart > 0.0 {
            let tallest = bins.iter().copied().fold(1.0_f32, f32::max);
            let width = track.width() / bins.len() as f32;
            for (index, count) in bins.iter().enumerate() {
                let left = track.left() + index as f32 * width;
                let inside = left + width > x_of(low) && left < x_of(high) || low == high;
                painter.rect_filled(egui::Rect::from_min_max(
                    egui::pos2(left, track.top() - (chart - 2.0) * count / tallest),
                    egui::pos2(left + width - 1.0, track.top())), 0.0,
                    if inside { egui::Color32::from_rgb(160, 200, 210) } else { egui::Color32::from_gray(214) });
            }
        }
        let y = track.center().y;
        painter.hline(track.x_range(), y, egui::Stroke::new(3.0_f32, egui::Color32::from_gray(200)));
        painter.hline(x_of(low)..=x_of(high), y, egui::Stroke::new(3.0_f32, TEAL));
        for x in [x_of(low), x_of(high)] {
            painter.rect_filled(egui::Rect::from_center_size(egui::pos2(x, y), egui::vec2(7.0, 14.0)), 1.0, egui::Color32::from_gray(90));
        }
        changed
    }

    /// Returns true when the selected levels changed.
    fn levels_ui(ui: &mut egui::Ui, term: &mut Term, group: Option<&Value>, histograms: bool, counts: bool) -> bool {
        let mut changed = false;
        let mut levels: Vec<&Value> = group.and_then(|group| group["levels"].as_array()).into_iter().flatten().collect();
        if group.is_none() {
            ui.weak(t("Loading…", "正在加载…"));
        }
        if term.by_count {
            levels.sort_by_key(|level| std::cmp::Reverse(level["count"].as_u64().unwrap_or(0)));
        }
        let keys: Vec<&str> = levels.iter().map(|level| level["key"].as_str().unwrap_or("")).collect();
        let max_count = levels.iter().filter_map(|level| level["count"].as_u64()).max().unwrap_or(1).max(1) as f32;
        let row = ui.text_style_height(&egui::TextStyle::Body) + 5.0;
        egui::ScrollArea::vertical().id_salt("levels").max_height(row * 15.0).show(ui, |ui| {
            ui.spacing_mut().item_spacing.y = 1.0;
            for (index, level) in levels.iter().enumerate() {
                let key = keys[index];
                let raw = level["label"].as_str().unwrap_or("");
                let label = if level["missing"] == true { t("(Missing)", "（缺失）") }
                    else if raw.is_empty() { t("(Empty)", "（空字符串）") } else { raw };
                let selected = term.values.iter().any(|value| value == key);
                let count = level["count"].as_u64().unwrap_or(0);
                let (rect, response) = ui.allocate_exact_size(egui::vec2(ui.available_width(), row), egui::Sense::click());
                response.widget_info(|| egui::WidgetInfo::selected(
                    egui::WidgetType::SelectableLabel, ui.is_enabled(), selected, label));
                let painter = ui.painter().with_clip_rect(rect.intersect(ui.clip_rect()));
                let bar = if histograms { (rect.width() * count as f32 / max_count).max(2.0) } else if selected { rect.width() } else { 0.0 };
                painter.rect_filled(egui::Rect::from_min_size(rect.min, egui::vec2(bar, rect.height())), 0.0,
                    if selected { TEAL } else { egui::Color32::from_rgb(222, 226, 232) });
                if selected {
                    painter.rect_stroke(rect, 0.0, egui::Stroke::new(1.0_f32, TEAL), egui::StrokeKind::Inside);
                }
                let font = egui::TextStyle::Body.resolve(ui.style());
                // Text over the filled part of a selected bar is white, elsewhere black.
                let fill = if selected { rect.left() + bar } else { rect.left() };
                let reserve = if counts { 46.0 } else { 0.0 };
                let visible = rect.intersect(ui.clip_rect());
                for (from, to, ink) in [(rect.left(), fill, egui::Color32::WHITE), (fill, rect.right(), egui::Color32::BLACK)] {
                    let part = egui::Rect::from_min_max(egui::pos2(from, rect.top()), egui::pos2(to, rect.bottom())).intersect(visible);
                    if part.width() <= 0.0 { continue; }
                    let label_part = part.intersect(egui::Rect::from_min_max(rect.min, egui::pos2(rect.right() - reserve, rect.bottom())));
                    painter.with_clip_rect(label_part).text(rect.left_center() + egui::vec2(4.0, 0.0),
                        egui::Align2::LEFT_CENTER, label, font.clone(), ink);
                    if counts {
                        painter.with_clip_rect(part).text(rect.right_center() - egui::vec2(5.0, 0.0),
                            egui::Align2::RIGHT_CENTER, count.to_string(), font.clone(), ink);
                    }
                }
                if response.on_hover_text(format!("{label}: {count}")).clicked() {
                    let modifiers = ui.input(|input| input.modifiers);
                    if modifiers.shift && term.anchor.is_some_and(|anchor| anchor < keys.len()) {
                        let anchor = term.anchor.unwrap();
                        term.values = keys[anchor.min(index)..=anchor.max(index)].iter().map(|key| (*key).to_owned()).collect();
                    } else if modifiers.command {
                        if selected { term.values.retain(|value| value != key); } else { term.values.push(key.into()); }
                        term.anchor = Some(index);
                    } else {
                        // A plain click on the only selected level clears it.
                        term.values = if selected && term.values.len() == 1 { Vec::new() } else { vec![key.into()] };
                        term.anchor = Some(index);
                    }
                    changed = true;
                }
            }
        });
        if group.is_some_and(|group| group["truncated"] == true) {
            ui.weak(t("First 1000 levels; use Find.", "显示前 1000 个水平，可使用查找。"));
        }
        changed
    }

    fn chooser_ui(&mut self, ui: &mut egui::Ui, snapshot: &Snapshot) {
        egui::Frame::group(ui.style()).show(ui, |ui| {
            ui.set_min_width(ui.available_width());
            ui.strong(t("Add Filter Columns", "添加过滤器列"));
            ui.label(format!("{} {}", snapshot.columns.len(), t("Columns", "列")));
            ui.add(egui::TextEdit::singleline(&mut self.column_search)
                .hint_text(t("Enter column name", "输入列名")).desired_width(ui.available_width()));
            let search = self.column_search.to_lowercase();
            let mut double_clicked = None;
            egui::ScrollArea::vertical().id_salt("data_filter_columns").max_height(180.0)
                .auto_shrink([false, true]).show(ui, |ui| {
                for column in &snapshot.columns {
                    if !column.name.to_lowercase().contains(&search) { continue; }
                    let added = self.terms.iter().any(|term| term.column == column.name);
                    let selected = self.column_selection.contains(&column.name);
                    let response = ui.add_enabled(!added,
                        egui::Button::new(&column.name).selected(selected).frame(false));
                    if response.double_clicked() {
                        double_clicked = Some(column.name.clone());
                    } else if response.clicked() {
                        if selected { self.column_selection.remove(&column.name); }
                        else { self.column_selection.insert(column.name.clone()); }
                    }
                }
            });
            let add = ui.add_enabled(!self.column_selection.is_empty(),
                egui::Button::new(t("Add", "添加"))).clicked();
            let before = self.terms.len();
            if add {
                for column in &snapshot.columns {
                    if self.column_selection.remove(&column.name) { self.add(&column.name); }
                }
            }
            if let Some(column) = double_clicked {
                self.column_selection.remove(&column);
                self.add(&column);
            }
            if self.terms.len() > before { self.adding = None; }
        });
    }

    pub fn show(&mut self, ui: &mut egui::Ui, snapshot: &Snapshot, busy: bool) -> Option<Value> {
        self.prompt_ui(ui.ctx());
        // Outline header: the red triangle opens the filter's menu.
        let (bar, _) = ui.allocate_exact_size(egui::vec2(ui.available_width(), 24.0), egui::Sense::hover());
        ui.painter().rect_filled(bar, 0.0, egui::Color32::from_gray(224));
        let hot = egui::Rect::from_center_size(egui::pos2(bar.left() + 12.0, bar.center().y), egui::vec2(18.0, 18.0));
        let menu = ui.interact(hot, ui.id().with("data_filter_menu"), egui::Sense::click());
        menu.widget_info(|| egui::WidgetInfo::labeled(egui::WidgetType::Button, ui.is_enabled(), t("Data Filter menu", "数据过滤器菜单")));
        Self::triangle(ui, hot.center());
        ui.painter().text(egui::pos2(bar.left() + 26.0, bar.center().y), egui::Align2::LEFT_CENTER,
            t("Data Filter", "数据过滤器"), egui::TextStyle::Button.resolve(ui.style()), egui::Color32::BLACK);
        egui::Popup::menu(&menu).close_behavior(egui::PopupCloseBehavior::CloseOnClickOutside)
            .show(|ui| self.main_menu(ui));
        if !menu.clone().on_hover_cursor(egui::CursorIcon::PointingHand).hovered() && !egui::Popup::is_id_open(ui.ctx(), egui::Popup::default_response_id(&menu)) {
            self.menu_search.clear();
        }

        let editable = self.initialized && !self.closing;
        let mut apply = false;
        let mut preview = false;
        let matched = self.result.as_ref().and_then(|result| result["matched_count"].as_u64());
        ui.add_enabled_ui(editable, |ui| {
            if self.show_controls {
                ui.horizontal(|ui| {
                    if ui.button(t("Clear", "清除")).clicked() { self.clear(); }
                    let favorites = ui.button(t("Favorites", "收藏夹"));
                    egui::Popup::menu(&favorites).show(|ui| self.favorites_menu(ui));
                });
                ui.horizontal(|ui| {
                    ui.label(matched.map_or_else(|| "…".to_owned(), |count|
                        t("{} matching rows", "{} 个匹配行").replace("{}", &count.to_string())));
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        apply |= ui.checkbox(&mut self.invert, t("Inverse", "反转")).changed();
                    });
                });
            }
            if self.show_modes {
                ui.horizontal(|ui| {
                    apply |= ui.checkbox(&mut self.select, t("Select", "选择")).changed();
                    apply |= ui.checkbox(&mut self.show, t("Show", "显示")).changed();
                    apply |= ui.checkbox(&mut self.include, t("Include", "包括")).changed();
                });
            }
        });

        let footer = if self.error.is_empty() { 0.0 } else { 30.0 };
        egui::ScrollArea::vertical()
            .id_salt("data_filter_body")
            .max_height((ui.available_height() - footer).max(80.0))
            .auto_shrink([false, false])
            .show(ui, |ui| {
                ui.add_enabled_ui(editable, |ui| {
                    let mut remove = None;
                    let mut edited = None;
                    let (histograms, counts) = (self.show_histograms, self.show_counts);
                    let mut previous_group = None;
                    for (index, term) in self.terms.iter_mut().enumerate() {
                        let group = self.groups.iter().find(|group| group["column"] == term.column.as_str());
                        if previous_group.is_some_and(|previous| previous != term.group) {
                            ui.label(if self.grouped_by_and { t("AND", "与") } else { t("OR", "或") });
                        }
                        previous_group = Some(term.group);
                        let range = group.map_or(term.low.is_some() || term.high.is_some(), |group| group["kind"] == "range");
                        ui.push_id(term.column.clone(), |ui| {
                            egui::Frame::group(ui.style()).show(ui, |ui| {
                                ui.set_min_width(ui.available_width());
                                ui.horizontal(|ui| {
                                    let (hot, column_menu) = ui.allocate_exact_size(egui::vec2(14.0, 16.0), egui::Sense::click());
                                    Self::triangle(ui, hot.center());
                                    column_menu.widget_info(|| egui::WidgetInfo::labeled(egui::WidgetType::Button, ui.is_enabled(),
                                        format!("{} {}", term.column, t("menu", "菜单"))));
                                    egui::Popup::menu(&column_menu).show(|ui| {
                                        if ui.button(t("Clear Selection", "清除选择")).clicked() {
                                            term.values.clear(); term.low = None; term.high = None; edited = Some(index); ui.close();
                                        }
                                        if !range {
                                            if ui.button(t("Invert Selection", "反转选择")).clicked() {
                                                term.values = group.and_then(|group| group["levels"].as_array()).into_iter().flatten()
                                                    .filter_map(|level| level["key"].as_str())
                                                    .filter(|key| !term.values.iter().any(|value| value == key))
                                                    .map(str::to_owned).collect();
                                                edited = Some(index); ui.close();
                                            }
                                            if ui.button(t("Find...", "查找...")).clicked() {
                                                term.find = !term.find;
                                                if !term.find && !term.search.is_empty() { term.search.clear(); preview = true; }
                                                ui.close();
                                            }
                                            if ui.button(t("Order By Count", "按计数排序")).clicked() { term.by_count = !term.by_count; term.anchor = None; ui.close(); }
                                        }
                                        ui.separator();
                                        if ui.button(t("Delete", "删除")).clicked() { remove = Some(index); ui.close(); }
                                    });
                                    let title = if range { term.column.clone() } else {
                                        format!("{} ({})", term.column, group.and_then(|group| group["count"].as_u64()).unwrap_or(0))
                                    };
                                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                        if ui.add(egui::Button::new("×").frame(false))
                                            .on_hover_text(t("Delete", "删除")).clicked() { remove = Some(index); }
                                        ui.with_layout(egui::Layout::left_to_right(egui::Align::Center), |ui| {
                                            ui.add(egui::Label::new(egui::RichText::new(title).strong()).truncate());
                                        });
                                    });
                                });
                                if range {
                                    if Self::range_ui(ui, term, group, histograms) { edited = Some(index); }
                                } else {
                                    if term.find || !term.search.is_empty() {
                                        preview |= ui.add(egui::TextEdit::singleline(&mut term.search)
                                            .hint_text(t("Find", "查找")).desired_width(ui.available_width())).changed();
                                    }
                                    if Self::levels_ui(ui, term, group, histograms, counts) { edited = Some(index); }
                                }
                            });
                        });
                    }
                    if let Some(index) = edited {
                        if self.auto_clear {
                            for (other, term) in self.terms.iter_mut().enumerate() {
                                if other != index { term.values.clear(); term.low = None; term.high = None; }
                            }
                        }
                        apply = true;
                    }
                    if let Some(index) = remove {
                        self.terms.remove(index);
                        apply = true;
                    }
                    if self.terms.is_empty() || self.adding.is_some() {
                        self.chooser_ui(ui, snapshot);
                    }
                    if !self.terms.is_empty() {
                        ui.horizontal(|ui| {
                            let last = self.terms.last().map_or(1, |term| term.group);
                            let next = self.terms.iter().map(|term| term.group).max().unwrap_or(0) + 1;
                            for (label, target, hint) in [
                                (t("AND", "与"), last, t("Add one or more 'AND' columns to the selected filter group", "向选定过滤器组添加一个或多个“与”列")),
                                (t("OR", "或"), next, t("Add one or more columns for a new 'OR' group.", "为新的“或”组添加一列或多列。")),
                            ] {
                                if ui.add(egui::Button::new(label).selected(self.adding == Some(target)))
                                    .on_hover_text(hint).clicked() {
                                    self.adding = if self.adding == Some(target) { None } else { Some(target) };
                                    self.column_selection.clear();
                                }
                            }
                        });
                    }
                });
            });
        if apply {
            self.changed();
        } else if preview {
            self.preview_changed();
        }
        if !self.error.is_empty() {
            ui.horizontal(|ui| {
                if ui.add_enabled(!busy && self.in_flight.is_none(), egui::Button::new(t("Retry", "重试"))).clicked() {
                    self.retry();
                }
                ui.add(egui::Label::new(egui::RichText::new(&self.error).color(egui::Color32::DARK_RED)).truncate())
                    .on_hover_text(&self.error);
            });
        }
        self.take_request(busy)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn initial() -> DataFilter {
        DataFilter::new(&Snapshot {
            table_generation: 7,
            ..Default::default()
        })
    }

    fn response(filter: &DataFilter) -> Value {
        native!({"table_generation":filter.generation,"config":filter.config(),"groups":[],
            "matched_count":78,"total_rows":78,"active":false})
    }

    fn loaded() -> DataFilter {
        let mut filter = initial();
        let request = filter.take_request(false).unwrap();
        let result = response(&filter);
        filter.receive(&request, &result);
        filter
    }

    #[test]
    fn opening_restores_settings_without_applying_row_states() {
        let mut filter = initial();
        assert!(filter.select && !filter.show && !filter.include && !filter.restore);
        let request = filter.take_request(false).unwrap();
        assert_eq!(request["action"], "read");
        assert!(request["terms"].is_null() && request["select"].is_null());
        assert!(filter.take_request(false).is_none());
        filter.receive(&request, &response(&filter));
        assert!(filter.initialized && filter.take_request(false).is_none());
        filter.add("Block");
        let preview = filter.take_request(false).unwrap();
        assert_eq!(preview["action"], "read");
        assert_eq!(preview["terms"][0]["column"], "Block");
    }

    #[test]
    fn rapid_changes_coalesce_and_old_responses_do_not_replace_new_choices() {
        let mut filter = loaded();
        filter.add("Block");
        filter.include = true;
        filter.terms[0].values = vec!["v:0".into()];
        filter.changed();
        let first = filter.take_request(false).unwrap();
        let old = response(&filter);
        filter.terms[0].values.push("v:1".into());
        filter.changed();
        filter.terms[0].values.push("v:2".into());
        filter.changed();
        assert!(filter.take_request(true).is_none());
        assert!(filter.take_request(false).is_none());
        filter.receive(&first, &old);
        assert_eq!(filter.terms[0].values.len(), 3);
        let newest = filter.take_request(false).unwrap();
        assert_eq!(newest["action"], "apply");
        assert_eq!(newest["terms"][0]["values"].as_array().unwrap().len(), 3);
        filter.receive(&first, &old);
        assert!(filter.take_request(false).is_none());
        filter.receive(&newest, &response(&filter));
        assert!(!filter.is_updating());
    }

    #[test]
    fn close_waits_for_latest_apply_and_keeps_errors_retriable() {
        let mut filter = loaded();
        filter.include = true;
        filter.changed();
        filter.request_close();
        let apply = filter.take_request(false).unwrap();
        assert_eq!(apply["action"], "apply");
        filter.receive(&apply, &response(&filter));
        let close = filter.take_request(false).unwrap();
        assert_eq!(close["action"], "close");
        assert!(close["restore"].is_null());
        filter.fail(&close, "restore failed");
        assert_eq!(filter.error, "restore failed");
        assert!(!filter.closing && filter.take_request(false).is_none());
        filter.retry();
        let retry = filter.take_request(false).unwrap();
        assert_eq!(retry["action"], "close");
        assert!(filter.receive(&retry, &native!({"table_generation":7,"closed":true})));
    }

    #[test]
    fn foreign_generation_does_not_restore_or_close_this_window() {
        let mut filter = loaded();
        filter.request_close();
        let request = filter.take_request(false).unwrap();
        assert!(!filter.receive(&request, &native!({"table_generation":8,"closed":true})));
        assert!(!filter.closing && !filter.error.is_empty());
    }

    #[test]
    fn reopening_rejects_late_responses_from_an_older_filter_window() {
        let mut old = initial();
        let old_request = old.take_request(false).unwrap();
        let mut reopened = initial();
        let new_request = reopened.take_request(false).unwrap();
        assert_ne!(old_request["filter_window"], new_request["filter_window"]);
        reopened.receive(&old_request, &response(&old));
        assert!(!reopened.initialized);
        assert!(reopened.take_request(false).is_none());
        reopened.receive(&new_request, &response(&reopened));
        assert!(reopened.initialized);
    }

    #[test]
    fn searching_while_an_apply_is_pending_keeps_the_latest_apply() {
        let mut filter = loaded();
        filter.add("Block");
        filter.include = true;
        filter.changed();
        filter.terms[0].search = "Validation".into();
        filter.preview_changed();
        assert!(filter.take_request(true).is_none());
        let request = filter.take_request(false).unwrap();
        assert_eq!(request["action"], "apply");
        assert_eq!(request["terms"][0]["search"], "Validation");
        filter.receive(&request, &response(&filter));
        assert!(!filter.is_updating());
    }
}
