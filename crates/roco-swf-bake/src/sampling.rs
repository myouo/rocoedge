//! Deterministic contextual sampling for placements that GAF cannot express.
//!
//! A filtered, morphed, negative-alpha or text placement is replaced by a proxy
//! sprite that mirrors the source timeline for that depth. FFDec renders the
//! proxy per frame; the result is encoded as one GAF object per sampled frame.
//! The source timeline, labels, actions, controllers and runtime source blends
//! outside the sampled placement are preserved.
//!
//! Nested, animated or overlapping clip masks and Flash's alpha blend (11)
//! modulate their backdrop, so they cannot be lowered placement by placement.
//! A depth range is instead precomposed as a flipbook: the proxy sprite mirrors
//! every placement inside the range, FFDec applies the mask or alpha blend, and
//! the original states are replaced by one composite object per frame.
use crate::filter_bake::proxy::{allocate, object_id};
use crate::source::{Color, Filter, Frame, Object, Placement, RasterKind, RasterRequest, Timeline};
use crate::{
  error, xml::Node, BakeContext, BakePhase as Phase, Result, SamplingReason, SamplingRecord,
};
use std::collections::{BTreeMap, BTreeSet};

const FIRST_ASSET: u32 = 0x30000;
const FIRST_REPLACEMENT_TIMELINE: u32 = 0x50000;
/// GAF frame snapshots retain every removal state. A flipbook timeline with
/// one object per frame therefore grows quadratically in the model's expanded
/// state count. Chunking keeps the same raster sequence while bounding each
/// replacement timeline to a linear local cost.
const REPLACEMENT_CHUNK_FRAMES: u32 = 60;

fn identity() -> [f32; 6] {
  [1.0, 0.0, 0.0, 1.0, 0.0, 0.0]
}

fn placement(object: u32, character: u32, depth: i32, mask: Option<u32>) -> Placement {
  Placement {
    object,
    character,
    depth,
    matrix: identity(),
    color: Color::default(),
    filters: Vec::new(),
    clip_depth: None,
    mask,
    isolated_layer: false,
    source_blend: None,
    alpha_blend: false,
    ratio: None,
  }
}

fn reason_for(
  state: &Placement,
  morphs: &BTreeSet<u32>,
  texts: &BTreeSet<u32>,
) -> Option<SamplingReason> {
  if morphs.contains(&state.character) {
    return Some(SamplingReason::MorphShape);
  }
  if texts.contains(&state.character) {
    return Some(SamplingReason::Text);
  }
  if state.color.mult.get(3).is_some_and(|alpha| *alpha < 0.0) {
    return Some(SamplingReason::NegativeAlpha);
  }
  let matrices = state
    .filters
    .iter()
    .filter(|filter| matches!(filter, Filter::ColorMatrix(_)))
    .count();
  if state
    .filters
    .iter()
    .any(|filter| !matches!(filter, Filter::ColorMatrix(_)))
    || matrices > 1
  {
    return Some(SamplingReason::Filter);
  }
  if state.isolated_layer {
    // Flash Layer isolates a group and composites it once. Rasterizing the
    // placement subtree reproduces that group result before it reaches GAF.
    return Some(SamplingReason::IsolatedLayer);
  }
  None
}

fn lifetime(timeline: &Timeline, object: u32) -> Option<(u32, u32)> {
  let mut first = None;
  let mut last = None;
  for (index, frame) in timeline.frames.iter().enumerate() {
    if frame.states.contains_key(&object) {
      let frame = u32::try_from(index + 1).ok()?;
      first.get_or_insert(frame);
      last = Some(frame);
    }
  }
  first.zip(last)
}

fn show_frame() -> Node {
  Node {
    name: "item".into(),
    attrs: BTreeMap::from([("type".into(), "ShowFrameTag".into())]),
    text: String::new(),
    children: Vec::new(),
  }
}

