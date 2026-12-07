//! Materialize filters on stateless, single-shape graphics with the pinned
//! FFDec rasterizer. GAF/H5 consumes color matrices, not live blur/glow/shadow.
#[cfg(test)]
mod native_tests;
pub(crate) mod proxy;
use crate::source::{Color, Filter, Frame, Object, Placement, RasterKind, RasterRequest, Timeline};
use crate::{error, sha256, xml::Node, BakeContext, BakePhase as Phase, FilterPolicy, Result};
use proxy::{allocate, object_id, proxy, write_node};
use quick_xml::Writer;
use std::collections::{BTreeMap, BTreeSet};

fn static_leaf(
  id: u32,
  timelines: &[Timeline],
  shapes: &BTreeSet<u32>,
  cache: &mut BTreeMap<u32, Option<u32>>,
  context: &BakeContext<'_>,
) -> Result<Option<u32>> {
  context.check()?;
  if shapes.contains(&id) {
    return Ok(Some(id));
  }
  if let Some(value) = cache.get(&id) {
    return Ok(*value);
  }
  let value = if let Some(t) = timelines.iter().find(|t| t.id == id) {
    if t.frames.len() != 1 || !t.labels.is_empty() {
      None
    } else {
      let frame = t
        .frames
        .first()
        .ok_or_else(|| error(Phase::Filter, id, "missing static frame"))?;
      if !frame.actions.is_empty() || frame.states.len() != 1 {
        None
      } else {
        let p = frame
          .states
          .values()
          .next()
          .ok_or_else(|| error(Phase::Filter, id, "missing static placement"))?;
        if p.matrix != [1.0, 0.0, 0.0, 1.0, 0.0, 0.0]
          || p.color != Color::default()
          || !p.filters.is_empty()
          || p.source_blend.is_some()
          || p.alpha_blend
          || p.mask.is_some()
          || p.clip_depth.is_some()
          || t.objects.get(&p.object).is_some_and(|o| o.name.is_some())
        {
          None
        } else {
          static_leaf(p.character, timelines, shapes, cache, context)?
        }
      }
    }
  } else {
    None
  };
  cache.insert(id, value);
  Ok(value)
}

