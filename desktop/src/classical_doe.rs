//! Classical & Special Purpose DOE dialogs:
//! Screening Design, Response Surface Design, Mixture Design, Space Filling Design.
use crate::{i18n::t, native, payload::Value};
use eframe::egui;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ClassicalKind {
    FullFactorial,
    Screening,
    ResponseSurface,
    Mixture,
    SpaceFilling,
    Taguchi,
    Bibd,
    Choice,
    MaxDiff,
    ConstantStressAlt,
    Nonlinear,
    Msa,
    GoSsd,
    Alt,
    CoveringArray,
}

impl ClassicalKind {
    pub fn id(self) -> &'static str {
        match self {
            Self::FullFactorial => "full_factorial",
            Self::Screening => "screening",
            Self::ResponseSurface => "rsm",
            Self::Mixture => "mixture",
            Self::SpaceFilling => "space_filling",
            Self::Taguchi => "taguchi",
            Self::Bibd => "bibd",
            Self::Choice => "choice",
            Self::MaxDiff => "maxdiff",
            Self::ConstantStressAlt => "constant_stress_alt",
            Self::Nonlinear => "nonlinear",
            Self::Msa => "msa",
            Self::GoSsd => "go_ssd",
            Self::Alt => "alt",
            Self::CoveringArray => "covering_array",
        }
    }

    pub fn from_id(id: &str) -> Option<Self> {
        match id {
            "full_factorial" => Some(Self::FullFactorial),
            "screening" => Some(Self::Screening),
            "rsm" => Some(Self::ResponseSurface),
            "mixture" => Some(Self::Mixture),
            "space_filling" => Some(Self::SpaceFilling),
            "taguchi" => Some(Self::Taguchi),
            "bibd" => Some(Self::Bibd),
            "choice" => Some(Self::Choice),
            "maxdiff" => Some(Self::MaxDiff),
            "constant_stress_alt" => Some(Self::ConstantStressAlt),
            "nonlinear" => Some(Self::Nonlinear),
            "msa" => Some(Self::Msa),
            "go_ssd" => Some(Self::GoSsd),
            "alt" => Some(Self::Alt),
            "covering_array" => Some(Self::CoveringArray),
            _ => None,
        }
    }

    pub fn title(self) -> &'static str {
        match self {
            Self::FullFactorial => t("Full Factorial Design", "完全析因设计"),
            Self::Screening => t("Screening Design", "筛选设计"),
            Self::ResponseSurface => t("Response Surface Design", "响应曲面设计"),
            Self::Mixture => t("Mixture Design", "混料设计"),
            Self::SpaceFilling => t("Space Filling Design", "空间填充设计"),
            Self::Taguchi => t("Taguchi Arrays", "田口数组"),
            Self::Bibd => t("Balanced Incomplete Block Design", "平衡不完全区组设计"),
            Self::Choice => t("Choice Design", "选择设计"),
            Self::MaxDiff => t("MaxDiff Design", "MaxDiff 设计"),
            Self::ConstantStressAlt => t("Constant Stress ALT Design", "恒定应力 ALT 设计"),
            Self::Nonlinear => t("Nonlinear Design", "非线性设计"),
            Self::Msa => t("MSA Design", "MSA 设计"),
            Self::GoSsd => t("Group Orthogonal Supersaturated Design", "组正交超饱和设计"),
            Self::Alt => t("Accelerated Life Test Design", "加速寿命试验设计"),
            Self::CoveringArray => t("Covering Array", "覆盖阵列"),
        }
    }
}

pub struct ResponseRow {
    pub name: String,
    pub goal: String,
    pub lower: String,
    pub upper: String,
    pub importance: String,
    pub lower_detection: String,
    pub upper_detection: String,
    pub units: String,
}

pub struct FactorRow {
    pub name: String,
    pub low: String,
    pub high: String,
    pub categorical: bool,
    pub l1: String,
    pub l2: String,
    pub values: Vec<String>,
    pub units: String,
}

pub struct ClassicalDoeDialog {
    pub kind: ClassicalKind,
    pub factors: Vec<FactorRow>,
    pub responses: Vec<ResponseRow>,
    pub selected_response: Option<usize>,
    pub selected_factor: Option<usize>,
    pub add_n_factors: i32,
    pub add_n_responses: i32,
    pub ff_continued: bool,
    pub ff_replicates: i32,
    pub ff_center_points: i32,
    pub ff_include_order: bool,
    pub response_name: String,
    pub response_goal: String,
    pub run_order: String,
    pub seed: String,
    // Screening
    pub choices: Vec<(usize, String)>,
    pub choice_index: usize,
    // RSM
    pub rsm_type: String,
    pub axial: String,
    pub inscribe: bool,
    pub center_points: i32,
    // Mixture
    pub mixture_type: String,
    pub degree: i32,
    pub levels: i32,
    // Space filling
    pub sf_type: String,
    pub runs: i32,
    // Taguchi & BIBD
    pub taguchi_array: String,
    pub bibd_treatments: i32,
    pub bibd_block_size: i32,
    // Choice / MaxDiff / ALT / Nonlinear / MSA / GO-SSD
    pub n_sets: i32,
    pub profiles_per_set: i32,
    pub n_items: i32,
    pub total_units: i32,
    pub alt_allocation: String,
    pub nl_model: String,
    pub msa_parts: i32,
    pub msa_operators: i32,
    pub msa_replicates: i32,
    pub msa_nested: bool,
    pub go_group_size: i32,
    // Preview
    pub preview_columns: Vec<String>,
    pub preview_rows: Vec<Vec<String>>,
    pub preview_notes: String,
    pub pending: bool,
    pub error: String,
}

