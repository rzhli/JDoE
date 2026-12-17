// Menu bar contents. Order, separators, shortcuts, cascades, window-class
// visibility and icon placement follow the reference recording and built-in
// menu tables recovered from the reference executable (see
// docs/evidence/menu-bar-20261120.md and docs/evidence/menus-20261205.md).
// Entries QingFeng cannot perform yet carry no command and are drawn disabled.
impl Workbench {
    fn menus(&mut self, ui: &mut Ui, ctx: &egui::Context) {
        let mut chosen = None;
        egui::MenuBar::new().ui(ui, |ui| {
            ui.set_min_height(26.0);
            // Matches JMPMenuProvider::includeTopLevelMenu (0x144d572c0):
            // Home (type 6) hides Edit, Rows and Cols; Script/Log (type 4)
            // keeps Edit and hides Rows and Cols.
            let show_edit = self.tab != Tab::Home;
            let show_rows_cols = !matches!(self.tab, Tab::Home | Tab::Script);
            self.top_menu(ui, t("File", "文件(F)"), &mut chosen, Self::file_menu);
            if show_edit {
                self.top_menu(ui, t("Edit", "编辑(E)"), &mut chosen, Self::edit_menu);
            }
            self.top_menu(ui, t("Tables", "表(T)"), &mut chosen, Self::tables_menu);
            if show_rows_cols {
                self.top_menu(ui, t("Rows", "行(R)"), &mut chosen, Self::rows_tree);
                self.top_menu(ui, t("Cols", "列(C)"), &mut chosen, Self::columns_tree);
            }
            self.top_menu(ui, t("DOE", "实验设计(D)"), &mut chosen, Self::doe_menu);
            self.top_menu(ui, t("Analyze", "分析(A)"), &mut chosen, Self::analyze_menu);
            self.top_menu(ui, t("Graph", "图形(G)"), &mut chosen, Self::graph_menu);
            self.top_menu(ui, t("Tools", "工具(O)"), &mut chosen, Self::tools_menu);
            self.top_menu(ui, t("View", "视图(V)"), &mut chosen, Self::view_menu);
            self.top_menu(ui, t("Window", "窗口(W)"), &mut chosen, Self::window_menu);
            self.top_menu(ui, t("Help", "帮助(H)"), &mut chosen, Self::help_menu);
        });
        if let Some(command) = chosen {
            self.run_menu(command, ctx);
        }
    }

    fn top_menu(
        &self,
        ui: &mut Ui,
        title: &str,
        chosen: &mut Option<crate::menu_bar::Cmd>,
        build: fn(&Self) -> Vec<crate::menu_bar::Node>,
    ) {
        ui.menu_button(title, |ui| {
            if let Some(command) = crate::menu_bar::show(ui, build(self)) {
                *chosen = Some(command);
            }
        });
    }