/// Mirror placements whose depth is inside `start_depth..=end_depth`. Commands
/// before the sampled range are replayed without their ShowFrame tags, so the
/// proxy sprite starts with the exact display list the source had at `first`
/// while only exposing the requested frames.
fn proxy_sprite(
  tags: &Node,
  start_depth: i32,
  end_depth: i32,
  first: u32,
  last: u32,
  sprite_id: u16,
) -> Result<Node> {
  let mut sub = Vec::new();
  let mut frame = 1u32;
  let mut shows = 0u32;
  for item in &tags.children {
    let kind = item.kind()?;
    if kind == "ShowFrameTag" {
      if (first..=last).contains(&frame) {
        sub.push(show_frame());
        shows = shows.saturating_add(1);
      }
      frame = frame.saturating_add(1);
      continue;
    }
    if frame > last {
      continue;
    }
    let Some(item_depth) = item
      .attrs
      .get("depth")
      .and_then(|value| value.parse::<i32>().ok())
    else {
      continue;
    };
    if (start_depth..=end_depth).contains(&item_depth) {
      sub.push(item.clone());
    }
  }
  let expected = last.saturating_sub(first).saturating_add(1);
  if shows != expected {
    return Err(error(
      Phase::Timeline,
      format!("depths {start_depth}..={end_depth} frames {first}..{last}"),
      "sampling proxy did not find the declared frame range",
    ));
  }
  Ok(Node {
    name: "item".into(),
    attrs: BTreeMap::from([
      ("type".into(), "DefineSpriteTag".into()),
      ("spriteId".into(), sprite_id.to_string()),
      ("frameCount".into(), expected.to_string()),
      ("hasEndTag".into(), "true".into()),
      ("forceWriteAsLong".into(), "true".into()),
    ]),
    text: String::new(),
    children: vec![Node {
      name: "subTags".into(),
      attrs: BTreeMap::new(),
      text: String::new(),
      children: sub,
    }],
  })
}

fn replacement_timeline(id: u32, assets: &[u32], next_object: &mut u32) -> Result<Timeline> {
  let mut objects = BTreeMap::new();
  let mut frames = Vec::new();
  let mut previous = None;
  for asset in assets {
    let object = object_id(next_object)?;
    objects.insert(
      object,
      Object {
        character: *asset,
        timeline: false,
        is_mask: false,
        name: None,
      },
    );
    let mut states = BTreeMap::new();
    // Retire the preceding frame explicitly with a zero-alpha state. The GAF
    // decoder removes zero-alpha states, so each snapshot keeps exactly one
    // visible flipbook object instead of accumulating every earlier frame.
    if let Some((previous_object, previous_asset)) = previous {
      let mut color = Color::default();
      color.mult[3] = 0.0;
      let mut retired = placement(previous_object, previous_asset, 1, None);
      retired.color = color;
      states.insert(previous_object, retired);
    }
    states.insert(object, placement(object, *asset, 1, None));
    frames.push(Frame {
      states,
      actions: Vec::new(),
    });
    previous = Some((object, *asset));
  }
  Ok(Timeline {
    id,
    linkage: None,
    labels: Vec::new(),
    frames,
    objects,
  })
}

#[derive(Clone, Copy)]
struct RegionRun {
  first: u32,
  last: u32,
  start_depth: i32,
  end_depth: i32,
  reason: SamplingReason,
}

