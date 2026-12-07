//! Ordered, explicitly unbaked GAF filters. The source adapter supplies quality;
//! absent SWF pass metadata is never reconstructed from GAF.
use super::{color_matrix, Compiler, GafCompositionDraw, GafCompositionImage, GafSurfaceRect};
use crate::{GafColor, GafError, GafFilter, GafFilterKind, GafResult, Vec2, Vec4};

#[derive(Debug, Clone, PartialEq)]
pub enum GafCompositionFilter {
  Blur {
    width: f32,
    horizontal: bool,
  },
  Shadow {
    original: usize,
    original_offset: Vec2,
    displacement: Vec2,
    color: Vec4,
    strength: f32,
    inner: bool,
    knockout: bool,
  },
}

impl Compiler<'_> {
  pub(super) fn filter_chain(
    &mut self,
    mut source: usize,
    color: GafColor,
    filters: &[GafFilter],
    path: &str,
  ) -> GafResult<usize> {
    if color != GafColor::IDENTITY {
      let mut draw = self.surface_draw(source, path)?;
      draw.color = color;
      source = self.surface(vec![draw])?;
    }
    for filter in filters {
      match filter.kind {
        GafFilterKind::SourceBlend(_) => {}
        GafFilterKind::ColorMatrix => {
          let mut draw = self.surface_draw(source, path)?;
          draw.color_matrix = Some(color_matrix(filter)?);
          source = self.surface(vec![draw])?;
        }
        GafFilterKind::Blur => {
          source = self.blur(
            source,
            number(filter, "blurX")?,
            number(filter, "blurY")?,
            path,
          )?;
        }
        GafFilterKind::Glow | GafFilterKind::DropShadow => {
          let original = source;
          source = self.blur(
            source,
            number(filter, "blurX")?,
            number(filter, "blurY")?,
            path,
          )?;
          let rect = self.surface_rect(source)?;
          let original_rect = self.surface_rect(original)?;
          let inner = flag(filter, "inner")?;
          let knockout = flag(filter, "knockout")?;
          let displacement = if filter.kind == GafFilterKind::DropShadow {
            let angle = number(filter, "angle")?;
            let distance = number(filter, "distance")?;
            Vec2::new(angle.cos() * distance, angle.sin() * distance)
          } else {
            Vec2::ZERO
          };
          let resolution = self
            .passes
            .get(source)
            .ok_or_else(|| GafError::invalid("Shadow sampling surface is absent."))?
            .resolution;
          let original_resolution = self
            .passes
            .get(original)
            .ok_or_else(|| GafError::invalid("Original shadow sampling surface is absent."))?
            .resolution;
          let density = resolution.pixels_per_unit();
          let displacement = Vec2::new(displacement.x * density, displacement.y * density);
          let original_offset = Vec2::new(
            (original_rect.x - rect.x) * density,
            (original_rect.y - rect.y) * density,
          );
          let mut draw = self.surface_draw(source, path)?;
          let left = original_offset.x.min(displacement.x).floor();
          let top = original_offset.y.min(displacement.y).floor();
          let right = (original_offset.x + original_resolution.width() as f32)
            .max(displacement.x + resolution.width() as f32)
            .ceil();
          let bottom = (original_offset.y + original_resolution.height() as f32)
            .max(displacement.y + resolution.height() as f32)
            .ceil();
          draw.bounds = Some(GafSurfaceRect {
            x: left,
            y: top,
            width: (right - left) as u32,
            height: (bottom - top) as u32,
          });
          let strength = number(filter, "strength")?;
          if !(0.0..=255.0).contains(&strength) {
            return Err(GafError::invalid("Source filter strength exceeds 0..255."));
          }
          let raw_color = filter
            .parameters
            .get("color")
            .ok_or_else(|| GafError::invalid("Source filter color is absent."))?;
          let mut color = [0.0; 4];
          for (out, name) in color.iter_mut().zip(["r", "g", "b", "a"]) {
            let value = raw_color
              .get(name)
              .and_then(serde_json::Value::as_u64)
              .filter(|value| *value <= 255)
              .ok_or_else(|| GafError::invalid(format!("Invalid source filter color {name}.")))?;
            *out = value as f32 / 255.0;
          }
          let [r, g, b, a] = color;
          draw.filter = Some(GafCompositionFilter::Shadow {
            original,
            original_offset,
            displacement,
            color: Vec4::new(r, g, b, a),
            strength,
            inner,
            knockout,
          });
          source = self.surface(vec![draw])?;
        }
      }
    }
    Ok(source)
  }

  fn blur(&mut self, mut source: usize, x: f32, y: f32, path: &str) -> GafResult<usize> {
    // The shader has an explicit 65-tap limit, independent of target capacity.
    // Larger kernels remain a typed capability failure rather than a smaller blur.
    let passes = match self.model.filter_policy() {
      crate::GafFilterPolicy::SourceOrdered(passes) => passes.count(),
      crate::GafFilterPolicy::H5Baked => {
        return Err(GafError::invalid(
          "Ordered blur requires a verified source policy.",
        ))
      }
    };
    for _ in 0..passes {
      for (width, horizontal) in [(x, true), (y, false)] {
        let resolution = self
          .passes
          .get(source)
          .ok_or_else(|| GafError::invalid("Blur sampling surface is absent."))?
          .resolution;
        let width = width * resolution.pixels_per_unit();
        if !(0.0..=65.0).contains(&width) {
          return Err(GafError::invalid(
            "Source blur width exceeds the 65-tap shader budget.",
          ));
        }
        if width <= 1.0 {
          continue;
        }
        let pad = ((width - 1.0) / 2.0).ceil();
        let px = if horizontal { pad } else { 0.0 };
        let py = if horizontal { 0.0 } else { pad };
        let mut draw = self.surface_draw(source, path)?;
        draw.filter = Some(GafCompositionFilter::Blur { width, horizontal });
        draw.bounds = Some(GafSurfaceRect {
          x: -px,
          y: -py,
          width: resolution.width() + (2.0 * px) as u32,
          height: resolution.height() + (2.0 * py) as u32,
        });
        source = self.surface(vec![draw])?;
      }
    }
    Ok(source)
  }

  fn surface_draw(&self, index: usize, path: &str) -> GafResult<GafCompositionDraw> {
    Ok(GafCompositionDraw {
      path: path.to_string(),
      image: GafCompositionImage::Surface(index),
      transform: self.surface_placement(index)?,
      color: GafColor::IDENTITY,
      color_matrix: None,
      masks: Vec::new(),
      blend: None,
      filter: None,
      bounds: None,
    })
  }

  fn surface_rect(&self, index: usize) -> GafResult<GafSurfaceRect> {
    self
      .passes
      .get(index)
      .map(|pass| pass.rect)
      .ok_or_else(|| GafError::invalid("Filter input surface is absent."))
  }
}

fn number(filter: &GafFilter, field: &str) -> GafResult<f32> {
  filter
    .parameters
    .get(field)
    .and_then(serde_json::Value::as_f64)
    .map(|value| value as f32)
    .filter(|value| value.is_finite())
    .ok_or_else(|| {
      GafError::invalid(format!(
        "Invalid source filter {}.{field}.",
        filter.kind.key()
      ))
    })
}

fn flag(filter: &GafFilter, field: &str) -> GafResult<bool> {
  filter
    .parameters
    .get(field)
    .and_then(serde_json::Value::as_bool)
    .ok_or_else(|| {
      GafError::invalid(format!(
        "Invalid source filter {}.{field}.",
        filter.kind.key()
      ))
    })
}
