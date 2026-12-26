use crate::BakePhase as Phase;
mod properties;
mod timeline;
use crate::{
  error,
  scripts::{self, Action},
  sha256,
  xml::{self, Node},
  BakeContext, BakeOptions, ConversionNotice, FilterPolicy, Result, SamplingReason, SamplingRecord,
  SourceBlendMode, SourceBlendPlacement, SourceInput,
};
use properties::finite;
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};

#[derive(Debug, Clone, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum RasterKind {
  Shape {
    origin: [f32; 2],
    width: f32,
    height: f32,
  },
  Bitmap,
  FilteredShape {
    proxy_character: u16,
    origin: [f32; 2],
    width: f32,
    height: f32,
  },
  /// One frame of a contextual proxy sprite. The raster adapter writes the
  /// measured display rectangle into `geometry.json`; the atlas packer uses it
  /// for pivot/registration instead of source shape bounds.
  SampledFrame {
    proxy_character: u16,
    frame: u16,
    reason: SamplingReason,
  },
}
#[derive(Debug, Clone, Serialize)]
pub struct RasterRequest {
  pub character: u32,
  #[serde(flatten)]
  pub kind: RasterKind,
}
#[derive(Debug, Clone, Serialize)]
pub struct BakePlan {
  pub(crate) options: BakeOptions,
  pub(crate) fps: u8,
  pub(crate) stage: [u16; 2],
  pub(crate) background: Option<[u8; 4]>,
  pub(crate) rasters: Vec<RasterRequest>,
  pub(crate) timeline_count: usize,
  pub(crate) source_xml_sha256: String,
  pub(crate) source_scripts_sha256: String,
  pub(crate) notices: Vec<ConversionNotice>,
  pub(crate) source_blends: Vec<SourceBlendPlacement>,
  pub(crate) samplings: Vec<SamplingRecord>,
  #[serde(skip)]
  pub(crate) timelines: Vec<Timeline>,
  #[serde(skip)]
  pub(crate) xml_sha: String,
  #[serde(skip)]
  pub(crate) scripts_sha: String,
  #[serde(skip)]
  pub(crate) filter_proxy_xml: Option<String>,
}
impl BakePlan {
  pub fn raster_requests(&self) -> &[RasterRequest] {
    &self.rasters
  }
  pub fn options(&self) -> &BakeOptions {
    &self.options
  }
  pub fn filter_proxy_xml(&self) -> Option<&str> {
    self.filter_proxy_xml.as_deref()
  }
}
#[derive(Debug, Clone)]
pub(crate) struct Timeline {
  pub id: u32,
  pub linkage: Option<String>,
  pub labels: Vec<(String, u32)>,
  pub frames: Vec<Frame>,
  pub objects: BTreeMap<u32, Object>,
}
#[derive(Debug, Clone)]
pub(crate) struct Object {
  pub character: u32,
  pub timeline: bool,
  pub is_mask: bool,
  pub name: Option<String>,
}
#[derive(Debug, Clone)]
pub(crate) struct Frame {
  pub states: BTreeMap<u32, Placement>,
  pub actions: Vec<Action>,
}
#[derive(Debug, Clone, PartialEq, Serialize)]
pub(crate) struct Color {
  pub mult: [f32; 4],
  pub add: [f32; 4],
}
impl Default for Color {
  fn default() -> Self {
    Self {
      mult: [1.0; 4],
      add: [0.0; 4],
    }
  }
}
#[derive(Debug, Clone, PartialEq, Serialize)]
pub(crate) enum Filter {
  Blur {
    x: f32,
    y: f32,
    passes: u8,
  },
  Glow {
    color: [u8; 4],
    x: f32,
    y: f32,
    strength: f32,
    inner: bool,
    knockout: bool,
    passes: u8,
  },
  Shadow {
    color: [u8; 4],
    x: f32,
    y: f32,
    angle: f32,
    distance: f32,
    strength: f32,
    inner: bool,
    knockout: bool,
    passes: u8,
  },
  ColorMatrix([f32; 20]),
  /// A source filter that the native GAF writer cannot express. The node is
  /// preserved verbatim for proxy sampling; it never reaches the GAF encoder.
  Raw(RawFilter),
}
#[derive(Debug, Clone, PartialEq, Serialize)]
pub(crate) struct RawFilter {
  pub name: String,
  pub attrs: BTreeMap<String, String>,
  pub text: String,
  pub children: Vec<RawFilter>,
}
impl RawFilter {
  pub(crate) fn from_node(node: &Node) -> Self {
    Self {
      name: node.name.clone(),
      attrs: node.attrs.clone(),
      text: node.text.clone(),
      children: node.children.iter().map(Self::from_node).collect(),
    }
  }
  pub(crate) fn to_node(&self) -> Node {
    Node {
      name: self.name.clone(),
      attrs: self.attrs.clone(),
      text: self.text.clone(),
      children: self.children.iter().map(Self::to_node).collect(),
    }
  }
}
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Placement {
  pub object: u32,
  pub character: u32,
  pub depth: i32,
  pub matrix: [f32; 6],
  pub color: Color,
  pub filters: Vec<Filter>,
  pub clip_depth: Option<i32>,
  pub mask: Option<u32>,
  pub isolated_layer: bool,
  pub source_blend: Option<SourceBlendMode>,
  /// Flash blend mode 11 (alpha). It has no GAF counterpart and must be
  /// precomposed together with its backdrop.
  pub alpha_blend: bool,
  /// SWF morph ratio. `None` means the source did not carry a ratio term.
  pub ratio: Option<u16>,
}
fn definitions<'a>(node: &'a Node, result: &mut BTreeMap<u32, &'a Node>) -> Result<()> {
  if node.name == "item" {
    if let Some(kind) = node.attrs.get("type") {
      let key = if kind == "DefineSpriteTag" {
        Some("spriteId")
      } else if kind.starts_with("DefineShape") {
        Some("shapeId")
      } else if kind.starts_with("DefineBits") {
        Some("characterID")
      } else if kind.starts_with("DefineMorphShape") {
        Some("characterId")
      } else if kind.starts_with("DefineText") || kind == "DefineEditTextTag" {
        Some("characterID")
      } else if kind.starts_with("DefineButton") {
        Some("buttonId")
      } else {
        None
      };
      if let Some(key) = key {
        let ident: u32 = node.number(key)?;
        if result.insert(ident, node).is_some() {
          return Err(error(
            Phase::Source,
            ident,
            "duplicate character definition",
          ));
        }
      }
    }
  }
  for child in &node.children {
    definitions(child, result)?;
  }
  Ok(())
}

