//! Offline productivity, script-editor, workspace-management and help dialogs:
//! - Edit > Balance / Toggle Folding / Insert Snippet / New Snippet / Debug Script / Stop Script
//! - View > Running Queries / Customize > Menus and Toolbars
//! - Window > Combine Windows... / Move to/from Project...
//! - Help > Search QingFeng / Scripting Index / Sample Data Folder / Quick Start / Capabilities / New in QingFeng
use crate::{i18n::t, native, payload::Value};
use eframe::egui;
use std::path::PathBuf;

// ---------------------------------------------------------------------------
// Script Editor helpers: Balance & Toggle Folding
// ---------------------------------------------------------------------------

/// Verify matching `()`, `[]`, `{}` delimiters in a script and return the outermost
/// matched span `(open_line, close_line, open_char, close_char)` or an imbalance error.
pub fn balance_brackets(source: &str) -> Result<(usize, usize, char, char), String> {
    let mut stack: Vec<(char, usize)> = Vec::new();
    let mut last_pair: Option<(usize, usize, char, char)> = None;
    let mut in_str = false;
    let mut escaped = false;
    let mut line = 1usize;

    for ch in source.chars() {
        if ch == '\n' {
            line += 1;
        }
        if in_str {
            if escaped {
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == '"' {
                in_str = false;
            }
            continue;
        }
        match ch {
            '"' => in_str = true,
            '(' | '[' | '{' => stack.push((ch, line)),
            ')' | ']' | '}' => {
                let expected = match ch {
                    ')' => '(',
                    ']' => '[',
                    _ => '{',
                };
                match stack.pop() {
                    Some((open, open_line)) if open == expected => {
                        last_pair = Some((open_line, line, open, ch));
                    }
                    Some((open, open_line)) => {
                        return Err(format!(
                            "Mismatched '{ch}' on line {line} (expected match for '{open}' from line {open_line})."
                        ));
                    }
                    None => {
                        return Err(format!("Unmatched closing '{ch}' on line {line}."));
                    }
                }
            }
            _ => {}
        }
    }
    if in_str {
        return Err("Unterminated string literal.".into());
    }
    if let Some((open, open_line)) = stack.pop() {
        return Err(format!("Unclosed '{open}' opened on line {open_line}."));
    }
    last_pair.ok_or_else(|| "No parentheses, brackets, or braces found.".into())
}

/// Fold multi-line `{ ... }` or `function ... end` blocks into summary placeholders,
/// returning `(transformed_text, folded_block_count)`.
pub fn fold_script_blocks(source: &str) -> (String, usize) {
    let lines: Vec<&str> = source.lines().collect();
    let mut out: Vec<String> = Vec::new();
    let mut i = 0usize;
    let mut folded = 0usize;
    while i < lines.len() {
        let trimmed = lines[i].trim();
        let opens_brace = trimmed.ends_with('{') || trimmed.ends_with('(');
        let opens_julia = trimmed.starts_with("function ")
            || trimmed.starts_with("for ")
            || trimmed.starts_with("if ");
        if opens_brace || opens_julia {
            let start = i;
            let mut depth = 1i32;
            let mut j = i + 1;
            while j < lines.len() && depth > 0 {
                let tj = lines[j].trim();
                if opens_brace {
                    for c in tj.chars() {
                        if c == '{' || c == '(' {
                            depth += 1;
                        } else if c == '}' || c == ')' {
                            depth -= 1;
                        }
                    }
                } else {
                    if tj.starts_with("function ")
                        || tj.starts_with("for ")
                        || tj.starts_with("if ")
                    {
                        depth += 1;
                    } else if tj == "end" || tj.starts_with("end ") {
                        depth -= 1;
                    }
                }
                j += 1;
            }
            if depth == 0 && j > start + 2 {
                let hidden = j - start - 2;
                out.push(format!("{}  /* ... [{hidden} lines folded] ... */", lines[start]));
                out.push(lines[j - 1].to_string());
                folded += 1;
                i = j;
                continue;
            }
        }
        out.push(lines[i].to_string());
        i += 1;
    }
    (out.join("\n"), folded)
}

// ---------------------------------------------------------------------------
// Edit > Insert Snippet / New Snippet
// ---------------------------------------------------------------------------

#[derive(Clone, Debug)]
pub struct Snippet {
    pub name: String,
    pub category: String,
    pub body: String,
    pub custom: bool,
}

pub struct SnippetsDialog {
    pub creating: bool,
    pub filter: String,
    pub selected: usize,
    pub new_name: String,
    pub new_category: String,
    pub new_body: String,
    pub snippets: Vec<Snippet>,
    pub status: String,
}

pub enum SnippetAction {
    Insert(String),
}

impl SnippetsDialog {
    fn config_path() -> Option<PathBuf> {
        std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config/qingfeng/snippets.json"))
    }

    fn builtin_snippets() -> Vec<Snippet> {
        vec![
            Snippet {
                name: "Distribution Analysis".into(),
                category: "Analyze".into(),
                body: "Distribution( Continuous Distribution( Column( :Y ) ) );".into(),
                custom: false,
            },
            Snippet {
                name: "Fit Model (Standard Least Squares)".into(),
                category: "Analyze".into(),
                body: "Fit Model( Y( :Y ), Effects( :X1, :X2, :X1 * :X2 ), Personality( \"Standard Least Squares\" ), Run() );".into(),
                custom: false,
            },
            Snippet {
                name: "Custom Design (D-Optimal)".into(),
                category: "DOE".into(),
                body: "DOE( Custom Design, { Add Response( Maximize, \"Yield\", ., ., . ), Add Factor( Continuous, -1, 1, \"X1\" ), Add Factor( Continuous, -1, 1, \"X2\" ), Number of Starts( 10 ), Make Design, Make Table } );".into(),
                custom: false,
            },
            Snippet {
                name: "Bayesian Optimization".into(),
                category: "Pro".into(),
                body: "BayesianOptimization( Y( :Yield ), X( :X1, :X2 ) );".into(),
                custom: false,
            },
            Snippet {
                name: "Table Summary by Group".into(),
                category: "Tables".into(),
                body: "Current Data Table() << Summary( Group( :Group ), Mean( :Y ), Std Dev( :Y ) );".into(),
                custom: false,
            },
            Snippet {
                name: "Subset Selected Rows".into(),
                category: "Tables".into(),
                body: "Current Data Table() << Subset( Selected Rows( 1 ), Selected Columns Only( 0 ) );".into(),
                custom: false,
            },
            Snippet {
                name: "For Loop with Print".into(),
                category: "Control".into(),
                body: "For( i = 1, i <= 5, i++,\n    Print( \"Step \" || Char( i ) );\n);".into(),
                custom: false,
            },
            Snippet {
                name: "Julia Summary Snippet".into(),
                category: "Julia".into(),
                body: "using Statistics\ndt = QingFeng.SESSION[].table\nprintln(\"Rows: \", QFData.n_rows(dt), \" Cols: \", QFData.n_cols(dt))".into(),
                custom: false,
            },
        ]
    }

    pub fn new(creating: bool, initial_body: &str) -> Self {
        let mut snippets = Self::builtin_snippets();
        if let Some(p) = Self::config_path() {
            if let Ok(raw) = std::fs::read_to_string(&p) {
                for line in raw.lines() {
                    let parts: Vec<&str> = line.split('\t').collect();
                    if parts.len() >= 3 {
                        snippets.push(Snippet {
                            name: parts[0].to_string(),
                            category: parts[1].to_string(),
                            body: parts[2].replace("\\n", "\n"),
                            custom: true,
                        });
                    }
                }
            }
        }
        Self {
            creating,
            filter: String::new(),
            selected: 0,
            new_name: String::new(),
            new_category: "Custom".into(),
            new_body: initial_body.to_string(),
            snippets,
            status: String::new(),
        }
    }

    fn persist_custom(&self) {
        if let Some(p) = Self::config_path() {
            if let Some(parent) = p.parent() {
                let _ = std::fs::create_dir_all(parent);
            }
            let text: String = self
                .snippets
                .iter()
                .filter(|s| s.custom)
                .map(|s| {
                    format!(
                        "{}\t{}\t{}\n",
                        s.name.replace('\t', " "),
                        s.category.replace('\t', " "),
                        s.body.replace('\n', "\\n").replace('\t', " ")
                    )
                })
                .collect();
            let _ = std::fs::write(p, text);
        }
    }

    pub fn show(&mut self, ctx: &egui::Context) -> (Option<SnippetAction>, bool) {
        let mut open = true;
        let mut close = false;
        let mut action = None;
        let title = if self.creating {
            t("New Code Snippet", "新建代码段")
        } else {
            t("Insert Code Snippet", "插入代码段")
        };
        egui::Window::new(title)
            .id(egui::Id::new("qf_snippets_dialog"))
            .open(&mut open)
            .default_width(580.0)
            .resizable(true)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    ui.selectable_value(&mut self.creating, false, t("Insert Snippet", "插入代码段"));
                    ui.selectable_value(&mut self.creating, true, t("New Snippet", "新建代码段"));
                });
                ui.separator();
                if self.creating {
                    ui.horizontal(|ui| {
                        ui.label(t("Name:", "名称:"));
                        ui.add(egui::TextEdit::singleline(&mut self.new_name).desired_width(220.0));
                        ui.label(t("Category:", "分类:"));
                        ui.add(egui::TextEdit::singleline(&mut self.new_category).desired_width(120.0));
                    });
                    ui.label(t("Snippet code:", "代码内容:"));
                    ui.add(
                        egui::TextEdit::multiline(&mut self.new_body)
                            .code_editor()
                            .desired_rows(7)
                            .desired_width(f32::INFINITY),
                    );
                    ui.horizontal(|ui| {
                        let ok = !self.new_name.trim().is_empty() && !self.new_body.trim().is_empty();
                        if ui.add_enabled(ok, egui::Button::new(t("Save Snippet", "保存代码段"))).clicked() {
                            self.snippets.push(Snippet {
                                name: self.new_name.trim().to_string(),
                                category: self.new_category.trim().to_string(),
                                body: self.new_body.clone(),
                                custom: true,
                            });
                            self.persist_custom();
                            self.selected = self.snippets.len() - 1;
                            self.creating = false;
                            self.status = t("Snippet saved.", "代码段已保存。").into();
                        }
                        if ui.button(t("Close", "关闭")).clicked() {
                            close = true;
                        }
                    });
                } else {
                    ui.horizontal(|ui| {
                        ui.label(t("Filter:", "筛选:"));
                        ui.add(egui::TextEdit::singleline(&mut self.filter).desired_width(260.0));
                    });
                    let q = self.filter.to_lowercase();
                    let matches: Vec<usize> = self
                        .snippets
                        .iter()
                        .enumerate()
                        .filter(|(_, s)| {
                            q.is_empty()
                                || s.name.to_lowercase().contains(&q)
                                || s.category.to_lowercase().contains(&q)
                        })
                        .map(|(i, _)| i)
                        .collect();
                    if !matches.contains(&self.selected) {
                        if let Some(&first) = matches.first() {
                            self.selected = first;
                        }
                    }
                    ui.horizontal_top(|ui| {
                        egui::ScrollArea::vertical().id_salt("snip_list").max_height(220.0).show(ui, |ui| {
                            ui.set_min_width(210.0);
                            for &idx in &matches {
                                let s = &self.snippets[idx];
                                let lbl = format!("[{}] {}", s.category, s.name);
                                if ui.selectable_label(self.selected == idx, lbl).clicked() {
                                    self.selected = idx;
                                }
                            }
                        });
                        ui.separator();
                        ui.vertical(|ui| {
                            ui.set_min_width(310.0);
                            if let Some(s) = self.snippets.get(self.selected) {
                                ui.strong(&s.name);
                                egui::Frame::group(ui.style()).show(ui, |ui| {
                                    ui.label(egui::RichText::new(&s.body).monospace());
                                });
                            }
                        });
                    });
                    ui.separator();
                    ui.horizontal(|ui| {
                        if let Some(s) = self.snippets.get(self.selected).cloned() {
                            if ui.button(t("Insert into Script", "插入至脚本")).clicked() {
                                action = Some(SnippetAction::Insert(s.body));
                                close = true;
                            }
                            if s.custom && ui.button(t("Delete", "删除")).clicked() {
                                self.snippets.remove(self.selected);
                                self.persist_custom();
                                self.selected = 0;
                            }
                        }
                        if ui.button(t("Close", "关闭")).clicked() {
                            close = true;
                        }
                    });
                }
                if !self.status.is_empty() {
                    ui.weak(&self.status);
                }
            });
        (action, open && !close)
    }
}

