//! GAF 侧的播放外观：把资产解释成动作定义，再交给引擎无关的控制器。
//!
//! 对应 C# 的 `GafActionCatalog.cs` / `GafTimelineAdapter.cs` / `GafPlaybackController.cs`
//! / `GafPlaybackContracts.cs`。这一层仍然不碰 gdext——它只把 [`GafRuntime`] 的绘制
//! 列表包装成一帧数据，渲染器在别的 crate 里。
//!
//! 两个刻意的选择：
//!
//! - **一律用 [`GafCompatibility::Corrected`]**。C# 的 `GafTimelineAdapter` 写死了它：
//!   新动作是新的播放生命周期，不该继承上一段动作遗留的停止子调度。
//! - **回调里要回控播放器时用 `Weak`**。C# 的 `GafPlaybackController` 把 `this` 捕获进
//!   自己的事件里，天然成环、靠 `-=` 拆；Rust 里同样的写法会泄漏，所以这里把播放器
//!   放进 `Rc`，转发回调只拿 `Weak`。`PlaybackArchitectureChecks` 的 `Reenter` 正是
//!   这种回调——事件处理里再调 [`GafPlaybackController::play`]，换掉当前这次播放。

use std::collections::{BTreeMap, BTreeSet};
use std::future::Future;
use std::rc::{Rc, Weak};

use crate::animation::{
  AnimationActionDefinition, AnimationDrawReceipt, AnimationEnd, AnimationEndKind, AnimationError,
  AnimationFrame, AnimationFrameStamp, AnimationInvalidation, AnimationMarker, AnimationMilestone,
  AnimationOperation, AnimationOutcome, AnimationPlayMode, AnimationPlaybackController,
  AnimationPlaybackPolicy, AnimationPlaybackState, AnimationRequest, AnimationSample,
  AnimationSignal, AnimationTimeline, AnimationToken, Cancellation, Event, EventId, FallibleEvent,
};
use crate::compat::GafCompatibility;
use crate::display::GafDisplayContent;
use crate::error::{GafError, GafResult};
use crate::model::{
  GafAction, GafActionKind, GafFrame, GafModel, GafObject, GafObjectKind, GafSequence, GafTimeline,
};
use crate::runtime::{GafFrameEvent, GafInstanceId, GafRuntime};

mod compatibility;
pub use compatibility::GafCompatibilityAdjustment;

/// 动作靠什么判定"播完了"。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GafCompletionKind {
  /// 时间轴会派发一个 `<动作>_END` 事件。
  Event,
  /// 子时间轴自己停住，且没有 goto/play 之类的环。
  Stopped,
  /// 资产没有给出判据，交由调用方决定。
  External,
}

/// 资产生成出来的一个动作。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GafActionCapability {
  /// 动作名，等于根时间轴上的序列名。
  pub name: String,
  /// 承载这个动作的子对象 ID。
  controllers: GafControllerGroup,
  /// 完成判据。
  pub completion: GafCompletionKind,
  /// `Event` 判据下的事件名。
  pub event: Option<String>,
}

/// A nonempty set of statically proven synchronous instances of one controller movie.
#[derive(Clone, Debug, PartialEq, Eq)]
struct GafControllerGroup {
  primary: u32,
  replicas: Vec<u32>,
}

impl GafActionCapability {
  pub fn primary_controller(&self) -> u32 {
    self.controllers.primary
  }

  pub fn controllers(&self) -> impl Iterator<Item = u32> + '_ {
    std::iter::once(self.controllers.primary).chain(self.controllers.replicas.iter().copied())
  }
}

/// 资产派生的动作能力表。
///
/// Follow the root sequence's authored active child. A matching child name is
/// evidence when unique; otherwise a single active timeline is still an
/// unambiguous binding. Nested names do not override the root label or its
/// sourced completion event. Ambiguous children remain unsupported.
#[derive(Clone, Debug)]
pub struct GafActionCatalog {
  /// 全部动作，顺序与根时间轴的序列顺序一致。
  pub actions: Vec<GafActionCapability>,
}

impl GafActionCatalog {
  /// 从资产派生动作表。
  pub fn new(model: &GafModel, linkage: &str) -> GafResult<Self> {
    let root = model.by_name(linkage)?;
    let mut actions = Vec::new();
    for (name, sequence) in &root.sequences {
      if sequence.start == sequence.end {
        continue;
      }
      let candidates = sequence_controller_candidates(root, *sequence, name)?;
      let in_window = candidates
        .in_window
        .iter()
        .map(|object| controller_candidate(model, object))
        .collect::<Vec<_>>();
      let at_start = candidates
        .at_start
        .iter()
        .map(|object| controller_candidate(model, object))
        .collect::<Vec<_>>();
      let activated_after_start = candidates
        .activated_after_start
        .iter()
        .map(|object| controller_candidate(model, object))
        .collect::<Vec<_>>();
      let controllers = select_controller(name, &in_window, &at_start, &activated_after_start)
        .map(|controller| GafControllerGroup {
          primary: controller.id,
          replicas: Vec::new(),
        })
        .or_else(|| synchronized_controllers(model, root, *sequence, &candidates));
      let Some(controllers) = controllers else {
        continue;
      };
      let Some(controller) = root.objects.get(&controllers.primary) else {
        continue;
      };
      // 承载时间轴自己的帧表，不是根时间轴的。
      let Some(timeline) = model.timelines().get(&controller.reference) else {
        continue;
      };
      let controller_actions: Vec<&GafAction> = timeline
        .frames
        .iter()
        .flat_map(|frame| frame.actions.iter())
        .collect();
      // The asset's final dispatch is the completion boundary when its signal
      // names an end. This covers both pet MAGIC_END and ball EBALL_END without
      // deriving a signal name from the action name. Earlier hit/focus dispatches
      // remain milestones; tracks without a terminal dispatch still need a stop.
      let completion_event = terminal_dispatch(timeline);
      // 只有不带 goto/play 环的时间轴，"自己停住"才是本地可判定的完成边界。
      let stops_only = controller_actions
        .iter()
        .any(|action| action.kind == GafActionKind::Stop)
        && !controller_actions.iter().any(|action| {
          matches!(
            action.kind,
            GafActionKind::GotoPlay | GafActionKind::GotoStop | GafActionKind::Play
          )
        });
      let (completion, event) = if let Some(event) = completion_event {
        (GafCompletionKind::Event, Some(event))
      } else if stops_only {
        (GafCompletionKind::Stopped, None)
      } else {
        (GafCompletionKind::External, None)
      };
      actions.push(GafActionCapability {
        name: name.clone(),
        controllers,
        completion,
        event,
      });
    }
    Ok(Self { actions })
  }

  /// 取一个动作，取不到就失败。
  pub fn require(&self, action: &str) -> GafResult<&GafActionCapability> {
    self
      .actions
      .iter()
      .find(|capability| capability.name == action)
      .ok_or_else(|| GafError::invalid("Action has no verified controller."))
  }

  /// 这一拍里动作是否已经完成。
  pub fn completed(action: &GafActionCapability, runtime: &GafRuntime) -> bool {
    action.controllers().all(|object| {
      let Some(controller) = runtime.child(runtime.root(), object) else {
        return false;
      };
      match action.completion {
        GafCompletionKind::Event => {
          let Some(path) = runtime.path(controller) else {
            return false;
          };
          runtime
            .events()
            .iter()
            .any(|event| event.path == path && Some(event.name.as_str()) == action.event.as_deref())
        }
        GafCompletionKind::Stopped => {
          runtime
            .showing_frame(controller)
            .is_some_and(|frame| frame >= 0)
            && runtime.active(controller).unwrap_or(false)
            && !runtime.running(controller).unwrap_or(true)
            && !runtime.scheduled(controller).unwrap_or(true)
        }
        GafCompletionKind::External => false,
      }
    })
  }
}

fn synchronized_controllers(
  model: &GafModel,
  root: &GafTimeline,
  range: GafSequence,
  candidates: &SequenceControllerCandidates<'_>,
) -> Option<GafControllerGroup> {
  let (primary, replicas) = candidates.at_start.split_first()?;
  if replicas.is_empty() || candidates.in_window.len() != candidates.at_start.len() {
    return None;
  }
  if replicas
    .iter()
    .any(|object| object.reference != primary.reference)
  {
    return None;
  }
  let timeline = model.timelines().get(&primary.reference)?;
  if timeline
    .frames
    .iter()
    .flat_map(|frame| &frame.actions)
    .any(|action| {
      !action.scope.is_empty()
        || !matches!(action.kind, GafActionKind::Dispatch | GafActionKind::Stop)
    })
  {
    return None;
  }
  let frames = root
    .frames
    .get(usize::try_from(range.start).ok()?..usize::try_from(range.end).ok()?)?;
  for frame in frames {
    if !frame.actions.is_empty() {
      return None;
    }
    let alpha = frame
      .states
      .iter()
      .find(|s| s.object == primary.id)
      .map(|s| s.alpha);
    if replicas.iter().any(|object| {
      frame
        .states
        .iter()
        .find(|s| s.object == object.id)
        .map(|s| s.alpha)
        != alpha
    }) {
      return None;
    }
  }
  Some(GafControllerGroup {
    primary: primary.id,
    replicas: replicas.iter().map(|o| o.id).collect(),
  })
}

