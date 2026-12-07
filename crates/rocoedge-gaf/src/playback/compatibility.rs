//! Finite-contract repair is prepared from structure and a bounded causal counterfactual.
//! Neither a missing BLANK nor a reset state alone authorizes rewriting a root timeline.
use super::*;

pub(super) struct SelectorProof {
  pub frame: i32,
  cycle_end: Option<AnimationEnd>,
  markers: BTreeMap<String, MarkerReachability>,
}

#[derive(Default)]
struct MarkerReachability {
  original: bool,
  held: bool,
}

impl SelectorProof {
  pub fn applies_to(
    &self,
    selected: &AnimationActionDefinition,
    authored: &AnimationActionDefinition,
  ) -> bool {
    if selected.end.is_none() {
      return false;
    }
    if selected.end == authored.end || selected.end.as_ref() == self.cycle_end.as_ref() {
      return true;
    }
    let Some(AnimationEnd {
      kind: AnimationEndKind::Signal,
      track,
      signal: Some(signal),
      ..
    }) = &selected.end
    else {
      return false;
    };
    authored
      .markers
      .iter()
      .any(|marker| marker.track == *track && marker.signal == *signal)
      && self
        .markers
        .get(signal)
        .is_some_and(|witness| !witness.original && witness.held)
  }
}

/// A conservative execution adjustment, separate from an authored completion event.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum GafCompatibilityAdjustment {
  /// The static selector's reset cycle makes its linear child's authored end unreachable.
  /// Root prelude frames are retained; only the selected finite operation holds this frame.
  HoldFiniteSelector { action: String, frame: i32 },
  /// Source evaluation failed during preparation; only this action is unavailable.
  UnavailableAction { action: String, error: GafError },
  /// An inconclusive bounded analysis preserves authored execution.
  AnalysisDeferred { action: String, error: GafError },
}

pub(super) fn finite_selector_hold(
  model: &Rc<GafModel>,
  linkage: &str,
  action: &GafActionCapability,
) -> GafResult<Option<SelectorProof>> {
  let root = model.by_name(linkage)?;
  let range = root
    .sequences
    .get(&action.name)
    .ok_or_else(|| GafError::invalid(format!("{}: missing selector window", action.name)))?;
  let start = usize::try_from(range.start)
    .map_err(|error| GafError::invalid(format!("{} selector start: {error}", action.name)))?;
  let end = usize::try_from(range.end)
    .map_err(|error| GafError::invalid(format!("{} selector end: {error}", action.name)))?;
  let frames = root.frames.get(start..end).ok_or_else(|| {
    GafError::invalid(format!(
      "{}: selector window is outside its root",
      action.name
    ))
  })?;
  let positive = |frame| positive_pose(frame, action.primary_controller());
  let Some((offset, pose)) = frames
    .iter()
    .enumerate()
    .find_map(|(i, f)| positive(f).map(|pose| (i, pose)))
  else {
    return Ok(None);
  };
  // Preserve roots carrying transforms, decoration, dispatches or branches. A visible
  // controller's identical pose is evidence that this root window only selects a movie.
  if frames.iter().any(|frame| {
    !frame.actions.is_empty()
      || frame
        .states
        .iter()
        .any(|s| s.alpha > 0.0 && s.object != action.primary_controller())
      || positive(frame).is_some_and(|state| state != pose)
  }) || !frames.iter().skip(offset + 1).any(|frame| {
    frame
      .states
      .iter()
      .any(|s| s.object == action.primary_controller() && s.alpha < 0.0)
  }) {
    return Ok(None);
  }
  let object = root
    .objects
    .get(&action.primary_controller())
    .ok_or_else(|| {
      GafError::invalid(format!(
        "{}: selector controller is unresolved",
        action.name
      ))
    })?;
  let child = model.timelines().get(&object.reference).ok_or_else(|| {
    GafError::invalid(format!(
      "{}: controller timeline is unresolved",
      action.name
    ))
  })?;
  if child.frames.iter().flat_map(|f| &f.actions).any(|a| {
    !a.scope.is_empty() || !matches!(a.kind, GafActionKind::Dispatch | GafActionKind::Stop)
  }) {
    return Ok(None);
  }
  // Per prepared action, counted in whole-tree virtual steps. Never spend an
  // unbounded host-frame search or extrapolate an inconclusive probe into a repair.
  let budget = root
    .frame_count
    .checked_add(child.frame_count)
    .and_then(|n| n.checked_add(1))
    .and_then(|n| n.checked_mul(2));
  let Some(budget) = budget.filter(|n| *n <= 10_000) else {
    return Ok(None);
  };
  let offset = i32::try_from(offset)
    .map_err(|error| GafError::invalid(format!("{} activation: {error}", action.name)))?;
  let frame = range
    .start
    .checked_add(offset)
    .ok_or_else(|| GafError::invalid(format!("{} activation overflow", action.name)))?;
  let mut markers = BTreeMap::new();
  if reaches_end(model, linkage, action, budget, None, &mut markers)? {
    return Ok(None);
  }
  if !reaches_end(model, linkage, action, budget, Some(frame), &mut markers)? {
    return Ok(None);
  }
  // Only the explicit, verified complete cycle has this frame-count boundary.
  // An arbitrary shorter frame request must keep its original selector clock.
  let cycle_end = if child
    .frames
    .iter()
    .flat_map(|frame| &frame.actions)
    .all(|action| action.kind == GafActionKind::Dispatch)
  {
    Some(AnimationEnd {
      kind: AnimationEndKind::Frames,
      track: String::new(),
      signal: None,
      frames: child
        .frame_count
        .checked_add(offset)
        .ok_or_else(|| GafError::invalid("cycle endpoint overflow"))?,
    })
  } else {
    None
  };
  Ok(Some(SelectorProof {
    frame,
    cycle_end,
    markers,
  }))
}

