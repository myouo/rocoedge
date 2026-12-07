//! `Tests/CoreChecks/AnimationPlaybackChecks.cs` 的逐条移植。
//!
//! C# 那边是 `async` 方法靠 `await` 驱动，这里没有执行器，所以用"轮询一次"的辅助
//! 函数代替：`Waker::noop()` 让 future 停在原地，要推进就再轮询一次。语义等价——
//! 被测代码从不要求自己被真正调度过。
//!
//! 断言消息逐字照抄 C#。它们本来就是写给失败时看的。
//!
//! 分成了几个 `#[test]`：C# 里前五个段落共用同一个 `player` 和 `shown`，有先后
//! 依赖，必须连在一起；后面几段各自 New 一个控制器，拆开只为失败时好定位。

mod common;

use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};

use common::{poll_pending, poll_value};
use rocoedge_gaf::{
  AnimationActionDefinition, AnimationEnd, AnimationEndKind, AnimationError, AnimationErrorKind,
  AnimationFrame, AnimationFrameStamp, AnimationInvalidation, AnimationMarker, AnimationMilestone,
  AnimationOperation, AnimationOutcome, AnimationPlayMode, AnimationPlaybackController,
  AnimationPlaybackPolicy, AnimationPlaybackState, AnimationSample, AnimationSignal,
  AnimationTimeline, AnimationToken, Cancellation, EventId,
};

// ── 句柄辅助 ──────────────────────────────────────────────────────────────

/// `AsTask()` 的结果；没定下来是 `None`。
fn task_result(operation: &AnimationOperation) -> Option<Result<(), AnimationError>> {
  let mut task = Box::pin(operation.as_task());
  poll_value(task.as_mut())
}

/// `old.AsTask().IsCanceled`。
fn task_cancelled(operation: &AnimationOperation) -> bool {
  task_result(operation)
    .is_some_and(|task| task.is_err_and(|error| error.kind() == AnimationErrorKind::Cancelled))
}

/// `operation.Completion.Outcome`，取不到就是 `None`。
fn outcome(operation: &AnimationOperation) -> Option<AnimationOutcome> {
  operation.peek_result().map(|result| result.outcome())
}

// ── 测试替身 ──────────────────────────────────────────────────────────────

/// C# `AnimationPlaybackChecks.Timeline`：10 fps，第 1/2/4 帧各带信号。
struct Timeline {
  frame: i32,
  /// C# 里是 public 字段，用来断言"暂停期间没取样"。
  steps: i32,
}

impl Timeline {
  fn new() -> Self {
    Self { frame: 0, steps: 0 }
  }
}

impl AnimationTimeline<i32> for Timeline {
  fn frames_per_second(&self) -> f64 {
    10.0
  }

  fn start(&mut self, _clip: Option<&str>) -> Result<(), AnimationError> {
    self.frame = 0;
    Ok(())
  }

  fn step(&mut self) -> Result<AnimationSample<i32>, AnimationError> {
    let frame = self.frame;
    self.frame += 1;
    self.steps += 1;
    let signal = |track: &str, name: &str| AnimationSignal {
      track: track.to_string(),
      frame,
      name: name.to_string(),
    };
    let signals = match frame {
      1 => vec![signal("decoration", "END"), signal("decoration", "HIT")],
      2 => vec![signal("main", "HIT")],
      4 => vec![signal("main", "END")],
      _ => Vec::new(),
    };
    let stopped_tracks = if frame >= 4 {
      vec!["main".to_string()]
    } else {
      Vec::new()
    };
    Ok(AnimationSample {
      revision: i64::from(frame),
      drawing: frame,
      signals,
      stopped_tracks,
    })
  }

  fn stop(&mut self) {}
}

/// C# `AnimationPlaybackChecks.OrderedSignals`：每拍都是 `[main/B, main/A, main/A]`。
struct OrderedSignals;

impl AnimationTimeline<i32> for OrderedSignals {
  fn frames_per_second(&self) -> f64 {
    24.0
  }

