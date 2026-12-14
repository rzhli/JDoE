//! Standard right-click clipboard context menu (Copy / Cut / Paste / Select All)
//! for egui `TextEdit` and integer `DragValue` inputs, including native OS child viewports.
use crate::i18n::t;
use eframe::egui;

#[derive(Clone, Copy)]
struct PendingPaste {
    target: egui::Id,
    range: Option<(usize, usize)>,
    singleline: bool,
}

fn paste_key() -> egui::Id {
    egui::Id::new("jdoe_pending_text_paste")
}

fn char_to_byte(text: &str, ch_idx: usize) -> usize {
    text.char_indices()
        .nth(ch_idx)
        .map(|(b, _)| b)
        .unwrap_or(text.len())
}

fn current_selection(ctx: &egui::Context, id: egui::Id, text: &str) -> Option<(usize, usize)> {
    let state = egui::text_edit::TextEditState::load(ctx, id)?;
    let range = state.cursor.char_range()?;
    let a = range.primary.index.min(range.secondary.index).min(text.chars().count());
    let b = range.primary.index.max(range.secondary.index).min(text.chars().count());
    Some((a, b))
}

fn set_cursor(ctx: &egui::Context, id: egui::Id, a: usize, b: usize) {
    let mut state = egui::text_edit::TextEditState::load(ctx, id).unwrap_or_default();
    state.cursor.set_char_range(Some(egui::text::CCursorRange::two(
        egui::text::CCursor::new(a),
        egui::text::CCursor::new(b),
    )));
    state.store(ctx, id);
}

fn splice_paste(text: &mut String, clip: &str, range: Option<(usize, usize)>, singleline: bool) -> usize {
    let clean = if singleline {
        clip.replace("\r\n", " ").replace(['\r', '\n'], " ")
    } else {
        clip.to_owned()
    };
    let len_chars = text.chars().count();
    let (a, b) = match range {
        Some((s, e)) if s != e => (s.min(len_chars), e.min(len_chars)),
        Some((_, _)) if text.trim() == "." => (0, len_chars),
        Some((s, _)) => (s.min(len_chars), s.min(len_chars)),
        None => (0, len_chars),
    };
    let ba = char_to_byte(text, a);
    let bb = char_to_byte(text, b);
    text.replace_range(ba..bb, &clean);
    a + clean.chars().count()
}

