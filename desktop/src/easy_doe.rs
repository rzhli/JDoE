//! Guided experiment design. Julia owns designs, fitted models and predictions.
mod grid;
mod simulation;

use crate::i18n::t;
use crate::{native, payload::Value};
use eframe::egui::{self, Color32, RichText, Ui};
use std::collections::{BTreeMap, HashSet, VecDeque};

#[derive(Clone, PartialEq)]
struct Response {
    name: String,
    goal: String,
    lower: String,
    upper: String,
    importance: String,
    detection_lower: String,
    detection_upper: String,
    units: String,
}

impl Response {
    fn new(name: String, goal: &str) -> Self {
        Self {
            name,
            goal: goal.into(),
            lower: String::new(),
            upper: String::new(),
            importance: String::new(),
            detection_lower: String::new(),
            detection_upper: String::new(),
            units: String::new(),
        }
    }

    fn from_value(v: &Value) -> Self {
        Self {
            name: v["name"].to_string(),
            goal: v["goal"].as_str().unwrap_or("maximize").into(),
            lower: v["lower"].to_string(),
            upper: v["upper"].to_string(),
            importance: v["importance"].to_string(),
            detection_lower: v["detection_lower"].to_string(),
            detection_upper: v["detection_upper"].to_string(),
            units: v["units"].to_string(),
        }
    }

    fn value(&self) -> Value {
        native!({"name": self.name, "goal": self.goal, "lower": self.lower,
            "upper": self.upper, "importance": self.importance,
            "detection_lower": self.detection_lower, "detection_upper": self.detection_upper,
            "units": self.units})
    }
}

#[derive(Clone, PartialEq)]
struct Factor {
    name: String,
    kind: String,
    low: String,
    high: String,
    levels: Vec<String>,
    units: String,
}

impl Factor {
    fn new(name: String, kind: &str, count: usize) -> Self {
        Self {
            name,
            kind: kind.into(),
            low: "-1".into(),
            high: "1".into(),
            levels: if kind == "continuous" {
                vec![]
            } else {
                (1..=count)
                    .map(|i| {
                        if kind == "categorical" {
                            format!("L{i}")
                        } else {
                            i.to_string()
                        }
                    })
                    .collect()
            },
            units: String::new(),
        }
    }

    fn from_value(v: &Value) -> Self {
        Self {
            name: v["name"].to_string(),
            kind: v["kind"].to_string(),
            low: v["low"].to_string(),
            high: v["high"].to_string(),
            levels: strings(&v["levels"]),
            units: v["units"].to_string(),
        }
    }

    fn value(&self) -> Value {
        native!({"name": self.name, "kind": self.kind, "low": self.low,
            "high": self.high, "levels": self.levels, "units": self.units, "changes": "easy"})
    }

    fn change_kind(&mut self, kind: String) {
        if self.kind == kind {
            return;
        }
        if kind != "continuous" {
            if self.kind == "continuous" {
                self.levels = vec![self.low.clone(), self.high.clone()];
            } else if kind == "discrete_numeric" && self.levels.iter().any(|v| finite(v).is_none())
            {
                self.levels = (1..=self.levels.len().max(2))
                    .map(|i| i.to_string())
                    .collect();
            }
        } else {
            let values: Vec<f64> = self.levels.iter().filter_map(|s| finite(s)).collect();
            if values.len() >= 2 {
                let low = values.iter().copied().fold(f64::INFINITY, f64::min);
                let high = values.iter().copied().fold(f64::NEG_INFINITY, f64::max);
                if low < high {
                    self.low = low.to_string();
                    self.high = high.to_string();
                }
            }
        }
        self.kind = kind;
    }

    fn add_level(&mut self) {
        let mut i = self.levels.len() + 1;
        loop {
            let value = if self.kind == "categorical" {
                format!("L{i}")
            } else {
                i.to_string()
            };
            if !self.levels.contains(&value) {
                self.levels.push(value);
                break;
            }
            i += 1;
        }
    }

    fn initial_setting(&self) -> String {
        if self.kind == "continuous" {
            match (finite(&self.low), finite(&self.high)) {
                (Some(low), Some(high)) => (low / 2.0 + high / 2.0).to_string(),
                _ => self.low.clone(),
            }
        } else {
            self.levels.first().cloned().unwrap_or_default()
        }
    }
}

#[derive(Default)]
struct DataTable {
    preview_id: Value,
    columns: Vec<String>,
    rows: Vec<Vec<String>>,
    factors: Vec<String>,
    responses: Vec<String>,
    simulated: Vec<String>,
}

impl DataTable {
    fn from_value(value: &Value) -> Self {
        Self {
            preview_id: value["preview_id"].clone(),
            columns: strings(&value["columns"]),
            rows: value["rows"]
                .as_array()
                .into_iter()
                .flatten()
                .map(strings)
                .collect(),
            factors: strings(&value["factors"]),
            responses: strings(&value["responses"]),
            simulated: strings(&value["simulated_responses"]),
        }
    }

    fn cell(&self, row: usize, column: &str) -> &str {
        self.columns
            .iter()
            .position(|name| name == column)
            .and_then(|col| self.rows.get(row)?.get(col))
            .map(String::as_str)
            .unwrap_or("")
    }
}

type CellKey = (usize, String);

pub struct EasyDoe {
    pub stage: usize,
    guided: bool,
    responses: Vec<Response>,
    factors: Vec<Factor>,
    discrete_levels: usize,
    categorical_levels: usize,
    response_add_count: String,
    factor_add_count: String,
    selected_response_row: Option<usize>,
    selected_factor_row: Option<usize>,
    response_history: DefinitionHistory<Response>,
    factor_history: DefinitionHistory<Factor>,
    specification: Option<Value>,
    model: String,
    runs: usize,
    model_runs: BTreeMap<String, usize>,
    starts: usize,
    seed: u64,
    preview: Option<Value>,
    data: Option<DataTable>,
    drafts: BTreeMap<CellKey, String>,
    commits: VecDeque<CellKey>,
    pending_commit: Option<(CellKey, String)>,
    selected_response: String,
    analysis: Option<Value>,
    settings: BTreeMap<String, String>,
    prediction: Option<Value>,
    design_grid: grid::State,
    response_grid: grid::State,
    factor_grid: grid::State,
    response_fraction: f32,
    show_diagnostics: bool,
    simulation: simulation::Simulation,
}

impl Default for EasyDoe {
    fn default() -> Self {
        Self {
            stage: 0,
            guided: true,
            responses: vec![Response::new("Y".into(), "maximize")],
            factors: vec![Factor::new("X1".into(), "continuous", 2)],
            discrete_levels: 2,
            categorical_levels: 2,
            response_add_count: "4".into(),
            factor_add_count: "4".into(),
            selected_response_row: None,
            selected_factor_row: None,
            response_history: DefinitionHistory::default(),
            factor_history: DefinitionHistory::default(),
            specification: None,
            model: "main".into(),
            runs: 12,
            model_runs: BTreeMap::new(),
            starts: 10,
            seed: 12345,
            preview: None,
            data: None,
            drafts: BTreeMap::new(),
            commits: VecDeque::new(),
            pending_commit: None,
            selected_response: "Y".into(),
            analysis: None,
            settings: BTreeMap::new(),
            prediction: None,
            design_grid: Default::default(),
            response_grid: Default::default(),
            factor_grid: Default::default(),
            response_fraction: 0.3,
            show_diagnostics: false,
            simulation: Default::default(),
        }
    }
}

impl EasyDoe {
    pub fn set_pan(&mut self, pan: bool) {
        self.design_grid.pan = pan;
        self.response_grid.pan = pan;
        self.factor_grid.pan = pan;
    }
    pub fn can_copy(&self) -> bool {
        matches!(self.stage, 2 | 3) && self.preview.is_some()
    }
    pub fn copy_text(&self) -> Option<String> {
        if self.stage == 3 {
            let data = self.data.as_ref()?;
            let mut rows = vec![data.columns.join("\t")];
            rows.extend(data.rows.iter().map(|r| r.join("\t")));
            Some(rows.join("\n"))
        } else if self.stage == 2 {
            let p = self.preview.as_ref()?;
            let mut rows = vec![strings(&p["columns"]).join("\t")];
            rows.extend(p["rows"].as_array()?.iter().map(|r| strings(r).join("\t")));
            Some(rows.join("\n"))
        } else {
            None
        }
    }
    pub fn go_to_row(&mut self) {
        if self.stage == 2 {
            self.design_grid.go_to_row();
        } else if self.stage == 3 {
            self.response_grid.go_to_row();
        }
    }

    fn definition_request(&self, op: &str) -> Value {
        native!({"op": op, "responses": self.responses.iter().map(Response::value).collect::<Vec<_>>(),
            "factors": self.factors.iter().map(Factor::value).collect::<Vec<_>>(),
            "model": self.model, "runs": self.runs, "seed": self.seed, "starts": self.starts})
    }

    fn preview_request(&self, op: &str) -> Value {
        native!({"op": op, "preview_id": self.preview.as_ref().map(|v| &v["preview_id"])})
    }

