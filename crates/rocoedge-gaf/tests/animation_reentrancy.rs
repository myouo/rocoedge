//! Synchronous wake/callback boundaries, including replacement during terminal delivery.
use std::{
  cell::{Cell, RefCell},
  future::Future,
  pin::pin,
  rc::Rc,
  sync::Arc,
  task::{Context, Wake, Waker},
};

use rocoedge_gaf::{
  AnimationActionDefinition, AnimationEnd, AnimationEndKind, AnimationError, AnimationFrameStamp,
  AnimationMarker, AnimationOperation, AnimationOutcome, AnimationPlayMode,
  AnimationPlaybackController, AnimationPlaybackPolicy, AnimationPlaybackState, AnimationSample,
  AnimationSignal, AnimationTimeline, Cancellation,
};

thread_local! {
  // The !Send controller and its waiter are exercised synchronously on the owning test thread.
  static ON_WAKE: RefCell<Option<Box<dyn FnOnce()>>> = RefCell::new(None);
}
struct ImmediateWake;
impl Wake for ImmediateWake {
  fn wake(self: Arc<Self>) {
    self.wake_by_ref();
  }
  fn wake_by_ref(self: &Arc<Self>) {
    let callback = ON_WAKE.with(|slot| slot.borrow_mut().take());
    if let Some(callback) = callback {
      callback();
    }
  }
}

struct Timeline {
  clip: String,
  frame: i32,
  running: bool,
  fail_next: Rc<Cell<bool>>,
}
impl AnimationTimeline<String> for Timeline {
  fn frames_per_second(&self) -> f64 {
    24.0
  }
  fn start(&mut self, clip: Option<&str>) -> Result<(), AnimationError> {
    self.clip = clip.unwrap_or("Normal").to_string();
    self.frame = 0;
    self.running = true;
    Ok(())
  }
  fn step(&mut self) -> Result<AnimationSample<String>, AnimationError> {
    if self.fail_next.replace(false) {
      return Err(AnimationError::state("source decode failed"));
    }
    assert!(self.running, "an old operation stopped its successor");
    let frame = self.frame;
    self.frame += 1;
    Ok(AnimationSample {
      revision: i64::from(frame),
      drawing: self.clip.clone(),
      signals: vec![AnimationSignal {
        track: "main".into(),
        frame,
        name: if frame == 0 { "HIT" } else { "END" }.into(),
      }],
      stopped_tracks: Vec::new(),
    })
  }
  fn stop(&mut self) {
    self.running = false;
  }
}

type Player = AnimationPlaybackController<String, Timeline>;
struct Rig {
  player: Rc<Player>,
  stamp: Rc<Cell<Option<AnimationFrameStamp>>>,
  fail_next: Rc<Cell<bool>>,
}
fn definition(name: &str) -> AnimationActionDefinition {
  AnimationActionDefinition {
    name: name.into(),
    clip: Some(name.into()),
    end: Some(AnimationEnd {
      kind: AnimationEndKind::Signal,
      track: "main".into(),
      signal: Some("END".into()),
      frames: 0,
    }),
    markers: vec![AnimationMarker {
      name: "HIT".into(),
      track: "main".into(),
      signal: "HIT".into(),
    }],
    frames_per_second: None,
  }
}
impl Rig {
  fn new() -> Self {
    let fail_next = Rc::new(Cell::new(false));
    let player = Rc::new(
      Player::new(
        Timeline {
          clip: String::new(),
          frame: 0,
          running: false,
          fail_next: Rc::clone(&fail_next),
        },
        AnimationPlaybackPolicy::default(),
        24.0,
      )
      .unwrap(),
    );
    let stamp = Rc::new(Cell::new(None));
    let sink = Rc::clone(&stamp);
    player.on_frame_ready(move |frame| {
      sink.set(Some(frame.stamp));
      Ok(())
    });
    Self {
      player,
      stamp,
      fail_next,
    }
  }
  fn start(&self, name: &str) -> AnimationOperation {
    self
      .player
      .start(definition(name), AnimationPlayMode::Once, None)
      .unwrap()
  }
  fn draw(&self) {
    assert!(self.player.acknowledge_draw(self.stamp.take().unwrap()));
  }
  fn terminal(&self) {
    self.draw();
    self.player.advance(1.0 / 24.0).unwrap();
    assert!(self.player.awaiting_terminal_draw());
  }
  fn assert_successor(&self, operation: &AnimationOperation, clip: &str) {
    assert_eq!(self.player.current_token(), Some(operation.token()));
    assert_eq!(self.player.current_action(), clip);
    assert_eq!(self.player.state(), AnimationPlaybackState::AwaitingDraw);
    assert!(!operation.is_settled());
    self.player.with_timeline(|timeline| {
      assert_eq!(timeline.clip, clip);
      assert!(timeline.running);
    });
    self.terminal();
    self.draw();
    assert_eq!(
      operation.peek_result().unwrap().outcome(),
      AnimationOutcome::Completed
    );
  }
}

fn register_wake<F: Future>(future: std::pin::Pin<&mut F>, callback: impl FnOnce() + 'static) {
  let waker = Waker::from(Arc::new(ImmediateWake));
  let mut context = Context::from_waker(&waker);
  assert!(future.poll(&mut context).is_pending());
  ON_WAKE.with(|slot| *slot.borrow_mut() = Some(Box::new(callback)));
}

