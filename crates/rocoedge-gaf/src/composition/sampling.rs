//! Preserve source texel density and raster coverage, while clipping masks to
//! the union of their actual consumers. No source pixels are resized here.
use super::{Compiler, GafCompositionDraw};
use crate::{
  GafDisplayNode, GafDisplayNodeContent, GafError, GafFilterPolicy, GafModel, GafResult, Mat3x2,
};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GafSurfaceResolution {
  width: u32,
  height: u32,
  pixels_per_unit: f32,
}

impl GafSurfaceResolution {
  pub fn width(self) -> u32 {
    self.width
  }
  pub fn height(self) -> u32 {
    self.height
  }
  pub fn pixels_per_unit(self) -> f32 {
    self.pixels_per_unit
  }
}

#[derive(Debug, Clone, Copy)]
pub(super) struct Bounds {
  pub left: f32,
  pub top: f32,
  pub right: f32,
  pub bottom: f32,
}

impl Bounds {
  pub(super) fn overlaps(self, other: Self) -> bool {
    self.left < other.right
      && other.left < self.right
      && self.top < other.bottom
      && other.top < self.bottom
  }
  fn union(self, other: Self) -> Self {
    Self {
      left: self.left.min(other.left),
      top: self.top.min(other.top),
      right: self.right.max(other.right),
      bottom: self.bottom.max(other.bottom),
    }
  }
  fn transformed(self, matrix: Mat3x2) -> GafResult<Self> {
    let mut result: Option<Self> = None;
    for x in [self.left, self.right] {
      for y in [self.top, self.bottom] {
        let px = x * matrix.m11 + y * matrix.m21 + matrix.m31;
        let py = x * matrix.m12 + y * matrix.m22 + matrix.m32;
        if !px.is_finite() || !py.is_finite() {
          return Err(GafError::invalid("Nonfinite composite sampling bounds."));
        }
        let point = Self {
          left: px,
          top: py,
          right: px,
          bottom: py,
        };
        result = Some(result.map_or(point, |previous| previous.union(point)));
      }
    }
    result.ok_or_else(|| GafError::invalid("Empty composite sampling bounds."))
  }
}

#[derive(Debug, Clone, Copy)]
pub(super) struct MaskDemand {
  pub bounds: Option<Bounds>,
  pub density: f32,
}

/// Stable singular values; determinant / largest avoids cancellation in the
/// small singular value for skewed or differently scaled axes.
fn scales(matrix: Mat3x2) -> GafResult<(f64, f64)> {
  if !matrix.is_finite() {
    return Err(GafError::invalid("Nonfinite composite sampling transform."));
  }
  let a = f64::from(matrix.m11);
  let b = f64::from(matrix.m12);
  let c = f64::from(matrix.m21);
  let d = f64::from(matrix.m22);
  let sum = a * a + b * b + c * c + d * d;
  let determinant = (a * d - b * c).abs();
  let maximum = ((sum
    + (sum * sum - 4.0 * determinant * determinant)
      .max(0.0)
      .sqrt())
    / 2.0)
    .sqrt();
  Ok((
    if maximum > 0.0 {
      determinant / maximum
    } else {
      0.0
    },
    maximum,
  ))
}

pub(super) fn maximum_scale(matrix: Mat3x2) -> GafResult<f32> {
  let value = scales(matrix)?.1 as f32;
  if !value.is_finite() {
    return Err(GafError::invalid(
      "Composite viewport sampling scale overflow.",
    ));
  }
  Ok(value)
}

pub(super) fn resolution(
  draws: &[GafCompositionDraw],
  width: f32,
  height: f32,
  minimum: f32,
) -> GafResult<GafSurfaceResolution> {
  let mut density = f64::from(minimum);
  for draw in draws {
    for transform in
      std::iter::once(draw.transform).chain(draw.masks.iter().map(|mask| mask.transform))
    {
      let small = scales(transform)?.0;
      if small > 0.0 {
        density = density.max(1.0 / small);
      }
    }
  }
  if density <= 0.0 {
    density = 1.0;
  }
  // Relative quantization is upward, with only a roundoff allowance for an
  // already selected density reconstructed from its reciprocal f32 matrix.
  let unit = density.log2().floor().exp2() / 64.0;
  density = (density / unit - 0.0001).ceil() * unit;
  let w = (f64::from(width) * density).ceil().max(2.0);
  let h = (f64::from(height) * density).ceil().max(2.0);
  if !density.is_finite() || w > 4096.0 || h > 4096.0 || !w.is_finite() || !h.is_finite() {
    return Err(GafError::invalid(
      "Composite native-density target exceeds 4096 pixels per dimension.",
    ));
  }
  Ok(GafSurfaceResolution {
    width: w as u32,
    height: h as u32,
    pixels_per_unit: density as f32,
  })
}