    pub fn receive(&mut self, op: &str, value: Value) {
        match op {
            "easy_doe_definition_load" => {
                if value["part"] == "responses" {
                    self.response_history.record(self.responses.clone());
                    self.responses = value["responses"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .map(Response::from_value)
                        .collect();
                    self.selected_response_row = None;
                } else if value["part"] == "factors" {
                    self.factor_history.record(self.factors.clone());
                    self.factors = value["factors"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .map(Factor::from_value)
                        .collect();
                    self.selected_factor_row = None;
                }
                self.model_runs.clear();
                self.invalidate_after(0);
                self.stage = 0;
            }
            "easy_doe_load_design" => {
                let definition = &value["definition"];
                self.response_history.record(self.responses.clone());
                self.factor_history.record(self.factors.clone());
                self.responses = definition["responses"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(Response::from_value)
                    .collect();
                self.factors = definition["factors"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(Factor::from_value)
                    .collect();
                self.selected_response_row = None;
                self.selected_factor_row = None;
                self.model = definition["model"].as_str().unwrap_or("main").into();
                self.seed = definition["seed"].as_u64().unwrap_or(12345);
                self.starts = definition["starts"].as_u64().unwrap_or(10) as usize;
                self.model_runs.clear();
                self.model_runs.insert(
                    self.model.clone(),
                    definition["runs"].as_u64().unwrap_or(12) as usize,
                );
                self.receive("easy_doe_spec", value["specification"].clone());
                self.receive("easy_doe_preview", value["preview"].clone());
                self.receive("easy_doe_data", value["data"].clone());
            }
            "easy_doe_spec" => {
                self.invalidate_after(1);
                self.specification = Some(value);
                if self.model_spec().is_none() {
                    self.model = "main".into();
                }
                self.update_runs();
                self.stage = 1;
            }
            "easy_doe_preview" => {
                self.invalidate_after(2);
                self.preview = Some(value);
                self.design_grid = Default::default();
                self.response_grid = Default::default();
                self.factor_grid = Default::default();
                self.settings = self
                    .factors
                    .iter()
                    .map(|f| (f.name.clone(), f.initial_setting()))
                    .collect();
                self.stage = 2;
            }
            "easy_doe_random_coefficients" => {
                if self
                    .preview
                    .as_ref()
                    .is_some_and(|p| p["preview_id"] == value["preview_id"])
                {
                    self.simulation.receive_coefficients(&value["coefficients"]);
                }
            }
            "easy_doe_set_design_cell" => {
                if self.preview.as_ref().is_none_or(|p| p["preview_id"] != value["preview_id"]) {
                    return;
                }
                self.preview = Some(value["preview"].clone());
                self.receive("easy_doe_set_cell", value["data"].clone());
            }
            "easy_doe_data"
            | "easy_doe_set_cell"
            | "easy_doe_load_responses"
            | "easy_doe_simulate" => {
                let table = DataTable::from_value(&value);
                // A delayed reply from a previous design must not replace a new design.
                if self
                    .preview
                    .as_ref()
                    .is_none_or(|preview| table.preview_id != preview["preview_id"])
                {
                    return;
                }
                if matches!(op, "easy_doe_data" | "easy_doe_simulate") {
                    self.simulation.receive(&value["simulation"]);
                }
                if op != "easy_doe_set_cell" {
                    self.drafts.clear();
                    self.commits.clear();
                    self.pending_commit = None;
                } else {
                    // Julia normalizes numeric strings ("5" becomes "5.0").
                    if let Some((key, sent)) = self.pending_commit.take() {
                        if self.drafts.get(&key) == Some(&sent) {
                            self.drafts.remove(&key);
                        }
                    }
                    // Acknowledge only values actually accepted by Julia. Other drafts,
                    // including edits made while a reply was pending, remain intact.
                    self.drafts
                        .retain(|(row, col), text| table.cell(*row, col) != text);
                }
                if !table.responses.contains(&self.selected_response) {
                    self.selected_response = table.responses.first().cloned().unwrap_or_default();
                }
                self.data = Some(table);
                self.invalidate_analysis();
                if op == "easy_doe_data" {
                    self.stage = 3;
                }
            }
            "easy_doe_analyze" => {
                if value["response"].as_str() == Some(&self.selected_response) {
                    self.analysis = Some(value);
                    self.prediction = None;
                    self.stage = 4;
                }
            }
            "easy_doe_predict" => {
                if value["response"].as_str() == Some(&self.selected_response) {
                    self.prediction = Some(value);
                    self.stage = 5;
                }
            }
            _ => {}
        }
    }

    pub fn receive_failure(&mut self, op: &str) {
        if matches!(op, "easy_doe_set_cell" | "easy_doe_set_design_cell") {
            self.pending_commit = None;
            self.commits.clear();
        }
    }

    fn invalidate_analysis(&mut self) {
        self.analysis = None;
        self.prediction = None;
    }

    fn invalidate_after(&mut self, stage: usize) {
        if stage < 1 {
            self.specification = None;
        }
        if stage < 2 {
            self.preview = None;
            self.settings.clear();
        }
        if stage < 3 {
            self.data = None;
            self.drafts.clear();
            self.commits.clear();
            self.pending_commit = None;
        }
        if stage < 4 {
            self.invalidate_analysis();
        } else if stage < 5 {
            self.prediction = None;
        }
    }

    fn tab_enabled(&self, stage: usize) -> bool {
        if stage != self.stage && !self.drafts.is_empty() {
            return false;
        }
        match stage {
            0 => true,
            1 => self.specification.is_some() || self.definition_error().is_none(),
            2 => self.preview.is_some(),
            3..=6 => self.data.is_some(),
            _ => false,
        }
    }

    fn navigate(&mut self, stage: usize) {
        if !self.tab_enabled(stage) {
            return;
        }
        if stage < self.stage && stage < 2 {
            self.invalidate_after(stage);
        }
        self.stage = stage;
    }

    fn model_spec(&self) -> Option<&Value> {
        self.specification.as_ref()?["models"]
            .as_array()?
            .iter()
            .find(|model| model["key"].as_str() == Some(&self.model))
    }

    fn update_runs(&mut self) {
        if let Some(options) = self
            .specification
            .as_ref()
            .and_then(|v| v["models"].as_array())
        {
            for option in options {
                let key = option["key"].as_str().unwrap_or("main");
                let minimum = option["minimum_runs"].as_u64().unwrap_or(1) as usize;
                let recommended = option["recommended_runs"].as_u64().unwrap_or(12) as usize;
                let count = self.model_runs.entry(key.into()).or_insert(recommended);
                *count = (*count).clamp(minimum, 2000);
            }
        }
        self.runs = self.model_runs.get(&self.model).copied().unwrap_or(12);
    }

    fn response_count(&self) -> usize {
        self.data.as_ref().map_or(0, |data| {
            (0..data.rows.len())
                .filter(|&row| finite(data.cell(row, &self.selected_response)).is_some())
                .count()
        })
    }

    fn can_analyze(&self) -> bool {
        self.data.is_some() && self.drafts.is_empty() && self.response_count() > 0
    }

    fn next_request(&mut self) -> Option<Value> {
        if !self.drafts.is_empty() || self.pending_commit.is_some() {
            return None;
        }
        match self.stage {
            0 => Some(self.definition_request("easy_doe_spec")),
            1 => Some(self.definition_request("easy_doe_preview")),
            2 if self.data.is_none() => Some(self.preview_request("easy_doe_data")),
            2..=5 => {
                self.stage += 1;
                None
            }
            _ => None,
        }
    }

    fn take_commit(&mut self) -> Option<Value> {
        if self.pending_commit.is_some() {
            return None;
        }
        while let Some((row, column)) = self.commits.pop_front() {
            let Some(value) = self.drafts.get(&(row, column.clone())) else {
                continue;
            };
            let Some(preview) = &self.preview else { continue };
            let factor = self.factors.iter().any(|f| f.name == column);
            let original = if factor {
                let data = DataTable::from_value(preview);
                data.cell(row, &column).to_owned()
            } else {
                let Some(data) = &self.data else { continue };
                data.cell(row, &column).to_owned()
            };
            if original == *value {
                self.drafts.remove(&(row, column));
                continue;
            }
            let op = if factor { "easy_doe_set_design_cell" } else { "easy_doe_set_cell" };
            let request = native!({"op": op, "preview_id": preview["preview_id"],
                "row": row + 1, "column": column, "value": value});
            self.pending_commit = Some(((row, column), value.clone()));
            return Some(request);
        }
        None
    }

    pub fn show(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        for text_style in [egui::TextStyle::Body, egui::TextStyle::Button] {
            if let Some(font) = ui.style_mut().text_styles.get_mut(&text_style) {
                font.size += 1.0;
            }
        }
        let visuals = ui.visuals_mut();
        visuals.override_text_color = Some(Color32::from_gray(20));
        visuals.widgets.inactive.bg_fill = Color32::WHITE;
        visuals.widgets.inactive.weak_bg_fill = Color32::from_gray(252);
        visuals.widgets.inactive.bg_stroke = egui::Stroke::new(1.0_f32, Color32::from_gray(210));
        visuals.widgets.noninteractive.fg_stroke.color = Color32::from_gray(20);
        let mut action = None;
        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.radio_value(&mut self.guided, true, t("Guided Mode", "引导模式"));
            ui.radio_value(&mut self.guided, false, t("Flexible Mode", "灵活模式"));
        });
        ui.add_space(6.0);
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing.x = 0.0;
            for (stage, label) in tab_labels().into_iter().enumerate() {
                if ui
                    .add_enabled(
                        !busy && self.tab_enabled(stage),
                        egui::Button::new(label)
                            .fill(Color32::from_gray(if self.stage == stage {
                                250
                            } else {
                                224
                            }))
                            .stroke(egui::Stroke::new(1.0_f32, Color32::from_gray(190))),
                    )
                    .clicked()
                {
                    if stage == 1 && self.specification.is_none() {
                        action = Some(self.definition_request("easy_doe_spec"));
                    } else {
                        self.navigate(stage);
                    }
                }
            }
        });
        let height = (ui.available_height() - 110.0).max(100.0);
        table_frame().corner_radius(4).show(ui, |ui| {
            egui::ScrollArea::both()
                .id_salt("easy_doe_body")
                .auto_shrink([false, false])
                .max_height(height)
                .show(ui, |ui| {
                    ui.set_min_width(ui.available_width());
                    ui.add_enabled_ui(!busy, |ui| match self.stage {
                        0 => {
                            if let Some(request) = self.definition_ui(ui) {
                                action = Some(request);
                            }
                        }
                        1 => self.model_ui(ui),
                        2 => action = self.design_ui(ui, height),
                        3 => action = self.data_ui(ui, height),
                        4 => action = self.analysis_ui(ui),
                        5 => action = self.prediction_ui(ui),
                        6 => action = self.report_ui(ui),
                        _ => {}
                    });
                });
        });
        ui.add_space(12.0);
        ui.label(t("Navigation", "导航控件"));
        guide_frame().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.horizontal_wrapped(|ui| {
                ui.spacing_mut().item_spacing.x = 18.0;
                let available = !busy && action.is_none() && self.commits.is_empty()
                    && self.drafts.is_empty() && self.pending_commit.is_none();
                if navigation_button(ui, false, available && self.stage > 0).clicked() {
                    self.navigate(self.stage - 1);
                }
                let ready = match self.stage {
                    0 => self.definition_error().is_none(),
                    1 => self.model_spec().is_some(),
                    2 => self.preview.is_some(),
                    3..=5 => self.data.is_some() && self.drafts.is_empty(),
                    _ => false,
                };
                if navigation_button(ui, true, available && ready).clicked() {
                    action = self.next_request();
                }
                if busy {
                    ui.spinner();
                }
            });
        });
        if action.is_none() && !busy {
            action = self.take_commit();
        }
        action
    }

    fn add_response(&mut self, goal: &str) {
        let mut i = 1;
        let name = loop {
            let name = if i == 1 { "Y".into() } else { format!("Y{i}") };
            if !self.responses.iter().any(|r| r.name == name)
                && !self.factors.iter().any(|f| f.name == name)
            {
                break name;
            }
            i += 1;
        };
        self.responses.push(Response::new(name, goal));
    }

    fn add_factor(&mut self, kind: &str) {
        let mut i = 1;
        while self.factors.iter().any(|f| f.name == format!("X{i}"))
            || self.responses.iter().any(|r| r.name == format!("X{i}"))
        {
            i += 1;
        }
        let count = if kind == "categorical" {
            self.categorical_levels
        } else {
            self.discrete_levels
        };
        self.factors.push(Factor::new(format!("X{i}"), kind, count));
    }

    fn definition_file_request(&self, action: TableAction) -> Value {
        let mut request = self.definition_request(action.op);
        request["file_dialog"] = native!(true);
        request["part"] = native!(action.part);
        request["title"] = native!(action.title);
        request
    }

    fn definition_ui(&mut self, ui: &mut Ui) -> Option<Value> {
        let mut file_action = None;
        let responses_before = self.responses.clone();
        let factors_before = self.factors.clone();
        let mut response_restored = false;
        let mut factor_restored = false;
        section_open(ui, "easy_responses", t("Responses", "响应"), !self.guided, |ui| {
            if self.guided {
                choice_section(ui, "response_choices", |ui| self.response_choices(ui));
                ui.add_space(5.0);
            }
            ui.scope(|ui| {
                ui.set_width(ui.available_width().min(1000.0));
                if let Some(action) = table_band(ui, t("Response Table", "响应表")) {
                    file_action = Some(action);
                }
                table_frame().show(ui, |ui| {
                    ui.set_min_width(ui.available_width());
                    let (add, restored) = definition_toolbar(
                        ui,
                        "responses",
                        &mut self.responses,
                        &mut self.selected_response_row,
                        &mut self.response_history,
                        (!self.guided).then_some(&mut self.response_add_count),
                        &[
                            ("maximize", goal_label("maximize")),
                            ("match_target", goal_label("match_target")),
                            ("minimize", goal_label("minimize")),
                            ("none", goal_label("none")),
                        ],
                        50,
                    );
                    response_restored = restored;
                    if let Some((goal, count)) = add {
                        for _ in 0..count { self.add_response(&goal); }
                    }
                    egui::ScrollArea::horizontal()
                        .id_salt("easy_response_scroll")
                        .show(ui, |ui| {
                            egui::Grid::new("easy_responses_grid")
                                .min_col_width(0.0)
                                .striped(true)
                                .spacing([5.0, 4.0])
                                .show(ui, |ui| {
                                    table_headers(
                                        ui,
                                        &[
                                            "",
                                            t("Name", "名称"),
                                            t("Goal", "目标"),
                                            t("Lower", "下限"),
                                            t("Upper", "上限"),
                                            t("Importance", "重要性"),
                                            t("Detection Lower", "检测下限"),
                                            t("Detection Upper", "检测上限"),
                                            t("Units", "单位"),
                                        ],
                                    );
                                    for (i, response) in self.responses.iter_mut().enumerate() {
                                        ui.radio_value(
                                            &mut self.selected_response_row,
                                            Some(i),
                                            "",
                                        );
                                        field(ui, &mut response.name, 128.0);
                                        egui::ComboBox::from_id_salt(("easy_goal", i))
                                            .width(125.0)
                                            .selected_text(goal_label(&response.goal))
                                            .show_ui(ui, |ui| {
                                                for goal in
                                                    ["maximize", "match_target", "minimize", "none"]
                                                {
                                                    ui.selectable_value(
                                                        &mut response.goal,
                                                        goal.into(),
                                                        goal_label(goal),
                                                    );
                                                }
                                            });
                                        for value in [
                                            &mut response.lower,
                                            &mut response.upper,
                                            &mut response.importance,
                                            &mut response.detection_lower,
                                            &mut response.detection_upper,
                                        ] {
                                            field(ui, value, 112.0);
                                        }
                                        field(ui, &mut response.units, 55.0);
                                        ui.end_row();
                                    }
                                });
                        });
                });
            });
        });
        ui.add_space(4.0);
        ui.scope(|ui| {
            ui.set_width(ui.available_width().min(704.0));
            section(ui, "easy_factors", t("Factors", "因子"), |ui| {
                if self.guided {
                    choice_section(ui, "factor_choices", |ui| self.factor_choices(ui));
                    ui.add_space(5.0);
                }
                if let Some(action) = table_band(ui, t("Factor Table", "因子表")) {
                    file_action = Some(action);
                }
                table_frame().show(ui, |ui| {
                    ui.set_min_width(ui.available_width());
                    let (add, restored) = definition_toolbar(
                        ui,
                        "factors",
                        &mut self.factors,
                        &mut self.selected_factor_row,
                        &mut self.factor_history,
                        (!self.guided).then_some(&mut self.factor_add_count),
                        &[
                            ("continuous", kind_label("continuous")),
                            ("discrete_numeric", kind_label("discrete_numeric")),
                            ("categorical", kind_label("categorical")),
                        ],
                        30,
                    );
                    factor_restored = restored;
                    if let Some((kind, count)) = add {
                        for _ in 0..count { self.add_factor(&kind); }
                    }
                    egui::ScrollArea::horizontal()
                        .id_salt("easy_factor_scroll")
                        .show(ui, |ui| {
                            egui::Grid::new("easy_factors_grid")
                                .min_col_width(0.0)
                                .striped(true)
                                .spacing([5.0, 4.0])
                                .show(ui, |ui| {
                                    table_headers(
                                        ui,
                                        &[
                                            "",
                                            t("Name", "名称"),
                                            t("Role", "角色"),
                                            t("Values", "值"),
                                            t("Units", "单位"),
                                        ],
                                    );
                                    for (i, factor) in self.factors.iter_mut().enumerate() {
                                        ui.radio_value(&mut self.selected_factor_row, Some(i), "");
                                        field(ui, &mut factor.name, 128.0);
                                        let mut kind = factor.kind.clone();
                                        egui::ComboBox::from_id_salt(("easy_kind", i))
                                            .width(130.0)
                                            .selected_text(kind_label(&kind))
                                            .show_ui(ui, |ui| {
                                                for key in [
                                                    "continuous",
                                                    "discrete_numeric",
                                                    "categorical",
                                                ] {
                                                    ui.selectable_value(
                                                        &mut kind,
                                                        key.into(),
                                                        kind_label(key),
                                                    );
                                                }
                                            });
                                        if kind != factor.kind {
                                            factor.change_kind(kind);
                                        }
                                        ui.horizontal(|ui| {
                                            if factor.kind == "continuous" {
                                                ui.label(t("Low:", "下限:"));
                                                field(ui, &mut factor.low, 118.0);
                                                ui.label(t("High:", "上限:"));
                                                field(ui, &mut factor.high, 118.0);
                                            } else {
                                                if ui
                                                    .add_enabled(
                                                        factor.levels.len() > 2,
                                                        egui::Button::new("−").small(),
                                                    )
                                                    .clicked()
                                                {
                                                    factor.levels.pop();
                                                }
                                                if ui
                                                    .add_enabled(
                                                        factor.levels.len() < 30,
                                                        egui::Button::new("+").small(),
                                                    )
                                                    .clicked()
                                                {
                                                    factor.add_level();
                                                }
                                                for level in &mut factor.levels {
                                                    field(ui, level, 60.0);
                                                }
                                            }
                                        });
                                        field(ui, &mut factor.units, 60.0);
                                        ui.end_row();
                                    }
                                });
                        });
                });
            });
        });
        let changed = responses_before != self.responses || factors_before != self.factors;
        if responses_before != self.responses && !response_restored {
            self.response_history.record(responses_before);
        }
        if factors_before != self.factors && !factor_restored {
            self.factor_history.record(factors_before);
        }
        if changed {
            self.model_runs.clear();
            self.invalidate_after(0);
        }
        if let Some(error) = self.definition_error() {
            ui.add_space(8.0);
            ui.colored_label(Color32::from_rgb(155, 80, 25), error);
        }
        file_action.map(|action| self.definition_file_request(action))
    }

    fn response_choices(&mut self, ui: &mut Ui) {
        let width = ui.available_width();
        let goals = |ui: &mut Ui, this: &mut Self| {
            ui.label(t("Goal", "目标"));
            guide_frame().show(ui, |ui| {
                ui.set_width(ui.available_width());
                ui.label(t("The goal tells QingFeng whether you want to maximize or minimize a response, match a target, or leave the response without a goal.",
                    "“目标”告诉 QingFeng 您想最大化或最小化响应、匹配目标或您的响应没有目标。"));
                ui.add_space(12.0);
                for (goal, label, hint) in [
                    ("maximize", t("Add Response with Maximize Goal", "添加具有“最大化”目标的响应"),
                        t("Choose Maximize to make the response as large as possible at or above a specified level.", "若您想在给定水平或超过该水平之上尽可能地增大响应，则选择“最大化”。")),
                    ("match_target", t("Add Response with Match Target Goal", "添加具有“匹配目标值”目标的响应"),
                        t("Choose Match Target to reach a response level within a specified range.", "若您想在给定范围内达到响应的某个水平，则选择“匹配目标”。")),
                    ("minimize", t("Add Response with Minimize Goal", "添加具有“最小化”目标的响应"),
                        t("Choose Minimize to make the response as small as possible at or below a specified level.", "若您想在给定水平或低于该水平之下尽可能地减小响应，则选择“最小化”。")),
                    ("none", t("Add Response without a Goal", "添加不带目标的响应"),
                        t("Choose None if your response has no goal.", "若您的响应没有目标，则选择“无”。")),
                ] {
                    ui.horizontal(|ui| {
                        if ui.add_sized([235.0, 28.0], egui::Button::new(label)).clicked() { this.add_response(goal); }
                        collapsible_hint(ui, ("response_hint", goal), hint, true);
                    });
                    ui.add_space(10.0);
                }
            });
        };
        let limits = |ui: &mut Ui| {
            ui.label(t("Limits", "限值"));
            guide_frame().show(ui, |ui| {
                ui.set_min_width(ui.available_width());
                ui.label(t("QingFeng saves the goal and response limits for each response with the design table.",
                    "QingFeng 会在设计表中保存每个响应的目标和响应限值。"));
                ui.add_space(8.0);
                ui.label(t("• Lower and Upper are optional; they describe the desired response range.",
                    "• “下限”和“上限”是可选的，它们描述期望的响应范围。"));
                ui.label(t("• Importance is optional and records the relative priority of each response.",
                    "• “重要性”是可选的，用于记录各个响应的相对优先级。"));
                ui.add_space(8.0);
                ui.label(t("Detection Limits are also saved with each response.", "QingFeng 也会为每个响应保存“检测限值”。"));
                ui.label(t("• Detection Lower and Detection Upper are optional limits of measurement.",
                    "• “检测下限”和“检测上限”是可选的，它们定义响应测量的限值。"));
            });
        };
        if width >= 1040.0 {
            ui.horizontal_top(|ui| {
                ui.allocate_ui_with_layout(
                    egui::vec2(width * 0.56, 0.0),
                    egui::Layout::top_down(egui::Align::Min),
                    |ui| goals(ui, self),
                );
                ui.allocate_ui_with_layout(
                    egui::vec2(ui.available_width(), 0.0),
                    egui::Layout::top_down(egui::Align::Min),
                    limits,
                );
            });
        } else {
            goals(ui, self);
            ui.add_space(8.0);
            limits(ui);
        }
    }

    fn factor_choices(&mut self, ui: &mut Ui) {
        ui.label(t("Role", "角色"));
        guide_frame().inner_margin(egui::Margin::symmetric(32, 24)).show(ui, |ui| {
            ui.set_min_width(ui.available_width());
            for (kind, label, hint, example) in [
                ("continuous", t("Add Continuous Factor", "添加连续因子"),
                    t("A continuous factor can take any numeric value between its low and high levels.", "连续因子可以取低水平和高水平之间的任意数值。"),
                    t("For example, Temperature ranges from 30 to 50. QingFeng chooses settings for each run.", "例如，因子“温度”的范围在 30 到 50 之间。对于每次试验，该因子的最佳水平由 QingFeng 确定。")),
                ("discrete_numeric", t("Add Discrete Numeric Factor", "添加离散数值因子"),
                    t("A discrete numeric factor uses specified numeric levels within a range.", "离散数值因子落在低数值和高数值之间，但可以设置为用户指定值。"),
                    t("For example, Temperature has the values 30, 35, 40, 45 and 50.", "例如，因子“温度”具有值 30、35、40、45 和 50。")),
                ("categorical", t("Add Categorical Factor", "添加分类因子"),
                    t("A categorical factor uses a specified set of categories, groups or types.", "分类因子可以取指定数量的类别、组或类型。"),
                    t("For example, Metal can have the values Copper, Aluminum or Iron.", "例如，因子“支架金属”可能具有值“铜”、“铝”或“铁”。")),
            ] {
                ui.horizontal_top(|ui| {
                    ui.spacing_mut().item_spacing.x = 16.0;
                    let button_width = if crate::i18n::current_locale() == crate::i18n::Locale::English { 185.0 } else { 130.0 };
                    if ui.add_sized([button_width, 28.0], egui::Button::new(label)).clicked() { self.add_factor(kind); }
                    ui.vertical(|ui| {
                        ui.label(hint);
                        if kind != "continuous" {
                            ui.horizontal(|ui| {
                                ui.label(t("How many levels?", "您有几个水平？"));
                                let count = if kind == "categorical" { &mut self.categorical_levels } else { &mut self.discrete_levels };
                                ui.add(egui::DragValue::new(count).range(2..=30));
                            });
                        }
                        collapsible_hint(ui, ("factor_hint", kind), example, false);
                    });
                });
                ui.add_space(15.0);
            }
        });
    }

    fn definition_error(&self) -> Option<&'static str> {
        if self.responses.is_empty() || self.factors.is_empty() {
            return Some(t(
                "Add at least one response and one factor.",
                "请至少添加一个响应和一个因子。",
            ));
        }
        let mut names = HashSet::new();
        for name in self
            .responses
            .iter()
            .map(|r| &r.name)
            .chain(self.factors.iter().map(|f| &f.name))
        {
            if name.trim().is_empty() || !names.insert(name.trim()) {
                return Some(t(
                    "Response and factor names must be nonempty and unique.",
                    "响应和因子名称不能为空或重复。",
                ));
            }
        }
        for response in &self.responses {
            if [
                &response.lower,
                &response.upper,
                &response.importance,
                &response.detection_lower,
                &response.detection_upper,
            ]
            .iter()
            .any(|v| !v.trim().is_empty() && finite(v).is_none())
            {
                return Some(t(
                    "Response limits and importance must be numeric or empty.",
                    "响应限值和重要性须为数值或留空。",
                ));
            }
            if finite(&response.importance).is_some_and(|v| v <= 0.0)
                || matches!((finite(&response.lower), finite(&response.upper)), (Some(a), Some(b)) if a > b)
                || matches!((finite(&response.detection_lower), finite(&response.detection_upper)), (Some(a), Some(b)) if a > b)
            {
                return Some(t(
                    "Check response limit order and positive importance.",
                    "请检查响应上下限顺序，并将重要性设为正数。",
                ));
            }
        }
        for factor in &self.factors {
            if factor.kind == "continuous" {
                if !matches!((finite(&factor.low), finite(&factor.high)), (Some(a), Some(b)) if a < b)
                {
                    return Some(t(
                        "Continuous factors need numeric limits with low < high.",
                        "连续因子的上下限须为数值，且下限小于上限。",
                    ));
                }
            } else {
                let mut levels = HashSet::new();
                if factor.levels.len() < 2
                    || factor
                        .levels
                        .iter()
                        .any(|v| v.trim().is_empty() || !levels.insert(v.trim()))
                {
                    return Some(t(
                        "Specify at least two distinct, nonempty levels.",
                        "请指定至少两个非空且不同的水平。",
                    ));
                }
                if factor.kind == "discrete_numeric" {
                    let values: Option<Vec<f64>> =
                        factor.levels.iter().map(|v| finite(v)).collect();
                    if values
                        .as_ref()
                        .is_none_or(|vs| vs.iter().enumerate().any(|(i, v)| vs[..i].contains(v)))
                    {
                        return Some(t(
                            "Discrete numeric levels must be distinct numbers.",
                            "离散数值因子的水平须为不同数值。",
                        ));
                    }
                }
            }
        }
        None
    }

    fn model_ui(&mut self, ui: &mut Ui) {
        let options = self
            .specification
            .as_ref()
            .and_then(|v| v["models"].as_array())
            .cloned()
            .unwrap_or_default();
        let mut changed = false;
        ui.add_space(46.0);
        ui.horizontal(|ui| {
            ui.add_space(38.0);
            egui::Grid::new("easy_model_options")
                .num_columns(2)
                .spacing([30.0, 22.0])
                .max_col_width(444.0)
                .show(ui, |ui| {
                    ui.strong(t("Model to Estimate", "要估计的模型"));
                    ui.strong(t("Number of Runs", "试验次数"));
                    ui.end_row();
                    for key in ["main", "partial_interactions", "interactions", "rsm"] {
                        let option = options.iter().find(|option| option["key"] == key);
                        let available = option.is_some();
                        let reason = t(
                            "This model exceeds the supported parameter limit for these factors.",
                            "此模型超出当前因子设置支持的参数数量。",
                        );
                        ui.vertical(|ui| {
                            ui.set_width(444.0);
                            let selection = ui
                                .add_enabled(
                                    available,
                                    egui::RadioButton::new(self.model == key, model_label(key)),
                                )
                                .on_disabled_hover_text(reason);
                            if selection.clicked() && self.model != key {
                                self.model = key.into();
                                changed = true;
                            }
                            if self.guided {
                                ui.horizontal(|ui| {
                                    ui.add_space(42.0);
                                    collapsible_hint(
                                        ui,
                                        ("model_hint", key),
                                        model_hint(key),
                                        true,
                                    );
                                });
                            }
                        });
                        if let Some(option) = option {
                            let minimum = option["minimum_runs"].as_u64().unwrap_or(1) as usize;
                            let recommended =
                                option["recommended_runs"].as_u64().unwrap_or(12) as usize;
                            let count = self.model_runs.entry(key.into()).or_insert(recommended);
                            let response = ui.add_sized(
                                [66.0, 24.0],
                                egui::DragValue::new(count)
                                    .range(minimum..=2000)
                                    .update_while_editing(false),
                            );
                            ui.painter().rect_stroke(
                                response.rect,
                                0.0,
                                egui::Stroke::new(1.0_f32, Color32::from_gray(145)),
                                egui::StrokeKind::Inside,
                            );
                            // Editing an inactive row remembers its count without changing
                            // the selected model or discarding its generated results.
                            changed |= response.changed() && self.model == key;
                            response.on_hover_text(format!(
                                "{}: {minimum}",
                                t("Minimum runs", "最少试验次数")
                            ));
                        } else {
                            ui.add_enabled(
                                false,
                                egui::Button::new("—").min_size(egui::vec2(66.0, 24.0)),
                            )
                            .on_disabled_hover_text(reason);
                        }
                        ui.end_row();
                    }
                });
        });
        if changed {
            self.update_runs();
            self.invalidate_after(1);
        }
        if !self.guided {
            ui.add_space(20.0);
            egui::CollapsingHeader::new(t("Design Search Settings", "设计搜索设置"))
                .default_open(true)
                .show(ui, |ui| {
                    ui.horizontal_wrapped(|ui| {
                        ui.label(t("Random Seed", "随机种子"));
                        let changed_seed = ui
                            .add(egui::DragValue::new(&mut self.seed).range(0..=i32::MAX as u64))
                            .changed();
                        ui.label(t("Number of Starts", "起始次数"));
                        let changed_starts = ui
                            .add(egui::DragValue::new(&mut self.starts).range(1..=50))
                            .changed();
                        if changed_seed || changed_starts {
                            self.invalidate_after(1);
                        }
                    });
                });
        }
    }

    fn design_ui(&mut self, ui: &mut Ui, height: f32) -> Option<Value> {
        let mut action = None;
        let Some(preview) = self.preview.clone() else {
            return None;
        };
        let data = DataTable {
            columns: strings(&preview["columns"]),
            rows: preview["rows"]
                .as_array()
                .into_iter()
                .flatten()
                .map(strings)
                .collect(),
            ..Default::default()
        };
        grid::band(ui, t("Design", "设计"));
        let rect = ui.min_rect();
        ui.scope_builder(
            egui::UiBuilder::new().max_rect(egui::Rect::from_min_size(
                egui::pos2(rect.left() + 4.0, rect.bottom() - 25.0),
                egui::vec2(28.0, 22.0),
            )),
            |ui| {
                ui.menu_button(
                    RichText::new("▼").color(Color32::from_rgb(180, 30, 30)),
                    |ui| {
                        if ui.add_enabled(self.drafts.is_empty(), egui::Button::new(t("Export Data", "导出数据"))).clicked() {
                            action = Some(self.preview_request("easy_doe_export"));
                            ui.close();
                        }
                        ui.checkbox(
                            &mut self.show_diagnostics,
                            t("Design Diagnostics", "设计诊断"),
                        );
                    },
                );
            },
        );
        let changed = grid::sheet(
            ui,
            "easy_design_grid",
            &data,
            &data.columns,
            (height - 68.0).max(150.0),
            &mut self.design_grid,
            Some((&mut self.drafts, &mut self.commits)),
        );
        if changed {
            self.invalidate_analysis();
        }
        ui.horizontal(|ui| {
            if ui.add_enabled(self.drafts.is_empty(), egui::Button::new(t("Export Data", "导出数据"))).clicked() {
                action = Some(self.preview_request("easy_doe_export"));
            }
            if !self.drafts.is_empty() {
                if ui.button(t("Save Edits", "保存编辑")).clicked() {
                    for key in self.drafts.keys() {
                        if !self.commits.contains(key) { self.commits.push_back(key.clone()); }
                    }
                }
                if ui.button(t("Discard Edits", "放弃编辑")).clicked() {
                    self.drafts.clear();
                    self.commits.clear();
                }
                ui.weak(format!("{} {}", self.drafts.len(), t("unsaved cells", "个单元格未保存")));
            }
        });
        if preview["estimable"] == false {
            ui.colored_label(Color32::from_rgb(155, 80, 25), t(
                "These factor settings cannot estimate every model term. Adjust the design before analysis.",
                "当前因子设置无法估计全部模型项，请调整设计后再分析。"));
        }
        if self.show_diagnostics && self.drafts.is_empty() {
            egui::Grid::new("easy_design_diagnostics").show(ui, |ui| {
                for (name, key) in [
                    (t("D Efficiency", "D 效率"), "d_efficiency"),
                    (t("G Efficiency", "G 效率"), "g_efficiency"),
                    (t("A Efficiency", "A 效率"), "a_efficiency"),
                    (
                        t("Average Prediction Variance", "预测平均方差"),
                        "average_variance",
                    ),
                ] {
                    ui.label(name);
                    ui.label(number(&preview["diagnostics"][key]));
                    ui.end_row();
                }
            });
        }
        action
    }

    fn response_picker(&mut self, ui: &mut Ui) {
        let responses = self
            .data
            .as_ref()
            .map(|data| data.responses.clone())
            .unwrap_or_default();
        let mut changed = false;
        ui.horizontal(|ui| {
            ui.label(t("Response", "响应"));
            egui::ComboBox::from_id_salt("easy_selected_response")
                .selected_text(&self.selected_response)
                .show_ui(ui, |ui| {
                    for name in responses {
                        changed |= ui
                            .selectable_value(&mut self.selected_response, name.clone(), name)
                            .changed();
                    }
                });
        });
        if changed {
            self.invalidate_analysis();
        }
    }

    fn data_ui(&mut self, ui: &mut Ui, height: f32) -> Option<Value> {
        let mut action = None;
        let Some(data) = &self.data else { return None };
        let grid_height = (height * 0.66).max(235.0);
        let width = ui.available_width().max(640.0);
        let simulation_width = if self.simulation.visible { 225.0 } else { 0.0 };
        let sheets_width = width - simulation_width;
        let response_width =
            (sheets_width * self.response_fraction).clamp(165.0, sheets_width - 175.0);
        let origin = ui.cursor().min;
        let left = egui::Rect::from_min_size(origin, egui::vec2(response_width, grid_height));
        let right = egui::Rect::from_min_size(
            origin + egui::vec2(response_width + 3.0, 0.0),
            egui::vec2(sheets_width - response_width - 3.0, grid_height),
        );
        let mut changed = false;
        ui.scope_builder(egui::UiBuilder::new().max_rect(left), |ui| {
            grid::band(ui, t("Responses", "响应"));
            changed = grid::sheet(
                ui,
                "easy_response_grid",
                data,
                &data.responses,
                grid_height - 28.0,
                &mut self.response_grid,
                Some((&mut self.drafts, &mut self.commits)),
            );
        });
        self.factor_grid.y = self.response_grid.y;
        self.factor_grid.selected_row = self.response_grid.selected_row;
        ui.scope_builder(egui::UiBuilder::new().max_rect(right), |ui| {
            grid::band(ui, t("Design", "设计"));
            grid::sheet(
                ui,
                "easy_factor_grid",
                data,
                &data.factors,
                grid_height - 28.0,
                &mut self.factor_grid,
                None,
            );
        });
        if (self.response_grid.y - self.factor_grid.y).abs() > 0.1
            || self.response_grid.selected_row != self.factor_grid.selected_row
        {
            ui.ctx().request_repaint();
        }
        self.response_grid.y = self.factor_grid.y;
        self.response_grid.selected_row = self.factor_grid.selected_row;
        let separator =
            egui::Rect::from_min_max(left.right_top(), left.right_bottom() + egui::vec2(3.0, 0.0));
        let drag = ui
            .interact(
                separator.expand(2.0),
                ui.id().with("easy_response_split"),
                egui::Sense::drag(),
            )
            .on_hover_cursor(egui::CursorIcon::ResizeHorizontal);
        ui.painter()
            .rect_filled(separator, 0.0, Color32::from_gray(185));
        if drag.dragged() {
            self.response_fraction =
                ((response_width + drag.drag_delta().x) / sheets_width).clamp(0.18, 0.6);
        }
        if self.simulation.visible {
            let panel = egui::Rect::from_min_size(
                origin + egui::vec2(sheets_width + 3.0, 0.0),
                egui::vec2(simulation_width - 3.0, grid_height),
            );
            let has_values = data
                .responses
                .iter()
                .any(|name| (0..data.rows.len()).any(|row| finite(data.cell(row, name)).is_some()));
            ui.scope_builder(egui::UiBuilder::new().max_rect(panel), |ui| {
                action = self.simulation.show(
                    ui,
                    &data.preview_id,
                    grid_height,
                    has_values,
                    self.drafts.is_empty(),
                );
            });
        }
        ui.advance_cursor_after_rect(egui::Rect::from_min_size(
            origin,
            egui::vec2(width, grid_height),
        ));
        if changed {
            self.invalidate_analysis();
        }
        ui.horizontal_wrapped(|ui| {
            if ui
                .add_enabled(
                    self.drafts.is_empty(),
                    egui::Button::new(t("Export Data", "导出数据")),
                )
                .clicked()
            {
                action = Some(self.preview_request("easy_doe_export"));
            }
            if ui
                .add_enabled(
                    self.drafts.is_empty(),
                    egui::Button::new(t("Load Responses", "加载响应")),
                )
                .on_hover_text(t(
                    "Load from the current table with matching factor settings and run order.",
                    "从当前数据表加载，因子设置和试验顺序须一致。",
                ))
                .clicked()
            {
                action = Some(self.preview_request("easy_doe_load_responses"));
            }
            let label = if self.simulation.visible {
                t("▼ Hide Simulation Panel", "▼ 隐藏模拟面板")
            } else {
                t("▶ Show Simulation Panel", "▶ 显示模拟面板")
            };
            if ui.add(egui::Button::new(label).frame(false)).clicked() {
                self.simulation.visible = !self.simulation.visible;
            }
            if !self.drafts.is_empty() {
                if ui.button(t("Save Edits", "保存编辑")).clicked() {
                    for key in self.drafts.keys() {
                        if !self.commits.contains(key) {
                            self.commits.push_back(key.clone());
                        }
                    }
                }
                ui.weak(format!(
                    "{} {}",
                    self.drafts.len(),
                    t("unsaved cells", "个单元格未保存")
                ));
            }
            if let Some(data) = &self.data {
                if !data.simulated.is_empty() {
                    ui.label(format!(
                        "{}: {}",
                        t("Simulated data", "模拟数据"),
                        data.simulated.join(", ")
                    ));
                }
            }
        });
        grid::band(ui, t("Factor Plot", "因子图"));
        if self
            .data
            .as_ref()
            .is_some_and(|data| data.responses.len() > 1)
        {
            self.response_picker(ui);
        }
        if let Some(data) = &self.data {
            factor_plot(ui, data, &self.selected_response);
        }
        action
    }

    fn analysis_ui(&mut self, ui: &mut Ui) -> Option<Value> {
        let mut action = None;
        self.response_picker(ui);
        let count = self.response_count();
        if self.model == "partial_interactions" {
            ui.label(t(
                "Retain all main effects and select two-factor interactions by BIC.",
                "保留全部主效应，按 BIC 筛选双因子交互作用。",
            ));
            ui.weak(t(
                "Selection is exploratory; at least two error degrees of freedom are required.",
                "筛选结果用于探索，至少保留两个误差自由度。",
            ));
        }
        ui.label(format!(
            "{}: {count}",
            t("Measured Responses", "已有实测响应数")
        ));
        if ui
            .add_enabled(
                self.can_analyze(),
                egui::Button::new(t("Analyze Response", "分析响应")),
            )
            .clicked()
        {
            let mut request = self.preview_request("easy_doe_analyze");
            request["response"] = native!(self.selected_response);
            action = Some(request);
        }
        if !self.drafts.is_empty() {
            ui.weak(t(
                "Save response edits on Data Entry before fitting the model.",
                "请先在数据输入页保存响应编辑，再拟合模型。",
            ));
        } else if count == 0 {
            ui.weak(t(
                "Enter measured responses on Data Entry to fit the selected model.",
                "请在数据输入页填写实测响应，然后拟合所选模型。",
            ));
        }
        if let Some(analysis) = &self.analysis {
            analysis_result(ui, analysis);
        }
        action
    }

    fn prediction_ui(&mut self, ui: &mut Ui) -> Option<Value> {
        let mut action = None;
        self.response_picker(ui);
        ui.strong(t("Factor Settings", "因子设置"));
        let mut changed = false;
        egui::Grid::new("easy_prediction_settings")
            .striped(true)
            .show(ui, |ui| {
                for factor in &self.factors {
                    ui.label(&factor.name);
                    let setting = self
                        .settings
                        .entry(factor.name.clone())
                        .or_insert_with(|| factor.initial_setting());
                    if factor.kind == "continuous" {
                        changed |= field(ui, setting, 120.0);
                        ui.weak(format!("{} … {} {}", factor.low, factor.high, factor.units));
                    } else {
                        egui::ComboBox::from_id_salt(("easy_setting", &factor.name))
                            .selected_text(setting.as_str())
                            .show_ui(ui, |ui| {
                                for level in &factor.levels {
                                    changed |= ui
                                        .selectable_value(setting, level.clone(), level)
                                        .changed();
                                }
                            });
                        ui.weak(&factor.units);
                    }
                    ui.end_row();
                }
            });
        if changed {
            self.prediction = None;
        }
        let valid_settings = self.factors.iter().all(|f| {
            self.settings.get(&f.name).is_some_and(|s| {
                if f.kind == "continuous" {
                    matches!((finite(s), finite(&f.low), finite(&f.high)), (Some(x), Some(a), Some(b)) if a <= x && x <= b)
                } else {
                    f.levels.contains(s)
                }
            })
        });
        if ui
            .add_enabled(
                self.analysis.is_some() && self.drafts.is_empty() && valid_settings,
                egui::Button::new(t("Predict Response", "预测响应")),
            )
            .clicked()
        {
            let mut request = self.preview_request("easy_doe_predict");
            request["response"] = native!(self.selected_response);
            request["settings"] = native!(self.settings);
            action = Some(request);
        }
        if self.analysis.is_none() {
            ui.weak(t(
                "Analyze this response before making predictions.",
                "请先在分析页拟合此响应，再进行预测。",
            ));
        }
        if let Some(prediction) = &self.prediction {
            prediction_result(ui, prediction);
        }
        action
    }

    fn report_ui(&self, ui: &mut Ui) -> Option<Value> {
        ui.strong(t("Experiment Report", "实验报告"));
        ui.label(format!(
            "{} · {} {} · {} {}",
            model_label(&self.model),
            self.factors.len(),
            t("factors", "个因子"),
            self.data.as_ref().map_or(0, |data| data.rows.len()),
            t("runs", "次试验")
        ));
        if let Some(analysis) = &self.analysis {
            analysis_result(ui, analysis);
        } else {
            ui.weak(t(
                "The report will include results after a measured response has been analyzed.",
                "分析实测响应后，报告将显示分析结果。",
            ));
        }
        if let Some(prediction) = &self.prediction {
            ui.separator();
            for (name, value) in &self.settings {
                ui.label(format!("{name} = {value}"));
            }
            prediction_result(ui, prediction);
        }
        if ui
            .add_enabled(
                self.drafts.is_empty(),
                egui::Button::new(t("Export Data", "导出数据")),
            )
            .clicked()
        {
            return Some(self.preview_request("easy_doe_export"));
        }
        None
    }
}