/// Read the selected library symbol and its transitive definitions. Unreachable
/// test UI or unrelated library content does not become an animation dependency.
///
/// Source blend is part of the persisted display-list state, so an object may
/// legitimately switch modes or return to normal during its life (for example a
/// hit-flash). One placement is emitted per contiguous run of the same
/// non-normal mode; the GAF adapter applies the mode only in those frames.
fn collect_source_blends(timelines: &[Timeline]) -> Result<Vec<SourceBlendPlacement>> {
  let mut runs = Vec::new();
  for timeline in timelines {
    let mut lifetime = BTreeMap::<u32, (u32, u32)>::new();
    for (index, frame) in timeline.frames.iter().enumerate() {
      let frame_number = u32::try_from(index + 1)
        .map_err(|_| error(Phase::Timeline, timeline.id, "frame index overflow"))?;
      for object in frame.states.keys() {
        lifetime
          .entry(*object)
          .and_modify(|range| range.1 = frame_number)
          .or_insert((frame_number, frame_number));
      }
    }
    let mut open = BTreeMap::<u32, (SourceBlendMode, u32, u32)>::new();
    for (index, frame) in timeline.frames.iter().enumerate() {
      let frame_number = u32::try_from(index + 1)
        .map_err(|_| error(Phase::Timeline, timeline.id, "frame index overflow"))?;
      for (object, state) in &frame.states {
        match state.source_blend {
          Some(mode) => match open.get_mut(object) {
            Some((open_mode, _first, last)) if *open_mode == mode => *last = frame_number,
            Some((open_mode, first, last)) => {
              runs.push(SourceBlendPlacement {
                timeline: timeline.id,
                object: *object,
                mode: *open_mode,
                frames: blend_range(lifetime.get(object).copied(), *first, *last),
              });
              open.insert(*object, (mode, frame_number, frame_number));
            }
            None => {
              open.insert(*object, (mode, frame_number, frame_number));
            }
          },
          None => {
            if let Some((mode, first, last)) = open.remove(object) {
              runs.push(SourceBlendPlacement {
                timeline: timeline.id,
                object: *object,
                mode,
                frames: blend_range(lifetime.get(object).copied(), first, last),
              });
            }
          }
        }
      }
    }
    for (object, (mode, first, last)) in open {
      runs.push(SourceBlendPlacement {
        timeline: timeline.id,
        object,
        mode,
        frames: blend_range(lifetime.get(&object).copied(), first, last),
      });
    }
  }
  runs.sort_by_key(|run| (run.timeline, run.object, run.frames.map(|f| f.first_frame)));
  Ok(runs)
}

