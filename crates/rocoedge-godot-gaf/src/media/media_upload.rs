//! Main-thread admission shared by every runtime texture upload. Leases own
//! pending priority, never pixels, textures, nodes or completion callbacks.
use godot::{classes::RefCounted, prelude::*};
use std::time::{Duration, Instant};
use std::{cell::RefCell, rc::Rc};

#[derive(Clone, Copy, Debug, PartialEq, Eq, GodotConvert, Var, Export)]
#[godot(via = i32)]
pub enum RocoEdgeMediaUploadPriority {
    Required = 0,
    Interactive = 1,
    Optional = 2,
}

#[derive(Default)]
struct Pending {
    required: usize,
    interactive: usize,
    optional: usize,
}
impl Pending {
    fn count(&mut self, priority: RocoEdgeMediaUploadPriority) -> &mut usize {
        match priority {
            RocoEdgeMediaUploadPriority::Required => &mut self.required,
            RocoEdgeMediaUploadPriority::Interactive => &mut self.interactive,
            RocoEdgeMediaUploadPriority::Optional => &mut self.optional,
        }
    }
    fn precedes(&self, priority: RocoEdgeMediaUploadPriority) -> bool {
        match priority {
            RocoEdgeMediaUploadPriority::Required => false,
            RocoEdgeMediaUploadPriority::Interactive => self.required > 0,
            RocoEdgeMediaUploadPriority::Optional => self.required > 0 || self.interactive > 0,
        }
    }
}

/// Nominal 60 Hz frame interval used to normalize upload budgets.
const NOMINAL_FRAME_USEC: u128 = 16_667;
/// Frame intervals at or above this threshold (< 20 FPS) count toward a
/// sustained low-FPS streak.
const SLOW_FRAME_THRESHOLD_USEC: u128 = 50_000;
/// Number of consecutive slow frames required before scaling budgets up.
/// Prevents a single foreground hitch (such as synchronous scene mount or a
/// Win32 modal title-bar drag) from triggering a multi-frame catch-up burst.
const SLOW_STREAK_REQUIRED: u8 = 3;
/// Maximum catch-up multiplier for `Required` uploads while the window is not
/// focused and stably throttled (desktop: 64 MiB / 16 ms; mobile: 8 MiB / 3 ms).
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const MAX_BG_CATCH_UP_SCALE: u64 = 8;
#[cfg(any(target_os = "android", target_os = "ios"))]
const MAX_BG_CATCH_UP_SCALE: u64 = 2;
/// Conservative foreground caps when a focused window runs stably below 20 FPS
/// so main-thread time stays bounded (desktop: 32 MiB / 4 ms).
/// On mobile, a slow frame streak indicates GPU/CPU saturation rather than a
/// backgrounded desktop monitor throttle — never amplify foreground upload
/// bursts on mobile, or slow frames spiral directly into ANR.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const MAX_FG_BYTE_SCALE: u64 = 4;
#[cfg(any(target_os = "android", target_os = "ios"))]
const MAX_FG_BYTE_SCALE: u64 = 1;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const MAX_FG_TIME_SCALE: u64 = 2;
#[cfg(any(target_os = "android", target_os = "ios"))]
const MAX_FG_TIME_SCALE: u64 = 1;
/// Background `drain()` budget multiplier while stably throttled off-focus.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const BG_DELIVERY_SCALE: u32 = 3;
#[cfg(any(target_os = "android", target_os = "ios"))]
const BG_DELIVERY_SCALE: u32 = 1;

#[derive(Default)]
struct CadenceTracker {
    last_observed: Option<(i64, Instant)>,
    window_focused: bool,
    slow_streak: u8,
    slow_a: u128,
    slow_b: u128,
    slow_c: u128,
}

impl CadenceTracker {
    fn new() -> Self {
        Self {
            window_focused: true,
            ..Self::default()
        }
    }

