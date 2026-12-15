//! JMP Standard Least Squares report: whole-model column and effect panels.
use crate::{i18n::t, model::{ReportNode, subtree_end}};
use eframe::egui::{self, Color32, RichText, Ui};
use std::collections::{HashMap, HashSet};

#[derive(Default)]
pub struct Action {
    pub response: String,
    pub delete: bool,
    pub effects: Vec<usize>,
    pub save_column: Option<String>,
    pub open_profiler: bool,
    pub open_contour: bool,
    pub open_optimization: bool,
    pub edit_effects: Option<Vec<Vec<String>>>,
}

pub fn label(value: &str) -> String {
    let translated = match value {
        "Fit Group" => t("Fit Group", "拟合组"),
        "Whole Model" => t("Whole Model", "整体模型"),
        "Effect Summary" => t("Effect Summary", "效应汇总"),
        "Actual by Predicted Plot" => t("Actual by Predicted Plot", "“预测值-实际值”图"),
        "Residual by Predicted Plot" => t("Residual by Predicted Plot", "“预测值-残差”图"),
        "Studentized Residuals" => t("Studentized Residuals", "学生化残差"),
        "Leverage Plot" => t("Leverage Plot", "杠杆图"),
        "Summary of Fit" => t("Summary of Fit", "拟合汇总"),
        "Analysis of Variance" => t("Analysis of Variance", "方差分析"),
        "Lack Of Fit" => t("Lack Of Fit", "失拟"),
        "Parameter Estimates" => t("Parameter Estimates", "参数估计值"),
        "Uncoded Estimate" => t("Uncoded Estimate", "未编码的估计值"),
        "Effect Tests" => t("Effect Tests", "效应检验"),
        "Correlation of Estimates" => t("Correlation of Estimates", "估计值相关性"),
        "Durbin-Watson" => t("Durbin-Watson", "Durbin-Watson"),
        "Number of Obs." => t("Number of Obs.", "观测数"),
        "AutoCorrelation" => t("AutoCorrelation", "自相关"),
        "Press" => t("Press", "PRESS"),
        "Press RMSE" => t("Press RMSE", "PRESS 均方根误差"),
        "Max RSq" => t("Max RSq", "最大 R 方"),
        "Corr" => t("Corr", "相关性"),
        "Source" => t("Source", "源"),
        "Term" => t("Term", "项"),
        "Estimate" => t("Estimate", "估计值"),
        "Std Error" => t("Std Error", "标准误差"),
        "RSquare" => t("RSquare", "R 方"),
        "RSquare Adj" => t("RSquare Adj", "调整 R 方"),
        "Root Mean Square Error" => t("Root Mean Square Error", "均方根误差"),
        "Mean of Response" => t("Mean of Response", "响应均值"),
        "Observations (or Sum Wgts)" => t("Observations (or Sum Wgts)", "观测数（或权重和）"),
        "Model" => t("Model", "模型"),
        "Error" => t("Error", "误差"),
        "C. Total" => t("C. Total", "校正总和"),
        "Pure Error" => t("Pure Error", "纯误差"),
        "Total Error" => t("Total Error", "总误差"),
        "DF" => t("DF", "自由度"),
        "Sum of Squares" => t("Sum of Squares", "平方和"),
        "Mean Square" => t("Mean Square", "均方"),
        "F Ratio" => t("F Ratio", "F 比"),
        "Prob > F" => t("Prob > F", "概率 > F"),
        "PValue" => t("p-Value", "p 值"),
        _ => value,
    };
    if let Some(y) = value.strip_prefix("Response ") {
        format!("{} “{}”", t("Response", "响应"), y.trim_matches('"'))
    } else { translated.to_owned() }
}

pub fn show(ui: &mut Ui, nodes: &[ReportNode], paths: &[String],
    textures: &mut HashMap<String, Result<egui::TextureHandle, String>>, busy: bool) -> Option<Action> {
    let mut action = None;
    // New analysis gets independent selection/FDR/collapse state.
    ui.push_id(("fit_report", paths.first()), |ui| {
        render(ui, nodes, paths, textures, 0, nodes.len(), "", busy, &mut action);
    });
    action
}

