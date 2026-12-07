//! GAF 5.9 tagged wire output, verified by the existing production decoder.
use crate::BakePhase as Phase;
use crate::{
  atlas::Packed,
  error,
  scripts::Action,
  source::{BakePlan, Filter, Placement, Timeline},
  BakeContext, Result,
};
use flate2::{write::ZlibEncoder, Compression};
use std::{collections::BTreeMap, io::Write};

struct Bytes(Vec<u8>);
impl Bytes {
  fn new() -> Self {
    Self(Vec::new())
  }
  fn u8(&mut self, value: u8) {
    self.0.push(value);
  }
  fn u16(&mut self, value: u16) {
    self.0.extend(value.to_le_bytes());
  }
  fn u32(&mut self, value: u32) {
    self.0.extend(value.to_le_bytes());
  }
  fn i32(&mut self, value: i32) {
    self.0.extend(value.to_le_bytes());
  }
  fn floats(&mut self, values: impl IntoIterator<Item = f32>) {
    for value in values {
      self.0.extend(value.to_le_bytes());
    }
  }
  fn string(&mut self, value: &str) -> Result<()> {
    self.u16(u16::try_from(value.len()).map_err(|e| error(Phase::Encode, value, e))?);
    self.0.extend(value.as_bytes());
    Ok(())
  }
  fn count(&mut self, count: usize) -> Result<()> {
    self.u32(u32::try_from(count).map_err(|e| error(Phase::Encode, "count", e))?);
    Ok(())
  }
  fn tag(&mut self, id: u16, body: Self) -> Result<()> {
    self.u16(id);
    self.count(body.0.len())?;
    self.0.extend(body.0);
    if self.0.len() > 32 * 1024 * 1024 {
      return Err(error(
        Phase::Encode,
        "GAF",
        "uncompressed model exceeds 32 MiB",
      ));
    }
    Ok(())
  }
}
fn effect(out: &mut Bytes, filter: &Filter) -> Result<()> {
  fn color(out: &mut Bytes, rgba: &[u8; 4]) {
    let [r, g, b, a] = rgba;
    out.0.extend([*b, *g, *r, *a]);
  }
  match filter {
    Filter::Blur { x, y, .. } => {
      out.u32(1);
      out.floats([*x, *y]);
    }
    Filter::Glow {
      color: rgba,
      x,
      y,
      strength,
      inner,
      knockout,
      ..
    } => {
      out.u32(2);
      color(out, rgba);
      out.floats([*x, *y, *strength]);
      out.u8(u8::from(*inner));
      out.u8(u8::from(*knockout));
    }
    Filter::Shadow {
      color: rgba,
      x,
      y,
      angle,
      distance,
      strength,
      inner,
      knockout,
      ..
    } => {
      out.u32(0);
      color(out, rgba);
      out.floats([*x, *y, *angle, *distance, *strength]);
      out.u8(u8::from(*inner));
      out.u8(u8::from(*knockout));
    }
    Filter::ColorMatrix(values) => {
      out.u32(6);
      // Both SWF and GAF write a 4x5 matrix, including each row's offset.
      out.floats(*values);
    }
    Filter::Raw(raw) => {
      return Err(error(
        Phase::Encode,
        &raw.name,
        "raw source filter reached the GAF encoder; contextual sampling was not applied",
      ))
    }
  }
  Ok(())
}
fn state(out: &mut Bytes, id: u32, placement: Option<&Placement>) -> Result<()> {
  if let Some(value) = placement {
    let [r, g, b, a] = value.color.mult;
    let [ra, ga, ba, aa] = value.color.add;
    let tint = [r, g, b] != [1.0; 3] || value.color.add != [0.0; 4];
    out.u8(u8::from(tint));
    out.u8(u8::from(value.mask.is_some()));
    out.u8(u8::from(!value.filters.is_empty()));
    out.u32(id);
    out.i32(value.depth);
    out.floats([a]);
    out.floats(value.matrix);
    if tint {
      out.floats([aa, r, ra, g, ga, b, ba]);
    }
    if !value.filters.is_empty() {
      out.u8(u8::try_from(value.filters.len()).map_err(|e| error(Phase::Encode, id, e))?);
      for filter in &value.filters {
        effect(out, filter)?;
      }
    }
    if let Some(mask) = value.mask {
      out.u32(mask);
    }
  } else {
    out.0.extend([0, 0, 0]);
    out.u32(id);
    out.i32(0);
    out.floats([-1.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0]);
  }
  Ok(())
}
fn action(out: &mut Bytes, action: &Action) -> Result<()> {
  let (kind, parameters) = match action {
    Action::Stop => (0, Vec::new()),
    Action::Play => (1, Vec::new()),
    Action::GotoStop(frame) => (2, vec![frame.clone()]),
    Action::GotoPlay(frame) => (3, vec![frame.clone()]),
    Action::Dispatch {
      name,
      bubbles,
      cancelable,
    } => (
      4,
      vec![name.clone(), bubbles.to_string(), cancelable.to_string()],
    ),
  };
  out.u32(kind);
  out.string("")?;
  let mut args = Bytes::new();
  for value in parameters {
    args.string(&value)?;
  }
  out.count(args.0.len())?;
  out.0.extend(args.0);
  Ok(())
}

