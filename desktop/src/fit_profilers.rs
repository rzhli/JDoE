//! Interactive Multi-Response Prediction Profiler, Desirability Optimizer, and
//! Contour Profiler (with shaded infeasible regions / white feasible Design Space
//! and isometric mini Surface Plots), matching `depth filtration.mp4` (05:55–08:55).
use crate::{i18n::t, native, payload::Value};
use eframe::egui::{self, Color32, Pos2, Rect, Stroke, Ui, pos2, vec2};
use std::collections::BTreeMap;

const PALETTE: [Color32; 8] = [
    Color32::from_rgb(214, 58, 72),   // red
    Color32::from_rgb(40, 118, 210),  // blue
    Color32::from_rgb(42, 158, 86),   // green
    Color32::from_rgb(198, 124, 24),  // orange
    Color32::from_rgb(142, 68, 173),  // purple
    Color32::from_rgb(22, 152, 166),  // teal
    Color32::from_rgb(184, 82, 136),  // magenta
    Color32::from_rgb(104, 112, 54),  // olive
];

#[derive(Clone)]
pub struct ProfilerFactor {
    pub name: String,
    pub continuous: bool,
    pub low: f64,
    pub high: f64,
    pub bound_low: f64,
    pub bound_high: f64,
    pub current: f64,
    pub current_level: String,
    pub levels: Vec<String>,
    pub locked: bool,
    pub show: bool,
}

#[derive(Clone)]
pub struct ProfilerResponse {
    pub name: String,
    pub units: String,
    pub current_y: f64,
    pub se: f64,
    pub ci_low: f64,
    pub ci_high: f64,
    pub goal: String,
    pub lower: f64,
    pub middle: f64,
    pub upper: f64,
    pub importance: f64,
    pub desirability: f64,
    pub show: bool,
    // Contour Profiler settings
    pub contour_level: String,
    pub lo_limit: String,
    pub hi_limit: String,
    pub show_contour: bool,
}

#[derive(Clone)]
pub struct ProfileCurve {
    pub ys: Vec<f64>,
    pub ci_low: Vec<f64>,
    pub ci_high: Vec<f64>,
}

#[derive(Clone, Default)]
pub struct ContourData {
    pub available: bool,
    pub x_factor: String,
    pub y_factor: String,
    pub nx: usize,
    pub ny: usize,
    pub xs: Vec<f64>,
    pub ys: Vec<f64>,
    pub grids: Vec<Vec<f64>>,
}

#[derive(Clone)]
pub struct LinearConstraint {
    pub coeffs: BTreeMap<String, String>,
    pub rhs: String,
}

#[derive(Clone)]
pub struct RememberedSetting {
    pub label: String,
    pub overall: f64,
    pub factor_vals: Vec<(String, String)>,
    pub response_vals: Vec<(String, f64)>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum OptTab {
    Responses,
    Factors,
    Options,
}

pub struct FitProfilersState {
    pub generation: u64,
    pub show_profiler: bool,
    pub show_contour: bool,
    pub show_surfaces: bool,
    pub show_optimization: bool,
    pub loaded: bool,
    pub pending: bool,
    pub error: String,
    pub factors: Vec<ProfilerFactor>,
    pub responses: Vec<ProfilerResponse>,
    pub curves: Vec<Vec<ProfileCurve>>,
    pub contour: ContourData,
    pub overall_desirability: f64,
    pub feasible: bool,
    pub constraints: Vec<LinearConstraint>,
    pub remembered: Vec<RememberedSetting>,
    pub trips: String,
    pub max_iter: String,
    pub tol: String,
    opt_tab: OptTab,
}

impl Default for FitProfilersState {
    fn default() -> Self {
        Self {
            generation: 0,
            show_profiler: false,
            show_contour: false,
            show_surfaces: false,
            show_optimization: false,
            loaded: false,
            pending: false,
            error: String::new(),
            factors: Vec::new(),
            responses: Vec::new(),
            curves: Vec::new(),
            contour: ContourData::default(),
            overall_desirability: 0.0,
            feasible: true,
            constraints: Vec::new(),
            remembered: Vec::new(),
            trips: "20".into(),
            max_iter: "250".into(),
            tol: "0.00001".into(),
            opt_tab: OptTab::Responses,
        }
    }
}

impl FitProfilersState {
    pub fn reset_for_new_report(&mut self, generation: u64) {
        self.generation = generation;
        self.loaded = false;
        self.pending = false;
        self.error.clear();
        self.factors.clear();
        self.responses.clear();
        self.curves.clear();
        self.contour = ContourData::default();
        self.remembered.clear();
    }

    pub fn build_profile_request(&self) -> Value {
        let mut cur = BTreeMap::new();
        for f in &self.factors {
            if f.continuous {
                cur.insert(f.name.clone(), Value::Float(f.current));
            } else {
                cur.insert(f.name.clone(), Value::String(f.current_level.clone()));
            }
        }
        let rlims: Vec<Value> = self
            .responses
            .iter()
            .map(|r| {
                native!({
                    "goal": r.goal.clone(),
                    "lower": r.lower,
                    "middle": r.middle,
                    "upper": r.upper,
                    "importance": r.importance,
                })
            })
            .collect();
        native!({
            "op": "fit_model_profile",
            "table_generation": self.generation,
            "current_x": Value::Object(cur),
            "x_factor": self.contour.x_factor.clone(),
            "y_factor": self.contour.y_factor.clone(),
            "response_limits": Value::Array(rlims),
        })
    }