    fn file_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            icons::Icon,
            menu_bar::{Cmd, Glyph, Node, Sep, item, text},
            nodes,
        };
        let available = self.online() && !self.busy;
        let table = available && self.snapshot.loaded && self.tab == Tab::Data;
        let mut recent: Vec<Node> = self
            .snapshot
            .recent_files
            .iter()
            .map(|path| text(path.clone()).cmd(Cmd::Recent(path.clone())).into())
            .collect();
        if recent.is_empty() {
            recent.push(item("(None)", "(无)").into());
        }
        nodes![
            item("New", "新建(N)").sub(nodes![
                item("Data Table", "数据表(D)")
                    .key("Ctrl+N")
                    .icon(Icon::NewTable)
                    .cmd(Cmd::NewTable)
                    .when(available),
                item("Script", "脚本(S)")
                    .key("Ctrl+T")
                    .icon(Icon::Script)
                    .cmd(Cmd::NewScript(false))
                    .when(available),
                item("QingFeng Notebook", "QingFeng 笔记本")
                    .key("Ctrl+Shift+B")
                    .cmd(Cmd::Doc(crate::documents::DocKind::Notebook))
                    .when(available),
                item("Julia Script", "Julia 脚本")
                    .key("Ctrl+Shift+Y")
                    .icon(Icon::Julia)
                    .cmd(Cmd::NewScript(true))
                    .when(available),
                item("SAS Program", "SAS 程序").key("Ctrl+Shift+N"),
                item("Journal", "记录")
                    .key("Ctrl+Shift+J")
                    .cmd(Cmd::Doc(crate::documents::DocKind::Journal))
                    .when(available),
                item("Database Query", "数据库查询(Q)")
                    .key("Ctrl+Shift+D")
                    .icon(Icon::Database)
                    .cmd(Cmd::Database)
                    .when(available),
                item("Project", "项目")
                    .key("Ctrl+Shift+P")
                    .cmd(Cmd::Doc(crate::documents::DocKind::Project))
                    .when(available),
                item("Application", "应用程序")
                    .key("Ctrl+Shift+A")
                    .cmd(Cmd::Doc(crate::documents::DocKind::App))
                    .when(available),
                item("Dashboard", "仪表板")
                    .cmd(Cmd::Doc(crate::documents::DocKind::Dashboard))
                    .when(available),
                item("Add-In", "插件")
                    .cmd(Cmd::Doc(crate::documents::DocKind::AddIn))
                    .when(available),
                item("Workflow", "工作流")
                    .key("Ctrl+Shift+K")
                    .cmd(Cmd::Doc(crate::documents::DocKind::Workflow))
                    .when(available),
            ]),
            Sep,
            item("Open...", "打开(O)...")
                .key("Ctrl+O")
                .icon(Icon::Open)
                .cmd(Cmd::Open)
                .when(available),
            item("Quick Open", "快速打开(Q)")
                .key("Alt+Shift+O")
                .cmd(Cmd::QuickOpen)
                .when(available),
            item("Import Multiple Files...", "导入多个文件...")
                .cmd(Cmd::ImportMultiple)
                .when(available),
            item("Connect To", "连接至").sub(nodes![
                item("Data Connectors...", "数据连接器...")
                    .cmd(Cmd::Database)
                    .when(available),
                text("ODBC").sub(nodes![
                    item("Query Builder", "查询生成器")
                        .icon(Icon::Database)
                        .cmd(Cmd::Database)
                        .when(available),
                    item("Open Database Table", "打开数据库表")
                        .cmd(Cmd::Doc(crate::documents::DocKind::DbOpen))
                        .when(available),
                    item("Save Table...", "保存表(S)...")
                        .cmd(Cmd::Doc(crate::documents::DocKind::DbSave))
                        .when(table),
                ]),
                text("Historian").sub(nodes![
                    item("AspenTech IP.21 Server...", "AspenTech IP.21 服务器..."),
                    item("PI Server...", "PI 服务器..."),
                ]),
            ]),
            item("Close", "关闭(C)")
                .key("Ctrl+W")
                .cmd(Cmd::Close)
                .when(self.tab != Tab::Home),
            Sep,
            item("Save", "保存(S)")
                .key("Ctrl+S")
                .icon(Icon::Save)
                .cmd(Cmd::Save)
                .when(table),
            item("Save As...", "另存为(A)...")
                .cmd(Cmd::SaveAs)
                .when(table),
            item("Revert", "恢复")
                .cmd(Cmd::Revert)
                .when(table && self.saved_path.is_some()),
            Sep,
            item("Export...", "导出...").cmd(Cmd::Export).when(table),
            item("Publish", "发布").sub(nodes![
                item(
                    "Publish Reports to QingFeng Live...",
                    "将报表发布至 QingFeng Live..."
                ),
                item("Publish Data to QingFeng Live...", "将数据发布至 QingFeng Live..."),
                Sep,
                item(
                    "Publish Reports to QingFeng Public...",
                    "将报表发布至 QingFeng Public..."
                ),
                item("Publish to File...", "发布至文件...")
                    .cmd(Cmd::PublishToFile)
                    .when(available && (self.snapshot.loaded || self.snapshot.report.ok)),
                Sep,
                item("Manage Connections...", "管理连接..."),
            ]),
            Sep,
            item("Internet Open...", "从 Internet 打开...").sub(nodes![
                item("Web Page...", "网页..."),
                text("Google Sheets..."),
            ]),
            Sep,
            item("Preferences", "首选项(F)")
                .key("Ctrl+K")
                .cmd(Cmd::Preferences),
            Sep,
            item("Print...", "打印(P)...")
                .key("Ctrl+P")
                .glyph(Glyph::Doc)
                .cmd(Cmd::PrintPreview)
                .when(self.snapshot.loaded || self.snapshot.report.ok),
            item("Print Preview", "打印预览(V)")
                .icon(Icon::Search)
                .cmd(Cmd::PrintPreview)
                .when(self.snapshot.loaded || self.snapshot.report.ok),
            item("Page Setup...", "页面设置(G)...")
                .cmd(Cmd::PageSetup),
            Sep,
            item("Recent Files", "最近使用的文件(E)").sub(recent),
            Sep,
            item("Save Session Script...", "保存会话脚本...").cmd(Cmd::SaveSessionScript),
            item("Exit QingFeng", "退出 QingFeng(X)")
                .key("Ctrl+Q")
                .cmd(Cmd::Quit),
        ]
    }

    fn edit_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            icons::Icon,
            menu_bar::{Cmd, Node, Sep, item},
            nodes,
            row_menu::RowMenuAction,
        };
        let data = self.tab == Tab::Data && self.snapshot.loaded && !self.busy;
        let copy = self.tab == Tab::EasyDoe && self.easy_doe.can_copy()
            || self.tab == Tab::Data && self.selected_cell.is_some();
        // Matches JMPMenuProvider::includeItem (0x144a69e40):
        // Script/Log (type 4), Report (type 3), DataTable/Dialogs (type 1).
        let is_script = self.tab == Tab::Script;
        let is_report = self.tab == Tab::Report;
        let is_table_or_dialog = !is_script && !is_report;
        let mut nodes: Vec<Node> = nodes![
            item("Undo", "撤销(U)")
                .key("Ctrl+Z")
                .cmd(Cmd::Undo)
                .when(data && self.snapshot.table_options["can_undo"] == true),
            item("Redo", "恢复(R)")
                .key("Ctrl+Y")
                .cmd(Cmd::Redo)
                .when(data && self.snapshot.table_options["can_redo"] == true),
            Sep,
            item("Cut", "剪切(T)")
                .key("Ctrl+X")
                .icon(Icon::Cut)
                .cmd(Cmd::Cut)
                .when(data && self.selected_cell.is_some()),
            item("Copy", "复制(C)")
                .key("Ctrl+C")
                .icon(Icon::Copy)
                .cmd(Cmd::Copy)
                .when(copy),
        ];
        if is_report {
            nodes.push(
                item("Copy As Text", "复制为文本")
                    .cmd(Cmd::CopyAsText)
                    .when(self.snapshot.report.ok)
                    .into(),
            );
        }
        if is_table_or_dialog {
            nodes.extend(nodes![
                item("Copy With Full Precision", "以全精度复制")
                    .key("Ctrl+Alt+C")
                    .cmd(Cmd::CopyFullPrecision)
                    .when(data && self.selected_cell.is_some()),
                item("Copy With Column Names", "带列名一起复制")
                    .key("Ctrl+Shift+C")
                    .cmd(Cmd::CopyWithColumnNames)
                    .when(data && self.snapshot.page.total > 0),
            ]);
        }
        nodes.push(
            item("Paste", "粘贴(P)")
                .key("Ctrl+V")
                .icon(Icon::Paste)
                .cmd(Cmd::Paste)
                .when(!self.busy && (data || self.clipboard_focus.is_some()))
                .into(),
        );
        if is_table_or_dialog {
            nodes.push(
                item("Paste With Column Names", "带列名一起粘贴")
                    .key("Ctrl+Shift+V")
                    .cmd(Cmd::PasteWithColumnNames)
                    .when(data)
                    .into(),
            );
        }
        nodes.extend(nodes![
            item("Clear", "清除")
                .cmd(Cmd::ClearSelection)
                .when(data && self.selected_cell.is_some()),
            item("Edit", "编辑")
                .key("F2")
                .cmd(Cmd::EditActiveCell)
                .when(data && self.selected_cell.is_some()),
            item("Select All", "全选(A)")
                .key("Ctrl+A")
                .cmd(Cmd::Row(RowMenuAction::Request(
                    self.row_request("select_all")
                )))
                .when(data && self.snapshot.page.total > 0),
            item("Save Selection As...", "将选定内容另存为...")
                .cmd(Cmd::SaveSelectionAs)
                .when(data && self.snapshot.rows_panel.selected > 0),
        ]);
        if is_script {
            nodes.extend(nodes![
                Sep,
                item("Encrypt Script", "加密脚本"),
                item("Import as Data", "作为数据导入")
                    .cmd(Cmd::ScriptImportAsData)
                    .when(self.online() && !self.busy),
                item("Run Script", "运行脚本(N)")
                    .key("Ctrl+R")
                    .cmd(Cmd::RunActiveScript)
                    .when(self.online() && !self.busy),
                item("Debug Script", "调试脚本(D)")
                    .cmd(Cmd::ScriptDebug)
                    .when(self.online() && !self.busy),
                item("Stop Script", "停止运行脚本(S)")
                    .cmd(Cmd::ScriptStopDebug)
                    .when(self.script_debug.is_some() || !self.busy),
            ]);
        }
        let can_search = !self.busy && (data || is_script || (is_report && self.snapshot.report.ok));
        let has_find_query = self.find_replace.as_ref().is_some_and(|f| !f.query.is_empty());
        nodes.extend(nodes![
            Sep,
            item("Search", "搜索(H)").sub(nodes![
                item("Find...", "查找(F)...")
                    .key("Ctrl+F")
                    .icon(Icon::Search)
                    .cmd(Cmd::OpenFind { replace: false, goto_line: false })
                    .when(can_search),
                item("Find Next", "查找下一个(N)")
                    .key("F3")
                    .cmd(Cmd::FindStep { backward: false })
                    .when(can_search && has_find_query),
                Sep,
                item("Find Next (Selected)", "查找下一个（选定）")
                    .cmd(Cmd::FindStep { backward: false })
                    .when(can_search),
                item("Find Previous (Selected)", "查找上一个（选定）")
                    .cmd(Cmd::FindStep { backward: true })
                    .when(can_search),
                Sep,
                item("Replace", "替换(R)")
                    .key("Ctrl+H")
                    .cmd(Cmd::OpenFind { replace: true, goto_line: false })
                    .when(data || is_script),
                item("Replace and Find Next", "替换并查找下一个(T)")
                    .cmd(Cmd::ReplaceStep { all: false, and_next: true })
                    .when((data || is_script) && has_find_query),
                item("Replace All", "全部替换(A)")
                    .cmd(Cmd::ReplaceStep { all: true, and_next: false })
                    .when((data || is_script) && has_find_query),
                Sep,
                item("Use Selection For Find", "使用选择项进行查找")
                    .cmd(Cmd::UseSelectionForFind { for_replace: false })
                    .when(can_search),
                item("Use Selection For Replace", "使用选择项进行替换")
                    .cmd(Cmd::UseSelectionForFind { for_replace: true })
                    .when(data || is_script),
            ]),
            Sep,
        ]);
        if is_script {
            nodes.extend(nodes![
                item("Go to Line...", "转至行(G)...")
                    .cmd(Cmd::OpenFind { replace: false, goto_line: true })
                    .when(!self.busy),
                item("Balance", "平衡")
                    .cmd(Cmd::ScriptBalance)
                    .when(!self.busy),
                item("Toggle Folding", "切换折叠")
                    .cmd(Cmd::ScriptToggleFold)
                    .when(!self.busy),
                item("Comment/Uncomment", "注释/取消注释")
                    .cmd(Cmd::ScriptCommentToggle)
                    .when(!self.busy),
                item("Reconversion", "重新转换"),
                item("Insert Snippet", "插入代码段")
                    .cmd(Cmd::ScriptSnippets { creating: false })
                    .when(!self.busy),
                item("New Snippet", "新建代码段")
                    .cmd(Cmd::ScriptSnippets { creating: true })
                    .when(!self.busy),
                item("Reformat Script", "重新格式化脚本")
                    .cmd(Cmd::ScriptReformat)
                    .when(!self.busy),
                item("Capture to Notebook", "捕获到笔记本")
                    .cmd(Cmd::CaptureNotebook)
                    .when(self.online() && !self.busy),
            ]);
        } else {
            nodes.push(
                item("Journal", "记录(J)")
                    .key("Ctrl+J")
                    .cmd(Cmd::CaptureJournal)
                    .when(
                        self.online()
                            && !self.busy
                            && (self.snapshot.loaded || self.snapshot.report.ok),
                    )
                    .into(),
            );
            if is_report {
                nodes.extend(nodes![
                    item("Capture to Notebook", "捕获到笔记本")
                        .cmd(Cmd::CaptureNotebook)
                        .when(self.online() && !self.busy),
                    Sep,
                    item("Properties", "属性")
                        .cmd(Cmd::ReportProperties)
                        .when(self.snapshot.report.ok),
                ]);
            }
        }
        nodes
    }

    fn tables_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::menu_bar::{Cmd, Glyph, Node, text};
        let mut nodes = Vec::new();
        for command in crate::table_menu::Command::ALL {
            if command.separator_before() {
                nodes.push(Node::Sep);
            }
            nodes.push(
                text(command.label())
                    .glyph(Glyph::Table(command))
                    .cmd(Cmd::Table(command))
                    .when(self.online() && !self.busy)
                    .into(),
            );
        }
        nodes
    }

    fn row_request(&self, action: &str) -> Value {
        native!({"op":"row_menu", "action":action,
            "table_generation":self.snapshot.table_generation,
            "row":self.selected_cell.map_or(0, |(r, _)| r).max(1),
            "columns":self.menu_columns()})
    }

    fn rows_tree(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            menu_bar::{Cmd, Glyph, Node, Sep, item, text},
            nodes,
            row_menu::{RowDialogKind, RowMenuAction},
        };
        let data = self.tab == Tab::Data && self.snapshot.loaded && !self.busy;
        let loaded = data && self.snapshot.page.total > 0;
        let selected = data && self.snapshot.rows_panel.selected > 0;
        let active = loaded && (selected || self.selected_cell.is_some_and(|(r, _)| r > 0));
        let request = |action: &str| Cmd::Row(RowMenuAction::Request(self.row_request(action)));
        let dialog = |kind| Cmd::Row(RowMenuAction::Dialog(kind));
        let palette = |action: &str, count: usize| {
            let valued = |value: usize| {
                let mut data = self.row_request(action);
                data["value"] = native!(value);
                Cmd::Row(RowMenuAction::Request(data))
            };
            let mut nodes: Vec<Node> = vec![item("Default", "默认").cmd(valued(0)).into()];
            for index in 1..=count {
                nodes.push(if action == "color" {
                    text(index.to_string())
                        .glyph(Glyph::Swatch(crate::row_menu::color(index)))
                        .cmd(valued(index))
                        .into()
                } else {
                    text(format!("{} {index}", crate::row_menu::marker(index)))
                        .cmd(valued(index))
                        .into()
                });
            }
            nodes
        };
        nodes![
            item("Hide and Exclude", "隐藏和排除")
                .key("Ctrl+Shift+E")
                .cmd(request("hide_exclude"))
                .when(selected),
            item("Exclude/Unexclude", "排除/撤销排除")
                .key("Ctrl+E")
                .glyph(Glyph::NoSign)
                .cmd(request("toggle_exclude"))
                .when(selected),
            item("Hide/Unhide", "隐藏/撤销隐藏")
                .glyph(Glyph::Mask)
                .cmd(request("toggle_hide"))
                .when(selected),
            item("Label/Unlabel", "添加标签/撤销标签")
                .glyph(Glyph::Tag)
                .cmd(request("toggle_label"))
                .when(selected),
            item("Colors", "着色")
                .sub(palette("color", 12))
                .when(selected),
            item("Markers", "标记")
                .sub(palette("marker", 9))
                .when(selected),
            Sep,
            item("Next Selected", "下一选定行")
                .key("F7")
                .cmd(request("next_selected"))
                .when(selected),
            item("Previous Selected", "上一选定行")
                .key("F6")
                .cmd(request("previous_selected"))
                .when(selected),
            item("Row Selection", "行选择").sub(nodes![
                item("Go to Row...", "转至行...")
                    .cmd(dialog(RowDialogKind::GoTo))
                    .when(loaded),
                item("Invert Row Selection", "反转行选择")
                    .cmd(request("invert_select"))
                    .when(loaded),
                Sep,
                item("Select All Rows", "选择所有行")
                    .cmd(request("select_all"))
                    .when(loaded),
                item("Select Excluded", "选择排除行")
                    .cmd(request("select_excluded"))
                    .when(data && self.snapshot.rows_panel.excluded > 0),
                item("Select Hidden", "选择隐藏行")
                    .cmd(request("select_hidden"))
                    .when(data && self.snapshot.rows_panel.hidden > 0),
                item("Select Labeled", "选择已添加标签行")
                    .cmd(request("select_labeled"))
                    .when(data && self.snapshot.rows_panel.labeled > 0),
                Sep,
                item("Select Where...", "选择符合条件的行...")
                    .cmd(Cmd::Row(RowMenuAction::RowFilter))
                    .when(loaded),
                item("Select Matching Cells", "选择匹配单元格")
                    .cmd(request("matching"))
                    .when(active),
                item("Select All Matching Cells", "选择所有匹配单元格")
                    .cmd(request("matching_any"))
                    .when(active),
                item("Select Randomly...", "随机选择...")
                    .cmd(dialog(RowDialogKind::Random))
                    .when(loaded),
                item("Select Dominant...", "选择占优...")
                    .cmd(dialog(RowDialogKind::Dominant))
                    .when(loaded),
                item("Select Duplicate Rows", "选择重复行")
                    .cmd(dialog(RowDialogKind::Duplicates))
                    .when(loaded),
                item("Name Selection in Column...", "在列中指明选择项...")
                    .cmd(dialog(RowDialogKind::NameSelection))
                    .when(loaded),
            ]),
            Sep,
            item("Clear Row States", "清除行状态")
                .cmd(request("clear_states"))
                .when(loaded),
            item("Clear Selected Row States", "清除选定行状态")
                .cmd(request("clear_selected_states"))
                .when(selected),
            item("Color or Mark by Column...", "按列设定颜色或标记...")
                .cmd(dialog(RowDialogKind::ColorByColumn))
                .when(loaded),
            item("Row Editor", "行编辑器")
                .cmd(Cmd::Row(RowMenuAction::RowEditor))
                .when(loaded),
            Sep,
            item("Delete Rows", "删除行")
                .cmd(Cmd::Row(RowMenuAction::DeleteRows))
                .when(active),
            Sep,
            item("Add Rows...", "添加行...")
                .cmd(Cmd::Row(RowMenuAction::AddRows))
                .when(data),
            item("Move Rows...", "移动行...")
                .cmd(dialog(RowDialogKind::Move))
                .when(active),
            Sep,
            item("Data Filter", "数据过滤器")
                .icon(crate::icons::Icon::Filter)
                .cmd(Cmd::Row(RowMenuAction::DataFilter))
                .when(data),
        ]
    }

    fn columns_tree(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            column_menu::Action,
            menu_bar::{Cmd, Glyph, Sep, item, text},
            nodes,
        };
        let data = self.tab == Tab::Data && self.snapshot.loaded && !self.busy;
        let names = self.menu_columns();
        let any = data && !self.snapshot.columns.is_empty();
        let selected = data && !names.is_empty();
        let request = |action: &str| {
            native!({"op":"column_menu", "action":action,
                "table_generation":self.snapshot.table_generation, "columns":names})
        };
        let send = |action: &str| Cmd::Col(Action::Request(request(action)));
        let with = |action: &str, key: &str, value: &str| {
            let mut data = request(action);
            data[key] = native!(value);
            Cmd::Col(Action::Request(data))
        };
        let dialog = |kind: &'static str| Cmd::Col(Action::Dialog(kind));
        let flagged = |flag: &str| {
            selected
                && names
                    .iter()
                    .all(|n| self.snapshot.column_options["attributes"][n.as_str()][flag] == true)
        };
        let flag = |english: &'static str, chinese: &'static str, flag: &str, glyph: Glyph| {
            let entry = item(english, chinese)
                .cmd(with("flag", "flag", flag))
                .when(selected);
            if flagged(flag) {
                entry.checked(true)
            } else {
                entry.glyph(glyph)
            }
        };
        let role = |entry: crate::menu_bar::Item, role: &str| {
            entry.cmd(with("role", "role", role)).when(selected)
        };
        nodes![
            item("New Columns...", "新建列...")
                .cmd(Cmd::Col(Action::New))
                .when(data),
            item("Column Selection", "列选择").sub(nodes![
                item("Go to...", "转至...").cmd(dialog("goto")).when(any),
                item("Next Selected Column", "下一个选定列")
                    .cmd(Cmd::Col(Action::Select("next")))
                    .when(data),
                item("Previous Selected Column", "上一个选定列")
                    .cmd(Cmd::Col(Action::Select("previous")))
                    .when(data),
                item("Invert Column Selection", "反转列选择")
                    .cmd(Cmd::Col(Action::Select("invert")))
                    .when(data),
            ]),
            item("Reorder Columns", "列重新排序").sub(nodes![
                item("Move Selected Columns...", "移动选定列...")
                    .cmd(dialog("move"))
                    .when(selected),
                Sep,
                item("Original Order", "原始顺序")
                    .cmd(with("reorder", "order", "original"))
                    .when(data),
                item("Reorder by Name", "按名称重新排序")
                    .cmd(with("reorder", "order", "name"))
                    .when(data),
                item("Reorder by Data Type", "按数据类型重新排序")
                    .cmd(with("reorder", "order", "data_type"))
                    .when(data),
                item("Reorder by Modeling Type", "按建模类型重新排序")
                    .cmd(with("reorder", "order", "modeling"))
                    .when(data),
                item("Reverse Order", "倒序")
                    .cmd(with("reorder", "order", "reverse"))
                    .when(data),
            ]),
            Sep,
            item("Column Info...", "列信息...")
                .cmd(dialog("info"))
                .when(selected),
            item("Columns Manager", "列管理器")
                .glyph(Glyph::Manager)
                .cmd(dialog("manager"))
                .when(any),
            item("Standardize Attributes...", "标准化特性...")
                .cmd(dialog("attributes"))
                .when(selected),
            item("Preselect Role", "预选择角色").sub(nodes![
                role(item("No Role", "无角色"), "none"),
                role(text("X").glyph(Glyph::Letter('X')), "x"),
                role(text("Y").glyph(Glyph::Letter('Y')), "y"),
                role(item("Weight", "权重").glyph(Glyph::Letter('W')), "weight"),
                role(item("Freq", "频数").glyph(Glyph::Letter('F')), "freq"),
                role(
                    item("Validation", "验证").glyph(Glyph::Letter('V')),
                    "validation"
                ),
            ]),
            item("Formula...", "公式...")
                .icon(crate::icons::Icon::Plus)
                .cmd(Cmd::Col(Action::Formula))
                .when(data),
            Sep,
            flag("Label/Unlabel", "添加标签/撤销标签", "label", Glyph::Tag),
            flag(
                "Scroll Lock/Unlock",
                "滚动锁定/撤销锁定",
                "frozen",
                Glyph::None
            ),
            flag("Hide/Unhide", "隐藏/撤销隐藏", "hidden", Glyph::Mask),
            flag(
                "Exclude/Unexclude",
                "排除/撤销排除",
                "excluded",
                Glyph::NoSign
            ),
            flag("Use for Marker", "用于标记", "marker", Glyph::Pin),
            Sep,
            item("Recode...", "重新编码...")
                .glyph(Glyph::Pencil)
                .cmd(dialog("recode"))
                .when(data && names.len() == 1),
            item("Utilities", "实用工具").sub(nodes![
                item("Compress Selected Columns", "压缩选定列")
                    .cmd(send("compress"))
                    .when(selected),
                Sep,
                item("Text to Columns...", "生成文本列...")
                    .cmd(send("text"))
                    .when(selected),
                item("Make Indicator Columns...", "生成指示符列...")
                    .cmd(send("indicator"))
                    .when(selected),
                item("Combine Columns...", "组合列...")
                    .cmd(dialog("combine"))
                    .when(selected),
                Sep,
                item("Make Binning Formula...", "生成分箱公式...")
                    .cmd(dialog("bins"))
                    .when(selected),
                item("New Column by Text Matching...", "通过文本匹配新建列...")
                    .cmd(dialog("text_match"))
                    .when(selected),
                item("Labels to Codes...", "标签转换为代码...")
                    .cmd(send("labels_to_codes"))
                    .when(selected),
                item("Codes to Labels...", "代码转换为标签...")
                    .cmd(send("codes_to_labels"))
                    .when(selected),
            ]),
            item("Column Names", "列名称").sub(nodes![
                item("Move up", "上移").cmd(send("promote")).when(selected),
                item("Move up and append", "上移和追加")
                    .cmd(send("promote_append"))
                    .when(selected),
                item("Move down", "下移").cmd(send("demote")).when(selected),
                item("Recode Column Names...", "重新编码列名称...")
                    .glyph(Glyph::Pencil)
                    .cmd(dialog("rename"))
                    .when(selected),
            ]),
            item("Clear Cell Colors", "清除单元格颜色")
                .cmd(send("clear_colors"))
                .when(selected),
            item("Reset Display Width", "重置显示宽度")
                .cmd(Cmd::Col(Action::ResetWidth))
                .when(selected),
            Sep,
            item("Group Columns", "组合列")
                .cmd(dialog("group"))
                .when(selected),
            item("Ungroup Columns", "取消组合列")
                .cmd(send("ungroup"))
                .when(selected),
            item("Expand All Column Groups", "展开所有列组")
                .cmd(send("expand_groups"))
                .when(selected),
            item("Collapse All Column Groups", "折叠所有列组")
                .cmd(send("collapse_groups"))
                .when(selected),
            Sep,
            item("Delete Columns", "删除列")
                .cmd(Cmd::Col(Action::Delete))
                .when(selected),
        ]
    }

    fn doe_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            menu_bar::{Cmd, Glyph, Item, Node, Sep, item},
            nodes,
        };
        let free = !self.busy;
        // The reference keeps implemented launchers available without a table;
        // their dialogs can then select or request a data source.
        let engine = self.online() && !self.busy;
        let sse = |entries: &[(&'static str, &'static str, &'static str)]| -> Vec<Node> {
            entries
                .iter()
                .map(|&(id, en, zh)| Node::from(item(en, zh).cmd(Cmd::SampleSize(id)).when(engine)))
                .collect()
        };
        let group = |mut first: Vec<Node>, second: Vec<Node>, third: Vec<Node>| {
            for part in [second, third] {
                if !part.is_empty() {
                    first.push(Node::Sep);
                    first.extend(part);
                }
            }
            first
        };
        let design = |entry: Item| entry.glyph(Glyph::Design);
        let _ = design;
        use crate::classical_doe::ClassicalKind;
        nodes![
            item("Custom Design", "定制设计")
                .glyph(Glyph::DoeCustom)
                .cmd(Cmd::CustomDesign)
                .when(free),
            item("Augment Design", "扩充设计")
                .glyph(Glyph::DoeAugment)
                .cmd(Cmd::AugmentDesign)
                .when(free),
            item("Easy DOE", "轻松实验设计")
                .glyph(Glyph::DoeEasy)
                .cmd(Cmd::EasyDoe)
                .when(free),
            Sep,
            item("Definitive Screening", "确定性筛选").sub(nodes![
                item("Definitive Screening Design", "确定性筛选设计")
                    .glyph(Glyph::DoeDsd)
                    .cmd(Cmd::ScreeningDesign)
                    .when(free),
                item("Fit Definitive Screening", "拟合确定性筛选")
                    .glyph(Glyph::FitDsd)
                    .cmd(Cmd::ScreeningFit)
                    .when(engine),
            ]),
            item("Classical", "经典").sub(nodes![
                item("Factor Screening", "因子筛选").sub(nodes![
                    item("Screening Design", "筛选设计")
                        .glyph(Glyph::DoeScreening)
                        .cmd(Cmd::ClassicalDoe(ClassicalKind::Screening))
                        .when(engine),
                    item("Fit Two Level Screening", "拟合两水平筛选")
                        .glyph(Glyph::HalfNormal)
                        .cmd(Cmd::Launch("FitTwoLevelScreening"))
                        .when(engine),
                ]),
                item("Response Surface Design", "响应曲面设计")
                    .glyph(Glyph::DoeRsm)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::ResponseSurface))
                    .when(engine),
                item("Full Factorial Design", "完全析因设计")
                    .glyph(Glyph::DoeCube)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::FullFactorial))
                    .when(engine),
                item("Mixture Design", "混料设计")
                    .glyph(Glyph::Ternary)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::Mixture))
                    .when(engine),
                item("Taguchi Arrays", "田口数组")
                    .glyph(Glyph::DoeTaguchi)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::Taguchi))
                    .when(engine),
            ]),
            item("Design Diagnostics", "设计诊断").sub(nodes![
                item("Evaluate Design", "评估设计")
                    .glyph(Glyph::Checklist)
                    .cmd(Cmd::EvaluateDesign)
                    .when(engine),
                item("Compare Designs", "比较设计")
                    .glyph(Glyph::Scale)
                    .cmd(Cmd::CompareDesigns)
                    .when(engine),
            ]),
            item("Consumer Studies", "消费者研究").sub(nodes![
                item("Choice Design", "选择设计")
                    .glyph(Glyph::ChoiceCards)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::Choice))
                    .when(engine),
                item("MaxDiff Design", "MaxDiff 设计")
                    .glyph(Glyph::MaxDiff)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::MaxDiff))
                    .when(engine),
            ]),
            item("Special Purpose", "特殊目的").sub(nodes![
                item("Covering Array", "覆盖阵列")
                    .glyph(Glyph::CoveringArray)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::CoveringArray))
                    .when(engine),
                item("Space Filling Design", "空间填充设计")
                    .glyph(Glyph::SpaceFilling)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::SpaceFilling))
                    .when(engine),
                item("Constant Stress ALT Design", "恒定应力 ALT 设计")
                    .glyph(Glyph::AltStress)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::ConstantStressAlt))
                    .when(engine),
                item("Nonlinear Design", "非线性设计")
                    .glyph(Glyph::NonlinearCurve)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::Nonlinear))
                    .when(engine),
                item("Balanced Incomplete Block Design", "平衡不完全区组设计")
                    .glyph(Glyph::BibdBlocks)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::Bibd))
                    .when(engine),
                item("MSA Design", "MSA 设计")
                    .glyph(Glyph::GaugeDial)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::Msa))
                    .when(engine),
                item("Group Orthogonal Supersaturated", "组正交超饱和").sub(nodes![
                    item("Group Orthogonal Supersaturated Design", "组正交超饱和设计")
                        .glyph(Glyph::GoSsd)
                        .cmd(Cmd::ClassicalDoe(ClassicalKind::GoSsd))
                        .when(engine),
                    item("Fit Group Orthogonal Supersaturated", "拟合组正交超饱和")
                        .glyph(Glyph::FitDsd)
                        .cmd(Cmd::Launch("FitGroupOrthogonal"))
                        .when(engine),
                ]),
                Sep,
                item("Accelerated Life Test Design", "加速寿命试验设计")
                    .glyph(Glyph::Decay)
                    .cmd(Cmd::ClassicalDoe(ClassicalKind::Alt))
                    .when(engine),
            ]),
            item("Sample Size Explorers", "样本大小分析器").sub(nodes![
                item("Power", "功效").sub(group(
                    sse(&[
                        (
                            "power_one_mean",
                            "Power for One Sample Mean",
                            "单样本均值的功效"
                        ),
                        (
                            "power_one_proportion",
                            "Power for One Sample Proportion",
                            "单样本比例的功效"
                        ),
                        (
                            "power_one_variance",
                            "Power for One Sample Variance",
                            "单样本方差的功效"
                        ),
                        (
                            "power_equivalence_one_mean",
                            "Power for One Sample Equivalence of Means",
                            "单样本均值等价性的功效"
                        ),
                        (
                            "power_counts_per_unit",
                            "Power for One Sample Counts Per Unit",
                            "单样本每单元计数的功效"
                        ),
                    ]),
                    sse(&[
                        (
                            "power_two_means",
                            "Power for Two Independent Sample Means",
                            "两个独立样本均值的功效"
                        ),
                        (
                            "power_two_proportions",
                            "Power for Two Independent Sample Proportions",
                            "两个独立样本比例的功效"
                        ),
                        (
                            "power_two_variances",
                            "Power for Two Independent Sample Variances",
                            "两个独立样本方差的功效"
                        ),
                        (
                            "power_equivalence_two_means",
                            "Power for Two Independent Sample Equivalence",
                            "两个独立样本等价性的功效"
                        ),
                        (
                            "power_two_counts_per_unit",
                            "Power for Two Independent Sample Counts Per Unit",
                            "两个独立样本每单元计数的功效",
                        ),
                    ]),
                    sse(&[
                        (
                            "power_paired_means",
                            "Power for Two Correlated Sample Means",
                            "两个相关样本均值的功效"
                        ),
                        ("power_anova", "Power for ANOVA", "方差分析的功效"),
                    ]),
                )),
                item("Confidence Intervals", "置信区间").sub(group(
                    sse(&[
                        (
                            "ci_one_mean",
                            "Confidence Interval for One Sample Mean",
                            "单样本均值的置信区间"
                        ),
                        (
                            "ci_one_proportion",
                            "Confidence Interval for One Sample Proportion",
                            "单样本比例的置信区间"
                        ),
                        (
                            "ci_one_variance",
                            "Confidence Interval for One Sample Variance",
                            "单样本方差的置信区间"
                        ),
                        (
                            "ci_one_counts",
                            "Confidence Interval for One Sample Counts per Unit",
                            "单样本每单元计数的置信区间",
                        ),
                    ]),
                    sse(&[
                        (
                            "ci_two_means",
                            "Confidence Interval for Two Independent Sample Means",
                            "两个独立样本均值的置信区间",
                        ),
                        (
                            "ci_two_proportions",
                            "Confidence Interval for Two Independent Sample Proportions",
                            "两个独立样本比例的置信区间",
                        ),
                        (
                            "ci_two_variances",
                            "Confidence Interval for Two Independent Sample Variances",
                            "两个独立样本方差的置信区间",
                        ),
                        (
                            "ci_two_counts",
                            "Confidence Interval for Two Independent Sample Counts per Unit",
                            "两个独立样本每单位计数的置信区间",
                        ),
                    ]),
                    Vec::new(),
                )),
                item("Reliability", "可靠性").sub(sse(&[
                    (
                        "rel_param_demo",
                        "Parametric Reliability Demonstration",
                        "参数可靠性验证"
                    ),
                    (
                        "rel_nonparam_demo",
                        "Nonparametric Reliability Demonstration",
                        "非参数可靠性验证"
                    ),
                    (
                        "rel_life_test",
                        "Reliability Life Testing",
                        "可靠性寿命检验"
                    ),
                    (
                        "rel_param_ti",
                        "Parametric Tolerance Intervals",
                        "参数容许区间"
                    ),
                    (
                        "rel_nonparam_ti",
                        "Nonparametric Tolerance Intervals",
                        "非参数容许区间"
                    ),
                ])),
                item("Quality", "质量").sub(sse(&[
                    (
                        "qual_accept_single",
                        "Acceptance Single Sampling Plan",
                        "单次抽样验收计划"
                    ),
                    ("qual_sigma_level", "Sigma Quality Level", "Sigma 质量水平"),
                ])),
            ]),
        ]
    }

    /// An analysis entry is available when the engine offers that platform.
    fn platform(&self, entry: crate::menu_bar::Item, name: &'static str) -> crate::menu_bar::Item {
        entry.cmd(crate::menu_bar::Cmd::Launch(name)).when(
            self.online() && !self.busy && self.snapshot.platforms.iter().any(|p| p.name == name),
        )
    }

    fn control_chart_item(
        &self,
        entry: crate::menu_bar::Item,
        preset: &'static str,
    ) -> crate::menu_bar::Item {
        entry
            .cmd(crate::menu_bar::Cmd::LaunchControlChart(preset))
            .when(
                self.online()
                    && !self.busy
                    && self
                        .snapshot
                        .platforms
                        .iter()
                        .any(|p| p.name == "ControlChart"),
            )
    }

    fn fit_model_item(
        &self,
        entry: crate::menu_bar::Item,
        personality: &'static str,
    ) -> crate::menu_bar::Item {
        entry
            .cmd(crate::menu_bar::Cmd::LaunchFitModel(personality))
            .when(
                self.online()
                    && !self.busy
                    && self.snapshot.loaded
                    && self.snapshot.platforms.iter().any(|p| p.name == "FitModel"),
            )
    }

    fn analyze_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            menu_bar::{Glyph as G, Sep, item},
            nodes,
        };
        nodes![
            self.platform(item("Distribution", "分布").glyph(G::Hist), "Distribution"),
            self.platform(
                item("Fit Y by X", "以 X 拟合 Y").glyph(G::Scatter),
                "FitYbyX"
            ),
            Sep,
            self.platform(item("Tabulate", "制表").glyph(G::Grid), "Tabulate"),
            self.platform(
                item("Text Explorer", "文本分析器").glyph(G::Doc),
                "TextExplorer",
            ),
            Sep,
            self.platform(item("Fit Model", "拟合模型").glyph(G::Lines), "FitModel"),
            Sep,
            item("Predictive Modeling", "预测建模").sub(nodes![
                self.platform(item("Neural", "神经").glyph(G::Net), "Neural"),
                Sep,
                self.platform(item("Partition", "分割").glyph(G::Tree), "Partition"),
                self.platform(
                    item("Bootstrap Forest", "Bootstrap 森林法").glyph(G::Forest),
                    "BootstrapForest",
                ),
                self.platform(
                    item("Boosted Tree", "提升树").glyph(G::BoostedTree),
                    "BoostedTree",
                ),
                Sep,
                self.platform(
                    item("K Nearest Neighbors", "K 最近邻").glyph(G::Knn),
                    "KNearestNeighbors",
                ),
                self.platform(item("Naive Bayes", "朴素 Bayes").glyph(G::NaiveBayes), "NaiveBayes"),
                self.platform(
                    item("Support Vector Machines", "支持向量机").glyph(G::Svm),
                    "SupportVectorMachines",
                ),
                Sep,
                self.platform(
                    item("Model Screening", "模型筛选").glyph(G::Bars),
                    "ModelScreening",
                ),
                self.platform(
                    item("Model Comparison", "模型比较").glyph(G::Scale),
                    "ModelComparison",
                ),
                Sep,
                self.platform(
                    item("Make Validation Column", "生成验证列").glyph(G::ValidationCol),
                    "MakeValidationColumn",
                ),
                Sep,
                self.platform(
                    item("Formula Depot", "公式存储库").glyph(G::FormulaDepot),
                    "FormulaDepot",
                ),
            ]),
            item("Specialized Modeling", "专业建模").sub(nodes![
                self.platform(item("Fit Curve", "拟合曲线").glyph(G::Curve), "FitCurve"),
                self.platform(item("Nonlinear", "非线性").glyph(G::NonlinearCurve), "Nonlinear"),
                Sep,
                self.platform(
                    item("Functional Data Explorer", "函数数据分析器").glyph(G::FunctionalCurves),
                    "FunctionalDataExplorer",
                ),
                Sep,
                self.platform(
                    item("Gaussian Process", "高斯过程").glyph(G::Surface),
                    "GaussianProcess",
                ),
                self.platform(
                    item("Bayesian Optimization", "Bayes 优化").glyph(G::BayesOpt),
                    "BayesianOptimization",
                ),
                Sep,
                self.platform(item("Time Series", "时间序列").glyph(G::Wave), "TimeSeries"),
                self.platform(
                    item("Time Series Forecast", "时间序列预测").glyph(G::Forecast),
                    "TimeSeriesForecast",
                ),
                Sep,
                self.platform(
                    item("Matched Pairs", "配对").glyph(G::Parallel),
                    "MatchedPairs",
                ),
            ]),
            item("Screening", "筛选").sub(nodes![
                self.platform(
                    item("Explore Outliers", "探索离群值").glyph(G::Outliers),
                    "ExploreOutliers",
                ),
                self.platform(
                    item("Explore Missing Values", "探索缺失值").glyph(G::MissingGrid),
                    "ExploreMissingValues",
                ),
                self.platform(
                    item("Explore Patterns", "探索模式").glyph(G::PatternGrid),
                    "ExplorePatterns",
                ),
                Sep,
                self.platform(
                    item("Response Screening", "响应筛选").glyph(G::HalfNormal),
                    "ResponseScreening",
                ),
                self.platform(
                    item("Predictor Screening", "预测变量筛选").glyph(G::Bars),
                    "PredictorScreening",
                ),
                Sep,
                self.platform(
                    item("Association Analysis", "关联分析").glyph(G::AssocNetwork),
                    "AssociationAnalysis",
                ),
                Sep,
                self.platform(
                    item("Process History Explorer", "过程历史分析器").glyph(G::ProcessHistory),
                    "ProcessHistoryExplorer",
                ),
            ]),
            item("Multivariate Methods", "多元方法").sub(nodes![
                self.platform(item("Multivariate", "多元").glyph(G::CorrMatrix), "Multivariate"),
                self.platform(
                    item("Principal Components", "主成分").glyph(G::PcaAxes),
                    "PrincipalComponents",
                ),
                self.platform(
                    item("Discriminant", "判别").glyph(G::Svm),
                    "Discriminant"
                ),
                Sep,
                self.platform(
                    item("Partial Least Squares", "偏最小二乘").glyph(G::Lines),
                    "PartialLeastSquares",
                ),
                self.platform(
                    item("Multiple Correspondence Analysis", "多重对应分析").glyph(G::Cluster),
                    "MultipleCorrespondence",
                ),
                Sep,
                self.platform(
                    item("Structural Equation Models", "结构化方程模型").glyph(G::SemPath),
                    "StructuralEquationModels",
                ),
                self.platform(
                    item("Factor Analysis", "因子分析").glyph(G::Contour),
                    "FactorAnalysis"
                ),
                self.platform(
                    item("Multidimensional Scaling", "多维尺度化").glyph(G::MdsMap),
                    "MultidimensionalScaling",
                ),
                self.platform(
                    item("Multivariate Embedding", "多元嵌入").glyph(G::Bubble),
                    "MultivariateEmbedding",
                ),
                self.platform(
                    item("Item Analysis", "项目分析").glyph(G::Curve),
                    "ItemAnalysis",
                ),
            ]),
            item("Clustering", "聚类").sub(nodes![
                self.platform(
                    item("Hierarchical Cluster", "层次聚类").glyph(G::Tree),
                    "HierarchicalCluster",
                ),
                self.platform(
                    item("K Means Cluster", "K 均值聚类").glyph(G::Knn),
                    "KMeansCluster"
                ),
                self.platform(
                    item("Normal Mixtures", "正态混合").glyph(G::NaiveBayes),
                    "NormalMixtures",
                ),
                self.platform(
                    item("Latent Class Analysis", "潜在类分析").glyph(G::StackedProfile),
                    "LatentClassAnalysis",
                ),
                self.platform(
                    item("Cluster Variables", "聚类变量").glyph(G::GoSsd),
                    "ClusterVariables",
                ),
            ]),
            Sep,
            item("Quality and Process", "质量和过程").sub(nodes![
                self.platform(
                    item("Control Chart Builder", "控制图生成器").glyph(G::Control),
                    "ControlChart",
                ),
                item("Control Chart", "控制图").sub(nodes![
                    self.control_chart_item(item("IMR Control Chart", "IMR 控制图"), "imr"),
                    self.control_chart_item(item("XBar Control Chart", "均值控制图"), "xbar_r"),
                    self.platform(
                        item("Short Run Control Chart", "短期运行控制图"),
                        "ShortRunChart",
                    ),
                    self.control_chart_item(item("Run Chart", "运行图"), "run"),
                    Sep,
                    self.control_chart_item(item("P Control Chart", "P 控制图"), "p"),
                    self.control_chart_item(item("NP Control Chart", "NP 控制图"), "np"),
                    self.control_chart_item(item("C Control Chart", "C 控制图"), "c"),
                    self.control_chart_item(item("U Control Chart", "U 控制图"), "u"),
                    self.platform(
                        item("Laney P' Control Chart", "Laney P' 控制图"),
                        "LaneyPChart",
                    ),
                    self.platform(
                        item("Laney U' Control Chart", "Laney U' 控制图"),
                        "LaneyUChart",
                    ),
                    Sep,
                    self.control_chart_item(
                        item("Levey Jennings Control Chart", "Levey Jennings 控制图"),
                        "levey_jennings",
                    ),
                    self.platform(
                        item("Three Way Control Chart", "三因子控制图"),
                        "ThreeWayChart",
                    ),
                    self.control_chart_item(
                        item("IMR on Means Control Chart", "基于均值的 IMR 控制图"),
                        "presummarize",
                    ),
                    self.platform(
                        item("Rare Event Control Chart", "稀有事件控制图"),
                        "RareEventChart",
                    ),
                    Sep,
                    self.control_chart_item(item("CUSUM Control Chart", "CUSUM 控制图"), "cusum"),
                    self.control_chart_item(item("EWMA Control Chart", "EWMA 控制图"), "ewma"),
                ]),
                self.platform(
                    item(
                        "Model Driven Multivariate Control Chart",
                        "模型驱动的多元控制图"
                    )
                    .glyph(G::Outliers),
                    "ModelDrivenMCC",
                ),
                item("Legacy Control Charts", "传统控制图").sub(nodes![
                    self.control_chart_item(item("IR", "单值极差"), "imr"),
                    self.control_chart_item(item("XBar", "均值"), "xbar_r"),
                    self.control_chart_item(item("Runs Chart", "运行图"), "run"),
                    Sep,
                    self.control_chart_item(item("P", "P"), "p"),
                    self.control_chart_item(item("NP", "NP"), "np"),
                    self.control_chart_item(item("C", "C"), "c"),
                    self.control_chart_item(item("U", "U"), "u"),
                    Sep,
                    self.control_chart_item(
                        item("Levey Jennings", "Levey Jennings"),
                        "levey_jennings",
                    ),
                    self.control_chart_item(item("Presummarize", "预先汇总"), "presummarize"),
                    self.control_chart_item(item("CUSUM", "CUSUM"), "cusum"),
                    self.control_chart_item(item("UWMA", "UWMA"), "uwma"),
                    self.control_chart_item(item("EWMA", "EWMA"), "ewma"),
                ]),
                Sep,
                self.platform(
                    item("Process Screening", "过程筛选").glyph(G::Bars),
                    "ProcessScreening",
                ),
                self.platform(
                    item("Process Capability", "过程能力").glyph(G::Capability),
                    "ProcessCapability",
                ),
                Sep,
                self.platform(
                    item("Measurement Systems Analysis", "测量系统分析").glyph(G::GaugeDial),
                    "MSA",
                ),
                self.platform(
                    item("Variability / Attribute Gauge Chart", "变异性/计数量具图")
                        .glyph(G::Parallel),
                    "VariabilityGauge",
                ),
                Sep,
                self.platform(item("Pareto Plot", "Pareto 图").glyph(G::Pareto), "Pareto"),
                self.platform(item("Diagram", "关系图").glyph(G::Fishbone), "Diagram"),
                Sep,
                self.platform(
                    item("Manage Limits", "管理限值").glyph(G::SpecLimits),
                    "ManageLimits",
                ),
                item("OC Curves", "OC 曲线")
                    .glyph(G::Decay)
                    .cmd(crate::menu_bar::Cmd::OcCurves)
                    .when(self.online() && !self.busy),
            ]),
            item("Reliability and Survival", "可靠性和生存").sub(nodes![
                self.platform(
                    item("Life Distribution", "寿命分布").glyph(G::Curve),
                    "LifeDistribution"
                ),
                self.platform(
                    item("Reliability Forecast", "可靠性预测").glyph(G::Forecast),
                    "ReliabilityForecast",
                ),
                Sep,
                self.platform(
                    item("Fit Life by X", "以 X 拟合寿命").glyph(G::Scatter),
                    "FitLifeByX"
                ),
                self.fit_model_item(
                    item("Fit Parametric Survival", "拟合参数生存").glyph(G::Lines),
                    "parametric_survival",
                ),
                self.platform(
                    item("Cumulative Damage", "累积损坏").glyph(G::AltStress),
                    "CumulativeDamage",
                ),
                self.platform(
                    item("Fatigue Model", "疲劳模型").glyph(G::NonlinearCurve),
                    "FatigueModel",
                ),
                Sep,
                self.platform(
                    item("Repeated Measures Degradation", "重复测量退化").glyph(G::FunctionalCurves),
                    "RepeatedMeasuresDegradation",
                ),
                self.platform(
                    item("Destructive Degradation", "破坏性退化").glyph(G::Outliers),
                    "DestructiveDegradation",
                ),
                Sep,
                self.platform(
                    item("Recurrence Analysis", "复发分析").glyph(G::StepMcf),
                    "Recurrence"
                ),
                self.platform(
                    item("Reliability Growth", "可靠性增长").glyph(G::BayesOpt),
                    "ReliabilityGrowth",
                ),
                Sep,
                self.platform(
                    item("Reliability Block Diagram", "可靠性框图").glyph(G::Blocks),
                    "ReliabilityBlockDiagram",
                ),
                self.platform(
                    item("Repairable Systems Simulation", "可修复系统模拟").glyph(G::RepairLoop),
                    "RepairableSystemsSimulation",
                ),
                Sep,
                self.platform(item("Survival", "生存").glyph(G::Decay), "Survival"),
                self.platform(item("Degradation", "退化").glyph(G::Parallel), "Degradation"),
                self.fit_model_item(
                    item("Fit Proportional Hazards", "拟合比例风险").glyph(G::StepMcf),
                    "proportional_hazard",
                ),
            ]),
            Sep,
            item("Consumer Research", "消费者研究").sub(nodes![
                self.platform(item("Categorical", "分类").glyph(G::Hist), "Categorical"),
                Sep,
                self.platform(item("Choice", "选择").glyph(G::ChoiceCards), "Choice"),
                self.platform(item("MaxDiff", "MaxDiff").glyph(G::MaxDiff), "MaxDiff"),
                Sep,
                self.platform(item("Uplift", "提升").glyph(G::Uplift), "Uplift"),
                Sep,
                self.platform(
                    item("Multiple Factor Analysis", "多重因子分析").glyph(G::PcaAxes),
                    "MultipleFactorAnalysis",
                ),
            ]),
            item("Life Sciences", "生命科学").sub(nodes![
                self.platform(
                    item("Marker Statistics", "标记统计量").glyph(G::Helix),
                    "MarkerStatistics",
                ),
                self.platform(
                    item("Marker Simulation", "标记模拟").glyph(G::BayesOpt),
                    "MarkerSimulation",
                ),
                self.platform(
                    item("Marker Relatedness", "标记亲缘").glyph(G::AssocNetwork),
                    "MarkerRelatedness",
                ),
                self.platform(
                    item("Marker Admixture", "标记混合分析").glyph(G::StackedProfile),
                    "MarkerAdmixture",
                ),
                self.platform(
                    item("Marker Imputation", "标记插补").glyph(G::MissingGrid),
                    "MarkerImputation",
                ),
                Sep,
                self.platform(
                    item("Normalization", "标准化").glyph(G::Capability),
                    "LifeSciencesNormalization",
                ),
                self.platform(
                    item("Distance Matrix", "距离矩阵").glyph(G::CorrMatrix),
                    "DistanceMatrix",
                ),
            ]),
        ]
    }

    fn graph_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            icons::Icon,
            menu_bar::{Glyph as G, Sep, item},
            nodes,
        };
        nodes![
            self.platform(
                item("Graph Builder", "图形生成器").icon(Icon::Graph),
                "GraphBuilder"
            ),
            Sep,
            self.platform(item("Bubble Plot", "气泡图").glyph(G::Bubble), "BubblePlot"),
            self.platform(
                item("Scatterplot Matrix", "散点图矩阵").glyph(G::Scatter),
                "ScatterplotMatrix"
            ),
            self.platform(
                item("Parallel Plot", "平行图").glyph(G::Parallel),
                "ParallelPlot"
            ),
            self.platform(item("Cell Plot", "方格图").glyph(G::Grid), "CellPlot"),
            Sep,
            self.platform(
                item("Scatterplot 3D", "三维散点图").glyph(G::Cluster),
                "Scatterplot3D"
            ),
            self.platform(
                item("Contour Plot", "等高线图").glyph(G::Contour),
                "ContourPlot"
            ),
            self.platform(
                item("Ternary Plot", "三元图").glyph(G::Ternary),
                "TernaryPlot"
            ),
            Sep,
            self.platform(
                item("Surface Plot", "曲面图").glyph(G::Surface),
                "SurfacePlot"
            ),
            self.platform(item("Profiler", "刻画器").glyph(G::Curve), "Profiler"),
            self.platform(
                item("Contour Profiler", "等高线刻画器").glyph(G::Contour),
                "ContourProfiler"
            ),
            self.platform(
                item("Mixture Profiler", "混料刻画器").glyph(G::Ternary),
                "MixtureProfiler"
            ),
            self.platform(
                item("Custom Profiler", "定制刻画器").glyph(G::Grid),
                "CustomProfiler"
            ),
            item("Excel Profiler", "Excel 刻画器").glyph(G::Curve),
        ]
    }

    fn tools_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            icons::Icon,
            menu_bar::{Cmd, Glyph, Item, Mark, Sep, item},
            nodes,
            workspace_tools::ToolMode,
        };
        let active = self.plot_tools.mode;
        let tool = |entry: Item, mode: ToolMode| {
            entry
                .mark(if active == mode {
                    Mark::Bullet
                } else {
                    Mark::Space
                })
                .cmd(Cmd::SelectTool(mode))
        };
        nodes![
            tool(item("Arrow", "箭头").icon(Icon::Pointer), ToolMode::Arrow),
            tool(item("Help", "帮助").icon(Icon::Help), ToolMode::Help),
            tool(
                item("Selection", "选择").icon(Icon::Crosshair),
                ToolMode::Selection
            ),
            Sep,
            tool(item("Grabber", "抓手").icon(Icon::Hand), ToolMode::Grabber),
            tool(item("Brush", "笔刷").icon(Icon::Brush), ToolMode::Brush),
            tool(
                item("Lasso", "套索").glyph(Glyph::Lasso),
                ToolMode::Lasso
            ),
            tool(
                item("Magnifier", "放大镜").icon(Icon::ZoomIn),
                ToolMode::Magnifier
            ),
            tool(
                item("Crosshairs", "十字准线").icon(Icon::Plus),
                ToolMode::Crosshairs
            ),
            tool(item("Ruler", "标尺").icon(Icon::Ruler), ToolMode::Ruler),
            Sep,
            tool(
                item("Annotate", "注释").icon(Icon::Text),
                ToolMode::Annotate
            ),
            tool(item("Line", "线条").icon(Icon::Arrow), ToolMode::Line),
            tool(
                item("Polygon", "多边形").icon(Icon::Polygon),
                ToolMode::Polygon
            ),
            tool(
                item("Simple Shape", "简单形状").icon(Icon::Ellipse),
                ToolMode::SimpleShape
            ),
        ]
    }

    fn view_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            icons::Icon,
            menu_bar::{Cmd, Node, Sep, item},
            nodes,
            window_list::Target,
        };
        let mut toolbars: Vec<Node> = [
            ("SAS", "SAS"),
            ("Reports", "报表"),
            ("Notebook", "笔记本"),
            ("Tables", "表"),
            ("Analyze", "分析"),
            ("Tools", "工具"),
            ("Script Editor", "脚本编辑器"),
            ("Getting Started", "入门"),
            ("DOE", "实验设计"),
            ("Data Table", "数据表"),
            ("Data Table List", "数据表列表"),
            ("Graph", "图形"),
            ("File_Edit", "文件编辑"),
            ("Project", "项目"),
            ("Application Builder", "应用程序生成器"),
            ("Home Window", "主窗口"),
        ]
        .into_iter()
        .map(|(en, zh)| item(en, zh).into())
        .collect();
        toolbars.extend(nodes![
            Sep,
            item("Show Text Labels", "显示文本标签")
                .checked(self.show_toolbar_labels)
                .cmd(Cmd::ToggleToolbarLabels),
            Sep,
            item("Restore Toolbars", "恢复工具栏(R)").sub(nodes![
                item("DOE Windows", "实验设计窗口(W)").cmd(Cmd::RestoreToolbars),
                item("All Windows", "所有窗口(A)").cmd(Cmd::RestoreToolbars),
            ]),
        ]);
        let mut nodes: Vec<Node> = Vec::new();
        // Matches WinHost/JMPSubMenu.cs (30258): shown on non-DataTable views
        // when an associated data table is open.
        if !matches!(self.tab, Tab::Home | Tab::Data) && self.snapshot.loaded {
            nodes.push(
                item("Associated Data", "相关的数据")
                    .icon(Icon::NewTable)
                    .cmd(Cmd::Focus(Target::Data))
                    .when(!self.busy)
                    .into(),
            );
        }
        nodes.extend(nodes![
            item("QingFeng Starter", "QingFeng 起始页(J)")
                .key("Ctrl+0")
                .cmd(Cmd::OpenStarter),
            item("Home Window", "主窗口(H)")
                .key("Ctrl+1")
                .cmd(Cmd::Home),
            item("Window List", "窗口列表(W)")
                .key("Ctrl+2")
                .cmd(Cmd::Home),
            item("Log", "日志(L)").key("Ctrl+Shift+L").cmd(Cmd::Log),
            Sep,
        ]);
        // Matches JMPMenuProvider::includeItem (30241, 30242): Script/Log only.
        if self.tab == Tab::Script {
            nodes.extend(nodes![
                item("SAS Log", "SAS 日志"),
                item("SAS Output", "SAS 输出"),
            ]);
        }
        nodes.extend(nodes![
            item("Recall Last Platform", "重新调用最后一个平台(R)")
                .key("Ctrl+L")
                .cmd(Cmd::RecallLastPlatform)
                .when(self.last_platform.is_some() && !self.busy),
            item("Status Bars", "状态栏(S)")
                .checked(self.show_status_bar)
                .cmd(Cmd::ToggleStatusBar),
        ]);
        // Matches WinHost/JMPSubMenu.cs (30255): Data Table window only.
        if self.tab == Tab::Data {
            nodes.push(
                item("Thumbnail Panel", "缩略图面板(U)")
                    .checked(self.show_thumbnail_panel)
                    .cmd(Cmd::ToggleThumbnailPanel)
                    .into(),
            );
        }
        nodes.extend(nodes![
            Sep,
            item("Toolbars", "工具栏(T)").sub(toolbars),
            Sep,
            item("Running Queries", "正在运行的查询")
                .cmd(Cmd::RunningQueries)
                .when(self.online() && !self.busy),
            Sep,
            item("Add-Ins...", "插件(A)...")
                .cmd(Cmd::Doc(crate::documents::DocKind::AddIn))
                .when(self.online() && !self.busy),
            item("Customize", "定制").sub(nodes![
                item("Menus and Toolbars", "菜单和工具栏")
                    .cmd(Cmd::CustomizeMenus),
                Sep,
                item("Revert to Factory Defaults", "恢复为出厂默认值")
                    .cmd(Cmd::RevertFactoryDefaults),
            ]),
        ]);
        nodes
    }

    fn window_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            icons::Icon,
            menu_bar::{Cmd, Glyph, Node, Sep, item, text},
            nodes,
        };
        let current = self.current_window_target();
        let entries = self.window_entries();
        let has_windows = !entries.is_empty();
        let has_minimized = entries.iter().any(|e| e.minimized);
        let hidden_entries: Vec<_> = entries.iter().filter(|e| e.hidden).collect();
        let sel_n = self.arrange_selected.len();
        let arrange_label = tf!(
            "Arrange Selected Windows ({} selected)",
            "排列选定窗口（已选定 {} 个）(A)",
            sel_n
        );
        let mut arrange = nodes![text(arrange_label)
            .cmd(Cmd::ArrangeSelected)
            .when(sel_n > 0)];
        // Matches WinHost/JMPSubMenu.cs (30271): shown when active view has a
        // parent data table (Report with associated table).
        if self.tab == Tab::Report && self.snapshot.loaded {
            arrange.push(
                item("Arrange With Data Table", "与数据表并排(D)")
                    .cmd(Cmd::ArrangeWithData)
                    .into(),
            );
        }
        arrange.extend(nodes![
            item("Select For Arrange", "选择以供排列(S)")
                .cmd(Cmd::ArrangeSelectCurrent)
                .when(current.is_some()),
            item("Select All For Arrange", "全部选择以供排列(L)")
                .cmd(Cmd::ArrangeSelectAll)
                .when(has_windows),
            item("Clear All Selections", "清除全部选择(C)")
                .cmd(Cmd::ArrangeClearSelection)
                .when(sel_n > 0),
        ]);
        let mut unhide = nodes![
            item("Unhide All", "全部撤销隐藏(A)")
                .cmd(Cmd::UnhideAll)
                .when(!hidden_entries.is_empty()),
        ];
        if !hidden_entries.is_empty() {
            unhide.push(Node::Sep);
            for entry in &hidden_entries {
                unhide.push(
                    text(entry.title.clone())
                        .icon(entry.icon)
                        .cmd(Cmd::Unhide(entry.target))
                        .into(),
                );
            }
        }
        let mut nodes = nodes![
            item("New Data View", "新建数据视图(N)")
                .cmd(Cmd::NewDataView)
                .when(self.snapshot.loaded && !self.busy),
            item("Reveal", "显示")
                .key("F9")
                .cmd(Cmd::RevealAll)
                .when(has_windows),
            item("Close All", "全部关闭(C)")
                .cmd(Cmd::CloseAll)
                .when(has_windows && !self.busy),
            item("Minimize All", "全部最小化(M)")
                .key("Ctrl+Shift+M")
                .cmd(Cmd::MinimizeAll)
                .when(has_windows),
            item("Restore All", "全部还原(E)")
                .cmd(Cmd::RestoreAll)
                .when(has_minimized),
            item("Bring All Forward", "全部移至前面(F)")
                .key("Ctrl+Shift+F")
                .cmd(Cmd::BringAllForward)
                .when(has_windows),
            item("Arrange", "排列(A)").sub(arrange),
            item("Combine Windows...", "组合窗口...")
                .cmd(Cmd::CombineWindows)
                .when(self.online() && !self.busy),
            item("Move to/from Project...", "移至项目/从项目移动...")
                .glyph(Glyph::Window)
                .cmd(Cmd::MoveToProject)
                .when(self.online() && !self.busy),
            Sep,
        ];
        // Matches JMPMenuProvider::includeItem (30277, 30281): excluded on Home.
        if self.tab != Tab::Home {
            nodes.push(
                item("Redraw", "刷新(R)")
                    .key("Ctrl+D")
                    .cmd(Cmd::Redraw)
                    .when(self.online() && !self.busy)
                    .into(),
            );
        }
        nodes.push(
            item("Font Sizes", "字体大小")
                .sub(nodes![
                    item("Increase Font Sizes", "增大字体")
                        .key(t("Ctrl+Shift+Plus", "Ctrl+Shift+加号"))
                        .cmd(Cmd::Zoom(self.prefs.ui_scale + 0.1)),
                    item("Decrease Font Sizes", "减小字体")
                        .key(t("Ctrl+Shift+Minus", "Ctrl+Shift+减号"))
                        .cmd(Cmd::Zoom(self.prefs.ui_scale - 0.1)),
                ])
                .into(),
        );
        if self.tab != Tab::Home {
            nodes.push(
                item("Set Title", "设置标题(T)")
                    .cmd(Cmd::SetTableTitle)
                    .when(self.snapshot.loaded && !self.busy)
                    .into(),
            );
        }
        nodes.extend(nodes![
            Sep,
            item("Move to Back", "移至最后(B)")
                .key("Ctrl+B")
                .cmd(Cmd::MoveToBack)
                .when(has_windows),
            item("Hide", "隐藏(H)")
                .cmd(Cmd::HideCurrent)
                .when(current.is_some()),
            item("Unhide", "撤销隐藏(U)").sub(unhide),
            Sep,
        ]);
        let mut number = 0;
        for entry in entries {
            number += 1;
            nodes.push(
                text(format!("{number} {}", entry.title))
                    .icon(entry.icon)
                    .checked(current == Some(entry.target))
                    .cmd(Cmd::Focus(entry.target))
                    .into(),
            );
        }
        nodes.push(
            text(format!(
                "{} {}",
                number + 1,
                t("QingFeng Home Window", "QingFeng 主窗口")
            ))
            .icon(Icon::Home)
            .checked(current.is_none())
            .cmd(Cmd::Home)
            .into(),
        );
        nodes
    }

    fn current_window_target(&self) -> Option<crate::window_list::Target> {
        use crate::window_list::Target;
        match self.tab {
            Tab::Home => None,
            Tab::Data => Some(Target::Data),
            Tab::Report => Some(Target::Report),
            Tab::Script => Some(Target::Log),
            Tab::Design => Some(Target::Design),
            Tab::EasyDoe => Some(Target::EasyDoe),
            Tab::Augment => Some(Target::Augment),
            Tab::Screening => Some(Target::Screening),
            Tab::ScreeningFit => Some(Target::ScreeningFit),
        }
    }

    fn help_menu(&self) -> Vec<crate::menu_bar::Node> {
        use crate::{
            icons::Icon,
            menu_bar::{Cmd, Glyph, Sep, item},
            nodes,
            productivity_dialogs::HelpTab,
        };
        nodes![
            item("Search QingFeng", "搜索 QingFeng")
                .key(t("Ctrl+Comma", "Ctrl+逗号"))
                .icon(Icon::Search)
                .cmd(Cmd::OpenHelp(HelpTab::Search)),
            Sep,
            item("QingFeng Online Help", "QingFeng 联机帮助"),
            item("Help Tool", "帮助工具")
                .icon(Icon::Help)
                .cmd(Cmd::HelpTool),
            item("Quick Start", "快速入门")
                .cmd(Cmd::OpenHelp(HelpTab::QuickStart)),
            Sep,
            item("QingFeng Capabilities", "QingFeng 功能")
                .cmd(Cmd::OpenHelp(HelpTab::Capabilities)),
            item("Learn QingFeng", "学习 QingFeng"),
            item("QingFeng User Community", "QingFeng 用户社区"),
            item("QingFeng Marketplace", "QingFeng Marketplace"),
            item("New in QingFeng", "QingFeng 中的新功能")
                .cmd(Cmd::OpenHelp(HelpTab::WhatsNew)),
            Sep,
            item("Sample Data Folder", "样本数据文件夹")
                .cmd(Cmd::OpenHelp(HelpTab::SampleFolder))
                .when(self.online() && !self.busy),
            item("Sample Index", "样本索引")
                .icon(Icon::Sample)
                .cmd(Cmd::Samples)
                .when(self.online() && !self.busy),
            item("Scripting Index", "脚本索引")
                .cmd(Cmd::OpenHelp(HelpTab::ScriptingIndex))
                .when(self.online() && !self.busy),
            Sep,
            item("My QingFeng", "My QingFeng"),
            item("Deauthorize...", "取消授权..."),
            Sep,
            item("About QingFeng", "关于 QingFeng(A)")
                .glyph(Glyph::Info)
                .cmd(Cmd::About),
        ]
    }

    fn run_menu(&mut self, command: crate::menu_bar::Cmd, ctx: &egui::Context) {
        use crate::menu_bar::Cmd;
        match command {
            Cmd::NewTable => self.new_table(),
            Cmd::NewScript(julia) => {
                let language = if julia {
                    ScriptLanguage::Julia
                } else {
                    ScriptLanguage::Jsl
                };
                self.scripts.new_document(language, String::new());
            }
            Cmd::Database => {
                self.database = Some(DatabaseDialog::default());
                self.modal_view = self.tab;
            }
            Cmd::Open => self.open_picker(false),
            Cmd::QuickOpen => {
                self.quick_open = Some(String::new());
                self.modal_view = self.tab;
            }
            Cmd::ImportMultiple => {
                self.modal_view = self.tab;
                self.import_multiple = Some(crate::file_dialogs::ImportMultipleDialog::new(
                    &self.prefs.default_directory,
                ));
            }
            Cmd::PublishToFile => {
                self.modal_view = self.tab;
                self.publish_file = Some(crate::file_dialogs::PublishFileDialog::new(&self.snapshot));
            }
            Cmd::PrintPreview => {
                self.modal_view = self.tab;
                self.print_preview_open = true;
            }
            Cmd::PageSetup => {
                self.modal_view = self.tab;
                self.prefs_dialog
                    .get_or_insert_with(|| crate::preferences::PrefsDialog::new(&self.prefs))
                    .set_page(crate::preferences::Page::Print);
                self.preferences_open = true;
            }
            Cmd::Close => self.close_view(),
            Cmd::Save => self.save_current(),
            Cmd::SaveAs => self.open_picker(true),
            Cmd::Revert => self.submit(native!({"op":"revert","path":self.saved_path})),
            Cmd::Export => {
                self.open_picker(true);
                self.picker_export = true;
                if let Some(picker) = &mut self.picker {
                    picker.for_export(&self.snapshot.title);
                }
            }
            Cmd::Preferences => {
                self.modal_view = self.tab;
                self.preferences_open = true;
            }
            Cmd::Recent(path) => self.open_path(path),
            Cmd::SaveSessionScript => {
                self.open_picker(true);
                self.picker_script = true;
                if let Some(picker) = &mut self.picker {
                    picker.for_script();
                }
            }
            Cmd::Quit => self.submit(native!({"op":"app_quit"})),
            Cmd::Undo => self.submit(native!({"op":"table_options","action":"undo",
                "table_generation":self.snapshot.table_generation})),
            Cmd::Redo => self.submit(native!({"op":"table_options","action":"redo",
                "table_generation":self.snapshot.table_generation})),
            Cmd::Cut => self.cut_active_cell(ctx),
            Cmd::Copy => self.copy_active(ctx),
            Cmd::CopyAsText => {
                if self.snapshot.report.ok {
                    ctx.copy_text(self.snapshot.report_text.clone());
                    self.status = t("Copied report text.", "已复制报告文本。").into();
                }
            }
            Cmd::CopyFullPrecision => self.copy_cells_tsv(ctx, false),
            Cmd::CopyWithColumnNames => self.copy_cells_tsv(ctx, true),
            Cmd::Paste => self.paste_active(ctx),
            Cmd::PasteWithColumnNames => self.paste_with_column_names(ctx),
            Cmd::ClearSelection => self.clear_active_cell(),
            Cmd::EditActiveCell => {
                if let Some((r, c)) = self.selected_cell {
                    self.start_cell_edit(r, c, None);
                }
            }
            Cmd::SaveSelectionAs => {
                if self.snapshot.loaded {
                    self.submit(native!({"op": "table_op_run", "kind": "subset", "selected_only": true}));
                }
            }
            Cmd::OpenFind { replace, goto_line } => {
                self.modal_view = self.tab;
                let dlg = self.find_replace.get_or_insert_with(Default::default);
                dlg.show_replace = replace;
                dlg.goto_line_mode = goto_line;
                dlg.status.clear();
            }
            Cmd::FindStep { backward } => self.run_find_step(backward),
            Cmd::ReplaceStep { all, and_next } => self.run_replace_step(all, and_next),
            Cmd::UseSelectionForFind { for_replace } => self.use_selection_for_find(for_replace),
            Cmd::ScriptImportAsData => {
                let text = self.snapshot.script.clone();
                if !text.trim().is_empty() {
                    self.submit(native!({"op": "paste_cells", "text": text, "replace_table": true}));
                }
            }
            Cmd::ScriptCommentToggle => self.script_comment_toggle(),
            Cmd::ScriptReformat => self.script_reformat(),
            Cmd::ScriptBalance => match crate::productivity_dialogs::balance_brackets(&self.snapshot.script) {
                Ok((l1, l2, open, close)) => {
                    self.status = format!("Balanced '{open}...{close}' (lines {l1}..{l2}).");
                }
                Err(msg) => {
                    self.status = msg;
                }
            },
            Cmd::ScriptToggleFold => {
                if let Some(orig) = self.script_unfolded_backup.take() {
                    self.snapshot.script = orig;
                    self.status = t("Unfolded script blocks.", "已展开脚本代码块。").into();
                } else {
                    let (folded, count) = crate::productivity_dialogs::fold_script_blocks(&self.snapshot.script);
                    if count > 0 {
                        self.script_unfolded_backup = Some(self.snapshot.script.clone());
                        self.snapshot.script = folded;
                        self.status = format!("Folded {count} block(s).");
                    } else {
                        self.status = t("No multi-line blocks to fold.", "没有可折叠的多行代码块。").into();
                    }
                }
            }
            Cmd::ScriptSnippets { creating } => {
                self.modal_view = self.tab;
                self.snippets_dialog = Some(crate::productivity_dialogs::SnippetsDialog::new(
                    creating,
                    if creating { &self.snapshot.script } else { "" },
                ));
            }
            Cmd::ScriptDebug => {
                self.modal_view = self.tab;
                let dlg = crate::productivity_dialogs::ScriptDebugDialog::new(self.snapshot.script.clone());
                let req = dlg.step_request(0);
                self.script_debug = Some(dlg);
                self.submit(req);
            }
            Cmd::ScriptStopDebug => {
                self.script_debug = None;
                self.status = t("Stopped script debugger.", "已停止脚本调试。").into();
            }
            Cmd::RunningQueries => {
                self.modal_view = self.tab;
                self.running_queries = Some(crate::productivity_dialogs::RunningQueriesDialog::new());
                self.submit(native!({"op": "query_history", "action": "list"}));
            }
            Cmd::CustomizeMenus => {
                self.modal_view = self.tab;
                self.customize_menus = Some(crate::productivity_dialogs::CustomizeMenusDialog::new());
            }
            Cmd::CombineWindows => {
                self.modal_view = self.tab;
                self.combine_windows = Some(crate::productivity_dialogs::CombineWindowsDialog::new(
                    &self.prefs.default_directory,
                ));
            }
            Cmd::MoveToProject => {
                self.modal_view = self.tab;
                self.move_to_project = Some(crate::productivity_dialogs::MoveToProjectDialog::new(
                    &self.prefs.default_directory,
                ));
            }
            Cmd::OpenHelp(tab) => {
                self.modal_view = self.tab;
                let dlg = crate::productivity_dialogs::HelpPaletteDialog::new(tab);
                let req = dlg.initial_request();
                self.help_palette = Some(dlg);
                if let Some(r) = req {
                    self.submit(r);
                }
            }
            Cmd::HelpTool => {
                self.plot_tools.mode = crate::workspace_tools::ToolMode::Help;
                self.status = format!(
                    "{} — {}",
                    self.plot_tools.mode.label(),
                    self.plot_tools.mode.hint()
                );
            }
            Cmd::ReportProperties => {
                self.modal_view = self.tab;
                self.report_properties_open = true;
            }
            Cmd::SelectTool(mode) => {
                self.plot_tools.mode = mode;
                self.status = format!("{} — {}", mode.label(), mode.hint());
            }
            Cmd::OpenStarter => {
                self.modal_view = self.tab;
                self.starter = Some(Default::default());
            }
            Cmd::RecallLastPlatform => self.recall_last_platform(),
            Cmd::ToggleStatusBar => {
                self.show_status_bar = !self.show_status_bar;
            }
            Cmd::ToggleThumbnailPanel => {
                self.show_thumbnail_panel = !self.show_thumbnail_panel;
            }
            Cmd::ToggleToolbarLabels => {
                self.show_toolbar_labels = !self.show_toolbar_labels;
            }
            Cmd::RestoreToolbars => {
                self.show_toolbar_labels = true;
                self.show_status_bar = true;
                self.show_thumbnail_panel = false;
                self.status = t("Restored default toolbars.", "已恢复默认工具栏。").into();
            }
            Cmd::RevertFactoryDefaults => {
                self.show_toolbar_labels = true;
                self.show_status_bar = true;
                self.show_thumbnail_panel = false;
                self.plot_tools = Default::default();
                let mut prefs = self.prefs.clone();
                prefs.ui_scale = 1.0;
                self.apply_preferences(ctx, prefs);
                self.status = t("Reverted workspace to factory defaults.", "已恢复出厂默认工作区设置。").into();
            }
            Cmd::NewDataView => {
                if self.snapshot.loaded {
                    self.show_view(Tab::Data);
                }
            }
            Cmd::RevealAll => {
                self.window_hidden.clear();
                self.window_minimized.clear();
                for entry in self.window_entries() {
                    self.focus_window(entry.target);
                }
                self.show_view(Tab::Home);
            }
            Cmd::BringAllForward => {
                for entry in self.window_entries() {
                    self.focus_window(entry.target);
                }
            }
            Cmd::ArrangeSelectCurrent => {
                if let Some(target) = self.current_window_target() {
                    if !self.arrange_selected.remove(&target) {
                        self.arrange_selected.insert(target);
                    }
                }
            }
            Cmd::ArrangeSelectAll => {
                for entry in self.window_entries() {
                    self.arrange_selected.insert(entry.target);
                }
            }
            Cmd::ArrangeClearSelection => {
                self.arrange_selected.clear();
            }
            Cmd::ArrangeSelected => {
                let targets: Vec<_> = self.arrange_selected.iter().copied().collect();
                for target in targets {
                    self.focus_window(target);
                }
                self.status = t("Arranged selected windows.", "已排列选定窗口。").into();
            }
            Cmd::ArrangeWithData => {
                self.show_view(Tab::Data);
                self.show_view(Tab::Report);
                self.status = t("Arranged report with associated data table.", "已与关联数据表并排显示。").into();
            }
            Cmd::SetTableTitle => {
                self.modal_view = self.tab;
                self.set_title = Some(crate::workspace_tools::SetTitleDialog {
                    title: self.snapshot.title.clone(),
                });
            }
            Cmd::MoveToBack => {
                let entries = self.window_entries();
                let cur = self.current_window_target();
                if let Some(next) = entries.iter().find(|e| Some(e.target) != cur) {
                    self.focus_window(next.target);
                } else {
                    self.show_view(Tab::Home);
                }
            }
            Cmd::Platform(action) => self.run_platform_action(action, ctx),
            Cmd::Table(command) => self.open_table_command(command),
            Cmd::Row(action) => self.apply_row_action(action),
            Cmd::Col(action) => self.apply_column_action(action),
            Cmd::Sort { column, descending } => {
                self.submit(native!({"op":"sort_rows","column":column,"descending":descending}));
            }
            Cmd::CustomDesign => self.show_view(Tab::Design),
            Cmd::AugmentDesign => self.open_augment_picker(),
            Cmd::EasyDoe => self.show_view(Tab::EasyDoe),
            Cmd::ScreeningDesign => self.show_view(Tab::Screening),
            Cmd::ScreeningFit => {
                self.screening_fit.clear_source();
                self.show_view(Tab::ScreeningFit);
                self.submit(native!({"op":"dsd_fit_source"}));
            }
            Cmd::EvaluateDesign => {
                self.modal_view = self.tab;
                self.evaluate_design =
                    Some(crate::evaluate_design::EvaluateDesign::new(&self.snapshot));
                self.submit(native!({"op":"evaluate_design_source",
                    "table_generation":self.snapshot.table_generation}));
            }
            Cmd::CompareDesigns => {
                self.modal_view = self.tab;
                self.compare_designs = Some(crate::evaluate_design::CompareDesignsDialog::default());
            }
            Cmd::ClassicalDoe(kind) => {
                self.modal_view = self.tab;
                let mut dialog = crate::classical_doe::ClassicalDoeDialog::new(kind);
                if kind == crate::classical_doe::ClassicalKind::Screening {
                    dialog.pending = true;
                    let req = dialog.choices_request();
                    self.classical_doe = Some(dialog);
                    self.submit(req);
                } else {
                    self.classical_doe = Some(dialog);
                }
            }
            Cmd::SampleSize(calc) => {
                self.modal_view = self.tab;
                self.sample_size = Some(crate::sample_size::SampleSizeDialog::new(calc));
            }
            Cmd::BayesOptSimulator => {
                self.modal_view = self.tab;
                self.bayesopt_sim = Some(crate::bayesopt_sim::BayesOptSimDialog::new(&self.snapshot));
            }
            Cmd::Doc(kind) => {
                self.modal_view = self.tab;
                let title = self.snapshot.title.clone();
                let mut dialog = crate::documents::DocDialog::new(kind, &title);
                if kind == crate::documents::DocKind::Dashboard {
                    dialog.pending = true;
                    self.doc_dialog = Some(dialog);
                    self.submit(native!({"op":"doc_app","action":"templates"}));
                } else {
                    self.doc_dialog = Some(dialog);
                }
            }
            Cmd::RunActiveScript => {
                if !self.snapshot.script.trim().is_empty() {
                    self.submit(native!({"op":"run_script","source":self.snapshot.script.clone()}));
                }
            }
            Cmd::CaptureJournal => {
                self.modal_view = self.tab;
                if self
                    .doc_dialog
                    .as_ref()
                    .is_none_or(|d| d.kind != crate::documents::DocKind::Journal)
                {
                    self.doc_dialog = Some(crate::documents::DocDialog::new(
                        crate::documents::DocKind::Journal,
                        &self.snapshot.title,
                    ));
                }
                if let Some(d) = &mut self.doc_dialog {
                    d.pending = true;
                }
                self.submit(native!({"op":"doc_journal","action":"capture_current"}));
            }
            Cmd::CaptureNotebook => {
                self.modal_view = self.tab;
                if self
                    .doc_dialog
                    .as_ref()
                    .is_none_or(|d| d.kind != crate::documents::DocKind::Notebook)
                {
                    self.doc_dialog = Some(crate::documents::DocDialog::new(
                        crate::documents::DocKind::Notebook,
                        &self.snapshot.title,
                    ));
                }
                let content = if self.tab == Tab::Report && !self.snapshot.report_text.is_empty() {
                    ("text", self.snapshot.report_text.clone())
                } else {
                    ("script", self.snapshot.script.clone())
                };
                if let Some(d) = &mut self.doc_dialog {
                    d.add_notebook_block(content.0, content.1);
                }
            }
            Cmd::Launch(name) => self.launch_dialog(name),
            Cmd::LaunchControlChart(preset) => self.launch_control_chart(preset),
            Cmd::LaunchFitModel(personality) => self.launch_fit_model(personality),
            Cmd::OcCurves => {
                self.modal_view = self.tab;
                self.oc_curve = Some(crate::oc_curve::OcCurveDialog::default());
            }
            Cmd::Home => self.show_view(Tab::Home),
            Cmd::Log => self.show_view(Tab::Script),
            Cmd::Redraw => self.submit(native!({"op":"refresh"})),
            Cmd::Zoom(scale) => self.set_scale(ctx, scale),
            Cmd::Focus(target) => self.focus_window(target),
            Cmd::CloseAll => {
                let entries = self.window_entries();
                for entry in entries {
                    self.close_window(entry.target);
                }
                if self.tab != Tab::Data || !self.dirty {
                    self.tab = Tab::Home;
                }
            }
            Cmd::MinimizeAll => {
                for entry in self.window_entries() {
                    self.minimize_window(entry.target, true);
                }
            }
            Cmd::RestoreAll => {
                for entry in self.window_entries() {
                    if entry.minimized {
                        self.minimize_window(entry.target, false);
                    }
                }
            }
            Cmd::HideCurrent => {
                if let Some(target) = self.current_window_target() {
                    self.hide_window(target, true);
                    self.tab = Tab::Home;
                }
            }
            Cmd::Unhide(target) => {
                self.hide_window(target, false);
                self.focus_window(target);
            }
            Cmd::UnhideAll => {
                for entry in self.window_entries() {
                    if entry.hidden {
                        self.hide_window(entry.target, false);
                    }
                }
            }
            Cmd::Samples => {
                self.modal_view = self.tab;
                self.samples_open = true;
            }
            Cmd::About => {
                self.modal_view = self.tab;
                self.about_open = true;
            }
        }
    }
}