// ---------------------------------------------------------------------------
// Edit > Debug Script / Stop Script
// ---------------------------------------------------------------------------

pub struct ScriptDebugDialog {
    pub source: String,
    pub statements: Vec<String>,
    pub step: usize,
    pub total: usize,
    pub output: String,
    pub error: String,
    pub variables: Vec<(String, String)>,
    pub table_rows: u64,
    pub table_cols: u64,
    pub pending: bool,
}

impl ScriptDebugDialog {
    pub fn new(source: String) -> Self {
        Self {
            source,
            statements: Vec::new(),
            step: 0,
            total: 0,
            output: String::new(),
            error: String::new(),
            variables: Vec::new(),
            table_rows: 0,
            table_cols: 0,
            pending: true,
        }
    }

    pub fn step_request(&self, step: usize) -> Value {
        native!({
            "op": "debug_script_step",
            "source": self.source.clone(),
            "step": step as u64,
        })
    }

    pub fn receive(&mut self, data: &Value) {
        self.pending = false;
        self.step = data["step"].as_u64().unwrap_or(0) as usize;
        self.total = data["total"].as_u64().unwrap_or(0) as usize;
        self.output = data["output"].as_str().unwrap_or("").into();
        self.error = data["error"].as_str().unwrap_or("").into();
        self.table_rows = data["table_rows"].as_u64().unwrap_or(0);
        self.table_cols = data["table_cols"].as_u64().unwrap_or(0);
        self.statements = data["statements"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str().map(str::to_owned))
            .collect();
        self.variables = data["variables"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|v| {
                (
                    v["name"].as_str().unwrap_or("").to_owned(),
                    v["value"].as_str().unwrap_or("").to_owned(),
                )
            })
            .collect();
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut close = false;
        let mut req = None;
        egui::Window::new(t("Script Debugger", "脚本调试器"))
            .id(egui::Id::new("qf_script_debugger"))
            .open(&mut open)
            .default_width(640.0)
            .resizable(true)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    let can_step = !self.pending && !busy && self.step < self.total;
                    if ui.add_enabled(can_step, egui::Button::new(t("Step Next", "单步执行"))).clicked() {
                        self.pending = true;
                        req = Some(self.step_request(self.step + 1));
                    }
                    if ui.add_enabled(can_step, egui::Button::new(t("Run to End", "运行至结束"))).clicked() {
                        self.pending = true;
                        req = Some(self.step_request(self.total));
                    }
                    if ui.add_enabled(!self.pending && !busy, egui::Button::new(t("Stop / Reset", "停止 / 重置"))).clicked() {
                        self.pending = true;
                        req = Some(self.step_request(0));
                    }
                    ui.weak(format!(
                        "{}: {}/{} | {} {} × {}",
                        t("Step", "步骤"),
                        self.step,
                        self.total,
                        t("Table", "数据表"),
                        self.table_rows,
                        self.table_cols
                    ));
                });
                ui.separator();
                ui.horizontal_top(|ui| {
                    ui.vertical(|ui| {
                        ui.set_min_width(340.0);
                        ui.strong(t("Statements", "语句列表"));
                        egui::ScrollArea::vertical().id_salt("dbg_stmts").max_height(190.0).show(ui, |ui| {
                            if self.statements.is_empty() {
                                ui.weak(t("(no statements in active script)", "（当前脚本为空）"));
                            }
                            for (idx, stmt) in self.statements.iter().enumerate() {
                                let n = idx + 1;
                                let marker = if n == self.step {
                                    "▶"
                                } else if n < self.step {
                                    "✓"
                                } else {
                                    " "
                                };
                                let txt = egui::RichText::new(format!("{marker} {n:>2}: {stmt}")).monospace();
                                if n == self.step {
                                    ui.colored_label(egui::Color32::from_rgb(20, 90, 180), txt);
                                } else {
                                    ui.label(txt);
                                }
                            }
                        });
                    });
                    ui.separator();
                    ui.vertical(|ui| {
                        ui.set_min_width(220.0);
                        ui.strong(t("Variables", "变量监视"));
                        egui::ScrollArea::vertical().id_salt("dbg_vars").max_height(190.0).show(ui, |ui| {
                            if self.variables.is_empty() {
                                ui.weak(t("(none)", "（无）"));
                            }
                            for (k, v) in &self.variables {
                                ui.label(egui::RichText::new(format!("{k} = {v}")).monospace());
                            }
                        });
                    });
                });
                if !self.output.is_empty() {
                    ui.separator();
                    ui.strong(t("Output", "输出"));
                    egui::ScrollArea::vertical().id_salt("dbg_out").max_height(90.0).show(ui, |ui| {
                        ui.label(egui::RichText::new(&self.output).monospace());
                    });
                }
                if !self.error.is_empty() {
                    ui.colored_label(egui::Color32::DARK_RED, &self.error);
                }
                ui.separator();
                if ui.button(t("Close", "关闭")).clicked() {
                    close = true;
                }
            });
        (req, open && !close)
    }
}