  fn start(&mut self, _clip: Option<&str>) -> Result<(), AnimationError> {
    Ok(())
  }

  fn step(&mut self) -> Result<AnimationSample<i32>, AnimationError> {
    let signal = |name: &str| AnimationSignal {
      track: "main".to_string(),
      frame: 0,
      name: name.to_string(),
    };
    Ok(AnimationSample {
      revision: 1,
      drawing: 0,
      signals: vec![signal("B"), signal("A"), signal("A")],
      stopped_tracks: Vec::new(),
    })
  }

  fn stop(&mut self) {}
}

/// C# 的 `shown` / `submissions` 两个局部变量。
#[derive(Default)]
struct Sink {
  shown: RefCell<Option<AnimationFrame<i32>>>,
  submissions: Cell<i32>,
}

impl Sink {
  fn frame(&self) -> AnimationFrame<i32> {
    self
      .shown
      .borrow()
      .clone()
      .expect("the renderer should have been handed a frame")
  }

  fn drawing(&self) -> i32 {
    self.frame().drawing
  }

  fn stamp(&self) -> AnimationFrameStamp {
    self.frame().stamp
  }

  fn submissions(&self) -> i32 {
    self.submissions.get()
  }
}

fn watch<P: AnimationTimeline<i32>>(player: &AnimationPlaybackController<i32, P>) -> Rc<Sink> {
  let sink = Rc::new(Sink::default());
  let handle = Rc::clone(&sink);
  player.on_frame_ready(move |frame: &AnimationFrame<i32>| {
    *handle.shown.borrow_mut() = Some(frame.clone());
    handle.submissions.set(handle.submissions.get() + 1);
    Ok(())
  });
  sink
}

/// C# 的 `player.MilestoneReached+=notices.Add`。
fn collect_milestones(
  subscribe: impl FnOnce(Rc<dyn Fn(&AnimationMilestone)>) -> EventId,
) -> Rc<RefCell<Vec<AnimationMilestone>>> {
  let log: Rc<RefCell<Vec<AnimationMilestone>>> = Rc::new(RefCell::new(Vec::new()));
  let handle = Rc::clone(&log);
  subscribe(Rc::new(move |milestone: &AnimationMilestone| {
    handle.borrow_mut().push(milestone.clone())
  }));
  log
}

/// C# 的 `new AnimationPlaybackController<int>(new Timeline())`：帧率由时间轴自报。
fn timeline_player(policy: AnimationPlaybackPolicy) -> AnimationPlaybackController<i32, Timeline> {
  let fps = Timeline::new().frames_per_second();
  AnimationPlaybackController::new(Timeline::new(), policy, fps)
    .expect("10 fps 和这份策略都是合法的")
}

/// `new AnimationActionDefinition("strike","clip",new(AnimationEndKind.Signal,"main","END"),[impact])`
fn strike() -> AnimationActionDefinition {
  AnimationActionDefinition {
    name: "strike".to_string(),
    clip: Some("clip".to_string()),
    end: Some(AnimationEnd {
      kind: AnimationEndKind::Signal,
      track: "main".to_string(),
      signal: Some("END".to_string()),
      frames: 0,
    }),
    markers: vec![AnimationMarker {
      name: "impact".to_string(),
      track: "main".to_string(),
      signal: "HIT".to_string(),
    }],
    frames_per_second: None,
  }
}

/// `new AnimationActionDefinition("idle",null,new(AnimationEndKind.Frames,Frames:3),[])`
fn idle() -> AnimationActionDefinition {
  AnimationActionDefinition {
    name: "idle".to_string(),
    clip: None,
    end: Some(AnimationEnd {
      kind: AnimationEndKind::Frames,
      track: String::new(),
      signal: None,
      frames: 3,
    }),
    markers: Vec::new(),
    frames_per_second: None,
  }
}