/// The identity-preserving controller windows for one root sequence.
struct SequenceControllerCandidates<'a> {
  in_window: Vec<&'a GafObject>,
  at_start: Vec<&'a GafObject>,
  activated_after_start: Vec<&'a GafObject>,
}

/// Resolve timeline objects observed in this root sequence's half-open frame window.
///
/// GAF stores expanded frame snapshots. `at_start` preserves the historical binding rule,
/// including an active controller inherited from the preceding range. The later-activation
/// list is used only if no positive-alpha controller exists at the sequence start.
fn sequence_controller_candidates<'a>(
  root: &'a GafTimeline,
  sequence: GafSequence,
  name: &str,
) -> GafResult<SequenceControllerCandidates<'a>> {
  let start = usize::try_from(sequence.start)
    .map_err(|_| GafError::invalid(format!("Sequence {name} has a negative start.")))?;
  let end = usize::try_from(sequence.end)
    .map_err(|_| GafError::invalid(format!("Sequence {name} has a negative end.")))?;
  let frames = root.frames.get(start..end).ok_or_else(|| {
    GafError::invalid(format!(
      "Sequence {name} frame range is outside the timeline."
    ))
  })?;

  let mut in_window = BTreeMap::<u32, &GafObject>::new();
  let mut at_start = BTreeMap::<u32, &GafObject>::new();
  let mut activated_after_start = BTreeMap::<u32, &GafObject>::new();
  for (offset, frame) in frames.iter().enumerate() {
    let absolute_frame = start.saturating_add(offset);
    let previous_frame = absolute_frame
      .checked_sub(1)
      .and_then(|index| root.frames.get(index));
    for state in frame.states.iter().filter(|state| state.alpha > 0.0) {
      let Some(object) = root.objects.get(&state.object) else {
        continue;
      };
      if object.kind != GafObjectKind::Timeline {
        continue;
      }
      in_window.entry(object.id).or_insert(object);
      if offset == 0 {
        at_start.entry(object.id).or_insert(object);
        continue;
      }
      let active_before = previous_frame.is_some_and(|previous| {
        previous
          .states
          .iter()
          .any(|prior| prior.object == state.object && prior.alpha > 0.0)
      });
      if !active_before {
        activated_after_start.entry(object.id).or_insert(object);
      }
    }
  }
  Ok(SequenceControllerCandidates {
    in_window: in_window.into_values().collect(),
    at_start: at_start.into_values().collect(),
    activated_after_start: activated_after_start.into_values().collect(),
  })
}

fn controller_candidate<'a>(
  model: &'a GafModel,
  object: &'a GafObject,
) -> (&'a GafObject, Option<&'a str>) {
  (
    object,
    model
      .timelines()
      .get(&object.reference)
      .and_then(|timeline| timeline.name.as_deref()),
  )
}

/// Prefer a unique matching controller in the sequence window. Preserve start-frame selection
/// when no later exact-name ambiguity exists; delayed fallback is allowed only when the start
/// frame has no active timeline object at all.
fn select_controller<'a>(
  action: &str,
  in_window: &[(&'a GafObject, Option<&'a str>)],
  at_start: &[(&'a GafObject, Option<&'a str>)],
  activated_after_start: &[(&'a GafObject, Option<&'a str>)],
) -> Option<&'a GafObject> {
  let named_in_window: Vec<_> = in_window
    .iter()
    .filter(|(_, timeline_name)| *timeline_name == Some(action))
    .map(|(object, _)| *object)
    .collect();
  if named_in_window.len() > 1 {
    return None;
  }

  let named_at_start: Vec<_> = at_start
    .iter()
    .filter(|(_, timeline_name)| *timeline_name == Some(action))
    .map(|(object, _)| *object)
    .collect();
  if named_at_start.len() > 1 {
    return None;
  }

  match at_start {
    [] => match named_in_window.as_slice() {
      [controller] => Some(*controller),
      [] => match activated_after_start {
        [(controller, _)] => Some(*controller),
        _ => None,
      },
      _ => None,
    },
    _ if named_at_start.len() == 1 => {
      let start_controller = named_at_start.first().copied()?;
      match named_in_window.as_slice() {
        [controller] if controller.id == start_controller.id => Some(start_controller),
        _ => None,
      }
    }
    [start_controller] if named_in_window.is_empty() => Some(start_controller.0),
    _ => None,
  }
}

/// 一段动作的一帧：资产 + 要画的东西 + 这一拍的原始事件。
///
/// 三个字段都是 `Rc`，所以控制器为了同时交给取样回调和渲染器而复制一份时很便宜。
#[derive(Clone, Debug)]
pub struct GafDrawingFrame {
  /// 资产。
  pub model: Rc<GafModel>,
  /// 绘制列表。
  pub content: Rc<GafDisplayContent>,
  /// 这一拍产生的原始事件，诊断用。
  pub events: Rc<Vec<GafFrameEvent>>,
}

/// 交给渲染器的一帧。
#[derive(Clone, Debug)]
pub struct GafRenderFrame {
  /// 帧凭据，绘制回执要原样带回来。
  pub stamp: AnimationFrameStamp,
  /// 资产。
  pub model: Rc<GafModel>,
  /// 绘制列表。
  pub content: Rc<GafDisplayContent>,
}

/// 把 GAF 资产解释成时间轴。
///
/// 显式使用 `Corrected` 的帧定位与实例重置语义。
pub struct GafTimelineAdapter {
  model: Rc<GafModel>,
  runtime: GafRuntime,
  linkage: String,
  /// 构造时的全部实例，按行走顺序——`stopped_tracks` 的顺序照抄这个。
  tracks: Vec<(String, GafInstanceId)>,
  definitions: BTreeMap<String, AnimationActionDefinition>,
  /// A reset prelude registers a later controller once; it is not that movie's loop.
  root_once_sequences: BTreeSet<String>,
  /// Finite-only, proven recovery of a static selector that otherwise resets its movie forever.
  finite_execution: BTreeMap<String, FiniteExecution>,
  active_selector_hold: Option<i32>,
  controller_groups: BTreeMap<String, ControllerTracks>,
  active_action: Option<String>,
  /// `None` means full scan (legacy `start()`); `Some(watched)` checks only the
  /// track(s) needed by the active action's `Stopped` end condition (empty when
  /// the active action does not complete on `Stopped`).
  active_stopped_watch: Option<Vec<(String, GafInstanceId)>>,
  /// Shared empty events buffer to avoid per-frame `Rc<Vec<_>>` allocations.
  empty_events: Rc<Vec<GafFrameEvent>>,
}

enum FiniteExecution {
  HoldSelector(compatibility::SelectorProof),
  Unavailable(GafError),
  AnalysisDeferred(GafError),
}

struct ControllerTracks {
  primary: String,
  replicas: Vec<String>,
  terminal: Option<String>,
}

impl ControllerTracks {
  fn paths(&self) -> impl Iterator<Item = &str> {
    std::iter::once(self.primary.as_str()).chain(self.replicas.iter().map(String::as_str))
  }

  fn canonical_path(&self, path: &str) -> String {
    for replica in &self.replicas {
      if path == replica {
        return self.primary.clone();
      }
      if let Some(suffix) = path
        .strip_prefix(replica)
        .filter(|suffix| suffix.starts_with('/'))
      {
        return format!("{}{suffix}", self.primary);
      }
    }
    path.to_string()
  }
}