fn render(ui: &mut Ui, nodes: &[ReportNode], paths: &[String],
    textures: &mut HashMap<String, Result<egui::TextureHandle, String>>, start: usize,
    end: usize, response: &str, busy: bool, action: &mut Option<Action>) {
    let mut i = start;
    while i < end {
        let node = &nodes[i];
        if node.kind == "outline" {
            let next = subtree_end(nodes, i, end);
            let layout = node.meta["layout"].as_str().unwrap_or("");
            let response = node.meta["response"].as_str().unwrap_or(response);
            let id = ui.make_persistent_id(("outline", node.id));
            let heading_width = ui.available_width();
            egui::collapsing_header::CollapsingState::load_with_default_open(ui.ctx(), id, true)
                .show_header(ui, |ui| {
                    let band = egui::Rect::from_min_size(ui.cursor().min,
                        egui::vec2((heading_width-20.0).max(1.0),ui.spacing().interact_size.y));
                    ui.painter().rect_filled(band,0.0,if ui.visuals().dark_mode {ui.visuals().faint_bg_color} else {Color32::from_gray(235)});
                    if matches!(layout, "fit_group" | "fit_response" | "fit_effect") {
                        let menu = ui.menu_button("  ", |ui| {
                            if matches!(layout, "fit_group" | "fit_response") {
                                ui.menu_button(t("Factor Profiling", "因子刻画"), |ui| {
                                    if ui.add_enabled(!busy, egui::Button::new(t("Profiler", "刻画器"))).clicked() {
                                        *action = Some(Action { response: response.into(), open_profiler: true, ..Default::default() });
                                        ui.close();
                                    }
                                    if ui.add_enabled(!busy, egui::Button::new(t("Contour Profiler", "等高线刻画器"))).clicked() {
                                        *action = Some(Action { response: response.into(), open_contour: true, ..Default::default() });
                                        ui.close();
                                    }
                                    if ui.add_enabled(!busy, egui::Button::new(t("Optimization", "合意性优化"))).clicked() {
                                        *action = Some(Action { response: response.into(), open_profiler: true, open_optimization: true, ..Default::default() });
                                        ui.close();
                                    }
                                });
                                ui.menu_button(t("Save Columns", "保存列"), |ui| {
                                    for (kind, en, zh) in [
                                        ("prediction_formula", "Prediction Formula", "预测公式"),
                                        ("residuals", "Residuals", "残差"),
                                        ("studentized_residuals", "Studentized Residuals", "学生化残差"),
                                        ("mean_ci", "Mean Confidence Interval", "均值置信区间"),
                                        ("indiv_ci", "Indiv Confidence Interval", "单值置信区间"),
                                        ("pred_var", "Prediction Variance Formula", "预测方差"),
                                        ("cooks_d", "Cook's D Influence", "Cook 距离影响"),
                                        ("hats", "Hats", "帽子值"),
                                    ] {
                                        if ui.add_enabled(!busy, egui::Button::new(t(en, zh))).clicked() {
                                            *action = Some(Action {
                                                response: response.into(),
                                                save_column: Some(kind.into()),
                                                ..Default::default()
                                            });
                                            ui.close();
                                        }
                                    }
                                });
                                ui.separator();
                            }
                            if !response.is_empty() && ui.add_enabled(!busy, egui::Button::new(t("Relaunch", "重新启动"))).clicked() {
                                *action = Some(Action { response: response.into(), ..Default::default() }); ui.close();
                            }
                            if ui.button(t("Copy Section Text", "复制节文本")).clicked() {
                                let text = nodes[i..next].iter().map(|n| if n.kind == "table" {
                                    n.rows.iter().map(|r|r.join("\t")).collect::<Vec<_>>().join("\n")
                                } else {n.text.clone()}).collect::<Vec<_>>().join("\n");
                                ui.ctx().copy_text(text); ui.close();
                            }
                        });
                        let c = menu.response.rect.center();
                        ui.painter().add(egui::Shape::convex_polygon(vec![c+egui::vec2(-4.,-2.),c+egui::vec2(4.,-2.),c+egui::vec2(0.,3.)],Color32::from_rgb(190,40,40),egui::Stroke::NONE));
                    }
                    ui.strong(if layout == "fit_effect" {node.text.clone()} else {label(&node.text)});
                }).body(|ui| {
                    if layout == "fit_response" {
                        ui.horizontal_top(|ui| {
                            ui.spacing_mut().item_spacing.x = 12.0;
                            let mut child = i + 1;
                            while child < next {
                                let tail = subtree_end(nodes, child, next);
                                let whole = nodes[child].meta["layout"] == "whole_model";
                                let col_w = if whole { 520.0 } else { 325.0 };
                                ui.vertical(|ui| {
                                    ui.set_width(col_w);
                                    ui.set_max_width(col_w);
                                    render(ui, nodes, paths, textures, child, tail, response, busy, action);
                                });
                                child = tail;
                            }
                        });
                    } else {render(ui, nodes, paths, textures, i + 1, next, response, busy, action);}
                });
            i = next; continue;
        }
        match node.kind.as_str() {
            "table" if node.meta["presentation"] == "effect_summary" => effect_summary(ui, node, response, busy, action),
            "table" => table(ui, node),
            "plot" => plot(ui, node, paths, textures),
            "title" | "text" => {ui.label(label(&node.text));},
            _ => {},
        }
        i += 1;
    }
}

