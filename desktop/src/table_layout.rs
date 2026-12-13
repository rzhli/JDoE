//! Shared column sizing for the spreadsheet and Excel preview.
use crate::{native, payload::Value};
use eframe::egui;
use std::borrow::Cow;

pub const AUTO_WIDTH_MIN: f32 = 55.0;
pub const AUTO_WIDTH_MAX: f32 = 640.0;

/// Keep width measurements identical to the numeric text painted in cells.
pub fn display_cell(value: &str, numeric: bool) -> Cow<'_, str> {
    if numeric && value.len() > 12 {
        if let Some(n) = value.parse::<f64>().ok().filter(|n| n.is_finite()) {
            return Cow::Owned(if n != 0.0 && !(0.0001..1_000_000.0).contains(&n.abs()) {
                format!("{n:.5e}")
            } else {
                format!("{n:.6}").trim_end_matches('0').trim_end_matches('.').to_owned()
            });
        }
    }
    Cow::Borrowed(value)
}

pub fn fit_values<'a>(ctx: &egui::Context, minimum: f32, values: impl IntoIterator<Item=&'a str>, numeric: bool) -> f32 {
    let font = egui::TextStyle::Body.resolve(&ctx.style());
    ctx.fonts_mut(|fonts| {
        let mut width = minimum;
        for value in values {
            let text = display_cell(value, numeric);
            width = width.max(fonts.layout_no_wrap(text.into_owned(), font.clone(), egui::Color32::BLACK).size().x + 16.0);
            if width >= AUTO_WIDTH_MAX { break; }
        }
        width.ceil().clamp(AUTO_WIDTH_MIN, AUTO_WIDTH_MAX)
    })
}

pub fn fit_header(ctx: &egui::Context, name: &str) -> f32 {
    fit_values(ctx, AUTO_WIDTH_MIN, [name], false)
}

/// egui_extras 0.33 reads its built-in double click using a different ID from
/// the actual separator. Read the real separator response and size explicitly;
/// this also supports cells painted directly instead of measuring Label widgets.
pub fn header_boundary_double_clicked(ui: &egui::Ui, table_id: egui::Id, column: usize, header_height: f32) -> bool {
    ui.is_enabled() && ui.ctx().read_response(table_id.with("resize_column").with(column))
        .is_some_and(|response| response.double_clicked() && response.interact_pointer_pos()
            .is_some_and(|pos| (ui.cursor().top()..=ui.cursor().top()+header_height).contains(&pos.y)))
}

/// True while the user is actively dragging or just finished dragging a column's right border.
pub fn header_boundary_dragged(ui: &egui::Ui, table_id: egui::Id, column: usize) -> bool {
    ui.is_enabled() && ui.ctx().read_response(table_id.with("resize_column").with(column))
        .is_some_and(|response| response.dragged() || response.drag_stopped())
}

/// Larger tables stream one column in bounded batches. Offscreen pages count
/// too, without replacing the displayed page or requesting every other column.
pub struct ColumnAutoFit {
    pub column: String,
    pub generation: u64,
    pub width: f32,
    numeric: bool,
    offset: u64,
}

impl ColumnAutoFit {
    pub fn new(ctx: &egui::Context, column: String, generation: u64, numeric: bool) -> Self {
        Self { width: fit_header(ctx, &column), column, generation, numeric, offset: 0 }
    }
    pub fn request(&self) -> Value {
        native!({"op":"column_width_values","column":self.column,"table_generation":self.generation,
            "offset":self.offset,"limit":1000})
    }
    pub fn receive(&mut self, ctx: &egui::Context, data: &Value) -> Result<bool, &'static str> {
        if data["column"] != self.column.as_str() || data["table_generation"].as_u64() != Some(self.generation)
            || data["offset"].as_u64() != Some(self.offset) { return Err("Stale column sizing response"); }
        let (Some(values), Some(next), Some(total)) = (data["values"].as_array(), data["next_offset"].as_u64(), data["total"].as_u64())
            else { return Err("Invalid column sizing response"); };
        if values.iter().any(|v| v.as_str().is_none()) || next > total
            || next != self.offset + values.len() as u64 || (next == self.offset && next < total) {
            return Err("Invalid column sizing range");
        }
        self.width = fit_values(ctx, self.width, values.iter().map(|v| v.as_str().unwrap()), self.numeric);
        self.offset = next;
        Ok(next == total || self.width >= AUTO_WIDTH_MAX)
    }
}
