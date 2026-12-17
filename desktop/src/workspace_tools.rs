//! Interactive desktop workspace tools & dialogs:
//!   - 13-mode `ToolMode` + interactive Report plot overlay (`PlotToolState`)
//!   - `FindReplaceDialog` (Edit > Search + Go to Line)
//!   - `StarterDialog` (View > QingFeng Starter)
//!   - `SetTitleDialog` (Window > Set Title...)
//!   - `ReportPropertiesDialog` (Report > Edit > Properties)
//!   - `PlatformAction` (Report Red-Triangle Platform menu)
use crate::{i18n::t, native, payload::Value};
use eframe::egui::{self, Color32, Pos2, Rect, Sense, Stroke, StrokeKind, Ui, Vec2, pos2, vec2};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum ToolMode {
    Arrow,
    Help,
    Selection,
    Grabber,
    Brush,
    Lasso,
    Magnifier,
    Crosshairs,
    Ruler,
    Annotate,
    Line,
    Polygon,
    SimpleShape,
}

impl ToolMode {
    pub fn label(self) -> &'static str {
        match self {
            Self::Arrow => t("Arrow", "箭头"),
            Self::Help => t("Help", "帮助"),
            Self::Selection => t("Selection", "选择"),
            Self::Grabber => t("Grabber", "抓手"),
            Self::Brush => t("Brush", "笔刷"),
            Self::Lasso => t("Lasso", "套索"),
            Self::Magnifier => t("Magnifier", "放大镜"),
            Self::Crosshairs => t("Crosshairs", "十字准线"),
            Self::Ruler => t("Ruler", "标尺"),
            Self::Annotate => t("Annotate", "注释"),
            Self::Line => t("Line", "线条"),
            Self::Polygon => t("Polygon", "多边形"),
            Self::SimpleShape => t("Simple Shape", "简单形状"),
        }
    }

    pub fn hint(self) -> &'static str {
        match self {
            Self::Arrow => t("Standard pointer", "标准指针"),
            Self::Help => t("Click or hover items for contextual help", "点击或悬停界面项查看上下文帮助"),
            Self::Selection => t("Drag to select plot regions or rows", "拖动选择图形区域或行"),
            Self::Grabber => t("Drag on a plot to pan", "在图形上拖动以平移"),
            Self::Brush => t("Drag rectangle on a plot to brush points", "在图形上拖出矩形刷选数据点"),
            Self::Lasso => t("Draw freehand polygon to lasso points", "在图形上绘制自由套索区域"),
            Self::Magnifier => t("Click plot to zoom in, right-click to reset", "左键放大图形，右键重置缩放"),
            Self::Crosshairs => t("Hover over a plot for X/Y coordinate readouts", "悬停图形实时显示 X/Y 坐标"),
            Self::Ruler => t("Drag on a plot to measure distance and angle", "在图形上拖动测量距离与角度"),
            Self::Annotate => t("Click on a plot to place a text note", "点击图形放置文本注释"),
            Self::Line => t("Drag on a plot to draw an arrow/line", "在图形上拖动绘制线段"),
            Self::Polygon => t("Drag on a plot to draw a polygon frame", "在图形上拖动绘制多边形"),
            Self::SimpleShape => t("Drag on a plot to draw an ellipse/box", "在图形上拖动绘制图形框"),
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum PlatformAction {
    RedoAnalysis,
    RelaunchAnalysis,
    LocalDataFilter,
    CopyScript,
    SaveScriptToTable,
    SaveScriptToWindow,
}

#[derive(Clone)]
pub enum PlotAnnotation {
    Note { plot: usize, rel: Vec2, text: String },
    Line { plot: usize, a: Vec2, b: Vec2 },
    Rect { plot: usize, a: Vec2, b: Vec2 },
    Polygon { plot: usize, pts: Vec<Vec2> },
}

pub struct PlotToolState {
    pub mode: ToolMode,
    pub zoom: f32,
    pub pan: Vec2,
    pub brush_rect: Option<(usize, Vec2, Vec2)>,
    pub lasso_pts: Vec<Vec2>,
    pub lasso_plot: Option<usize>,
    pub ruler: Option<(usize, Vec2, Vec2)>,
    pub drag_origin: Option<(usize, Vec2)>,
    pub annotations: Vec<PlotAnnotation>,
    pub note_draft: String,
    pub last_readout: String,
}

impl Default for PlotToolState {
    fn default() -> Self {
        Self {
            mode: ToolMode::Arrow,
            zoom: 1.0,
            pan: Vec2::ZERO,
            brush_rect: None,
            lasso_pts: Vec::new(),
            lasso_plot: None,
            ruler: None,
            drag_origin: None,
            annotations: Vec::new(),
            note_draft: "Note".into(),
            last_readout: String::new(),
        }
    }
}

impl PlotToolState {
    pub fn reset_view(&mut self) {
        self.zoom = 1.0;
        self.pan = Vec2::ZERO;
        self.brush_rect = None;
        self.lasso_pts.clear();
        self.lasso_plot = None;
        self.ruler = None;
    }

    pub fn interact_plot(&mut self, ui: &mut Ui, rect: Rect, plot_id: usize) {
        let sense = match self.mode {
            ToolMode::Arrow | ToolMode::Help => Sense::hover(),
            ToolMode::Magnifier | ToolMode::Annotate => Sense::click(),
            _ => Sense::click_and_drag(),
        };
        let resp = ui.interact(rect, ui.id().with(("plot_tool", plot_id)), sense);
        let to_rel = |p: Pos2| -> Vec2 {
            vec2(
                ((p.x - rect.left()) / rect.width().max(1.0)).clamp(0.0, 1.0),
                ((p.y - rect.top()) / rect.height().max(1.0)).clamp(0.0, 1.0),
            )
        };
        let from_rel = |r: Vec2| -> Pos2 {
            pos2(rect.left() + r.x * rect.width(), rect.top() + r.y * rect.height())
        };

        // Cursor hint
        if resp.hovered() {
            let icon = match self.mode {
                ToolMode::Grabber => egui::CursorIcon::Grab,
                ToolMode::Magnifier => egui::CursorIcon::ZoomIn,
                ToolMode::Crosshairs | ToolMode::Ruler | ToolMode::Brush | ToolMode::Lasso | ToolMode::Selection => {
                    egui::CursorIcon::Crosshair
                }
                ToolMode::Annotate => egui::CursorIcon::Text,
                ToolMode::Help => egui::CursorIcon::Help,
                _ => egui::CursorIcon::Default,
            };
            ui.ctx().set_cursor_icon(icon);
        }

        match self.mode {
            ToolMode::Magnifier => {
                if resp.clicked() {
                    self.zoom = (self.zoom * 1.25).min(3.0);
                } else if resp.secondary_clicked() {
                    self.zoom = 1.0;
                    self.pan = Vec2::ZERO;
                }
            }
            ToolMode::Grabber => {
                if resp.dragged() {
                    self.pan += resp.drag_delta();
                }
            }
            ToolMode::Brush | ToolMode::Selection => {
                if resp.drag_started() {
                    if let Some(p) = resp.interact_pointer_pos() {
                        self.drag_origin = Some((plot_id, to_rel(p)));
                    }
                }
                if resp.dragged() {
                    if let (Some((pid, a)), Some(p)) = (self.drag_origin, resp.interact_pointer_pos()) {
                        if pid == plot_id {
                            let b = to_rel(p);
                            self.brush_rect = Some((plot_id, a, b));
                            self.last_readout = format!(
                                "Brush X:[{:.2}, {:.2}] Y:[{:.2}, {:.2}]",
                                a.x.min(b.x), a.x.max(b.x), 1.0 - a.y.max(b.y), 1.0 - a.y.min(b.y)
                            );
                        }
                    }
                }
            }
            ToolMode::Lasso => {
                if resp.drag_started() {
                    self.lasso_pts.clear();
                    self.lasso_plot = Some(plot_id);
                }
                if resp.dragged() && self.lasso_plot == Some(plot_id) {
                    if let Some(p) = resp.interact_pointer_pos() {
                        let r = to_rel(p);
                        if self.lasso_pts.last().is_none_or(|last| (*last - r).length() > 0.015) {
                            self.lasso_pts.push(r);
                        }
                    }
                }
            }
            ToolMode::Ruler => {
                if resp.drag_started() {
                    if let Some(p) = resp.interact_pointer_pos() {
                        self.drag_origin = Some((plot_id, to_rel(p)));
                    }
                }
                if resp.dragged() {
                    if let (Some((pid, a)), Some(p)) = (self.drag_origin, resp.interact_pointer_pos()) {
                        if pid == plot_id {
                            let b = to_rel(p);
                            self.ruler = Some((plot_id, a, b));
                            let dx = (b.x - a.x) * rect.width();
                            let dy = (a.y - b.y) * rect.height();
                            let dist = (dx * dx + dy * dy).sqrt();
                            let deg = dy.atan2(dx).to_degrees();
                            self.last_readout = format!("Ruler Δx={dx:.1}px Δy={dy:.1}px d={dist:.1}px ({deg:.1}°)");
                        }
                    }
                }
            }
            ToolMode::Annotate => {
                if resp.clicked() {
                    if let Some(p) = resp.interact_pointer_pos() {
                        let txt = if self.note_draft.trim().is_empty() {
                            "Note".into()
                        } else {
                            self.note_draft.trim().to_owned()
                        };
                        self.annotations.push(PlotAnnotation::Note { plot: plot_id, rel: to_rel(p), text: txt });
                    }
                }
            }
            ToolMode::Line | ToolMode::SimpleShape | ToolMode::Polygon => {
                if resp.drag_started() {
                    if let Some(p) = resp.interact_pointer_pos() {
                        self.drag_origin = Some((plot_id, to_rel(p)));
                    }
                }
                if resp.drag_stopped() {
                    if let (Some((pid, a)), Some(p)) = (self.drag_origin.take(), resp.interact_pointer_pos()) {
                        if pid == plot_id {
                            let b = to_rel(p);
                            match self.mode {
                                ToolMode::Line => self.annotations.push(PlotAnnotation::Line { plot: plot_id, a, b }),
                                ToolMode::SimpleShape => self.annotations.push(PlotAnnotation::Rect { plot: plot_id, a, b }),
                                ToolMode::Polygon => {
                                    let mid = vec2((a.x + b.x) * 0.5, a.y.min(b.y));
                                    let pts = vec![mid, vec2(b.x, b.y), vec2(a.x, b.y)];
                                    self.annotations.push(PlotAnnotation::Polygon { plot: plot_id, pts });
                                }
                                _ => {}
                            }
                        }
                    }
                }
            }
            ToolMode::Crosshairs => {
                if let Some(p) = resp.hover_pos() {
                    let r = to_rel(p);
                    self.last_readout = format!("Crosshairs X={:.3}, Y={:.3}", r.x, 1.0 - r.y);
                }
            }
            ToolMode::Arrow | ToolMode::Help => {}
        }

        let painter = ui.painter_at(rect);
        // Live crosshairs
        if self.mode == ToolMode::Crosshairs {
            if let Some(p) = resp.hover_pos() {
                let s = Stroke::new(1.0_f32, Color32::from_rgb(200, 40, 40));
                painter.line_segment([pos2(rect.left(), p.y), pos2(rect.right(), p.y)], s);
                painter.line_segment([pos2(p.x, rect.top()), pos2(p.x, rect.bottom())], s);
            }
        }
        // Brush rectangle
        if let Some((pid, a, b)) = self.brush_rect {
            if pid == plot_id {
                let r = Rect::from_two_pos(from_rel(a), from_rel(b));
                painter.rect(r, 0.0, Color32::from_rgba_unmultiplied(40, 120, 220, 40),
                    Stroke::new(1.5_f32, Color32::from_rgb(30, 100, 200)), StrokeKind::Middle);
            }
        }
        // Lasso polygon
        if self.lasso_plot == Some(plot_id) && self.lasso_pts.len() >= 2 {
            let pts: Vec<Pos2> = self.lasso_pts.iter().map(|&r| from_rel(r)).collect();
            painter.add(egui::Shape::line(pts, Stroke::new(1.5_f32, Color32::from_rgb(200, 80, 20))));
        }
        // Ruler overlay
        if let Some((pid, a, b)) = self.ruler {
            if pid == plot_id {
                let pa = from_rel(a);
                let pb = from_rel(b);
                painter.line_segment([pa, pb], Stroke::new(1.8_f32, Color32::from_rgb(20, 140, 60)));
                painter.circle_filled(pa, 3.0, Color32::from_rgb(20, 140, 60));
                painter.circle_filled(pb, 3.0, Color32::from_rgb(20, 140, 60));
            }
        }
        // Persistent annotations
        for ann in &self.annotations {
            match ann {
                PlotAnnotation::Note { plot, rel, text } if *plot == plot_id => {
                    let p = from_rel(*rel);
                    painter.rect_filled(Rect::from_min_size(p, vec2((text.len() as f32 * 7.5 + 12.0).max(40.0), 20.0)),
                        3.0, Color32::from_rgba_unmultiplied(255, 250, 205, 230));
                    painter.text(p + vec2(5.0, 10.0), egui::Align2::LEFT_CENTER, text,
                        egui::FontId::proportional(12.0), Color32::BLACK);
                }
                PlotAnnotation::Line { plot, a, b } if *plot == plot_id => {
                    painter.line_segment([from_rel(*a), from_rel(*b)], Stroke::new(2.0_f32, Color32::from_rgb(180, 30, 30)));
                }
                PlotAnnotation::Rect { plot, a, b } if *plot == plot_id => {
                    let r = Rect::from_two_pos(from_rel(*a), from_rel(*b));
                    painter.rect_stroke(r, 4.0, Stroke::new(2.0_f32, Color32::from_rgb(30, 90, 180)), StrokeKind::Middle);
                }
                PlotAnnotation::Polygon { plot, pts } if *plot == plot_id => {
                    let screen: Vec<Pos2> = pts.iter().map(|&r| from_rel(r)).collect();
                    painter.add(egui::Shape::closed_line(screen, Stroke::new(2.0_f32, Color32::from_rgb(120, 40, 160))));
                }
                _ => {}
            }
        }
    }
}

pub enum FindAction {
    Find { backward: bool },
    Replace { all: bool, and_next: bool },
    GoToLine(usize),
}

pub struct FindReplaceDialog {
    pub query: String,
    pub replacement: String,
    pub match_case: bool,
    pub whole_cell: bool,
    pub show_replace: bool,
    pub goto_line_mode: bool,
    pub line_input: String,
    pub status: String,
}

impl Default for FindReplaceDialog {
    fn default() -> Self {
        Self {
            query: String::new(),
            replacement: String::new(),
            match_case: false,
            whole_cell: false,
            show_replace: false,
            goto_line_mode: false,
            line_input: "1".into(),
            status: String::new(),
        }
    }
}

impl FindReplaceDialog {
    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<FindAction>, bool) {
        let mut open = true;
        let mut close = false;
        let mut action = None;
        let title = if self.goto_line_mode {
            t("Go to Line", "转至行")
        } else if self.show_replace {
            t("Find and Replace", "查找和替换")
        } else {
            t("Find", "查找")
        };
        egui::Window::new(title)
            .id(egui::Id::new("find_replace_window"))
            .open(&mut open)
            .resizable(false)
            .default_width(390.0)
            .show(ctx, |ui| {
                ui.add_enabled_ui(!busy, |ui| {
                    if self.goto_line_mode {
                        ui.horizontal(|ui| {
                            ui.label(t("Line number:", "行号:"));
                            let r = ui.add(egui::TextEdit::singleline(&mut self.line_input).desired_width(120.0));
                            if ui.button(t("Go", "转至")).clicked()
                                || (r.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter)))
                            {
                                if let Ok(n) = self.line_input.trim().parse::<usize>() {
                                    action = Some(FindAction::GoToLine(n.max(1)));
                                    close = true;
                                }
                            }
                        });
                    } else {
                        egui::Grid::new("find_replace_grid")
                            .num_columns(2)
                            .spacing([8.0, 6.0])
                            .show(ui, |ui| {
                                ui.label(t("Find what:", "查找内容:"));
                                ui.add(egui::TextEdit::singleline(&mut self.query).desired_width(240.0));
                                ui.end_row();
                                if self.show_replace {
                                    ui.label(t("Replace with:", "替换为:"));
                                    ui.add(egui::TextEdit::singleline(&mut self.replacement).desired_width(240.0));
                                    ui.end_row();
                                }
                            });
                        ui.horizontal(|ui| {
                            ui.checkbox(&mut self.match_case, t("Match case", "区分大小写"));
                            ui.checkbox(&mut self.whole_cell, t("Whole cell", "全单元格匹配"));
                            ui.checkbox(&mut self.show_replace, t("Replace", "替换"));
                        });
                        ui.add_space(4.0);
                        ui.horizontal(|ui| {
                            let has_q = !self.query.is_empty();
                            if ui.add_enabled(has_q, egui::Button::new(t("Find Next", "查找下一个"))).clicked() {
                                action = Some(FindAction::Find { backward: false });
                            }
                            if ui.add_enabled(has_q, egui::Button::new(t("Find Previous", "查找上一个"))).clicked() {
                                action = Some(FindAction::Find { backward: true });
                            }
                            if self.show_replace {
                                if ui.add_enabled(has_q, egui::Button::new(t("Replace", "替换"))).clicked() {
                                    action = Some(FindAction::Replace { all: false, and_next: true });
                                }
                                if ui.add_enabled(has_q, egui::Button::new(t("Replace All", "全部替换"))).clicked() {
                                    action = Some(FindAction::Replace { all: true, and_next: false });
                                }
                            }
                            if ui.button(t("Close", "关闭")).clicked() {
                                close = true;
                            }
                        });
                        if !self.status.is_empty() {
                            ui.small(&self.status);
                        }
                    }
                });
            });
        (action, open && !close)
    }
}