impl ClassicalDoeDialog {
    pub fn from_spec(spec: &Value) -> Option<Self> {
        let kind = ClassicalKind::from_id(spec["kind"].as_str()?)?;
        let mut dlg = Self::new(kind);
        if let Some(ro) = spec["run_order"].as_str() {
            if !ro.is_empty() {
                dlg.run_order = ro.to_owned();
            }
        }
        if let Some(seed) = spec["seed"].as_str() {
            dlg.seed = seed.to_owned();
        }
        if let Some(reps) = spec["replicates"].as_i64() {
            dlg.ff_replicates = reps.clamp(0, 20) as i32;
        }
        if let Some(cp) = spec["center_points"].as_i64() {
            dlg.ff_center_points = cp.clamp(0, 50) as i32;
            dlg.center_points = dlg.ff_center_points;
        }
        if let Some(inc) = spec["include_order"].as_bool() {
            dlg.ff_include_order = inc;
        }
        if let Some(arr) = spec["responses"].as_array() {
            let mut resps = Vec::new();
            for item in arr {
                let name = item["name"].as_str().unwrap_or("Y").to_owned();
                let goal = item["goal"].as_str().unwrap_or("Maximize").to_owned();
                let lower = item["lower"].as_str().unwrap_or(".").to_owned();
                let upper = item["upper"].as_str().unwrap_or(".").to_owned();
                let importance = item["importance"].as_str().unwrap_or(".").to_owned();
                let units = item["units"].as_str().unwrap_or("").to_owned();
                resps.push(ResponseRow {
                    name,
                    goal,
                    lower,
                    upper,
                    importance,
                    lower_detection: ".".into(),
                    upper_detection: ".".into(),
                    units,
                });
            }
            if !resps.is_empty() {
                dlg.response_name = resps[0].name.clone();
                dlg.response_goal = resps[0].goal.clone();
                dlg.responses = resps;
            }
        }
        if let Some(arr) = spec["factors"].as_array() {
            let mut facs = Vec::new();
            for item in arr {
                let name = item["name"].as_str().unwrap_or("X1").to_owned();
                let categorical = item["kind"].as_str().unwrap_or("continuous") == "categorical";
                let units = item["units"].as_str().unwrap_or("").to_owned();
                let values: Vec<String> = item["levels"]
                    .as_array()
                    .map(|lv| {
                        lv.iter()
                            .map(|v| {
                                v.as_str()
                                    .map(str::to_owned)
                                    .unwrap_or_else(|| v.to_string())
                            })
                            .collect()
                    })
                    .unwrap_or_default();
                let low = item["low"]
                    .as_str()
                    .map(str::to_owned)
                    .or_else(|| values.first().cloned())
                    .unwrap_or_else(|| "-1".into());
                let high = item["high"]
                    .as_str()
                    .map(str::to_owned)
                    .or_else(|| values.last().cloned())
                    .unwrap_or_else(|| "1".into());
                let l1 = values.first().cloned().unwrap_or_else(|| "L1".into());
                let l2 = values.get(1).cloned().unwrap_or_else(|| "L2".into());
                let values = if values.len() >= 2 {
                    values
                } else if categorical {
                    vec![l1.clone(), l2.clone()]
                } else {
                    vec![low.clone(), high.clone()]
                };
                facs.push(FactorRow {
                    name,
                    low,
                    high,
                    categorical,
                    l1,
                    l2,
                    values,
                    units,
                });
            }
            dlg.factors = facs;
        }
        if kind == ClassicalKind::FullFactorial && !dlg.factors.is_empty() {
            dlg.ff_continued = true;
        }
        Some(dlg)
    }

    pub fn new(kind: ClassicalKind) -> Self {
        let count = match kind {
            ClassicalKind::FullFactorial => 0,
            ClassicalKind::Screening => 4,
            ClassicalKind::ResponseSurface => 3,
            ClassicalKind::Mixture => 3,
            ClassicalKind::SpaceFilling => 3,
            ClassicalKind::Taguchi => 3,
            ClassicalKind::Bibd | ClassicalKind::MaxDiff | ClassicalKind::Msa => 0,
            ClassicalKind::Choice => 3,
            ClassicalKind::ConstantStressAlt | ClassicalKind::Alt => 1,
            ClassicalKind::Nonlinear => 1,
            ClassicalKind::GoSsd => 6,
            ClassicalKind::CoveringArray => 4,
        };
        let (lo, hi) = if kind == ClassicalKind::Mixture {
            ("0", "1")
        } else if matches!(kind, ClassicalKind::ConstantStressAlt | ClassicalKind::Alt) {
            ("50", "120")
        } else if kind == ClassicalKind::Nonlinear {
            ("0.5", "10")
        } else {
            ("-1", "1")
        };
        let factors = (1..=count)
            .map(|i| FactorRow {
                name: format!("X{i}"),
                low: lo.into(),
                high: hi.into(),
                categorical: false,
                l1: "L1".into(),
                l2: "L2".into(),
                values: vec![lo.into(), hi.into()],
                units: String::new(),
            })
            .collect();
        let responses = vec![ResponseRow {
            name: "Y".into(),
            goal: "Maximize".into(),
            lower: ".".into(),
            upper: ".".into(),
            importance: ".".into(),
            lower_detection: ".".into(),
            upper_detection: ".".into(),
            units: String::new(),
        }];
        Self {
            kind,
            factors,
            responses,
            selected_response: None,
            selected_factor: None,
            add_n_factors: 1,
            add_n_responses: 1,
            ff_continued: false,
            ff_replicates: 0,
            ff_center_points: 0,
            ff_include_order: false,
            response_name: "Y".into(),
            response_goal: "maximize".into(),
            run_order: "randomize".into(),
            seed: String::new(),
            choices: Vec::new(),
            choice_index: 1,
            rsm_type: "ccd".into(),
            axial: "rotatable".into(),
            inscribe: false,
            center_points: 3,
            mixture_type: "simplex_centroid".into(),
            degree: 3,
            levels: 3,
            sf_type: "latin_hypercube".into(),
            runs: 15,
            taguchi_array: "L8".into(),
            bibd_treatments: 4,
            bibd_block_size: 2,
            n_sets: 8,
            profiles_per_set: 2,
            n_items: 7,
            total_units: 30,
            alt_allocation: "compromise".into(),
            nl_model: "michaelis_menten".into(),
            msa_parts: 5,
            msa_operators: 3,
            msa_replicates: 2,
            msa_nested: false,
            go_group_size: 4,
            preview_columns: Vec::new(),
            preview_rows: Vec::new(),
            preview_notes: String::new(),
            pending: false,
            error: String::new(),
        }
    }

    pub fn choices_request(&self) -> Value {
        native!({"op": "classical_doe_choices", "k": self.factors.len() as i64})
    }

    pub fn receive_choices(&mut self, data: &Value) {
        self.pending = false;
        self.error.clear();
        self.choices = data["choices"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|c| {
                Some((
                    c["index"].as_u64()? as usize,
                    c["label"].as_str()?.to_owned(),
                ))
            })
            .collect();
        if !self.choices.iter().any(|(i, _)| *i == self.choice_index) {
            self.choice_index = self.choices.first().map_or(1, |(i, _)| *i);
        }
    }

    pub fn receive_preview(&mut self, data: &Value) {
        self.pending = false;
        self.error.clear();
        self.preview_notes = data["notes"].as_str().unwrap_or_default().into();
        self.preview_columns = data["columns"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str().map(str::to_owned))
            .collect();
        self.preview_rows = data["preview_rows"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|r| {
                r.as_array()
                    .into_iter()
                    .flatten()
                    .map(|c| c.as_str().unwrap_or_default().to_owned())
                    .collect()
            })
            .collect();
    }

    pub fn fail(&mut self, error: &str) {
        self.pending = false;
        self.error = error.into();
    }