    pub fn build_optimize_request(&self) -> Value {
        let mut req = self.build_profile_request();
        req["op"] = Value::String("fit_model_optimize".into());
        let mut bounds_map = BTreeMap::new();
        let mut locked = Vec::new();
        for f in &self.factors {
            if f.continuous {
                bounds_map.insert(
                    f.name.clone(),
                    Value::Array(vec![Value::Float(f.bound_low), Value::Float(f.bound_high)]),
                );
            }
            if f.locked {
                locked.push(Value::String(f.name.clone()));
            }
        }
        req["bounds"] = Value::Object(bounds_map);
        req["locked"] = Value::Array(locked);
        let cons: Vec<Value> = self
            .constraints
            .iter()
            .filter_map(|c| {
                let rhs = c.rhs.trim().parse::<f64>().ok()?;
                let mut cmap = BTreeMap::new();
                for (k, v) in &c.coeffs {
                    if let Ok(a) = v.trim().parse::<f64>() {
                        if a != 0.0 {
                            cmap.insert(k.clone(), Value::Float(a));
                        }
                    }
                }
                if cmap.is_empty() {
                    None
                } else {
                    Some(native!({"coeffs": Value::Object(cmap), "rhs": rhs}))
                }
            })
            .collect();
        req["linear_constraints"] = Value::Array(cons);
        req["trips"] = native!(self.trips.trim().parse::<u64>().unwrap_or(20).clamp(1, 200));
        req["max_iter"] = native!(self.max_iter.trim().parse::<u64>().unwrap_or(250).clamp(10, 5000));
        req["tol"] = native!(self.tol.trim().parse::<f64>().unwrap_or(1e-5).clamp(1e-9, 1e-1));
        req
    }