/// Find frames whose display list cannot be represented by single-mask GAF
/// states: overlapping masks, masks animated by a nested timeline, masks whose
/// own placement needs raster sampling (filter, morph, text, negative alpha),
/// and Flash alpha blend (11). Contiguous frames are merged. Source blends
/// inside a composited range extend it to the full backdrop so FFDec applies
/// them against the same pixels as Flash.
fn region_runs(
  timeline: &Timeline,
  morphs: &BTreeSet<u32>,
  texts: &BTreeSet<u32>,
  precompose_source_blends: bool,
  context: &BakeContext<'_>,
) -> Result<Vec<RegionRun>> {
  let mut runs: Vec<RegionRun> = Vec::new();
  for (index, frame) in timeline.frames.iter().enumerate() {
    context.check()?;
    let frame_number = u32::try_from(index + 1)
      .map_err(|_| error(Phase::Timeline, timeline.id, "frame index overflow"))?;
    let masks: Vec<(i32, i32, u32)> = frame
      .states
      .values()
      .filter_map(|state| state.clip_depth.map(|end| (state.depth, end, state.object)))
      .collect();
    let mut ranges: Vec<(i32, i32)> = Vec::new();
    let mut masked = false;
    let mut alpha_blend = false;
    let mut source_blend = false;
    for (mask_depth, mask_end, mask_object) in &masks {
      let animated = timeline
        .objects
        .get(mask_object)
        .is_some_and(|object| object.timeline);
      let sampled = frame
        .states
        .get(mask_object)
        .is_some_and(|state| reason_for(state, morphs, texts).is_some() || state.alpha_blend);
      if animated || sampled {
        masked = true;
        ranges.push((if sampled { 1 } else { *mask_depth }, *mask_end));
      }
    }
    for state in frame.states.values() {
      let references: Vec<_> = masks
        .iter()
        .filter(|(mask_start, mask_end, _)| *mask_start < state.depth && state.depth <= *mask_end)
        .collect();
      if references.len() > 1 {
        masked = true;
        for (mask_start, mask_end, _) in references {
          ranges.push((*mask_start, *mask_end));
        }
      }
      if state.alpha_blend {
        alpha_blend = true;
        ranges.push((1, state.depth));
      }
      if precompose_source_blends && state.source_blend.is_some() {
        source_blend = true;
        ranges.push((1, state.depth));
      }
    }
    if ranges.is_empty() {
      continue;
    }
    let mut start_depth = ranges.iter().map(|(start, _)| *start).min().unwrap_or(1);
    let end_depth = ranges
      .iter()
      .map(|(_, end)| *end)
      .max()
      .unwrap_or(start_depth);
    if frame.states.values().any(|state| {
      state.depth >= start_depth
        && state.depth <= end_depth
        && (state.source_blend.is_some() || state.alpha_blend)
    }) {
      start_depth = 1;
    }
    if precompose_source_blends && !masked && !alpha_blend {
      if let Some(max_named) = frame
        .states
        .values()
        .filter(|state| {
          state.depth >= start_depth
            && state.depth <= end_depth
            && timeline
              .objects
              .get(&state.object)
              .is_some_and(|object| object.name.is_some())
        })
        .map(|state| state.depth)
        .max()
      {
        if max_named < end_depth {
          start_depth = max_named + 1;
        }
      }
    }
    if frame.states.values().any(|state| {
      state.depth >= start_depth
        && state.depth <= end_depth
        && timeline
          .objects
          .get(&state.object)
          .is_some_and(|object| object.name.is_some())
    }) {
      return Err(error(
        Phase::Filter,
        format!("timeline={}/frame={frame_number}", timeline.id),
        "named objects inside a precomposed range need explicit runtime transfer",
      ));
    }
    let reason = if masked {
      SamplingReason::MaskedRange
    } else if alpha_blend {
      SamplingReason::AlphaBlend
    } else if source_blend {
      SamplingReason::SourceBlend
    } else {
      SamplingReason::AlphaBlend
    };
    match runs.last_mut() {
      Some(previous) if previous.last.checked_add(1) == Some(frame_number) => {
        previous.last = frame_number;
        previous.start_depth = previous.start_depth.min(start_depth);
        previous.end_depth = previous.end_depth.max(end_depth);
        if masked {
          previous.reason = SamplingReason::MaskedRange;
        }
      }
      _ => runs.push(RegionRun {
        first: frame_number,
        last: frame_number,
        start_depth,
        end_depth,
        reason,
      }),
    }
  }
  Ok(runs)
}

#[derive(Clone, Copy)]
enum Scope {
  /// Replace one placement; the object's depth identifies every stale state.
  Object { object: u32, depth: i32 },
  /// Replace every state inside an inclusive depth range.
  Region { start: i32, end: i32 },
}