    pub fn preview_request(&self) -> Value {
        let factors: Vec<Value> = self
            .factors
            .iter()
            .map(|f| {
                if self.kind == ClassicalKind::FullFactorial {
                    native!({
                        "name": f.name.clone(),
                        "kind": if f.categorical { "categorical" } else { "continuous" },
                        "levels": f.values.clone(),
                        "units": f.units.clone(),
                    })
                } else if f.categorical && self.kind == ClassicalKind::Screening {
                    native!({
                        "name": f.name.clone(),
                        "kind": "categorical",
                        "levels": [f.l1.clone(), f.l2.clone()],
                    })
                } else {
                    native!({
                        "name": f.name.clone(),
                        "kind": "continuous",
                        "low": f.low.clone(),
                        "high": f.high.clone(),
                    })
                }
            })
            .collect();
        let responses: Vec<Value> = if self.kind == ClassicalKind::FullFactorial {
            self.responses
                .iter()
                .map(|r| {
                    native!({
                        "name": r.name.clone(),
                        "goal": r.goal.clone(),
                        "lower": r.lower.clone(),
                        "upper": r.upper.clone(),
                        "importance": r.importance.clone(),
                        "units": r.units.clone(),
                    })
                })
                .collect()
        } else {
            vec![native!({
                "name": self.response_name.clone(),
                "goal": self.response_goal.clone(),
            })]
        };
        let mut req = native!({
            "op": "classical_doe_preview",
            "kind": self.kind.id(),
            "factors": Value::Array(factors),
            "responses": Value::Array(responses),
            "run_order": self.run_order.clone(),
            "seed": self.seed.clone(),
        });
        match self.kind {
            ClassicalKind::FullFactorial => {
                req["replicates"] = native!(self.ff_replicates as i64);
                req["center_points"] = native!(self.ff_center_points as i64);
                req["include_order"] = native!(self.ff_include_order);
            }
            ClassicalKind::Screening => {
                req["choice"] = native!(self.choice_index as i64);
            }
            ClassicalKind::ResponseSurface => {
                req["rsm_type"] = native!(self.rsm_type.clone());
                req["axial"] = native!(self.axial.clone());
                req["inscribe"] = native!(self.inscribe);
                req["center_points"] = native!(self.center_points as i64);
            }
            ClassicalKind::Mixture => {
                req["mixture_type"] = native!(self.mixture_type.clone());
                req["degree"] = native!(self.degree as i64);
                req["levels"] = native!(self.levels as i64);
            }
            ClassicalKind::SpaceFilling => {
                req["sf_type"] = native!(self.sf_type.clone());
                req["runs"] = native!(self.runs as i64);
            }
            ClassicalKind::Taguchi => {
                req["array"] = native!(self.taguchi_array.clone());
            }
            ClassicalKind::Bibd => {
                req["treatments"] = native!(self.bibd_treatments as i64);
                req["block_size"] = native!(self.bibd_block_size as i64);
            }
            ClassicalKind::Choice => {
                req["n_sets"] = native!(self.n_sets as i64);
                req["profiles_per_set"] = native!(self.profiles_per_set as i64);
            }
            ClassicalKind::MaxDiff => {
                req["n_items"] = native!(self.n_items as i64);
                req["set_size"] = native!(self.profiles_per_set.max(2) as i64);
                req["n_sets"] = native!(self.n_sets as i64);
            }
            ClassicalKind::ConstantStressAlt | ClassicalKind::Alt => {
                req["total_units"] = native!(self.total_units as i64);
                req["n_levels"] = native!(self.levels.clamp(2, 5) as i64);
                req["allocation"] = native!(self.alt_allocation.clone());
            }
            ClassicalKind::Nonlinear => {
                req["nl_model"] = native!(self.nl_model.clone());
                req["runs"] = native!(self.runs as i64);
            }
            ClassicalKind::Msa => {
                req["parts"] = native!(self.msa_parts as i64);
                req["operators"] = native!(self.msa_operators as i64);
                req["replicates"] = native!(self.msa_replicates as i64);
                req["nested"] = native!(self.msa_nested);
            }
            ClassicalKind::GoSsd => {
                req["group_size"] = native!(self.go_group_size as i64);
            }
            ClassicalKind::CoveringArray => {
                req["strength"] = native!(self.degree.clamp(2, 3) as i64);
                req["levels"] = native!(self.levels.clamp(2, 6) as i64);
            }
        }
        req
    }

    fn add_ff_factors(&mut self, categorical: bool, levels: usize) {
        let n = self.add_n_factors.clamp(1, 20) as usize;
        for _ in 0..n {
            let idx = self.factors.len() + 1;
            let values: Vec<String> = if categorical {
                (1..=levels).map(|k| format!("L{k}")).collect()
            } else if levels == 2 {
                vec!["-1".into(), "1".into()]
            } else {
                (0..levels)
                    .map(|k| {
                        let v = -1.0 + 2.0 * (k as f64) / ((levels - 1) as f64);
                        if (v - v.round()).abs() < 1e-9 {
                            format!("{}", v.round() as i64)
                        } else {
                            format!("{v:.3}")
                        }
                    })
                    .collect()
            };
            self.factors.push(FactorRow {
                name: format!("X{idx}"),
                low: values.first().cloned().unwrap_or_else(|| "-1".into()),
                high: values.last().cloned().unwrap_or_else(|| "1".into()),
                categorical,
                l1: values.first().cloned().unwrap_or_else(|| "L1".into()),
                l2: values.get(1).cloned().unwrap_or_else(|| "L2".into()),
                values,
                units: String::new(),
            });
        }
        self.ff_continued = false;
        self.preview_rows.clear();
        self.preview_notes.clear();
    }

