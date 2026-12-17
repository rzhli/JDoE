//! Small, independently drawn vector controls for the desktop toolbar.
//! The application icon is supplied by the user; toolbar controls are independent.

use crate::i18n::t;
use eframe::egui::{
    Color32, Painter, Rect, Response, Sense, Shape, Stroke, StrokeKind, TextStyle, Ui, WidgetInfo,
    WidgetType, pos2, vec2,
};

/// Decode the supplied application artwork once for all native windows.
pub fn application_icon() -> std::sync::Arc<eframe::egui::IconData> {
    static ICON: std::sync::OnceLock<std::sync::Arc<eframe::egui::IconData>> =
        std::sync::OnceLock::new();
    ICON.get_or_init(|| {
        let image = image::load_from_memory(include_bytes!("../assets/qingfeng-256.png"))
            .expect("embedded QingFeng icon must be a valid PNG")
            .into_rgba8();
        std::sync::Arc::new(eframe::egui::IconData {
            width: image.width(),
            height: image.height(),
            rgba: image.into_raw(),
        })
    })
    .clone()
}

/// Visible branding also works with Wayland themes that omit titlebar icons.
pub fn application_logo(ui: &mut Ui, size: f32) -> Response {
    let id = eframe::egui::Id::new("qingfeng_application_logo");
    let texture = ui
        .ctx()
        .data(|data| data.get_temp::<eframe::egui::TextureHandle>(id))
        .unwrap_or_else(|| {
            let icon = application_icon();
            let texture = ui.ctx().load_texture(
                "QingFeng",
                eframe::egui::ColorImage::from_rgba_unmultiplied(
                    [icon.width as usize, icon.height as usize],
                    &icon.rgba,
                ),
                eframe::egui::TextureOptions::LINEAR,
            );
            ui.ctx()
                .data_mut(|data| data.insert_temp(id, texture.clone()));
            texture
        });
    ui.add(eframe::egui::Image::new(&texture).fit_to_exact_size(vec2(size, size)))
        .on_hover_text("QingFeng")
}

#[derive(Clone, Copy, Debug)]
pub enum Icon {
    NewTable,
    Open,
    Sample,
    Script,
    Julia,
    Database,
    Search,
    Report,
    Fit,
    Distribution,
    Graph,
    Home,
    Save,
    Filter,
    Settings,
    Copy,
    Cut,
    Paste,
    Pointer,
    Hand,
    Crosshair,
    Brush,
    ZoomIn,
    ZoomOut,
    Text,
    Polygon,
    Ellipse,
    Help,
    Lock,
    WindowLayout,
    Plus,
    Ruler,
    Arrow,
}

impl Icon {
    fn accessible_name(self) -> &'static str {
        match self {
            Self::Copy => t("Copy", "复制"),
            Self::Cut => t("Cut", "剪切"),
            Self::Paste => t("Paste", "粘贴"),
            Self::Pointer => t("Select", "选择"),
            Self::Hand => t("Scroll", "滚动"),
            Self::Crosshair => t("Crosshair", "十字线"),
            Self::Brush => t("Brush", "刷选"),
            Self::ZoomIn => t("Zoom In", "放大"),
            Self::ZoomOut => t("Zoom Out", "缩小"),
            Self::Text => t("Text", "文本"),
            Self::Polygon => t("Polygon", "多边形"),
            Self::Ellipse => t("Ellipse", "椭圆"),
            Self::Help => t("Help", "帮助"),
            Self::Lock => t("Lock", "锁定"),
            Self::WindowLayout => t("Window Layout", "窗口布局"),
            Self::Plus => t("Add", "添加"),
            Self::Ruler => t("Ruler", "标尺"),
            Self::Arrow => t("Arrow", "箭头"),
            Self::NewTable => t("New Data Table", "新建数据表"),
            Self::Open => t("Open", "打开"),
            Self::Sample => t("Sample Index", "样本索引"),
            Self::Script => t("Script", "脚本"),
            Self::Julia => "Julia",
            Self::Database => t("Database", "数据库"),
            Self::Search => t("Search", "搜索"),
            Self::Report => t("Report", "报告"),
            Self::Fit => t("Fit", "拟合"),
            Self::Distribution => t("Distribution", "分布"),
            Self::Graph => t("Graph", "图形"),
            Self::Home => t("Home", "主窗口"),
            Self::Save => t("Save", "保存"),
            Self::Filter => t("Filter", "过滤器"),
            Self::Settings => t("Settings", "设置"),
        }
    }
}