impl GafTimelineAdapter {
  /// 用一份资产和链接名建时间轴。
  pub fn new(model: Rc<GafModel>, linkage: &str) -> GafResult<Self> {
    let fps = model.fps() as f64;
    let runtime = GafRuntime::new(Rc::clone(&model), linkage, GafCompatibility::Corrected)?;
    let tracks: Vec<(String, GafInstanceId)> = runtime
      .instances()
      .map(|(id, path)| (path.to_string(), id))
      .collect();

    let mut definitions = BTreeMap::new();
    let mut root_once_sequences = BTreeSet::new();
    let mut finite_execution = BTreeMap::new();
    let mut controller_groups = BTreeMap::new();
    for capability in GafActionCatalog::new(&model, linkage)?.actions {
      match compatibility::finite_selector_hold(&model, linkage, &capability) {
        Ok(Some(proof)) => {
          finite_execution.insert(
            capability.name.clone(),
            FiniteExecution::HoldSelector(proof),
          );
        }
        Ok(None) => {}
        Err(error) => {
          let state = match error.kind() {
            crate::error::GafErrorKind::ControlAnalysisBudget { .. } => {
              FiniteExecution::AnalysisDeferred(error)
            }
            crate::error::GafErrorKind::InvalidData => FiniteExecution::Unavailable(error),
          };
          finite_execution.insert(capability.name.clone(), state);
        }
      }
      if has_controller_prelude(model.by_name(linkage)?, &capability)? {
        root_once_sequences.insert(capability.name.clone());
      }
      let Some(instance) = runtime.child(runtime.root(), capability.primary_controller()) else {
        return Err(GafError::invalid(
          "Action controller is missing from the instance tree.",
        ));
      };
      let path = instance_path(&runtime, instance)?;
      let replicas = capability
        .controllers()
        .skip(1)
        .map(|object| {
          let instance = runtime.child(runtime.root(), object).ok_or_else(|| {
            GafError::invalid(format!("{} replica {object} is missing", capability.name))
          })?;
          instance_path(&runtime, instance)
        })
        .collect::<GafResult<Vec<_>>>()?;
      if !replicas.is_empty() {
        controller_groups.insert(
          capability.name.clone(),
          ControllerTracks {
            primary: path.clone(),
            replicas,
            terminal: capability.event.clone(),
          },
        );
      }
      let end = match capability.completion {
        GafCompletionKind::Event => Some(AnimationEnd {
          kind: AnimationEndKind::Signal,
          track: path,
          signal: capability.event.clone(),
          frames: 0,
        }),
        GafCompletionKind::Stopped => Some(AnimationEnd {
          kind: AnimationEndKind::Stopped,
          track: path,
          signal: None,
          frames: 0,
        }),
        GafCompletionKind::External => None,
      };
      definitions.insert(
        capability.name.clone(),
        definition_of(
          &model,
          &runtime,
          instance,
          &capability.name,
          Some(&capability.name),
          end,
          fps,
        )?,
      );
    }

    // 有些合法资产用扁平的根序列，而不是具名子控制器。帧数终点只对扁平且线性
    // 的序列安全；有嵌套或有分支的片段一律留成显式循环（终点为 `None`）。
    let root = runtime.root();
    let root_timeline = timeline_of(&model, &runtime, root)?;
    let sequences: Vec<(String, i32, i32)> = root_timeline
      .sequences
      .iter()
      .filter(|(_, range)| range.start < range.end)
      .map(|(name, range)| (name.clone(), range.start, range.end))
      .collect();
    let root_frames = root_timeline.frames.as_slice();
    for (name, start, end) in sequences {
      if definitions.contains_key(&name) {
        continue;
      }
      // LINQ 的 `Skip`/`Take` 越界时静默截断，这里照抄那份宽容。
      let offset = usize::try_from(start).unwrap_or(0).min(root_frames.len());
      let count = usize::try_from((end - start).max(0)).unwrap_or(0);
      let frames: Vec<&GafFrame> = root_frames.iter().skip(offset).take(count).collect();
      let actions: Vec<&GafAction> = frames
        .iter()
        .flat_map(|frame| frame.actions.iter())
        .collect();
      let flat = frames.iter().all(|frame| {
        frame.states.iter().all(|state| {
          root_timeline
            .objects
            .get(&state.object)
            .is_none_or(|object| object.kind != GafObjectKind::Timeline)
        })
      });
      let linear = !actions.iter().any(|action| {
        matches!(
          action.kind,
          GafActionKind::GotoPlay | GafActionKind::GotoStop | GafActionKind::Play
        )
      });
      let declared_end = if flat && linear {
        if actions
          .iter()
          .any(|action| action.kind == GafActionKind::Stop)
        {
          Some(AnimationEnd {
            kind: AnimationEndKind::Stopped,
            track: linkage.to_string(),
            signal: None,
            frames: 0,
          })
        } else {
          Some(AnimationEnd {
            kind: AnimationEndKind::Frames,
            track: String::new(),
            signal: None,
            frames: i32::try_from(frames.len()).unwrap_or(i32::MAX),
          })
        }
      } else {
        None
      };
      let mut markers: Vec<AnimationMarker> = Vec::new();
      for action in &actions {
        if action.kind != GafActionKind::Dispatch {
          continue;
        }
        let Some(signal) = action.parameters.first() else {
          continue;
        };
        if markers.iter().any(|marker| marker.name == *signal) {
          continue;
        }
        markers.push(AnimationMarker {
          name: signal.clone(),
          track: linkage.to_string(),
          signal: signal.clone(),
        });
      }
      definitions.insert(
        name.clone(),
        AnimationActionDefinition {
          name: name.clone(),
          clip: Some(name),
          end: declared_end,
          markers,
          frames_per_second: Some(fps),
        },
      );
    }

    let end = terminal_dispatch(root_timeline).map(|signal| AnimationEnd {
      kind: AnimationEndKind::Signal,
      track: linkage.to_string(),
      signal: Some(signal),
      frames: 0,
    });
    // C# 用索引器赋值，同名时后写的赢；`Normal` 既可能是序列名也可能被这里
    // 覆盖，`insert` 保持同样的"最后写赢"。
    definitions.insert(
      "Normal".to_string(),
      definition_of(&model, &runtime, root, "Normal", None, end, fps)?,
    );

    Ok(Self {
      model,
      runtime,
      linkage: linkage.to_string(),
      tracks,
      definitions,
      root_once_sequences,
      finite_execution,
      active_selector_hold: None,
      controller_groups,
      active_action: None,
      active_stopped_watch: None,
      empty_events: Rc::new(Vec::new()),
    })
  }

  /// 把一次请求解析成具体定义。
  pub fn resolve(&self, request: &AnimationRequest) -> GafResult<AnimationActionDefinition> {
    let mut definition = self
      .definitions
      .get(&request.action)
      .cloned()
      .ok_or_else(|| {
        GafError::invalid(format!(
          "Action {:?} has no verified GAF definition.",
          request.action
        ))
      })?;
    if request.mode == AnimationPlayMode::Loop
      && self.controller_groups.contains_key(&request.action)
    {
      // Previously these roots were raw held sequences. A newly proven finite
      // cohort must not restart its parent's authored loop on every child end.
      definition.end = None;
    }
    if let Some(name) = request.stop_at_milestone.as_deref() {
      let marker = definition
        .marker(name)
        .ok_or_else(|| GafError::invalid("Milestone is not defined on this action's track."))?;
      definition.end = Some(AnimationEnd {
        kind: AnimationEndKind::Signal,
        track: marker.track.clone(),
        signal: Some(marker.signal.clone()),
        frames: 0,
      });
    }
    self.require_prepared_definition(&definition, request.mode)?;
    Ok(definition)
  }

  /// Explicitly play one authored controller cycle. This is distinct from
  /// claiming a looping asset supplies a finite completion event.
  pub fn resolve_cycle(&self, action: &str) -> GafResult<AnimationActionDefinition> {
    self.require_prepared_action(action)?;
    let catalog = GafActionCatalog::new(&self.model, &self.linkage)?;
    let capability = catalog.require(action)?;
    let root = self.model.by_name(&self.linkage)?;
    let object = root
      .objects
      .get(&capability.primary_controller())
      .ok_or_else(|| GafError::invalid(format!("{action}: missing cycle controller")))?;
    let timeline = self
      .model
      .timelines()
      .get(&object.reference)
      .ok_or_else(|| GafError::invalid(format!("{action}: missing controller timeline")))?;
    if timeline
      .frames
      .iter()
      .flat_map(|frame| &frame.actions)
      .any(|action| action.kind != GafActionKind::Dispatch)
    {
      return Err(GafError::invalid(format!(
        "{action}: a branching or stopped controller is not a linear cycle"
      )));
    }
    let child_frames = i32::try_from(timeline.frames.len()).map_err(|_| {
      GafError::invalid(format!(
        "{action}: cycle frame count exceeds the playback range"
      ))
    })?;
    if child_frames == 0 {
      return Err(GafError::invalid(format!(
        "{action}: empty cycle controller"
      )));
    }
    let range = root
      .sequences
      .get(action)
      .ok_or_else(|| GafError::invalid(format!("{action}: missing cycle selector window")))?;
    let start = usize::try_from(range.start)
      .map_err(|error| GafError::invalid(format!("{action} cycle start: {error}")))?;
    let end = usize::try_from(range.end)
      .map_err(|error| GafError::invalid(format!("{action} cycle end: {error}")))?;
    let activation = root
      .frames
      .get(start..end)
      .and_then(|frames| {
        frames.iter().position(|frame| {
          frame
            .states
            .iter()
            .any(|state| state.object == capability.primary_controller() && state.alpha > 0.0)
        })
      })
      .ok_or_else(|| GafError::invalid(format!("{action}: cycle controller never activates")))?;
    let activation = i32::try_from(activation)
      .map_err(|error| GafError::invalid(format!("{action} cycle activation: {error}")))?;
    let frames = child_frames
      .checked_add(activation)
      .ok_or_else(|| GafError::invalid(format!("{action}: cycle duration overflow")))?;
    let mut definition = self
      .definitions
      .get(action)
      .cloned()
      .ok_or_else(|| GafError::invalid(format!("{action}: missing cycle definition")))?;
    definition.end = Some(AnimationEnd {
      kind: AnimationEndKind::Frames,
      track: String::new(),
      signal: None,
      frames,
    });
    Ok(definition)
  }

