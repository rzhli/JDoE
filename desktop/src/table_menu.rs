//! Tables menu as shown in the reference recording. Parameter dialogs are a subsequent pass.
use crate::{i18n::t, icons::Icon};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Command {
    Summary,
    Subset,
    Sort,
    Stack,
    Split,
    Transpose,
    Join,
    Update,
    Concatenate,
    QueryBuilder,
    MissingPattern,
    Compare,
    Anonymize,
}

impl Command {
    pub const ALL: [Self; 13] = [
        Self::Summary,
        Self::Subset,
        Self::Sort,
        Self::Stack,
        Self::Split,
        Self::Transpose,
        Self::Join,
        Self::Update,
        Self::Concatenate,
        Self::QueryBuilder,
        Self::MissingPattern,
        Self::Compare,
        Self::Anonymize,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Self::Summary => t("Summary", "汇总"),
            Self::Subset => t("Subset", "子集"),
            Self::Sort => t("Sort", "排序"),
            Self::Stack => t("Stack", "堆叠"),
            Self::Split => t("Split", "拆分"),
            Self::Transpose => t("Transpose", "转置"),
            Self::Join => t("Join", "连接"),
            Self::Update => t("Update", "更新"),
            Self::Concatenate => t("Concatenate", "拼接"),
            Self::QueryBuilder => t("QingFeng Query Builder", "QingFeng 查询生成器"),
            Self::MissingPattern => t("Missing Data Pattern", "缺失数据模式"),
            Self::Compare => t("Compare Data Tables", "比较数据表"),
            Self::Anonymize => t("Anonymize", "匿名"),
        }
    }

    pub fn icon(self) -> Icon {
        match self {
            Self::QueryBuilder => Icon::Database,
            Self::Compare => Icon::Search,
            Self::MissingPattern => Icon::Filter,
            _ => Icon::NewTable,
        }
    }

    pub fn separator_before(self) -> bool {
        matches!(self, Self::Subset | Self::Join | Self::MissingPattern)
    }

    pub fn paint(self, painter: &eframe::egui::Painter, rect: eframe::egui::Rect) {
        use eframe::egui::{Color32, Stroke, pos2, vec2};
        if matches!(
            self,
            Self::QueryBuilder | Self::Compare | Self::MissingPattern
        ) {
            crate::icons::paint(painter, rect, self.icon());
            return;
        }
        if self == Self::Anonymize {
            return;
        }
        let blue = Color32::from_rgb(60, 83, 138);
        let red = Color32::from_rgb(175, 53, 84);
        let grid = |origin, width, height| {
            let r = eframe::egui::Rect::from_min_size(origin, vec2(width, height));
            painter.rect_filled(r, 0.0, Color32::from_gray(248));
            for i in 0..=2 {
                painter.vline(
                    r.left() + width * i as f32 / 2.0,
                    r.y_range(),
                    Stroke::new(0.8_f32, blue),
                );
                painter.hline(
                    r.x_range(),
                    r.top() + height * i as f32 / 2.0,
                    Stroke::new(0.8_f32, blue),
                );
            }
        };
        match self {
            Self::Stack | Self::Split | Self::Concatenate => {
                grid(rect.min + vec2(1.0, 1.0), 13.0, 5.0);
                grid(rect.min + vec2(1.0, 10.0), 13.0, 5.0);
                painter.line_segment(
                    [rect.min + vec2(4.0, 8.0), rect.min + vec2(11.0, 8.0)],
                    Stroke::new(1.5_f32, red),
                );
            }
            Self::Transpose => {
                grid(rect.min + vec2(1.0, 1.0), 6.0, 10.0);
                grid(rect.min + vec2(7.0, 9.0), 8.0, 6.0);
                painter.line_segment(
                    [rect.min + vec2(9.0, 2.0), rect.min + vec2(14.0, 7.0)],
                    Stroke::new(1.5_f32, red),
                );
            }
            _ => {
                grid(rect.min + vec2(1.0, 1.0), 5.0, 13.0);
                grid(rect.min + vec2(10.0, 4.0), 5.0, 10.0);
                let y = if self == Self::Sort { 3.0 } else { 8.0 };
                painter.line_segment(
                    [
                        pos2(rect.left() + 7.0, rect.top() + y),
                        pos2(rect.left() + 9.0, rect.top() + y),
                    ],
                    Stroke::new(1.5_f32, red),
                );
            }
        }
    }
}
