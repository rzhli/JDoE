//! Standalone OC Curves calculator dialog (Analyze > Quality and Process > OC Curves).
//! Defaults follow the built-in OC curve specifications (`XBar`, `P`, `NP`, `C`, `U`).
use crate::{i18n::t, native, payload::Value};
use eframe::egui;

pub struct OcCurveDialog {
    pub kind: String,
    pub lcl: String,
    pub ucl: String,
    pub n: String,
    pub sigma: String,
    pub center: String,
    pub probe: String,
    pub keep_open: bool,
    pub pending: bool,
    pub error: String,
}

impl Default for OcCurveDialog {
    fn default() -> Self {
        let mut d = Self {
            kind: "xbar".into(),
            lcl: String::new(),
            ucl: String::new(),
            n: String::new(),
            sigma: String::new(),
            center: String::new(),
            probe: String::new(),
            keep_open: true,
            pending: false,
            error: String::new(),
        };
        d.apply_defaults("xbar");
        d
    }
}

impl OcCurveDialog {
    pub fn apply_defaults(&mut self, kind: &str) {
        self.kind = kind.into();
        self.error.clear();
        self.probe.clear();
        match kind {
            "xbar" => {
                self.lcl = "-3".into();
                self.ucl = "3".into();
                self.n = "5".into();
                self.sigma = "1".into();
                self.center = "0".into();
            }
            "p" => {
                self.lcl = "0".into();
                self.ucl = "0.2".into();
                self.n = "50".into();
                self.sigma = "1".into();
                self.center = "0.1".into();
            }
            "np" => {
                self.lcl = "0".into();
                self.ucl = "10".into();
                self.n = "50".into();
                self.sigma = "1".into();
                self.center = "5".into();
            }
            "c" => {
                self.lcl = "0".into();
                self.ucl = "10".into();
                self.n = "1".into();
                self.sigma = "1".into();
                self.center = "5".into();
            }
            "u" => {
                self.lcl = "0".into();
                self.ucl = "2".into();
                self.n = "5".into();
                self.sigma = "1".into();
                self.center = "1".into();
            }
            _ => {}
        }
    }

    pub fn fail(&mut self, error: &str) {
        self.pending = false;
        self.error = error.into();
    }

    pub fn completed(&mut self) -> bool {
        self.pending = false;
        self.error.clear();
        !self.keep_open
    }

    fn request(&self) -> Value {
        let mut req = native!({
            "op": "oc_curve",
            "kind": self.kind,
            "lcl": self.lcl,
            "ucl": self.ucl,
        });
        if self.kind != "c" {
            req["n"] = native!(self.n.clone());
        }
        if self.kind == "xbar" {
            req["sigma"] = native!(self.sigma.clone());
            req["center"] = native!(self.center.clone());
        }
        if !self.probe.trim().is_empty() {
            req["probe"] = native!(self.probe.clone());
        }
        req
    }

    fn chart_label(kind: &str) -> &'static str {
        match kind {
            "xbar" => t("XBar Chart", "均值控制图 (XBar)"),
            "p" => t("P Chart", "P 控制图"),
            "np" => t("NP Chart", "NP 控制图"),
            "c" => t("C Chart", "C 控制图"),
            "u" => t("U Chart", "U 控制图"),
            _ => "XBar",
        }
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut close = false;
        let mut request = None;
        egui::Window::new(t("OC Curves", "OC 曲线"))
            .id(egui::Id::new("oc_curves_dialog"))
            .open(&mut open)
            .default_width(360.0)
            .resizable(false)
            .show(ctx, |ui| {
                ui.add_enabled_ui(!self.pending && !busy, |ui| {
                    egui::Grid::new("oc_curve_grid")
                        .num_columns(2)
                        .spacing([10.0, 6.0])
                        .show(ui, |ui| {
                            ui.label(t("Control Chart:", "控制图类型:"));
                            let current = self.kind.clone();
                            egui::ComboBox::from_id_salt("oc_chart_kind")
                                .width(190.0)
                                .selected_text(Self::chart_label(&current))
                                .show_ui(ui, |ui| {
                                    for kind in ["xbar", "p", "np", "c", "u"] {
                                        if ui
                                            .selectable_label(
                                                current == kind,
                                                Self::chart_label(kind),
                                            )
                                            .clicked()
                                        {
                                            self.apply_defaults(kind);
                                        }
                                    }
                                });
                            ui.end_row();

                            ui.label(t("Lower Control Limit (LCL):", "控制下限 (LCL):"));
                            ui.add(egui::TextEdit::singleline(&mut self.lcl).desired_width(140.0));
                            ui.end_row();

                            ui.label(t("Upper Control Limit (UCL):", "控制上限 (UCL):"));
                            ui.add(egui::TextEdit::singleline(&mut self.ucl).desired_width(140.0));
                            ui.end_row();

                            if self.kind != "c" {
                                ui.label(t("Sample Size (n):", "样本大小 (n):"));
                                ui.add(
                                    egui::TextEdit::singleline(&mut self.n).desired_width(140.0),
                                );
                                ui.end_row();
                            }

                            if self.kind == "xbar" {
                                ui.label(t("Sigma (σ):", "标准差 (σ):"));
                                ui.add(
                                    egui::TextEdit::singleline(&mut self.sigma)
                                        .desired_width(140.0),
                                );
                                ui.end_row();

                                ui.label(t("Center / Target:", "中心线 / 目标值:"));
                                ui.add(
                                    egui::TextEdit::singleline(&mut self.center)
                                        .desired_width(140.0),
                                );
                                ui.end_row();
                            }

                            ui.label(t("Evaluate at (optional):", "评估指定值（可选）:"));
                            ui.add(
                                egui::TextEdit::singleline(&mut self.probe)
                                    .hint_text(if self.kind == "p" {
                                        t("e.g. 0.12", "例如 0.12")
                                    } else {
                                        t("e.g. 1.5", "例如 1.5")
                                    })
                                    .desired_width(140.0),
                            );
                            ui.end_row();
                        });

                    ui.add_space(6.0);
                    ui.checkbox(&mut self.keep_open, t("Keep Dialog Open", "保持对话框打开"));
                    if !self.error.is_empty() {
                        ui.colored_label(egui::Color32::from_rgb(180, 35, 25), &self.error);
                    }
                    ui.separator();
                    ui.horizontal(|ui| {
                        if ui.button(t("Compute OC Curve", "计算 OC 曲线")).clicked() {
                            self.pending = true;
                            self.error.clear();
                            request = Some(self.request());
                        }
                        if ui.button(t("Reset Defaults", "恢复默认值")).clicked() {
                            let k = self.kind.clone();
                            self.apply_defaults(&k);
                        }
                        if ui.button(t("Close", "关闭")).clicked() {
                            close = true;
                        }
                    });
                });
            });
        (request, open && !close)
    }
}