/// `new AnimationActionDefinition(name,null,new(AnimationEndKind.Frames,Frames:n),[])`
fn frames_action(name: &str, frames: i32) -> AnimationActionDefinition {
  AnimationActionDefinition {
    name: name.to_string(),
    clip: None,
    end: Some(AnimationEnd {
      kind: AnimationEndKind::Frames,
      track: String::new(),
      signal: None,
      frames,
    }),
    markers: Vec::new(),
    frames_per_second: None,
  }
}

/// `new AnimationActionDefinition(name,null,null,[])`：没有终点判据的循环。
fn endless(name: &str) -> AnimationActionDefinition {
  AnimationActionDefinition {
    name: name.to_string(),
    clip: None,
    end: None,
    markers: Vec::new(),
    frames_per_second: None,
  }
}

// ── C# 8-51：共用同一个播放器的连续段落 ────────────────────────────────────

#[test]
fn matches_the_archived_playback_checks() {
  let player = timeline_player(AnimationPlaybackPolicy::default());
  let shown = watch(&player);
  let notices = collect_milestones(|handler| player.on_milestone_reached(move |m| handler(m)));

  let operation = player
    .start(strike(), AnimationPlayMode::Once, None)
    .expect("strike 是合法的有限动作");
  let first = shown.frame();
  let scoped = collect_milestones(|handler| operation.on_milestone_reached(move |m| handler(m)));
  assert!(
    first.drawing == 0 && shown.submissions() == 1 && !operation.is_settled(),
    "First frame or operation lifetime lost"
  );

  let mut impact = Box::pin(
    operation
      .wait_for_milestone("impact")
      .expect("impact 在定义里"),
  );
  player.advance(1.0).expect("advance 接受有限的非负秒数");
  assert!(
    shown.drawing() == 2
      && player.state() == AnimationPlaybackState::AwaitingDraw
      && shown.submissions() == 2,
    "Catch-up skipped marker or emitted every intermediate draw"
  );
  assert!(
    !operation.is_settled() && poll_pending(impact.as_mut()) && notices.borrow().is_empty(),
    "Timeline event escaped before draw acknowledgement"
  );
  assert!(
    !player.acknowledge_draw(first.stamp)
      && !player.acknowledge_draw(AnimationFrameStamp {
        player: shown.stamp().player + 1,
        ..shown.stamp()
      }),
    "Wrong frame/player acknowledged"
  );
  let drawn = player.acknowledge_draw(shown.stamp());
  let reached = poll_value(impact.as_mut());
  assert!(
    drawn && reached.as_ref().is_some_and(Result::is_ok) && notices.borrow().len() == 1,
    "Drawn marker was not reported"
  );
  let reached = reached
    .expect("impact 已经定下")
    .expect("impact 是被等到了，不是被取消");
  assert!(
    reached.token == operation.token() && !operation.is_settled(),
    "Intermediate marker completed whole action"
  );
  {
    let owned = scoped.borrow();
    assert!(
      owned.len() == 1 && owned.first().is_some_and(|m| m.frame == shown.stamp()),
      "Milestone did not reach its operation owner"
    );
  }

  player.pause();
  let steps = player.with_timeline(|timeline| timeline.steps);
  player.advance(1000.0).expect("暂停时的推进是空操作");
  assert!(
    player.with_timeline(|timeline| timeline.steps) == steps,
    "Paused time became catch-up debt"
  );
  player.resume();
  player.advance(0.0).expect("残余欠债继续排空");
  assert!(
    shown.drawing() == 4 && player.awaiting_terminal_draw() && task_result(&operation).is_none(),
    "Scoped end signal did not hold terminal frame"
  );
  player.acknowledge_draw(shown.stamp());
  assert!(
    task_result(&operation).is_some_and(|task| task.is_ok())
      && operation
        .peek_result()
        .and_then(|result| result.final_frame())
        == Some(shown.stamp()),
    "Completion lacks its drawn frame"
  );
  assert!(
    !player.acknowledge_draw(shown.stamp()),
    "Duplicate receipt completed twice"
  );

  // 每个实例都有自己的身份，即使时间轴复用版本号。
  let second = timeline_player(AnimationPlaybackPolicy::default());
  let other: Rc<RefCell<Option<AnimationFrame<i32>>>> = Rc::new(RefCell::new(None));
  {
    let other = Rc::clone(&other);
    second.on_frame_ready(move |frame: &AnimationFrame<i32>| {
      *other.borrow_mut() = Some(frame.clone());
      Ok(())
    });
  }
  let other_operation = second
    .start(strike(), AnimationPlayMode::Once, None)
    .expect("strike 是合法的有限动作");
  second.advance(1.0).expect("advance 接受有限的非负秒数");
  let other_stamp = other
    .borrow()
    .as_ref()
    .expect("第二个播放器提交过一帧")
    .stamp;
  assert!(
    !second.acknowledge_draw(shown.stamp()) && other_stamp.player != shown.stamp().player,
    "Player identity reused"
  );
  second.stop(false);
  assert!(
    outcome(&other_operation) == Some(AnimationOutcome::Cancelled),
    "Stop failed to cancel exactly this operation"
  );

  // 循环：终点不结算，回绕要换新版本。
  let looping = player
    .start(idle(), AnimationPlayMode::Loop, None)
    .expect("idle 是合法的循环");
  player.advance(0.2).expect("advance 接受有限的非负秒数");
  let loop_end = shown.stamp();
  assert!(
    !looping.is_settled() && player.state() == AnimationPlaybackState::AwaitingDraw,
    "Loop reached a finite completion"
  );
  player.acknowledge_draw(loop_end);
  player.advance(0.1).expect("advance 接受有限的非负秒数");
  assert!(
    shown.drawing() == 0 && shown.stamp().revision > loop_end.revision,
    "Loop did not restart with a fresh drawing version"
  );
  let invalidation: Rc<Cell<Option<AnimationInvalidation>>> = Rc::new(Cell::new(None));
  {
    let invalidation = Rc::clone(&invalidation);
    player
      .on_frame_invalidated(move |value: &AnimationInvalidation| invalidation.set(Some(*value)));
  }
  player.stop(false);
  assert!(
    outcome(&looping) == Some(AnimationOutcome::Cancelled)
      && invalidation.get().is_some_and(|value| !value.clear_drawing),
    "Stop cleared the final pose or left loop alive"
  );
  assert!(
    !player.acknowledge_draw(loop_end),
    "Stopped generation accepted a draw"
  );

  // 取消要回到属主循环才落地。
  let cancellation = Cancellation::new();
  let cancelled = player
    .start(strike(), AnimationPlayMode::Once, Some(&cancellation))
    .expect("strike 是合法的有限动作");
  player.pause();
  cancellation.cancel();
  assert!(
    task_cancelled(&cancelled) && player.needs_cancellation_pump(),
    "Worker cancellation did not settle or request owner cleanup"
  );
  player.poll_cancellation();
  assert!(
    player.state() == AnimationPlaybackState::Stopped && !player.needs_cancellation_pump(),
    "Cancelled paused player retained active state"
  );

  // 替换与被拒的定义都不能动到别的世代。
  let replaced = player
    .start(strike(), AnimationPlayMode::Once, None)
    .expect("strike 是合法的有限动作");
  let newer = player
    .start(idle(), AnimationPlayMode::Loop, None)
    .expect("idle 是合法的循环");
  assert!(
    outcome(&replaced) == Some(AnimationOutcome::Cancelled)
      && player.current_token() == Some(newer.token()),
    "Replacement affected wrong generation"
  );
  let rejected = player.start(
    AnimationActionDefinition {
      end: None,
      ..strike()
    },
    AnimationPlayMode::Once,
    None,
  );
  assert!(
    rejected
      .err()
      .is_some_and(|error| error.kind() == AnimationErrorKind::Argument),
    "Undefined finite completion accepted"
  );
  assert!(
    player.current_token() == Some(newer.token()),
    "Bad definition cancelled valid playback"
  );
  player.stop(false);
}

