//! Bounded media composition, independent of engine nodes and battle state.
use crate::{
  GafColor, GafDisplayNode, GafDisplayNodeContent, GafElement, GafError, GafFilter, GafFilterKind,
  GafModel, GafResult, GafSourceBlendMode, Mat3x2,
};

mod filters;
mod sampling;
pub use filters::GafCompositionFilter;
pub use sampling::GafSurfaceResolution;

/// Scene-owned GPU surface admission. Units are source-pixel RGBA8 targets,
/// not process memory. Dependencies are strictly earlier surface indices.
pub const MAX_COMPOSITION_PASSES: usize = 8;
pub const MAX_COMPOSITION_DRAWS_PER_PASS: usize = 128;
pub const MAX_COMPOSITION_PIXELS: usize = 4 * 1024 * 1024;
const MAX_DRAWS: usize = 2048;
const MAX_MASKS: usize = 4;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GafSurfaceRect {
  pub x: f32,
  pub y: f32,
  pub width: u32,
  pub height: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafCompositionImage {
  Element(u32),
  Surface(usize),
}

#[derive(Debug, Clone, PartialEq)]
pub struct GafCompositionMask {
  pub image: GafCompositionImage,
  /// Image pixels to the containing pass's coordinates.
  pub transform: Mat3x2,
  pub coverage: GafMaskCoverage,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafMaskCoverage {
  Clip,
  Alpha,
}

#[derive(Debug, Clone, PartialEq)]
pub struct GafCompositionDraw {
  pub path: String,
  pub image: GafCompositionImage,
  /// Image pixels to the containing pass's coordinates.
  pub transform: Mat3x2,
  pub color: GafColor,
  pub color_matrix: Option<[f32; 20]>,
  pub masks: Vec<GafCompositionMask>,
  pub blend: Option<GafSourceBlendMode>,
  pub filter: Option<GafCompositionFilter>,
  /// A filter's transparent expansion, in its input image's pixel coordinates.
  pub bounds: Option<GafSurfaceRect>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct GafCompositionPass {
  pub rect: GafSurfaceRect,
  pub resolution: GafSurfaceResolution,
  pub draws: Vec<GafCompositionDraw>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct GafCompositionPlan {
  pub passes: Vec<GafCompositionPass>,
  pub output: Vec<GafCompositionDraw>,
  pub pixels: usize,
}

impl GafCompositionPlan {
  pub fn build(model: &GafModel, root: &GafDisplayNode) -> GafResult<Self> {
    Self::build_at_density(model, root, 1.0)
  }

  pub fn build_for_transform(
    model: &GafModel,
    root: &GafDisplayNode,
    model_to_viewport: Mat3x2,
  ) -> GafResult<Self> {
    Self::build_at_density(model, root, sampling::maximum_scale(model_to_viewport)?)
  }

  /// Same as [`Self::build_for_transform`], but clamps viewport oversampling
  /// density to `max_density` (for example `1.0` on low-RAM mobile screens so
  /// HiDPI displays do not multiply offscreen FBO memory without rejecting any
  /// valid composition).
  pub fn build_for_transform_clamped_density(
    model: &GafModel,
    root: &GafDisplayNode,
    model_to_viewport: Mat3x2,
    max_density: f32,
  ) -> GafResult<Self> {
    let density = sampling::maximum_scale(model_to_viewport)?.min(max_density.max(0.0));
    Self::build_at_density(model, root, density)
  }

  /// The engine supplies model-root units to real render-target pixels. This
  /// only raises local sampling precision; it never changes source geometry.
  pub fn build_at_density(
    model: &GafModel,
    root: &GafDisplayNode,
    viewport_density: f32,
  ) -> GafResult<Self> {
    if !viewport_density.is_finite() || viewport_density < 0.0 {
      return Err(GafError::invalid(
        "Invalid composite viewport sampling density.",
      ));
    }
    // Public callers may construct a display tree too. Validate before any
    // recursive compilation or cloning, including mask-reference expansion.
    let mut pending = vec![(root, 0usize)];
    let mut nodes = 0usize;
    while let Some((node, depth)) = pending.pop() {
      nodes += 1;
      if nodes > 4096 || depth >= 32 || node.path.is_empty() || node.path.len() > 512 {
        return Err(GafError::invalid(
          "Composite node/depth/path budget exceeded.",
        ));
      }
      if let Some(mask) = &node.mask {
        pending.push((mask, depth + 1));
      }
      if let GafDisplayNodeContent::Group(children) = &node.content {
        if pending.len().saturating_add(children.len()) > 4096usize.saturating_sub(nodes) {
          return Err(GafError::invalid("Composite child capacity exceeded."));
        }
        pending.extend(children.iter().map(|child| (child, depth + 1)));
      }
    }
    let mut compiler = Compiler {
      model,
      passes: Vec::new(),
      pixels: 0,
      draws: 0,
      masks: std::collections::BTreeMap::new(),
      mask_demands: sampling::mask_demands(model, root, viewport_density)?,
      viewport_density,
      space_to_root: Mat3x2::IDENTITY,
    };
    let mut output = Vec::new();
    compiler.node(
      root,
      Mat3x2::IDENTITY,
      GafColor::IDENTITY,
      &[],
      &[],
      &mut output,
    )?;
    let submitted: usize = compiler
      .passes
      .iter()
      .map(|pass| pass.draws.len())
      .sum::<usize>()
      + output.len();
    if submitted > MAX_DRAWS {
      return Err(GafError::invalid(
        "Composite source and generated draws exceed 2048 total submissions.",
      ));
    }
    let copies = compiler
      .passes
      .iter()
      .flat_map(|pass| &pass.draws)
      .chain(&output)
      .filter(|draw| draw.blend.is_some())
      .count();
    if copies > 4 {
      return Err(GafError::invalid(
        "Composite backdrop-copy count exceeds four across all passes.",
      ));
    }
    for draw in compiler
      .passes
      .iter()
      .flat_map(|pass| &pass.draws)
      .chain(&output)
    {
      if !draw.transform.is_finite()
        || !draw.color.mult.is_finite()
        || !draw.color.offset.is_finite()
        || draw.masks.iter().any(|mask| {
          !mask.transform.is_finite()
            || mask
              .transform
              .invert()
              .is_none_or(|value| !value.is_finite())
        })
      {
        return Err(GafError::invalid(format!(
          "Invalid derived composite geometry at {}.",
          draw.path
        )));
      }
    }
    Ok(Self {
      passes: compiler.passes,
      output,
      pixels: compiler.pixels,
    })
  }
}

struct Compiler<'a> {
  model: &'a GafModel,
  passes: Vec<GafCompositionPass>,
  pixels: usize,
  draws: usize,
  masks: std::collections::BTreeMap<String, Option<usize>>,
  mask_demands: std::collections::BTreeMap<String, sampling::MaskDemand>,
  viewport_density: f32,
  space_to_root: Mat3x2,
}

impl Compiler<'_> {
  #[allow(clippy::too_many_arguments)]
  fn node(
    &mut self,
    node: &GafDisplayNode,
    parent: Mat3x2,
    color: GafColor,
    filters: &[GafFilter],
    masks: &[GafCompositionMask],
    output: &mut Vec<GafCompositionDraw>,
  ) -> GafResult<()> {
    if !node.transform.is_finite() || !node.color.mult.is_finite() || !node.color.offset.is_finite()
    {
      return Err(GafError::invalid(format!(
        "Invalid composite placement at {}.",
        node.path
      )));
    }
    let group_blend = matches!(node.content, GafDisplayNodeContent::Group(_))
      && node
        .filters
        .iter()
        .any(|filter| matches!(filter.kind, GafFilterKind::SourceBlend(_)));
    let source_filters = matches!(
      self.model.filter_policy(),
      crate::GafFilterPolicy::SourceOrdered(_)
    ) && node
      .filters
      .iter()
      .any(|filter| !matches!(filter.kind, GafFilterKind::SourceBlend(_)));
    if (node.mask.is_some() && matches!(node.content, GafDisplayNodeContent::Group(_)))
      || group_blend
      || source_filters
    {
      return self.isolate(node, parent, color, filters, masks, output);
    }
    let world = node.transform * parent;
    let color = node.color.cascade(color);
    let filters: Vec<_> = node.filters.iter().chain(filters).cloned().collect();
    let mut masks = masks.to_vec();
    if !self.append_mask(node, world, &mut masks)? {
      return Ok(());
    }
    match &node.content {
      GafDisplayNodeContent::Sprite(object) => {
        let element = self
          .model
          .elements()
          .get(&object.reference)
          .ok_or_else(|| GafError::invalid("Composite element is absent."))?;
        if !element.scale.is_finite() || element.scale <= 0.0 || element.scale9.is_some() {
          return Err(GafError::invalid("Unsupported composite element geometry."));
        }
        self.draws += 1;
        if self.draws > MAX_DRAWS {
          return Err(GafError::invalid(
            "Composite content exceeds its 2048-draw budget.",
          ));
        }
        let blend = filters.iter().find_map(|filter| match filter.kind {
          GafFilterKind::SourceBlend(blend) => Some(blend.mode),
          _ => None,
        });
        let matrix = filters
          .iter()
          .find(|filter| !matches!(filter.kind, GafFilterKind::SourceBlend(_)))
          .filter(|filter| filter.kind == GafFilterKind::ColorMatrix)
          .map(color_matrix)
          .transpose()?;
        output.push(GafCompositionDraw {
          path: node.path.clone(),
          image: GafCompositionImage::Element(element.id),
          transform: Mat3x2::from_scale_uniform(1.0 / element.scale) * world,
          color,
          color_matrix: matrix,
          masks,
          blend,
          filter: None,
          bounds: None,
        });
      }
      GafDisplayNodeContent::Group(children) => {
        for child in children {
          self.node(child, world, color, &filters, &masks, output)?;
        }
      }
    }
    Ok(())
  }

  #[allow(clippy::too_many_arguments)]
  fn isolate(
    &mut self,
    node: &GafDisplayNode,
    parent: Mat3x2,
    parent_color: GafColor,
    inherited_filters: &[GafFilter],
    inherited_masks: &[GafCompositionMask],
    output: &mut Vec<GafCompositionDraw>,
  ) -> GafResult<()> {
    let source_ordered = matches!(
      self.model.filter_policy(),
      crate::GafFilterPolicy::SourceOrdered(_)
    );
    let group_blend = node
      .filters
      .iter()
      .any(|filter| matches!(filter.kind, GafFilterKind::SourceBlend(_)));
    let mut inner = node.clone();
    inner.transform = Mat3x2::IDENTITY;
    inner.color = if !source_ordered && !group_blend {
      node.color.cascade(parent_color)
    } else {
      GafColor::IDENTITY
    };
    inner.filters = if source_ordered {
      Vec::new()
    } else {
      node
        .filters
        .iter()
        .chain(inherited_filters)
        .filter(|filter| !matches!(filter.kind, GafFilterKind::SourceBlend(_)))
        .cloned()
        .collect()
    };
    inner.mask = None;
    let mut draws = Vec::new();
    let world = node.transform * parent;
    let previous_space = self.space_to_root;
    self.space_to_root = world * previous_space;
    let result = self.node(
      &inner,
      Mat3x2::IDENTITY,
      GafColor::IDENTITY,
      &[],
      &[],
      &mut draws,
    );
    self.space_to_root = previous_space;
    result?;
    if draws.is_empty() {
      return Ok(());
    }
    let minimum_density = self.viewport_density * sampling::maximum_scale(world * previous_space)?;
    let mut surface = self
      .surface_clipped(draws, None, minimum_density)?
      .ok_or_else(|| GafError::invalid("Empty isolated group surface."))?;
    if source_ordered {
      surface = self.filter_chain(surface, node.color, &node.filters, &node.path)?;
    }
    let mut masks = inherited_masks.to_vec();
    if !self.append_mask(node, world, &mut masks)? {
      return Ok(());
    }
    let filters: Vec<_> = node
      .filters
      .iter()
      .chain(inherited_filters)
      .cloned()
      .collect();
    let blend = filters.iter().find_map(|filter| match filter.kind {
      GafFilterKind::SourceBlend(blend) => Some(blend.mode),
      _ => None,
    });
    let transform = self.surface_placement(surface)? * world;
    output.push(GafCompositionDraw {
      path: node.path.clone(),
      image: GafCompositionImage::Surface(surface),
      transform,
      color: if source_ordered {
        parent_color
      } else if group_blend {
        node.color.cascade(parent_color)
      } else {
        GafColor::IDENTITY
      },
      color_matrix: None,
      masks,
      blend,
      filter: None,
      bounds: None,
    });
    Ok(())
  }

  fn append_mask(
    &mut self,
    node: &GafDisplayNode,
    world: Mat3x2,
    masks: &mut Vec<GafCompositionMask>,
  ) -> GafResult<bool> {
    if let Some(mask) = &node.mask {
      if masks.len() >= MAX_MASKS {
        return Err(GafError::invalid(
          "Composite mask nesting exceeds its four-layer budget.",
        ));
      }
      if let GafDisplayNodeContent::Sprite(object) = mask.content {
        if mask.filters.is_empty() && mask.mask.is_none() {
          let element = self
            .model
            .elements()
            .get(&object.reference)
            .ok_or_else(|| GafError::invalid("Composite sprite-mask element is absent."))?;
          if element.scale <= 0.0 || !element.scale.is_finite() {
            return Err(GafError::invalid("Invalid composite sprite-mask scale."));
          }
          masks.push(GafCompositionMask {
            image: GafCompositionImage::Element(element.id),
            transform: Mat3x2::from_scale_uniform(1.0 / element.scale) * mask.transform * world,
            coverage: if self.model.filter_policy() == crate::GafFilterPolicy::H5Baked {
              GafMaskCoverage::Clip
            } else {
              GafMaskCoverage::Alpha
            },
          });
          return Ok(true);
        }
      }
      let pass = if let Some(pass) = self.masks.get(&mask.path) {
        *pass
      } else {
        let mut local = mask.as_ref().clone();
        local.transform = Mat3x2::IDENTITY;
        let mut mask_draws = Vec::new();
        let previous_space = self.space_to_root;
        self.space_to_root = mask.transform * world * previous_space;
        let result = self.node(
          &local,
          Mat3x2::IDENTITY,
          GafColor::IDENTITY,
          &[],
          &[],
          &mut mask_draws,
        );
        self.space_to_root = previous_space;
        result?;
        let pass = if mask_draws.is_empty() {
          None
        } else {
          let demand = self
            .mask_demands
            .get(&mask.path)
            .copied()
            .ok_or_else(|| GafError::invalid("Composite mask sampling demand is absent."))?;
          self.surface_clipped(mask_draws, demand.bounds, demand.density)?
        };
        self.masks.insert(mask.path.clone(), pass);
        pass
      };
      let Some(pass) = pass else {
        return Ok(false);
      };
      masks.push(GafCompositionMask {
        image: GafCompositionImage::Surface(pass),
        transform: self.surface_placement(pass)? * mask.transform * world,
        coverage: GafMaskCoverage::Alpha,
      });
    }
    Ok(true)
  }

  fn surface(&mut self, draws: Vec<GafCompositionDraw>) -> GafResult<usize> {
    self
      .surface_clipped(draws, None, 0.0)?
      .ok_or_else(|| GafError::invalid("Empty composite surface."))
  }

  fn surface_clipped(
    &mut self,
    mut draws: Vec<GafCompositionDraw>,
    clip: Option<sampling::Bounds>,
    minimum_density: f32,
  ) -> GafResult<Option<usize>> {
    if self.passes.len() >= MAX_COMPOSITION_PASSES || draws.len() > MAX_COMPOSITION_DRAWS_PER_PASS {
      return Err(GafError::invalid(
        "Composite surface count/draw capacity exceeded.",
      ));
    }
    let mut bounds: Option<(f32, f32, f32, f32)> = None;
    for draw in &draws {
      let (width, height, pivot) = self.geometry(draw.image)?;
      let (left, top, right, bottom) = draw.bounds.map_or(
        (-pivot.0, -pivot.1, width - pivot.0, height - pivot.1),
        |rect| {
          (
            rect.x,
            rect.y,
            rect.x + rect.width as f32,
            rect.y + rect.height as f32,
          )
        },
      );
      for x in [left, right] {
        for y in [top, bottom] {
          let px = x * draw.transform.m11 + y * draw.transform.m21 + draw.transform.m31;
          let py = x * draw.transform.m12 + y * draw.transform.m22 + draw.transform.m32;
          if !px.is_finite() || !py.is_finite() {
            return Err(GafError::invalid("Nonfinite composite surface bounds."));
          }
          bounds = Some(bounds.map_or((px, py, px, py), |(a, b, c, d)| {
            (a.min(px), b.min(py), c.max(px), d.max(py))
          }));
        }
      }
    }
    let (mut left, mut top, mut right, mut bottom) =
      bounds.ok_or_else(|| GafError::invalid("Empty composite surface."))?;
    if let Some(clip) = clip {
      left = left.max(clip.left);
      top = top.max(clip.top);
      right = right.min(clip.right);
      bottom = bottom.min(clip.bottom);
      if left >= right || top >= bottom {
        return Ok(None);
      }
      let keep_bounds = sampling::Bounds {
        left: left.floor() - 1.0,
        top: top.floor() - 1.0,
        right: right.ceil() + 1.0,
        bottom: bottom.ceil() + 1.0,
      };
      let mut retained = Vec::with_capacity(draws.len());
      for draw in draws {
        if self.draw_bounds(&draw)?.overlaps(keep_bounds) {
          retained.push(draw);
        }
      }
      draws = retained;
      if draws.is_empty() {
        return Ok(None);
      }
    }
    let left = left.floor() - 1.0;
    let top = top.floor() - 1.0;
    let width = (right.ceil() + 1.0 - left).max(2.0);
    let height = (bottom.ceil() + 1.0 - top).max(2.0);
    if width >= u32::MAX as f32 || height >= u32::MAX as f32 {
      return Err(GafError::invalid(
        "Composite local geometry exceeds its representable dimensions.",
      ));
    }
    let resolution = sampling::resolution(&draws, width, height, minimum_density)?;
    let pixels = (resolution.width() as usize)
      .checked_mul(resolution.height() as usize)
      .and_then(|size| self.pixels.checked_add(size))
      .ok_or_else(|| GafError::invalid("Composite surface pixel count overflow."))?;
    if pixels > MAX_COMPOSITION_PIXELS {
      return Err(GafError::invalid(format!("Composite surface pixel budget exceeded: {width}x{height}, {pixels} total source pixels across {} surfaces.", self.passes.len() + 1)));
    }
    self.pixels = pixels;
    let index = self.passes.len();
    self.passes.push(GafCompositionPass {
      rect: GafSurfaceRect {
        x: left,
        y: top,
        width: width as u32,
        height: height as u32,
      },
      resolution,
      draws,
    });
    Ok(Some(index))
  }

  fn geometry(&self, image: GafCompositionImage) -> GafResult<(f32, f32, (f32, f32))> {
    match image {
      GafCompositionImage::Element(id) => {
        let element: &GafElement = self
          .model
          .elements()
          .get(&id)
          .ok_or_else(|| GafError::invalid("Composite image element is absent."))?;
        Ok((
          element.size.x,
          element.size.y,
          (element.pivot.x, element.pivot.y),
        ))
      }
      GafCompositionImage::Surface(index) => {
        let pass = self
          .passes
          .get(index)
          .ok_or_else(|| GafError::invalid("Composite image surface is absent."))?;
        Ok((
          pass.resolution.width() as f32,
          pass.resolution.height() as f32,
          (0.0, 0.0),
        ))
      }
    }
  }
}

fn translation(x: f32, y: f32) -> Mat3x2 {
  Mat3x2::new(1.0, 0.0, 0.0, 1.0, x, y)
}

fn color_matrix(filter: &GafFilter) -> GafResult<[f32; 20]> {
  if let Some(matrix) = filter.color_matrix() {
    return Ok(matrix);
  }
  let mut result = [0.0; 20];
  for (output, name) in result.iter_mut().zip([
    "rr", "gr", "br", "ar", "rg", "gg", "bg", "ag", "rb", "gb", "bb", "ab", "ra", "ga", "ba", "aa",
    "r", "g", "b", "a",
  ]) {
    *output = filter
      .parameters
      .get(name)
      .and_then(serde_json::Value::as_f64)
      .map(|value| value as f32)
      .filter(|value| value.is_finite())
      .ok_or_else(|| GafError::invalid(format!("Invalid composite color matrix field {name}.")))?;
  }
  Ok(result)
}
