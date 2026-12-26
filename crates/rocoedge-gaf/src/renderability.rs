//! Engine-independent renderability preflight for playback assets.
//!
//! The Godot renderer validates elements when a player is initialized, but
//! frame submission has additional per-frame budgets: flat draw limits,
//! source-composite suffix/copy limits, and bounded composition passes. Assets
//! that violate those budgets otherwise prepare successfully and only fail at
//! playback time, after all content-source fallbacks have already been skipped.
//!
//! This module mirrors the renderer's flat structural checks and runs the
//! shared composition planner over every authored frame of the requested
//! actions. Hosts classify a failure as a content error so their existing
//! candidate/effect fallback chains can choose the next asset before a battle
//! starts.

use std::collections::HashSet;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};

use crate::animation::{AnimationEndKind, AnimationPlayMode, AnimationRequest, AnimationTimeline};
use crate::composition::GafCompositionPlan;
use crate::display::GafDisplayContent;
use crate::error::{GafError, GafResult};
use crate::math::Mat3x2;
use crate::model::{
  GafFilterKind, GafModel, GafObjectKind, GafSourceBlendMode, GafSourceBlendScope,
};
use crate::playback::GafTimelineAdapter;
use crate::runtime::GafDrawItem;

/// Keep these renderer-side budgets in one place so preflight cannot drift
/// from frame submission. Values match `gaf_renderer.rs`.
pub const MAX_FLAT_DRAWS: usize = 2048;
pub const MAX_FLAT_PATH_LENGTH: usize = 512;
pub const MAX_FLAT_MASKS: usize = 4;
pub const MAX_COMPOSITE_SUFFIX: usize = 32;
pub const MAX_BACKDROP_COPIES: usize = 4;

/// Bound preflight work per action. Assets longer than this remain covered by
/// the renderer's runtime error handling; the common failure frames are near
/// the start of an action.
const MAX_VALIDATION_FRAMES_PER_ACTION: usize = 4096;

const COLOR_MATRIX_NAMES: [&str; 20] = [
  "rr", "gr", "br", "ar", "rg", "gg", "bg", "ag", "rb", "gb", "bb", "ab", "ra", "ga", "ba", "aa",
  "r", "g", "b", "a",
];

/// Validate every authored frame of the listed actions against renderer and
/// composition budgets. Returns a content-style `GafError` naming the linkage,
/// action, and frame when a frame cannot be submitted by the renderer.
pub fn validate_action_renderability(
  model: &Rc<GafModel>,
  linkage: &str,
  actions: &[String],
  viewport_density: f32,
  cancelled: Option<&AtomicBool>,
) -> GafResult<()> {
  if actions.is_empty() {
    return Ok(());
  }
  if !viewport_density.is_finite() || viewport_density < 0.0 {
    return Err(GafError::invalid(
      "Invalid renderability viewport sampling density.",
    ));
  }
  let root = model.by_name(linkage)?;
  let root_frames = usize::try_from(root.frame_count).unwrap_or(0);
  let mut adapter = GafTimelineAdapter::new(Rc::clone(model), linkage)?;
  let mut seen = HashSet::new();
  for action in actions {
    if !seen.insert(action.as_str()) {
      continue;
    }
    check_cancelled(cancelled)?;
    let definition = resolve_action_definition(&adapter, action)
      .map_err(|error| GafError::invalid(format!("{linkage}/{action}: {error}")))?;
    let clip = definition.clip.as_deref().unwrap_or(action.as_str());
    let sequence_frames = root
      .sequences
      .get(clip)
      .and_then(|range| usize::try_from(range.end.saturating_sub(range.start)).ok())
      .filter(|frames| *frames > 0)
      .unwrap_or(root_frames);
    let end_frames = definition
      .end
      .as_ref()
      .filter(|end| end.kind == AnimationEndKind::Frames)
      .and_then(|end| usize::try_from(end.frames).ok())
      .unwrap_or(0);
    let frames = sequence_frames
      .max(end_frames)
      .max(1)
      .saturating_add(2)
      .min(MAX_VALIDATION_FRAMES_PER_ACTION);
    let mode = if definition.validate(AnimationPlayMode::Loop).is_ok() {
      AnimationPlayMode::Loop
    } else {
      AnimationPlayMode::Once
    };
    adapter
      .start_action(&definition, mode)
      .map_err(|error| GafError::invalid(format!("{linkage}/{action}: {error}")))?;
    for frame in 0..frames {
      check_cancelled(cancelled)?;
      let sample = adapter
        .step()
        .map_err(|error| GafError::invalid(format!("{linkage}/{action} frame {frame}: {error}")))?;
      validate_content(
        model,
        &sample.drawing.content,
        viewport_density,
        format_args!("{linkage}/{action} frame {frame}"),
      )?;
    }
  }
  Ok(())
}