// Definition edits have their own undo stack; computed results are invalidated
// by the caller whenever a restored or edited definition changes.
struct DefinitionHistory<T> {
    undo: Vec<Vec<T>>,
    redo: Vec<Vec<T>>,
}
impl<T> Default for DefinitionHistory<T> {
    fn default() -> Self {
        Self {
            undo: vec![],
            redo: vec![],
        }
    }
}
impl<T> DefinitionHistory<T> {
    fn record(&mut self, rows: Vec<T>) {
        if self.undo.len() == 100 {
            self.undo.remove(0);
        }
        self.undo.push(rows);
        self.redo.clear();
    }
}

fn definition_toolbar<T>(
    ui: &mut Ui,
    id: &str,
    rows: &mut Vec<T>,
    selected: &mut Option<usize>,
    history: &mut DefinitionHistory<T>,
    count: Option<&mut String>,
    choices: &[(&str, &str)],
    limit: usize,
) -> (Option<(String, usize)>, bool) {
    let mut add = None;
    let mut restored = false;
    ui.push_id(id, |ui| {
        ui.horizontal(|ui| {
            for (symbol, enabled, help) in [
                ("×", !rows.is_empty(), t("Clear Table", "清空表")),
                (
                    "−",
                    selected.is_some_and(|i| i < rows.len()),
                    t("Remove Selected Row", "删除选中行"),
                ),
                ("+", rows.len() < limit, t("Add Row", "添加行")),
                ("↶", !history.undo.is_empty(), t("Undo", "撤销")),
                ("↷", !history.redo.is_empty(), t("Redo", "重做")),
            ] {
                let history_icon = matches!(symbol, "↶" | "↷");
                let response = ui
                    .add_enabled(
                        enabled,
                        egui::Button::new(if history_icon { "" } else { symbol })
                            .min_size(egui::vec2(30.0, 26.0)),
                    )
                    .on_hover_text(help);
                if history_icon {
                    // Draw arrows so the controls do not depend on Unicode font coverage.
                    let center = response.rect.center();
                    let sign = if symbol == "↶" { 1.0 } else { -1.0 };
                    let p = |x: f32, y: f32| center + egui::vec2(sign * x, y);
                    let stroke = egui::Stroke::new(
                        1.5_f32,
                        Color32::from_gray(if enabled { 100 } else { 200 }),
                    );
                    ui.painter().add(egui::Shape::line(
                        vec![
                            p(-5.0, -4.0),
                            p(1.0, -4.0),
                            p(5.0, -1.0),
                            p(5.0, 3.0),
                            p(2.0, 6.0),
                            p(-3.0, 6.0),
                        ],
                        stroke,
                    ));
                    ui.painter().add(egui::Shape::line(
                        vec![p(-1.0, -8.0), p(-5.0, -4.0), p(-1.0, 0.0)],
                        stroke,
                    ));
                    response.widget_info(|| {
                        egui::WidgetInfo::labeled(egui::WidgetType::Button, enabled, help)
                    });
                }
                if response.clicked() {
                    match symbol {
                        "×" => {
                            rows.clear();
                            *selected = None;
                        }
                        "−" => {
                            rows.remove(selected.take().unwrap());
                        }
                        "+" => add = Some((choices[0].0.into(), 1)),
                        "↶" => {
                            let previous = history.undo.pop().unwrap();
                            history.redo.push(std::mem::replace(rows, previous));
                            *selected = None;
                            restored = true;
                        }
                        "↷" => {
                            let next = history.redo.pop().unwrap();
                            history.undo.push(std::mem::replace(rows, next));
                            *selected = None;
                            restored = true;
                        }
                        _ => {}
                    }
                }
            }
            if let Some(count) = count {
                ui.add_space(10.0);
                ui.label(t("Add", "添加"));
                field(ui, count, 40.0);
                let remaining = limit.saturating_sub(rows.len());
                let number = count.trim().parse::<usize>().ok().filter(|n| *n > 0 && *n <= remaining);
                ui.add_enabled_ui(number.is_some(), |ui| {
                    egui::ComboBox::from_id_salt((id, "add_type"))
                        .width(100.0)
                        .selected_text(if id == "responses" { t("Response Type", "类型响应") } else { t("Factor Type", "类型因子") })
                        .show_ui(ui, |ui| {
                            for &(key, label) in choices {
                                if ui.selectable_label(false, label).clicked() {
                                    add = Some((key.into(), number.unwrap()));
                                    ui.close();
                                }
                            }
                        });
                }).response.on_disabled_hover_text(format!("{}: 1–{remaining}", t("Number to add", "添加数量")));
            }
        })
    });
    (add, restored)
}