// ---------------------------------------------------------------------------
// View > Running Queries
// ---------------------------------------------------------------------------

pub struct QueryRecord {
    pub id: u64,
    pub source: String,
    pub sql: String,
    pub rows: u64,
    pub elapsed_ms: f64,
    pub status: String,
}

pub struct RunningQueriesDialog {
    pub queries: Vec<QueryRecord>,
    pub pending: bool,
}

impl RunningQueriesDialog {
    pub fn new() -> Self {
        Self {
            queries: Vec::new(),
            pending: true,
        }
    }

    pub fn receive(&mut self, data: &Value) {
        self.pending = false;
        self.queries = data["queries"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|q| QueryRecord {
                id: q["id"].as_u64().unwrap_or(0),
                source: q["source"].as_str().unwrap_or("").into(),
                sql: q["sql"].as_str().unwrap_or("").into(),
                rows: q["rows"].as_u64().unwrap_or(0),
                elapsed_ms: q["elapsed_ms"].as_f64().unwrap_or(0.0),
                status: q["status"].as_str().unwrap_or("").into(),
            })
            .collect();
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut close = false;
        let mut req = None;
        egui::Window::new(t("Running & Recent Queries", "正在运行与历史查询"))
            .id(egui::Id::new("qf_running_queries"))
            .open(&mut open)
            .default_width(600.0)
            .resizable(true)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    if ui.add_enabled(!busy, egui::Button::new(t("Refresh", "刷新"))).clicked() {
                        self.pending = true;
                        req = Some(native!({"op": "query_history", "action": "list"}));
                    }
                    if ui.add_enabled(!busy && !self.queries.is_empty(), egui::Button::new(t("Clear History", "清除记录"))).clicked() {
                        self.pending = true;
                        req = Some(native!({"op": "query_history", "action": "clear"}));
                    }
                    ui.weak(format!("{}: {}", t("Total queries", "查询记录数"), self.queries.len()));
                });
                ui.separator();
                egui::ScrollArea::vertical().id_salt("rq_list").max_height(260.0).show(ui, |ui| {
                    if self.queries.is_empty() {
                        ui.weak(t(
                            "No queries recorded yet. Run Tables > QingFeng Query Builder to inspect SQL and timings here.",
                            "暂无查询记录。运行“表 > QingFeng 查询生成器”后可在此查看 SQL 与耗时。",
                        ));
                    }
                    for q in &self.queries {
                        egui::Frame::group(ui.style()).show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.strong(format!("#{} {}", q.id, q.source));
                                ui.weak(format!(
                                    "[{}] {} {} ({:.1} ms)",
                                    q.status,
                                    q.rows,
                                    t("rows", "行"),
                                    q.elapsed_ms
                                ));
                            });
                            ui.label(egui::RichText::new(&q.sql).monospace().small());
                        });
                    }
                });
                ui.separator();
                if ui.button(t("Close", "关闭")).clicked() {
                    close = true;
                }
            });
        (req, open && !close)
    }
}

