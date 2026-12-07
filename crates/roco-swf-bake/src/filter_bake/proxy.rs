use crate::source::{Color, Filter};
use crate::{error, xml::Node, BakePhase as Phase, Result};
use quick_xml::{
  events::{BytesEnd, BytesStart, BytesText, Event},
  Writer,
};
use std::collections::{BTreeMap, BTreeSet};

fn node(
  name: &str,
  attrs: impl IntoIterator<Item = (String, String)>,
  children: Vec<Node>,
) -> Node {
  Node {
    name: name.into(),
    attrs: attrs.into_iter().collect(),
    text: String::new(),
    children,
  }
}
fn attrs(values: &[(&str, &str)]) -> BTreeMap<String, String> {
  values
    .iter()
    .map(|(k, v)| ((*k).into(), (*v).into()))
    .collect()
}
fn color_node(name: &str, color: [u8; 4]) -> Node {
  let [r, g, b, a] = color;
  node(
    name,
    [
      ("type".into(), "RGBA".into()),
      ("red".into(), r.to_string()),
      ("green".into(), g.to_string()),
      ("blue".into(), b.to_string()),
      ("alpha".into(), a.to_string()),
    ],
    vec![],
  )
}
fn filter_node(filter: &Filter) -> Result<Node> {
  let mut children = Vec::new();
  let mut values = BTreeMap::new();
  let (kind, x, y, passes) = match filter {
    Filter::Blur { x, y, passes } => ("BLURFILTER", *x, *y, *passes),
    Filter::Glow {
      color,
      x,
      y,
      strength,
      inner,
      knockout,
      passes,
    } => {
      children.push(color_node("glowColor", *color));
      values.extend([
        ("strength".into(), strength.to_string()),
        ("innerGlow".into(), inner.to_string()),
        ("knockout".into(), knockout.to_string()),
        ("compositeSource".into(), "true".into()),
      ]);
      ("GLOWFILTER", *x, *y, *passes)
    }
    Filter::Shadow {
      color,
      x,
      y,
      angle,
      distance,
      strength,
      inner,
      knockout,
      passes,
    } => {
      children.push(color_node("dropShadowColor", *color));
      values.extend([
        ("angle".into(), angle.to_string()),
        ("distance".into(), distance.to_string()),
        ("strength".into(), strength.to_string()),
        ("innerShadow".into(), inner.to_string()),
        ("knockout".into(), knockout.to_string()),
        ("compositeSource".into(), "true".into()),
      ]);
      ("DROPSHADOWFILTER", *x, *y, *passes)
    }
    Filter::ColorMatrix(values) => {
      let matrix = Node {
        name: "matrix".into(),
        attrs: BTreeMap::new(),
        text: String::new(),
        children: values
          .iter()
          .map(|value| Node {
            name: "item".into(),
            attrs: BTreeMap::new(),
            text: value.to_string(),
            children: Vec::new(),
          })
          .collect(),
      };
      return Ok(node(
        "item",
        [("type".into(), "COLORMATRIXFILTER".into())],
        vec![matrix],
      ));
    }
    Filter::Raw(raw) => return Ok(raw.to_node()),
  };
  values.extend([
    ("type".into(), kind.into()),
    ("blurX".into(), x.to_string()),
    ("blurY".into(), y.to_string()),
    ("passes".into(), passes.to_string()),
  ]);
  Ok(node("item", values, children))
}
fn bits(values: impl IntoIterator<Item = i64>) -> Result<u32> {
  let maximum = values
    .into_iter()
    .map(|value| {
      let magnitude = if value < 0 {
        value.saturating_neg().saturating_sub(1)
      } else {
        value
      };
      65 - magnitude.leading_zeros()
    })
    .max()
    .unwrap_or(1);
  if maximum > 31 {
    return Err(error(
      Phase::Filter,
      "bounds",
      "filter margin exceeds SWF coordinate range",
    ));
  }
  Ok(maximum)
}
fn source_color(color: &Color) -> Result<Node> {
  let mut values = attrs(&[
    ("type", "CXFORMWITHALPHA"),
    ("hasMultTerms", "true"),
    ("hasAddTerms", "true"),
  ]);
  let mut terms = Vec::new();
  for ((channel, mult), add) in ["red", "green", "blue", "alpha"]
    .into_iter()
    .zip(color.mult)
    .zip(color.add)
  {
    for (suffix, value) in [
      ("MultTerm", (mult * 256.0).round()),
      ("AddTerm", (add * 255.0).round()),
    ] {
      if !value.is_finite() || value.abs() > 32767.0 {
        return Err(error(
          Phase::Filter,
          channel,
          "color term exceeds SWF range",
        ));
      }
      let value = value as i64;
      terms.push(value);
      values.insert(format!("{channel}{suffix}"), value.to_string());
    }
  }
  values.insert("nbits".into(), bits(terms)?.to_string());
  Ok(node("colorTransform", values, vec![]))
}
pub(crate) fn collect<'a>(
  root: &'a Node,
  definitions: &mut BTreeMap<u32, &'a Node>,
  used: &mut BTreeSet<u16>,
) -> Result<()> {
  for (key, value) in &root.attrs {
    if [
      "characterId",
      "characterID",
      "shapeId",
      "spriteId",
      "fontId",
      "fontID",
      "buttonId",
      "soundId",
      "videoID",
    ]
    .contains(&key.as_str())
    {
      let id: u16 = value.parse().map_err(|e| {
        error(
          Phase::Filter,
          key,
          format!("invalid character {value:?}: {e}"),
        )
      })?;
      used.insert(id);
    }
  }
  if root
    .attrs
    .get("type")
    .is_some_and(|kind| kind.starts_with("DefineShape"))
  {
    definitions.insert(root.number("shapeId")?, root);
  }
  for child in &root.children {
    collect(child, definitions, used)?;
  }
  Ok(())
}
pub(crate) fn allocate(used: &mut BTreeSet<u16>) -> Result<u16> {
  let id = (1..=u16::MAX)
    .rev()
    .find(|id| !used.contains(id))
    .ok_or_else(|| {
      error(
        Phase::Filter,
        "proxy",
        "no free SWF IDs for filter sampling",
      )
    })?;
  used.insert(id);
  Ok(id)
}
pub(crate) fn object_id(next: &mut u32) -> Result<u32> {
  if *next >= 100_000 {
    return Err(error(
      Phase::Filter,
      "objects",
      "projected object budget exceeded",
    ));
  }
  let id = *next;
  *next += 1;
  Ok(id)
}
pub(crate) struct Proxy {
  pub(super) nodes: Vec<Node>,
  pub(super) origin: [f32; 2],
  pub(super) width: f32,
  pub(super) height: f32,
}
pub(crate) fn proxy(
  shape: &Node,
  shape_id: u16,
  sprite_id: u16,
  color: &Color,
  filters: &[Filter],
) -> Result<Proxy> {
  let mut shape = shape.clone();
  shape.attrs.insert("shapeId".into(), shape_id.to_string());
  let mut mx = 2.0f32;
  let mut my = 2.0f32;
  for filter in filters {
    match filter {
      Filter::Blur { x, y, passes } | Filter::Glow { x, y, passes, .. } => {
        mx += x * (*passes as f32 + 1.0);
        my += y * (*passes as f32 + 1.0);
      }
      Filter::Shadow {
        x,
        y,
        passes,
        distance,
        ..
      } => {
        mx += x * (*passes as f32 + 1.0) + distance.abs();
        my += y * (*passes as f32 + 1.0) + distance.abs();
      }
      Filter::ColorMatrix(_) => {
        return Err(error(
          Phase::Filter,
          "chain",
          "mixed color matrix requires contextual sampling",
        ))
      }
      Filter::Raw(_) => {
        return Err(error(
          Phase::Filter,
          "filter",
          "raw source filter requires contextual sampling",
        ))
      }
    }
  }
  let bounds = shape
    .children
    .iter_mut()
    .find(|n| n.name == "shapeBounds")
    .ok_or_else(|| error(Phase::Filter, shape_id, "missing shape bounds"))?;
  let mut extents = Vec::new();
  for (field, delta) in [("Xmin", -mx), ("Ymin", -my), ("Xmax", mx), ("Ymax", my)] {
    let original: i64 = bounds.number(field)?;
    let expanded = original.saturating_add((delta * 20.0).round() as i64);
    extents.push(expanded);
    bounds.attrs.insert(field.into(), expanded.to_string());
  }
  bounds
    .attrs
    .insert("nbits".into(), bits(extents)?.to_string());
  let xmin: i64 = bounds.number("Xmin")?;
  let ymin: i64 = bounds.number("Ymin")?;
  let xmax: i64 = bounds.number("Xmax")?;
  let ymax: i64 = bounds.number("Ymax")?;
  // FFDec 26.3.0 DefineSpriteTag.getFilterDimensions and
  // Timeline.getDisplayRectWithFilters add ceil(sum(delta)) on each side.
  let mut dx = 0.0f64;
  let mut dy = 0.0f64;
  for filter in filters {
    match filter {
      Filter::Blur { x, y, .. } | Filter::Glow { x, y, .. } => {
        dx += f64::from(*x);
        dy += f64::from(*y);
      }
      Filter::Shadow {
        x,
        y,
        angle,
        distance,
        ..
      } => {
        dx += f64::from(*x) + (f64::from(*distance) * f64::from(*angle).cos()).abs();
        dy += f64::from(*y) + (f64::from(*distance) * f64::from(*angle).sin()).abs();
      }
      Filter::ColorMatrix(_) => (),
      Filter::Raw(_) => (),
    }
  }
  let dx = dx.ceil() as f32;
  let dy = dy.ceil() as f32;
  let origin = [xmin as f32 / 20.0 - dx, ymin as f32 / 20.0 - dy];
  let width = (xmax - xmin) as f32 / 20.0 + 2.0 * dx;
  let height = (ymax - ymin) as f32 / 20.0 + 2.0 * dy;
  let mut placement = attrs(&[
    ("type", "PlaceObject3Tag"),
    ("depth", "1"),
    ("placeFlagHasCharacter", "true"),
    ("placeFlagHasFilterList", "true"),
    ("placeFlagHasColorTransform", "true"),
    ("placeFlagHasMatrix", "false"),
    ("placeFlagMove", "false"),
  ]);
  placement.insert("characterId".into(), shape_id.to_string());
  let placement = node(
    "item",
    placement,
    vec![
      source_color(color)?,
      node(
        "surfaceFilterList",
        BTreeMap::new(),
        filters.iter().map(filter_node).collect::<Result<_>>()?,
      ),
    ],
  );
  let mut sprite = attrs(&[
    ("type", "DefineSpriteTag"),
    ("frameCount", "1"),
    ("hasEndTag", "true"),
    ("forceWriteAsLong", "true"),
  ]);
  sprite.insert("spriteId".into(), sprite_id.to_string());
  let sprite = node(
    "item",
    sprite,
    vec![node(
      "subTags",
      BTreeMap::new(),
      vec![
        placement,
        node("item", attrs(&[("type", "ShowFrameTag")]), vec![]),
      ],
    )],
  );
  Ok(Proxy {
    nodes: vec![shape, sprite],
    origin,
    width,
    height,
  })
}
pub(crate) fn write_node(
  writer: &mut Writer<Vec<u8>>,
  value: &Node,
  extras: &[Node],
  depth: usize,
) -> Result<()> {
  let mut tag = BytesStart::new(&value.name);
  for (key, value) in &value.attrs {
    tag.push_attribute((key.as_str(), value.as_str()));
  }
  writer
    .write_event(Event::Start(tag))
    .map_err(|e| error(Phase::Xml, &value.name, e))?;
  if !value.text.is_empty() {
    writer
      .write_event(Event::Text(BytesText::new(&value.text)))
      .map_err(|e| error(Phase::Xml, &value.name, e))?;
  }
  for child in &value.children {
    write_node(writer, child, extras, depth + 1)?;
  }
  if depth == 1 && value.name == "tags" {
    for extra in extras {
      write_node(writer, extra, &[], 2)?;
    }
  }
  writer
    .write_event(Event::End(BytesEnd::new(&value.name)))
    .map_err(|e| error(Phase::Xml, &value.name, e))?;
  Ok(())
}