fn table_frame() -> egui::Frame {
    egui::Frame::new()
        .stroke(egui::Stroke::new(1.0_f32, Color32::from_gray(190)))
        .inner_margin(6)
}

fn navigation_button(ui: &mut Ui, forward: bool, enabled: bool) -> egui::Response {
    let label = if forward {
        t("Next", "下一步")
    } else {
        t("Back", "后退")
    };
    let response = ui
        .add_enabled(
            enabled,
            egui::Button::new(
                RichText::new(if forward { "▶" } else { "◀" })
                    .color(Color32::from_rgb(71, 146, 197)),
            )
            .min_size(egui::vec2(30.0, 28.0))
            .corner_radius(4),
        )
        .on_hover_text(label);
    response.widget_info(|| egui::WidgetInfo::labeled(egui::WidgetType::Button, enabled, label));
    // A pale bar beside the triangle matches the compact step controls.
    let x = if forward {
        response.rect.right() - 6.0
    } else {
        response.rect.left() + 6.0
    };
    ui.painter().vline(
        x,
        response.rect.center().y - 6.0..=response.rect.center().y + 6.0,
        egui::Stroke::new(
            2.0_f32,
            Color32::from_rgb(if enabled { 142 } else { 206 }, 201, 230),
        ),
    );
    response
}