// ---------------------------------------------------------------------------
// View > Customize > Menus and Toolbars
// ---------------------------------------------------------------------------

#[derive(Default)]
pub struct CustomizeMenusDialog {
    pub show_file_edit: bool,
    pub show_tables: bool,
    pub show_doe: bool,
    pub show_analyze: bool,
    pub show_graph: bool,
    pub show_tools: bool,
}

impl CustomizeMenusDialog {
    pub fn new() -> Self {
        Self {
            show_file_edit: true,
            show_tables: true,
            show_doe: true,
            show_analyze: true,
            show_graph: true,
            show_tools: true,
        }
    }

    pub fn show(
        &mut self,
        ctx: &egui::Context,
        show_toolbar_labels: &mut bool,
        show_status_bar: &mut bool,
        show_thumbnail_panel: &mut bool,
    ) -> (bool, bool) {
        let mut open = true;
        let mut close = false;
        let mut revert = false;
        egui::Window::new(t("Customize Menus and Toolbars", "定制菜单和工具栏"))
            .id(egui::Id::new("qf_customize_menus"))
            .open(&mut open)
            .default_width(420.0)
            .resizable(true)
            .show(ctx, |ui| {
                ui.strong(t("Workspace Bars", "工作区面板"));
                ui.checkbox(show_toolbar_labels, t("Show Toolbar Text Labels", "显示工具栏文本标签"));
                ui.checkbox(show_status_bar, t("Show Status Bar", "显示状态栏"));
                ui.checkbox(show_thumbnail_panel, t("Show Thumbnail Panel (Data Table)", "显示缩略图面板（数据表）"));
                ui.separator();
                ui.strong(t("Toolbar Groups", "工具栏分组"));
                ui.checkbox(&mut self.show_file_edit, t("File & Edit", "文件与编辑"));
                ui.checkbox(&mut self.show_tables, t("Tables", "表"));
                ui.checkbox(&mut self.show_doe, t("DOE", "实验设计"));
                ui.checkbox(&mut self.show_analyze, t("Analyze", "分析"));
                ui.checkbox(&mut self.show_graph, t("Graph", "图形"));
                ui.checkbox(&mut self.show_tools, t("Interactive Plot Tools", "交互式绘图工具"));
                ui.separator();
                ui.horizontal(|ui| {
                    if ui.button(t("Revert to Factory Defaults", "恢复出厂默认值")).clicked() {
                        *self = Self::new();
                        revert = true;
                    }
                    if ui.button(t("Close", "关闭")).clicked() {
                        close = true;
                    }
                });
            });
        (revert, open && !close)
    }
}

// ---------------------------------------------------------------------------
// Window > Combine Windows... & Move to/from Project...
// ---------------------------------------------------------------------------

pub struct CombineWindowsDialog {
    pub title: String,
    pub path: String,
    pub include_data: bool,
    pub include_report: bool,
    pub include_script: bool,
    pub preview: String,
    pub status: String,
    pub error: String,
}

impl CombineWindowsDialog {
    pub fn new(default_dir: &str) -> Self {
        let base = if default_dir.is_empty() {
            "combined.jrn".to_string()
        } else {
            format!("{}/combined.jrn", default_dir.trim_end_matches('/'))
        };
        Self {
            title: "Combined QingFeng View".into(),
            path: base,
            include_data: true,
            include_report: true,
            include_script: true,
            preview: String::new(),
            status: String::new(),
            error: String::new(),
        }
    }