// ── C# 53-57：观察者可以在取样回调里换掉当前播放 ──────────────────────────

#[test]
fn reentrant_start_from_the_sample_callback_wins() {
  let player = Rc::new(timeline_player(AnimationPlaybackPolicy::default()));
  let shown = watch(&player);
  let reentered: Rc<Cell<Option<AnimationToken>>> = Rc::new(Cell::new(None));
  {
    // 处理器要能自己退订，但订阅的返回值在闭包之后才拿得到；`Weak` 同理——把
    // 强引用注册进自己的事件表会成环。
    let weak: Weak<AnimationPlaybackController<i32, Timeline>> = Rc::downgrade(&player);
    let subscription: Rc<Cell<Option<EventId>>> = Rc::new(Cell::new(None));
    let handle = Rc::clone(&subscription);
    let reentered = Rc::clone(&reentered);
    let id = player.on_sampled(move |sample: &AnimationSample<i32>| {
      if sample
        .signals
        .iter()
        .any(|signal| signal.track == "main" && signal.name == "HIT")
      {
        if let Some(player) = weak.upgrade() {
          if let Some(id) = handle.take() {
            player.off_sampled(id);
          }
          reentered.set(Some(
            player.start(idle(), AnimationPlayMode::Loop, None)?.token(),
          ));
        }
      }
      Ok(())
    });
    subscription.set(Some(id));
  }
  let old = player
    .start(strike(), AnimationPlayMode::Once, None)
    .expect("strike 是合法的有限动作");
  player.advance(0.3).expect("advance 接受有限的非负秒数");
  assert!(
    task_cancelled(&old) && player.current_token() == reentered.get() && shown.drawing() == 0,
    "Old evaluation submitted after reentrant playback"
  );
}