fn guide_frame() -> egui::Frame {
    egui::Frame::new()
        .fill(Color32::from_gray(244))
        .stroke(egui::Stroke::new(1.0_f32, Color32::from_gray(230)))
        .corner_radius(5)
        .inner_margin(egui::Margin::symmetric(18, 16))
}

fn collapsible_hint(ui: &mut Ui, key: (&str, &str), hint: &str, default_open: bool) {
    let id = egui::Id::new(("easy_doe_hint", key));
    let mut open = ui
        .ctx()
        .data_mut(|data| *data.get_temp_mut_or(id, default_open));
    let mut toggle = false;
    ui.horizontal_top(|ui| {
        ui.spacing_mut().item_spacing.x = 4.0;
        let (rect, response) = ui.allocate_exact_size(egui::vec2(14.0, 18.0), egui::Sense::click());
        response.widget_info(|| {
            egui::WidgetInfo::labeled(
                egui::WidgetType::Button,
                ui.is_enabled(),
                if open {
                    t("Hide Tip", "隐藏提示")
                } else {
                    t("Show Tip", "显示提示")
                },
            )
        });
        let center = rect.center();
        let points = if open {
            vec![
                center + egui::vec2(-5.0, -3.0),
                center + egui::vec2(5.0, -3.0),
                center + egui::vec2(0.0, 4.0),
            ]
        } else {
            vec![
                center + egui::vec2(-3.0, -5.0),
                center + egui::vec2(-3.0, 5.0),
                center + egui::vec2(4.0, 0.0),
            ]
        };
        ui.painter().add(egui::Shape::convex_polygon(
            points,
            Color32::from_gray(145),
            egui::Stroke::NONE,
        ));
        let label = if open {
            hint
        } else {
            t("Show Tip", "显示提示")
        };
        let text = ui.add(
            egui::Label::new(RichText::new(label).size(12.0))
                .wrap()
                .sense(egui::Sense::click()),
        );
        toggle = response.clicked() || text.clicked();
    });
    if toggle {
        open = !open;
        ui.ctx().data_mut(|data| data.insert_temp(id, open));
    }
}