fn reaches_end(
  model: &Rc<GafModel>,
  linkage: &str,
  action: &GafActionCapability,
  budget: i32,
  hold: Option<i32>,
  markers: &mut BTreeMap<String, MarkerReachability>,
) -> GafResult<bool> {
  let mut runtime = GafRuntime::new(Rc::clone(model), linkage, GafCompatibility::Corrected)?;
  // Count work across the complete tree, not just the number of outer ticks.
  // This synchronous metadata probe owns no worker, cache, or unbounded frame work.
  const MAX_INSTANCE_STEPS: u64 = 1_000_000;
  let instances = u64::try_from(runtime.instances().count())
    .map_err(|error| GafError::invalid(format!("{} instance count: {error}", action.name)))?;
  let steps = u64::try_from(budget)
    .map_err(|error| GafError::invalid(format!("{} analysis steps: {error}", action.name)))?;
  let work = instances.saturating_mul(steps).saturating_mul(2);
  if work > MAX_INSTANCE_STEPS {
    return Err(GafError::control_analysis_budget(
      &action.name,
      work,
      MAX_INSTANCE_STEPS,
    ));
  }
  runtime.play(Some(&action.name))?;
  let controller = runtime
    .child(runtime.root(), action.primary_controller())
    .ok_or_else(|| GafError::invalid(format!("{}: selector controller is missing", action.name)))?;
  let controller_path = runtime
    .path(controller)
    .ok_or_else(|| GafError::invalid("selector controller path is missing"))?
    .to_string();
  for _ in 0..budget {
    runtime.tick()?;
    // One witness per authored controller label, independent of repetitions
    // and nested instance fan-out. A failed tick never certifies its events.
    for event in runtime
      .events()
      .iter()
      .filter(|event| event.path == controller_path)
    {
      let witness = markers.entry(event.name.clone()).or_default();
      if hold.is_some() {
        witness.held = true;
      } else {
        witness.original = true;
      }
    }
    if hold.is_some() && runtime.showing_frame(runtime.root()) == hold {
      runtime.hold_realized_frame(runtime.root())?;
    }
    let completed = if action.completion == GafCompletionKind::External {
      // Only the explicit cycle API may use this endpoint. The action definition
      // remains without an authored end, so ordinary finite support stays false.
      let child = runtime
        .child(runtime.root(), action.primary_controller())
        .ok_or_else(|| {
          GafError::invalid(format!("{}: cycle controller is missing", action.name))
        })?;
      let definition = timeline_of(model, &runtime, child)?;
      runtime.showing_frame(child) == Some(definition.frame_count - 1)
    } else {
      GafActionCatalog::completed(action, &runtime)
    };
    if completed {
      return Ok(true);
    }
  }
  Ok(false)
}

fn positive_pose(frame: &GafFrame, object: u32) -> Option<&crate::model::GafState> {
  frame
    .states
    .iter()
    .find(|state| state.object == object && state.alpha > 0.0)
}