    fn observe(&mut self, id: i64, now: Instant, focused: bool) {
        // Returning to foreground focus must never spend a background catch-up
        // burst on the first visible interactive frame.
        if !self.window_focused && focused {
            self.slow_streak = 0;
        }
        self.window_focused = focused;
        if let Some((prev_id, prev_at)) = self.last_observed {
            if id > prev_id {
                let elapsed_usec = now.saturating_duration_since(prev_at).as_micros();
                let frame_gap = u128::from(id.saturating_sub(prev_id).max(1) as u64);
                let average_frame_usec = elapsed_usec / frame_gap;
                if average_frame_usec >= SLOW_FRAME_THRESHOLD_USEC {
                    self.push_slow_interval(average_frame_usec);
                } else {
                    self.slow_streak = 0;
                }
                self.last_observed = Some((id, now));
            }
        } else {
            self.last_observed = Some((id, now));
        }
    }

    fn push_slow_interval(&mut self, interval_usec: u128) {
        match self.slow_streak {
            0 => {
                self.slow_a = interval_usec;
                self.slow_streak = 1;
            }
            1 => {
                self.slow_b = interval_usec;
                self.slow_streak = 2;
            }
            2 => {
                self.slow_c = interval_usec;
                self.slow_streak = 3;
            }
            _ => {
                self.slow_a = self.slow_b;
                self.slow_b = self.slow_c;
                self.slow_c = interval_usec;
            }
        }
    }

    fn is_stably_throttled(&self) -> bool {
        self.slow_streak >= SLOW_STREAK_REQUIRED
    }

    fn scales_for_caps(
        &self,
        priority: RocoEdgeMediaUploadPriority,
        max_fg_byte_scale: u64,
        max_fg_time_scale: u64,
        max_bg_scale: u64,
    ) -> (u64, u64) {
        if matches!(priority, RocoEdgeMediaUploadPriority::Optional) || !self.is_stably_throttled()
        {
            return (1, 1);
        }
        // Use the minimum of the three consecutive slow intervals so a single
        // outlier pause cannot inflate the steady-state multiplier.
        let steady_usec = self.slow_a.min(self.slow_b).min(self.slow_c);
        let rounded = steady_usec.saturating_add(NOMINAL_FRAME_USEC / 2) / NOMINAL_FRAME_USEC;
        let raw_scale = u64::try_from(rounded).unwrap_or(u64::MAX).max(1);
        if self.window_focused {
            (
                raw_scale.clamp(1, max_fg_byte_scale),
                raw_scale.clamp(1, max_fg_time_scale),
            )
        } else {
            let bg = raw_scale.clamp(1, max_bg_scale);
            (bg, bg)
        }
    }

    fn scales_for(&self, priority: RocoEdgeMediaUploadPriority) -> (u64, u64) {
        self.scales_for_caps(
            priority,
            MAX_FG_BYTE_SCALE,
            MAX_FG_TIME_SCALE,
            MAX_BG_CATCH_UP_SCALE,
        )
    }

    fn background_delivery_scale(&self) -> u32 {
        if !self.window_focused && self.is_stably_throttled() {
            BG_DELIVERY_SCALE
        } else {
            1
        }
    }
}

struct Frame {
    id: i64,
    bytes: u64,
    started: Instant,
    byte_scale: u64,
    time_scale: u64,
}

struct State {
    pending: Pending,
    frame: Option<Frame>,
    cadence: CadenceTracker,
    closed: bool,
}

impl Default for State {
    fn default() -> Self {
        Self {
            pending: Pending::default(),
            frame: None,
            cadence: CadenceTracker::new(),
            closed: false,
        }
    }
}

impl State {
    fn observe_frame(&mut self, id: i64, now: Instant, focused: bool) {
        self.cadence.observe(id, now, focused);
    }

    fn background_delivery_scale(&self) -> u32 {
        self.cadence.background_delivery_scale()
    }