fn resolve_action_definition(
  adapter: &GafTimelineAdapter,
  action: &str,
) -> GafResult<crate::AnimationActionDefinition> {
  let loop_request = AnimationRequest {
    action: action.to_string(),
    mode: AnimationPlayMode::Loop,
    stop_at_milestone: None,
  };
  match adapter.resolve(&loop_request) {
    Ok(definition) => Ok(definition),
    Err(loop_error) => adapter
      .resolve(&AnimationRequest::once(action.to_string()))
      .map_err(|once_error| {
        GafError::invalid(format!(
          "action cannot be resolved for playback ({loop_error}; {once_error})"
        ))
      }),
  }
}

fn check_cancelled(cancelled: Option<&AtomicBool>) -> GafResult<()> {
  if cancelled.is_some_and(|flag| flag.load(Ordering::Acquire)) {
    return Err(GafError::invalid("GAF renderability validation cancelled."));
  }
  Ok(())
}

fn validate_content(
  model: &GafModel,
  content: &GafDisplayContent,
  viewport_density: f32,
  context: std::fmt::Arguments<'_>,
) -> GafResult<()> {
  match content {
    GafDisplayContent::Flat(draws) => validate_flat_frame(model, draws)
      .map_err(|error| GafError::invalid(format!("{context}: {error}"))),
    GafDisplayContent::Composite(root) => {
      let plan = GafCompositionPlan::build_at_density(model, root, viewport_density)
        .map_err(|error| GafError::invalid(format!("{context}: GAF composition: {error}")))?;
      let prefix = plan
        .output
        .iter()
        .position(|draw| draw.blend.is_some())
        .unwrap_or(plan.output.len());
      let suffix = plan.output.len() - prefix;
      if suffix > MAX_COMPOSITE_SUFFIX {
        return Err(GafError::invalid(format!(
          "{context}: Source-composite suffix exceeds its 32-draw budget."
        )));
      }
      Ok(())
    }
  }
}