#[allow(clippy::too_many_arguments)]
fn lower_assets(
  timeline: &mut Timeline,
  replacements: &mut Vec<Timeline>,
  assets: &[u32],
  first: u32,
  scope: Scope,
  reason: SamplingReason,
  proxy_character: u16,
  next_timeline: &mut u32,
  next_object: &mut u32,
  records: &mut Vec<SamplingRecord>,
) -> Result<()> {
  let depth = match scope {
    Scope::Object { depth, .. } => depth,
    Scope::Region { start, .. } => start,
  };
  let total = u32::try_from(assets.len())
    .map_err(|_| error(Phase::Filter, timeline.id, "sampled frame count overflow"))?;
  let mut offset = 0u32;
  let mut previous_chunk: Option<(u32, u32, i32)> = None;
  while offset < total {
    let chunk_len = total.saturating_sub(offset).min(REPLACEMENT_CHUNK_FRAMES);
    let end_offset = offset
      .checked_add(chunk_len)
      .ok_or_else(|| error(Phase::Filter, timeline.id, "sampled frame range overflow"))?;
    let chunk_start = usize::try_from(offset)
      .map_err(|_| error(Phase::Filter, timeline.id, "sampled frame index overflow"))?;
    let chunk_end = usize::try_from(end_offset)
      .map_err(|_| error(Phase::Filter, timeline.id, "sampled frame index overflow"))?;
    let chunk = assets
      .get(chunk_start..chunk_end)
      .ok_or_else(|| error(Phase::Filter, timeline.id, "missing sampled frame range"))?;
    let replacement_id = *next_timeline;
    *next_timeline = next_timeline
      .checked_add(1)
      .ok_or_else(|| error(Phase::Filter, timeline.id, "replacement timeline overflow"))?;
    replacements.push(replacement_timeline(replacement_id, chunk, next_object)?);
    let replacement_object = object_id(next_object)?;
    let superseded = previous_chunk;
    timeline.objects.insert(
      replacement_object,
      Object {
        character: replacement_id,
        timeline: true,
        is_mask: false,
        name: None,
      },
    );
    for local in 0..chunk_len {
      let frame_number = first
        .checked_add(offset)
        .and_then(|value| value.checked_add(local))
        .ok_or_else(|| error(Phase::Filter, timeline.id, "sampled frame overflow"))?;
      let index = usize::try_from(frame_number.saturating_sub(1))
        .map_err(|_| error(Phase::Filter, timeline.id, "sampled frame index overflow"))?;
      let frame = timeline.frames.get_mut(index).ok_or_else(|| {
        error(
          Phase::Filter,
          timeline.id,
          "sampled frame is outside the timeline",
        )
      })?;
      let (mask, source_blend) = match scope {
        Scope::Object { object, depth } => {
          let state = frame.states.get(&object);
          let mask = state.and_then(|state| state.mask);
          let blend = state.and_then(|state| state.source_blend);
          frame.states.retain(|_, state| state.depth != depth);
          (mask, blend)
        }
        Scope::Region { start, end } => {
          frame
            .states
            .retain(|_, state| state.depth < start || state.depth > end);
          (None, None)
        }
      };
      let mut replacement = placement(replacement_object, replacement_id, depth, mask);
      replacement.source_blend = source_blend;
      frame.states.insert(replacement_object, replacement);
      if local == 0 {
        if let Some((object, character, depth)) = superseded {
          let mut color = Color::default();
          color.mult[3] = 0.0;
          let mut state = placement(object, character, depth, None);
          state.color = color;
          frame.states.entry(object).or_insert(state);
        }
      }
    }
    previous_chunk = Some((replacement_object, replacement_id, depth));
    records.push(SamplingRecord {
      timeline: timeline.id,
      object: replacement_object,
      depth,
      reason,
      first_frame: first
        .checked_add(offset)
        .ok_or_else(|| error(Phase::Filter, timeline.id, "sampled first frame overflow"))?,
      frames: chunk_len,
      proxy_character,
    });
    offset = end_offset;
  }
  Ok(())
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn lower(
  timelines: &mut Vec<Timeline>,
  rasters: &mut Vec<RasterRequest>,
  next_object: &mut u32,
  used: &mut BTreeSet<u16>,
  morphs: &BTreeSet<u32>,
  texts: &BTreeSet<u32>,
  timeline_tags: &BTreeMap<u32, &Node>,
  precompose_source_blends: bool,
  context: &BakeContext<'_>,
) -> Result<(Vec<Node>, Vec<SamplingRecord>)> {
  let mut extras = Vec::new();
  let mut records = Vec::new();
  let mut replacements = Vec::new();
  let mut next_asset = FIRST_ASSET;
  let mut next_timeline = FIRST_REPLACEMENT_TIMELINE;

  // Regions first: they own every state whose mask or blend needs the whole
  // display list, so their placements must not be sampled individually.
  for index in 0..timelines.len() {
    context.check()?;
    let Some(timeline) = timelines.get(index) else {
      return Err(error(Phase::Filter, "timeline", "missing timeline"));
    };
    let timeline_id = timeline.id;
    // Timelines synthesized by the static-filter projection have no source
    // tag stream; they cannot contain masks or blend placements of their own.
    if !timeline_tags.contains_key(&timeline_id) {
      continue;
    }
    let runs = region_runs(timeline, morphs, texts, precompose_source_blends, context)?;
    let Some(tags) = timeline_tags.get(&timeline_id).copied() else {
      continue;
    };
    for run in runs {
      context.check()?;
      let frame_count = run
        .last
        .checked_sub(run.first)
        .and_then(|value| value.checked_add(1))
        .ok_or_else(|| {
          error(
            Phase::Timeline,
            timeline_id,
            "sampling frame range overflow",
          )
        })?;
      if frame_count > u32::from(u16::MAX) {
        return Err(error(
          Phase::Timeline,
          timeline_id,
          "sampling frame range exceeds proxy sprite limit",
        ));
      }
      let proxy_character = allocate(used)?;
      let mut assets = Vec::new();
      for frame in run.first..=run.last {
        let asset = next_asset;
        next_asset = next_asset
          .checked_add(1)
          .ok_or_else(|| error(Phase::Filter, timeline_id, "sampled asset ID overflow"))?;
        let proxy_frame = u16::try_from(frame.saturating_sub(run.first).saturating_add(1))
          .map_err(|_| error(Phase::Filter, timeline_id, "proxy frame index overflow"))?;
        rasters.push(RasterRequest {
          character: asset,
          kind: RasterKind::SampledFrame {
            proxy_character,
            frame: proxy_frame,
            reason: run.reason,
          },
        });
        assets.push(asset);
      }
      extras.push(proxy_sprite(
        tags,
        run.start_depth,
        run.end_depth,
        run.first,
        run.last,
        proxy_character,
      )?);
      let timeline = timelines
        .get_mut(index)
        .ok_or_else(|| error(Phase::Filter, timeline_id, "missing timeline"))?;
      lower_assets(
        timeline,
        &mut replacements,
        &assets,
        run.first,
        Scope::Region {
          start: run.start_depth,
          end: run.end_depth,
        },
        run.reason,
        proxy_character,
        &mut next_timeline,
        next_object,
        &mut records,
      )?;
    }
  }

  // Placement targets that remain after region precomposition.
  let mut targets = Vec::new();
  for (index, timeline) in timelines.iter().enumerate() {
    context.check()?;
    let mut selected = BTreeMap::new();
    for frame in &timeline.frames {
      for (object, state) in &frame.states {
        if let Some(reason) = reason_for(state, morphs, texts) {
          selected.entry(*object).or_insert(reason);
        }
      }
    }
    for (object, reason) in selected {
      let Some((first, last)) = lifetime(timeline, object) else {
        continue;
      };
      let state = timeline
        .frames
        .get(first.saturating_sub(1) as usize)
        .and_then(|frame| frame.states.get(&object))
        .ok_or_else(|| error(Phase::Filter, object, "sampled object has no first state"))?;
      if state.clip_depth.is_some() {
        return Err(error(
          Phase::Filter,
          format!("timeline={} object={object}", timeline.id),
          "mask placements still require the mask-range sampler",
        ));
      }
      if let Some(mask) = state.mask {
        if timeline
          .objects
          .get(&mask)
          .is_some_and(|mask| mask.timeline)
        {
          return Err(error(
            Phase::Filter,
            format!("timeline={} object={object}", timeline.id),
            "content inside an animated mask still requires the mask-range sampler",
          ));
        }
      }
      if timeline
        .objects
        .get(&object)
        .is_some_and(|object| object.name.is_some())
      {
        return Err(error(
          Phase::Filter,
          format!("timeline={} object={object}", timeline.id),
          "named sampled placements need explicit name transfer",
        ));
      }
      targets.push((index, timeline.id, object, reason, first, last));
    }
  }

  for (index, timeline_id, object, reason, first, last) in targets {
    context.check()?;
    let Some(tags) = timeline_tags.get(&timeline_id).copied() else {
      continue;
    };
    let frame_count = last
      .checked_sub(first)
      .and_then(|value| value.checked_add(1))
      .ok_or_else(|| {
        error(
          Phase::Timeline,
          timeline_id,
          "sampling frame range overflow",
        )
      })?;
    if frame_count > u32::from(u16::MAX) {
      return Err(error(
        Phase::Timeline,
        timeline_id,
        "sampling frame range exceeds proxy sprite limit",
      ));
    }
    let proxy_character = allocate(used)?;
    let mut assets = Vec::new();
    for frame in first..=last {
      let asset = next_asset;
      next_asset = next_asset
        .checked_add(1)
        .ok_or_else(|| error(Phase::Filter, timeline_id, "sampled asset ID overflow"))?;
      let proxy_frame = u16::try_from(frame.saturating_sub(first).saturating_add(1))
        .map_err(|_| error(Phase::Filter, timeline_id, "proxy frame index overflow"))?;
      rasters.push(RasterRequest {
        character: asset,
        kind: RasterKind::SampledFrame {
          proxy_character,
          frame: proxy_frame,
          reason,
        },
      });
      assets.push(asset);
    }
    let timeline = timelines
      .get(index)
      .ok_or_else(|| error(Phase::Filter, timeline_id, "missing timeline"))?;
    let depth = timeline
      .frames
      .get(first.saturating_sub(1) as usize)
      .and_then(|frame| frame.states.get(&object))
      .map(|state| state.depth)
      .ok_or_else(|| error(Phase::Filter, object, "sampled object has no depth"))?;
    extras.push(proxy_sprite(
      tags,
      depth,
      depth,
      first,
      last,
      proxy_character,
    )?);
    let timeline = timelines
      .get_mut(index)
      .ok_or_else(|| error(Phase::Filter, timeline_id, "missing timeline"))?;
    lower_assets(
      timeline,
      &mut replacements,
      &assets,
      first,
      Scope::Object { object, depth },
      reason,
      proxy_character,
      &mut next_timeline,
      next_object,
      &mut records,
    )?;
    timeline.objects.remove(&object);
  }
  timelines.extend(replacements);
  timelines.sort_by_key(|timeline| timeline.id);
  rasters.sort_by_key(|raster| raster.character);
  Ok((extras, records))
}

/// Drop timelines that are not reachable from the selected root and raster
/// requests whose character no longer appears in a reachable object. Sampling
/// replaces whole subtrees, so this keeps the atlas budget proportional to the
/// rendered model instead of the discarded source library.
pub(crate) fn prune(timelines: &mut Vec<Timeline>, rasters: &mut Vec<RasterRequest>, root: u32) {
  let mut reachable = BTreeSet::new();
  let mut pending = vec![root];
  while let Some(id) = pending.pop() {
    if !reachable.insert(id) {
      continue;
    }
    if let Some(timeline) = timelines.iter().find(|timeline| timeline.id == id) {
      for object in timeline.objects.values() {
        if object.timeline {
          pending.push(object.character);
        }
      }
    }
  }
  timelines.retain(|timeline| reachable.contains(&timeline.id));
  let mut characters = BTreeSet::new();
  for timeline in timelines.iter_mut() {
    let mut referenced = BTreeSet::new();
    for frame in &timeline.frames {
      for (id, state) in &frame.states {
        referenced.insert(*id);
        if let Some(mask) = state.mask {
          referenced.insert(mask);
        }
      }
    }
    timeline.objects.retain(|id, _| referenced.contains(id));
    for object in timeline.objects.values() {
      if !object.timeline {
        characters.insert(object.character);
      }
    }
  }
  rasters.retain(|raster| characters.contains(&raster.character));
}