// ── C# 59-65：推进预算是硬的 ──────────────────────────────────────────────

#[test]
fn catch_up_budget_is_bounded() {
  let bounded = AnimationPlaybackController::new(
    Timeline::new(),
    AnimationPlaybackPolicy {
      max_steps_per_advance: 2,
      max_time_debt_seconds: 1.0,
      ..AnimationPlaybackPolicy::default()
    },
    10.0,
  )
  .expect("这份策略是合法的");
  let last = watch(&bounded);
  let finite = bounded
    .start(frames_action("frames", 5), AnimationPlayMode::Once, None)
    .expect("frames 是合法的有限动作");
  bounded.advance(0.8).expect("advance 接受有限的非负秒数");
  assert!(
    last.drawing() == 2 && bounded.needs_tick(),
    "Catch-up budget was not bounded"
  );
  bounded.advance(0.0).expect("残余欠债继续排空");
  assert!(
    last.drawing() == 4 && bounded.awaiting_terminal_draw(),
    "Remaining clock debt dropped an end frame"
  );
  bounded.acknowledge_draw(last.stamp());
  assert!(
    task_result(&finite).is_some_and(|task| task.is_ok()),
    "Bounded finite action never finished"
  );

  let overdue = bounded
    .start(endless("loop"), AnimationPlayMode::Loop, None)
    .expect("循环不需要终点规则");
  // C# 把这里的运行期异常吞进 `Fault` 只走事件；本 crate 同时回给调用方（见
  // `advance` 的注释）。状态与事件序列不变，所以断言分两步：返回值报错，账也记在句柄上。
  assert!(
    bounded.advance(2.0).is_err(),
    "Clock overload should be reported to the caller"
  );
  assert!(
    outcome(&overdue) == Some(AnimationOutcome::Failed)
      && bounded.state() == AnimationPlaybackState::Failed,
    "Clock overload fabricated normal completion"
  );
  assert!(
    bounded
      .advance(f64::NAN)
      .is_err_and(|error| error.kind() == AnimationErrorKind::Argument),
    "Invalid delta accepted"
  );
}

// ── C# 66-67：渲染器报错要沿绘制提交冒上来 ────────────────────────────────