/// Bordered toolbar groups keep document tools distinct from Home shortcuts.
pub fn toolbar_group(ui: &mut Ui, body: impl FnOnce(&mut Ui)) {
    eframe::egui::Frame::new()
        .stroke(Stroke::new(1.0_f32, Color32::from_gray(231)))
        .corner_radius(3)
        .inner_margin(eframe::egui::Margin::symmetric(3, 3))
        .show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 2.0;
                body(ui);
            });
        });
}

/// A compact toolbar button that accommodates the configured text size.
pub fn button(ui: &mut Ui, icon: Icon, label: &str, enabled: bool) -> Response {
    ui.add_enabled_ui(enabled, |ui| {
        let color = ui.visuals().text_color();
        let galley = ui.painter().layout_no_wrap(
            label.to_owned(),
            TextStyle::Button.resolve(ui.style()),
            color,
        );
        let width = if label.is_empty() {
            23.0
        } else {
            27.0 + galley.size().x
        };
        let height = if label.is_empty() {
            22.0
        } else {
            22.0_f32.max(galley.size().y + 6.0)
        };
        let (rect, response) = ui.allocate_exact_size(vec2(width, height), Sense::click());
        response.widget_info(|| {
            WidgetInfo::labeled(
                WidgetType::Button,
                ui.is_enabled(),
                if label.is_empty() {
                    icon.accessible_name()
                } else {
                    label
                },
            )
        });
        if ui.is_rect_visible(rect) {
            if response.hovered() || response.has_focus() || response.is_pointer_button_down_on() {
                let pressed = response.is_pointer_button_down_on();
                ui.painter().rect(
                    rect.shrink(0.5),
                    2.0,
                    if pressed {
                        Color32::from_rgb(216, 230, 241)
                    } else {
                        Color32::from_rgb(233, 240, 246)
                    },
                    Stroke::new(1.0_f32, Color32::from_rgb(184, 205, 222)),
                    StrokeKind::Inside,
                );
            }
            let icon_rect = Rect::from_min_size(
                pos2(rect.left() + 3.5, rect.center().y - 8.0),
                vec2(16.0, 16.0),
            );
            paint(ui.painter(), icon_rect, icon);
            if !label.is_empty() {
                ui.painter().galley(
                    pos2(rect.left() + 23.0, rect.center().y - galley.size().y / 2.0),
                    galley,
                    color,
                );
            }
        }
        response
    })
    .inner
}

