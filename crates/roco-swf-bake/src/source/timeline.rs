use super::properties::{color, filters, matrix};
use super::{Color, Frame, Object, Placement, Timeline};
use crate::BakePhase as Phase;
use crate::{
  error, scripts::Action, xml::Node, BakeContext, FilterPolicy, Result, SourceBlendMode,
};
use std::collections::BTreeMap;

#[allow(clippy::too_many_arguments)]
pub(super) fn compile(
  ident: u32,
  tags: &Node,
  count: u32,
  actions: BTreeMap<u32, Vec<Action>>,
  linkage: Option<String>,
  definitions: &BTreeMap<u32, &Node>,
  next_object: &mut u32,
  state_count: &mut usize,
  context: &BakeContext<'_>,
  policy: FilterPolicy,
  root_linkage: &str,
  full_timeline_sequence: Option<&str>,
) -> Result<Timeline> {
  let mut active: BTreeMap<i32, Placement> = BTreeMap::new();
  let mut objects = BTreeMap::new();
  let mut frames = Vec::new();
  let mut labels = Vec::new();
  let mut frame = 1u32;
  for item in &tags.children {
    context.check()?;
    let kind = item.kind()?;
    match kind {
      "PlaceObject2Tag" | "PlaceObject3Tag" | "PlaceObject4Tag" => {
        for flag in [
          "placeFlagHasClipActions",
          "placeFlagHasClassName",
          "placeFlagHasImage",
          "placeFlagOpaqueBackground",
          "placeFlagHasVisible",
        ] {
          if item.flag(flag)? {
            return Err(error(
              Phase::Timeline,
              format!("{ident}/{frame}"),
              format!("unsupported {flag}"),
            ));
          }
        }
        let depth: i32 = item.number("depth")?;
        if !(1..=65535).contains(&depth) {
          return Err(error(Phase::Timeline, ident, "invalid placement depth"));
        }
        let replacing = item.flag("placeFlagHasCharacter")?;
        let moving = item.flag("placeFlagMove")?;
        if !replacing && !moving {
          return Err(error(
            Phase::Timeline,
            ident,
            "placement has neither character nor move",
          ));
        }
        if moving && !active.contains_key(&depth) {
          return Err(error(
            Phase::Timeline,
            format!("{ident}/{frame}/{depth}"),
            "move without active placement",
          ));
        }
        if replacing {
          let character: u32 = item.number("characterId")?;
          let definition = definitions
            .get(&character)
            .ok_or_else(|| error(Phase::Timeline, character, "undefined character"))?;
          let mut value = if moving {
            active
              .get(&depth)
              .cloned()
              .ok_or_else(|| error(Phase::Timeline, ident, "missing moved object"))?
          } else {
            Placement {
              object: 0,
              character,
              depth,
              matrix: [1.0, 0.0, 0.0, 1.0, 0.0, 0.0],
              color: Color::default(),
              filters: Vec::new(),
              clip_depth: None,
              mask: None,
              isolated_layer: false,
              source_blend: None,
              alpha_blend: false,
              ratio: None,
            }
          };
          value.object = *next_object;
          value.character = character;
          *next_object = next_object
            .checked_add(1)
            .ok_or_else(|| error(Phase::Timeline, ident, "object ID overflow"))?;
          if *next_object > 100_000 {
            return Err(error(Phase::Timeline, ident, "object budget exceeded"));
          }
          let is_mask = item.flag("placeFlagHasClipDepth")? || value.clip_depth.is_some();
          objects.insert(
            value.object,
            Object {
              character,
              timeline: definition.kind()? == "DefineSpriteTag",
              is_mask,
              name: if item.flag("placeFlagHasName")? {
                Some(item.attr("name")?.into())
              } else {
                None
              },
            },
          );
          active.insert(depth, value);
        }
        let value = active
          .get_mut(&depth)
          .ok_or_else(|| error(Phase::Timeline, ident, "missing placed object"))?;
        if item.flag("placeFlagHasMatrix")? {
          value.matrix = matrix(item.child("matrix")?)?;
        }
        if item.flag("placeFlagHasColorTransform")? {
          value.color = color(item.child("colorTransform")?)?;
        }
        if item.flag("placeFlagHasRatio")? {
          value.ratio = Some(item.number("ratio")?);
        }
        if item.flag("placeFlagHasFilterList")? {
          value.filters = filters(item.child("surfaceFilterList")?, policy).map_err(|cause| {
            error(
              cause.phase,
              format!("{ident}/{frame}/{}:{}", value.object, cause.resource),
              cause.detail,
            )
          })?;
        }
        if item.flag("placeFlagHasBlendMode")? {
          let blend: u8 = item.number("blendMode")?;
          if matches!(blend, 0..=2) {
            value.isolated_layer = blend == 2;
            value.source_blend = None;
            value.alpha_blend = false;
          } else if blend == 11 || (blend == 12 && policy == FilterPolicy::Contextual) {
            // Blends 11 (alpha) and 12 (erase) have no GAF source-blend
            // counterpart and modulate the backdrop, so the contextual
            // region sampler precomposes the whole display list. The
            // compiled placement stays a normal state until that pass runs.
            value.isolated_layer = false;
            value.source_blend = None;
            value.alpha_blend = true;
          } else {
            let mode = match blend {
              3 => SourceBlendMode::Multiply,
              4 => SourceBlendMode::Screen,
              5 => SourceBlendMode::Lighten,
              8 => SourceBlendMode::Add,
              13 => SourceBlendMode::Overlay,
              14 => SourceBlendMode::HardLight,
              _ => {
                return Err(error(
                  Phase::Timeline,
                  format!("{ident}/{frame}/{depth}"),
                  format!("blend mode {blend} requires backdrop-aware precomposition"),
                ))
              }
            };
            value.isolated_layer = false;
            value.source_blend = Some(mode);
            value.alpha_blend = false;
          }
        }
        if item.flag("placeFlagHasClipDepth")? {
          let clip: i32 = item.number("clipDepth")?;
          if clip <= depth || (!replacing && value.clip_depth != Some(clip)) {
            return Err(error(
              Phase::Timeline,
              ident,
              "invalid or animated clip depth",
            ));
          }
          value.clip_depth = Some(clip);
        }
      }
      "RemoveObject2Tag" | "RemoveObjectTag" => {
        let depth: i32 = item.number("depth")?;
        if active.remove(&depth).is_none() {
          return Err(error(
            Phase::Timeline,
            format!("{ident}/{frame}/{depth}"),
            "removal without active object",
          ));
        }
      }
      "FrameLabelTag" => {
        let name = item.attr("name")?.to_owned();
        if labels.iter().any(|(n, _)| *n == name) {
          return Err(error(
            Phase::Timeline,
            ident,
            format!("duplicate label {name}"),
          ));
        }
        labels.push((name, frame));
      }
      "ShowFrameTag" => {
        if frame > count {
          return Err(error(
            Phase::Timeline,
            ident,
            "more ShowFrame tags than declared frames",
          ));
        }
        let masks: Vec<_> = active
          .values()
          .filter_map(|v| v.clip_depth.map(|end| (v.depth, end, v.object)))
          .collect();
        let mut states = BTreeMap::new();
        for value in active.values() {
          let references: Vec<_> = masks
            .iter()
            .filter(|(start, end, _)| value.depth > *start && value.depth <= *end)
            .collect();
          let mut value = value.clone();
          // Nested masks intersect in Flash. GAF states carry one mask, so
          // choose the outermost deterministically here; the contextual
          // region sampler replaces every frame with more than one mask by a
          // precomposed raster before the state reaches the encoder.
          value.mask = references
            .iter()
            .min_by_key(|(start, end, _)| (*start, *end))
            .map(|(_, _, object)| *object);
          states.insert(value.object, value);
        }
        *state_count = state_count.saturating_add(states.len());
        if *state_count > 1_000_000 {
          return Err(error(
            Phase::Timeline,
            ident,
            "expanded state budget exceeded",
          ));
        }
        frames.push(Frame {
          states,
          actions: actions.get(&frame).cloned().unwrap_or_default(),
        });
        frame += 1;
      }
      kind
        if kind.starts_with("Define")
          || matches!(
            kind,
            "SymbolClassTag"
              | "FileAttributesTag"
              | "MetadataTag"
              | "SetBackgroundColorTag"
              | "DoABC2Tag"
              | "DoABCTag"
          ) => {}
      _ => {
        return Err(error(
          Phase::Timeline,
          format!("{ident}/{frame}"),
          format!("unsupported tag {kind}"),
        ))
      }
    }
  }
  if frames.len() != count as usize {
    return Err(error(
      Phase::Timeline,
      ident,
      "ShowFrame count differs from declared frameCount",
    ));
  }
  for (name, at) in &labels {
    if *at > count || name.is_empty() {
      return Err(error(Phase::Timeline, ident, "label outside timeline"));
    }
  }
  for (index, frame) in frames.iter().enumerate() {
    for action in &frame.actions {
      if let Action::GotoPlay(target) | Action::GotoStop(target) = action {
        let valid = match target.parse::<u32>() {
          Ok(frame) => (1..=count).contains(&frame),
          Err(_) => labels.iter().any(|(label, _)| label == target),
        };
        if !valid {
          return Err(error(
            Phase::Timeline,
            format!("{ident}/{}", index + 1),
            format!("goto target {target:?} is outside this timeline"),
          ));
        }
      }
    }
  }
  if let Some(sequence) = full_timeline_sequence {
    if linkage.as_deref() == Some(root_linkage) {
      if !labels.iter().any(|(name, _)| name.as_str() == sequence) {
        if !labels.is_empty() {
          return Err(error(
            Phase::Timeline,
            ident,
            "a full-timeline sequence requires an unlabeled root timeline",
          ));
        }
        labels.push((sequence.to_owned(), 1));
      }
    }
  }
  Ok(Timeline {
    id: ident,
    linkage,
    labels,
    frames,
    objects,
  })
}