    pub fn receive(&mut self, data: &Value) {
        self.error.clear();
        self.preview = data["preview"].as_str().unwrap_or("").into();
        let saved = data["path"].as_str().unwrap_or("");
        let n = data["sections"].as_u64().unwrap_or(0);
        self.status = if saved.is_empty() {
            format!("Combined {n} window section(s).")
        } else {
            format!("Saved {n} section(s) to {saved}")
        };
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut close = false;
        let mut req = None;
        egui::Window::new(t("Combine Windows", "组合窗口"))
            .id(egui::Id::new("qf_combine_windows"))
            .open(&mut open)
            .default_width(520.0)
            .resizable(true)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    ui.label(t("Combined Title:", "组合标题:"));
                    ui.add(egui::TextEdit::singleline(&mut self.title).desired_width(280.0));
                });
                ui.checkbox(&mut self.include_data, t("Include Active Data Table summary", "包含当前数据表摘要"));
                ui.checkbox(&mut self.include_report, t("Include Active Analysis Report", "包含当前分析报表"));
                ui.checkbox(&mut self.include_script, t("Include Session Script", "包含会话脚本"));
                ui.horizontal(|ui| {
                    ui.label(t("Save Journal Path (optional):", "保存记录路径（可选）:"));
                    ui.add(egui::TextEdit::singleline(&mut self.path).desired_width(260.0));
                });
                ui.horizontal(|ui| {
                    if ui.add_enabled(!busy, egui::Button::new(t("Combine & Preview", "组合并预览"))).clicked() {
                        req = Some(native!({
                            "op": "combine_windows",
                            "title": self.title.clone(),
                            "path": "",
                            "include_data": self.include_data,
                            "include_report": self.include_report,
                            "include_script": self.include_script,
                        }));
                    }
                    if ui.add_enabled(!busy && !self.path.trim().is_empty(), egui::Button::new(t("Save Journal (.jrn)", "保存为记录 (.jrn)"))).clicked() {
                        req = Some(native!({
                            "op": "combine_windows",
                            "title": self.title.clone(),
                            "path": self.path.clone(),
                            "include_data": self.include_data,
                            "include_report": self.include_report,
                            "include_script": self.include_script,
                        }));
                    }
                    if ui.button(t("Close", "关闭")).clicked() {
                        close = true;
                    }
                });
                if !self.status.is_empty() {
                    ui.weak(&self.status);
                }
                if !self.error.is_empty() {
                    ui.colored_label(egui::Color32::DARK_RED, &self.error);
                }
                if !self.preview.is_empty() {
                    ui.separator();
                    egui::ScrollArea::vertical().id_salt("cw_prev").max_height(160.0).show(ui, |ui| {
                        ui.label(egui::RichText::new(&self.preview).monospace().small());
                    });
                }
            });
        (req, open && !close)
    }
}

pub struct MoveToProjectDialog {
    pub path: String,
    pub name: String,
    pub include_table: bool,
    pub include_script: bool,
    pub status: String,
    pub error: String,
}

impl MoveToProjectDialog {
    pub fn new(default_dir: &str) -> Self {
        let base = if default_dir.is_empty() {
            "workspace.qfprj".to_string()
        } else {
            format!("{}/workspace.qfprj", default_dir.trim_end_matches('/'))
        };
        Self {
            path: base,
            name: "QingFeng Project".into(),
            include_table: true,
            include_script: true,
            status: String::new(),
            error: String::new(),
        }
    }

    pub fn receive(&mut self, data: &Value) {
        self.error.clear();
        let n = data["tables"].as_u64().unwrap_or(0);
        let p = data["path"].as_str().unwrap_or("");
        self.status = format!("Updated project ({n} table(s)) at {p}");
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut close = false;
        let mut req = None;
        egui::Window::new(t("Move to/from Project", "移至项目/从项目移动"))
            .id(egui::Id::new("qf_move_to_project"))
            .open(&mut open)
            .default_width(480.0)
            .resizable(true)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    ui.label(t("Project File (.qfprj):", "项目文件 (.qfprj):"));
                    ui.add(egui::TextEdit::singleline(&mut self.path).desired_width(260.0));
                });
                ui.horizontal(|ui| {
                    ui.label(t("Project Name:", "项目名称:"));
                    ui.add(egui::TextEdit::singleline(&mut self.name).desired_width(200.0));
                });
                ui.checkbox(&mut self.include_table, t("Active Data Table", "当前数据表"));
                ui.checkbox(&mut self.include_script, t("Session Script", "会话脚本"));
                ui.horizontal(|ui| {
                    let ok = !busy && !self.path.trim().is_empty();
                    if ui.add_enabled(ok, egui::Button::new(t("Add to Project", "移入项目"))).clicked() {
                        req = Some(native!({
                            "op": "move_to_project",
                            "path": self.path.clone(),
                            "name": self.name.clone(),
                            "action": "add",
                            "include_table": self.include_table,
                            "include_script": self.include_script,
                        }));
                    }
                    if ui.add_enabled(ok, egui::Button::new(t("Remove Active Table", "从项目移出当前表"))).clicked() {
                        req = Some(native!({
                            "op": "move_to_project",
                            "path": self.path.clone(),
                            "name": self.name.clone(),
                            "action": "remove",
                            "include_table": true,
                            "include_script": false,
                        }));
                    }
                    if ui.button(t("Close", "关闭")).clicked() {
                        close = true;
                    }
                });
                if !self.status.is_empty() {
                    ui.weak(&self.status);
                }
                if !self.error.is_empty() {
                    ui.colored_label(egui::Color32::DARK_RED, &self.error);
                }
            });
        (req, open && !close)
    }
}

// ---------------------------------------------------------------------------
// Help > Search QingFeng / Scripting Index / Sample Data Folder / Quick Start / Capabilities / New
// ---------------------------------------------------------------------------

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum HelpTab {
    Search,
    ScriptingIndex,
    SampleFolder,
    QuickStart,
    Capabilities,
    WhatsNew,
}