/// Paint an icon in a caller-supplied rectangle. A disabled Ui painter fades it.
pub fn paint(painter: &Painter, rect: Rect, icon: Icon) {
    let p = |x: f32, y: f32| {
        pos2(
            rect.left() + x * rect.width() / 16.0,
            rect.top() + y * rect.height() / 16.0,
        )
    };
    let r = |x: f32, y: f32, w: f32, h: f32| Rect::from_min_max(p(x, y), p(x + w, y + h));
    let scale = rect.width().min(rect.height()) / 16.0;
    let blue = Color32::from_rgb(49, 130, 177);
    let gold = Color32::from_rgb(232, 184, 72);
    let green = Color32::from_rgb(103, 158, 70);
    let gray = Color32::from_rgb(117, 130, 139);
    let pale = Color32::from_rgb(242, 247, 250);
    let stroke = Stroke::new(scale.max(0.8), gray);
    let line = |points: &[(f32, f32)], color: Color32, width: f32| {
        painter.add(Shape::line(
            points.iter().map(|&(x, y)| p(x, y)).collect(),
            Stroke::new(width * scale, color),
        ));
    };
    let sheet = || {
        painter.rect_filled(r(2.0, 1.0, 11.0, 14.0), 1.0, pale);
        painter.rect_stroke(r(2.0, 1.0, 11.0, 14.0), 1.0, stroke, StrokeKind::Inside);
    };
    match icon {
        Icon::Help => {
            line(
                &[
                    (4.0, 4.0),
                    (5.0, 2.0),
                    (10.0, 2.0),
                    (12.0, 4.0),
                    (11.0, 7.0),
                    (8.0, 9.0),
                    (8.0, 11.0),
                ],
                blue,
                2.0,
            );
            painter.circle_filled(p(8.0, 14.0), 1.2 * scale, blue);
        }
        Icon::Lock => {
            line(
                &[
                    (4.0, 7.0),
                    (4.0, 3.0),
                    (6.0, 1.0),
                    (10.0, 1.0),
                    (12.0, 3.0),
                    (12.0, 7.0),
                ],
                gray,
                1.3,
            );
            painter.rect_stroke(r(2.5, 7.0, 11.0, 8.0), 1.0, stroke, StrokeKind::Inside);
        }
        Icon::WindowLayout => {
            painter.rect_stroke(r(1.0, 1.0, 14.0, 14.0), 0.5, stroke, StrokeKind::Inside);
            for (x, y) in [(3.0, 3.0), (9.0, 3.0), (3.0, 9.0), (9.0, 9.0)] {
                painter.rect_filled(r(x, y, 4.0, 4.0), 0.0, gray);
            }
        }
        Icon::Plus => {
            line(&[(1.5, 8.0), (14.5, 8.0)], blue, 2.0);
            line(&[(8.0, 1.5), (8.0, 14.5)], blue, 2.0);
        }
        Icon::Ruler => {
            line(
                &[
                    (1.0, 12.0),
                    (12.0, 1.0),
                    (15.0, 4.0),
                    (4.0, 15.0),
                    (1.0, 12.0),
                ],
                blue,
                1.2,
            );
            for i in [4.0, 7.0, 10.0] {
                line(&[(i, 13.0 - i), (i + 2.0, 15.0 - i)], gray, 0.8);
            }
        }
        Icon::Arrow => {
            for y in [3.0, 6.0] {
                line(&[(1.0, y), (15.0, y)], blue, 1.7);
            }
            line(&[(1.0, 11.0), (14.0, 11.0), (11.0, 8.0)], blue, 1.7);
            line(&[(14.0, 11.0), (11.0, 14.0)], blue, 1.7);
        }
        Icon::Copy => {
            painter.rect_filled(r(1.0, 1.0, 9.0, 11.0), 0.5, pale);
            painter.rect_stroke(r(1.0, 1.0, 9.0, 11.0), 0.5, stroke, StrokeKind::Inside);
            painter.rect_filled(r(5.0, 4.0, 9.0, 11.0), 0.5, pale);
            painter.rect_stroke(
                r(5.0, 4.0, 9.0, 11.0),
                0.5,
                Stroke::new(scale, blue),
                StrokeKind::Inside,
            );
            for y in [7.0, 10.0, 12.0] {
                line(&[(7.0, y), (12.0, y)], blue, 0.7);
            }
        }
        Icon::Cut => {
            for x in [4.0, 11.5] {
                painter.circle_stroke(p(x, 12.0), 2.6 * scale, Stroke::new(scale, blue));
            }
            line(&[(4.0, 10.0), (12.0, 1.0)], gray, 1.4);
            line(&[(11.5, 10.0), (4.0, 1.0)], gray, 1.4);
        }
        Icon::Paste => {
            painter.rect_filled(r(2.0, 2.0, 11.0, 13.0), 1.0, gold);
            painter.rect_filled(r(4.0, 4.0, 8.0, 10.0), 0.0, pale);
            painter.rect_filled(r(5.0, 1.0, 5.0, 3.0), 1.0, gray);
            for y in [7.0, 10.0, 12.0] {
                line(&[(5.0, y), (11.0, y)], blue, 0.7);
            }
        }
        Icon::Pointer => {
            painter.add(Shape::convex_polygon(
                vec![p(3.0, 1.0), p(13.0, 9.0), p(8.0, 10.0), p(6.0, 15.0)],
                pale,
                Stroke::new(scale, blue),
            ));
        }
        Icon::Hand => {
            line(
                &[
                    (5.0, 14.0),
                    (2.0, 8.0),
                    (3.0, 6.0),
                    (5.0, 9.0),
                    (5.0, 2.0),
                    (7.0, 1.0),
                    (8.0, 7.0),
                    (9.0, 2.0),
                    (11.0, 3.0),
                    (11.0, 7.0),
                    (13.0, 5.0),
                    (15.0, 7.0),
                    (13.0, 14.0),
                    (5.0, 14.0),
                ],
                blue,
                1.1,
            );
        }
        Icon::Crosshair => {
            line(&[(8.0, 1.0), (8.0, 15.0)], blue, 1.5);
            line(&[(1.0, 8.0), (15.0, 8.0)], blue, 1.5);
        }
        Icon::Brush => {
            line(&[(5.0, 11.0), (13.0, 2.0)], blue, 3.0);
            painter.add(Shape::convex_polygon(
                vec![p(6.0, 9.0), p(8.0, 12.0), p(2.0, 15.0), p(3.0, 11.0)],
                gold,
                stroke,
            ));
        }
        Icon::ZoomIn | Icon::ZoomOut => {
            painter.circle_stroke(p(6.0, 6.0), 4.8 * scale, Stroke::new(1.5 * scale, blue));
            line(&[(9.0, 10.0), (14.0, 15.0)], blue, 2.0);
            line(&[(3.0, 6.0), (9.0, 6.0)], blue, 1.1);
            if matches!(icon, Icon::ZoomIn) {
                line(&[(6.0, 3.0), (6.0, 9.0)], blue, 1.1);
            }
        }
        Icon::Text => {
            painter.rect_stroke(
                r(1.0, 2.0, 14.0, 12.0),
                0.0,
                Stroke::new(scale, blue),
                StrokeKind::Inside,
            );
            line(&[(5.0, 5.0), (11.0, 5.0)], blue, 1.2);
            line(&[(8.0, 5.0), (8.0, 12.0)], blue, 1.2);
        }
        Icon::Polygon => {
            line(
                &[
                    (2.0, 6.0),
                    (8.0, 1.0),
                    (14.0, 5.0),
                    (11.0, 14.0),
                    (3.0, 13.0),
                    (2.0, 6.0),
                ],
                blue,
                1.2,
            );
        }
        Icon::Ellipse => {
            painter.add(Shape::ellipse_stroke(
                p(8.0, 8.0),
                vec2(7.0, 4.5) * scale,
                Stroke::new(1.2 * scale, blue),
            ));
        }
        Icon::NewTable => {
            sheet();
            painter.rect_filled(r(3.0, 2.0, 9.0, 3.0), 0.0, blue);
            for x in [6.0, 9.0] {
                line(&[(x, 5.0), (x, 13.0)], gray, 0.7);
            }
            for y in [8.0, 11.0] {
                line(&[(3.0, y), (12.0, y)], gray, 0.7);
            }
            painter.circle_filled(p(12.2, 11.8), 3.7 * scale, pale);
            line(&[(12.2, 8.8), (12.2, 14.8)], gold, 2.1);
            line(&[(9.2, 11.8), (15.2, 11.8)], gold, 2.1);
        }
        Icon::Open => {
            painter.rect_filled(r(1.0, 3.0, 6.0, 4.0), 1.0, gold);
            painter.rect_filled(r(1.0, 5.0, 13.0, 9.0), 1.0, Color32::from_rgb(203, 157, 55));
            painter.add(Shape::convex_polygon(
                vec![p(3.0, 6.5), p(15.0, 6.5), p(12.8, 14.0), p(1.0, 14.0)],
                Color32::from_rgb(248, 211, 118),
                Stroke::new(0.7 * scale, gold),
            ));
        }
        Icon::Sample => {
            painter.rect_filled(r(0.5, 4.0, 10.0, 11.0), 1.0, gold);
            painter.rect_filled(
                r(3.0, 2.0, 10.0, 12.0),
                1.0,
                Color32::from_rgb(252, 231, 174),
            );
            painter.rect_filled(r(5.0, 0.5, 10.0, 12.0), 1.0, pale);
            painter.rect_stroke(r(5.0, 0.5, 10.0, 12.0), 1.0, stroke, StrokeKind::Inside);
            painter.rect_filled(r(6.0, 2.0, 8.0, 3.0), 0.0, blue);
            for y in [7.0, 9.5] {
                line(&[(7.0, y), (13.0, y)], gray, 0.8);
            }
        }
        Icon::Script => {
            sheet();
            line(&[(6.0, 5.0), (3.8, 7.5), (6.0, 10.0)], blue, 1.4);
            line(&[(10.0, 5.0), (12.2, 7.5), (10.0, 10.0)], blue, 1.4);
            line(&[(9.0, 4.5), (7.0, 11.0)], gold, 1.4);
        }
        Icon::Julia => {
            // Julia's three colored dots, drawn as vectors at the current UI scale.
            for (x, y, color) in [
                (8.0, 4.0, Color32::from_rgb(56, 152, 38)),
                (4.0, 11.0, Color32::from_rgb(203, 60, 51)),
                (12.0, 11.0, Color32::from_rgb(149, 88, 178)),
            ] {
                painter.circle_filled(p(x, y), 3.2 * scale, color);
            }
        }
        Icon::Database => {
            painter.rect_filled(
                r(2.0, 3.0, 12.0, 10.0),
                2.0,
                Color32::from_rgb(171, 193, 208),
            );
            for y in [3.0, 7.0, 11.0] {
                painter.add(Shape::ellipse_filled(
                    p(8.0, y),
                    vec2(6.0, 2.3) * scale,
                    if y == 3.0 { pale } else { blue },
                ));
            }
            painter.add(Shape::ellipse_stroke(
                p(8.0, 3.0),
                vec2(6.0, 2.3) * scale,
                stroke,
            ));
            line(&[(2.0, 3.0), (2.0, 11.0)], gray, 0.8);
            line(&[(14.0, 3.0), (14.0, 11.0)], gray, 0.8);
        }
        Icon::Search => {
            painter.circle_stroke(p(6.5, 6.5), 4.6 * scale, Stroke::new(1.9 * scale, gray));
            line(&[(10.0, 10.0), (14.5, 14.5)], gray, 2.2);
        }
        Icon::Report => {
            line(&[(1.0, 1.0), (1.0, 15.0)], gray, 1.0);
            for (y, width) in [(2.0, 11.0), (6.5, 8.0), (11.0, 13.0)] {
                painter.rect_filled(r(3.0, y, width, 3.0), 0.0, green);
            }
        }
        Icon::Fit => {
            line(&[(2.0, 1.0), (2.0, 14.0), (15.0, 14.0)], gray, 1.0);
            line(&[(3.0, 12.0), (14.0, 3.0)], blue, 1.5);
            for (x, y) in [(4.0, 10.0), (7.0, 11.0), (9.0, 6.0), (13.0, 5.0)] {
                painter.circle_filled(p(x, y), 1.2 * scale, green);
            }
        }
        Icon::Distribution => {
            line(&[(1.0, 1.0), (1.0, 14.5), (15.5, 14.5)], gray, 0.8);
            for (x, h) in [(2.0, 4.0), (5.0, 10.0), (8.0, 12.0), (11.0, 7.0)] {
                painter.rect_filled(r(x, 14.0 - h, 2.5, h), 0.0, blue);
            }
        }
        Icon::Graph => {
            painter.rect_stroke(r(1.0, 1.0, 14.0, 14.0), 0.0, stroke, StrokeKind::Inside);
            line(
                &[(2.0, 8.0), (14.0, 8.0)],
                Color32::from_rgb(207, 216, 222),
                0.6,
            );
            line(
                &[
                    (2.0, 12.0),
                    (5.0, 6.0),
                    (8.0, 9.0),
                    (11.0, 3.0),
                    (14.0, 5.0),
                ],
                blue,
                1.4,
            );
            for (x, y) in [(5.0, 6.0), (8.0, 9.0), (11.0, 3.0)] {
                painter.circle_filled(p(x, y), 1.2 * scale, green);
            }
        }
        Icon::Home => {
            painter.rect_filled(r(3.0, 6.0, 10.0, 9.0), 0.5, pale);
            painter.rect_stroke(r(3.0, 6.0, 10.0, 9.0), 0.5, stroke, StrokeKind::Inside);
            line(&[(0.8, 7.0), (8.0, 1.0), (15.2, 7.0)], blue, 2.2);
            painter.rect_filled(r(6.5, 9.0, 3.0, 6.0), 0.0, gold);
        }
        Icon::Save => {
            painter.rect_filled(r(1.0, 1.0, 14.0, 14.0), 1.0, blue);
            painter.rect_filled(r(4.0, 1.0, 7.0, 5.0), 0.0, Color32::from_rgb(221, 230, 236));
            painter.rect_filled(r(9.0, 2.0, 1.0, 3.0), 0.0, gray);
            painter.rect_filled(r(3.0, 9.0, 10.0, 5.0), 0.0, pale);
        }
        Icon::Filter => {
            for (y, x, width) in [(3.0, 1.0, 14.0), (7.0, 4.0, 8.0), (11.0, 6.5, 3.0)] {
                line(&[(x, y), (x + width, y)], gray, 1.2);
            }
        }
        Icon::Settings => {
            for i in 0..8 {
                let angle = i as f32 * std::f32::consts::TAU / 8.0;
                let (s, c) = angle.sin_cos();
                line(
                    &[
                        (8.0 + c * 4.7, 8.0 + s * 4.7),
                        (8.0 + c * 7.0, 8.0 + s * 7.0),
                    ],
                    gray,
                    2.3,
                );
            }
            painter.circle_stroke(p(8.0, 8.0), 4.8 * scale, Stroke::new(1.5 * scale, gray));
            painter.circle_stroke(p(8.0, 8.0), 2.0 * scale, Stroke::new(1.2 * scale, gray));
        }
    }
}