    fn admit(
        &mut self,
        id: i64,
        bytes: u64,
        priority: RocoEdgeMediaUploadPriority,
        now: Instant,
    ) -> bool {
        if self.closed || self.pending.precedes(priority) {
            return false;
        }
        let (base_bytes, base_usec) = match priority {
            RocoEdgeMediaUploadPriority::Optional => (
                RocoEdgeMediaUpload::OPTIONAL_BYTES as u64,
                RocoEdgeMediaUpload::OPTIONAL_USEC as u64,
            ),
            _ => (
                RocoEdgeMediaUpload::REQUIRED_BYTES as u64,
                RocoEdgeMediaUpload::REQUIRED_USEC as u64,
            ),
        };
        if let Some(frame) = self.frame.as_mut().filter(|frame| frame.id == id) {
            let (byte_scale, time_scale) =
                if matches!(priority, RocoEdgeMediaUploadPriority::Optional) {
                    (1, 1)
                } else {
                    (frame.byte_scale, frame.time_scale)
                };
            let byte_limit = base_bytes.saturating_mul(byte_scale);
            let time_limit = Duration::from_micros(base_usec.saturating_mul(time_scale));
            // One indivisible atlas always progresses on an empty frame.
            if frame.bytes > 0
                && (frame.bytes.saturating_add(bytes) > byte_limit
                    || now.saturating_duration_since(frame.started) >= time_limit)
            {
                return false;
            }
            frame.bytes = frame.bytes.saturating_add(bytes);
        } else {
            let (byte_scale, time_scale) = self.cadence.scales_for(priority);
            self.frame = Some(Frame {
                id,
                bytes,
                started: now,
                byte_scale,
                time_scale,
            });
        }
        true
    }
}

#[derive(Default)]
pub(crate) struct MediaUploads(Rc<RefCell<State>>);
impl MediaUploads {
    pub(crate) fn observe_frame(&self, frame: i64, now: Instant, focused: bool) {
        self.0.borrow_mut().observe_frame(frame, now, focused);
    }
    pub(crate) fn background_delivery_scale(&self) -> u32 {
        self.0.borrow().background_delivery_scale()
    }
    pub(crate) fn retire(&self) {
        self.0.borrow_mut().closed = true;
    }
    pub(crate) fn reset(&mut self) {
        self.retire();
        self.0 = Rc::default();
    }
    pub(crate) fn claim(&self, priority: RocoEdgeMediaUploadPriority) -> Gd<RocoEdgeMediaUpload> {
        let permit = UploadPermit::new(Rc::clone(&self.0), priority);
        Gd::from_init_fn(|base| RocoEdgeMediaUpload {
            base,
            permit: Some(permit),
        })
    }
    pub(crate) fn admit_image(&self, frame: i64, bytes: u64) -> bool {
        self.0.borrow_mut().admit(
            frame,
            bytes,
            RocoEdgeMediaUploadPriority::Interactive,
            Instant::now(),
        )
    }
}

struct UploadPermit {
    owner: Rc<RefCell<State>>,
    priority: RocoEdgeMediaUploadPriority,
}
impl UploadPermit {
    fn new(owner: Rc<RefCell<State>>, priority: RocoEdgeMediaUploadPriority) -> Self {
        *owner.borrow_mut().pending.count(priority) += 1;
        Self { owner, priority }
    }
    fn promote(&mut self) {
        if self.priority == RocoEdgeMediaUploadPriority::Required {
            return;
        }
        let mut state = self.owner.borrow_mut();
        *state.pending.count(self.priority) -= 1;
        self.priority = RocoEdgeMediaUploadPriority::Required;
        *state.pending.count(self.priority) += 1;
    }
}
impl Drop for UploadPermit {
    fn drop(&mut self) {
        *self.owner.borrow_mut().pending.count(self.priority) -= 1;
    }
}

