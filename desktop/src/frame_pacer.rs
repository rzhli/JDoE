//! Frame pacing for sessions where buffer swaps must not wait for the compositor.
//!
//! A Wayland compositor sends no frame callbacks to a surface it does not show
//! (minimized, or on another virtual desktop). A buffer swap that waits for
//! vertical sync then never returns, and because every QingFeng window is painted
//! from the one UI thread, all of them stop answering. On Wayland the swap is
//! therefore not allowed to wait, and this limiter bounds the frame rate instead.
use std::time::{Duration, Instant};

/// Shortest time between the starts of two frames when swaps do not wait.
const MIN_FRAME: Duration = Duration::from_millis(8);

/// True when winit will open Wayland windows (its own selection rule).
pub fn wayland_session() -> bool {
    if std::env::var("WINIT_UNIX_BACKEND")
        .ok()
        .is_some_and(|v| v.eq_ignore_ascii_case("x11"))
    {
        return false;
    }
    let set = |name| std::env::var_os(name).is_some_and(|value| !value.is_empty());
    set("WAYLAND_DISPLAY") || set("WAYLAND_SOCKET")
}

/// Whether buffer swaps may wait for vertical sync on this session.
/// On Linux multi-viewport sessions (Wayland OR XWayland), a hidden/minimized or
/// secondary surface can stall `SwapBuffers` if vsync is enabled, freezing every
/// window on the shared UI thread. Use FramePacer instead of blocking vsync.
pub fn swap_waits_for_vsync() -> bool {
    let set = |name| std::env::var_os(name).is_some_and(|value| !value.is_empty());
    !(wayland_session() || set("WAYLAND_DISPLAY") || set("WAYLAND_SOCKET"))
}

#[derive(Default)]
pub struct FramePacer {
    interval: Option<Duration>,
    last: Option<Instant>,
}

impl FramePacer {
    /// A limiter for swaps that return at once; inactive when swaps wait for vsync.
    pub fn for_swap(waits_for_vsync: bool) -> Self {
        Self {
            interval: (!waits_for_vsync).then_some(MIN_FRAME),
            last: None,
        }
    }

    /// Time still to wait before a frame starting at `now` may run.
    fn remaining(&self, now: Instant) -> Duration {
        match (self.interval, self.last) {
            (Some(interval), Some(last)) => interval.saturating_sub(now.duration_since(last)),
            _ => Duration::ZERO,
        }
    }

    /// Call once at the start of each frame. Frames started by input after an
    /// idle period are never delayed; only back-to-back repaints are spaced out.
    pub fn begin_frame(&mut self) {
        if self.interval.is_none() {
            return;
        }
        let wait = self.remaining(Instant::now());
        if !wait.is_zero() {
            std::thread::sleep(wait);
        }
        self.last = Some(Instant::now());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spaces_back_to_back_frames_only_when_swaps_do_not_wait() {
        let start = Instant::now();
        let mut pacer = FramePacer::for_swap(false);
        assert_eq!(pacer.remaining(start), Duration::ZERO);
        pacer.last = Some(start);
        assert_eq!(pacer.remaining(start + Duration::from_millis(3)), Duration::from_millis(5));
        assert_eq!(pacer.remaining(start + Duration::from_millis(8)), Duration::ZERO);
        assert_eq!(pacer.remaining(start + Duration::from_secs(60)), Duration::ZERO);

        let mut waiting = FramePacer::for_swap(true);
        waiting.last = Some(start);
        assert_eq!(waiting.remaining(start), Duration::ZERO);
        waiting.begin_frame();
        assert_eq!(waiting.last, Some(start));
    }

    #[test]
    fn continuous_repaints_are_bounded() {
        let mut pacer = FramePacer::for_swap(false);
        let start = Instant::now();
        for _ in 0..6 {
            pacer.begin_frame();
        }
        // Five intervals separate six frames.
        assert!(start.elapsed() >= MIN_FRAME * 5);
    }
}