/// A run covering the object's whole observed life is a constant blend; keep
/// the compact representation so existing manifests stay byte-compatible.
fn blend_range(
  lifetime: Option<(u32, u32)>,
  first: u32,
  last: u32,
) -> Option<crate::SourceBlendFrames> {
  match lifetime {
    Some((first_frame, last_frame)) if first_frame == first && last_frame == last => None,
    _ => Some(crate::SourceBlendFrames {
      first_frame: first,
      last_frame: last,
    }),
  }
}

/// A one-frame sprite with a single identity placement of a non-timeline
/// character is visually equivalent to that character. Flash authors commonly
/// wrap a mask shape in such a sprite; GAF masks are static shapes, so resolve
/// the wrapper on the mask instance instead of forcing local precomposition.
/// The wrapper's other uses keep their own timeline definition.
fn unwrap_static_mask_wrappers(timelines: &mut [Timeline]) -> Result<()> {
  fn wrapper_character(timeline: &Timeline) -> Option<u32> {
    if timeline.frames.len() != 1 || timeline.linkage.is_some() || !timeline.labels.is_empty() {
      return None;
    }
    let frame = timeline.frames.first()?;
    if !frame.actions.is_empty() || frame.states.len() != 1 {
      return None;
    }
    let state = frame.states.values().next()?;
    if state.matrix != [1.0, 0.0, 0.0, 1.0, 0.0, 0.0]
      || state.color != Color::default()
      || !state.filters.is_empty()
      || state.clip_depth.is_some()
      || state.mask.is_some()
      || state.isolated_layer
      || state.source_blend.is_some()
      || state.alpha_blend
      || state.ratio.is_some()
    {
      return None;
    }
    Some(state.character)
  }
  let indices: BTreeMap<u32, usize> = timelines
    .iter()
    .enumerate()
    .map(|(index, timeline)| (timeline.id, index))
    .collect();
  let mut updates = Vec::new();
  for (index, timeline) in timelines.iter().enumerate() {
    for (object_id, object) in &timeline.objects {
      if !object.is_mask {
        continue;
      }
      let characters: BTreeSet<u32> = timeline
        .frames
        .iter()
        .filter_map(|frame| frame.states.get(object_id))
        .map(|state| state.character)
        .collect();
      if characters.len() != 1 || !characters.contains(&object.character) {
        continue;
      }
      let mut character = object.character;
      let mut resolved = false;
      let mut seen = BTreeSet::new();
      for _ in 0..16 {
        if !seen.insert(character) {
          break;
        }
        let Some(&wrapper) = indices.get(&character) else {
          break;
        };
        let Some(next) = wrapper_character(
          timelines
            .get(wrapper)
            .ok_or_else(|| error(Phase::Timeline, character, "missing wrapper timeline"))?,
        ) else {
          break;
        };
        character = next;
        resolved = true;
      }
      if resolved {
        updates.push((index, *object_id, character));
      }
    }
  }
  for (index, object_id, character) in updates {
    let timeline = timelines
      .get_mut(index)
      .ok_or_else(|| error(Phase::Timeline, object_id, "missing mask timeline"))?;
    let object = timeline
      .objects
      .get_mut(&object_id)
      .ok_or_else(|| error(Phase::Timeline, object_id, "missing mask object"))?;
    object.character = character;
    object.timeline = false;
    for frame in &mut timeline.frames {
      if let Some(state) = frame.states.get_mut(&object_id) {
        state.character = character;
      }
    }
  }
  Ok(())
}