fn number(row: &[String], index: usize) -> f64 {
    row.get(index).and_then(|v|v.parse::<f64>().ok()).unwrap_or(f64::NAN)
}

fn effect_summary(ui: &mut Ui, node: &ReportNode, response: &str, busy: bool, action: &mut Option<Action>) {
    let id = ui.make_persistent_id(("effect_summary", node.id));
    let mut fdr = ui.ctx().data_mut(|d|d.get_temp::<bool>(id.with("fdr"))).unwrap_or(false);
    let mut selected = ui.ctx().data_mut(|d|d.get_temp::<HashSet<usize>>(id.with("selected"))).unwrap_or_default();
    let log_col = if fdr {2} else {1}; let p_col = if fdr {4} else {3};
    let mut order: Vec<_> = (0..node.rows.len()).collect();
    order.sort_by(|a,b|number(&node.rows[*b],log_col).total_cmp(&number(&node.rows[*a],log_col)));
    let max = node.rows.iter().map(|r|number(r,log_col)).filter(|v|v.is_finite()).fold(2.0_f64, f64::max) * 1.08;
    egui::ScrollArea::horizontal()
        .id_salt(("effect_summary_scroll", node.id))
        .auto_shrink([false, true])
        .show(ui, |ui| {
            egui::Grid::new(id).spacing([6.0, 1.0]).show(ui, |ui| {
                ui.strong(t("Source", "源")); ui.strong(if fdr {"FDR LogWorth"} else {"LogWorth"});
                ui.label(""); ui.strong(if fdr { t("FDR PValue", "FDR p 值") } else { t("PValue", "p 值") }); ui.end_row();
                for index in order {
                    let row = &node.rows[index]; let Some(source) = row.first() else {continue};
                    let effect_index = node.meta["effect_indices"].as_array().and_then(|v|v.get(index)).and_then(|v|v.as_u64()).unwrap_or((index+1) as u64) as usize;
                    let hit = ui.selectable_label(selected.contains(&effect_index), source);
                    if hit.clicked() {
                        if !ui.input(|i|i.modifiers.ctrl || i.modifiers.command) {selected.clear();}
                        if !selected.insert(effect_index) {selected.remove(&effect_index);}
                    }
                    ui.label(format!("{:.3}", number(row,log_col)));
                    let (rect, _) = ui.allocate_exact_size(egui::vec2(96.0,17.0), egui::Sense::hover());
                    let painter = ui.painter();
                    painter.rect_filled(rect,0.0,ui.visuals().extreme_bg_color);
                    for step in 0..=10 {
                        let x = rect.left()+rect.width()*step as f32/10.;
                        painter.line_segment([egui::pos2(x,rect.top()),egui::pos2(x,rect.bottom())],egui::Stroke::new(0.5_f32,Color32::LIGHT_GRAY));
                    }
                    let value = number(row,log_col);
                    if value.is_finite() {
                        let bar = egui::Rect::from_min_size(rect.min+egui::vec2(0.,2.),egui::vec2((value/max).clamp(0.,1.) as f32*rect.width(),rect.height()-4.));
                        painter.rect_filled(bar,0.0,Color32::from_rgb(187,187,179));
                        painter.rect_stroke(bar,0.0,egui::Stroke::new(0.6_f32,Color32::GRAY),egui::StrokeKind::Inside);
                    }
                    let threshold = rect.left()+(-0.05_f64.log10()/max) as f32*rect.width();
                    painter.line_segment([egui::pos2(threshold,rect.top()),egui::pos2(threshold,rect.bottom())],egui::Stroke::new(1.0_f32,Color32::from_rgb(70,120,240)));
                    ui.label(format!("{:.5}",number(row,p_col))); ui.end_row();
                }
            });
        });
    ui.horizontal(|ui| {
        if ui.add_enabled(!busy && !selected.is_empty() && selected.len()<node.rows.len(),egui::Button::new(RichText::new(t("Delete","删除")).underline()).frame(false)).clicked() {
            *action = Some(Action {response:response.into(),delete:true,effects:selected.iter().cloned().collect(),..Default::default()});
        }
        for (en,zh) in [("Add","添加"),("Edit","编辑")] {
            if ui.add_enabled(!busy,egui::Button::new(RichText::new(t(en,zh)).underline()).frame(false)).clicked() {
                *action = Some(Action {response:response.into(),..Default::default()});
            }
        }
        let mut inline_open = ui.ctx().data_mut(|d| d.get_temp::<bool>(id.with("inline_edit"))).unwrap_or(false);
        if ui.add_enabled(!busy, egui::Button::new(RichText::new(t("Edit Model", "编辑模型")).underline()).frame(false)).clicked() {
            inline_open = !inline_open;
        }
        ui.checkbox(&mut fdr,"FDR");
        ui.ctx().data_mut(|d| d.insert_temp(id.with("inline_edit"), inline_open));
    });
    let inline_open = ui.ctx().data_mut(|d| d.get_temp::<bool>(id.with("inline_edit"))).unwrap_or(false);
    if inline_open {
        let current_terms: Vec<Vec<String>> = node.meta["effect_terms"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|arr| {
                arr.as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect()
            })
            .filter(|v: &Vec<String>| !v.is_empty())
            .collect();
        let mut draft: Vec<Vec<String>> = ui.ctx().data_mut(|d| {
            d.get_temp::<Vec<Vec<String>>>(id.with("draft_effects"))
                .unwrap_or_else(|| current_terms.clone())
        });
        let mut new_term = ui.ctx().data_mut(|d| d.get_temp::<String>(id.with("new_term"))).unwrap_or_default();
        egui::Frame::group(ui.style()).show(ui, |ui| {
            ui.strong(t("Inline Model Effects", "内联编辑模型效应"));
            ui.horizontal(|ui| {
                ui.add(
                    egui::TextEdit::singleline(&mut new_term)
                        .hint_text(t("Col or Col1*Col2", "列名或 列1*列2"))
                        .desired_width(210.0),
                );
                if ui.small_button(t("Add", "添加")).clicked() {
                    let parts: Vec<String> = new_term
                        .split('*')
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty())
                        .collect();
                    if !parts.is_empty() && !draft.contains(&parts) {
                        draft.push(parts);
                        new_term.clear();
                    }
                }
                if ui.add_enabled(!busy && !draft.is_empty(), egui::Button::new(t("Commit", "提交"))).clicked() {
                    *action = Some(Action {
                        response: response.into(),
                        edit_effects: Some(draft.clone()),
                        ..Default::default()
                    });
                    ui.ctx().data_mut(|d| d.insert_temp(id.with("inline_edit"), false));
                }
                if ui.small_button(t("Close", "关闭")).clicked() {
                    ui.ctx().data_mut(|d| d.insert_temp(id.with("inline_edit"), false));
                }
            });
            let mut rm = None;
            ui.horizontal_wrapped(|ui| {
                for (i, eff) in draft.iter().enumerate() {
                    if ui.small_button(format!("{}  ×", eff.join("*"))).clicked() {
                        rm = Some(i);
                    }
                }
            });
            if let Some(i) = rm {
                if draft.len() > 1 {
                    draft.remove(i);
                }
            }
        });
        ui.ctx().data_mut(|d| {
            d.insert_temp(id.with("draft_effects"), draft);
            d.insert_temp(id.with("new_term"), new_term);
        });
    }
    ui.ctx().data_mut(|d|{d.insert_temp(id.with("fdr"),fdr);d.insert_temp(id.with("selected"),selected);});
}

