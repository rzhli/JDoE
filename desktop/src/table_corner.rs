//! Independent data-table controls observed in the user's 2026-11-15 recording.
use crate::i18n::t;
use eframe::egui::{self, Color32, Rect, Response, Ui};

pub struct Regions {
    pub rows: Rect,
    pub columns: Rect,
    pub statistics: Rect,
    pub graphs: Rect,
    pub sidebar: Rect,
}

pub fn regions(rect: Rect, title_height: f32) -> Regions {
    let button = |center| Rect::from_center_size(center, egui::vec2(14.0, 14.0));
    Regions {
        rows: button(rect.left_bottom() + egui::vec2(7.5, -7.5)),
        columns: button(rect.right_top() + egui::vec2(-7.5, 7.5)),
        statistics: button(egui::pos2(rect.left() + 23.5, rect.bottom() - 7.5)),
        graphs: button(egui::pos2(rect.right() - 7.5, rect.top() + title_height - 7.5)),
        sidebar: button(rect.left_top() + egui::vec2(7.5, 7.5)),
    }
}

pub struct Controls {
    pub rows: Response,
    pub columns: Response,
    pub statistics: Response,
    pub graphs: Response,
    pub sidebar: Response,
}

fn button(ui: &Ui, rect: Rect, id: &str, active: bool, label: &str) -> Response {
    let response = ui.interact(rect, ui.id().with(id), egui::Sense::click());
    response.widget_info(|| egui::WidgetInfo::selected(
        egui::WidgetType::SelectableLabel, ui.is_enabled(), active, label));
    if response.hovered() {
        ui.painter().rect_filled(rect, 2.0, ui.visuals().widgets.hovered.bg_fill);
    }
    response.on_hover_text(label).on_hover_cursor(egui::CursorIcon::PointingHand)
}

pub fn show(ui: &Ui, rect: Rect, title_height: f32, statistics: bool, graphs: bool, sidebar: bool) -> Controls {
    let regions = regions(rect, title_height);
    let stroke = egui::Stroke::new(1.0_f32, Color32::from_gray(210));
    ui.painter().line_segment([
        rect.left_top() + egui::vec2(12.0, 6.0),
        rect.right_bottom() - egui::vec2(8.0, 8.0),
    ], stroke);
    let rows = button(ui, regions.rows, "row_menu_button", false, t("Rows menu", "行菜单"));
    let columns = button(ui, regions.columns, "column_menu_button", false, t("Columns menu", "列菜单"));
    for center in [regions.rows.center(), regions.columns.center()] {
        ui.painter().add(egui::Shape::convex_polygon(vec![
            center+egui::vec2(-3.0,-2.0),center+egui::vec2(3.0,-2.0),center+egui::vec2(0.0,2.0),
        ],Color32::from_rgb(176,48,48),egui::Stroke::NONE));
    }
    let statistics_response = button(ui,regions.statistics,"header_statistics_button",statistics,
        if statistics {t("Hide Header Statistics","隐藏标题统计量")} else {t("Show Header Statistics","显示标题统计量")});
    ui.painter().text(regions.statistics.center(),egui::Align2::CENTER_CENTER,"Σ",
        egui::TextStyle::Body.resolve(ui.style()),Color32::from_gray(80));
    let graphs_response = button(ui,regions.graphs,"header_graphs_button",graphs,
        if graphs {t("Hide Header Graphs","隐藏标题图形")} else {t("Show Header Graphs","显示标题图形")});
    let origin = regions.graphs.left_top()+egui::vec2(3.0,2.0);
    ui.painter().line_segment([origin,origin+egui::vec2(0.0,10.0)],stroke);
    for (i,width) in [7.0,9.0,5.0].iter().enumerate() {
        ui.painter().rect_filled(Rect::from_min_size(origin+egui::vec2(1.0,i as f32*3.0),egui::vec2(*width,2.0)),0.0,
            if graphs {Color32::from_rgb(113,145,134)} else {Color32::from_gray(158)});
    }
    let sidebar_response = button(ui,regions.sidebar,"table_sidebar_button",sidebar,
        if sidebar {t("Hide Left Panel","隐藏左面板")} else {t("Show Left Panel","显示左面板")});
    let center=regions.sidebar.center();
    let direction=if sidebar {-1.0} else {1.0};
    ui.painter().add(egui::Shape::convex_polygon(vec![
        center+egui::vec2(4.0*direction,0.0),center+egui::vec2(-3.0*direction,-4.0),
        center+egui::vec2(-3.0*direction,4.0),
    ],Color32::WHITE,egui::Stroke::new(1.0_f32,Color32::from_gray(145))));
    Controls { rows, columns, statistics:statistics_response, graphs:graphs_response, sidebar:sidebar_response }
}