#[derive(GodotClass)]
#[class(base=RefCounted, no_init)]
pub struct RocoEdgeMediaUpload {
    #[base]
    base: Base<RefCounted>,
    permit: Option<UploadPermit>,
}
#[godot_api]
impl RocoEdgeMediaUpload {
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    #[constant]
    const REQUIRED_BYTES: i32 = 8_388_608;
    #[cfg(any(target_os = "android", target_os = "ios"))]
    #[constant]
    const REQUIRED_BYTES: i32 = 4_194_304;
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    #[constant]
    const REQUIRED_USEC: i32 = 2000;
    #[cfg(any(target_os = "android", target_os = "ios"))]
    #[constant]
    const REQUIRED_USEC: i32 = 1500;
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    #[constant]
    const OPTIONAL_BYTES: i32 = 4_194_304;
    #[cfg(any(target_os = "android", target_os = "ios"))]
    #[constant]
    const OPTIONAL_BYTES: i32 = 2_097_152;
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    #[constant]
    const OPTIONAL_USEC: i32 = 750;
    #[cfg(any(target_os = "android", target_os = "ios"))]
    #[constant]
    const OPTIONAL_USEC: i32 = 500;
    #[constant]
    const REQUIRED: i32 = 0;
    #[constant]
    const INTERACTIVE: i32 = 1;
    #[constant]
    const OPTIONAL: i32 = 2;
    #[func]
    fn admit(&self, frame: i64, bytes: i64) -> bool {
        let (Some(permit), Ok(bytes)) = (&self.permit, u64::try_from(bytes)) else {
            return false;
        };
        permit
            .owner
            .borrow_mut()
            .admit(frame, bytes, permit.priority, Instant::now())
    }
    #[func]
    fn promote_required(&mut self) {
        if let Some(permit) = &mut self.permit {
            permit.promote();
        }
    }
    #[func]
    fn release(&mut self) {
        self.permit = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use RocoEdgeMediaUploadPriority::{Interactive, Optional, Required};

    #[test]
    fn mixed_uploads_share_bytes_time_and_the_large_atlas_exception() {
        let mut state = State::default();
        let now = Instant::now();
        assert!(state.admit(1, 5 << 20, Required, now));
        assert!(!state.admit(1, 4 << 20, Interactive, now));
        assert!(state.admit(1, 3 << 20, Interactive, now));
        assert!(!state.admit(1, 1, Required, now));
        assert!(state.admit(2, 32 << 20, Required, now));
        assert!(!state.admit(2, 1, Interactive, now));
        assert!(state.admit(3, 1, Interactive, now));
        assert!(!state.admit(3, 1, Required, now + Duration::from_millis(2)));
    }

    #[test]
    fn single_foreground_hitch_does_not_amplify_upload_budget() {
        let mut state = State::default();
        let now = Instant::now();
        state.observe_frame(1, now, true);
        // One 250 ms synchronous scene-mount hitch or Win32 title-bar drag.
        let after_hitch = now + Duration::from_millis(250);
        state.observe_frame(2, after_hitch, true);
        assert_eq!(state.background_delivery_scale(), 1);
        assert!(state.admit(2, 5 << 20, Required, after_hitch));
        assert!(!state.admit(2, 4 << 20, Required, after_hitch));
    }

    #[test]
    fn sustained_background_throttling_scales_budget_and_focus_return_resets_immediately() {
        let mut state = State::default();
        let t0 = Instant::now();
        state.observe_frame(1, t0, false);
        state.observe_frame(2, t0 + Duration::from_secs(1), false);
        state.observe_frame(3, t0 + Duration::from_secs(2), false);
        // Two slow frames are still below the hysteresis threshold.
        assert_eq!(state.background_delivery_scale(), 1);
        let t3 = t0 + Duration::from_secs(3);
        state.observe_frame(4, t3, false);
        // Three consecutive 1 FPS background frames enable capped 8x Required
        // catch-up (64 MiB / 16 ms) and 3x background delivery scale.
        assert_eq!(state.background_delivery_scale(), BG_DELIVERY_SCALE);
        assert!(state.admit(4, 32 << 20, Required, t3));
        assert!(state.admit(4, 32 << 20, Required, t3 + Duration::from_millis(15)));
        assert!(!state.admit(4, 1, Required, t3 + Duration::from_millis(15)));
        // Optional uploads never scale beyond 1x even in background throttling.
        let t4 = t0 + Duration::from_secs(4);
        state.observe_frame(5, t4, false);
        assert!(state.admit(5, 3 << 20, Optional, t4));
        assert!(!state.admit(5, 2 << 20, Optional, t4));
        // Returning to foreground focus resets the catch-up multiplier to 1x
        // immediately so the first visible frame does not stutter.
        let t5 = t0 + Duration::from_secs(5);
        state.observe_frame(6, t5, true);
        assert_eq!(state.background_delivery_scale(), 1);
        assert!(state.admit(6, 5 << 20, Required, t5));
        assert!(!state.admit(6, 4 << 20, Required, t5));
    }

    #[test]
    fn sustained_foreground_slow_frames_keep_time_limit_tightly_capped() {
        let mut state = State::default();
        let t0 = Instant::now();
        state.observe_frame(1, t0, true);
        state.observe_frame(2, t0 + Duration::from_millis(200), true);
        state.observe_frame(3, t0 + Duration::from_millis(400), true);
        let t3 = t0 + Duration::from_millis(600);
        state.observe_frame(4, t3, true);
        // Focused window never amplifies delivery budget and caps time at 2x (4 ms).
        assert_eq!(state.background_delivery_scale(), 1);
        assert!(state.admit(4, 16 << 20, Required, t3));
        assert!(state.admit(4, 16 << 20, Required, t3 + Duration::from_millis(3)));
        assert!(!state.admit(4, 1, Required, t3 + Duration::from_millis(4)));
        // A long idle at 60 FPS skips many frames and resets the slow streak.
        let t4 = t3 + Duration::from_secs(1);
        state.observe_frame(64, t4, true);
        assert!(state.admit(64, 5 << 20, Required, t4));
        assert!(!state.admit(64, 4 << 20, Required, t4));
    }

    #[test]
    fn required_and_visible_consumers_strictly_precede_lower_priorities() {
        let owner = Rc::new(RefCell::new(State::default()));
        let optional = UploadPermit::new(Rc::clone(&owner), Optional);
        let interactive = UploadPermit::new(Rc::clone(&owner), Interactive);
        let required = UploadPermit::new(Rc::clone(&owner), Required);
        let now = Instant::now();
        // Required strictly precedes Interactive and Optional across frames.
        for frame in 1..=3 {
            assert!(!owner.borrow_mut().admit(frame, 1, Optional, now));
            assert!(!owner.borrow_mut().admit(frame, 1, Interactive, now));
            assert!(owner.borrow_mut().admit(frame, 8 << 20, Required, now));
        }
        drop(required);
        assert!(owner.borrow_mut().admit(4, 1, Interactive, now));
        assert!(!owner.borrow_mut().admit(4, 1, Optional, now));
        drop(interactive);
        assert!(owner.borrow_mut().admit(5, 1, Optional, now));
        drop(optional);
        assert_eq!(owner.borrow().pending.optional, 0);
        let mut promoted = UploadPermit::new(Rc::clone(&owner), Optional);
        promoted.promote();
        assert_eq!(owner.borrow().pending.optional, 0);
        assert_eq!(owner.borrow().pending.required, 1);
        drop(promoted);
        assert_eq!(owner.borrow().pending.required, 0);
    }

    #[test]
    fn mobile_policy_never_amplifies_foreground_slow_frames() {
        let mut cadence = CadenceTracker::new();
        let t0 = Instant::now();
        cadence.observe(1, t0, true);
        cadence.observe(2, t0 + Duration::from_millis(200), true);
        cadence.observe(3, t0 + Duration::from_millis(400), true);
        cadence.observe(4, t0 + Duration::from_millis(600), true);
        assert!(cadence.is_stably_throttled());
        // Mobile foreground caps at (1, 1) so slow frames never snowball into larger upload bursts.
        assert_eq!(cadence.scales_for_caps(Required, 1, 1, 2), (1, 1));
        assert_eq!(cadence.scales_for_caps(Interactive, 1, 1, 2), (1, 1));
        assert_eq!(cadence.scales_for_caps(Optional, 1, 1, 2), (1, 1));
        // Background throttling on mobile is conservatively capped at 2x.
        cadence.observe(5, t0 + Duration::from_millis(800), false);
        assert_eq!(cadence.scales_for_caps(Required, 1, 1, 2), (2, 2));
    }
}