  /// 定义表，供检视用。
  pub fn definitions(&self) -> &BTreeMap<String, AnimationActionDefinition> {
    &self.definitions
  }

  /// Prepared compatibility decisions; callers can report them with their asset identity.
  pub fn compatibility_adjustments(&self) -> Vec<GafCompatibilityAdjustment> {
    self
      .finite_execution
      .iter()
      .map(|(action, state)| match state {
        FiniteExecution::HoldSelector(proof) => GafCompatibilityAdjustment::HoldFiniteSelector {
          action: action.clone(),
          frame: proof.frame,
        },
        FiniteExecution::Unavailable(error) => GafCompatibilityAdjustment::UnavailableAction {
          action: action.clone(),
          error: error.clone(),
        },
        FiniteExecution::AnalysisDeferred(error) => GafCompatibilityAdjustment::AnalysisDeferred {
          action: action.clone(),
          error: error.clone(),
        },
      })
      .collect()
  }

  fn require_prepared_action(&self, action: &str) -> GafResult<()> {
    match self.finite_execution.get(action) {
      Some(FiniteExecution::Unavailable(error)) => Err(error.clone()),
      _ => Ok(()),
    }
  }

  fn require_prepared_definition(
    &self,
    definition: &AnimationActionDefinition,
    mode: AnimationPlayMode,
  ) -> GafResult<()> {
    // Preparation validated the declared complete action. Its late error must
    // not preempt a valid earlier milestone or another external hold contract.
    if mode == AnimationPlayMode::Once
      && self
        .definitions
        .get(&definition.name)
        .is_some_and(|authored| authored.end == definition.end)
    {
      self.require_prepared_action(&definition.name)?;
    }
    Ok(())
  }

  /// Count authored dispatches on the selected marker's actual controller.
  /// Branching/replaying tracks have no finite certified cardinality.
  pub fn authored_milestone_count(&self, action: &str, milestone: &str) -> GafResult<Option<u32>> {
    let definition = self
      .definitions
      .get(action)
      .ok_or_else(|| GafError::invalid(format!("Unknown action {action}.")))?;
    let Some(marker) = definition.marker(milestone) else {
      return Ok(Some(0));
    };
    let (_, instance) = self
      .tracks
      .iter()
      .find(|(path, _)| path == &marker.track)
      .ok_or_else(|| GafError::invalid(format!("Missing marker controller {}.", marker.track)))?;
    let timeline = timeline_of(&self.model, &self.runtime, *instance)?;
    let range = definition
      .clip
      .as_ref()
      .and_then(|name| timeline.sequences.get(name));
    let (start, end) = match range {
      Some(range) => (
        usize::try_from(range.start)
          .map_err(|error| GafError::invalid(format!("{action} start {}: {error}", range.start)))?,
        usize::try_from(range.end)
          .map_err(|error| GafError::invalid(format!("{action} end {}: {error}", range.end)))?,
      ),
      None => (0, timeline.frames.len()),
    };
    let frames = timeline.frames.get(start..end).ok_or_else(|| {
      GafError::invalid(format!(
        "{action} range {start}..{end} outside controller {} frames",
        timeline.frames.len()
      ))
    })?;
    if frames
      .iter()
      .flat_map(|frame| &frame.actions)
      .any(|action| {
        matches!(
          action.kind,
          GafActionKind::GotoPlay | GafActionKind::GotoStop | GafActionKind::Play
        )
      })
    {
      return Ok(None);
    }
    let count = frames
      .iter()
      .flat_map(|frame| &frame.actions)
      .filter(|action| {
        action.kind == GafActionKind::Dispatch
          && action
            .parameters
            .first()
            .is_some_and(|name| name == &marker.signal)
      })
      .count();
    let replicas = self
      .controller_groups
      .get(action)
      .map_or(1, |group| group.replicas.len() + 1);
    let count = count
      .checked_mul(replicas)
      .ok_or_else(|| GafError::invalid(format!("{action}/{milestone}: replica count overflow")))?;
    u32::try_from(count)
      .map(Some)
      .map_err(|error| GafError::invalid(format!("{action}/{milestone} count: {error}")))
  }

  /// 底层运行时，供诊断与 [`GafActionCatalog::completed`] 使用。
  pub fn runtime(&self) -> &GafRuntime {
    &self.runtime
  }

  /// 链接名。
  pub fn linkage(&self) -> &str {
    &self.linkage
  }
}

/// Only a contiguous, later-activated controller certifies a one-time root prelude.
/// Flat sequences, root branches and intentional controller gaps retain their playback.
fn has_controller_prelude(root: &GafTimeline, action: &GafActionCapability) -> GafResult<bool> {
  let range = root
    .sequences
    .get(&action.name)
    .ok_or_else(|| GafError::invalid(format!("Missing controller sequence {}.", action.name)))?;
  let start = usize::try_from(range.start)
    .map_err(|error| GafError::invalid(format!("{} sequence start: {error}", action.name)))?;
  let end = usize::try_from(range.end)
    .map_err(|error| GafError::invalid(format!("{} sequence end: {error}", action.name)))?;
  let frames = root.frames.get(start..end).ok_or_else(|| {
    GafError::invalid(format!(
      "{} controller sequence is outside its root.",
      action.name
    ))
  })?;
  let active = |frame: &GafFrame| {
    frame
      .states
      .iter()
      .any(|state| state.object == action.primary_controller() && state.alpha > 0.0)
  };
  let Some(activation) = frames.iter().position(active) else {
    return Ok(false);
  };
  Ok(
    activation > 0
      && frames.iter().skip(activation).all(active)
      && frames
        .iter()
        .flat_map(|frame| &frame.actions)
        .all(|action| {
          !matches!(
            action.kind,
            GafActionKind::GotoPlay | GafActionKind::GotoStop | GafActionKind::Play
          )
        }),
  )
}

/// 实例路径。
fn instance_path(runtime: &GafRuntime, instance: GafInstanceId) -> GafResult<String> {
  runtime
    .path(instance)
    .map(str::to_string)
    .ok_or_else(|| GafError::invalid("Instance path is missing."))
}

/// 实例指向的时间轴。
fn timeline_of<'a>(
  model: &'a GafModel,
  runtime: &GafRuntime,
  instance: GafInstanceId,
) -> GafResult<&'a GafTimeline> {
  let definition = runtime
    .definition_of(instance)
    .ok_or_else(|| GafError::invalid("Instance has no timeline definition."))?;
  model
    .timelines()
    .get(&definition)
    .ok_or_else(|| GafError::invalid("Instance timeline definition is missing."))
}

/// The last dispatch can close a finite track only when it declares an end.
/// Read the actual frame order so earlier hit/focus signals cannot be mistaken for it.
fn terminal_dispatch(timeline: &GafTimeline) -> Option<String> {
  timeline
    .frames
    .iter()
    .rev()
    .flat_map(|frame| frame.actions.iter().rev())
    .find_map(|action| {
      if action.kind == GafActionKind::Dispatch {
        action.parameters.first().filter(|name| !name.is_empty())
      } else {
        None
      }
    })
    .filter(|name| name.ends_with("_END"))
    .cloned()
}

/// 一个实例自己帧表里派发出的信号名，去重保序、丢掉空名。
fn timeline_events(
  model: &GafModel,
  runtime: &GafRuntime,
  instance: GafInstanceId,
) -> GafResult<Vec<String>> {
  let timeline = timeline_of(model, runtime, instance)?;
  let mut names = Vec::new();
  for action in timeline
    .frames
    .iter()
    .flat_map(|frame| frame.actions.iter())
  {
    if action.kind != GafActionKind::Dispatch {
      continue;
    }
    let Some(name) = action.parameters.first() else {
      continue;
    };
    if name.is_empty() || names.iter().any(|seen| seen == name) {
      continue;
    }
    names.push(name.clone());
  }
  Ok(names)
}

/// C# 里的 `Definition(...)` 局部函数：把实例上的信号做成里程碑。
fn definition_of(
  model: &GafModel,
  runtime: &GafRuntime,
  instance: GafInstanceId,
  name: &str,
  clip: Option<&str>,
  end: Option<AnimationEnd>,
  fps: f64,
) -> GafResult<AnimationActionDefinition> {
  let track = instance_path(runtime, instance)?;
  let markers = timeline_events(model, runtime, instance)?
    .into_iter()
    .map(|signal| AnimationMarker {
      name: signal.clone(),
      track: track.clone(),
      signal,
    })
    .collect();
  Ok(AnimationActionDefinition {
    name: name.to_string(),
    clip: clip.map(str::to_string),
    end,
    markers,
    frames_per_second: Some(fps),
  })
}

impl AnimationTimeline<GafDrawingFrame> for GafTimelineAdapter {
  fn frames_per_second(&self) -> f64 {
    self.runtime.model().fps() as f64
  }