pub fn inspect(
  input: SourceInput<'_>,
  options: BakeOptions,
  context: &BakeContext<'_>,
) -> Result<BakePlan> {
  options.validate()?;
  context.check()?;
  let max_xml_bytes = usize::try_from(options.max_xml_bytes)
    .map_err(|_| error(Phase::Options, "max_xml_bytes", "exceeds platform size"))?;
  let root = xml::parse(input.xml, max_xml_bytes, context)?;
  if root.name != "swf" || root.attr("type")? != "SWF" {
    return Err(error(Phase::Source, "XML", "expected FFDec SWF XML"));
  }
  if root.attr("_xmlExportMajor")? != "2" || root.attr("_xmlExportMinor")? != "2" {
    return Err(error(
      Phase::Source,
      "XML",
      "unsupported FFDec XML schema; expected 2.2",
    ));
  }
  let fps: f32 = finite(&root, "frameRate")?;
  if fps.fract() != 0.0 || !(1.0..=120.0).contains(&fps) {
    return Err(error(
      Phase::Source,
      fps,
      "GAF stage requires integral FPS in 1..120",
    ));
  }
  let rect = root.child("displayRect")?;
  let width = ((finite(rect, "Xmax")? - finite(rect, "Xmin")?) / 20.0).ceil();
  let height = ((finite(rect, "Ymax")? - finite(rect, "Ymin")?) / 20.0).ceil();
  if !(1.0..=65535.0).contains(&width) || !(1.0..=65535.0).contains(&height) {
    return Err(error(Phase::Source, "stage", "invalid stage dimensions"));
  }
  let tags = root.child("tags")?;
  let mut background = None;
  for tag in &tags.children {
    if tag.kind()? == "SetBackgroundColorTag" {
      let color = tag.child("backgroundColor")?;
      let value = [
        color.number("red")?,
        color.number("green")?,
        color.number("blue")?,
        255u8,
      ];
      if background.is_some_and(|previous| previous != value) {
        return Err(error(
          Phase::Source,
          "stage",
          "animated background color is not a static GAF stage",
        ));
      }
      background = Some(value);
    }
  }
  let mut definitions_map = BTreeMap::new();
  definitions(tags, &mut definitions_map)?;
  if definitions_map.len() > 10_000 {
    return Err(error(Phase::Source, "library", "character budget exceeded"));
  }
  let mut classes = BTreeMap::new();
  for tag in &tags.children {
    if tag.kind()? == "SymbolClassTag" {
      let ids = &tag.child("tags")?.children;
      let names = &tag.child("names")?.children;
      if ids.len() != names.len() {
        return Err(error(
          Phase::Source,
          "SymbolClass",
          "ID/name cardinality mismatch",
        ));
      }
      for (id, name) in ids.iter().zip(names) {
        let ident: u32 = id
          .text
          .parse()
          .map_err(|_| error(Phase::Source, &id.text, "invalid SymbolClass ID"))?;
        if classes.insert(ident, name.text.clone()).is_some() {
          return Err(error(Phase::Source, ident, "duplicate SymbolClass"));
        }
      }
    }
  }
  let roots: Vec<_> = classes
    .iter()
    .filter(|(_, name)| **name == options.linkage)
    .map(|(id, _)| *id)
    .collect();
  let [root_id] = roots.as_slice() else {
    return Err(error(
      Phase::Source,
      &options.linkage,
      format!(
        "expected one library linkage; found {}; available: {:?}",
        roots.len(),
        classes.values().collect::<Vec<_>>()
      ),
    ));
  };
  let mut pending = vec![*root_id];
  let mut visited = BTreeSet::new();
  let mut timelines = Vec::new();
  let mut timeline_tags = BTreeMap::new();
  let mut rasters = Vec::new();
  let mut next_object = 1;
  let mut state_count = 0usize;
  let mut selected_scripts = BTreeMap::new();
  while let Some(ident) = pending.pop() {
    context.check()?;
    if !visited.insert(ident) {
      continue;
    }
    let node = if ident == 0 {
      &root
    } else {
      definitions_map
        .get(&ident)
        .copied()
        .ok_or_else(|| error(Phase::Source, ident, "referenced character is undefined"))?
    };
    let kind = if ident == 0 {
      "DefineSpriteTag"
    } else {
      node.kind()?
    };
    match kind {
      "DefineSpriteTag" => {
        let count: u32 = node.number("frameCount")?;
        if !(1..=10_000).contains(&count) {
          return Err(error(
            Phase::Timeline,
            ident,
            "frame count outside 1..10000",
          ));
        }
        let actions = if let Some(class) = classes.get(&ident) {
          let source = input
            .scripts
            .get(class)
            .ok_or_else(|| error(Phase::Script, class, "missing exported class source"))?;
          selected_scripts.insert(class.clone(), source.clone());
          scripts::compile(source, class, count)?
        } else {
          BTreeMap::new()
        };
        let subtags = node.child(if ident == 0 { "tags" } else { "subTags" })?;
        timeline_tags.insert(ident, subtags);
        let timeline = timeline::compile(
          ident,
          subtags,
          count,
          actions,
          classes.get(&ident).cloned(),
          &definitions_map,
          &mut next_object,
          &mut state_count,
          context,
          options.filter_policy,
          &options.linkage,
          options.full_timeline_sequence.as_deref(),
        )?;
        pending.extend(timeline.objects.values().map(|object| object.character));
        timelines.push(timeline);
      }
      "DefineShapeTag" | "DefineShape2Tag" | "DefineShape3Tag" | "DefineShape4Tag" => {
        let bounds = node.child("shapeBounds")?;
        let x = finite(bounds, "Xmin")? / 20.0;
        let y = finite(bounds, "Ymin")? / 20.0;
        let width = finite(bounds, "Xmax")? / 20.0 - x;
        let height = finite(bounds, "Ymax")? / 20.0 - y;
        if width <= 0.0 || height <= 0.0 {
          return Err(error(Phase::Shape, ident, "empty shape bounds"));
        }
        rasters.push(RasterRequest {
          character: ident,
          kind: RasterKind::Shape {
            origin: [x, y],
            width,
            height,
          },
        });
      }
      kind if kind.starts_with("DefineBits") => rasters.push(RasterRequest {
        character: ident,
        kind: RasterKind::Bitmap,
      }),
      // A morph shape has no GAF representation. Its placements are sampled
      // per frame by the contextual materializer; the definition itself is
      // retained in the proxy XML so FFDec can interpolate it.
      kind if kind.starts_with("DefineMorphShape") => {}
      // Live text is likewise rendered per placement frame from the proxy.
      kind if kind.starts_with("DefineText") || kind.starts_with("DefineEditText") => {}
      _ => {
        return Err(error(
          Phase::Source,
          ident,
          format!("{kind} needs an additional typed raster adapter"),
        ))
      }
    }
  }
  timelines.sort_by_key(|timeline| timeline.id);
  rasters.sort_by_key(|raster| raster.character);
  unwrap_static_mask_wrappers(&mut timelines)?;
  // A cyclic library graph cannot be expanded safely by the GAF player.
  fn visit(
    id: u32,
    graph: &BTreeMap<u32, Vec<u32>>,
    stack: &mut BTreeSet<u32>,
    done: &mut BTreeSet<u32>,
  ) -> Result<()> {
    if done.contains(&id) {
      return Ok(());
    }
    if stack.len() > 32 || !stack.insert(id) {
      return Err(error(Phase::Source, id, "cyclic/deep timeline graph"));
    }
    if let Some(children) = graph.get(&id) {
      for child in children {
        visit(*child, graph, stack, done)?;
      }
    }
    stack.remove(&id);
    done.insert(id);
    Ok(())
  }
  let graph = timelines
    .iter()
    .map(|t| {
      (
        t.id,
        t.objects
          .values()
          .filter(|o| o.timeline)
          .map(|o| o.character)
          .collect(),
      )
    })
    .collect();
  visit(*root_id, &graph, &mut BTreeSet::new(), &mut BTreeSet::new())?;
  let morphs: BTreeSet<u32> = definitions_map
    .iter()
    .filter(|(_, node)| {
      node
        .attrs
        .get("type")
        .is_some_and(|kind| kind.starts_with("DefineMorphShape"))
    })
    .map(|(id, _)| *id)
    .collect();
  // Live text has no GAF element. Its placements are sampled from the proxy
  // document like morph shapes; the definition itself is retained there.
  let texts: BTreeSet<u32> = definitions_map
    .iter()
    .filter(|(_, node)| {
      node
        .attrs
        .get("type")
        .is_some_and(|kind| kind.starts_with("DefineText") || kind.starts_with("DefineEditText"))
    })
    .map(|(id, _)| *id)
    .collect();
  let mut proxy_definitions = BTreeMap::new();
  let mut proxy_used = BTreeSet::new();
  crate::filter_bake::proxy::collect(&root, &mut proxy_definitions, &mut proxy_used)?;
  let mut proxy_extras = Vec::new();
  let mut samplings = Vec::new();
  match options.filter_policy {
    FilterPolicy::Strict => {
      proxy_extras.extend(crate::filter_bake::lower(
        &mut timelines,
        &mut rasters,
        &mut next_object,
        &proxy_definitions,
        &mut proxy_used,
        FilterPolicy::Strict,
        context,
      )?);
    }
    FilterPolicy::Contextual => {
      proxy_extras.extend(crate::filter_bake::lower(
        &mut timelines,
        &mut rasters,
        &mut next_object,
        &proxy_definitions,
        &mut proxy_used,
        FilterPolicy::Contextual,
        context,
      )?);
      let (sampling_extras, records) = crate::sampling::lower(
        &mut timelines,
        &mut rasters,
        &mut next_object,
        &mut proxy_used,
        &morphs,
        &texts,
        &timeline_tags,
        options.precompose_source_blends,
        context,
      )?;
      proxy_extras.extend(sampling_extras);
      samplings = records;
    }
    FilterPolicy::NativeGaf => {}
  }
  if options.filter_policy == FilterPolicy::Contextual {
    // Sampling replaces whole subtrees; keep only timelines and rasters that
    // the selected root can still reach so discarded source libraries do not
    // consume the atlas budget.
    crate::sampling::prune(&mut timelines, &mut rasters, *root_id);
  }
  let filter_proxy_xml =
    crate::filter_bake::proxy_xml(&root, &proxy_extras, options.max_xml_bytes)?;
  let source_blends = collect_source_blends(&timelines)?;
  // Flash Layer can be omitted only when isolation has one drawable leaf. OVER
  // over a single source is unchanged; multi-part groups require precomposition.
  fn leaves(id: u32, timelines: &[Timeline], cached: &mut BTreeMap<u32, usize>) -> usize {
    if let Some(count) = cached.get(&id) {
      return *count;
    }
    let count = if let Some(timeline) = timelines.iter().find(|t| t.id == id) {
      timeline
        .frames
        .iter()
        .map(|frame| {
          frame
            .states
            .values()
            .filter(|state| {
              timeline
                .objects
                .get(&state.object)
                .is_some_and(|object| !object.is_mask)
            })
            .map(|state| leaves(state.character, timelines, cached))
            .sum::<usize>()
        })
        .max()
        .unwrap_or(0)
    } else {
      1
    };
    let count = count.min(2);
    cached.insert(id, count);
    count
  }
  let mut leaf_counts = BTreeMap::new();
  let mut notices = Vec::new();
  // A native-gaf bundle can carry the same runtime approximation on thousands
  // of placements (3353 has more than the old 4096 per-object notice budget).
  // Record one notice per timeline/filter feature instead of per object so the
  // bake manifest stays bounded without hiding the approximation.
  let mut noted_groups = BTreeSet::new();
  let mut noted_quality = BTreeSet::new();
  let mut noted_runtime = BTreeSet::new();
  for timeline in &timelines {
    for (index, frame) in timeline.frames.iter().enumerate() {
      context.check()?;
      for state in frame.states.values() {
        let multipart = leaves(state.character, &timelines, &mut leaf_counts) > 1;
        if !state.filters.is_empty() && multipart {
          if options.filter_policy == FilterPolicy::Strict {
            return Err(error(Phase::Filter,format!("{}/{}/{}",timeline.id,index+1,state.object),"multi-part group filters require local precomposition; native-gaf policy explicitly permits runtime approximation"));
          }
          if noted_groups.insert(timeline.id) {
            notices.push(ConversionNotice::GroupFilter {
              timeline: timeline.id,
              object: state.object,
              frame: index as u32 + 1,
            });
          }
        }
        for (filter_index, filter) in state.filters.iter().enumerate() {
          if !(filter_index == 0 && matches!(filter, Filter::ColorMatrix(_)))
            && noted_runtime.insert((timeline.id, filter_index))
          {
            notices.push(ConversionNotice::RuntimeFilter {
              timeline: timeline.id,
              object: state.object,
              frame: index as u32 + 1,
              filter_index,
            });
          }
          let passes = match filter {
            Filter::Blur { passes, .. }
            | Filter::Glow { passes, .. }
            | Filter::Shadow { passes, .. } => *passes,
            Filter::ColorMatrix(_) => 1,
            Filter::Raw(_) => 1,
          };
          if passes != 1 && noted_quality.insert((timeline.id, filter_index, passes)) {
            notices.push(ConversionNotice::FilterQuality {
              timeline: timeline.id,
              object: state.object,
              frame: index as u32 + 1,
              filter_index,
              source_passes: passes,
            });
          }
        }
        if notices.len() > 4096 {
          return Err(error(
            Phase::Filter,
            timeline.id,
            "compatibility notice budget exceeded",
          ));
        }
        if state.isolated_layer && multipart && options.filter_policy != FilterPolicy::Contextual {
          return Err(error(
            Phase::Timeline,
            format!("{}/{}/{:?}", timeline.id, index + 1, state.depth),
            "multi-part Layer blend requires local precomposition",
          ));
        }
        if options.filter_policy == FilterPolicy::Contextual {
          if state.color.mult.get(3).is_some_and(|alpha| *alpha < 0.0) {
            return Err(error(
              Phase::Filter,
              format!("{}/{}/{}", timeline.id, index + 1, state.object),
              "contextual sampling did not materialize negative alpha",
            ));
          }
          if morphs.contains(&state.character) {
            return Err(error(
              Phase::Filter,
              format!("{}/{}/{}", timeline.id, index + 1, state.object),
              "contextual sampling did not materialize a morph shape",
            ));
          }
          if texts.contains(&state.character) {
            return Err(error(
              Phase::Filter,
              format!("{}/{}/{}", timeline.id, index + 1, state.object),
              "contextual sampling did not materialize a text character",
            ));
          }
          if state
            .filters
            .iter()
            .any(|filter| !matches!(filter, Filter::ColorMatrix(_)))
          {
            return Err(error(
              Phase::Filter,
              format!("{}/{}/{}", timeline.id, index + 1, state.object),
              "contextual sampling did not materialize a source filter",
            ));
          }
          if state.mask.is_some_and(|mask| {
            timeline
              .objects
              .get(&mask)
              .is_some_and(|object| object.timeline)
          }) {
            return Err(error(
              Phase::Filter,
              format!("{}/{}/{}", timeline.id, index + 1, state.object),
              "contextual sampling did not materialize an animated mask",
            ));
          }
        }
      }
    }
  }
  let scripts_bytes = serde_json::to_vec(&selected_scripts)
    .map_err(|e| error(Phase::Source, "script inventory", e))?;
  let xml_sha = sha256(input.xml.as_bytes());
  let scripts_sha = sha256(&scripts_bytes);
  Ok(BakePlan {
    options,
    fps: fps as u8,
    stage: [width as u16, height as u16],
    background,
    timeline_count: timelines.len(),
    timelines,
    rasters,
    source_xml_sha256: xml_sha.clone(),
    source_scripts_sha256: scripts_sha.clone(),
    xml_sha,
    scripts_sha,
    notices,
    source_blends,
    samplings,
    filter_proxy_xml,
  })
}