pub(super) fn mask_demands(
  model: &GafModel,
  root: &GafDisplayNode,
  viewport_density: f32,
) -> GafResult<BTreeMap<String, MaskDemand>> {
  fn local_bounds(model: &GafModel, node: &GafDisplayNode) -> GafResult<Option<Bounds>> {
    match &node.content {
      GafDisplayNodeContent::Sprite(object) => {
        let e = model
          .elements()
          .get(&object.reference)
          .ok_or_else(|| GafError::invalid("Mask consumer element is absent."))?;
        if e.scale <= 0.0 || !e.scale.is_finite() {
          return Err(GafError::invalid("Invalid mask consumer scale."));
        }
        Ok(Some(Bounds {
          left: -e.pivot.x / e.scale,
          top: -e.pivot.y / e.scale,
          right: (e.size.x - e.pivot.x) / e.scale,
          bottom: (e.size.y - e.pivot.y) / e.scale,
        }))
      }
      GafDisplayNodeContent::Group(children) => {
        let mut result: Option<Bounds> = None;
        for child in children {
          if let Some(bounds) = local_bounds(model, child)? {
            let bounds = bounds.transformed(child.transform)?;
            result = Some(result.map_or(bounds, |previous| previous.union(bounds)));
          }
        }
        Ok(result)
      }
    }
  }
  fn visit(
    model: &GafModel,
    node: &GafDisplayNode,
    parent: Mat3x2,
    viewport_density: f32,
    output: &mut BTreeMap<String, MaskDemand>,
  ) -> GafResult<()> {
    let world = node.transform * parent;
    if let Some(mask) = &node.mask {
      let density = viewport_density * maximum_scale(mask.transform * world)?;
      let bounds = if model.filter_policy() == GafFilterPolicy::H5Baked {
        match local_bounds(model, node)? {
          Some(bounds) => Some(
            bounds.transformed(
              mask
                .transform
                .invert()
                .ok_or_else(|| GafError::invalid("Singular composite mask placement."))?,
            )?,
          ),
          None => None,
        }
      } else {
        None
      };
      output
        .entry(mask.path.clone())
        .and_modify(|demand| {
          demand.density = demand.density.max(density);
          demand.bounds = match (demand.bounds, bounds) {
            (Some(a), Some(b)) => Some(a.union(b)),
            _ => None,
          };
        })
        .or_insert(MaskDemand { bounds, density });
      visit(model, mask, world, viewport_density, output)?;
    }
    if let GafDisplayNodeContent::Group(children) = &node.content {
      for child in children {
        visit(model, child, world, viewport_density, output)?;
      }
    }
    Ok(())
  }
  let mut output = BTreeMap::new();
  visit(model, root, Mat3x2::IDENTITY, viewport_density, &mut output)?;
  Ok(output)
}

impl Compiler<'_> {
  pub(super) fn surface_placement(&self, index: usize) -> GafResult<Mat3x2> {
    let pass = self
      .passes
      .get(index)
      .ok_or_else(|| GafError::invalid("Composite sampling surface is absent."))?;
    Ok(
      Mat3x2::from_scale_uniform(1.0 / pass.resolution.pixels_per_unit())
        * super::translation(pass.rect.x, pass.rect.y),
    )
  }
  pub(super) fn draw_bounds(&self, draw: &GafCompositionDraw) -> GafResult<Bounds> {
    let (width, height, pivot) = self.geometry(draw.image)?;
    let bounds = draw.bounds.map_or(
      Bounds {
        left: -pivot.0,
        top: -pivot.1,
        right: width - pivot.0,
        bottom: height - pivot.1,
      },
      |r| Bounds {
        left: r.x,
        top: r.y,
        right: r.x + r.width as f32,
        bottom: r.y + r.height as f32,
      },
    );
    bounds.transformed(draw.transform)
  }
}