pub struct SetTitleDialog {
    pub title: String,
}

impl SetTitleDialog {
    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut request = None;
        let modal = egui::Modal::new(egui::Id::new("set_title_modal")).show(ctx, |ui| {
            ui.set_min_width(340.0);
            ui.strong(t("Set Table Title", "设置表标题"));
            ui.separator();
            ui.add_enabled_ui(!busy, |ui| {
                ui.horizontal(|ui| {
                    ui.label(t("Title:", "标题:"));
                    ui.add(egui::TextEdit::singleline(&mut self.title).desired_width(240.0));
                });
                ui.add_space(6.0);
                ui.horizontal(|ui| {
                    if ui.add_enabled(!self.title.trim().is_empty(), egui::Button::new(t("OK", "确定"))).clicked() {
                        request = Some(native!({"op": "rename_table", "title": self.title.trim()}));
                        open = false;
                    }
                    if ui.button(t("Cancel", "取消")).clicked() {
                        open = false;
                    }
                });
            });
        });
        if !busy && modal.should_close() {
            open = false;
        }
        (request, open)
    }
}

pub struct StarterDialog {
    pub category: usize,
}

impl Default for StarterDialog {
    fn default() -> Self {
        Self { category: 0 }
    }
}

pub enum StarterChoice {
    NewTable,
    OpenFile,
    SampleData,
    CustomDesign,
    EasyDoe,
    ScreeningDesign,
    EvaluateDesign,
    BayesOptSim,
    Launch(&'static str),
}

impl StarterDialog {
    pub fn show(&mut self, ctx: &egui::Context) -> (Option<StarterChoice>, bool) {
        let mut open = true;
        let mut close = false;
        let mut choice = None;
        let cats = [
            t("Basic", "基本"),
            t("DOE", "实验设计"),
            t("Modeling", "建模"),
            t("Graph", "图形"),
            t("Quality", "质量"),
            t("Reliability", "可靠性"),
        ];
        egui::Window::new(t("QingFeng Starter", "QingFeng 起始页"))
            .id(egui::Id::new("qf_starter_window"))
            .open(&mut open)
            .default_size([560.0, 380.0])
            .resizable(true)
            .show(ctx, |ui| {
                ui.horizontal_top(|ui| {
                    ui.vertical(|ui| {
                        ui.set_width(120.0);
                        ui.strong(t("Categories", "类别"));
                        for (idx, lbl) in cats.iter().enumerate() {
                            if ui.selectable_label(self.category == idx, *lbl).clicked() {
                                self.category = idx;
                            }
                        }
                    });
                    ui.add_space(10.0);
                    ui.vertical(|ui| {
                        ui.strong(cats[self.category]);
                        ui.separator();
                        match self.category {
                            0 => {
                                if ui.button(t("New Data Table", "新建数据表")).clicked() { choice = Some(StarterChoice::NewTable); }
                                if ui.button(t("Open Data File...", "打开数据文件...")).clicked() { choice = Some(StarterChoice::OpenFile); }
                                if ui.button(t("Sample Index", "样本索引")).clicked() { choice = Some(StarterChoice::SampleData); }
                                if ui.button(t("Distribution", "分布")).clicked() { choice = Some(StarterChoice::Launch("Distribution")); }
                                if ui.button(t("Fit Y by X", "以 X 拟合 Y")).clicked() { choice = Some(StarterChoice::Launch("FitYbyX")); }
                                if ui.button(t("Tabulate", "制表")).clicked() { choice = Some(StarterChoice::Launch("Tabulate")); }
                            }
                            1 => {
                                if ui.button(t("Custom Design", "定制设计")).clicked() { choice = Some(StarterChoice::CustomDesign); }
                                if ui.button(t("Easy DOE", "轻松实验设计")).clicked() { choice = Some(StarterChoice::EasyDoe); }
                                if ui.button(t("Definitive Screening Design", "确定性筛选设计")).clicked() { choice = Some(StarterChoice::ScreeningDesign); }
                                if ui.button(t("Evaluate Design", "评估设计")).clicked() { choice = Some(StarterChoice::EvaluateDesign); }
                            }
                            2 => {
                                for (en, zh, id) in [
                                    ("Fit Model", "拟合模型", "FitModel"),
                                    ("Partition", "分割", "Partition"),
                                    ("Neural", "神经", "Neural"),
                                    ("Naive Bayes", "朴素 Bayes", "NaiveBayes"),
                                    ("Fit Curve", "拟合曲线", "FitCurve"),
                                    ("Nonlinear", "非线性", "Nonlinear"),
                                    ("Gaussian Process", "高斯过程", "GaussianProcess"),
                                    ("Bayesian Optimization", "Bayes 优化", "BayesianOptimization"),
                                ] {
                                    if ui.button(t(en, zh)).clicked() { choice = Some(StarterChoice::Launch(id)); }
                                }
                                if ui.button(t("Bayes Opt Simulator (Add-In)", "贝叶斯优化模拟器（内置插件）")).clicked() {
                                    choice = Some(StarterChoice::BayesOptSim);
                                }
                            }
                            3 => {
                                for (en, zh, id) in [
                                    ("Graph Builder", "图形生成器", "GraphBuilder"),
                                    ("Bubble Plot", "气泡图", "BubblePlot"),
                                    ("Scatterplot Matrix", "散点图矩阵", "ScatterplotMatrix"),
                                    ("Scatterplot 3D", "三维散点图", "Scatterplot3D"),
                                    ("Contour Plot", "等高线图", "ContourPlot"),
                                    ("Surface Plot", "曲面图", "SurfacePlot"),
                                ] {
                                    if ui.button(t(en, zh)).clicked() { choice = Some(StarterChoice::Launch(id)); }
                                }
                            }
                            4 => {
                                for (en, zh, id) in [
                                    ("Control Chart Builder", "控制图生成器", "ControlChart"),
                                    ("Process Capability", "过程能力", "ProcessCapability"),
                                    ("Measurement Systems Analysis", "测量系统分析", "MSA"),
                                    ("Variability Gauge Chart", "变异性量具图", "VariabilityGauge"),
                                    ("Pareto Plot", "Pareto 图", "Pareto"),
                                ] {
                                    if ui.button(t(en, zh)).clicked() { choice = Some(StarterChoice::Launch(id)); }
                                }
                            }
                            _ => {
                                for (en, zh, id) in [
                                    ("Life Distribution", "寿命分布", "LifeDistribution"),
                                    ("Fit Life by X", "以 X 拟合寿命", "FitLifeByX"),
                                    ("Survival", "生存", "Survival"),
                                    ("Degradation", "退化", "Degradation"),
                                    ("Fatigue Model", "疲劳模型", "FatigueModel"),
                                ] {
                                    if ui.button(t(en, zh)).clicked() { choice = Some(StarterChoice::Launch(id)); }
                                }
                            }
                        }
                        if choice.is_some() {
                            close = true;
                        }
                    });
                });
            });
        (choice, open && !close)
    }
}