fn validate_flat_frame(model: &GafModel, draws: &[GafDrawItem]) -> GafResult<()> {
  if draws.len() > MAX_FLAT_DRAWS {
    return Err(GafError::invalid("GAF draw list exceeds rendering budget."));
  }
  let mut paths: HashSet<&str> = HashSet::with_capacity(draws.len());
  let mut prefix = draws.len();
  let mut copy_groups = 0usize;
  let mut previous_copy_group: Option<(GafSourceBlendMode, Option<&str>)> = None;
  for (order, draw) in draws.iter().enumerate() {
    if draw.object.kind != GafObjectKind::Sprite {
      return Err(GafError::invalid(format!(
        "Unsupported GAF draw kind {:?} at {} (reference {}).",
        draw.object.kind, draw.path, draw.object.reference
      )));
    }
    if draw.path.is_empty()
      || draw.path.len() > MAX_FLAT_PATH_LENGTH
      || !paths.insert(draw.path.as_str())
      || draw.masks.len() > MAX_FLAT_MASKS
      || !draw.transform.is_finite()
      || !draw.color.mult.is_finite()
      || !draw.color.offset.is_finite()
    {
      return Err(GafError::invalid("Invalid GAF draw item."));
    }
    let Some(element) = model.elements().get(&draw.object.reference) else {
      return Err(GafError::invalid("Invalid GAF draw item."));
    };
    if let Some(filter) = draw
      .filters
      .iter()
      .find(|filter| !matches!(filter.kind, GafFilterKind::SourceBlend(_)))
      .filter(|filter| filter.kind == GafFilterKind::ColorMatrix)
    {
      validate_color_matrix(filter)?;
    }
    let source_filters = draw
      .filters
      .iter()
      .filter(|filter| matches!(filter.kind, GafFilterKind::SourceBlend(_)))
      .count();
    if source_filters > 0 {
      prefix = prefix.min(order);
    }
    if source_filters > 1 {
      return Err(GafError::invalid(
        "Nested source-composite groups require precomposition.",
      ));
    }
    let blend = source_blend(draw);
    if blend == Some(GafSourceBlendMode::HardLight) {
      return Err(GafError::invalid(
        "HardLight requires a composite display plan.",
      ));
    }
    if let Some(mode) = blend {
      let group = source_blend_group(draw);
      if previous_copy_group != Some((mode, group)) {
        copy_groups += 1;
        if copy_groups > MAX_BACKDROP_COPIES {
          return Err(GafError::invalid(
            "Source-composite backdrop-copy count/pixel budget exceeded.",
          ));
        }
        previous_copy_group = Some((mode, group));
      }
    } else {
      previous_copy_group = None;
    }
    for mask in &draw.masks {
      if !mask.transform.is_finite() {
        return Err(GafError::invalid("Invalid GAF mask item."));
      }
      let Some(inverse) = mask.transform.invert().filter(|inv| inv.is_finite()) else {
        return Err(GafError::invalid("Invalid GAF mask item."));
      };
      let Some(expected) = model.elements().get(&mask.element.id) else {
        return Err(GafError::invalid("Invalid GAF mask item."));
      };
      if expected != &mask.element {
        return Err(GafError::invalid("Invalid GAF mask item."));
      }
      let relative = Mat3x2::from_scale_uniform(1.0 / element.scale)
        * draw.transform
        * inverse
        * Mat3x2::from_scale_uniform(mask.element.scale);
      if !relative.is_finite() {
        return Err(GafError::invalid("Invalid derived GAF mask transform."));
      }
    }
  }
  let suffix = draws.len() - prefix;
  if suffix > MAX_COMPOSITE_SUFFIX {
    return Err(GafError::invalid(
      "Source-composite suffix exceeds its 32-draw budget.",
    ));
  }
  Ok(())
}

fn source_blend(draw: &GafDrawItem) -> Option<GafSourceBlendMode> {
  draw.filters.iter().find_map(|filter| match filter.kind {
    GafFilterKind::SourceBlend(blend) => Some(blend.mode),
    _ => None,
  })
}

fn source_blend_group(draw: &GafDrawItem) -> Option<&str> {
  draw.filters.iter().find_map(|filter| match filter.kind {
    GafFilterKind::SourceBlend(blend) => match blend.scope {
      GafSourceBlendScope::Sprite => Some(draw.path.as_str()),
      GafSourceBlendScope::SpriteGroup | GafSourceBlendScope::IsolatedGroup => {
        draw.path.rsplit_once('/').map(|(parent, _)| parent)
      }
    },
    _ => None,
  })
}

fn validate_color_matrix(filter: &crate::model::GafFilter) -> GafResult<()> {
  if filter.color_matrix().is_some() {
    return Ok(());
  }
  for name in COLOR_MATRIX_NAMES {
    let Some(value) = filter
      .parameters
      .get(name)
      .and_then(serde_json::Value::as_f64)
    else {
      return Err(GafError::invalid("Invalid GAF color matrix."));
    };
    let value = value as f32;
    if !value.is_finite() {
      return Err(GafError::invalid("Invalid GAF color matrix."));
    }
  }
  Ok(())
}