#[test]
fn renderer_failure_reaches_the_operation() {
  let broken = timeline_player(AnimationPlaybackPolicy::default());
  broken.on_frame_ready(|_: &AnimationFrame<i32>| {
    Err(AnimationError::state("simulated renderer failure"))
  });
  let failed = broken
    .start(strike(), AnimationPlayMode::Once, None)
    .expect("渲染器报错由句柄报告，不由 Start 的返回值");
  assert!(
    task_result(&failed)
      .is_some_and(|task| task.is_err_and(|error| error.kind() != AnimationErrorKind::Cancelled))
      && outcome(&failed) == Some(AnimationOutcome::Failed),
    "Renderer failure lost operation result"
  );
}

// ── C# 68-70：够不着的终点必须判失败 ──────────────────────────────────────

#[test]
fn unreachable_finite_end_fails_instead_of_running_forever() {
  let missing_end = AnimationPlaybackController::new(
    Timeline::new(),
    AnimationPlaybackPolicy {
      max_finite_frames: 4,
      ..AnimationPlaybackPolicy::default()
    },
    10.0,
  )
  .expect("这份策略是合法的");
  let never = missing_end
    .start(
      AnimationActionDefinition {
        name: "strike".to_string(),
        end: Some(AnimationEnd {
          kind: AnimationEndKind::Signal,
          track: "main".to_string(),
          signal: Some("never".to_string()),
          frames: 0,
        }),
        markers: Vec::new(),
        ..strike()
      },
      AnimationPlayMode::Once,
      None,
    )
    .expect("定义本身是合法的");
  assert!(
    missing_end.advance(1.0).is_err(),
    "Budget breach should be reported to the caller"
  );
  assert!(
    outcome(&never) == Some(AnimationOutcome::Failed),
    "Unreachable finite end ran forever or became success"
  );
}

// ── C# 71-79：同一帧里的重复信号 ──────────────────────────────────────────

#[test]
fn same_frame_milestones_keep_source_order() {
  let fps = OrderedSignals.frames_per_second();
  let ordered =
    AnimationPlaybackController::new(OrderedSignals, AnimationPlaybackPolicy::default(), fps)
      .expect("24 fps 和默认策略是合法的");
  let shown = watch(&ordered);
  let notices = collect_milestones(|handler| ordered.on_milestone_reached(move |m| handler(m)));
  let operation = ordered
    .start(
      AnimationActionDefinition {
        name: "ordered".to_string(),
        clip: None,
        end: Some(AnimationEnd {
          kind: AnimationEndKind::Frames,
          track: String::new(),
          signal: None,
          frames: 1,
        }),
        markers: vec![
          AnimationMarker {
            name: "first".to_string(),
            track: "main".to_string(),
            signal: "A".to_string(),
          },
          AnimationMarker {
            name: "second".to_string(),
            track: "main".to_string(),
            signal: "B".to_string(),
          },
        ],
        frames_per_second: None,
      },
      AnimationPlayMode::Once,
      None,
    )
    .expect("定义是合法的");
  let mut first_occurrence = Box::pin(
    operation
      .wait_for_milestone("first")
      .expect("first 在定义里"),
  );
  assert!(
    poll_pending(first_occurrence.as_mut()) && notices.borrow().is_empty(),
    "Repeated signals escaped the drawing barrier"
  );
  ordered.acknowledge_draw(shown.stamp());
  let observed: Vec<(String, i64)> = notices
    .borrow()
    .iter()
    .map(|milestone| (milestone.name.clone(), milestone.occurrence))
    .collect();
  let first = poll_value(first_occurrence.as_mut())
    .expect("first 已经定下")
    .expect("first 是被等到了，不是被取消");
  assert!(
    observed
      == vec![
        ("second".to_string(), 1),
        ("first".to_string(), 1),
        ("first".to_string(), 2),
      ]
      && first.occurrence == 1,
    "Same-frame milestones lost source order, duplicates or first-occurrence semantics"
  );
}

// C# 81-93 的 `AnimationRenderConnection` 段落**故意没搬**：`GafRenderer::Submit`
// 将来要 `&mut self`，`IAnimationRenderer` 在 Rust 侧长什么样由它决定；在这里先钉死
// 只会钉出一个后来要改的 trait。这块随渲染节点一起落到任务 #47。