pub struct ScriptIndexEntry {
    pub category: String,
    pub name: String,
    pub syntax: String,
    pub description: String,
    pub example: String,
}

pub struct SampleEntry {
    pub name: String,
    pub path: String,
    pub kind: String,
}

pub enum HelpAction {
    EngineRequest(Value),
    LaunchPlatform(&'static str),
    OpenBayesOptSim,
    OpenCustomDesign,
    OpenEasyDoe,
    OpenQueryBuilder,
    OpenSamplePath(String),
    InsertScript(String),
    RunScript(String),
}

pub struct HelpPaletteDialog {
    pub tab: HelpTab,
    pub search_query: String,
    pub index_query: String,
    pub index_category: String,
    pub index_items: Vec<ScriptIndexEntry>,
    pub index_total: usize,
    pub selected_index: usize,
    pub sample_dir: String,
    pub samples: Vec<SampleEntry>,
}

const SEARCH_COMMANDS: &[(&str, &str, &str, &str)] = &[
    ("Distribution", "分布", "Analyze", "Distribution"),
    ("Fit Y by X", "以 X 拟合 Y", "Analyze", "FitYbyX"),
    ("Fit Model", "拟合模型", "Analyze", "FitModel"),
    ("Multivariate", "多元", "Analyze", "Multivariate"),
    ("Principal Components", "主成分", "Analyze", "PrincipalComponents"),
    ("Factor Analysis", "因子分析", "Analyze", "FactorAnalysis"),
    ("Control Chart Builder", "控制图生成器", "Quality", "ControlChart"),
    ("Process Capability", "过程能力", "Quality", "ProcessCapability"),
    ("Pareto Plot", "Pareto 图", "Quality", "Pareto"),
    ("Neural", "神经", "Predictive", "Neural"),
    ("Partition", "分割", "Predictive", "Partition"),
    ("Bootstrap Forest", "Bootstrap 森林法", "Pro", "BootstrapForest"),
    ("Boosted Tree", "提升树", "Pro", "BoostedTree"),
    ("Support Vector Machines", "支持向量机", "Pro", "SupportVectorMachines"),
    ("Gaussian Process", "高斯过程", "Specialized", "GaussianProcess"),
    ("Bayesian Optimization", "Bayes 优化 (Turing.jl)", "Pro", "BayesianOptimization"),
    ("Functional Data Explorer", "函数数据分析器", "Pro", "FunctionalDataExplorer"),
    ("Structural Equation Models", "结构化方程模型", "Pro", "StructuralEquationModels"),
    ("Life Distribution", "寿命分布", "Reliability", "LifeDistribution"),
    ("Survival", "生存", "Reliability", "Survival"),
    ("Graph Builder", "图形生成器", "Graph", "GraphBuilder"),
    ("Profiler", "刻画器", "Graph", "Profiler"),
    ("Contour Profiler", "等高线刻画器", "Graph", "ContourProfiler"),
    ("Surface Plot", "曲面图", "Graph", "SurfacePlot"),
    ("Custom Design", "定制设计", "DOE", "__custom_design"),
    ("Easy DOE", "轻松实验设计", "DOE", "__easy_doe"),
    ("QingFeng Query Builder", "QingFeng 查询生成器", "Tables", "__query_builder"),
    ("Bayes Opt Simulator", "Bayes 优化模拟器", "Add-In", "__bayesopt_sim"),
];

impl HelpPaletteDialog {
    pub fn new(tab: HelpTab) -> Self {
        Self {
            tab,
            search_query: String::new(),
            index_query: String::new(),
            index_category: "all".into(),
            index_items: Vec::new(),
            index_total: 0,
            selected_index: 0,
            sample_dir: String::new(),
            samples: Vec::new(),
        }
    }

    pub fn initial_request(&self) -> Option<Value> {
        match self.tab {
            HelpTab::ScriptingIndex => Some(native!({
                "op": "scripting_index",
                "category": self.index_category.clone(),
                "query": self.index_query.clone(),
            })),
            HelpTab::SampleFolder => Some(native!({"op": "sample_folder_info"})),
            _ => None,
        }
    }

    pub fn receive_index(&mut self, data: &Value) {
        self.index_total = data["total"].as_u64().unwrap_or(0) as usize;
        self.index_items = data["items"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|it| ScriptIndexEntry {
                category: it["category"].as_str().unwrap_or("").into(),
                name: it["name"].as_str().unwrap_or("").into(),
                syntax: it["syntax"].as_str().unwrap_or("").into(),
                description: it["description"].as_str().unwrap_or("").into(),
                example: it["example"].as_str().unwrap_or("").into(),
            })
            .collect();
        self.selected_index = 0;
    }

