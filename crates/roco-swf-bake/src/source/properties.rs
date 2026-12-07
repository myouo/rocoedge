use super::{Color, Filter};
use crate::BakePhase as Phase;
use crate::{error, xml::Node, FilterPolicy, Result};

pub(super) fn finite(node: &Node, key: &str) -> Result<f32> {
  let value: f32 = node.number(key)?;
  if !value.is_finite() {
    return Err(error(Phase::Source, key, format!("nonfinite {value}")));
  }
  Ok(value)
}
fn component(node: &Node, flag: &str, key: &str, default: f32) -> Result<f32> {
  if node.flag(flag)? {
    finite(node, key)
  } else {
    Ok(default)
  }
}
pub(super) fn matrix(node: &Node) -> Result<[f32; 6]> {
  Ok([
    component(node, "hasScale", "scaleX", 1.0)?,
    component(node, "hasRotate", "rotateSkew0", 0.0)?,
    component(node, "hasRotate", "rotateSkew1", 0.0)?,
    component(node, "hasScale", "scaleY", 1.0)?,
    finite(node, "translateX")? / 20.0,
    finite(node, "translateY")? / 20.0,
  ])
}
pub(super) fn color(node: &Node) -> Result<Color> {
  let mut result = Color::default();
  for (i, channel) in ["red", "green", "blue", "alpha"].iter().enumerate() {
    let mult = if node.flag("hasMultTerms")? {
      finite(node, &format!("{channel}MultTerm"))? / 256.0
    } else {
      1.0
    };
    let add = if node.flag("hasAddTerms")? {
      finite(node, &format!("{channel}AddTerm"))? / 255.0
    } else {
      0.0
    };
    *result
      .mult
      .get_mut(i)
      .ok_or_else(|| error(Phase::Source, channel, "invalid color index"))? = mult;
    *result
      .add
      .get_mut(i)
      .ok_or_else(|| error(Phase::Source, channel, "invalid color index"))? = add;
  }
  Ok(result)
}
fn rgba(node: &Node) -> Result<[u8; 4]> {
  Ok([
    node.number("red")?,
    node.number("green")?,
    node.number("blue")?,
    node.number("alpha")?,
  ])
}
pub(super) fn filters(node: &Node, _policy: FilterPolicy) -> Result<Vec<Filter>> {
  node
    .children
    .iter()
    .map(|filter| {
      let kind = filter.kind()?;
      if filter.attrs.contains_key("compositeSource") && !filter.flag("compositeSource")? {
        return Err(error(
          Phase::Filter,
          kind,
          "hide-object filtering needs local precomposition",
        ));
      }
      if kind == "COLORMATRIXFILTER" {
        let values: Vec<f32> = filter
          .child("matrix")?
          .children
          .iter()
          .map(|n| {
            let value: f32 = n
              .text
              .parse()
              .map_err(|_| error(Phase::Filter, kind, "invalid matrix number"))?;
            if !value.is_finite() {
              return Err(error(Phase::Filter, kind, "nonfinite matrix"));
            }
            Ok(value)
          })
          .collect::<Result<_>>()?;
        let matrix: [f32; 20] = values
          .try_into()
          .map_err(|_| error(Phase::Filter, kind, "color matrix must contain 20 numbers"))?;
        return Ok(Filter::ColorMatrix(matrix));
      }
      if !matches!(kind, "BLURFILTER" | "GLOWFILTER" | "DROPSHADOWFILTER") {
        // Preserve the source filter for deterministic proxy sampling. The
        // strict native path rejects Raw below; the contextual path never
        // sends it to the GAF encoder.
        return Ok(Filter::Raw(super::RawFilter::from_node(filter)));
      }
      let passes: u8 = filter.number("passes")?;
      if passes > 31 {
        return Err(error(
          Phase::Filter,
          kind,
          "quality passes exceed SWF field range",
        ));
      }
      let x = finite(filter, "blurX")?;
      let y = finite(filter, "blurY")?;
      if x < 0.0 || y < 0.0 || x > 256.0 || y > 256.0 {
        return Err(error(
          Phase::Filter,
          kind,
          "blur extent outside supported budget",
        ));
      }
      match kind {
        "BLURFILTER" => Ok(Filter::Blur { x, y, passes }),
        "GLOWFILTER" => Ok(Filter::Glow {
          passes,
          color: rgba(filter.child("glowColor")?)?,
          x,
          y,
          strength: finite(filter, "strength")?,
          inner: filter.flag("innerGlow")?,
          knockout: filter.flag("knockout")?,
        }),
        "DROPSHADOWFILTER" => Ok(Filter::Shadow {
          passes,
          color: rgba(filter.child("dropShadowColor")?)?,
          x,
          y,
          angle: finite(filter, "angle")?,
          distance: finite(filter, "distance")?,
          strength: finite(filter, "strength")?,
          inner: filter.flag("innerShadow")?,
          knockout: filter.flag("knockout")?,
        }),
        _ => Err(error(
          Phase::Filter,
          kind,
          "filter requires local precomposition",
        )),
      }
    })
    .collect()
}