struct TableAction {
    op: &'static str,
    part: &'static str,
    title: &'static str,
}

fn table_headers(ui: &mut Ui, labels: &[&str]) {
    let shape = ui.painter().add(egui::Shape::Noop);
    let mut rect = egui::Rect::NOTHING;
    for label in labels {
        rect = rect.union(ui.strong(*label).rect);
    }
    ui.painter().set(
        shape,
        egui::Shape::rect_filled(rect.expand(2.0), 0.0, Color32::from_gray(230)),
    );
    ui.end_row();
}

fn table_band(ui: &mut Ui, title: &str) -> Option<TableAction> {
    let (rect, _) =
        ui.allocate_exact_size(egui::vec2(ui.available_width(), 30.0), egui::Sense::hover());
    ui.painter().rect_filled(rect, 0.0, Color32::from_gray(222));
    ui.painter().line_segment(
        [rect.left_top(), rect.right_top()],
        egui::Stroke::new(3.0_f32, Color32::from_gray(180)),
    );
    ui.painter().text(
        rect.center(),
        egui::Align2::CENTER_CENTER,
        title,
        egui::TextStyle::Body.resolve(ui.style()),
        ui.visuals().text_color(),
    );
    let mut action = None;
    ui.scope_builder(egui::UiBuilder::new().max_rect(rect.shrink(4.0)), |ui| {
        ui.menu_button(
            RichText::new("▼").color(Color32::from_rgb(180, 30, 30)),
            |ui| {
                for (op, part, title) in [
                    (
                        "easy_doe_definition_save",
                        "responses",
                        t("Save Responses", "保存响应"),
                    ),
                    (
                        "easy_doe_definition_load",
                        "responses",
                        t("Load Responses", "加载响应"),
                    ),
                    (
                        "easy_doe_definition_save",
                        "factors",
                        t("Save Factors", "保存因子"),
                    ),
                    (
                        "easy_doe_definition_load",
                        "factors",
                        t("Load Factors", "加载因子"),
                    ),
                    (
                        "easy_doe_load_design",
                        "design",
                        t("Load Design", "加载设计"),
                    ),
                ] {
                    if ui.button(title).clicked() {
                        action = Some(TableAction { op, part, title });
                        ui.close();
                    }
                }
            },
        );
    });
    action
}