    pub fn receive_samples(&mut self, data: &Value) {
        self.sample_dir = data["primary_directory"].as_str().unwrap_or("").into();
        self.samples = data["samples"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|s| SampleEntry {
                name: s["name"].as_str().unwrap_or("").into(),
                path: s["path"].as_str().unwrap_or("").into(),
                kind: s["kind"].as_str().unwrap_or("").into(),
            })
            .collect();
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<HelpAction>, bool) {
        let mut open = true;
        let mut close = false;
        let mut action = None;
        egui::Window::new(t("QingFeng Help & Reference", "QingFeng 帮助与索引"))
            .id(egui::Id::new("qf_help_palette"))
            .open(&mut open)
            .default_width(680.0)
            .default_height(420.0)
            .resizable(true)
            .show(ctx, |ui| {
                ui.horizontal_wrapped(|ui| {
                    ui.selectable_value(&mut self.tab, HelpTab::Search, t("Search QingFeng", "搜索 QingFeng"));
                    if ui.selectable_value(&mut self.tab, HelpTab::ScriptingIndex, t("Scripting Index", "脚本索引")).clicked()
                        && self.index_items.is_empty()
                    {
                        action = Some(HelpAction::EngineRequest(native!({
                            "op": "scripting_index",
                            "category": self.index_category.clone(),
                            "query": self.index_query.clone(),
                        })));
                    }
                    if ui.selectable_value(&mut self.tab, HelpTab::SampleFolder, t("Sample Data Folder", "样本数据文件夹")).clicked()
                        && self.samples.is_empty()
                    {
                        action = Some(HelpAction::EngineRequest(native!({"op": "sample_folder_info"})));
                    }
                    ui.selectable_value(&mut self.tab, HelpTab::QuickStart, t("Quick Start", "快速入门"));
                    ui.selectable_value(&mut self.tab, HelpTab::Capabilities, t("Capabilities", "功能总览"));
                    ui.selectable_value(&mut self.tab, HelpTab::WhatsNew, t("New in QingFeng", "新功能"));
                });
                ui.separator();

                match self.tab {
                    HelpTab::Search => {
                        ui.horizontal(|ui| {
                            ui.label(t("Search platforms & tools:", "搜索平台与命令:"));
                            ui.add(
                                egui::TextEdit::singleline(&mut self.search_query)
                                    .hint_text(t("e.g. Bayes, Query, Fit Model, Custom Design...", "例如: Bayes、查询、拟合模型、定制设计..."))
                                    .desired_width(340.0),
                            );
                        });
                        let q = self.search_query.to_lowercase();
                        egui::ScrollArea::vertical().id_salt("help_search").max_height(280.0).show(ui, |ui| {
                            for &(en, zh, cat, target) in SEARCH_COMMANDS {
                                if !q.is_empty()
                                    && !en.to_lowercase().contains(&q)
                                    && !zh.to_lowercase().contains(&q)
                                    && !cat.to_lowercase().contains(&q)
                                {
                                    continue;
                                }
                                ui.horizontal(|ui| {
                                    ui.weak(format!("[{cat}]"));
                                    if ui.button(format!("{} / {}", en, zh)).clicked() {
                                        action = Some(match target {
                                            "__custom_design" => HelpAction::OpenCustomDesign,
                                            "__easy_doe" => HelpAction::OpenEasyDoe,
                                            "__query_builder" => HelpAction::OpenQueryBuilder,
                                            "__bayesopt_sim" => HelpAction::OpenBayesOptSim,
                                            plat => HelpAction::LaunchPlatform(plat),
                                        });
                                        close = true;
                                    }
                                });
                            }
                        });
                    }
                    HelpTab::ScriptingIndex => {
                        ui.horizontal(|ui| {
                            ui.label(t("Filter:", "筛选:"));
                            let resp = ui.add(egui::TextEdit::singleline(&mut self.index_query).desired_width(220.0));
                            egui::ComboBox::from_id_salt("si_cat")
                                .width(130.0)
                                .selected_text(&self.index_category)
                                .show_ui(ui, |ui| {
                                    for c in ["all", "platforms", "formula", "tables", "script"] {
                                        if ui.selectable_label(self.index_category == c, c).clicked() {
                                            self.index_category = c.into();
                                            action = Some(HelpAction::EngineRequest(native!({
                                                "op": "scripting_index",
                                                "category": self.index_category.clone(),
                                                "query": self.index_query.clone(),
                                            })));
                                        }
                                    }
                                });
                            if ui.add_enabled(!busy, egui::Button::new(t("Search", "查询"))).clicked()
                                || (resp.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter)))
                            {
                                action = Some(HelpAction::EngineRequest(native!({
                                    "op": "scripting_index",
                                    "category": self.index_category.clone(),
                                    "query": self.index_query.clone(),
                                })));
                            }
                            ui.weak(format!("{} {}", self.index_total, t("entries", "条")));
                        });
                        ui.horizontal_top(|ui| {
                            egui::ScrollArea::vertical().id_salt("si_list").max_height(260.0).show(ui, |ui| {
                                ui.set_min_width(220.0);
                                for (i, it) in self.index_items.iter().enumerate() {
                                    if ui.selectable_label(self.selected_index == i, format!("[{}] {}", it.category, it.name)).clicked() {
                                        self.selected_index = i;
                                    }
                                }
                            });
                            ui.separator();
                            ui.vertical(|ui| {
                                ui.set_min_width(360.0);
                                if let Some(it) = self.index_items.get(self.selected_index) {
                                    ui.strong(&it.name);
                                    ui.label(&it.description);
                                    ui.add_space(4.0);
                                    ui.small(t("Syntax:", "语法:"));
                                    ui.label(egui::RichText::new(&it.syntax).monospace());
                                    ui.add_space(4.0);
                                    ui.small(t("Example:", "示例:"));
                                    egui::Frame::group(ui.style()).show(ui, |ui| {
                                        ui.label(egui::RichText::new(&it.example).monospace());
                                    });
                                    ui.horizontal(|ui| {
                                        if ui.button(t("Insert into Script", "插入脚本")).clicked() {
                                            action = Some(HelpAction::InsertScript(it.example.clone()));
                                            close = true;
                                        }
                                        if ui.add_enabled(!busy, egui::Button::new(t("Run Example", "运行示例"))).clicked() {
                                            action = Some(HelpAction::RunScript(it.example.clone()));
                                            close = true;
                                        }
                                    });
                                }
                            });
                        });
                    }
                    HelpTab::SampleFolder => {
                        ui.horizontal(|ui| {
                            ui.strong(t("Sample Directory:", "样本目录:"));
                            ui.label(egui::RichText::new(&self.sample_dir).monospace());
                        });
                        ui.separator();
                        egui::ScrollArea::vertical().id_salt("sf_list").max_height(260.0).show(ui, |ui| {
                            for s in &self.samples {
                                ui.horizontal(|ui| {
                                    ui.weak(format!("[{}]", s.kind));
                                    if ui.button(&s.name).clicked() {
                                        action = Some(HelpAction::OpenSamplePath(s.path.clone()));
                                        close = true;
                                    }
                                    ui.small(&s.path);
                                });
                            }
                        });
                    }
                    HelpTab::QuickStart => {
                        ui.strong(t("QingFeng Quick Start", "QingFeng 快速入门"));
                        ui.label(t(
                            "1. Open or create a data table via File > Open / New > Data Table, or import multiple CSV/XLSX files at once.\n\
                             2. Transform data with Tables (13/13 incl. QingFeng Query Builder), Rows (29/29), and Cols (46/46).\n\
                             3. Design experiments via DOE (51/51: Custom Design, Easy DOE, Screening, Classical, Mixture, Covering Array).\n\
                             4. Run any of the 102 statistical, quality, reliability, predictive, and Pro platforms under Analyze (111/111) or Graph (13/14).\n\
                             5. Use Tools > Bayes Opt Simulator or Analyze > Specialized Modeling > Bayesian Optimization for Turing.jl GP optimization.\n\
                             6. Key shortcuts: Ctrl+N New Table · Ctrl+O Open · Ctrl+F Find · Ctrl+H Replace · Ctrl+K Preferences · Ctrl+Comma Search QingFeng.",
                            "1. 通过“文件 > 打开 / 新建 > 数据表”或“导入多个文件”载入数据。\n\
                             2. 使用“表”（13/13 含 QingFeng 查询生成器）、“行”（29/29）与“列”（46/46）整理数据与公式。\n\
                             3. 在“实验设计”（51/51）构建定制设计、轻松实验设计、筛选设计、混料设计与覆盖阵列。\n\
                             4. 在“分析”（111/111）与“图形”（13/14）运行 102 个统计、质量、可靠性、预测与 Pro 平台。\n\
                             5. 使用 Bayes 优化模拟器或 Bayesian Optimization 调用 Turing.jl 高斯过程贝叶斯优化。\n\
                             6. 常用快捷键：Ctrl+N 新建 · Ctrl+O 打开 · Ctrl+F 查找 · Ctrl+H 替换 · Ctrl+K 首选项 · Ctrl+, 搜索 QingFeng。",
                        ));
                    }
                    HelpTab::Capabilities => {
                        ui.strong(t("QingFeng Capabilities", "QingFeng 功能总览"));
                        ui.label(t(
                            "• 100% Analyze (111/111), DOE (51/51), Cols (46/46), Rows (29/29), Tables (13/13), Tools (13/13), Platform (6/6).\n\
                             • 102 registered analytical & graphical platforms backed by Julia (StatsBase, Distributions, Optim, GLM, MultivariateStats, Clustering, HypothesisTests, CairoMakie, lazy Turing.jl v0.49).\n\
                             • Native Apache Arrow IPC (.qf) tables, CSV/Excel/SQLite/PostgreSQL/ODBC connectors, 6 document formats (.jrn, .qfprj, .qfflow, .qfnb, .qfapp, .qfaddin).\n\
                             • Full local script engine (QFScript + Julia Script) with live Scripting Index, Snippets, Bracket Balance, Block Folding, and Step Debugger.",
                            "• 完整覆盖分析（111/111）、实验设计（51/51）、列（46/46）、行（29/29）、表（13/13）、工具（13/13）、平台（6/6）。\n\
                             • 102 个内置统计/图形平台，基于 Julia 生态（StatsBase、Distributions、Optim、GLM、MultivariateStats、Clustering、HypothesisTests、CairoMakie 与按需加载的 Turing.jl v0.49）。\n\
                             • 原生 Apache Arrow IPC (.qf) 数据表、CSV/Excel/SQLite/PostgreSQL/ODBC 连接器与 6 种文档格式。\n\
                             • 内置本地脚本引擎（QFScript 与 Julia 脚本），支持脚本索引、代码段库、括号匹配、代码块折叠与逐句调试。",
                        ));
                    }
                    HelpTab::WhatsNew => {
                        ui.strong(t("New in QingFeng", "QingFeng 新功能"));
                        ui.label(t(
                            "• All 22 Pro platforms + lazy Turing.jl v0.49 Bayesian Optimization extension + native Bayes Opt Simulator add-in.\n\
                             • Tables > QingFeng Query Builder with visual SELECT / WHERE / GROUP BY / ORDER BY / LIMIT, SQL preview, and View > Running Queries monitor.\n\
                             • File > Import Multiple Files, Publish to self-contained HTML, Print Preview / Page Setup, and 12-page Preferences.\n\
                             • Script Editor productivity suite: Balance, Toggle Folding, Insert/New Snippets, and Step-by-Step Script Debugger.\n\
                             • Help > Search QingFeng palette (Ctrl+,), live Scripting Index, Sample Data Folder, Window > Combine Windows & Move to/from Project.",
                            "• 新增全部 22 项 Pro 平台、按需加载的 Turing.jl v0.49 贝叶斯优化扩展与原生 Bayes 优化模拟器插件。\n\
                             • 新增“表 > QingFeng 查询生成器”（可视化 SELECT/WHERE/GROUP BY/ORDER BY/LIMIT、SQL 预览）与“视图 > 正在运行的查询”监视器。\n\
                             • 新增“导入多个文件”、自包含 HTML 发布、打印预览/页面设置与 12 页首选项。\n\
                             • 新增脚本编辑器工具链：括号匹配、代码块折叠、代码段库与逐句调试器。\n\
                             • 新增全局搜索启动器（Ctrl+,）、实时脚本索引、样本目录浏览器、组合窗口与项目移入/移出。",
                        ));
                    }
                }

                ui.separator();
                if ui.button(t("Close", "关闭")).clicked() {
                    close = true;
                }
            });
        (action, open && !close)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn balance_brackets_matches_and_detects_errors() {
        let ok = balance_brackets("Fit Model( Y( :Y ), Effects( {:A, :B} ) );").unwrap();
        assert_eq!((ok.2, ok.3), ('(', ')'));
        assert!(balance_brackets("For( i = 1, [1, 2) );").is_err());
        assert!(balance_brackets("Print( \"hello (world\" );").is_ok());
    }

    #[test]
    fn fold_script_blocks_collapses_multiline_blocks() {
        let src = "function f(x)\n    y = x + 1\n    return y\nend\nprintln(f(2))";
        let (folded, count) = fold_script_blocks(src);
        assert_eq!(count, 1);
        assert!(folded.contains("lines folded"));
        assert!(folded.contains("println(f(2))"));
    }
}