/// Attach a standard Copy / Cut / Paste / Select All right-click menu to a `TextEdit`.
/// Returns `true` while the context menu is open (or just opened), so inline editors
/// do not treat the menu opening as a blur/commit event.
pub fn attach(resp: &egui::Response, text: &mut String, singleline: bool) -> bool {
    let ctx = &resp.ctx;
    let id = resp.id;
    let sel_key = id.with("jdoe_ctx_sel");

    // Capture selection before the context menu popup steals focus.
    if resp.secondary_clicked() {
        let sel = current_selection(ctx, id, text);
        ctx.data_mut(|d| d.insert_temp(sel_key, sel));
    }

    // Fallback handler if Event::Paste arrived while TextEdit had not yet regained focus.
    let pending: Option<PendingPaste> = ctx.data(|d| d.get_temp(paste_key()));
    if let Some(p) = pending {
        if p.target == id {
            let mut pasted: Option<String> = None;
            ctx.input_mut(|i| {
                i.events.retain(|ev| {
                    if pasted.is_none() {
                        if let egui::Event::Paste(s) = ev {
                            pasted = Some(s.clone());
                            return false;
                        }
                    }
                    true
                });
            });
            if let Some(clip) = pasted {
                let end = splice_paste(text, &clip, p.range, p.singleline);
                set_cursor(ctx, id, end, end);
                ctx.data_mut(|d| d.remove::<PendingPaste>(paste_key()));
            } else if resp.changed() {
                // TextEdit itself already consumed Event::Paste natively.
                ctx.data_mut(|d| d.remove::<PendingPaste>(paste_key()));
            }
        }
    }

    let menu_shown = resp.context_menu(|ui| {
        ui.set_min_width(136.0);
        let saved: Option<(usize, usize)> = ui.ctx().data(|d| d.get_temp(sel_key)).flatten();
        let has_sel = saved.is_some_and(|(a, b)| a != b);
        let can_copy = has_sel || !text.is_empty();

        if ui
            .add_enabled(
                can_copy,
                egui::Button::new(t("Copy", "复制")).shortcut_text("Ctrl+C"),
            )
            .clicked()
        {
            let slice = match saved {
                Some((a, b)) if a != b => {
                    let ba = char_to_byte(text, a);
                    let bb = char_to_byte(text, b);
                    text[ba..bb].to_owned()
                }
                _ => text.clone(),
            };
            ui.ctx().copy_text(slice);
            ui.close();
        }
        if ui
            .add_enabled(
                can_copy,
                egui::Button::new(t("Cut", "剪切")).shortcut_text("Ctrl+X"),
            )
            .clicked()
        {
            let (slice, caret) = match saved {
                Some((a, b)) if a != b => {
                    let ba = char_to_byte(text, a);
                    let bb = char_to_byte(text, b);
                    let s = text[ba..bb].to_owned();
                    text.replace_range(ba..bb, "");
                    (s, a)
                }
                _ => {
                    let s = text.clone();
                    text.clear();
                    (s, 0)
                }
            };
            ui.ctx().copy_text(slice);
            set_cursor(ui.ctx(), id, caret, caret);
            ui.ctx().memory_mut(|m| m.request_focus(id));
            ui.close();
        }
        if ui
            .add(egui::Button::new(t("Paste", "粘贴")).shortcut_text("Ctrl+V"))
            .clicked()
        {
            let len_chars = text.chars().count();
            let (a, b) = match saved {
                Some((s, e)) if s != e => (s.min(len_chars), e.min(len_chars)),
                _ if text.trim() == "." => (0, len_chars),
                Some((s, _)) => (s.min(len_chars), s.min(len_chars)),
                None => (0, len_chars),
            };
            set_cursor(ui.ctx(), id, a, b);
            ui.ctx().data_mut(|d| {
                d.insert_temp(
                    paste_key(),
                    PendingPaste {
                        target: id,
                        range: Some((a, b)),
                        singleline,
                    },
                )
            });
            ui.ctx().memory_mut(|m| m.request_focus(id));
            ui.ctx().send_viewport_cmd(egui::ViewportCommand::RequestPaste);
            ui.close();
        }
        ui.separator();
        if ui
            .add_enabled(
                !text.is_empty(),
                egui::Button::new(t("Select All", "全选")).shortcut_text("Ctrl+A"),
            )
            .clicked()
        {
            set_cursor(ui.ctx(), id, 0, text.chars().count());
            ui.ctx().memory_mut(|m| m.request_focus(id));
            ui.close();
        }
    })
    .is_some();
    menu_shown || resp.secondary_clicked()
}

/// Attach a Copy / Cut / Paste right-click menu to an integer `DragValue`.
pub fn attach_int(resp: &egui::Response, val: &mut i32, min: i32, max: i32) {
    let ctx = &resp.ctx;
    let id = resp.id;

    let pending: Option<PendingPaste> = ctx.data(|d| d.get_temp(paste_key()));
    if let Some(p) = pending {
        if p.target == id {
            let mut pasted: Option<String> = None;
            ctx.input_mut(|i| {
                i.events.retain(|ev| {
                    if pasted.is_none() {
                        if let egui::Event::Paste(s) = ev {
                            pasted = Some(s.clone());
                            return false;
                        }
                    }
                    true
                });
            });
            if let Some(clip) = pasted {
                if let Ok(n) = clip.trim().parse::<i32>() {
                    *val = n.clamp(min, max);
                }
                ctx.data_mut(|d| d.remove::<PendingPaste>(paste_key()));
            }
        }
    }

    resp.context_menu(|ui| {
        ui.set_min_width(136.0);
        if ui
            .add(egui::Button::new(t("Copy", "复制")).shortcut_text("Ctrl+C"))
            .clicked()
        {
            ui.ctx().copy_text(val.to_string());
            ui.close();
        }
        if ui
            .add(egui::Button::new(t("Cut", "剪切")).shortcut_text("Ctrl+X"))
            .clicked()
        {
            ui.ctx().copy_text(val.to_string());
            *val = 0_i32.clamp(min, max);
            ui.close();
        }
        if ui
            .add(egui::Button::new(t("Paste", "粘贴")).shortcut_text("Ctrl+V"))
            .clicked()
        {
            ui.ctx().data_mut(|d| {
                d.insert_temp(
                    paste_key(),
                    PendingPaste {
                        target: id,
                        range: None,
                        singleline: true,
                    },
                )
            });
            ui.ctx().send_viewport_cmd(egui::ViewportCommand::RequestPaste);
            ui.close();
        }
    });
}