fn choice_section(ui: &mut Ui, id: &str, body: impl FnOnce(&mut Ui)) {
    let id = ui.make_persistent_id(id);
    let mut open = ui.ctx().data_mut(|d| *d.get_temp_mut_or(id, true));
    if ui
        .add_sized(
            [ui.available_width(), 30.0],
            egui::Button::new(t("Choose", "选择"))
                .fill(Color32::from_gray(222))
                .stroke(egui::Stroke::new(1.0_f32, Color32::from_gray(185))),
        )
        .clicked()
    {
        open = !open;
        ui.ctx().data_mut(|d| d.insert_temp(id, open));
    }
    if open {
        body(ui);
    }
}

fn tab_labels() -> [&'static str; 7] {
    [
        t("Definition", "定义"),
        t("Model", "模型"),
        t("Design", "设计"),
        t("Data Entry", "数据输入"),
        t("Analysis", "分析"),
        t("Prediction", "预测"),
        t("Report", "报表"),
    ]
}

fn goal_label(key: &str) -> &'static str {
    match key {
        "maximize" => t("Maximize", "最大化"),
        "minimize" => t("Minimize", "最小化"),
        "match_target" => t("Match Target", "匹配目标值"),
        _ => t("None", "无"),
    }
}

fn kind_label(key: &str) -> &'static str {
    match key {
        "continuous" => t("Continuous", "连续因子"),
        "categorical" => t("Categorical", "分类因子"),
        _ => t("Discrete Numeric", "离散数值因子"),
    }
}

fn model_label(key: &str) -> &'static str {
    match key {
        "partial_interactions" => t(
            "Main Effects with Some Two-Factor Interactions",
            "带一些双因子交互作用的主效应",
        ),
        "interactions" => t("All Two-Factor Interactions", "所有二因子交互作用"),
        "rsm" => t(
            "All Main Effects, Two-Factor Interactions and Quadratic Terms (Response Surface)",
            "全部主效应、双因子交互作用和二次项（响应曲面设计）",
        ),
        _ => t("Main Effects (Screening)", "主效应（筛选因子）"),
    }
}

fn model_hint(key: &str) -> &'static str {
    match key {
        "partial_interactions" => t(
            "You expect some pairs of factors to act together, while wanting main-effect estimates to remain unaffected.",
            "您期望对于因子对，更改两个因子的组合效应可能不是单个因子效应的总和。即使如此，您希望单个因子效应的估计值不受影响。",
        ),
        "interactions" => t(
            "Pairs of factors may act together: their combined effect can differ from the sum of their separate effects. Estimate every main effect and every two-factor interaction.",
            "您期望对于因子对，更改两个因子的组合效应可能不是单个因子效应的总和。组合效应与单个效应总和的差值称为双因子交互作用效应。您想要能够估计所有单个因子效应以及所有双因子交互作用效应。",
        ),
        "rsm" => t(
            "At least one factor may have a nonlinear effect. Quadratic terms describe curvature; estimate all main effects, two-factor interactions and quadratic effects.",
            "您期望至少一个因子的效应可以是非线性的。曲线或更精确地说是二次的。您想要能够估计所有效应。模型是所有一阶和二阶项的组合。",
        ),
        _ => t(
            "Estimate additive effects to identify the most influential factors.",
            "您想要能够估计所有加性效应，并且可能想要确定最重要因子。",
        ),
    }
}

fn strings(value: &Value) -> Vec<String> {
    value
        .as_array()
        .into_iter()
        .flatten()
        .map(|v| {
            v.as_str().map(str::to_owned).unwrap_or_else(|| {
                if v.is_null() {
                    String::new()
                } else {
                    v.to_string()
                }
            })
        })
        .collect()
}

fn finite(value: &str) -> Option<f64> {
    value.trim().parse::<f64>().ok().filter(|v| v.is_finite())
}

fn number(value: &Value) -> String {
    value
        .as_f64()
        .filter(|v| v.is_finite())
        .map(|v| format!("{v:.5}"))
        .unwrap_or_else(|| "—".into())
}

fn field(ui: &mut Ui, value: &mut String, width: f32) -> bool {
    let response = ui.add_sized(
        [width, 23.0],
        egui::TextEdit::singleline(value).desired_width(width),
    );
    ui.painter().rect_stroke(
        response.rect,
        2.0,
        egui::Stroke::new(0.7_f32, Color32::from_gray(175)),
        egui::StrokeKind::Inside,
    );
    response.changed()
}

fn integer(value: &Value) -> String {
    value
        .as_u64()
        .map(|v| v.to_string())
        .unwrap_or_else(|| "—".into())
}

fn section(ui: &mut Ui, id: &str, title: &str, body: impl FnOnce(&mut Ui)) {
    section_open(ui, id, title, true, body);
}

fn section_open(
    ui: &mut Ui,
    id: &str,
    title: &str,
    default_open: bool,
    body: impl FnOnce(&mut Ui),
) {
    let id = ui.make_persistent_id(id);
    let mut open = ui
        .ctx()
        .data_mut(|data| *data.get_temp_mut_or(id, default_open));
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 2.0;
        let (arrow, response) =
            ui.allocate_exact_size(egui::vec2(14.0, 26.0), egui::Sense::click());
        let center = arrow.center();
        let points = if open {
            vec![
                center + egui::vec2(-5.0, -3.0),
                center + egui::vec2(5.0, -3.0),
                center + egui::vec2(0.0, 4.0),
            ]
        } else {
            vec![
                center + egui::vec2(-3.0, -5.0),
                center + egui::vec2(-3.0, 5.0),
                center + egui::vec2(4.0, 0.0),
            ]
        };
        ui.painter().add(egui::Shape::convex_polygon(
            points,
            Color32::from_gray(165),
            egui::Stroke::new(0.8_f32, Color32::from_gray(130)),
        ));
        let galley = egui::WidgetText::from(RichText::new(title).strong().size(16.0)).into_galley(
            ui,
            Some(egui::TextWrapMode::Extend),
            f32::INFINITY,
            egui::FontSelection::Default,
        );
        let width = if open {
            ui.available_width()
        } else {
            galley.size().x + 12.0
        };
        let (rect, header) = ui.allocate_exact_size(egui::vec2(width, 26.0), egui::Sense::click());
        ui.painter().rect(
            rect,
            1.0,
            Color32::from_gray(if header.hovered() { 226 } else { 234 }),
            egui::Stroke::new(1.0_f32, Color32::from_gray(202)),
            egui::StrokeKind::Inside,
        );
        ui.painter().galley(
            egui::pos2(rect.left() + 3.0, rect.center().y - galley.size().y / 2.0),
            galley,
            ui.visuals().text_color(),
        );
        header.widget_info(|| {
            egui::WidgetInfo::labeled(egui::WidgetType::CollapsingHeader, ui.is_enabled(), title)
        });
        if response.clicked() || header.clicked() {
            open = !open;
        }
    });
    ui.ctx().data_mut(|data| data.insert_temp(id, open));
    if open {
        ui.indent(id, body);
    }
}

fn analysis_result(ui: &mut Ui, analysis: &Value) {
    ui.add_space(8.0);
    ui.horizontal_wrapped(|ui| {
        for (label, key) in [(t("N", "样本数"), "n"), ("R²", "rsquare"), ("RMSE", "rmse")] {
            if analysis["metrics"][key].is_number() {
                ui.label(format!(
                    "{label}: {}",
                    if key == "n" {
                        integer(&analysis["metrics"][key])
                    } else {
                        number(&analysis["metrics"][key])
                    }
                ));
            }
        }
    });
    if let Some(report) = analysis["report_text"].as_str() {
        if ui.small_button(t("Copy Report", "复制报告")).clicked() {
            ui.ctx().copy_text(report.into());
        }
        ui.add(egui::Label::new(RichText::new(report).monospace()).selectable(true));
    }
}

fn prediction_result(ui: &mut Ui, prediction: &Value) {
    ui.add_space(8.0);
    ui.strong(format!(
        "{} {}: {}",
        t("Predicted", "预测"),
        prediction["response"].as_str().unwrap_or(""),
        number(&prediction["prediction"])
    ));
    if let (Some(low), Some(high)) = (prediction["lower"].as_f64(), prediction["upper"].as_f64()) {
        ui.label(format!(
            "{}: {low:.5} … {high:.5}",
            t("95% CI for Mean Response", "平均响应的 95% 置信区间")
        ));
    }
}