type Bounds = [f32; 4];
fn bounds(
  id: u32,
  plan: &BakePlan,
  packed: &Packed,
  cached: &mut BTreeMap<u32, Bounds>,
  depth: usize,
) -> Result<Bounds> {
  if let Some(value) = cached.get(&id) {
    return Ok(*value);
  }
  if depth > 32 {
    return Err(error(Phase::Encode, id, "bounds recursion limit"));
  }
  if let Some(element) = packed.elements.iter().find(|element| element.id == id) {
    let [x, y] = element.pivot;
    let [w, h] = element.size;
    let result = [
      -x / element.density,
      -y / element.density,
      (w as f32 - x) / element.density,
      (h as f32 - y) / element.density,
    ];
    cached.insert(id, result);
    return Ok(result);
  }
  let timeline = plan
    .timelines
    .iter()
    .find(|timeline| timeline.id == id)
    .ok_or_else(|| error(Phase::Encode, id, "missing bounds definition"))?;
  let mut min_x = f32::INFINITY;
  let mut min_y = f32::INFINITY;
  let mut max_x = f32::NEG_INFINITY;
  let mut max_y = f32::NEG_INFINITY;
  for state in timeline
    .frames
    .iter()
    .flat_map(|frame| frame.states.values())
  {
    let [x0, y0, x1, y1] = bounds(state.character, plan, packed, cached, depth + 1)?;
    let [a, b, c, d, tx, ty] = state.matrix;
    for x in [x0, x1] {
      for y in [y0, y1] {
        let px = a * x + c * y + tx;
        let py = b * x + d * y + ty;
        if !px.is_finite() || !py.is_finite() {
          return Err(error(Phase::Encode, id, "transformed bounds overflow"));
        }
        min_x = min_x.min(px);
        min_y = min_y.min(py);
        max_x = max_x.max(px);
        max_y = max_y.max(py);
      }
    }
  }
  let result = if min_x.is_finite() {
    [min_x, min_y, max_x, max_y]
  } else {
    [0.0; 4]
  };
  cached.insert(id, result);
  Ok(result)
}
fn timeline(value: &Timeline, bbox: Bounds, context: &BakeContext<'_>) -> Result<Bytes> {
  let mut body = Bytes::new();
  body.u32(value.id);
  body.count(value.frames.len())?;
  let [x0, y0, x1, y1] = bbox;
  body.floats([x0, y0, x1 - x0, y1 - y0, -x0, -y0]);
  body.u8(u8::from(value.linkage.is_some()));
  if let Some(name) = &value.linkage {
    body.string(name)?;
  }
  for (mask, tag) in [(false, 10), (true, 11)] {
    let mut objects = Bytes::new();
    let selected: Vec<_> = value
      .objects
      .iter()
      .filter(|(_, object)| object.is_mask == mask)
      .collect();
    objects.count(selected.len())?;
    for (id, object) in selected {
      objects.u32(*id);
      objects.u32(object.character);
      objects.u16(if object.timeline { 2 } else { 0 });
    }
    body.tag(tag, objects)?;
  }
  let names: Vec<_> = value
    .objects
    .iter()
    .filter_map(|(id, object)| object.name.as_ref().map(|name| (*id, name)))
    .collect();
  if !names.is_empty() {
    let mut data = Bytes::new();
    data.count(names.len())?;
    for (id, name) in names {
      data.u32(id);
      data.string(name)?;
    }
    body.tag(5, data)?;
  }
  if !value.labels.is_empty() {
    let mut labels = Bytes::new();
    labels.count(value.labels.len())?;
    for (index, (name, start)) in value.labels.iter().enumerate() {
      let end = value
        .labels
        .get(index + 1)
        .map(|(_, frame)| frame.saturating_sub(1))
        .unwrap_or(value.frames.len() as u32);
      labels.string(name)?;
      labels.u16(u16::try_from(*start).map_err(|e| error(Phase::Encode, name, e))?);
      labels.u16(u16::try_from(end).map_err(|e| error(Phase::Encode, name, e))?);
    }
    body.tag(6, labels)?;
  }
  let mut frames = Bytes::new();
  frames.count(value.frames.len())?;
  let mut previous = BTreeMap::new();
  for (index, frame) in value.frames.iter().enumerate() {
    context.check()?;
    let changed: Vec<_> = value
      .objects
      .keys()
      .filter(|id| {
        let current = frame.states.get(*id);
        if index == 0 {
          // Frame zero has no preceding display list: encoding a removal for
          // a not-yet-placed object would create a phantom state in every
          // later snapshot and inflate the decoder's expanded-state budget.
          current.is_some()
        } else {
          previous.get(*id) != current
        }
      })
      .copied()
      .collect();
    frames.u32(u32::try_from(index + 1).map_err(|e| error(Phase::Encode, value.id, e))?);
    frames.u8(u8::from(!changed.is_empty()));
    frames.u8(u8::from(!frame.actions.is_empty()));
    if !changed.is_empty() {
      frames.count(changed.len())?;
      for id in changed {
        state(&mut frames, id, frame.states.get(&id))?;
      }
    }
    if !frame.actions.is_empty() {
      frames.count(frame.actions.len())?;
      for item in &frame.actions {
        action(&mut frames, item)?;
      }
    }
    // A zero-alpha placement is an explicit retirement marker: the decoder
    // removes it from the snapshot, so it must not become the "previous" value
    // that turns into a real removal state on the following frame.
    previous = frame
      .states
      .iter()
      .filter(|(_, state)| state.color.mult.get(3).copied().unwrap_or(1.0) != 0.0)
      .map(|(id, state)| (*id, state.clone()))
      .collect();
    if frames.0.len() > 32 * 1024 * 1024 {
      return Err(error(Phase::Encode, value.id, "frame data exceeds budget"));
    }
  }
  body.tag(12, frames)?;
  body.tag(0, Bytes::new())?;
  Ok(body)
}
pub(crate) fn encode(
  plan: &BakePlan,
  packed: &Packed,
  context: &BakeContext<'_>,
) -> Result<Vec<u8>> {
  let mut payload = Bytes::new();
  payload.u32(1);
  payload.floats([plan.options.scale]);
  payload.u32(1);
  payload.floats([1.0]);
  let mut stage = Bytes::new();
  stage.u8(plan.fps);
  // SWF's omitted SetBackgroundColor defaults to white.
  let [r, g, b, a] = plan.background.unwrap_or([255; 4]);
  stage.0.extend([b, g, r, a]);
  let [width, height] = plan.stage;
  stage.u16(width);
  stage.u16(height);
  payload.tag(9, stage)?;
  let mut atlas = Bytes::new();
  atlas.floats([plan.options.scale]);
  atlas.u8(u8::try_from(packed.files.len()).map_err(|e| error(Phase::Encode, "atlases", e))?);
  for (index, file) in packed.files.iter().enumerate() {
    atlas.u32(u32::try_from(index).map_err(|e| error(Phase::Encode, "atlas", e))?);
    atlas.u8(1);
    atlas.string(&file.name)?;
    atlas.floats([1.0]);
  }
  atlas.count(packed.elements.len())?;
  for element in &packed.elements {
    atlas.floats(element.pivot);
    atlas.floats(element.origin.map(|x| x as f32));
    atlas.floats([element.density / plan.options.scale]);
    atlas.floats(element.size.map(|x| x as f32));
    atlas.u32(element.atlas);
    atlas.u32(element.id);
    atlas.u8(0);
  }
  payload.tag(8, atlas)?;
  let mut cache = BTreeMap::new();
  for value in &plan.timelines {
    let bbox = bounds(value.id, plan, packed, &mut cache, 0)?;
    payload.tag(13, timeline(value, bbox, context)?)?;
  }
  payload.tag(0, Bytes::new())?;
  context.check()?;
  let mut output = Bytes::new();
  output.u32(0x00474143);
  output.0.extend([5, 9]);
  output.count(payload.0.len() + 10)?;
  let mut compressor = ZlibEncoder::new(Vec::new(), Compression::best());
  compressor
    .write_all(&payload.0)
    .map_err(|e| error(Phase::Encode, "compression", e))?;
  output.0.extend(
    compressor
      .finish()
      .map_err(|e| error(Phase::Encode, "compression", e))?,
  );
  context.check()?;
  Ok(output.0)
}