#[test]
fn terminal_completion_wake_cannot_overwrite_the_new_run() {
  let rig = Rig::new();
  let old = rig.start("Old");
  rig.terminal();
  let next = Rc::new(RefCell::new(None));
  let successor = Rc::clone(&next);
  let player = Rc::clone(&rig.player);
  let mut done = pin!(old.completion());
  register_wake(done.as_mut(), move || {
    *successor.borrow_mut() = Some(
      player
        .start(definition("New"), AnimationPlayMode::Once, None)
        .unwrap(),
    );
  });
  rig.draw();
  assert_eq!(
    old.peek_result().unwrap().outcome(),
    AnimationOutcome::Completed
  );
  rig.assert_successor(next.borrow().as_ref().unwrap(), "New");
}

#[test]
fn marker_wake_cannot_release_the_successors_draw_barrier() {
  let rig = Rig::new();
  let old = rig.start("Old");
  let next = Rc::new(RefCell::new(None));
  let successor = Rc::clone(&next);
  let player = Rc::clone(&rig.player);
  let mut hit = pin!(old.wait_for_milestone("HIT").unwrap());
  register_wake(hit.as_mut(), move || {
    *successor.borrow_mut() = Some(
      player
        .start(definition("New"), AnimationPlayMode::Once, None)
        .unwrap(),
    );
  });
  rig.draw();
  assert_eq!(
    old.peek_result().unwrap().outcome(),
    AnimationOutcome::Cancelled
  );
  rig.assert_successor(next.borrow().as_ref().unwrap(), "New");
}

#[test]
fn cancellation_wake_cannot_stop_the_successor() {
  let rig = Rig::new();
  let old = rig.start("Old");
  let next = Rc::new(RefCell::new(None));
  let successor = Rc::clone(&next);
  let player = Rc::clone(&rig.player);
  let mut done = pin!(old.completion());
  register_wake(done.as_mut(), move || {
    *successor.borrow_mut() = Some(
      player
        .start(definition("New"), AnimationPlayMode::Once, None)
        .unwrap(),
    );
  });
  rig.player.stop(false);
  assert_eq!(
    old.peek_result().unwrap().outcome(),
    AnimationOutcome::Cancelled
  );
  rig.assert_successor(next.borrow().as_ref().unwrap(), "New");
}

#[test]
fn replacement_wake_can_supersede_the_replacement_before_it_begins() {
  let rig = Rig::new();
  let old = rig.start("Old");
  let next = Rc::new(RefCell::new(None));
  let successor = Rc::clone(&next);
  let player = Rc::clone(&rig.player);
  let mut done = pin!(old.completion());
  register_wake(done.as_mut(), move || {
    *successor.borrow_mut() = Some(
      player
        .start(definition("Newest"), AnimationPlayMode::Once, None)
        .unwrap(),
    );
  });
  let replaced = rig.start("Replaced");
  assert_eq!(
    replaced.peek_result().unwrap().outcome(),
    AnimationOutcome::Cancelled
  );
  rig.assert_successor(next.borrow().as_ref().unwrap(), "Newest");
}

#[test]
fn failure_waiter_cannot_be_followed_by_old_timeline_cleanup() {
  let rig = Rig::new();
  let old = rig.start("Old");
  rig.draw();
  let next = Rc::new(RefCell::new(None));
  let successor = Rc::clone(&next);
  let player = Rc::clone(&rig.player);
  let mut done = pin!(old.completion());
  register_wake(done.as_mut(), move || {
    *successor.borrow_mut() = Some(
      player
        .start(definition("New"), AnimationPlayMode::Once, None)
        .unwrap(),
    );
  });
  rig.fail_next.set(true);
  assert!(
    rig.player.advance(1.0 / 24.0).is_ok(),
    "an old failure must not escape into the new operation"
  );
  assert_eq!(
    old.peek_result().unwrap().outcome(),
    AnimationOutcome::Failed
  );
  rig.assert_successor(next.borrow().as_ref().unwrap(), "New");
}

#[test]
fn cancellation_registration_survives_a_nonterminal_draw() {
  let rig = Rig::new();
  let cancellation = Cancellation::new();
  let operation = rig
    .player
    .start(
      definition("Old"),
      AnimationPlayMode::Once,
      Some(&cancellation),
    )
    .unwrap();
  rig.draw();
  cancellation.cancel();
  assert_eq!(
    operation.peek_result().unwrap().outcome(),
    AnimationOutcome::Cancelled
  );
  assert!(rig.player.poll_cancellation());
}

#[test]
fn a_replaced_markers_remaining_subscribers_are_not_invoked() {
  let rig = Rig::new();
  let old = rig.start("Old");
  let next = Rc::new(RefCell::new(None));
  let successor = Rc::clone(&next);
  let player = Rc::clone(&rig.player);
  old.on_milestone_reached(move |_| {
    *successor.borrow_mut() = Some(
      player
        .start(definition("New"), AnimationPlayMode::Once, None)
        .unwrap(),
    );
  });
  let stale = Rc::new(Cell::new(0));
  let observed = Rc::clone(&stale);
  old.on_milestone_reached(move |_| observed.set(observed.get() + 1));
  rig.draw();
  assert_eq!(stale.get(), 0);
  rig.assert_successor(next.borrow().as_ref().unwrap(), "New");
}