fn factor_plot(ui: &mut Ui, data: &DataTable, response: &str) {
    let measured: Vec<(usize, f64)> = (0..data.rows.len())
        .filter_map(|row| finite(data.cell(row, response)).map(|y| (row, y)))
        .collect();
    let (low, high) = if measured.is_empty() {
        (0.0, 1.0)
    } else {
        let lo = measured
            .iter()
            .map(|(_, y)| *y)
            .fold(f64::INFINITY, f64::min);
        let hi = measured
            .iter()
            .map(|(_, y)| *y)
            .fold(f64::NEG_INFINITY, f64::max);
        let pad = if hi > lo {
            (hi - lo) * 0.1
        } else {
            lo.abs().max(1.0) * 0.1
        };
        (lo - pad, hi + pad)
    };
    egui::ScrollArea::horizontal()
        .id_salt("easy_factor_plot_scroll")
        .show(ui, |ui| {
            let width = 45.0 + data.factors.len() as f32 * 130.0;
            let (rect, _) =
                ui.allocate_exact_size(egui::vec2(width.max(175.0), 205.0), egui::Sense::hover());
            let plot = egui::Rect::from_min_max(
                rect.min + egui::vec2(40.0, 14.0),
                rect.max - egui::vec2(5.0, 48.0),
            );
            let painter = ui.painter();
            painter.rect_filled(plot, 0.0, Color32::WHITE);
            painter.text(
                egui::pos2(rect.left() + 3.0, plot.center().y),
                egui::Align2::LEFT_CENTER,
                response,
                egui::FontId::proportional(12.0),
                Color32::BLACK,
            );
            let stroke = egui::Stroke::new(0.8_f32, Color32::from_gray(90));
            painter.rect_stroke(plot, 0.0, stroke, egui::StrokeKind::Inside);
            for (j, factor) in data.factors.iter().enumerate() {
                let values: Vec<&str> = (0..data.rows.len())
                    .map(|row| data.cell(row, factor))
                    .collect();
                let numeric = values.iter().all(|s| finite(s).is_some());
                let mut levels = Vec::new();
                for v in &values {
                    if !levels.contains(v) {
                        levels.push(*v);
                    }
                }
                let xs: Vec<f64> = values
                    .iter()
                    .map(|s| {
                        if numeric {
                            finite(s).unwrap_or(0.0)
                        } else {
                            levels.iter().position(|v| v == s).unwrap_or(0) as f64
                        }
                    })
                    .collect();
                let xmin = xs.iter().copied().fold(f64::INFINITY, f64::min);
                let xmax = xs.iter().copied().fold(f64::NEG_INFINITY, f64::max);
                let span = (xmax - xmin).max(1.0);
                let left = plot.left() + j as f32 * 130.0;
                let xpixel = |x: f64| left + 15.0 + ((x - xmin) / span) as f32 * 100.0;
                if j > 0 {
                    painter.vline(left, plot.y_range(), stroke);
                }
                for (row, y) in &measured {
                    let point = egui::pos2(
                        xpixel(xs[*row]) + ((*row % 5) as f32 - 2.0) * 1.5,
                        plot.bottom() - ((y - low) / (high - low)) as f32 * plot.height(),
                    );
                    painter.circle_filled(point, 2.3, Color32::BLACK);
                }
                let ticks: Vec<(f64, String)> = if numeric {
                    vec![(xmin, xmin.to_string()), (xmax, xmax.to_string())]
                } else {
                    levels
                        .iter()
                        .enumerate()
                        .map(|(i, s)| (i as f64, (*s).into()))
                        .collect()
                };
                for (value, label) in ticks.into_iter().take(5) {
                    painter.text(
                        egui::pos2(xpixel(value), plot.bottom() + 6.0),
                        egui::Align2::CENTER_TOP,
                        label,
                        egui::FontId::proportional(11.0),
                        Color32::BLACK,
                    );
                }
                painter.text(
                    egui::pos2(left + 65.0, rect.bottom() - 5.0),
                    egui::Align2::CENTER_BOTTOM,
                    factor,
                    egui::FontId::proportional(12.0),
                    Color32::BLACK,
                );
            }
        });
    if measured.is_empty() {
        ui.weak(t(
            "Enter or simulate responses to show points.",
            "输入或模拟响应后显示数据点。",
        ));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ready() -> EasyDoe {
        let mut easy = EasyDoe::default();
        easy.receive("easy_doe_spec", native!({"models":[{"key":"main","minimum_runs":2,"recommended_runs":12,"parameters":2}]}));
        easy.receive(
            "easy_doe_preview",
            native!({"preview_id":17,"columns":["X1"],"rows":[["-1"],["1"]]}),
        );
        easy.receive("easy_doe_data", native!({"preview_id":17,"columns":["X1","Y"],"rows":[["-1",""],["1",""]],"factors":["X1"],"responses":["Y"]}));
        easy
    }

    #[test]
    fn tabs_require_successful_backend_steps_and_empty_responses_cannot_fit() {
        let mut easy = EasyDoe::default();
        assert!(easy.tab_enabled(0));
        assert!(easy.tab_enabled(1));
        assert!((2..7).all(|stage| !easy.tab_enabled(stage)));
        easy.receive(
            "easy_doe_spec",
            native!({"models":[{"key":"main","minimum_runs":2,"recommended_runs":12}]}),
        );
        assert_eq!(easy.stage, 1);
        assert!(easy.tab_enabled(1));
        assert!(!easy.tab_enabled(2));
        let easy = ready();
        assert!((0..7).all(|stage| easy.tab_enabled(stage)));
        assert!(!easy.can_analyze());
    }

    #[test]
    fn returning_to_model_invalidates_preview_and_all_dependent_results() {
        let mut easy = ready();
        easy.analysis = Some(native!({"response":"Y"}));
        easy.prediction = Some(native!({"prediction":2}));
        easy.navigate(1);
        assert_eq!(easy.stage, 1);
        assert!(easy.specification.is_some());
        assert!(easy.preview.is_none() && easy.data.is_none());
        assert!(easy.analysis.is_none() && easy.prediction.is_none());
        assert!((2..7).all(|stage| !easy.tab_enabled(stage)));
        easy.navigate(0);
        assert!(easy.specification.is_none());
    }

    #[test]
    fn response_commits_are_individual_and_unacknowledged_drafts_survive() {
        let mut easy = ready();
        easy.drafts.insert((0, "Y".into()), "5".into());
        easy.drafts.insert((1, "Y".into()), "bad input".into());
        easy.commits.push_back((0, "Y".into()));
        let request = easy.take_commit().unwrap();
        assert_eq!(
            request,
            native!({"op":"easy_doe_set_cell","preview_id":17,"row":1,"column":"Y","value":"5"})
        );
        easy.receive("easy_doe_set_cell", native!({"preview_id":17,"columns":["X1","Y"],"rows":[["-1","5.0"],["1",""]],"factors":["X1"],"responses":["Y"]}));
        assert!(!easy.drafts.contains_key(&(0, "Y".into())));
        assert_eq!(easy.drafts[&(1, "Y".into())], "bad input");
        assert!(!easy.can_analyze());
        assert_eq!(easy.stage, 3);
        easy.drafts.clear();
        assert!(easy.can_analyze());
    }

    #[test]
    fn failed_cell_commit_keeps_text_and_can_be_retried() {
        let mut easy = ready();
        let key = (0, "Y".into());
        easy.drafts.insert(key.clone(), "not a number".into());
        easy.commits.push_back(key.clone());
        assert!(easy.take_commit().is_some());
        assert!(easy.take_commit().is_none());
        easy.receive_failure("easy_doe_set_cell");
        assert_eq!(easy.drafts[&key], "not a number");
        easy.drafts.insert(key.clone(), "6".into());
        easy.commits.push_back(key);
        assert_eq!(easy.take_commit().unwrap()["value"], "6");
    }

    #[test]
    fn design_replies_preserve_newer_drafts_and_reject_stale_previews() {
        let mut easy = ready();
        easy.stage = 2;
        easy.analysis = Some(native!({"response":"Y"}));
        let key = (0, "X1".into());
        easy.drafts.insert(key.clone(), "0.25".into());
        easy.commits.push_back(key.clone());
        assert_eq!(easy.take_commit().unwrap()["op"], "easy_doe_set_design_cell");
        easy.drafts.insert(key.clone(), "0.5".into());
        easy.receive("easy_doe_set_design_cell", native!({"preview_id":16,
            "preview":{"preview_id":16,"columns":["X1"],"rows":[["99"]]}}));
        assert_eq!(easy.preview.as_ref().unwrap()["preview_id"], 17);
        assert!(easy.pending_commit.is_some());
        easy.receive("easy_doe_set_design_cell", native!({"preview_id":17,
            "preview":{"preview_id":17,"columns":["X1"],"rows":[["0.25"],["1"]]},
            "data":{"preview_id":17,"columns":["X1","Y"],"rows":[["0.25","5"],["1",""]],"factors":["X1"],"responses":["Y"]}}));
        assert_eq!(easy.stage, 2);
        assert_eq!(easy.drafts[&key], "0.5");
        assert!(easy.analysis.is_none());
        assert!(easy.next_request().is_none());
        easy.commits.push_back(key);
        assert_eq!(easy.take_commit().unwrap()["value"], "0.5");
    }

    #[test]
    fn default_definition_has_aligned_fields_and_visible_navigation() {
        crate::i18n::set_locale(crate::i18n::Locale::English);
        let ctx = egui::Context::default();
        crate::app::configure(&ctx);
        let mut easy = EasyDoe::default();
        easy.guided = false;
        let mut output = egui::FullOutput::default();
        let mut textures = egui::TexturesDelta::default();
        for frame in 0..3 {
            output = ctx.run(
                egui::RawInput {
                    screen_rect: Some(egui::Rect::from_min_size(
                        egui::Pos2::ZERO,
                        egui::vec2(1386.0, 1377.0),
                    )),
                    time: Some(frame as f64 / 60.0),
                    ..Default::default()
                },
                |ctx| {
                    egui::CentralPanel::default().show(ctx, |ui| {
                        easy.show(ui, false);
                    });
                },
            );
            textures.append(output.textures_delta.clone());
        }
        let text_rect = |label: &str| {
            output
                .shapes
                .iter()
                .find_map(|shape| {
                    if let egui::Shape::Text(text) = &shape.shape {
                        (text.galley.text() == label)
                            .then(|| text.galley.rect.translate(text.pos.to_vec2()))
                    } else {
                        None
                    }
                })
                .unwrap_or_else(|| panic!("Missing {label}"))
        };
        let response = text_rect("Y");
        let factor = text_rect("X1");
        assert!((response.left() - factor.left()).abs() < 3.0);
        assert!(response.bottom() < factor.top());
        assert!(text_rect("▶").bottom() < 1377.0);
        if let Some(folder) = std::env::var_os("QF_UI_EVIDENCE") {
            let folder = std::path::PathBuf::from(folder);
            std::fs::create_dir_all(&folder).unwrap();
            output.textures_delta = textures;
            crate::offscreen::render(
                &ctx,
                output,
                &mut Default::default(),
                &folder.join("easy-doe-definition.png"),
                1386,
                1377,
            )
            .unwrap();
        }
    }

    #[test]
    fn stale_data_reply_does_not_replace_current_design() {
        let mut easy = ready();
        easy.receive(
            "easy_doe_set_cell",
            native!({"preview_id":16,"columns":["Y"],"rows":[["99"]],"responses":["Y"]}),
        );
        assert_eq!(easy.data.as_ref().unwrap().preview_id, 17);
        assert_eq!(easy.response_count(), 0);
    }

    #[test]
    fn loaded_definitions_invalidate_results_and_preserve_all_response_fields() {
        let mut easy = ready();
        let response = native!({"name":"Output", "goal":"match_target", "lower":"1", "upper":"9",
            "importance":"2", "detection_lower":"0", "detection_upper":"10", "units":"kg"});
        easy.receive(
            "easy_doe_definition_load",
            native!({"part":"responses", "responses":[response]}),
        );
        assert_eq!(easy.responses[0].value(), response);
        assert_eq!(easy.stage, 0);
        assert!(easy.preview.is_none() && easy.data.is_none() && easy.specification.is_none());
        assert_eq!(easy.response_history.undo.last().unwrap()[0].name, "Y");
        assert_eq!(easy.factors[0].name, "X1");
    }

    #[test]
    fn loaded_design_restores_model_runs_and_measurements_without_regeneration() {
        let mut easy = ready();
        easy.drafts.insert((0, "Y".into()), "unsaved".into());
        easy.receive(
            "easy_doe_load_design",
            native!({
                "definition":{"model":"partial_interactions", "runs":8, "seed":91, "starts":2,
                    "responses":[{"name":"Y", "goal":"maximize"}],
                    "factors":[{"name":"X", "kind":"continuous", "low":10, "high":20,
                        "levels":[], "units":"C"}]},
                "specification":{"models":[{"key":"partial_interactions", "minimum_runs":4,
                    "recommended_runs":4, "parameters":2}]},
                "preview":{"preview_id":99, "columns":["X"], "rows":[["10"],["20"]]},
                "data":{"preview_id":99, "columns":["Y","X"], "rows":[["5","10"],["","20"]],
                    "responses":["Y"], "factors":["X"]}
            }),
        );
        assert_eq!(easy.stage, 3);
        assert_eq!(easy.model, "partial_interactions");
        assert_eq!((easy.runs, easy.seed, easy.starts), (8, 91, 2));
        assert_eq!(easy.settings["X"], "15");
        assert_eq!(easy.data.as_ref().unwrap().cell(0, "Y"), "5");
        assert_eq!(easy.preview.as_ref().unwrap()["preview_id"], 99);
        assert!(easy.drafts.is_empty() && easy.analysis.is_none());
    }
}