  fn start(&mut self, clip: Option<&str>) -> Result<(), AnimationError> {
    self.active_selector_hold = None;
    self.active_action = clip.map(String::from);
    self.active_stopped_watch = None;
    self.runtime.play(clip).map_err(AnimationError::from)?;
    if clip.is_some_and(|name| self.root_once_sequences.contains(name)) {
      // Keep the authored reset/registration frames on first entry. Holding the
      // final parent frame then leaves its child movie scheduled continuously;
      // completion still requires that child's real, drawn terminal event.
      self.runtime.set_looped(self.runtime.root(), false, false);
    }
    Ok(())
  }

  fn start_action(
    &mut self,
    definition: &AnimationActionDefinition,
    mode: AnimationPlayMode,
  ) -> Result<(), AnimationError> {
    self
      .require_prepared_definition(definition, mode)
      .map_err(AnimationError::from)?;
    self.start(definition.clip.as_deref())?;
    let watched = match definition.end.as_ref() {
      Some(end) if end.kind == AnimationEndKind::Stopped => {
        let group = self
          .active_action
          .as_ref()
          .and_then(|action| self.controller_groups.get(action));
        self
          .tracks
          .iter()
          .filter(|(path, _)| {
            *path == end.track || group.is_some_and(|g| g.paths().any(|p| p == path))
          })
          .cloned()
          .collect()
      }
      _ => Vec::new(),
    };
    self.active_stopped_watch = Some(watched);
    if mode == AnimationPlayMode::Once {
      self.active_selector_hold = match self.finite_execution.get(&definition.name) {
        Some(FiniteExecution::HoldSelector(proof))
          if self
            .definitions
            .get(&definition.name)
            .is_some_and(|authored| proof.applies_to(definition, authored)) =>
        {
          Some(proof.frame)
        }
        _ => None,
      };
    }
    Ok(())
  }

  fn step(&mut self) -> Result<AnimationSample<GafDrawingFrame>, AnimationError> {
    self.runtime.tick()?;
    if self.active_selector_hold == self.runtime.showing_frame(self.runtime.root())
      && self.active_selector_hold.is_some()
    {
      self.runtime.hold_realized_frame(self.runtime.root())?;
    }
    let raw_events = self.runtime.events();
    let events = if raw_events.is_empty() {
      Rc::clone(&self.empty_events)
    } else {
      Rc::new(raw_events.to_vec())
    };
    let content = Rc::new(self.runtime.display_content()?);
    let group = self
      .active_action
      .as_ref()
      .and_then(|action| self.controller_groups.get(action));
    let signals = if events.is_empty() {
      Vec::new()
    } else {
      let terminal_ready = group.is_none_or(|group| {
        group.terminal.as_ref().is_none_or(|name| {
          group.paths().all(|path| {
            events
              .iter()
              .any(|event| event.path == path && event.name == *name)
          })
        })
      });
      events
        .iter()
        .filter(|event| {
          group.is_none_or(|group| {
            terminal_ready
              || group.terminal.as_deref() != Some(event.name.as_str())
              || !group.paths().any(|path| path == event.path)
          })
        })
        .map(|event| AnimationSignal {
          track: group.map_or_else(
            || event.path.clone(),
            |group| group.canonical_path(&event.path),
          ),
          frame: event.frame,
          name: event.name.clone(),
        })
        .collect()
    };
    // C# 的 `_tracks` 是构造期快照，所以只有那时存在的实例会被报成停机；
    // 播放中途新建出来的实例不在此列。通过 `start_action` 启动时只检查当前
    // 动作终点关心的轨道，避免每帧遍历最多 8193 个实例。
    let candidates: &[(String, GafInstanceId)] = match &self.active_stopped_watch {
      Some(watched) => watched.as_slice(),
      None => self.tracks.as_slice(),
    };
    let mut stopped_tracks: Vec<String> = if candidates.is_empty() {
      Vec::new()
    } else {
      candidates
        .iter()
        .filter(|(_, id)| {
          self.runtime.active(*id).unwrap_or(false)
            && self
              .runtime
              .showing_frame(*id)
              .is_some_and(|frame| frame >= 0)
            && !self.runtime.running(*id).unwrap_or(true)
            && !self.runtime.scheduled(*id).unwrap_or(true)
        })
        .map(|(path, _)| path.clone())
        .collect()
    };
    if let Some(group) = group {
      if !stopped_tracks.is_empty()
        && !group
          .paths()
          .all(|path| stopped_tracks.iter().any(|stopped| stopped == path))
      {
        stopped_tracks.retain(|path| path != &group.primary);
      }
    }
    Ok(AnimationSample {
      revision: self.runtime.revision(),
      drawing: GafDrawingFrame {
        model: Rc::clone(&self.model),
        content,
        events,
      },
      signals,
      stopped_tracks,
    })
  }

  fn stop(&mut self) {
    self.runtime.stop();
  }
}

/// 播放器向外发的事件表。
///
/// 单独一个 `Rc` 是为了让播放器注册的转发回调能持有它——那些回调存在播放器自己的
/// 事件表里，直接捕获播放器字段会成环。
struct Outbound {
  frame_ready: FallibleEvent<GafRenderFrame>,
  frame_event: FallibleEvent<GafFrameEvent>,
  milestone_reached: Event<AnimationMilestone>,
  frame_invalidated: Event<AnimationInvalidation>,
  state_changed: Event<()>,
  failed: Event<AnimationError>,
}

impl Outbound {
  fn new() -> Self {
    Self {
      frame_ready: FallibleEvent::new(),
      frame_event: FallibleEvent::new(),
      milestone_reached: Event::new(),
      frame_invalidated: Event::new(),
      state_changed: Event::new(),
      failed: Event::new(),
    }
  }

  fn clear(&self) {
    self.frame_ready.clear();
    self.frame_event.clear();
    self.milestone_reached.clear();
    self.frame_invalidated.clear();
    self.state_changed.clear();
    self.failed.clear();
  }
}

/// GAF 播放外观：把资产喂给通用播放器，再把结果发出去。
pub struct GafPlaybackController {
  /// 放在 `Rc` 后面，为的是让转发回调能拿 `Weak` 而不是强引用。
  player: Rc<AnimationPlaybackController<GafDrawingFrame, GafTimelineAdapter>>,
  out: Rc<Outbound>,
}

impl GafPlaybackController {
  /// 用一份资产建播放器。
  pub fn new(model: Rc<GafModel>, linkage: &str) -> GafResult<Self> {
    let adapter = GafTimelineAdapter::new(Rc::clone(&model), linkage)?;
    let fps = adapter.frames_per_second();
    let out = Rc::new(Outbound::new());
    let player = Rc::new(
      AnimationPlaybackController::new(adapter, AnimationPlaybackPolicy::default(), fps)
        .map_err(|error| GafError::invalid(error.message()))?,
    );

    // 绘制提交：把 GAF 帧拆成渲染器认识的形状。
    {
      let out = Rc::clone(&out);
      let weak = Rc::downgrade(&player);
      player.on_frame_ready(move |frame: &AnimationFrame<GafDrawingFrame>| {
        let token = AnimationToken::new(frame.stamp.player, frame.stamp.playback);
        out.frame_ready.emit_while(
          &GafRenderFrame {
            stamp: frame.stamp,
            model: Rc::clone(&frame.drawing.model),
            content: Rc::clone(&frame.drawing.content),
          },
          || {
            weak
              .upgrade()
              .is_some_and(|player| player.is_receiving(token))
          },
        )
      });
    }
    // 原始事件：诊断用。里程碑另有通道，且要等绘制回执才算数。
    //
    // 每发一条就复核一次"还是不是同一次播放"——回调里可以重入 `start`，
    // 换人之后剩下的原始事件就不该再发出去。
    {
      let out = Rc::clone(&out);
      let weak: Weak<AnimationPlaybackController<GafDrawingFrame, GafTimelineAdapter>> =
        Rc::downgrade(&player);
      player.on_sampled(move |sample: &AnimationSample<GafDrawingFrame>| {
        let Some(token) = weak.upgrade().and_then(|player| player.current_token()) else {
          return Ok(());
        };
        for event in sample.drawing.events.iter() {
          out.frame_event.emit_while(event, || {
            weak
              .upgrade()
              .is_some_and(|player| player.is_receiving(token))
          })?;
          if !weak
            .upgrade()
            .is_some_and(|player| player.is_receiving(token))
          {
            break;
          }
        }
        Ok(())
      });
    }
    {
      let out = Rc::clone(&out);
      let weak = Rc::downgrade(&player);
      player.on_milestone_reached(move |milestone: &AnimationMilestone| {
        out.milestone_reached.emit_while(milestone, || {
          weak
            .upgrade()
            .is_some_and(|player| player.is_receiving(milestone.token))
        });
      });
    }
    {
      let out = Rc::clone(&out);
      player.on_state_changed(move || out.state_changed.emit(&()));
    }
    {
      let out = Rc::clone(&out);
      let weak = Rc::downgrade(&player);
      player.on_failed(move |error: &AnimationError| {
        let token = weak.upgrade().and_then(|player| player.current_token());
        out.failed.emit_while(error, || {
          weak.upgrade().and_then(|player| player.current_token()) == token
        });
      });
    }
    {
      let out = Rc::clone(&out);
      let weak = Rc::downgrade(&player);
      player.on_frame_invalidated(move |invalidation: &AnimationInvalidation| {
        let token = weak.upgrade().and_then(|player| player.current_token());
        out.frame_invalidated.emit_while(invalidation, || {
          weak.upgrade().and_then(|player| player.current_token()) == token
        });
      });
    }

    Ok(Self { player, out })
  }