    pub fn receive(&mut self, data: &Value) {
        self.pending = false;
        self.error.clear();
        self.overall_desirability = data["overall_desirability"].as_f64().unwrap_or(0.0);
        self.feasible = data["feasible"].as_bool().unwrap_or(true);

        let old_factors = self.factors.clone();
        let old_responses = self.responses.clone();

        self.factors = data["factors"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|f| {
                let name = f["name"].as_str().unwrap_or("").to_string();
                let prev = old_factors.iter().find(|o| o.name == name);
                let low = f["low"].as_f64().unwrap_or(0.0);
                let high = f["high"].as_f64().unwrap_or(1.0);
                let continuous = f["continuous"].as_bool().unwrap_or(true);
                let current = f["current"].as_f64().unwrap_or((low + high) * 0.5);
                let current_level = f["current"].as_str().unwrap_or("").to_string();
                let levels = f["levels"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect();
                ProfilerFactor {
                    name,
                    continuous,
                    low,
                    high,
                    bound_low: prev.map_or(low, |p| p.bound_low),
                    bound_high: prev.map_or(high, |p| p.bound_high),
                    current,
                    current_level,
                    levels,
                    locked: prev.is_some_and(|p| p.locked),
                    show: prev.map_or(true, |p| p.show),
                }
            })
            .collect();

        self.responses = data["responses"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|r| {
                let name = r["name"].as_str().unwrap_or("").to_string();
                let prev = old_responses.iter().find(|o| o.name == name);
                let current_y = r["current_y"].as_f64().unwrap_or(0.0);
                let lower = r["lower"].as_f64().unwrap_or(0.0);
                let middle = r["middle"].as_f64().unwrap_or(0.5);
                let upper = r["upper"].as_f64().unwrap_or(1.0);
                ProfilerResponse {
                    name,
                    units: r["units"].as_str().unwrap_or("").to_string(),
                    current_y,
                    se: r["se"].as_f64().unwrap_or(0.0),
                    ci_low: r["ci_low"].as_f64().unwrap_or(current_y),
                    ci_high: r["ci_high"].as_f64().unwrap_or(current_y),
                    goal: r["goal"].as_str().unwrap_or("maximize").to_string(),
                    lower,
                    middle,
                    upper,
                    importance: r["importance"].as_f64().unwrap_or(1.0),
                    desirability: r["desirability"].as_f64().unwrap_or(0.5),
                    show: prev.map_or(true, |p| p.show),
                    contour_level: prev
                        .map(|p| p.contour_level.clone())
                        .unwrap_or_else(|| format!("{:.4}", middle)),
                    lo_limit: prev.map(|p| p.lo_limit.clone()).unwrap_or_default(),
                    hi_limit: prev.map(|p| p.hi_limit.clone()).unwrap_or_default(),
                    show_contour: prev.map_or(true, |p| p.show_contour),
                }
            })
            .collect();

        let to_f64s = |v: &Value| -> Vec<f64> {
            v.as_array()
                .into_iter()
                .flatten()
                .filter_map(|x| x.as_f64())
                .collect()
        };
        self.curves = data["curves"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|row| {
                row.as_array()
                    .into_iter()
                    .flatten()
                    .map(|c| ProfileCurve {
                        ys: to_f64s(&c["ys"]),
                        ci_low: to_f64s(&c["ci_low"]),
                        ci_high: to_f64s(&c["ci_high"]),
                    })
                    .collect()
            })
            .collect();

        let c = &data["contour"];
        self.contour = if c["available"] == true {
            ContourData {
                available: true,
                x_factor: c["x_factor"].as_str().unwrap_or("").to_string(),
                y_factor: c["y_factor"].as_str().unwrap_or("").to_string(),
                nx: c["nx"].as_u64().unwrap_or(0) as usize,
                ny: c["ny"].as_u64().unwrap_or(0) as usize,
                xs: to_f64s(&c["xs"]),
                ys: to_f64s(&c["ys"]),
                grids: c["grids"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(to_f64s)
                    .collect(),
            }
        } else {
            ContourData::default()
        };
        self.loaded = true;
    }

    pub fn remember_current(&mut self, label: String) {
        let fvals = self
            .factors
            .iter()
            .map(|f| {
                (
                    f.name.clone(),
                    if f.continuous {
                        format!("{:.4}", f.current)
                    } else {
                        f.current_level.clone()
                    },
                )
            })
            .collect();
        let rvals = self
            .responses
            .iter()
            .map(|r| (r.name.clone(), r.current_y))
            .collect();
        self.remembered.push(RememberedSetting {
            label,
            overall: self.overall_desirability,
            factor_vals: fvals,
            response_vals: rvals,
        });
    }

    pub fn show(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut req = None;
        ui.horizontal(|ui| {
            let p_btn = ui.selectable_label(self.show_profiler, t("Prediction Profiler", "预测刻画器"));
            if p_btn.clicked() {
                self.show_profiler = !self.show_profiler;
                if self.show_profiler && !self.loaded && !self.pending {
                    self.pending = true;
                    req = Some(self.build_profile_request());
                }
            }
            let c_btn = ui.selectable_label(self.show_contour, t("Contour Profiler", "等高线刻画器"));
            if c_btn.clicked() {
                self.show_contour = !self.show_contour;
                if self.show_contour && !self.loaded && !self.pending {
                    self.pending = true;
                    req = Some(self.build_profile_request());
                }
            }
            if (self.show_profiler || self.show_contour) && self.loaded {
                if ui.selectable_label(self.show_optimization, t("Optimization", "优化")).clicked() {
                    self.show_optimization = !self.show_optimization;
                }
                if ui
                    .add_enabled(!busy && !self.pending, egui::Button::new(t("Maximize Desirability", "最大化意愿")))
                    .clicked()
                {
                    self.pending = true;
                    req = Some(self.build_optimize_request());
                }
            }
        });
        if !self.error.is_empty() {
            ui.colored_label(Color32::DARK_RED, &self.error);
        }
        if !self.loaded {
            if self.show_profiler || self.show_contour {
                ui.weak(t("Evaluating interactive profiler...", "正在计算交互式刻画器..."));
            }
            return req;
        }

        if self.show_profiler {
            if let Some(r) = self.show_prediction_profiler(ui, busy) {
                req = Some(r);
            }
        }
        if self.show_optimization {
            if let Some(r) = self.show_optimization_panel(ui, busy) {
                req = Some(r);
            }
        }
        if self.show_contour {
            if let Some(r) = self.show_contour_profiler(ui, busy) {
                req = Some(r);
            }
        }
        req
    }

    fn show_prediction_profiler(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut req = None;
        let mut changed = false;
        egui::CollapsingHeader::new(t("Prediction Profiler", "预测刻画器"))
            .id_salt("sls_prediction_profiler")
            .default_open(true)
            .show(ui, |ui| {
                ui.horizontal(|ui| {
                    ui.strong(format!(
                        "{}: {:.4}{}",
                        t("Overall Desirability", "综合意愿"),
                        self.overall_desirability,
                        if self.feasible { "" } else { " (constraint violated)" }
                    ));
                    if ui.add_enabled(!busy, egui::Button::new(t("Remember Settings", "记住设置"))).clicked() {
                        let n = self.remembered.len() + 1;
                        self.remember_current(format!("Setting {n}"));
                    }
                    if ui.add_enabled(!busy, egui::Button::new(t("Reset Factors", "重置因子"))).clicked() {
                        for f in &mut self.factors {
                            if f.continuous {
                                f.current = (f.low + f.high) * 0.5;
                            } else if let Some(first) = f.levels.first() {
                                f.current_level = first.clone();
                            }
                        }
                        changed = true;
                    }
                });

                let vis_f: Vec<usize> = self
                    .factors
                    .iter()
                    .enumerate()
                    .filter(|(_, f)| f.show)
                    .map(|(i, _)| i)
                    .collect();
                let vis_r: Vec<usize> = self
                    .responses
                    .iter()
                    .enumerate()
                    .filter(|(_, r)| r.show)
                    .map(|(i, _)| i)
                    .collect();

                egui::ScrollArea::horizontal().id_salt("prof_grid_scroll").show(ui, |ui| {
                    egui::Grid::new("sls_prof_grid").spacing([6.0, 4.0]).show(ui, |ui| {
                        for &ri in &vis_r {
                            let resp = &self.responses[ri];
                            ui.vertical(|ui| {
                                ui.set_width(132.0);
                                let lbl = if resp.units.is_empty() {
                                    resp.name.clone()
                                } else {
                                    format!("{} ({})", resp.name, resp.units)
                                };
                                ui.strong(lbl);
                                ui.colored_label(
                                    Color32::from_rgb(190, 40, 60),
                                    format!("{:.4} (d={:.2})", resp.current_y, resp.desirability),
                                );
                                ui.small(format!("[{:.3}, {:.3}] ±{:.3}", resp.ci_low, resp.ci_high, resp.se));
                            });
                            for &fi in &vis_f {
                                let factor = &mut self.factors[fi];
                                let curve = self.curves.get(ri).and_then(|row| row.get(fi));
                                let (rect, resp_cell) =
                                    ui.allocate_exact_size(vec2(142.0, 74.0), egui::Sense::click_and_drag());
                                let p = ui.painter();
                                p.rect_filled(rect, 0.0, Color32::WHITE);
                                p.rect_stroke(rect, 0.0, Stroke::new(0.8_f32, Color32::GRAY), egui::StrokeKind::Inside);

                                if let Some(cv) = curve {
                                    if !cv.ys.is_empty() {
                                        let mut ylo = cv.ci_low.iter().chain(cv.ys.iter()).copied().fold(f64::INFINITY, f64::min);
                                        let mut yhi = cv.ci_high.iter().chain(cv.ys.iter()).copied().fold(f64::NEG_INFINITY, f64::max);
                                        if (yhi - ylo).abs() < 1e-9 {
                                            ylo -= 1.0;
                                            yhi += 1.0;
                                        }
                                        let pad = (yhi - ylo) * 0.12;
                                        ylo -= pad;
                                        yhi += pad;
                                        let to_pt = |t: f64, y: f64| -> Pos2 {
                                            let px = rect.left() + 4.0 + (t as f32).clamp(0.0, 1.0) * (rect.width() - 8.0);
                                            let py = rect.bottom() - 4.0 - (((y - ylo) / (yhi - ylo)) as f32).clamp(0.0, 1.0) * (rect.height() - 8.0);
                                            pos2(px, py)
                                        };
                                        let n = cv.ys.len();
                                        let ts: Vec<f64> = if n <= 1 {
                                            vec![0.5]
                                        } else {
                                            (0..n).map(|k| k as f64 / (n - 1) as f64).collect()
                                        };
                                        // 95% CI dashed blue curves
                                        if cv.ci_low.len() == n && cv.ci_high.len() == n && n >= 2 {
                                            let lo_pts: Vec<Pos2> = (0..n).map(|k| to_pt(ts[k], cv.ci_low[k])).collect();
                                            let hi_pts: Vec<Pos2> = (0..n).map(|k| to_pt(ts[k], cv.ci_high[k])).collect();
                                            p.add(egui::Shape::line(lo_pts, Stroke::new(0.8_f32, Color32::from_rgb(90, 140, 220))));
                                            p.add(egui::Shape::line(hi_pts, Stroke::new(0.8_f32, Color32::from_rgb(90, 140, 220))));
                                        }
                                        // Main predicted curve
                                        if n >= 2 {
                                            let pts: Vec<Pos2> = (0..n).map(|k| to_pt(ts[k], cv.ys[k])).collect();
                                            p.add(egui::Shape::line(pts, Stroke::new(1.6_f32, Color32::from_rgb(30, 30, 40))));
                                        }
                                        // Current X vertical red line
                                        let cur_t = if factor.continuous && factor.high > factor.low {
                                            ((factor.current - factor.low) / (factor.high - factor.low)).clamp(0.0, 1.0)
                                        } else if !factor.levels.is_empty() {
                                            let idx = factor.levels.iter().position(|l| l == &factor.current_level).unwrap_or(0);
                                            if factor.levels.len() <= 1 { 0.5 } else { idx as f64 / (factor.levels.len() - 1) as f64 }
                                        } else {
                                            0.5
                                        };
                                        let vx = rect.left() + 4.0 + (cur_t as f32) * (rect.width() - 8.0);
                                        p.line_segment([pos2(vx, rect.top()), pos2(vx, rect.bottom())], Stroke::new(1.1_f32, Color32::from_rgb(200, 45, 55)));
                                        // Current Y horizontal red line
                                        let hy = to_pt(cur_t, self.responses[ri].current_y).y;
                                        p.line_segment([pos2(rect.left(), hy), pos2(rect.right(), hy)], Stroke::new(0.8_f32, Color32::from_rgba_unmultiplied(200, 45, 55, 130)));
                                    }
                                }

                                if (resp_cell.clicked() || resp_cell.drag_stopped()) && !busy {
                                    if let Some(pointer) = resp_cell.interact_pointer_pos() {
                                        let t = ((pointer.x - rect.left() - 4.0) / (rect.width() - 8.0)).clamp(0.0, 1.0) as f64;
                                        if factor.continuous {
                                            factor.current = factor.low + t * (factor.high - factor.low);
                                        } else if !factor.levels.is_empty() {
                                            let idx = ((t * (factor.levels.len() - 1) as f64).round() as usize)
                                                .min(factor.levels.len() - 1);
                                            factor.current_level = factor.levels[idx].clone();
                                        }
                                        changed = true;
                                    }
                                }
                            }
                            ui.end_row();
                        }

                        // Factor footer controls (live numeric input or level selector)
                        ui.strong(t("Factor", "因子"));
                        for &fi in &vis_f {
                            let f = &mut self.factors[fi];
                            ui.vertical(|ui| {
                                ui.set_width(142.0);
                                ui.small(&f.name);
                                if f.continuous {
                                    let r = ui.add(
                                        egui::DragValue::new(&mut f.current)
                                            .range(f.low..=f.high)
                                            .speed((f.high - f.low) / 200.0)
                                            .max_decimals(4),
                                    );
                                    if r.changed() {
                                        changed = true;
                                    }
                                } else {
                                    egui::ComboBox::from_id_salt(("prof_lvl", fi))
                                        .width(130.0)
                                        .selected_text(&f.current_level)
                                        .show_ui(ui, |ui| {
                                            for lv in &f.levels {
                                                if ui.selectable_label(&f.current_level == lv, lv).clicked() {
                                                    f.current_level = lv.clone();
                                                    changed = true;
                                                }
                                            }
                                        });
                                }
                            });
                        }
                        ui.end_row();
                    });
                });

                if !self.remembered.is_empty() {
                    ui.separator();
                    ui.strong(t("Remembered Settings", "记住的设置"));
                    egui::Grid::new("sls_remembered_grid").striped(true).show(ui, |ui| {
                        ui.strong(t("Setting", "设置"));
                        ui.strong(t("Desirability", "意愿"));
                        for f in &self.factors {
                            ui.strong(&f.name);
                        }
                        for r in &self.responses {
                            ui.strong(&r.name);
                        }
                        ui.end_row();
                        for rem in &self.remembered {
                            ui.label(&rem.label);
                            ui.label(format!("{:.4}", rem.overall));
                            for (_, v) in &rem.factor_vals {
                                ui.label(v);
                            }
                            for (_, rv) in &rem.response_vals {
                                ui.label(format!("{rv:.3}"));
                            }
                            ui.end_row();
                        }
                    });
                }
            });
        if changed && !busy {
            self.pending = true;
            req = Some(self.build_profile_request());
        }
        req
    }

    fn show_optimization_panel(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut req = None;
        egui::CollapsingHeader::new(t("Optimization", "优化"))
            .id_salt("sls_optimization_panel")
            .default_open(true)
            .show(ui, |ui| {
                ui.horizontal_top(|ui| {
                    ui.vertical(|ui| {
                        ui.set_width(148.0);
                        if ui.add_enabled(!busy, egui::Button::new(t("Maximize Desirability", "最大化意愿"))).clicked() {
                            self.pending = true;
                            req = Some(self.build_optimize_request());
                        }
                        if ui.add_enabled(!busy, egui::Button::new(t("Maximize & Remember", "最大化并记住"))).clicked() {
                            let n = self.remembered.len() + 1;
                            self.remember_current(format!("Opt {n}"));
                            self.pending = true;
                            req = Some(self.build_optimize_request());
                        }
                        if ui.button(t("Remember Settings", "记住设置")).clicked() {
                            let n = self.remembered.len() + 1;
                            self.remember_current(format!("Setting {n}"));
                        }
                    });
                    ui.separator();
                    ui.vertical(|ui| {
                        ui.horizontal(|ui| {
                            ui.selectable_value(&mut self.opt_tab, OptTab::Responses, t("Responses", "响应"));
                            ui.selectable_value(&mut self.opt_tab, OptTab::Factors, t("Factors", "因子"));
                            ui.selectable_value(&mut self.opt_tab, OptTab::Options, t("Maximization Options", "最大化选项"));
                        });
                        ui.separator();
                        match self.opt_tab {
                            OptTab::Responses => {
                                egui::Grid::new("opt_resp_grid").striped(true).show(ui, |ui| {
                                    ui.strong(t("Response", "响应"));
                                    ui.strong(t("Goal", "目标"));
                                    ui.strong(t("Low", "下限"));
                                    ui.strong(t("Target", "目标值"));
                                    ui.strong(t("High", "上限"));
                                    ui.strong(t("Importance", "重要性"));
                                    ui.strong(t("Show", "显示"));
                                    ui.end_row();
                                    for (i, r) in self.responses.iter_mut().enumerate() {
                                        ui.label(&r.name);
                                        egui::ComboBox::from_id_salt(("opt_goal", i))
                                            .width(105.0)
                                            .selected_text(&r.goal)
                                            .show_ui(ui, |ui| {
                                                for g in ["maximize", "minimize", "match_target", "none"] {
                                                    ui.selectable_value(&mut r.goal, g.into(), g);
                                                }
                                            });
                                        ui.add(egui::DragValue::new(&mut r.lower).max_decimals(4));
                                        ui.add(egui::DragValue::new(&mut r.middle).max_decimals(4));
                                        ui.add(egui::DragValue::new(&mut r.upper).max_decimals(4));
                                        ui.add(egui::DragValue::new(&mut r.importance).range(0.0..=100.0).max_decimals(3));
                                        ui.checkbox(&mut r.show, "");
                                        ui.end_row();
                                    }
                                });
                            }
                            OptTab::Factors => {
                                egui::Grid::new("opt_fac_grid").striped(true).show(ui, |ui| {
                                    ui.strong(t("Factor", "因子"));
                                    ui.strong(t("Current", "当前"));
                                    ui.strong(t("Lower", "下限"));
                                    ui.strong(t("Upper", "上限"));
                                    ui.strong(t("Lock", "锁定"));
                                    ui.strong(t("Show", "显示"));
                                    ui.end_row();
                                    for f in &mut self.factors {
                                        ui.label(&f.name);
                                        if f.continuous {
                                            ui.add(egui::DragValue::new(&mut f.current).max_decimals(4));
                                            ui.add(egui::DragValue::new(&mut f.bound_low).max_decimals(4));
                                            ui.add(egui::DragValue::new(&mut f.bound_high).max_decimals(4));
                                        } else {
                                            ui.label(&f.current_level);
                                            ui.label("-");
                                            ui.label("-");
                                        }
                                        ui.checkbox(&mut f.locked, "");
                                        ui.checkbox(&mut f.show, "");
                                        ui.end_row();
                                    }
                                });
                                ui.add_space(4.0);
                                ui.horizontal(|ui| {
                                    ui.strong(t("Linear Constraints (∑ a_i X_i ≤ rhs)", "线性约束 (∑ a_i X_i ≤ 右端值)"));
                                    if ui.small_button(t("+ Add Constraint", "+ 添加线性约束")).clicked() {
                                        let mut coeffs = BTreeMap::new();
                                        for f in &self.factors {
                                            if f.continuous {
                                                coeffs.insert(f.name.clone(), "0".into());
                                            }
                                        }
                                        self.constraints.push(LinearConstraint { coeffs, rhs: "0".into() });
                                    }
                                });
                                let mut rm = None;
                                for (ci, con) in self.constraints.iter_mut().enumerate() {
                                    ui.horizontal_wrapped(|ui| {
                                        for f in &self.factors {
                                            if !f.continuous { continue; }
                                            let entry = con.coeffs.entry(f.name.clone()).or_insert_with(|| "0".into());
                                            ui.add(egui::TextEdit::singleline(entry).desired_width(44.0));
                                            ui.small(format!("× {} +", f.name));
                                        }
                                        ui.label("≤");
                                        ui.add(egui::TextEdit::singleline(&mut con.rhs).desired_width(56.0));
                                        if ui.small_button("×").clicked() {
                                            rm = Some(ci);
                                        }
                                    });
                                }
                                if let Some(ci) = rm {
                                    self.constraints.remove(ci);
                                }
                            }
                            OptTab::Options => {
                                egui::Grid::new("opt_opts_grid").show(ui, |ui| {
                                    ui.label(t("Trips (multi-start):", "往返次数 (Trips):"));
                                    ui.add(egui::TextEdit::singleline(&mut self.trips).desired_width(80.0));
                                    ui.end_row();
                                    ui.label(t("Max Iterations:", "最多迭代次数:"));
                                    ui.add(egui::TextEdit::singleline(&mut self.max_iter).desired_width(80.0));
                                    ui.end_row();
                                    ui.label(t("Convergence Tolerance:", "收敛容差:"));
                                    ui.add(egui::TextEdit::singleline(&mut self.tol).desired_width(80.0));
                                    ui.end_row();
                                });
                            }
                        }
                    });
                });
            });
        req
    }

    fn show_contour_profiler(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut req = None;
        let mut axis_or_x_changed = false;
        egui::CollapsingHeader::new(t("Contour Profiler", "等高线刻画器"))
            .id_salt("sls_contour_profiler")
            .default_open(true)
            .show(ui, |ui| {
                if !self.contour.available {
                    ui.weak(t(
                        "Contour Profiler requires at least two continuous factors.",
                        "等高线刻画器至少需要两个连续因子。",
                    ));
                    return;
                }
                ui.horizontal(|ui| {
                    ui.checkbox(&mut self.show_surfaces, t("Surface Plots", "曲面图"));
                    if ui.button(t("Clear Limits", "清除上下限")).clicked() {
                        for r in &mut self.responses {
                            r.lo_limit.clear();
                            r.hi_limit.clear();
                        }
                    }
                });

                // Top: Factor X/Y selector + Current X table
                ui.horizontal_top(|ui| {
                    egui::Grid::new("cp_factors_grid").striped(true).show(ui, |ui| {
                        ui.strong("X");
                        ui.strong("Y");
                        ui.strong(t("Factor", "因子"));
                        ui.strong(t("Current X", "当前 X"));
                        ui.end_row();
                        for f in &mut self.factors {
                            if f.continuous {
                                if ui.radio(self.contour.x_factor == f.name, "").clicked()
                                    && self.contour.y_factor != f.name
                                {
                                    self.contour.x_factor = f.name.clone();
                                    axis_or_x_changed = true;
                                }
                                if ui.radio(self.contour.y_factor == f.name, "").clicked()
                                    && self.contour.x_factor != f.name
                                {
                                    self.contour.y_factor = f.name.clone();
                                    axis_or_x_changed = true;
                                }
                                ui.label(&f.name);
                                if ui
                                    .add(
                                        egui::DragValue::new(&mut f.current)
                                            .range(f.low..=f.high)
                                            .speed((f.high - f.low) / 200.0)
                                            .max_decimals(4),
                                    )
                                    .changed()
                                {
                                    axis_or_x_changed = true;
                                }
                            } else {
                                ui.label("");
                                ui.label("");
                                ui.label(&f.name);
                                ui.label(&f.current_level);
                            }
                            ui.end_row();
                        }
                    });

                    ui.add_space(16.0);

                    // Response Contour / Lo Limit / Hi Limit table
                    egui::Grid::new("cp_resp_grid").striped(true).show(ui, |ui| {
                        ui.strong(t("Response", "响应"));
                        ui.strong(t("Contour", "等高线"));
                        ui.strong(t("Current Y", "当前 Y"));
                        ui.strong(t("Lo Limit", "下限"));
                        ui.strong(t("Hi Limit", "上限"));
                        ui.end_row();
                        for (ri, r) in self.responses.iter_mut().enumerate() {
                            let col = PALETTE[ri % PALETTE.len()];
                            ui.horizontal(|ui| {
                                ui.checkbox(&mut r.show_contour, "");
                                ui.colored_label(col, format!("■ {}", r.name));
                            });
                            ui.add(egui::TextEdit::singleline(&mut r.contour_level).desired_width(64.0));
                            ui.label(format!("{:.4}", r.current_y));
                            ui.add(egui::TextEdit::singleline(&mut r.lo_limit).desired_width(64.0));
                            ui.add(egui::TextEdit::singleline(&mut r.hi_limit).desired_width(64.0));
                            ui.end_row();
                        }
                    });
                });

                ui.add_space(8.0);

                // Interactive 2D Design Space Canvas + optional inline Surface Plots
                ui.horizontal_top(|ui| {
                    let canvas_size = vec2(360.0, 320.0);
                    let (outer, _) = ui.allocate_exact_size(canvas_size, egui::Sense::hover());
                    let plot_rect = Rect::from_min_max(
                        outer.min + vec2(52.0, 12.0),
                        outer.max - vec2(12.0, 34.0),
                    );
                    let interact = ui.interact(plot_rect, ui.id().with("cp_canvas"), egui::Sense::click_and_drag());
                    let p = ui.painter();
                    p.rect_filled(plot_rect, 0.0, Color32::WHITE);

                    let nx = self.contour.nx;
                    let ny = self.contour.ny;
                    if nx >= 2 && ny >= 2 && self.contour.xs.len() == nx && self.contour.ys.len() == ny {
                        let cw = plot_rect.width() / (nx - 1) as f32;
                        let ch = plot_rect.height() / (ny - 1) as f32;
                        // 1) Shade infeasible regions (Lo Limit / Hi Limit) so white = feasible Design Space!
                        for (ri, r) in self.responses.iter().enumerate() {
                            if !r.show_contour { continue; }
                            let lo = r.lo_limit.trim().parse::<f64>().ok();
                            let hi = r.hi_limit.trim().parse::<f64>().ok();
                            if lo.is_none() && hi.is_none() { continue; }
                            let Some(grid) = self.contour.grids.get(ri) else { continue; };
                            let col = PALETTE[ri % PALETTE.len()];
                            let wash = Color32::from_rgba_unmultiplied(col.r(), col.g(), col.b(), 44);
                            for iy in 0..(ny - 1) {
                                for ix in 0..(nx - 1) {
                                    let v = 0.25 * (grid[iy * nx + ix]
                                        + grid[iy * nx + ix + 1]
                                        + grid[(iy + 1) * nx + ix]
                                        + grid[(iy + 1) * nx + ix + 1]);
                                    let bad = lo.is_some_and(|l| v < l) || hi.is_some_and(|h| v > h);
                                    if bad {
                                        let cell = Rect::from_min_size(
                                            pos2(plot_rect.left() + ix as f32 * cw, plot_rect.bottom() - (iy + 1) as f32 * ch),
                                            vec2(cw + 0.5, ch + 0.5),
                                        );
                                        p.rect_filled(cell, 0.0, wash);
                                    }
                                }
                            }
                        }

                        // 2) Marching-squares iso-contour lines for each active response
                        for (ri, r) in self.responses.iter().enumerate() {
                            if !r.show_contour { continue; }
                            let Some(grid) = self.contour.grids.get(ri) else { continue; };
                            let col = PALETTE[ri % PALETTE.len()];
                            if let Ok(lv) = r.contour_level.trim().parse::<f64>() {
                                draw_iso_contour(p, plot_rect, grid, nx, ny, lv, Stroke::new(1.6_f32, col));
                            }
                            if let Ok(lo) = r.lo_limit.trim().parse::<f64>() {
                                draw_iso_contour(p, plot_rect, grid, nx, ny, lo, Stroke::new(1.1_f32, col));
                            }
                            if let Ok(hi) = r.hi_limit.trim().parse::<f64>() {
                                draw_iso_contour(p, plot_rect, grid, nx, ny, hi, Stroke::new(1.1_f32, col));
                            }
                        }

                        // 3) Current X/Y crosshair
                        let x0 = self.contour.xs[0];
                        let x1 = self.contour.xs[nx - 1];
                        let y0 = self.contour.ys[0];
                        let y1 = self.contour.ys[ny - 1];
                        let cur_x = self.factors.iter().find(|f| f.name == self.contour.x_factor).map_or((x0 + x1) * 0.5, |f| f.current);
                        let cur_y = self.factors.iter().find(|f| f.name == self.contour.y_factor).map_or((y0 + y1) * 0.5, |f| f.current);
                        let tx = if x1 > x0 { ((cur_x - x0) / (x1 - x0)).clamp(0.0, 1.0) as f32 } else { 0.5 };
                        let ty = if y1 > y0 { ((cur_y - y0) / (y1 - y0)).clamp(0.0, 1.0) as f32 } else { 0.5 };
                        let cx = plot_rect.left() + tx * plot_rect.width();
                        let cy = plot_rect.bottom() - ty * plot_rect.height();
                        p.line_segment([pos2(cx, plot_rect.top()), pos2(cx, plot_rect.bottom())], Stroke::new(1.0_f32, Color32::from_gray(90)));
                        p.line_segment([pos2(plot_rect.left(), cy), pos2(plot_rect.right(), cy)], Stroke::new(1.0_f32, Color32::from_gray(90)));

                        // Axis labels & min/max ticks
                        let font = egui::FontId::proportional(11.0);
                        p.text(pos2(plot_rect.center().x, outer.bottom() - 8.0), egui::Align2::CENTER_CENTER, &self.contour.x_factor, font.clone(), Color32::BLACK);
                        p.text(pos2(plot_rect.left(), plot_rect.bottom() + 10.0), egui::Align2::LEFT_CENTER, format!("{x0:.3}"), font.clone(), Color32::DARK_GRAY);
                        p.text(pos2(plot_rect.right(), plot_rect.bottom() + 10.0), egui::Align2::RIGHT_CENTER, format!("{x1:.3}"), font.clone(), Color32::DARK_GRAY);
                        p.text(pos2(plot_rect.left() - 4.0, plot_rect.bottom()), egui::Align2::RIGHT_CENTER, format!("{y0:.3}"), font.clone(), Color32::DARK_GRAY);
                        p.text(pos2(plot_rect.left() - 4.0, plot_rect.top()), egui::Align2::RIGHT_CENTER, format!("{y1:.3}"), font.clone(), Color32::DARK_GRAY);
                        p.text(pos2(outer.left() + 4.0, plot_rect.center().y), egui::Align2::LEFT_CENTER, &self.contour.y_factor, font, Color32::BLACK);

                        if (interact.clicked() || interact.drag_stopped()) && !busy {
                            if let Some(pos) = interact.interact_pointer_pos() {
                                let ntx = ((pos.x - plot_rect.left()) / plot_rect.width()).clamp(0.0, 1.0) as f64;
                                let nty = ((plot_rect.bottom() - pos.y) / plot_rect.height()).clamp(0.0, 1.0) as f64;
                                for f in &mut self.factors {
                                    if f.name == self.contour.x_factor {
                                        f.current = x0 + ntx * (x1 - x0);
                                    } else if f.name == self.contour.y_factor {
                                        f.current = y0 + nty * (y1 - y0);
                                    }
                                }
                                axis_or_x_changed = true;
                            }
                        }
                    }
                    p.rect_stroke(plot_rect, 0.0, Stroke::new(1.0_f32, Color32::DARK_GRAY), egui::StrokeKind::Inside);

                    // Optional inline multi-response Surface Plot grid (07:00–07:15)
                    if self.show_surfaces && nx >= 2 && ny >= 2 {
                        ui.add_space(12.0);
                        ui.vertical(|ui| {
                            ui.strong(t("Response Surface Plots", "响应曲面图"));
                            egui::Grid::new("cp_surface_grid").spacing([6.0, 6.0]).show(ui, |ui| {
                                for (ri, r) in self.responses.iter().enumerate() {
                                    if let Some(grid) = self.contour.grids.get(ri) {
                                        ui.vertical(|ui| {
                                            ui.small(&r.name);
                                            let (srect, _) = ui.allocate_exact_size(vec2(126.0, 96.0), egui::Sense::hover());
                                            draw_mini_surface(ui.painter(), srect, grid, nx, ny, PALETTE[ri % PALETTE.len()]);
                                        });
                                        if (ri + 1) % 3 == 0 {
                                            ui.end_row();
                                        }
                                    }
                                }
                            });
                        });
                    }
                });
            });

        if axis_or_x_changed && !busy {
            self.pending = true;
            req = Some(self.build_profile_request());
        }
        req
    }
}

/// Marching-squares contour segment extractor for one iso-level on an `nx × ny` grid.
fn draw_iso_contour(p: &egui::Painter, rect: Rect, grid: &[f64], nx: usize, ny: usize, level: f64, stroke: Stroke) {
    let to_screen = |fx: f64, fy: f64| -> Pos2 {
        let px = rect.left() + (fx / (nx - 1) as f64) as f32 * rect.width();
        let py = rect.bottom() - (fy / (ny - 1) as f64) as f32 * rect.height();
        pos2(px, py)
    };
    let interp = |a: f64, b: f64| -> f64 {
        let d = b - a;
        if d.abs() < 1e-12 { 0.5 } else { ((level - a) / d).clamp(0.0, 1.0) }
    };
    for iy in 0..(ny - 1) {
        for ix in 0..(nx - 1) {
            let v00 = grid[iy * nx + ix];
            let v10 = grid[iy * nx + ix + 1];
            let v11 = grid[(iy + 1) * nx + ix + 1];
            let v01 = grid[(iy + 1) * nx + ix];
            let mut pts = Vec::with_capacity(4);
            if (v00 < level) != (v10 < level) {
                pts.push(to_screen(ix as f64 + interp(v00, v10), iy as f64));
            }
            if (v10 < level) != (v11 < level) {
                pts.push(to_screen((ix + 1) as f64, iy as f64 + interp(v10, v11)));
            }
            if (v11 < level) != (v01 < level) {
                pts.push(to_screen(ix as f64 + 1.0 - interp(v11, v01), (iy + 1) as f64));
            }
            if (v01 < level) != (v00 < level) {
                pts.push(to_screen(ix as f64, iy as f64 + 1.0 - interp(v01, v00)));
            }
            if pts.len() >= 2 {
                p.line_segment([pts[0], pts[1]], stroke);
            }
            if pts.len() == 4 {
                p.line_segment([pts[2], pts[3]], stroke);
            }
        }
    }
}

/// Isometric wireframe surface projection for inline multi-response Surface Plots.
fn draw_mini_surface(p: &egui::Painter, rect: Rect, grid: &[f64], nx: usize, ny: usize, accent: Color32) {
    p.rect_filled(rect, 0.0, Color32::from_gray(250));
    p.rect_stroke(rect, 0.0, Stroke::new(0.7_f32, Color32::LIGHT_GRAY), egui::StrokeKind::Inside);
    let zlo = grid.iter().copied().fold(f64::INFINITY, f64::min);
    let zhi = grid.iter().copied().fold(f64::NEG_INFINITY, f64::max);
    let span = (zhi - zlo).max(1e-9);
    let step = ((nx.min(ny) - 1) / 8).max(1);
    let project = |ix: usize, iy: usize| -> Pos2 {
        let u = ix as f32 / (nx - 1) as f32;
        let v = iy as f32 / (ny - 1) as f32;
        let z = ((grid[iy * nx + ix] - zlo) / span) as f32;
        let sx = rect.center().x + (u - v) * rect.width() * 0.40;
        let sy = rect.bottom() - 10.0 - (u + v) * rect.height() * 0.24 - z * rect.height() * 0.38;
        pos2(sx, sy)
    };
    let stroke = Stroke::new(0.9_f32, accent);
    for iy in (0..ny).step_by(step) {
        let pts: Vec<Pos2> = (0..nx).step_by(step).map(|ix| project(ix, iy)).collect();
        if pts.len() >= 2 {
            p.add(egui::Shape::line(pts, stroke));
        }
    }
    for ix in (0..nx).step_by(step) {
        let pts: Vec<Pos2> = (0..ny).step_by(step).map(|iy| project(ix, iy)).collect();
        if pts.len() >= 2 {
            p.add(egui::Shape::line(pts, stroke));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profiler_state_builds_valid_optimize_request() {
        let mut st = FitProfilersState::default();
        st.generation = 3;
        st.factors.push(ProfilerFactor {
            name: "Feed Flux".into(),
            continuous: true,
            low: 100.0,
            high: 200.0,
            bound_low: 110.0,
            bound_high: 190.0,
            current: 150.0,
            current_level: String::new(),
            levels: Vec::new(),
            locked: true,
            show: true,
        });
        st.responses.push(ProfilerResponse {
            name: "Yield".into(),
            units: "%".into(),
            current_y: 91.5,
            se: 0.2,
            ci_low: 91.1,
            ci_high: 91.9,
            goal: "maximize".into(),
            lower: 88.0,
            middle: 91.5,
            upper: 95.0,
            importance: 1.0,
            desirability: 0.5,
            show: true,
            contour_level: "91.5".into(),
            lo_limit: "85".into(),
            hi_limit: String::new(),
            show_contour: true,
        });
        let req = st.build_optimize_request();
        assert_eq!(req["op"].as_str(), Some("fit_model_optimize"));
        assert_eq!(req["locked"].as_array().map(|a| a.len()), Some(1));
    }
}
