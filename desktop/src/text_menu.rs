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

/// Synchronously read text from the OS clipboard when possible.
/// On Linux Wayland child viewports (`show_viewport_immediate`), `eframe`'s
/// `ViewportCommand::RequestPaste` does not reliably deliver `Event::Paste`,
/// so reading directly via `wl-paste` (or `xclip`/`xsel`/`pbpaste`) guarantees
/// immediate, deterministic right-click Paste in every window.
fn read_os_clipboard() -> Option<String> {
    #[cfg(target_os = "linux")]
    {
        use std::process::Command;
        if std::env::var_os("WAYLAND_DISPLAY").is_some() {
            if let Ok(out) = Command::new("wl-paste").arg("--no-newline").output() {
                if out.status.success() {
                    if let Ok(s) = String::from_utf8(out.stdout) {
                        return Some(s);
                    }
                }
            }
        }
        for (bin, args) in [
            ("xclip", &["-selection", "clipboard", "-o"][..]),
            ("xsel", &["--clipboard", "--output"][..]),
        ] {
            if let Ok(out) = Command::new(bin).args(args).output() {
                if out.status.success() {
                    if let Ok(s) = String::from_utf8(out.stdout) {
                        return Some(s);
                    }
                }
            }
        }
        None
    }
    #[cfg(target_os = "macos")]
    {
        use std::process::Command;
        Command::new("pbpaste")
            .output()
            .ok()
            .filter(|o| o.status.success())
            .and_then(|o| String::from_utf8(o.stdout).ok())
    }
    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    {
        None
    }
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
    let len = text.chars().count();
    let a = range.primary.index.min(range.secondary.index).min(len);
    let b = range.primary.index.max(range.secondary.index).min(len);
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

fn splice_paste(
    text: &mut String,
    clip: &str,
    range: Option<(usize, usize)>,
    singleline: bool,
) -> usize {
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
    let prev_sel_key = id.with("jdoe_ctx_prev_sel");

    let cur_sel = current_selection(ctx, id, text);
    let prev_sel: Option<(usize, usize)> = ctx.data(|d| d.get_temp(prev_sel_key)).flatten();

    // Capture selection before the context menu popup steals focus.
    // egui::TextEdit may collapse an active selection on secondary-button down
    // before `attach` runs; restore `prev_sel` when that happens.
    if resp.secondary_clicked() {
        let effective = match (cur_sel, prev_sel) {
            (Some((a, b)), _) if a != b => Some((a, b)),
            (_, Some((a, b))) if a != b => {
                let len = text.chars().count();
                let (ca, cb) = (a.min(len), b.min(len));
                if ca != cb {
                    set_cursor(ctx, id, ca, cb);
                    ctx.memory_mut(|m| m.request_focus(id));
                    Some((ca, cb))
                } else {
                    cur_sel
                }
            }
            (cur, _) => cur,
        };
        ctx.data_mut(|d| d.insert_temp(sel_key, effective));
    } else if resp.has_focus() {
        // Track the live selection while focused (ignoring frames where right-click is held).
        let sec_down = ctx.input(|i| i.pointer.secondary_down());
        if !sec_down {
            ctx.data_mut(|d| d.insert_temp(prev_sel_key, cur_sel));
        }
    }

    // Fallback handler if Event::Paste arrived via RequestPaste.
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
                ctx.data_mut(|d| d.remove::<PendingPaste>(paste_key()));
            }
        }
    }

    let menu_shown = resp
        .context_menu(|ui| {
            ui.set_min_width(156.0);
            let saved: Option<(usize, usize)> = ui.ctx().data(|d| d.get_temp(sel_key)).flatten();
            if let Some((a, b)) = saved {
                if a != b {
                    let len = text.chars().count();
                    set_cursor(ui.ctx(), id, a.min(len), b.min(len));
                }
            }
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
                if let Some(clip) = read_os_clipboard() {
                    let end = splice_paste(text, &clip, Some((a, b)), singleline);
                    set_cursor(ui.ctx(), id, end, end);
                    ui.ctx().memory_mut(|m| m.request_focus(id));
                } else {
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
                    ui.ctx()
                        .send_viewport_cmd(egui::ViewportCommand::RequestPaste);
                }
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
                let end = text.chars().count();
                set_cursor(ui.ctx(), id, 0, end);
                ui.ctx().data_mut(|d| d.insert_temp(prev_sel_key, Some((0, end))));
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
        ui.set_min_width(156.0);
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
            if let Some(clip) = read_os_clipboard() {
                if let Ok(n) = clip.trim().parse::<i32>() {
                    *val = n.clamp(min, max);
                }
            } else {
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
                ui.ctx()
                    .send_viewport_cmd(egui::ViewportCommand::RequestPaste);
            }
            ui.close();
        }
    });
}