  /// 底层通用播放器。
  pub fn player(&self) -> &AnimationPlaybackController<GafDrawingFrame, GafTimelineAdapter> {
    &self.player
  }

  /// 当前动作名。
  pub fn current_action(&self) -> String {
    self.player.current_action()
  }

  /// 当前状态。
  pub fn state(&self) -> AnimationPlaybackState {
    self.player.state()
  }

  /// 还需要继续取样。
  pub fn needs_tick(&self) -> bool {
    self.player.needs_tick()
  }

  /// 有待处理的取消。
  pub fn needs_cancellation_pump(&self) -> bool {
    self.player.needs_cancellation_pump()
  }

  /// 有限动作已到终点、正等最后一帧的绘制回执。
  pub fn awaiting_terminal_draw(&self) -> bool {
    self.player.awaiting_terminal_draw()
  }

  /// 取样版本。
  pub fn revision(&self) -> i64 {
    self.player.revision()
  }

  /// 当前播放凭据。
  pub fn current_token(&self) -> Option<AnimationToken> {
    self.player.current_token()
  }

  /// 帧率。
  pub fn frames_per_second(&self) -> f64 {
    self.player.frames_per_second()
  }

  pub fn compatibility_adjustments(&self) -> Vec<GafCompatibilityAdjustment> {
    self
      .player
      .with_timeline(|adapter| adapter.compatibility_adjustments())
  }

  /// 订阅绘制提交。回调返回 `Err` 会让播放进入 `Failed`。
  pub fn on_frame_ready(
    &self,
    handler: impl Fn(&GafRenderFrame) -> Result<(), AnimationError> + 'static,
  ) -> EventId {
    self.out.frame_ready.subscribe(Rc::new(handler))
  }

  /// 退订绘制提交。
  pub fn off_frame_ready(&self, id: EventId) {
    self.out.frame_ready.unsubscribe(id);
  }

  /// 订阅原始帧事件。回调返回 `Err` 会让播放进入 `Failed`。
  pub fn on_frame_event(
    &self,
    handler: impl Fn(&GafFrameEvent) -> Result<(), AnimationError> + 'static,
  ) -> EventId {
    self.out.frame_event.subscribe(Rc::new(handler))
  }

  /// 退订原始帧事件。
  pub fn off_frame_event(&self, id: EventId) {
    self.out.frame_event.unsubscribe(id);
  }

  /// 订阅里程碑到达。
  pub fn on_milestone_reached(&self, handler: impl Fn(&AnimationMilestone) + 'static) -> EventId {
    self.out.milestone_reached.subscribe(Rc::new(handler))
  }

  /// 退订里程碑到达。
  pub fn off_milestone_reached(&self, id: EventId) {
    self.out.milestone_reached.unsubscribe(id);
  }

  /// 订阅画面失效。
  pub fn on_frame_invalidated(
    &self,
    handler: impl Fn(&AnimationInvalidation) + 'static,
  ) -> EventId {
    self.out.frame_invalidated.subscribe(Rc::new(handler))
  }

  /// 退订画面失效。
  pub fn off_frame_invalidated(&self, id: EventId) {
    self.out.frame_invalidated.unsubscribe(id);
  }

  /// 订阅状态变化。
  pub fn on_state_changed(&self, handler: impl Fn() + 'static) -> EventId {
    self
      .out
      .state_changed
      .subscribe(Rc::new(move |_| handler()))
  }

  /// 订阅失败。
  pub fn on_failed(&self, handler: impl Fn(&AnimationError) + 'static) -> EventId {
    self.out.failed.subscribe(Rc::new(handler))
  }

  /// 开始一次播放。
  pub fn start(
    &self,
    request: &AnimationRequest,
    cancellation: Option<&Cancellation>,
  ) -> Result<AnimationOperation, AnimationError> {
    let definition = self
      .player
      .with_timeline(|adapter| adapter.resolve(request))
      .map_err(|error| AnimationError::argument(error.message()))?;
    self.player.start(definition, request.mode, cancellation)
  }

  /// Whether the current linkage exposes this exact action/milestone request.
  pub fn supports(&self, request: &AnimationRequest) -> bool {
    self.player.with_timeline(|adapter| {
      adapter
        .resolve(request)
        .is_ok_and(|definition| definition.validate(request.mode).is_ok())
    })
  }

  pub fn authored_milestone_count(&self, action: &str, milestone: &str) -> GafResult<Option<u32>> {
    self
      .player
      .with_timeline(|adapter| adapter.authored_milestone_count(action, milestone))
  }

  pub fn supports_cycle(&self, action: &str) -> bool {
    self.player.with_timeline(|adapter| {
      adapter
        .resolve_cycle(action)
        .is_ok_and(|definition| definition.validate(AnimationPlayMode::Once).is_ok())
    })
  }

  pub fn start_cycle(&self, action: &str) -> Result<AnimationOperation, AnimationError> {
    let definition = self
      .player
      .with_timeline(|adapter| adapter.resolve_cycle(action))
      .map_err(|error| AnimationError::argument(error.message()))?;
    self.player.start(definition, AnimationPlayMode::Once, None)
  }

  /// Whether a named action has an asset-derived finite completion boundary.
  pub fn supports_finite(&self, action: &str) -> bool {
    self.player.with_timeline(|adapter| {
      adapter
        .resolve(&AnimationRequest::once(action))
        .is_ok_and(|definition| definition.end.is_some())
    })
  }

  /// 循环播一个动作；`None` 用 `"Normal"`。
  ///
  /// C# 在这里会"如果已经结算、且结果是 `Failed` 就重抛"。那次重抛也会被
  /// `Sampled`/`FrameEvent` 回调链上的 `try/catch` 收走，所以这里的返回值要
  /// 由调用方交给回调返回。
  pub fn play(&self, action: Option<&str>) -> Result<(), AnimationError> {
    let operation = self.start(
      &AnimationRequest {
        action: action.unwrap_or("Normal").to_string(),
        mode: AnimationPlayMode::Loop,
        stop_at_milestone: None,
      },
      None,
    )?;
    match operation.peek_result() {
      Some(result) if result.outcome() == AnimationOutcome::Failed => {
        match result.error().cloned() {
          Some(error) => Err(error),
          None => Err(AnimationError::state("Animation failed without a reason.")),
        }
      }
      _ => Ok(()),
    }
  }

  /// 播到某个事件为止。
  pub fn play_async(
    &self,
    action: &str,
    completion_event: &str,
    cancellation: Option<&Cancellation>,
  ) -> Result<impl Future<Output = Result<(), AnimationError>>, AnimationError> {
    let operation = self.start(
      &AnimationRequest {
        action: action.to_string(),
        mode: AnimationPlayMode::Once,
        stop_at_milestone: Some(completion_event.to_string()),
      },
      cancellation,
    )?;
    Ok(operation.as_task())
  }

  /// 单次播放一个动作。
  pub fn play_action_async(
    &self,
    action: &str,
    cancellation: Option<&Cancellation>,
  ) -> Result<impl Future<Output = Result<(), AnimationError>>, AnimationError> {
    let operation = self.start(&AnimationRequest::once(action), cancellation)?;
    Ok(operation.as_task())
  }

  /// 播到某个事件为止（走 `Normal` 时间轴）。
  pub fn play_timeline_async(
    &self,
    completion_event: &str,
    cancellation: Option<&Cancellation>,
  ) -> Result<impl Future<Output = Result<(), AnimationError>>, AnimationError> {
    let operation = self.start(
      &AnimationRequest {
        action: "Normal".to_string(),
        mode: AnimationPlayMode::Once,
        stop_at_milestone: Some(completion_event.to_string()),
      },
      cancellation,
    )?;
    Ok(operation.as_task())
  }

  /// 按真实流逝时间推进。
  pub fn advance(&self, delta: f64) -> Result<(), AnimationError> {
    self.player.advance(delta)
  }

  /// 收到绘制回执。
  pub fn acknowledge_draw(&self, stamp: AnimationFrameStamp) -> bool {
    self.player.acknowledge_draw(stamp)
  }

  /// 收到渲染器的绘制回执。
  pub fn acknowledge_receipt(&self, receipt: AnimationDrawReceipt) -> bool {
    self.player.acknowledge_receipt(receipt)
  }

  /// 把外部线程请求的取消落到属主循环上。
  pub fn poll_cancellation(&self) -> bool {
    self.player.poll_cancellation()
  }

  /// 暂停。
  pub fn pause(&self) {
    self.player.pause();
  }

