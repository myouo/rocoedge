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

struct Frame {
    id: i64,
    bytes: u64,
    started: Instant,
}
#[derive(Default)]
struct State {
    pending: Pending,
    frame: Option<Frame>,
    closed: bool,
}
impl State {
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
        let (byte_limit, time_limit) = match priority {
            RocoEdgeMediaUploadPriority::Optional => (
                RocoEdgeMediaUpload::OPTIONAL_BYTES as u64,
                Duration::from_micros(RocoEdgeMediaUpload::OPTIONAL_USEC as u64),
            ),
            _ => (
                RocoEdgeMediaUpload::REQUIRED_BYTES as u64,
                Duration::from_micros(RocoEdgeMediaUpload::REQUIRED_USEC as u64),
            ),
        };
        if let Some(frame) = self.frame.as_mut().filter(|frame| frame.id == id) {
            // One indivisible atlas always progresses on an empty frame.
            if frame.bytes > 0
                && (frame.bytes.saturating_add(bytes) > byte_limit
                    || now.saturating_duration_since(frame.started) >= time_limit)
            {
                return false;
            }
            frame.bytes = frame.bytes.saturating_add(bytes);
        } else {
            self.frame = Some(Frame {
                id,
                bytes,
                started: now,
            });
        }
        true
    }
}

#[derive(Default)]
pub(crate) struct MediaUploads(Rc<RefCell<State>>);
impl MediaUploads {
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
    #[constant]
    const REQUIRED_BYTES: i32 = 8_388_608;
    #[constant]
    const REQUIRED_USEC: i32 = 2000;
    #[constant]
    const OPTIONAL_BYTES: i32 = 4_194_304;
    #[constant]
    const OPTIONAL_USEC: i32 = 750;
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
    fn required_and_visible_consumers_precede_optional_and_cancellation_restores_admission() {
        let owner = Rc::new(RefCell::new(State::default()));
        let optional = UploadPermit::new(Rc::clone(&owner), Optional);
        let interactive = UploadPermit::new(Rc::clone(&owner), Interactive);
        let required = UploadPermit::new(Rc::clone(&owner), Required);
        let now = Instant::now();
        assert!(!owner.borrow_mut().admit(1, 1, Optional, now));
        assert!(!owner.borrow_mut().admit(1, 1, Interactive, now));
        assert!(owner.borrow_mut().admit(1, 1, Required, now));
        drop(required);
        assert!(owner.borrow_mut().admit(2, 1, Interactive, now));
        assert!(!owner.borrow_mut().admit(2, 1, Optional, now));
        drop(interactive);
        assert!(owner.borrow_mut().admit(3, 1, Optional, now));
        drop(optional);
        assert_eq!(owner.borrow().pending.optional, 0);
        let mut promoted = UploadPermit::new(Rc::clone(&owner), Optional);
        promoted.promote();
        assert_eq!(owner.borrow().pending.optional, 0);
        assert_eq!(owner.borrow().pending.required, 1);
        drop(promoted);
        assert_eq!(owner.borrow().pending.required, 0);
    }
}