fn table(ui: &mut Ui, node: &ReportNode) {
    if node.columns == ["Statistic", "Value"] && node.rows.iter().any(|r|r.first().is_some_and(|v|v=="RSquare")) {
        ui.horizontal_top(|ui| {
            for information in [false,true] {
                egui::Grid::new(("fit_summary",node.id,information)).spacing([12.,2.]).show(ui, |ui| {
                    for row in &node.rows {
                        if row.len()>=2 && matches!(row[0].as_str(),"AICc"|"BIC") == information {
                            ui.label(label(&row[0]));ui.label(&row[1]);ui.end_row();
                        }
                    }
                });
            }
        });
    } else {
        egui::ScrollArea::horizontal()
            .id_salt(("fit_table_scroll", node.id))
            .auto_shrink([false, true])
            .show(ui, |ui| {
                egui::Grid::new(("fit_table",node.id)).striped(true).spacing([10.0,2.0]).show(ui, |ui| {
                    for col in &node.columns {ui.strong(label(col));} ui.end_row();
                    for row in &node.rows {
                        for (i,cell) in row.iter().enumerate() {
                            let p = node.columns.get(i).is_some_and(|s|s.starts_with("Prob"));
                            if p && cell.parse::<f64>().is_ok_and(|p|p<0.0001) {ui.colored_label(Color32::from_rgb(210,45,65),"<.0001*");}
                            else {ui.label(if i==0 && node.columns.get(1).is_some_and(|c|c=="DF") {label(cell)} else {cell.clone()});}
                        }
                        ui.end_row();
                    }
                });
            });
        // Lack Of Fit carries its Max RSq beside the table, as in the reference report.
        if let Some(v) = node.meta["max_rsq"].as_f64() {
            ui.horizontal(|ui| {ui.strong(label("Max RSq"));ui.label(format!("{v:.4}"));});
        }
    }
    ui.add_space(5.0);
}

fn plot(ui: &mut Ui, node: &ReportNode, paths: &[String], textures: &mut HashMap<String,Result<egui::TextureHandle,String>>) {
    let Some(path) = node.plot.and_then(|p|paths.get(p)) else {return};
    if !textures.contains_key(path) {
        let result = std::fs::read(path.strip_prefix("file://").unwrap_or(path)).map_err(|e|e.to_string())
            .and_then(|bytes|image::load_from_memory(&bytes).map_err(|e|e.to_string())).map(|img| {
                let rgba=img.to_rgba8();ui.ctx().load_texture(path,egui::ColorImage::from_rgba_unmultiplied(
                    [rgba.width() as usize,rgba.height() as usize],&rgba),egui::TextureOptions::LINEAR)
            });
        textures.insert(path.clone(),result);
    }
    match &textures[path] {
        Ok(texture) => {ui.add(egui::Image::new(texture).fit_to_original_size(1.0).max_width(320.0));},
        Err(error) => {ui.colored_label(Color32::RED,error);},
    }
}