  /// 继续。
  pub fn resume(&self) {
    self.player.resume();
  }

  /// 停止。
  pub fn stop(&self) {
    self.player.stop(false);
  }

  /// 定格到某一帧，供人工检视。
  ///
  /// 上界 2400 是本地定的：检视是给人看的，不该被资产牵着走无限推进。
  pub fn freeze_for_inspection(&self, frame: i32) -> Result<(), AnimationError> {
    if !(0..=2400).contains(&frame) {
      return Err(AnimationError::argument(
        "Inspection frame is outside the supported range.",
      ));
    }
    let current = self.current_action();
    let action = if current.is_empty() {
      None
    } else {
      Some(current)
    };
    self.play(action.as_deref())?;
    let step = 1.0 / self.frames_per_second();
    for _ in 0..frame {
      self.advance(step)?;
    }
    self.pause();
    Ok(())
  }
}

impl Drop for GafPlaybackController {
  fn drop(&mut self) {
    self.out.clear();
  }
}

#[cfg(test)]
mod action_catalog_tests {
  use super::{select_controller, sequence_controller_candidates};
  use crate::math::Mat3x2;
  use crate::model::{
    GafColor, GafFrame, GafObject, GafObjectKind, GafSequence, GafState, GafTimeline,
  };
  use serde_json::Value;
  use std::collections::BTreeMap;

  fn object(id: u32, reference: u32) -> GafObject {
    GafObject {
      id,
      reference,
      kind: GafObjectKind::Timeline,
      mask: false,
    }
  }

  fn state(object: u32, alpha: f32) -> GafState {
    GafState {
      object,
      depth: 0,
      alpha,
      matrix: Mat3x2::IDENTITY,
      color: GafColor::IDENTITY,
      mask: None,
      filters: Vec::new(),
    }
  }

  fn frame(states: impl IntoIterator<Item = GafState>) -> GafFrame {
    GafFrame::new(states.into_iter().collect(), Vec::new())
  }

  fn root(objects: Vec<GafObject>, frames: Vec<GafFrame>) -> GafTimeline {
    GafTimeline {
      id: 1,
      name: Some("Spirit".to_string()),
      frame_count: i32::try_from(frames.len()).expect("test frame count fits"),
      bounds: Value::Null,
      pivot: Value::Null,
      objects: objects
        .into_iter()
        .map(|object| (object.id, object))
        .collect(),
      names: BTreeMap::new(),
      sequences: BTreeMap::new(),
      frames,
      encoded_frame_extent: 0,
    }
  }

  #[test]
  fn controller_window_keeps_legacy_start_binding_and_only_scans_in_range() {
    let root = root(
      vec![object(187, 2), object(188, 3), object(189, 4)],
      vec![
        frame([state(187, 1.0)]),
        frame([state(187, 1.0), state(188, -1.0)]),
        frame([state(187, 1.0), state(188, 1.0)]),
        frame([state(187, 1.0), state(188, 1.0)]),
        frame([state(189, 1.0)]),
      ],
    );

    let candidates =
      sequence_controller_candidates(&root, GafSequence { start: 1, end: 4 }, "APPEAR")
        .expect("sequence window is valid");

    assert_eq!(ids(&candidates.in_window), vec![187, 188]);
    assert_eq!(ids(&candidates.at_start), vec![187]);
    assert_eq!(ids(&candidates.activated_after_start), vec![188]);
    assert!(!ids(&candidates.in_window).contains(&189));
  }

  #[test]
  fn delayed_controller_is_selected_only_when_no_start_controller_exists() {
    let old_controller = object(187, 2);
    let delayed_controller = object(188, 3);
    let delayed_candidate = (&delayed_controller, Some("APPEAR"));
    let in_window = [(&old_controller, Some("BTS")), delayed_candidate];
    let delayed = [delayed_candidate];

    assert_eq!(
      select_controller("APPEAR", &[delayed_candidate], &[], &delayed).map(|object| object.id),
      Some(188)
    );
    assert!(
            select_controller(
                "APPEAR",
                &in_window,
                &[(&old_controller, Some("BTS"))],
                &delayed,
            )
            .is_none(),
            "a later exact-name controller must not silently replace an unrelated active start controller"
        );
  }

  #[test]
  fn duplicate_same_named_instances_remain_ambiguous() {
    let first = object(188, 3);
    let second = object(189, 3);
    let first_candidate = (&first, Some("APPEAR"));
    let second_candidate = (&second, Some("APPEAR"));

    assert!(select_controller(
      "APPEAR",
      &[first_candidate, second_candidate],
      &[first_candidate],
      &[second_candidate],
    )
    .is_none());
  }

  #[test]
  fn sole_legacy_start_controller_and_sole_delayed_fallback_are_preserved() {
    let start = object(187, 2);
    let delayed = object(188, 3);
    let start_candidate = (&start, Some("BTS"));
    let delayed_candidate = (&delayed, Some("Other"));

    assert_eq!(
      select_controller("BTS", &[start_candidate], &[start_candidate], &[]).map(|object| object.id),
      Some(187)
    );
    assert_eq!(
      select_controller("APPEAR", &[delayed_candidate], &[], &[delayed_candidate])
        .map(|object| object.id),
      Some(188)
    );
  }

  fn ids(candidates: &[&GafObject]) -> Vec<u32> {
    candidates.iter().map(|object| object.id).collect()
  }
}

#[cfg(test)]
mod delayed_controller_runtime_tests {
  use std::{
    cell::RefCell,
    future::Future,
    pin::Pin,
    rc::Rc,
    task::{Context, Poll, Waker},
  };

  use serde_json::{json, Value};

  use crate::{
    animation::{
      AnimationDrawReceipt, AnimationError, AnimationFrameStamp, AnimationInvalidation,
      AnimationPlaybackState,
    },
    model::GafModel,
    GafPlaybackController, GafRenderFrame, RenderConnection, RenderSource, RenderTarget,
  };

  struct Target {
    drawn: crate::animation::Event<AnimationDrawReceipt>,
    last: RefCell<Option<AnimationFrameStamp>>,
    submitted_stamps: RefCell<Vec<AnimationFrameStamp>>,
    paths: RefCell<Vec<Vec<String>>>,
  }

  impl Target {
    fn new() -> Self {
      Self {
        drawn: crate::animation::Event::new(),
        last: RefCell::new(None),
        submitted_stamps: RefCell::new(Vec::new()),
        paths: RefCell::new(Vec::new()),
      }
    }

    fn acknowledge(&self) {
      let stamp = self
        .last
        .borrow()
        .expect("a frame is awaiting its draw receipt");
      self.drawn.emit(&AnimationDrawReceipt { stamp });
    }
  }

  impl RenderTarget<GafRenderFrame> for Target {
    fn on_frame_drawn(
      &self,
      handler: Rc<dyn Fn(&AnimationDrawReceipt)>,
    ) -> crate::animation::EventId {
      self.drawn.subscribe(handler)
    }

    fn off_frame_drawn(&self, id: crate::animation::EventId) {
      self.drawn.unsubscribe(id);
    }

    fn submit(&self, frame: &GafRenderFrame) -> Result<(), AnimationError> {
      *self.last.borrow_mut() = Some(frame.stamp);
      self.submitted_stamps.borrow_mut().push(frame.stamp);
      self.paths.borrow_mut().push(
        frame
          .content
          .flat_draws()
          .expect("flat fixture")
          .iter()
          .map(|draw| draw.path.clone())
          .collect(),
      );
      Ok(())
    }

    fn invalidate(&self, _invalidation: &AnimationInvalidation) {}
  }

  struct Rig {
    source: Rc<GafPlaybackController>,
    target: Rc<Target>,
    runtime_trace: RefCell<Vec<String>>,
    _connection: RenderConnection<GafRenderFrame>,
  }

  impl Rig {
    fn new() -> Self {
      let model = GafModel::from_value(synthetic_delayed_dead_model())
        .expect("load the synthetic typed GAF model");
      let root = model.by_name("Spirit").expect("synthetic Spirit root");
      let sequence = root.sequences.get("DEAD").expect("synthetic DEAD sequence");
      let start = usize::try_from(sequence.start).expect("nonnegative sequence start");
      let prelude = root.frames.get(start).expect("sequence start frame");
      let prelude_states = prelude
        .states
        .iter()
        .map(|state| (state.object, state.alpha))
        .collect::<Vec<_>>();
      assert!(
        prelude
          .states
          .iter()
          .any(|state| state.object == 10 && state.alpha > 0.0),
        "typed sequence start {start} must show root sprite 10; states={prelude_states:?}"
      );
      assert!(
        !prelude
          .states
          .iter()
          .any(|state| state.object == 188 && state.alpha > 0.0),
        "typed sequence start {start} must not yet show DEAD controller 188; states={prelude_states:?}"
      );
      let activation_frame = root
        .frames
        .get(start.saturating_add(1))
        .expect("delayed activation frame");
      assert!(activation_frame
        .states
        .iter()
        .any(|state| state.object == 188 && state.alpha > 0.0));
      let catalog = super::GafActionCatalog::new(&model, "Spirit")
        .expect("build generic delayed-controller action catalog");
      let capability = catalog
        .require("DEAD")
        .expect("select delayed DEAD controller");
      assert_eq!(capability.primary_controller(), 188);
      assert_eq!(capability.event.as_deref(), Some("DEAD_END"));
      let source = Rc::new(
        GafPlaybackController::new(Rc::new(model), "Spirit")
          .expect("construct the synthetic GAF playback controller"),
      );
      let target = Rc::new(Target::new());
      let source_port: Rc<dyn RenderSource<GafRenderFrame>> = source.clone();
      let target_port: Rc<dyn RenderTarget<GafRenderFrame>> = target.clone();
      let connection = RenderConnection::new(source_port, target_port);
      Self {
        source,
        target,
        runtime_trace: RefCell::new(Vec::new()),
        _connection: connection,
      }
    }