    fn show_ff_contents(&mut self, ui: &mut egui::Ui, busy: bool) -> (Option<Value>, bool) {
        let mut close = false;
        let mut request = None;
        let panel_bottom = ui.max_rect().bottom();
        ui.add_enabled_ui(!self.pending && !busy, |ui| {
            egui::ScrollArea::vertical().id_salt("ff_main_scroll").show(ui, |ui| {
                ui.horizontal(|ui| {
                    let (r, _) = ui.allocate_exact_size(egui::vec2(14.0, 14.0), egui::Sense::hover());
                    let c = r.center();
                    ui.painter().add(egui::Shape::convex_polygon(
                        vec![c + egui::vec2(-5.0, -3.0), c + egui::vec2(5.0, -3.0), c + egui::vec2(0.0, 4.0)],
                        egui::Color32::from_rgb(190, 40, 40),
                        egui::Stroke::NONE,
                    ));
                    ui.heading(t("Full Factorial Design", "完全析因设计"));
                });
                ui.add_space(4.0);

                // 1. Responses section (matches reference Image #4 & #5 with resizable columns)
                egui::CollapsingHeader::new(egui::RichText::new(t("Responses", "响应")).strong())
                    .id_salt("ff_responses_hdr")
                    .default_open(true)
                    .show(ui, |ui| {
                        ui.horizontal(|ui| {
                            ui.menu_button(t("Add Response", "添加响应"), |ui| {
                                for (g, zh) in [
                                    ("Maximize", "最大化"),
                                    ("Match Target", "匹配目标值"),
                                    ("Minimize", "最小化"),
                                    ("None", "无"),
                                    ("Functional", "函数型"),
                                ] {
                                    if ui.button(t(g, zh)).clicked() {
                                        for _ in 0..self.add_n_responses.clamp(1, 20) {
                                            let idx = self.responses.len() + 1;
                                            self.responses.push(ResponseRow {
                                                name: format!("Y{idx}"),
                                                goal: g.into(),
                                                lower: ".".into(),
                                                upper: ".".into(),
                                                importance: ".".into(),
                                                lower_detection: ".".into(),
                                                upper_detection: ".".into(),
                                                units: String::new(),
                                            });
                                        }
                                        ui.close();
                                    }
                                }
                            });
                            let can_rm = self.responses.len() > 1 && self.selected_response.is_some();
                            if ui.add_enabled(can_rm, egui::Button::new(t("Remove", "删除"))).clicked() {
                                if let Some(i) = self.selected_response.take() {
                                    if i < self.responses.len() && self.responses.len() > 1 {
                                        self.responses.remove(i);
                                    }
                                }
                            }
                            ui.label(t("Add N Responses", "添加 N 个响应"));
                            let nr = ui.add(egui::DragValue::new(&mut self.add_n_responses).range(1..=20));
                            crate::text_menu::attach_int(&nr, &mut self.add_n_responses, 1, 20);
                        });
                        egui::Frame::group(ui.style())
                            .fill(egui::Color32::WHITE)
                            .show(ui, |ui| {
                                let tbl_h = (28.0 + self.responses.len() as f32 * 26.0).clamp(88.0, 220.0);
                                egui::ScrollArea::horizontal().id_salt("ff_resp_tbl_scroll").show(ui, |ui| {
                                    use egui_extras::{Column as TCol, TableBuilder};
                                    TableBuilder::new(ui)
                                        .id_salt("ff_resp_table_resizable")
                                        .striped(true)
                                        .resizable(true)
                                        .min_scrolled_height(tbl_h)
                                        .max_scroll_height(tbl_h)
                                        .cell_layout(egui::Layout::left_to_right(egui::Align::Center))
                                        .column(TCol::initial(150.0).at_least(80.0))
                                        .column(TCol::initial(115.0).at_least(85.0))
                                        .column(TCol::initial(85.0).at_least(55.0))
                                        .column(TCol::initial(85.0).at_least(55.0))
                                        .column(TCol::initial(80.0).at_least(55.0))
                                        .column(TCol::initial(135.0).at_least(70.0))
                                        .column(TCol::initial(135.0).at_least(70.0))
                                        .column(TCol::initial(80.0).at_least(50.0))
                                        .header(22.0, |mut h| {
                                            h.col(|ui| { ui.strong(t("Response Name", "响应名称")); });
                                            h.col(|ui| { ui.strong(t("Goal", "目标")); });
                                            h.col(|ui| { ui.strong(t("Lower Limit", "下限")); });
                                            h.col(|ui| { ui.strong(t("Upper Limit", "上限")); });
                                            h.col(|ui| { ui.strong(t("Importance", "重要性")); });
                                            h.col(|ui| { ui.strong(t("Lower Detection Limit", "检测下限")); });
                                            h.col(|ui| { ui.strong(t("Upper Detection Limit", "检测上限")); });
                                            h.col(|ui| { ui.strong(t("Units", "单位")); });
                                        })
                                        .body(|mut body| {
                                            for (i, r) in self.responses.iter_mut().enumerate() {
                                                let sel = self.selected_response == Some(i);
                                                body.row(24.0, |mut row| {
                                                    row.col(|ui| {
                                                        if ui.selectable_label(sel, "").clicked() {
                                                            self.selected_response = Some(i);
                                                        }
                                                        let r_name = ui.add(egui::TextEdit::singleline(&mut r.name).desired_width(ui.available_width().max(60.0)));
                                                        crate::text_menu::attach(&r_name, &mut r.name, true);
                                                        if r_name.gained_focus() {
                                                            self.selected_response = Some(i);
                                                        }
                                                    });
                                                    row.col(|ui| {
                                                        egui::ComboBox::from_id_salt(("ff_rgoal", i))
                                                            .width((ui.available_width() - 4.0).max(78.0))
                                                            .selected_text(&r.goal)
                                                            .show_ui(ui, |ui| {
                                                                for g in ["Maximize", "Match Target", "Minimize", "None", "Functional"] {
                                                                    ui.selectable_value(&mut r.goal, g.into(), g);
                                                                }
                                                            });
                                                    });
                                                    row.col(|ui| {
                                                        let re = ui.add(egui::TextEdit::singleline(&mut r.lower).desired_width(ui.available_width().max(40.0)));
                                                        crate::text_menu::attach(&re, &mut r.lower, true);
                                                    });
                                                    row.col(|ui| {
                                                        let re = ui.add(egui::TextEdit::singleline(&mut r.upper).desired_width(ui.available_width().max(40.0)));
                                                        crate::text_menu::attach(&re, &mut r.upper, true);
                                                    });
                                                    row.col(|ui| {
                                                        let re = ui.add(egui::TextEdit::singleline(&mut r.importance).desired_width(ui.available_width().max(40.0)));
                                                        crate::text_menu::attach(&re, &mut r.importance, true);
                                                    });
                                                    row.col(|ui| {
                                                        let re = ui.add(egui::TextEdit::singleline(&mut r.lower_detection).desired_width(ui.available_width().max(45.0)));
                                                        crate::text_menu::attach(&re, &mut r.lower_detection, true);
                                                    });
                                                    row.col(|ui| {
                                                        let re = ui.add(egui::TextEdit::singleline(&mut r.upper_detection).desired_width(ui.available_width().max(45.0)));
                                                        crate::text_menu::attach(&re, &mut r.upper_detection, true);
                                                    });
                                                    row.col(|ui| {
                                                        let re = ui.add(egui::TextEdit::singleline(&mut r.units).desired_width(ui.available_width().max(40.0)));
                                                        crate::text_menu::attach(&re, &mut r.units, true);
                                                    });
                                                });
                                            }
                                        });
                                });
                            });
                    });

                ui.add_space(6.0);

                // 2. Factors section (matches reference Image #4 & #5 with resizable columns)
                egui::CollapsingHeader::new(egui::RichText::new(t("Factors", "因子")).strong())
                    .id_salt("ff_factors_hdr")
                    .default_open(true)
                    .show(ui, |ui| {
                        ui.horizontal(|ui| {
                            ui.menu_button(t("Continuous", "连续"), |ui| {
                                for lv in [2usize, 3, 4, 5, 6] {
                                    let lbl = format!("{lv} {}", t("Level", "水平"));
                                    if ui.button(lbl).clicked() {
                                        self.add_ff_factors(false, lv);
                                        ui.close();
                                    }
                                }
                            });
                            ui.menu_button(t("Categorical", "分类"), |ui| {
                                for lv in [2usize, 3, 4, 5, 6] {
                                    let lbl = format!("{lv} {}", t("Level", "水平"));
                                    if ui.button(lbl).clicked() {
                                        self.add_ff_factors(true, lv);
                                        ui.close();
                                    }
                                }
                            });
                            if ui
                                .add_enabled(self.selected_factor.is_some(), egui::Button::new(t("Remove", "删除")))
                                .clicked()
                            {
                                if let Some(i) = self.selected_factor.take() {
                                    if i < self.factors.len() {
                                        self.factors.remove(i);
                                        self.ff_continued = false;
                                        self.preview_rows.clear();
                                    }
                                }
                            }
                            ui.label(t("Add N Factors", "添加 N 个因子"));
                            let dn = ui.add(egui::DragValue::new(&mut self.add_n_factors).range(1..=20));
                            crate::text_menu::attach_int(&dn, &mut self.add_n_factors, 1, 20);
                        });

                        egui::Frame::group(ui.style())
                            .fill(egui::Color32::WHITE)
                            .show(ui, |ui| {
                                let tbl_h = (28.0 + self.factors.len().max(2) as f32 * 26.0).clamp(108.0, 240.0);
                                egui::ScrollArea::horizontal().id_salt("ff_fac_tbl_scroll").show(ui, |ui| {
                                    use egui_extras::{Column as TCol, TableBuilder};
                                    TableBuilder::new(ui)
                                        .id_salt("ff_fac_table_resizable")
                                        .striped(true)
                                        .resizable(true)
                                        .min_scrolled_height(tbl_h)
                                        .max_scroll_height(tbl_h)
                                        .cell_layout(egui::Layout::left_to_right(egui::Align::Center))
                                        .column(TCol::initial(160.0).at_least(80.0))
                                        .column(TCol::initial(100.0).at_least(65.0))
                                        .column(TCol::initial(310.0).at_least(140.0))
                                        .column(TCol::initial(100.0).at_least(55.0))
                                        .header(22.0, |mut h| {
                                            h.col(|ui| { ui.strong(t("Name", "名称")); });
                                            h.col(|ui| { ui.strong(t("Role", "角色")); });
                                            h.col(|ui| { ui.strong(t("Values", "值")); });
                                            h.col(|ui| { ui.strong(t("Units", "单位")); });
                                        })
                                        .body(|mut body| {
                                            for (i, f) in self.factors.iter_mut().enumerate() {
                                                let sel = self.selected_factor == Some(i);
                                                body.row(24.0, |mut row| {
                                                    row.col(|ui| {
                                                        if ui.selectable_label(sel, "").clicked() {
                                                            self.selected_factor = Some(i);
                                                        }
                                                        let fn_resp = ui.add(egui::TextEdit::singleline(&mut f.name).desired_width(ui.available_width().max(60.0)));
                                                        crate::text_menu::attach(&fn_resp, &mut f.name, true);
                                                        if fn_resp.gained_focus() {
                                                            self.selected_factor = Some(i);
                                                        }
                                                    });
                                                    row.col(|ui| {
                                                        let prev_cat = f.categorical;
                                                        let role_txt = if f.categorical {
                                                            t("Categorical", "分类")
                                                        } else {
                                                            t("Continuous", "连续")
                                                        };
                                                        egui::ComboBox::from_id_salt(("ff_frole", i))
                                                            .width((ui.available_width() - 4.0).max(82.0))
                                                            .selected_text(role_txt)
                                                            .show_ui(ui, |ui| {
                                                                ui.selectable_value(
                                                                    &mut f.categorical,
                                                                    false,
                                                                    t("Continuous", "连续"),
                                                                );
                                                                ui.selectable_value(
                                                                    &mut f.categorical,
                                                                    true,
                                                                    t("Categorical", "分类"),
                                                                );
                                                            });
                                                        if f.categorical != prev_cat {
                                                            if !f.categorical {
                                                                let all_num = f
                                                                    .values
                                                                    .iter()
                                                                    .all(|s| s.trim().parse::<f64>().is_ok());
                                                                if !all_num {
                                                                    let lv = f.values.len().max(2);
                                                                    f.values = (0..lv)
                                                                        .map(|k| {
                                                                            let v = -1.0
                                                                                + 2.0 * (k as f64)
                                                                                    / ((lv - 1) as f64);
                                                                            if (v - v.round()).abs() < 1e-9 {
                                                                                format!("{}", v.round() as i64)
                                                                            } else {
                                                                                format!("{v:.3}")
                                                                            }
                                                                        })
                                                                        .collect();
                                                                }
                                                                f.low = f.values.first().cloned().unwrap_or_else(|| "-1".into());
                                                                f.high = f.values.last().cloned().unwrap_or_else(|| "1".into());
                                                            } else {
                                                                f.l1 = f.values.first().cloned().unwrap_or_else(|| "L1".into());
                                                                f.l2 = f.values.get(1).cloned().unwrap_or_else(|| "L2".into());
                                                            }
                                                            self.preview_rows.clear();
                                                            self.preview_notes.clear();
                                                        }
                                                    });
                                                    row.col(|ui| {
                                                        for val in &mut f.values {
                                                            let vr = ui.add(egui::TextEdit::singleline(val).desired_width(52.0));
                                                            crate::text_menu::attach(&vr, val, true);
                                                        }
                                                        if ui.small_button("+").on_hover_text(t("Add level", "添加水平")).clicked() {
                                                            let k = f.values.len() + 1;
                                                            f.values.push(if f.categorical {
                                                                format!("L{k}")
                                                            } else {
                                                                format!("{k}")
                                                            });
                                                        }
                                                        if f.values.len() > 2 && ui.small_button("-").on_hover_text(t("Remove level", "移除水平")).clicked() {
                                                            f.values.pop();
                                                        }
                                                    });
                                                    row.col(|ui| {
                                                        let ur = ui.add(egui::TextEdit::singleline(&mut f.units).desired_width(ui.available_width().max(45.0)));
                                                        crate::text_menu::attach(&ur, &mut f.units, true);
                                                    });
                                                });
                                            }
                                        });
                                });
                            });
                    });

                ui.add_space(8.0);

                // 3. Specify Factors / Continue card (matches Image #1)
                let base_runs: usize = if self.factors.is_empty() {
                    0
                } else {
                    self.factors.iter().fold(1usize, |acc, f| acc.saturating_mul(f.values.len().max(2)))
                };
                let has_cont = self.factors.iter().any(|f| !f.categorical);
                let cat_combos: usize = self
                    .factors
                    .iter()
                    .filter(|f| f.categorical)
                    .fold(1usize, |acc, f| acc.saturating_mul(f.values.len().max(2)));
                let center_runs = if has_cont {
                    (self.ff_center_points.max(0) as usize).saturating_mul(cat_combos)
                } else {
                    0
                };
                let total_runs = base_runs
                    .saturating_mul((self.ff_replicates.max(0) as usize) + 1)
                    .saturating_add(center_runs);

                if !self.ff_continued {
                    ui.strong(t("Specify Factors", "指定因子"));
                    egui::Frame::group(ui.style()).show(ui, |ui| {
                        ui.label(t(
                            "Add a Continuous or Categorical factor by clicking its button.\nClick a factor name or level to edit it.",
                            "点击上方“连续”或“分类”按钮添加因子。\n点击因子名称或水平值即可直接编辑。",
                        ));
                        if base_runs > 0 {
                            let dims: Vec<String> = self.factors.iter().map(|f| f.values.len().to_string()).collect();
                            ui.weak(format!(
                                "{}: {} = {} {}",
                                t("Full Factorial Size", "完全析因规模"),
                                dims.join(" × "),
                                base_runs,
                                t("runs", "次试验")
                            ));
                        }
                        ui.add_space(4.0);
                        ui.horizontal(|ui| {
                            if ui
                                .add_enabled(!self.factors.is_empty(), egui::Button::new(t("Continue", "继续")))
                                .clicked()
                            {
                                // Instant UI transition to Output Options (no backend stall)
                                self.ff_continued = true;
                                self.error.clear();
                            }
                            if ui.button(t("Close", "关闭")).clicked() {
                                close = true;
                            }
                        });
                    });
                } else {
                    // Step 2: Output Options & Preview + Make Table
                    egui::CollapsingHeader::new(egui::RichText::new(t("Output Options", "输出选项")).strong())
                        .id_salt("ff_output_opts")
                        .default_open(true)
                        .show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.label(t("Run Order:", "运行顺序:"));
                                egui::ComboBox::from_id_salt("ff_run_order")
                                    .width(155.0)
                                    .selected_text(&self.run_order)
                                    .show_ui(ui, |ui| {
                                        for (id, en, zh) in [
                                            ("randomize", "Randomize", "随机化"),
                                            ("sort_left_to_right", "Sort Left to Right", "从左到右排序"),
                                            ("sort_right_to_left", "Sort Right to Left", "从右到左排序"),
                                            ("keep_the_same", "Keep the Same", "保持不变"),
                                        ] {
                                            ui.selectable_value(&mut self.run_order, id.into(), t(en, zh));
                                        }
                                    });
                                ui.label(t("Number of Replicates:", "重复次数:"));
                                let rr = ui.add(egui::DragValue::new(&mut self.ff_replicates).range(0..=20));
                                crate::text_menu::attach_int(&rr, &mut self.ff_replicates, 0, 20);
                                ui.label(t("Center Points:", "中心点数:"));
                                let cr = ui.add(egui::DragValue::new(&mut self.ff_center_points).range(0..=50));
                                crate::text_menu::attach_int(&cr, &mut self.ff_center_points, 0, 50);
                            });
                            ui.horizontal(|ui| {
                                ui.checkbox(&mut self.ff_include_order, t("Include Run Order Column", "包含运行顺序列"));
                                ui.label(t("Random Seed:", "随机种子:"));
                                let sr = ui.add(egui::TextEdit::singleline(&mut self.seed).hint_text(t("optional", "可选")).desired_width(80.0));
                                crate::text_menu::attach(&sr, &mut self.seed, true);
                                ui.weak(format!("{}: {total_runs}", t("Total Runs", "总试验数")));
                            });
                            ui.add_space(4.0);
                            ui.horizontal(|ui| {
                                if ui
                                    .add_enabled(!self.factors.is_empty(), egui::Button::new(t("Make Table", "制表")))
                                    .clicked()
                                {
                                    self.pending = true;
                                    self.error.clear();
                                    let mut req = self.preview_request();
                                    req["op"] = native!("classical_doe_table");
                                    request = Some(req);
                                }
                                if ui
                                    .add_enabled(!self.factors.is_empty(), egui::Button::new(t("Preview Design", "预览设计")))
                                    .clicked()
                                {
                                    self.pending = true;
                                    self.error.clear();
                                    request = Some(self.preview_request());
                                }
                                if ui.button(t("Back", "返回")).clicked() {
                                    self.ff_continued = false;
                                }
                                if ui.button(t("Close", "关闭")).clicked() {
                                    close = true;
                                }
                                if self.pending {
                                    ui.spinner();
                                }
                            });
                        });
                }

                if !self.error.is_empty() {
                    ui.colored_label(egui::Color32::DARK_RED, &self.error);
                }
                if !self.preview_notes.is_empty() {
                    ui.separator();
                    ui.strong(&self.preview_notes);
                    let preview_h = (panel_bottom - ui.cursor().top() - 8.0).max(260.0);
                    egui::Frame::group(ui.style())
                        .fill(egui::Color32::WHITE)
                        .show(ui, |ui| {
                            egui::ScrollArea::both()
                                .auto_shrink([false, false])
                                .id_salt("ff_preview_grid")
                                .min_scrolled_height(preview_h)
                                .max_height(preview_h)
                                .show(ui, |ui| {
                                    egui::Grid::new("ff_preview_table")
                                        .striped(true)
                                        .spacing([10.0, 3.0])
                                        .show(ui, |ui| {
                                            for c in &self.preview_columns {
                                                ui.strong(c);
                                            }
                                            ui.end_row();
                                            for row in self.preview_rows.iter().take(200) {
                                                for cell in row {
                                                    ui.label(cell);
                                                }
                                                ui.end_row();
                                            }
                                        });
                                });
                        });
                }
            });
        });
        (request, !close)
    }

    pub fn show_ui(&mut self, ui: &mut egui::Ui, busy: bool) -> (Option<Value>, bool) {
        if self.kind == ClassicalKind::FullFactorial {
            return self.show_ff_contents(ui, busy);
        }
        let mut close = false;
        let mut request = None;
        self.show_generic_contents(ui, busy, &mut request, &mut close);
        (request, !close)
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut keep = true;
        let mut request = None;
        let title = if self.kind == ClassicalKind::FullFactorial {
            format!("DOE - {}", self.kind.title())
        } else {
            self.kind.title().to_string()
        };
        egui::Window::new(title)
            .id(egui::Id::new(("classical_doe_dialog", self.kind.id())))
            .open(&mut open)
            .default_size(if self.kind == ClassicalKind::FullFactorial { [820.0, 620.0] } else { [660.0, 560.0] })
            .resizable(true)
            .show(ctx, |ui| {
                let (r, k) = self.show_ui(ui, busy);
                request = r;
                keep = k;
            });
        (request, open && keep)
    }

    fn show_generic_contents(&mut self, ui: &mut egui::Ui, busy: bool, request: &mut Option<Value>, close: &mut bool) {
        ui.add_enabled_ui(!self.pending && !busy, |ui| {
                    ui.horizontal(|ui| {
                        ui.label(t("Response:", "响应:"));
                        ui.add(
                            egui::TextEdit::singleline(&mut self.response_name)
                                .desired_width(110.0),
                        );
                        egui::ComboBox::from_id_salt("cdoe_goal")
                            .width(120.0)
                            .selected_text(&self.response_goal)
                            .show_ui(ui, |ui| {
                                for g in ["maximize", "minimize", "match_target", "none"] {
                                    ui.selectable_value(&mut self.response_goal, g.into(), g);
                                }
                            });
                        ui.label(t("Seed:", "随机种子:"));
                        ui.add(
                            egui::TextEdit::singleline(&mut self.seed)
                                .hint_text(t("optional", "可选"))
                                .desired_width(70.0),
                        );
                    });

                    ui.separator();
                    ui.horizontal(|ui| {
                        ui.strong(t("Factors", "因子"));
                        if ui.small_button(t("+ Add Factor", "+ 添加因子")).clicked() {
                            let idx = self.factors.len() + 1;
                            let (lo, hi) = if self.kind == ClassicalKind::Mixture {
                                ("0", "1")
                            } else {
                                ("-1", "1")
                            };
                            self.factors.push(FactorRow {
                                name: format!("X{idx}"),
                                low: lo.into(),
                                high: hi.into(),
                                categorical: false,
                                l1: "L1".into(),
                                l2: "L2".into(),
                                values: vec![lo.into(), hi.into()],
                                units: String::new(),
                            });
                            if self.kind == ClassicalKind::Screening {
                                self.pending = true;
                                *request = Some(self.choices_request());
                            }
                        }
                        let min_k = if self.kind == ClassicalKind::Mixture {
                            3
                        } else {
                            2
                        };
                        if self.factors.len() > min_k
                            && ui.small_button(t("- Remove Last", "- 删除末尾")).clicked()
                        {
                            self.factors.pop();
                            if self.kind == ClassicalKind::Screening {
                                self.pending = true;
                                *request = Some(self.choices_request());
                            }
                        }
                    });
                    egui::ScrollArea::vertical()
                        .auto_shrink([false, true])
                        .id_salt("cdoe_factors")
                        .max_height(145.0)
                        .show(ui, |ui| {
                            egui::Grid::new("cdoe_factor_grid")
                                .num_columns(4)
                                .spacing([8.0, 4.0])
                                .show(ui, |ui| {
                                    ui.strong(t("Name", "名称"));
                                    ui.strong(t("Low / L1", "下限 / 水平1"));
                                    ui.strong(t("High / L2", "上限 / 水平2"));
                                    ui.strong(if self.kind == ClassicalKind::Screening {
                                        t("Type", "类型")
                                    } else {
                                        ""
                                    });
                                    ui.end_row();
                                    for f in &mut self.factors {
                                        ui.add(
                                            egui::TextEdit::singleline(&mut f.name)
                                                .desired_width(110.0),
                                        );
                                        if f.categorical && self.kind == ClassicalKind::Screening {
                                            ui.add(
                                                egui::TextEdit::singleline(&mut f.l1)
                                                    .desired_width(80.0),
                                            );
                                            ui.add(
                                                egui::TextEdit::singleline(&mut f.l2)
                                                    .desired_width(80.0),
                                            );
                                        } else {
                                            ui.add(
                                                egui::TextEdit::singleline(&mut f.low)
                                                    .desired_width(80.0),
                                            );
                                            ui.add(
                                                egui::TextEdit::singleline(&mut f.high)
                                                    .desired_width(80.0),
                                            );
                                        }
                                        if self.kind == ClassicalKind::Screening {
                                            ui.checkbox(
                                                &mut f.categorical,
                                                t("2-Level Cat", "二水平分类"),
                                            );
                                        } else {
                                            ui.label("");
                                        }
                                        ui.end_row();
                                    }
                                });
                        });

                    ui.separator();
                    ui.strong(t("Design Specification", "设计选项"));
                    match self.kind {
                        ClassicalKind::FullFactorial => {}
                        ClassicalKind::Screening => {
                            ui.horizontal(|ui| {
                                ui.label(t("Design Choice:", "筛选方案:"));
                                let sel_lbl = self
                                    .choices
                                    .iter()
                                    .find(|(i, _)| *i == self.choice_index)
                                    .map(|(_, l)| l.as_str())
                                    .unwrap_or("Choice 1");
                                egui::ComboBox::from_id_salt("cdoe_screen_choice")
                                    .width(260.0)
                                    .selected_text(sel_lbl)
                                    .show_ui(ui, |ui| {
                                        for (idx, lbl) in &self.choices {
                                            ui.selectable_value(&mut self.choice_index, *idx, lbl);
                                        }
                                    });
                            });
                        }
                        ClassicalKind::ResponseSurface => {
                            ui.horizontal(|ui| {
                                ui.label(t("Type:", "类型:"));
                                ui.radio_value(&mut self.rsm_type, "ccd".into(), "CCD");
                                ui.radio_value(
                                    &mut self.rsm_type,
                                    "box_behnken".into(),
                                    "Box-Behnken",
                                );
                                ui.label(t("Center Points:", "中心点数:"));
                                ui.add(egui::DragValue::new(&mut self.center_points).range(0..=50));
                            });
                            if self.rsm_type == "ccd" {
                                ui.horizontal(|ui| {
                                    ui.label(t("Axial:", "星号点:"));
                                    egui::ComboBox::from_id_salt("cdoe_axial")
                                        .width(150.0)
                                        .selected_text(&self.axial)
                                        .show_ui(ui, |ui| {
                                            for a in [
                                                "rotatable",
                                                "orthogonal",
                                                "on_face",
                                                "uniform_precision",
                                            ] {
                                                ui.selectable_value(&mut self.axial, a.into(), a);
                                            }
                                        });
                                    ui.checkbox(&mut self.inscribe, t("Inscribed", "内接"));
                                });
                            }
                        }
                        ClassicalKind::Mixture => {
                            ui.horizontal(|ui| {
                                ui.label(t("Mixture Type:", "混料类型:"));
                                egui::ComboBox::from_id_salt("cdoe_mix_type")
                                    .width(170.0)
                                    .selected_text(&self.mixture_type)
                                    .show_ui(ui, |ui| {
                                        for m in [
                                            "simplex_centroid",
                                            "simplex_lattice",
                                            "extreme_vertices",
                                        ] {
                                            ui.selectable_value(
                                                &mut self.mixture_type,
                                                m.into(),
                                                m,
                                            );
                                        }
                                    });
                                if self.mixture_type == "simplex_lattice" {
                                    ui.label(t("Levels:", "水平数:"));
                                    ui.add(egui::DragValue::new(&mut self.levels).range(2..=20));
                                } else {
                                    ui.label(t("Degree:", "次数:"));
                                    ui.add(egui::DragValue::new(&mut self.degree).range(1..=10));
                                }
                            });
                        }
                        ClassicalKind::SpaceFilling => {
                            ui.horizontal(|ui| {
                                ui.label(t("Method:", "方法:"));
                                egui::ComboBox::from_id_salt("cdoe_sf_type")
                                    .width(180.0)
                                    .selected_text(&self.sf_type)
                                    .show_ui(ui, |ui| {
                                        for m in [
                                            "latin_hypercube",
                                            "sphere_packing",
                                            "uniform",
                                            "fast_flexible_filling",
                                        ] {
                                            ui.selectable_value(&mut self.sf_type, m.into(), m);
                                        }
                                    });
                                ui.label(t("Runs:", "试验次数:"));
                                ui.add(egui::DragValue::new(&mut self.runs).range(2..=2000));
                            });
                        }
                        ClassicalKind::Taguchi => {
                            ui.horizontal(|ui| {
                                ui.label(t("Orthogonal Array:", "正交表:"));
                                egui::ComboBox::from_id_salt("cdoe_taguchi_arr")
                                    .width(120.0)
                                    .selected_text(&self.taguchi_array)
                                    .show_ui(ui, |ui| {
                                        for a in ["L4", "L8", "L9", "L12", "L16", "L27"] {
                                            ui.selectable_value(
                                                &mut self.taguchi_array,
                                                a.into(),
                                                a,
                                            );
                                        }
                                    });
                            });
                        }
                        ClassicalKind::Bibd => {
                            ui.horizontal(|ui| {
                                ui.label(t("Treatments (t):", "处理数 (t):"));
                                ui.add(
                                    egui::DragValue::new(&mut self.bibd_treatments).range(3..=20),
                                );
                                ui.label(t("Block Size (k):", "区组大小 (k):"));
                                let max_k = (self.bibd_treatments - 1).max(2);
                                self.bibd_block_size = self.bibd_block_size.clamp(2, max_k);
                                ui.add(
                                    egui::DragValue::new(&mut self.bibd_block_size)
                                        .range(2..=max_k),
                                );
                            });
                        }
                        ClassicalKind::Choice => {
                            ui.horizontal(|ui| {
                                ui.label(t("Choice Sets:", "选择集数:"));
                                ui.add(egui::DragValue::new(&mut self.n_sets).range(2..=100));
                                ui.label(t("Profiles / Set:", "每集方案数:"));
                                ui.add(egui::DragValue::new(&mut self.profiles_per_set).range(2..=6));
                            });
                        }
                        ClassicalKind::MaxDiff => {
                            ui.horizontal(|ui| {
                                ui.label(t("Items:", "条目数:"));
                                ui.add(egui::DragValue::new(&mut self.n_items).range(3..=40));
                                ui.label(t("Set Size:", "每组条目:"));
                                let max_s = (self.n_items - 1).max(2);
                                self.profiles_per_set = self.profiles_per_set.clamp(2, max_s);
                                ui.add(egui::DragValue::new(&mut self.profiles_per_set).range(2..=max_s));
                                ui.label(t("Choice Sets:", "任务集数:"));
                                ui.add(egui::DragValue::new(&mut self.n_sets).range(2..=100));
                            });
                        }
                        ClassicalKind::ConstantStressAlt | ClassicalKind::Alt => {
                            ui.horizontal(|ui| {
                                ui.label(t("Total Units:", "总样本量:"));
                                ui.add(egui::DragValue::new(&mut self.total_units).range(6..=10000));
                                ui.label(t("Stress Levels:", "应力水平数:"));
                                self.levels = self.levels.clamp(2, 5);
                                ui.add(egui::DragValue::new(&mut self.levels).range(2..=5));
                                ui.radio_value(&mut self.alt_allocation, "compromise".into(), t("4:2:1 Compromise", "4:2:1 折衷分配"));
                                ui.radio_value(&mut self.alt_allocation, "equal".into(), t("Equal", "均匀分配"));
                            });
                        }
                        ClassicalKind::Nonlinear => {
                            ui.horizontal(|ui| {
                                ui.label(t("Model:", "模型:"));
                                egui::ComboBox::from_id_salt("cdoe_nl_model")
                                    .width(160.0)
                                    .selected_text(&self.nl_model)
                                    .show_ui(ui, |ui| {
                                        for m in ["michaelis_menten", "logistic", "exponential"] {
                                            ui.selectable_value(&mut self.nl_model, m.into(), m);
                                        }
                                    });
                                ui.label(t("Runs:", "试验次数:"));
                                ui.add(egui::DragValue::new(&mut self.runs).range(4..=500));
                            });
                        }
                        ClassicalKind::Msa => {
                            ui.horizontal(|ui| {
                                ui.label(t("Parts:", "零件数:"));
                                ui.add(egui::DragValue::new(&mut self.msa_parts).range(2..=100));
                                ui.label(t("Operators:", "操作员数:"));
                                ui.add(egui::DragValue::new(&mut self.msa_operators).range(1..=30));
                                ui.label(t("Replicates:", "重复次数:"));
                                ui.add(egui::DragValue::new(&mut self.msa_replicates).range(1..=20));
                                ui.checkbox(&mut self.msa_nested, t("Nested", "嵌套"));
                            });
                        }
                        ClassicalKind::GoSsd => {
                            ui.horizontal(|ui| {
                                ui.label(t("Group Size:", "每组因子数:"));
                                ui.add(egui::DragValue::new(&mut self.go_group_size).range(2..=4));
                            });
                        }
                        ClassicalKind::CoveringArray => {
                            ui.horizontal(|ui| {
                                ui.label(t("Strength (t):", "覆盖强度 (t):"));
                                self.degree = self.degree.clamp(2, 3);
                                ui.add(egui::DragValue::new(&mut self.degree).range(2..=3));
                                ui.label(t("Levels / Factor:", "每因子水平数:"));
                                self.levels = self.levels.clamp(2, 6);
                                ui.add(egui::DragValue::new(&mut self.levels).range(2..=6));
                            });
                        }
                    }

                    ui.add_space(4.0);
                    ui.horizontal(|ui| {
                        if ui.button(t("Make Design", "生成设计预览")).clicked() {
                            self.pending = true;
                            self.error.clear();
                            *request = Some(self.preview_request());
                        }
                        if ui
                            .add_enabled(
                                !self.preview_rows.is_empty(),
                                egui::Button::new(t("Make Table", "制表")),
                            )
                            .clicked()
                        {
                            self.pending = true;
                            self.error.clear();
                            *request = Some(native!({"op": "classical_doe_table"}));
                        }
                        if ui.button(t("Close", "关闭")).clicked() {
                            *close = true;
                        }
                    });

                    if !self.error.is_empty() {
                        ui.colored_label(egui::Color32::DARK_RED, &self.error);
                    }
                    if !self.preview_notes.is_empty() {
                        ui.separator();
                        ui.strong(&self.preview_notes);
                        egui::ScrollArea::both()
                            .auto_shrink([false, true])
                            .id_salt("cdoe_preview_grid")
                            .max_height(220.0)
                            .show(ui, |ui| {
                                egui::Grid::new("cdoe_preview_table")
                                    .striped(true)
                                    .spacing([10.0, 3.0])
                                    .show(ui, |ui| {
                                        for c in &self.preview_columns {
                                            ui.strong(c);
                                        }
                                        ui.end_row();
                                        for row in self.preview_rows.iter().take(60) {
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