pub(crate) fn lower(
  timelines: &mut Vec<Timeline>,
  rasters: &mut Vec<RasterRequest>,
  next: &mut u32,
  definitions: &BTreeMap<u32, &Node>,
  used: &mut BTreeSet<u16>,
  policy: FilterPolicy,
  context: &BakeContext<'_>,
) -> Result<Vec<Node>> {
  let shapes: BTreeSet<_> = rasters
    .iter()
    .filter(|r| matches!(r.kind, RasterKind::Shape { .. }))
    .map(|r| r.character)
    .collect();
  let mut resolved = BTreeMap::new();
  for t in timelines.iter() {
    static_leaf(t.id, timelines, &shapes, &mut resolved, context)?;
  }
  let mut variants: BTreeMap<String, (u32, u32)> = BTreeMap::new();
  let mut wrappers = Vec::new();
  let mut extras = Vec::new();
  let mut cloned_nodes = 0usize;
  let mut cloned_bytes = 0usize;
  fn footprint(node: &Node) -> (usize, usize) {
    let mut nodes = 1usize;
    let mut bytes = node.name.len()
      + node.text.len()
      + node
        .attrs
        .iter()
        .map(|(k, v)| k.len() + v.len())
        .sum::<usize>();
    for child in &node.children {
      let (n, b) = footprint(child);
      nodes = nodes.saturating_add(n);
      bytes = bytes.saturating_add(b);
    }
    (nodes, bytes)
  }
  for timeline in timelines.iter_mut() {
    let original = timeline.objects.clone();
    let mut projected = original.clone();
    let mut bindings = BTreeMap::new();
    let mut active = BTreeSet::new();
    for (frame_index, frame) in timeline.frames.iter_mut().enumerate() {
      context.check()?;
      let mut states = BTreeMap::new();
      for (id, mut p) in std::mem::take(&mut frame.states) {
        let matrix_only = matches!(p.filters.as_slice(), [Filter::ColorMatrix(_)]);
        if !p.filters.is_empty() && !matrix_only {
          let has_matrix = p
            .filters
            .iter()
            .any(|filter| matches!(filter, Filter::ColorMatrix(_)));
          let static_chain = !p
            .filters
            .iter()
            .any(|filter| matches!(filter, Filter::Raw(_)))
            && !(has_matrix && p.filters.len() > 1);
          if !static_chain && policy == FilterPolicy::Contextual {
            // The contextual materializer owns this placement.
            active.insert(id);
            states.insert(id, p);
            continue;
          }
          if policy == FilterPolicy::Contextual
            && original.get(&id).is_some_and(|source| source.is_mask)
          {
            // A filtered mask has to be precomposed with its clipped range.
            active.insert(id);
            states.insert(id, p);
            continue;
          }
          if p.color.add.get(3).is_some_and(|alpha| *alpha != 0.0) {
            if policy == FilterPolicy::Contextual {
              active.insert(id);
              states.insert(id, p);
              continue;
            }
            return Err(error(
              Phase::Filter,
              id,
              "filtered alpha-add transforms require contextual masking",
            ));
          }
          let leaf = if shapes.contains(&p.character) {
            Some(p.character)
          } else {
            resolved.get(&p.character).copied().flatten()
          };
          let Some(leaf) = leaf else {
            if policy == FilterPolicy::Contextual {
              active.insert(id);
              states.insert(id, p);
              continue;
            }
            return Err(error(
              Phase::Filter,
              format!(
                "timeline={} frame={} object={} depth={} character={}",
                timeline.id,
                frame_index + 1,
                id,
                p.depth,
                p.character
              ),
              "filtered animated/multi-part graphic needs a contextual raster adapter",
            ));
          };
          let key = sha256(
            &serde_json::to_vec(&(leaf, &p.color, &p.filters))
              .map_err(|e| error(Phase::Filter, id, e))?,
          );
          let (asset, wrapper) = if let Some(ids) = variants.get(&key) {
            *ids
          } else {
            if variants.len() >= 4096 {
              return Err(error(Phase::Filter, id, "filtered raster budget exceeded"));
            }
            let index = u32::try_from(variants.len()).map_err(|e| error(Phase::Filter, id, e))?;
            let asset = 0x10000 + index;
            let wrapper = 0x20000 + index;
            let shape_id = allocate(used)?;
            let sprite_id = allocate(used)?;
            let shape = definitions
              .get(&leaf)
              .copied()
              .ok_or_else(|| error(Phase::Filter, leaf, "missing filter shape source"))?;
            let (nodes, bytes) = footprint(shape);
            cloned_nodes = cloned_nodes.saturating_add(nodes);
            cloned_bytes = cloned_bytes.saturating_add(bytes);
            if cloned_nodes > 250_000 || cloned_bytes > 32 * 1024 * 1024 {
              return Err(error(
                Phase::Filter,
                leaf,
                "filter proxy source budget exceeded",
              ));
            }
            let proxy = proxy(shape, shape_id, sprite_id, &p.color, &p.filters)?;
            rasters.push(RasterRequest {
              character: asset,
              kind: RasterKind::FilteredShape {
                proxy_character: sprite_id,
                origin: proxy.origin,
                width: proxy.width,
                height: proxy.height,
              },
            });
            extras.extend(proxy.nodes);
            let child_id = object_id(next)?;
            wrappers.push(Timeline {
              id: wrapper,
              linkage: None,
              labels: Vec::new(),
              objects: BTreeMap::from([(
                child_id,
                Object {
                  character: asset,
                  timeline: false,
                  is_mask: false,
                  name: None,
                },
              )]),
              frames: vec![Frame {
                states: BTreeMap::from([(
                  child_id,
                  Placement {
                    object: child_id,
                    character: asset,
                    depth: 1,
                    matrix: [1.0, 0.0, 0.0, 1.0, 0.0, 0.0],
                    color: Color::default(),
                    filters: Vec::new(),
                    clip_depth: None,
                    mask: None,
                    isolated_layer: false,
                    source_blend: None,
                    alpha_blend: false,
                    ratio: None,
                  },
                )]),
                actions: Vec::new(),
              }],
            });
            variants.insert(key, (asset, wrapper));
            (asset, wrapper)
          };
          let source = original
            .get(&id)
            .ok_or_else(|| error(Phase::Filter, id, "missing source object"))?;
          if source.is_mask {
            return Err(error(
              Phase::Filter,
              id,
              "filtered masks require contextual sampling",
            ));
          }
          let reference = if source.timeline { wrapper } else { asset };
          let projected_id = if let Some(id) = bindings.get(&(id, reference)) {
            *id
          } else {
            let new = object_id(next)?;
            bindings.insert((id, reference), new);
            let mut object = source.clone();
            object.character = reference;
            projected.insert(new, object);
            new
          };
          p.object = projected_id;
          p.character = reference;
          p.filters.clear();
          p.color = Color::default();
          active.insert(projected_id);
          states.insert(projected_id, p);
        } else {
          active.insert(id);
          states.insert(id, p);
        }
      }
      frame.states = states;
    }
    projected.retain(|id, _| active.contains(id));
    timeline.objects = projected;
  }
  if !extras.is_empty() {
    timelines.extend(wrappers);
    timelines.sort_by_key(|t| t.id);
    rasters.sort_by_key(|r| r.character);
  }
  Ok(extras)
}

/// Serialize the original XML with static-filter and contextual-sampling proxy
/// definitions appended to the root tag list. The proxy is the source document
/// plus appended wrappers, so its bound follows the accepted source size.
pub(crate) fn proxy_xml(
  root: &Node,
  extras: &[Node],
  max_source_bytes: u64,
) -> Result<Option<String>> {
  if extras.is_empty() {
    return Ok(None);
  }
  let mut writer = Writer::new(Vec::new());
  write_node(&mut writer, root, extras, 0)?;
  let bytes = writer.into_inner();
  let limit = max_source_bytes
    .saturating_mul(2)
    .min(256 * 1024 * 1024)
    .max(64 * 1024 * 1024);
  if bytes.len() as u64 > limit {
    return Err(error(
      Phase::Xml,
      "proxy",
      format!("proxy XML exceeds {limit} bytes"),
    ));
  }
  String::from_utf8(bytes)
    .map(Some)
    .map_err(|e| error(Phase::Xml, "proxy", e))
}