    fn runtime_observation(&self) -> String {
      self.source.player.with_timeline(|adapter| {
        let runtime = &adapter.runtime;
        let root = runtime.root();
        let child = runtime.child(root, 188);
        let draw_paths = match runtime.draw_list() {
          Ok(draws) => draws.iter().map(|draw| draw.path.clone()).collect::<Vec<_>>(),
          Err(error) => vec![format!("draw error: {error}")],
        };
        format!(
          "root path={:?} current={:?} showing={:?} active={:?} scheduled={:?}; child={:?}; drawPaths={:?}",
          runtime.path(root),
          runtime.current_frame(root),
          runtime.showing_frame(root),
          runtime.active(root),
          runtime.scheduled(root),
          child.map(|child| (
            runtime.path(child),
            runtime.current_frame(child),
            runtime.showing_frame(child),
            runtime.active(child),
            runtime.scheduled(child),
          )),
          draw_paths,
        )
      })
    }

    fn step(&self) {
      if self.source.state() == AnimationPlaybackState::AwaitingDraw {
        self.target.acknowledge();
      } else {
        self
          .source
          .advance(1.0 / 24.0)
          .expect("advance one valid GAF frame interval");
      }
      self
        .runtime_trace
        .borrow_mut()
        .push(self.runtime_observation());
    }

    fn drive_to_terminal_draw(&self) {
      for _ in 0..128 {
        if self.source.awaiting_terminal_draw() {
          return;
        }
        self.step();
      }
      panic!("synthetic DEAD action did not reach its terminal draw");
    }
  }

  fn poll_once<F: Future>(future: Pin<&mut F>) -> Poll<F::Output> {
    let mut context = Context::from_waker(Waker::noop());
    future.poll(&mut context)
  }

  fn state(object_id: u32, depth: i32, alpha: f32) -> Value {
    json!({
      "objectIdRef": object_id,
      "depth": depth,
      "alpha": alpha,
      "matrix": {"a": 1.0, "b": 0.0, "c": 0.0, "d": 1.0, "tx": 0.0, "ty": 0.0},
    })
  }

  fn timeline(id: u32, linkage: &str, frame_count: u32, tags: Vec<Value>) -> Value {
    json!({
      "id": id,
      "linkageName": linkage,
      "animationFrameCount": frame_count,
      "boundingBox": {"x": 0, "y": 0, "width": 8, "height": 8},
      "pivotPoint": {"x": 0, "y": 0},
      "tags": tags,
    })
  }

  fn synthetic_delayed_dead_model() -> Value {
    let root = timeline(
      1,
      "Spirit",
      3,
      vec![
        json!({
          "tagId": 10,
          "content": [
            {"objectId": 10, "elementAtlasIdRef": 1001, "type": 0},
            {"objectId": 187, "elementAtlasIdRef": 2, "type": 2},
            {"objectId": 188, "elementAtlasIdRef": 3, "type": 2},
          ],
        }),
        json!({
          "tagId": 4,
          "content": [
            {"frame": 1, "state": [state(10, 0, 1.0), state(187, 1, -1.0), state(188, 2, -1.0)]},
            {"frame": 2, "state": [state(10, 0, 1.0), state(187, 1, 0.0), state(188, 2, 1.0)]},
            {"frame": 3, "state": [state(10, 0, 1.0), state(188, 2, 1.0)]},
          ],
        }),
        json!({
          "tagId": 5,
          "content": [
            {"name": "BTS", "objectId": 187},
            {"name": "DEAD", "objectId": 188},
          ],
        }),
        json!({"tagId": 6, "content": [{"id": "DEAD", "start": 1, "end": 3}]}),
      ],
    );
    let bts = timeline(2, "BTS", 1, Vec::new());
    let dead = timeline(
      3,
      "DEAD",
      2,
      vec![
        json!({
          "tagId": 10,
          "content": [{"objectId": 30, "elementAtlasIdRef": 1001, "type": 0}],
        }),
        json!({
          "tagId": 4,
          "content": [
            {"frame": 1, "state": [state(30, 0, 1.0)]},
            {
              "frame": 2,
              "state": [state(30, 0, 1.0)],
              "actions": [{"type": 4, "scope": "DEAD", "params": ["DEAD_END"]}],
            },
          ],
        }),
      ],
    );

    json!({
      "header": {"versionMajor": 4, "scaleValues": [1.0]},
      "tags": [
        {"tagId": 9, "content": {"fps": 24}},
        {
          "tagId": 1,
          "content": {
            "scale": 1.0,
            "atlases": [{"id": 1, "sources": [{"source": "synthetic-dead.png", "csf": 1.0}]}],
            "elements": [{
              "elementAtlasId": 1001,
              "atlasId": 1,
              "scale": 1.0,
              "origin": {"x": 0.0, "y": 0.0},
              "size": {"x": 8.0, "y": 8.0},
              "pivot": {"x": 0.0, "y": 0.0},
            }],
          },
        },
        {"tagId": 13, "content": root},
        {"tagId": 13, "content": bts},
        {"tagId": 13, "content": dead},
      ],
    })
  }

  #[test]
  fn delayed_dead_controller_keeps_root_prelude_and_accepts_one_terminal_dispatch_after_draw() {
    let rig = Rig::new();
    let events = Rc::new(RefCell::new(Vec::<(String, String, i32)>::new()));
    let received = Rc::clone(&events);
    rig.source.on_frame_event(move |event| {
      received
        .borrow_mut()
        .push((event.path.clone(), event.name.clone(), event.frame));
      Ok(())
    });

    let mut task = Box::pin(
      rig
        .source
        .play_action_async("DEAD", None)
        .expect("start the non-APPEAR delayed DEAD controller"),
    );
    assert!(poll_once(task.as_mut()).is_pending());

    rig.step();
    assert!(
      events.borrow().is_empty(),
      "the prelude cannot dispatch DEAD_END"
    );
    assert!(poll_once(task.as_mut()).is_pending());

    rig.drive_to_terminal_draw();
    let paths = rig.target.paths.borrow();
    let first_root_prelude_draw = paths
      .iter()
      .position(|frame| frame.iter().any(|path| path == "Spirit/10"))
      .unwrap_or_else(|| {
        panic!(
          "the authored root prelude sprite must be submitted; frames={paths:#?}; stamps={:?}; runtimeTrace={:#?}",
          rig.target.submitted_stamps.borrow(),
          rig.runtime_trace.borrow(),
        )
      });
    let first_dead_draw = paths
      .iter()
      .position(|frame| frame.iter().any(|path| path.starts_with("Spirit/188/30")))
      .expect("the selected later controller produced a real child-timeline draw");
    assert!(
      first_root_prelude_draw < first_dead_draw,
      "root prelude sprite must draw before the later controller"
    );
    assert!(
      !paths[first_root_prelude_draw]
        .iter()
        .any(|path| path.starts_with("Spirit/188/")),
      "the prelude draw must precede and exclude the later child"
    );
    assert_eq!(
      rig.target.submitted_stamps.borrow().len(),
      paths.len(),
      "each submitted draw path list must carry its source receipt stamp"
    );
    assert!(rig.source.awaiting_terminal_draw());
    assert!(
      poll_once(task.as_mut()).is_pending(),
      "completion waits for the terminal draw receipt"
    );
    let terminal_dispatches: Vec<_> = events
      .borrow()
      .iter()
      .filter(|(path, name, _)| path == "Spirit/188" && name == "DEAD_END")
      .cloned()
      .collect();
    assert_eq!(
      terminal_dispatches.len(),
      1,
      "the selected DEAD controller dispatches one terminal event"
    );

    rig.target.acknowledge();
    assert!(matches!(poll_once(task.as_mut()), Poll::Ready(Ok(()))));
    rig
      .source
      .advance(1.0 / 24.0)
      .expect("advancing a completed operation is harmless");
    assert_eq!(
      events
        .borrow()
        .iter()
        .filter(|(path, name, _)| path == "Spirit/188" && name == "DEAD_END")
        .count(),
      1,
      "post-completion advancement cannot dispatch the terminal event twice"
    );
  }
}
