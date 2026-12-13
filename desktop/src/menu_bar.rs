//! Drop-down menus laid out like the reference recording: an icon gutter that
//! appears only when a popup has icons or check marks, a left-aligned shortcut
//! column, chevrons for cascades, thin separators and a rounded hover row.
//! Glyphs are independently drawn vectors; no reference artwork is used.
use crate::{i18n::t, icons::Icon, table_menu::Command};
use eframe::egui::{
    self, Color32, Painter, Rect, Sense, Shape, Stroke, StrokeKind, Ui, WidgetInfo, WidgetType,
    pos2, vec2,
};

/// What a menu entry does. Entries without a command are drawn disabled.
pub enum Cmd {
    NewTable,
    NewScript(bool),
    Database,
    Open,
    QuickOpen,
    ImportMultiple,
    PublishToFile,
    PrintPreview,
    PageSetup,
    Close,
    Save,
    SaveAs,
    Revert,
    Export,
    Preferences,
    Recent(String),
    SaveSessionScript,
    Quit,
    Undo,
    Redo,
    Cut,
    Copy,
    CopyAsText,
    CopyFullPrecision,
    CopyWithColumnNames,
    Paste,
    PasteWithColumnNames,
    ClearSelection,
    EditActiveCell,
    SaveSelectionAs,
    OpenFind {
        replace: bool,
        goto_line: bool,
    },
    FindStep {
        backward: bool,
    },
    ReplaceStep {
        all: bool,
        and_next: bool,
    },
    UseSelectionForFind {
        for_replace: bool,
    },
    ScriptImportAsData,
    ScriptCommentToggle,
    ScriptReformat,
    ScriptBalance,
    ScriptToggleFold,
    ScriptSnippets {
        creating: bool,
    },
    ScriptDebug,
    ScriptStopDebug,
    RunningQueries,
    CustomizeMenus,
    CombineWindows,
    MoveToProject,
    OpenHelp(crate::productivity_dialogs::HelpTab),
    HelpTool,
    ReportProperties,
    SelectTool(crate::workspace_tools::ToolMode),
    OpenStarter,
    RecallLastPlatform,
    ToggleStatusBar,
    ToggleThumbnailPanel,
    ToggleToolbarLabels,
    RestoreToolbars,
    RevertFactoryDefaults,
    NewDataView,
    RevealAll,
    BringAllForward,
    ArrangeSelectCurrent,
    ArrangeSelectAll,
    ArrangeClearSelection,
    ArrangeSelected,
    ArrangeWithData,
    SetTableTitle,
    MoveToBack,
    #[allow(dead_code)]
    Platform(crate::workspace_tools::PlatformAction),
    Table(Command),
    Row(crate::row_menu::RowMenuAction),
    Col(crate::column_menu::Action),
    Sort {
        column: String,
        descending: bool,
    },
    CustomDesign,
    AugmentDesign,
    EasyDoe,
    ScreeningDesign,
    ScreeningFit,
    EvaluateDesign,
    CompareDesigns,
    ClassicalDoe(crate::classical_doe::ClassicalKind),
    SampleSize(&'static str),
    BayesOptSimulator,
    Doc(crate::documents::DocKind),
    RunActiveScript,
    CaptureJournal,
    CaptureNotebook,
    Launch(&'static str),
    LaunchControlChart(&'static str),
    LaunchFitModel(&'static str),
    OcCurves,
    Home,
    Log,
    Redraw,
    Zoom(f32),
    Focus(crate::window_list::Target),
    CloseAll,
    MinimizeAll,
    RestoreAll,
    HideCurrent,
    Unhide(crate::window_list::Target),
    UnhideAll,
    Samples,
    About,
}

#[derive(Clone, Copy, PartialEq)]
pub enum Mark {
    None,
    Check,
    Bullet,
    /// An unselected member of a radio group: the column stays reserved.
    Space,
}

#[derive(Clone, Copy)]
pub enum Glyph {
    None,
    Icon(Icon),
    Table(Command),
    Swatch(Color32),
    NoSign,
    Mask,
    Tag,
    Pin,
    Pencil,
    Manager,
    Letter(char),
    Design,
    Curve,
    Scale,
    Checklist,
    Hist,
    Scatter,
    Grid,
    Doc,
    Lines,
    Tree,
    Net,
    Cluster,
    Bars,
    Control,
    Wave,
    Surface,
    Contour,
    Ternary,
    Bubble,
    Parallel,
    Decay,
    Blocks,
    Window,
    Info,
    Helix,
    Lasso,
    // Dedicated DOE glyphs
    DoeCustom,
    DoeAugment,
    DoeEasy,
    DoeDsd,
    FitDsd,
    DoeScreening,
    HalfNormal,
    DoeRsm,
    DoeCube,
    DoeTaguchi,
    ChoiceCards,
    MaxDiff,
    CoveringArray,
    SpaceFilling,
    AltStress,
    NonlinearCurve,
    BibdBlocks,
    GaugeDial,
    GoSsd,
    // Dedicated Analyze glyphs
    Forest,
    BoostedTree,
    Knn,
    NaiveBayes,
    Svm,
    ValidationCol,
    FormulaDepot,
    FunctionalCurves,
    BayesOpt,
    Forecast,
    Outliers,
    MissingGrid,
    PatternGrid,
    AssocNetwork,
    ProcessHistory,
    CorrMatrix,
    PcaAxes,
    SemPath,
    MdsMap,
    StackedProfile,
    Capability,
    Pareto,
    Fishbone,
    SpecLimits,
    StepMcf,
    RepairLoop,
    Uplift,
}

pub struct Item {
    pub label: String,
    pub key: &'static str,
    pub glyph: Glyph,
    pub mark: Mark,
    pub enabled: bool,
    pub cmd: Option<Cmd>,
    pub sub: Option<Vec<Node>>,
}

pub enum Node {
    Sep,
    Item(Item),
}

/// A separator line between groups of entries.
pub struct Sep;

impl From<Sep> for Node {
    fn from(_: Sep) -> Self {
        Node::Sep
    }
}
impl From<Item> for Node {
    fn from(item: Item) -> Self {
        Node::Item(item)
    }
}

/// Build a node list from items and `Sep` markers.
#[macro_export]
macro_rules! nodes {
    ($($e:expr),* $(,)?) => { vec![$($crate::menu_bar::Node::from($e)),*] };
}

pub fn item(english: &'static str, chinese: &'static str) -> Item {
    text(t(english, chinese))
}

pub fn text(label: impl Into<String>) -> Item {
    Item {
        label: label.into(),
        key: "",
        glyph: Glyph::None,
        mark: Mark::None,
        enabled: true,
        cmd: None,
        sub: None,
    }
}

impl Item {
    pub fn key(mut self, key: &'static str) -> Self {
        self.key = key;
        self
    }
    pub fn glyph(mut self, glyph: Glyph) -> Self {
        self.glyph = glyph;
        self
    }
    pub fn icon(self, icon: Icon) -> Self {
        self.glyph(Glyph::Icon(icon))
    }
    pub fn mark(mut self, mark: Mark) -> Self {
        self.mark = mark;
        self
    }
    pub fn checked(self, on: bool) -> Self {
        self.mark(if on { Mark::Check } else { Mark::None })
    }
    pub fn cmd(mut self, cmd: Cmd) -> Self {
        self.cmd = Some(cmd);
        self
    }
    /// The entry is available only while `condition` holds.
    pub fn when(mut self, condition: bool) -> Self {
        self.enabled &= condition;
        self
    }
    pub fn sub(mut self, nodes: Vec<Node>) -> Self {
        self.sub = Some(nodes);
        self
    }
    fn active(&self) -> bool {
        self.enabled && (self.cmd.is_some() || self.sub.is_some())
    }
}

const ROW: f32 = 23.0;
const SEPARATOR: f32 = 5.0;
const GUTTER: f32 = 22.0;
const PLAIN: f32 = 8.0;
const MARK: f32 = 18.0;
const KEY_GAP: f32 = 26.0;
const CHEVRON: f32 = 18.0;
const TRAILING: f32 = 12.0;

/// Draw one popup and return the command of the entry that was clicked.
pub fn show(ui: &mut Ui, nodes: Vec<Node>) -> Option<Cmd> {
    ui.spacing_mut().item_spacing = vec2(0.0, 0.0);
    let font = egui::TextStyle::Button.resolve(ui.style());
    let strong = Color32::from_gray(28);
    let weak = Color32::from_gray(160);
    let items = || {
        nodes.iter().filter_map(|n| match n {
            Node::Item(item) => Some(item),
            Node::Sep => None,
        })
    };
    let width_of = |ui: &Ui, s: &str| {
        ui.painter()
            .layout_no_wrap(s.to_owned(), font.clone(), strong)
            .size()
            .x
    };
    let plain = |i: &Item| matches!(i.glyph, Glyph::None);
    let gutter = items().any(|i| !plain(i) || i.mark != Mark::None);
    let left = if gutter { GUTTER } else { PLAIN };
    // A marked entry that also has a picture shows both, one column further in.
    let indent = |i: &Item| {
        if i.mark != Mark::None && !plain(i) {
            MARK
        } else {
            0.0
        }
    };
    let label_width = items()
        .map(|i| indent(i) + width_of(ui, &i.label))
        .fold(0.0, f32::max);
    let key_width = items()
        .filter(|i| !i.key.is_empty())
        .map(|i| width_of(ui, i.key))
        .fold(0.0, f32::max);
    let cascade = items().any(|i| i.sub.is_some());
    let key_x = left + label_width + KEY_GAP;
    let width = (left
        + label_width
        + if key_width > 0.0 {
            KEY_GAP + key_width
        } else {
            0.0
        }
        + if cascade { CHEVRON } else { 0.0 }
        + TRAILING)
        .max(96.0);
    let mut chosen = None;
    for node in nodes {
        let item = match node {
            Node::Sep => {
                let (rect, _) = ui.allocate_exact_size(vec2(width, SEPARATOR), Sense::hover());
                ui.painter().hline(
                    rect.x_range(),
                    rect.center().y,
                    Stroke::new(1.0_f32, Color32::from_gray(228)),
                );
                continue;
            }
            Node::Item(item) => item,
        };
        let active = item.active();
        let (rect, response) = ui.allocate_exact_size(
            vec2(width, ROW),
            if active {
                Sense::click()
            } else {
                Sense::hover()
            },
        );
        let label = item.label.clone();
        response.widget_info(|| WidgetInfo::labeled(WidgetType::Button, active, &label));
        let open = item.sub.is_some()
            && egui::containers::menu::MenuState::from_ui(ui, |state, _| {
                state.open_item
                    == Some(egui::containers::menu::SubMenu::id_from_widget_id(
                        response.id,
                    ))
            });
        if ui.is_rect_visible(rect) {
            let painter = ui.painter();
            if active && (response.hovered() || open) {
                painter.rect_filled(rect, 4.0, Color32::from_gray(231));
            }
            let color = if active { strong } else { weak };
            let middle = rect.center().y;
            let shift = indent(&item);
            if gutter {
                let spot =
                    Rect::from_center_size(pos2(rect.left() + 11.0, middle), vec2(16.0, 16.0));
                match item.mark {
                    Mark::Check => {
                        painter.add(Shape::line(
                            vec![
                                spot.center() + vec2(-4.0, 0.0),
                                spot.center() + vec2(-1.2, 3.0),
                                spot.center() + vec2(4.2, -3.6),
                            ],
                            Stroke::new(1.4_f32, color),
                        ));
                    }
                    Mark::Bullet => {
                        painter.circle_filled(spot.center(), 2.2, color);
                    }
                    Mark::None | Mark::Space => {}
                }
                if !plain(&item) {
                    let mut target = painter.clone();
                    if !active {
                        target.set_opacity(0.45);
                    }
                    paint(&target, spot.translate(vec2(shift, 0.0)), item.glyph);
                }
            }
            let galley = painter.layout_no_wrap(item.label.clone(), font.clone(), color);
            let y = middle - galley.size().y / 2.0;
            painter.galley(pos2(rect.left() + left + shift, y), galley, color);
            if !item.key.is_empty() {
                let galley = painter.layout_no_wrap(item.key.to_owned(), font.clone(), color);
                painter.galley(pos2(rect.left() + key_x, y), galley, color);
            }
            if item.sub.is_some() {
                let x = rect.right() - 10.0;
                painter.add(Shape::line(
                    vec![
                        pos2(x - 2.5, middle - 4.0),
                        pos2(x + 1.5, middle),
                        pos2(x - 2.5, middle + 4.0),
                    ],
                    Stroke::new(1.1_f32, color),
                ));
            }
        }
        if !active {
            continue;
        }
        if let Some(children) = item.sub {
            let inner =
                egui::containers::menu::SubMenu::new().show(ui, &response, |ui| show(ui, children));
            if let Some(command) = inner.and_then(|r| r.inner) {
                chosen = Some(command);
            }
        } else if response.clicked() {
            chosen = item.cmd;
            ui.close();
        }
    }
    chosen
}

/// Paint a 16-point glyph. Shapes are schematic and drawn here from scratch.
pub fn paint(painter: &Painter, rect: Rect, glyph: Glyph) {
    let p = |x: f32, y: f32| pos2(rect.left() + x, rect.top() + y);
    let r = |x: f32, y: f32, w: f32, h: f32| Rect::from_min_size(p(x, y), vec2(w, h));
    let blue = Color32::from_rgb(52, 104, 168);
    let red = Color32::from_rgb(200, 62, 62);
    let green = Color32::from_rgb(88, 160, 80);
    let gold = Color32::from_rgb(232, 176, 60);
    let violet = Color32::from_rgb(150, 96, 180);
    let gray = Color32::from_rgb(110, 122, 132);
    let pale = Color32::from_rgb(240, 245, 249);
    let line = |points: &[(f32, f32)], color: Color32, width: f32| {
        painter.add(Shape::line(
            points.iter().map(|&(x, y)| p(x, y)).collect(),
            Stroke::new(width, color),
        ));
    };
    let dot = |x: f32, y: f32, radius: f32, color: Color32| {
        painter.circle_filled(p(x, y), radius, color);
    };
    let axes = || line(&[(1.5, 1.0), (1.5, 14.5), (15.0, 14.5)], gray, 1.0);
    match glyph {
        Glyph::None => {}
        Glyph::Icon(icon) => crate::icons::paint(painter, rect, icon),
        Glyph::Table(command) => command.paint(painter, rect),
        Glyph::Swatch(color) => {
            painter.rect_filled(r(2.0, 2.0, 12.0, 12.0), 2.0, color);
        }
        Glyph::NoSign => {
            painter.circle_stroke(p(8.0, 8.0), 5.6, Stroke::new(1.8_f32, red));
            line(&[(4.2, 4.2), (11.8, 11.8)], red, 1.8);
        }
        Glyph::Mask => {
            painter.rect_filled(r(1.0, 5.0, 14.0, 6.5), 3.0, Color32::from_gray(60));
            for x in [5.0, 11.0] {
                painter.add(Shape::ellipse_filled(p(x, 8.2), vec2(2.1, 1.5), pale));
            }
        }
        Glyph::Tag => {
            painter.add(Shape::convex_polygon(
                vec![
                    p(1.0, 8.0),
                    p(5.0, 3.5),
                    p(15.0, 3.5),
                    p(15.0, 12.5),
                    p(5.0, 12.5),
                ],
                gold,
                Stroke::NONE,
            ));
            dot(5.5, 8.0, 1.2, pale);
        }
        Glyph::Pin => {
            dot(8.0, 6.0, 3.6, Color32::from_gray(60));
            painter.add(Shape::convex_polygon(
                vec![p(5.0, 8.0), p(11.0, 8.0), p(8.0, 14.5)],
                Color32::from_gray(60),
                Stroke::NONE,
            ));
            dot(8.0, 6.0, 1.3, pale);
        }
        Glyph::Pencil => {
            line(&[(3.0, 13.0), (12.0, 4.0)], gray, 3.0);
            line(&[(11.5, 4.5), (13.5, 2.5)], red, 3.0);
            line(&[(1.5, 14.5), (3.5, 12.5)], Color32::from_gray(40), 1.6);
        }
        Glyph::Manager => {
            for y in [3.0, 8.0, 13.0] {
                line(&[(1.5, y), (7.5, y)], gray, 1.6);
            }
            painter.rect_stroke(
                r(9.5, 3.0, 5.0, 10.0),
                1.0,
                Stroke::new(1.2_f32, Color32::from_gray(50)),
                StrokeKind::Inside,
            );
            dot(12.0, 8.0, 1.3, Color32::from_gray(50));
        }
        Glyph::Letter(letter) => {
            dot(8.0, 8.0, 6.8, blue);
            painter.text(
                p(8.0, 8.0),
                egui::Align2::CENTER_CENTER,
                letter,
                egui::FontId::proportional(10.0),
                Color32::WHITE,
            );
        }
        Glyph::Design => {
            painter.rect_stroke(
                r(3.0, 3.0, 10.0, 10.0),
                0.0,
                Stroke::new(1.2_f32, blue),
                StrokeKind::Middle,
            );
            for (x, y) in [
                (3.0, 3.0),
                (13.0, 3.0),
                (3.0, 13.0),
                (13.0, 13.0),
                (8.0, 8.0),
            ] {
                dot(x, y, 1.8, red);
            }
        }
        Glyph::Curve => {
            axes();
            line(
                &[
                    (2.5, 13.0),
                    (5.0, 12.0),
                    (8.0, 9.0),
                    (11.0, 5.0),
                    (14.0, 2.5),
                ],
                blue,
                1.5,
            );
        }
        Glyph::Scale => {
            line(&[(8.0, 2.0), (8.0, 14.0)], gray, 1.2);
            line(&[(2.5, 4.5), (13.5, 4.5)], gray, 1.2);
            line(&[(5.0, 14.0), (11.0, 14.0)], gray, 1.4);
            for x in [2.5, 13.5] {
                painter.add(Shape::convex_polygon(
                    vec![p(x - 2.2, 9.5), p(x + 2.2, 9.5), p(x, 5.0)],
                    gold,
                    Stroke::NONE,
                ));
            }
        }
        Glyph::Checklist => {
            painter.rect_stroke(
                r(2.0, 2.0, 12.0, 12.0),
                1.0,
                Stroke::new(1.0_f32, gray),
                StrokeKind::Inside,
            );
            line(&[(4.0, 8.0), (6.5, 10.5), (11.5, 4.5)], green, 1.6);
        }
        Glyph::Hist => {
            for (y, w, color) in [(2.0, 8.0, green), (6.5, 12.0, green), (11.0, 5.0, blue)] {
                painter.rect_filled(r(2.0, y, w, 3.2), 0.0, color);
            }
        }
        Glyph::Scatter => {
            axes();
            for (x, y) in [
                (4.0, 11.0),
                (6.5, 8.5),
                (8.5, 9.5),
                (10.5, 5.5),
                (13.0, 4.0),
            ] {
                dot(x, y, 1.2, blue);
            }
        }
        Glyph::Grid => {
            painter.rect_filled(r(1.5, 2.0, 13.0, 3.0), 0.0, gray);
            painter.rect_stroke(
                r(1.5, 2.0, 13.0, 12.0),
                0.0,
                Stroke::new(1.0_f32, gray),
                StrokeKind::Inside,
            );
            for y in [8.0, 11.0] {
                line(&[(1.5, y), (14.5, y)], gray, 0.8);
            }
            for x in [6.0, 10.5] {
                line(&[(x, 5.0), (x, 14.0)], gray, 0.8);
            }
        }
        Glyph::Doc => {
            painter.rect_filled(r(3.0, 1.5, 10.0, 13.0), 1.0, pale);
            painter.rect_stroke(
                r(3.0, 1.5, 10.0, 13.0),
                1.0,
                Stroke::new(1.0_f32, gray),
                StrokeKind::Inside,
            );
            for y in [5.0, 8.0, 11.0] {
                line(&[(5.0, y), (11.0, y)], blue, 1.0);
            }
        }
        Glyph::Lines => {
            for (y, color) in [(3.0, green), (8.0, blue), (13.0, green)] {
                line(&[(2.0, y), (14.0, 8.0)], color, 1.3);
            }
            painter.add(Shape::convex_polygon(
                vec![p(11.0, 5.5), p(15.0, 8.0), p(11.0, 10.5)],
                green,
                Stroke::NONE,
            ));
        }
        Glyph::Tree => {
            line(&[(8.0, 3.0), (4.0, 8.0)], gray, 1.0);
            line(&[(8.0, 3.0), (12.0, 8.0)], gray, 1.0);
            line(&[(12.0, 8.0), (10.0, 13.0)], gray, 1.0);
            line(&[(12.0, 8.0), (14.0, 13.0)], gray, 1.0);
            dot(8.0, 3.0, 2.0, blue);
            dot(4.0, 8.0, 2.0, red);
            dot(12.0, 8.0, 2.0, blue);
            dot(10.0, 13.0, 1.7, red);
            dot(14.0, 13.0, 1.7, green);
        }
        Glyph::Net => {
            for y in [3.0, 8.0, 13.0] {
                line(&[(3.0, y), (9.0, 5.5)], gray, 0.7);
                line(&[(3.0, y), (9.0, 10.5)], gray, 0.7);
                dot(3.0, y, 1.6, blue);
            }
            for y in [5.5, 10.5] {
                line(&[(9.0, y), (14.0, 8.0)], gray, 0.7);
                dot(9.0, y, 1.8, green);
            }
            dot(14.0, 8.0, 1.8, red);
        }
        Glyph::Cluster => {
            for (x, y, color) in [
                (4.0, 4.0, red),
                (6.0, 6.0, red),
                (3.5, 7.0, red),
                (11.0, 5.0, blue),
                (13.0, 7.0, blue),
                (7.0, 12.0, green),
                (10.0, 12.5, green),
                (9.0, 10.0, green),
            ] {
                dot(x, y, 1.3, color);
            }
        }
        Glyph::Bars => {
            axes();
            for (x, h, color) in [
                (3.0, 11.0, blue),
                (6.5, 7.5, red),
                (10.0, 5.0, green),
                (13.0, 2.5, gold),
            ] {
                painter.rect_filled(r(x, 14.0 - h, 2.4, h), 0.0, color);
            }
        }
        Glyph::Control => {
            for y in [3.0, 13.0] {
                line(&[(1.0, y), (15.0, y)], red, 0.8);
            }
            line(&[(1.0, 8.0), (15.0, 8.0)], green, 0.8);
            line(
                &[
                    (1.5, 9.0),
                    (4.0, 6.0),
                    (6.5, 10.0),
                    (9.0, 5.0),
                    (11.5, 9.5),
                    (14.5, 7.0),
                ],
                blue,
                1.2,
            );
        }
        Glyph::Wave => {
            axes();
            line(
                &[
                    (2.5, 9.0),
                    (4.5, 5.0),
                    (6.5, 11.0),
                    (8.5, 4.0),
                    (10.5, 10.0),
                    (12.5, 6.0),
                    (14.5, 8.0),
                ],
                red,
                1.2,
            );
        }
        Glyph::Surface => {
            painter.add(Shape::convex_polygon(
                vec![p(1.5, 10.0), p(8.0, 4.0), p(14.5, 8.0), p(8.0, 14.0)],
                green,
                Stroke::new(0.8_f32, gray),
            ));
            line(&[(4.8, 7.0), (11.2, 11.0)], pale, 0.8);
            line(&[(4.8, 12.0), (11.2, 6.0)], pale, 0.8);
        }
        Glyph::Contour => {
            painter.add(Shape::ellipse_filled(p(8.0, 8.0), vec2(6.8, 5.6), gold));
            painter.add(Shape::ellipse_filled(p(8.5, 8.0), vec2(4.2, 3.4), red));
            painter.add(Shape::ellipse_filled(p(9.0, 8.0), vec2(1.8, 1.4), violet));
        }
        Glyph::Ternary => {
            line(
                &[(8.0, 2.0), (14.5, 13.5), (1.5, 13.5), (8.0, 2.0)],
                blue,
                1.2,
            );
            for (x, y, color) in [(8.0, 9.5, red), (6.0, 11.5, green), (10.0, 11.5, green)] {
                dot(x, y, 1.3, color);
            }
        }
        Glyph::Bubble => {
            dot(5.0, 10.0, 3.6, blue);
            dot(11.0, 6.0, 2.8, red);
            dot(12.0, 12.0, 1.8, green);
        }
        Glyph::Parallel => {
            for x in [2.5, 8.0, 13.5] {
                line(&[(x, 2.0), (x, 14.0)], gray, 0.9);
            }
            line(&[(2.5, 4.0), (8.0, 11.0), (13.5, 5.0)], blue, 1.1);
            line(&[(2.5, 12.0), (8.0, 5.0), (13.5, 10.0)], red, 1.1);
        }
        Glyph::Decay => {
            axes();
            line(
                &[
                    (2.5, 2.5),
                    (4.5, 6.5),
                    (7.0, 9.5),
                    (10.0, 11.5),
                    (14.5, 12.8),
                ],
                violet,
                1.5,
            );
        }
        Glyph::Blocks => {
            for (x, y, color) in [(1.5, 6.0, blue), (10.5, 2.5, blue), (10.5, 9.5, blue)] {
                painter.rect_filled(r(x, y, 4.5, 4.0), 0.5, color);
            }
            line(
                &[(6.0, 8.0), (8.5, 8.0), (8.5, 4.5), (10.5, 4.5)],
                gray,
                0.9,
            );
            line(&[(8.5, 8.0), (8.5, 11.5), (10.5, 11.5)], gray, 0.9);
        }
        Glyph::Window => {
            painter.rect_filled(r(1.5, 2.5, 13.0, 11.0), 1.0, pale);
            painter.rect_filled(r(1.5, 2.5, 13.0, 3.0), 1.0, blue);
            painter.rect_stroke(
                r(1.5, 2.5, 13.0, 11.0),
                1.0,
                Stroke::new(1.0_f32, gray),
                StrokeKind::Inside,
            );
        }
        Glyph::Info => {
            dot(8.0, 8.0, 7.0, Color32::from_rgb(40, 120, 210));
            painter.text(
                p(8.0, 8.0),
                egui::Align2::CENTER_CENTER,
                "?",
                egui::FontId::proportional(11.0),
                Color32::WHITE,
            );
        }
        Glyph::Helix => {
            line(
                &[(4.0, 1.5), (12.0, 6.0), (4.0, 10.5), (12.0, 14.5)],
                red,
                1.2,
            );
            line(
                &[(12.0, 1.5), (4.0, 6.0), (12.0, 10.5), (4.0, 14.5)],
                gray,
                1.2,
            );
        }
        Glyph::Lasso => {
            painter.add(Shape::ellipse_stroke(
                p(8.5, 6.5),
                vec2(5.5, 4.0),
                Stroke::new(1.2_f32, blue),
            ));
            line(&[(5.0, 9.5), (3.5, 12.0), (5.5, 14.5)], blue, 1.2);
        }
        // --- Dedicated DOE glyphs ---
        Glyph::DoeCustom => {
            painter.add(Shape::convex_polygon(
                vec![p(3.0, 4.0), p(12.0, 2.0), p(14.0, 11.5), p(5.0, 13.5)],
                pale,
                Stroke::new(1.2_f32, blue),
            ));
            for (x, y, c) in [(3.0, 4.0, red), (12.0, 2.0, red), (14.0, 11.5, red), (8.5, 7.5, gold)] {
                dot(x, y, 1.6, c);
            }
        }
        Glyph::DoeAugment => {
            painter.rect_stroke(r(2.0, 4.0, 8.5, 9.5), 0.0, Stroke::new(1.1_f32, blue), StrokeKind::Middle);
            for (x, y) in [(2.0, 4.0), (10.5, 4.0), (2.0, 13.5), (10.5, 13.5)] {
                dot(x, y, 1.3, blue);
            }
            line(&[(12.2, 2.0), (12.2, 7.6)], green, 1.8);
            line(&[(9.4, 4.8), (15.0, 4.8)], green, 1.8);
        }
        Glyph::DoeEasy => {
            painter.rect_filled(r(1.5, 10.0, 4.0, 4.5), 1.0, blue);
            painter.rect_filled(r(6.0, 6.0, 4.0, 8.5), 1.0, green);
            painter.rect_filled(r(10.5, 2.0, 4.0, 12.5), 1.0, gold);
            line(&[(3.5, 8.0), (12.5, 1.8)], red, 1.0);
        }
        Glyph::DoeDsd => {
            painter.rect_stroke(r(2.5, 2.5, 11.0, 11.0), 0.0, Stroke::new(1.0_f32, gray), StrokeKind::Middle);
            for (x, y) in [(8.0, 2.5), (13.5, 8.0), (8.0, 13.5), (2.5, 8.0)] {
                dot(x, y, 1.5, blue);
            }
            dot(8.0, 8.0, 2.0, gold);
            dot(2.5, 2.5, 1.2, red);
            dot(13.5, 13.5, 1.2, red);
        }
        Glyph::FitDsd => {
            axes();
            for (x, h, c) in [(3.5, 10.5, blue), (7.0, 8.0, blue), (10.5, 3.0, gray), (13.2, 2.0, gray)] {
                painter.rect_filled(r(x, 14.0 - h, 2.2, h), 0.0, c);
            }
            line(&[(2.0, 8.2), (15.0, 8.2)], red, 1.0);
        }
        Glyph::DoeScreening => {
            painter.rect_stroke(r(2.5, 5.0, 8.0, 8.5), 0.0, Stroke::new(1.0_f32, blue), StrokeKind::Middle);
            painter.rect_stroke(r(5.5, 2.0, 8.0, 8.5), 0.0, Stroke::new(0.8_f32, gray), StrokeKind::Middle);
            // Half-fraction alternating vertices
            for (x, y) in [(2.5, 5.0), (10.5, 13.5), (13.5, 2.0), (5.5, 10.5)] {
                dot(x, y, 1.6, red);
            }
        }
        Glyph::HalfNormal => {
            axes();
            line(&[(2.0, 14.0), (13.5, 5.0)], gray, 1.0);
            for (x, y) in [(4.0, 12.6), (6.0, 11.1), (8.0, 9.6), (10.0, 8.0)] {
                dot(x, y, 1.1, blue);
            }
            dot(12.2, 3.8, 1.5, red);
            dot(14.0, 2.2, 1.5, red);
        }
        Glyph::DoeRsm => {
            painter.rect_stroke(r(4.0, 4.0, 8.0, 8.0), 0.0, Stroke::new(1.0_f32, blue), StrokeKind::Middle);
            for (x, y) in [(4.0, 4.0), (12.0, 4.0), (4.0, 12.0), (12.0, 12.0)] {
                dot(x, y, 1.2, blue);
            }
            // 4 axial star points + center
            for (x, y) in [(8.0, 1.5), (8.0, 14.5), (1.5, 8.0), (14.5, 8.0)] {
                dot(x, y, 1.4, red);
            }
            dot(8.0, 8.0, 1.6, gold);
        }
        Glyph::DoeCube => {
            // Isometric 3D full-factorial cube with all 8 vertices
            let front = [(2.5, 5.5), (10.0, 5.5), (10.0, 13.5), (2.5, 13.5), (2.5, 5.5)];
            let back = [(6.0, 2.2), (13.5, 2.2), (13.5, 10.2), (6.0, 10.2), (6.0, 2.2)];
            line(&back, gray, 0.9);
            for i in 0..4 {
                line(&[front[i], back[i]], gray, 0.9);
            }
            line(&front, blue, 1.1);
            for &(x, y) in &front[..4] {
                dot(x, y, 1.4, red);
            }
            for &(x, y) in &back[..4] {
                dot(x, y, 1.2, blue);
            }
        }
        Glyph::DoeTaguchi => {
            painter.rect_stroke(r(1.5, 2.0, 6.5, 12.0), 0.0, Stroke::new(1.0_f32, blue), StrokeKind::Inside);
            for y in [5.5, 9.0, 12.0] {
                line(&[(1.5, y), (8.0, y)], gray, 0.7);
            }
            painter.circle_stroke(p(11.8, 8.0), 3.6, Stroke::new(1.1_f32, red));
            dot(11.8, 8.0, 1.4, red);
        }
        Glyph::ChoiceCards => {
            painter.rect_filled(r(1.5, 3.0, 6.0, 10.0), 1.0, pale);
            painter.rect_stroke(r(1.5, 3.0, 6.0, 10.0), 1.0, Stroke::new(1.0_f32, blue), StrokeKind::Inside);
            painter.rect_filled(r(8.5, 3.0, 6.0, 10.0), 1.0, pale);
            painter.rect_stroke(r(8.5, 3.0, 6.0, 10.0), 1.0, Stroke::new(1.0_f32, gray), StrokeKind::Inside);
            line(&[(3.0, 8.2), (4.4, 9.8), (6.2, 6.2)], green, 1.4);
        }
        Glyph::MaxDiff => {
            // Upward green (Best) + downward red (Worst) arrows
            line(&[(5.0, 13.0), (5.0, 3.0)], green, 1.6);
            line(&[(2.5, 5.5), (5.0, 2.5), (7.5, 5.5)], green, 1.5);
            line(&[(11.0, 3.0), (11.0, 13.0)], red, 1.6);
            line(&[(8.5, 10.5), (11.0, 13.5), (13.5, 10.5)], red, 1.5);
        }
        Glyph::CoveringArray => {
            let cols = [blue, green, gold, red];
            for row in 0..3 {
                for col in 0..4 {
                    let c = cols[(row + col) % 4];
                    painter.rect_filled(
                        r(1.5 + col as f32 * 3.4, 2.5 + row as f32 * 4.0, 2.8, 3.2),
                        0.4,
                        c,
                    );
                }
            }
        }
        Glyph::SpaceFilling => {
            painter.rect_stroke(r(1.5, 1.5, 13.0, 13.0), 0.0, Stroke::new(1.0_f32, gray), StrokeKind::Inside);
            for g in [5.8, 10.2] {
                line(&[(g, 1.5), (g, 14.5)], Color32::from_gray(205), 0.7);
                line(&[(1.5, g), (14.5, g)], Color32::from_gray(205), 0.7);
            }
            for (x, y, c) in [(3.6, 12.2, blue), (8.0, 3.6, red), (12.2, 8.0, green)] {
                dot(x, y, 1.6, c);
            }
        }
        Glyph::AltStress => {
            axes();
            for (y, c) in [(4.0, red), (8.0, gold), (12.0, blue)] {
                line(&[(2.5, y), (13.5, y)], c, 1.2);
                dot(6.0 + (y - 4.0) * 0.6, y, 1.3, c);
            }
        }
        Glyph::NonlinearCurve => {
            axes();
            line(&[(2.0, 13.2), (5.0, 12.6), (8.0, 8.0), (11.0, 3.4), (14.5, 2.8)], violet, 1.4);
            for (x, y) in [(4.5, 12.7), (8.0, 8.0), (11.5, 3.3)] {
                dot(x, y, 1.4, red);
            }
        }
        Glyph::BibdBlocks => {
            for (y, c1, c2) in [(2.0, blue, green), (6.5, green, gold), (11.0, blue, gold)] {
                painter.rect_filled(r(2.0, y, 5.5, 3.2), 0.5, c1);
                painter.rect_filled(r(8.5, y, 5.5, 3.2), 0.5, c2);
            }
        }
        Glyph::GaugeDial => {
            painter.circle_stroke(p(8.0, 10.5), 6.0, Stroke::new(1.2_f32, blue));
            painter.rect_filled(r(1.0, 11.0, 14.0, 5.0), 0.0, Color32::from_gray(247));
            line(&[(2.0, 11.0), (14.0, 11.0)], gray, 1.0);
            line(&[(8.0, 10.8), (11.8, 6.2)], red, 1.5);
            dot(8.0, 10.8, 1.4, gray);
        }
        Glyph::GoSsd => {
            painter.rect_filled(r(2.0, 2.0, 5.5, 5.5), 0.6, blue);
            painter.rect_filled(r(8.5, 2.0, 5.5, 5.5), 0.6, Color32::from_rgb(175, 200, 230));
            painter.rect_filled(r(2.0, 8.5, 5.5, 5.5), 0.6, Color32::from_rgb(185, 222, 180));
            painter.rect_filled(r(8.5, 8.5, 5.5, 5.5), 0.6, green);
        }
        // --- Dedicated Analyze glyphs ---
        Glyph::Forest => {
            // 3 distinct overlapping trees (Bootstrap Forest)
            for (cx, top, c) in [(4.2, 4.0, green), (11.8, 4.0, blue), (8.0, 2.0, Color32::from_rgb(48, 132, 68))] {
                painter.add(Shape::convex_polygon(
                    vec![p(cx, top), p(cx - 3.2, top + 7.5), p(cx + 3.2, top + 7.5)],
                    c,
                    Stroke::NONE,
                ));
                line(&[(cx, top + 7.5), (cx, top + 10.5)], gray, 1.3);
            }
        }
        Glyph::BoostedTree => {
            // Small sequential trees + rising golden boost arrow
            for (cx, y) in [(3.8, 5.5), (9.5, 3.5)] {
                line(&[(cx, y), (cx - 2.0, y + 4.0)], gray, 0.9);
                line(&[(cx, y), (cx + 2.0, y + 4.0)], gray, 0.9);
                dot(cx, y, 1.4, blue);
                dot(cx - 2.0, y + 4.0, 1.2, red);
                dot(cx + 2.0, y + 4.0, 1.2, green);
            }
            line(&[(2.5, 13.8), (13.8, 8.2)], gold, 1.6);
            line(&[(11.2, 7.6), (14.2, 8.0), (12.8, 10.8)], gold, 1.4);
        }
        Glyph::Knn => {
            painter.circle_stroke(p(8.0, 8.0), 5.2, Stroke::new(1.0_f32, gray));
            dot(8.0, 8.0, 1.7, gold);
            for (x, y, c) in [(5.5, 6.2, blue), (10.4, 6.5, blue), (7.5, 11.0, blue), (2.5, 3.0, red), (13.8, 13.2, red)] {
                dot(x, y, 1.3, c);
            }
        }
        Glyph::NaiveBayes => {
            axes();
            // Two overlapping Gaussian probability density bells
            line(&[(2.0, 14.0), (4.0, 9.5), (6.0, 4.0), (8.0, 9.5), (10.0, 14.0)], blue, 1.3);
            line(&[(6.0, 14.0), (8.5, 9.0), (10.8, 4.5), (13.0, 9.5), (14.8, 14.0)], red, 1.3);
        }
        Glyph::Svm => {
            // Maximum-margin separating hyperplane + dashed corridor
            line(&[(2.5, 13.8), (13.8, 2.5)], Color32::from_gray(40), 1.6);
            line(&[(1.5, 11.0), (11.0, 1.5)], gray, 0.8);
            line(&[(5.0, 14.5), (14.5, 5.0)], gray, 0.8);
            for (x, y) in [(3.5, 4.0), (6.2, 3.0), (3.0, 7.0)] {
                dot(x, y, 1.4, blue);
            }
            for (x, y) in [(12.2, 12.2), (10.0, 13.0), (13.0, 9.5)] {
                dot(x, y, 1.4, red);
            }
        }
        Glyph::ValidationCol => {
            painter.rect_stroke(r(4.0, 1.5, 8.0, 13.0), 0.5, Stroke::new(1.0_f32, gray), StrokeKind::Inside);
            painter.rect_filled(r(4.8, 2.2, 6.4, 5.8), 0.0, blue);
            painter.rect_filled(r(4.8, 8.4, 6.4, 3.0), 0.0, green);
            painter.rect_filled(r(4.8, 11.8, 6.4, 2.0), 0.0, gold);
        }
        Glyph::FormulaDepot => {
            painter.rect_filled(r(2.0, 2.0, 12.0, 12.0), 1.5, pale);
            painter.rect_stroke(r(2.0, 2.0, 12.0, 12.0), 1.5, Stroke::new(1.1_f32, blue), StrokeKind::Inside);
            painter.text(p(8.0, 8.2), egui::Align2::CENTER_CENTER, "fx", egui::FontId::proportional(9.5), blue);
        }
        Glyph::FunctionalCurves => {
            axes();
            line(&[(2.2, 11.0), (6.0, 5.0), (10.0, 9.5), (14.2, 3.5)], blue, 1.1);
            line(&[(2.2, 12.5), (6.0, 7.0), (10.0, 11.0), (14.2, 5.5)], green, 1.1);
            line(&[(2.2, 9.5), (6.0, 3.5), (10.0, 7.8), (14.2, 2.2)], red, 1.1);
        }
        Glyph::BayesOpt => {
            axes();
            line(&[(2.2, 11.5), (5.5, 6.5), (9.0, 9.5), (12.2, 3.5), (14.5, 6.0)], blue, 1.3);
            dot(12.2, 3.5, 2.1, gold);
            dot(5.5, 6.5, 1.2, red);
        }
        Glyph::Forecast => {
            axes();
            line(&[(2.0, 10.5), (4.5, 7.0), (7.0, 9.5), (9.5, 6.0)], blue, 1.3);
            painter.add(Shape::convex_polygon(
                vec![p(9.5, 6.0), p(14.8, 2.5), p(14.8, 9.5)],
                Color32::from_rgba_unmultiplied(200, 62, 62, 55),
                Stroke::NONE,
            ));
            line(&[(9.5, 6.0), (14.8, 5.8)], red, 1.2);
        }
        Glyph::Outliers => {
            axes();
            for (x, y) in [(4.0, 11.5), (5.5, 10.0), (6.8, 11.0), (8.2, 9.5), (9.5, 10.8)] {
                dot(x, y, 1.1, blue);
            }
            painter.circle_stroke(p(12.2, 3.8), 2.8, Stroke::new(1.1_f32, red));
            dot(12.2, 3.8, 1.2, red);
        }
        Glyph::MissingGrid => {
            painter.rect_stroke(r(1.5, 2.0, 13.0, 12.0), 0.0, Stroke::new(1.0_f32, gray), StrokeKind::Inside);
            for (x, y, missing) in [
                (2.2, 2.8, false), (6.4, 2.8, true), (10.6, 2.8, false),
                (2.2, 6.6, true), (6.4, 6.6, false), (10.6, 6.6, false),
                (2.2, 10.4, false), (6.4, 10.4, false), (10.6, 10.4, true),
            ] {
                painter.rect_filled(r(x, y, 3.2, 2.8), 0.0, if missing { red } else { Color32::from_rgb(175, 200, 230) });
            }
        }
        Glyph::PatternGrid => {
            for row in 0..3 {
                for col in 0..3 {
                    let c = if row == col { blue } else if (row + col) % 2 == 0 { green } else { pale };
                    painter.rect_filled(r(2.0 + col as f32 * 4.2, 2.0 + row as f32 * 4.2, 3.6, 3.6), 0.3, c);
                }
            }
        }
        Glyph::AssocNetwork => {
            line(&[(3.5, 4.0), (12.0, 4.0)], gray, 1.0);
            line(&[(3.5, 4.0), (8.0, 12.5)], gray, 1.0);
            line(&[(12.0, 4.0), (8.0, 12.5)], blue, 1.2);
            dot(3.5, 4.0, 2.0, blue);
            dot(12.0, 4.0, 2.0, green);
            dot(8.0, 12.5, 2.2, red);
        }
        Glyph::ProcessHistory => {
            painter.rect_filled(r(2.0, 2.5, 7.5, 2.6), 0.5, blue);
            painter.rect_filled(r(5.0, 6.7, 9.0, 2.6), 0.5, green);
            painter.rect_filled(r(3.0, 10.9, 6.5, 2.6), 0.5, red);
        }
        Glyph::CorrMatrix => {
            let mat = [
                [red, blue, pale],
                [blue, red, green],
                [pale, green, red],
            ];
            for r_i in 0..3 {
                for c_i in 0..3 {
                    painter.rect_filled(r(1.8 + c_i as f32 * 4.2, 1.8 + r_i as f32 * 4.2, 3.7, 3.7), 0.2, mat[r_i][c_i]);
                }
            }
        }
        Glyph::PcaAxes => {
            painter.add(Shape::ellipse_stroke(p(8.0, 8.0), vec2(6.2, 3.8), Stroke::new(1.0_f32, blue)));
            line(&[(2.5, 11.5), (13.5, 4.5)], red, 1.4);
            line(&[(5.5, 4.2), (10.5, 11.8)], green, 1.2);
        }
        Glyph::SemPath => {
            painter.add(Shape::ellipse_filled(p(8.0, 4.2), vec2(4.2, 2.4), blue));
            line(&[(6.0, 6.5), (3.5, 10.2)], gray, 1.0);
            line(&[(10.0, 6.5), (12.5, 10.2)], gray, 1.0);
            painter.rect_filled(r(1.5, 10.2, 4.5, 3.6), 0.4, green);
            painter.rect_filled(r(10.0, 10.2, 4.5, 3.6), 0.4, green);
        }
        Glyph::MdsMap => {
            line(&[(3.5, 12.0), (12.5, 4.0)], gray, 0.9);
            line(&[(3.5, 12.0), (12.0, 12.5)], gray, 0.9);
            line(&[(5.5, 4.5), (12.5, 4.0)], gray, 0.9);
            for (x, y, c) in [(3.5, 12.0, blue), (12.5, 4.0, red), (5.5, 4.5, green), (12.0, 12.5, violet)] {
                dot(x, y, 1.6, c);
            }
        }
        Glyph::StackedProfile => {
            for (y, a, b) in [(2.2, 6.0, 4.0), (6.5, 3.5, 6.5), (10.8, 8.0, 2.5)] {
                painter.rect_filled(r(2.0, y, a, 3.0), 0.0, blue);
                painter.rect_filled(r(2.0 + a, y, b, 3.0), 0.0, green);
                painter.rect_filled(r(2.0 + a + b, y, 12.0 - a - b, 3.0), 0.0, gold);
            }
        }
        Glyph::Capability => {
            line(&[(3.0, 1.8), (3.0, 14.2)], red, 1.1);
            line(&[(13.0, 1.8), (13.0, 14.2)], red, 1.1);
            line(&[(1.8, 13.5), (4.5, 11.5), (8.0, 3.2), (11.5, 11.5), (14.2, 13.5)], blue, 1.4);
        }
        Glyph::Pareto => {
            axes();
            for (x, h) in [(2.8, 10.5), (6.0, 6.8), (9.2, 4.0), (12.4, 2.0)] {
                painter.rect_filled(r(x, 14.0 - h, 2.4, h), 0.0, blue);
            }
            line(&[(3.8, 6.5), (7.0, 4.0), (10.2, 2.6), (13.4, 2.0)], red, 1.3);
        }
        Glyph::Fishbone => {
            line(&[(1.5, 8.0), (14.5, 8.0)], blue, 1.5);
            painter.add(Shape::convex_polygon(vec![p(12.2, 5.8), p(15.2, 8.0), p(12.2, 10.2)], blue, Stroke::NONE));
            for x in [4.5, 8.5] {
                line(&[(x - 2.2, 3.2), (x, 8.0)], gray, 1.1);
                line(&[(x - 2.2, 12.8), (x, 8.0)], gray, 1.1);
            }
        }
        Glyph::SpecLimits => {
            line(&[(2.0, 3.5), (14.0, 3.5)], red, 1.2);
            line(&[(2.0, 8.0), (14.0, 8.0)], green, 1.4);
            line(&[(2.0, 12.5), (14.0, 12.5)], red, 1.2);
            dot(10.0, 3.5, 1.6, red);
            dot(6.0, 12.5, 1.6, red);
        }
        Glyph::StepMcf => {
            axes();
            line(&[(2.0, 13.5), (5.0, 13.5), (5.0, 10.0), (8.5, 10.0), (8.5, 6.5), (12.0, 6.5), (12.0, 3.0), (14.5, 3.0)], blue, 1.3);
        }
        Glyph::RepairLoop => {
            painter.circle_stroke(p(8.0, 8.0), 5.2, Stroke::new(1.4_f32, green));
            painter.add(Shape::convex_polygon(vec![p(11.5, 3.0), p(14.5, 6.2), p(10.4, 6.4)], blue, Stroke::NONE));
            painter.add(Shape::convex_polygon(vec![p(4.5, 13.0), p(1.5, 9.8), p(5.6, 9.6)], red, Stroke::NONE));
        }
        Glyph::Uplift => {
            painter.rect_filled(r(2.0, 9.5, 3.2, 4.5), 0.0, gray);
            painter.rect_filled(r(6.2, 6.5, 3.2, 7.5), 0.0, blue);
            line(&[(12.2, 13.5), (12.2, 2.8)], green, 1.8);
            line(&[(9.8, 5.2), (12.2, 2.2), (14.6, 5.2)], green, 1.5);
        }
    }
}
