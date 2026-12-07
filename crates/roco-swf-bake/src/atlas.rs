use crate::BakePhase as Phase;
use crate::{
  error, sha256,
  source::{BakePlan, RasterKind},
  BakeContext, BakedFile, RasterGeometry, Result,
};
use image::{GenericImage, ImageReader, RgbaImage};
use std::{collections::BTreeMap, io::Cursor};

pub(crate) struct Element {
  pub id: u32,
  pub atlas: u32,
  pub origin: [u32; 2],
  pub size: [u32; 2],
  pub pivot: [f32; 2],
  pub density: f32,
}
pub(crate) struct Packed {
  pub files: Vec<BakedFile>,
  pub elements: Vec<Element>,
  pub decoded_bytes: u64,
}
struct Tile {
  id: u32,
  pixels: RgbaImage,
  pivot: [f32; 2],
  density: f32,
}
#[derive(Clone, Copy, PartialEq, Eq)]
struct Rect {
  x: u32,
  y: u32,
  w: u32,
  h: u32,
}
impl Rect {
  fn contains(self, other: Self) -> bool {
    self.x <= other.x
      && self.y <= other.y
      && self.x + self.w >= other.x + other.w
      && self.y + self.h >= other.y + other.h
  }
}
struct Page {
  pixels: RgbaImage,
  free: Vec<Rect>,
  width: u32,
  height: u32,
}
impl Page {
  fn insert(&mut self, used: Rect, tile: &RgbaImage) -> Result<()> {
    self
      .pixels
      .copy_from(tile, used.x + 2, used.y + 2)
      .map_err(|e| error(Phase::Atlas, "copy", e))?;
    let mut split = Vec::new();
    for free in &self.free {
      if free.x >= used.x + used.w
        || free.x + free.w <= used.x
        || free.y >= used.y + used.h
        || free.y + free.h <= used.y
      {
        split.push(*free);
        continue;
      }
      if used.x > free.x {
        split.push(Rect {
          w: used.x - free.x,
          ..*free
        });
      }
      if used.x + used.w < free.x + free.w {
        split.push(Rect {
          x: used.x + used.w,
          w: free.x + free.w - used.x - used.w,
          ..*free
        });
      }
      if used.y > free.y {
        split.push(Rect {
          h: used.y - free.y,
          ..*free
        });
      }
      if used.y + used.h < free.y + free.h {
        split.push(Rect {
          y: used.y + used.h,
          h: free.y + free.h - used.y - used.h,
          ..*free
        });
      }
    }
    if split.len() > 20_000 {
      return Err(error(
        Phase::Atlas,
        "packing",
        "free rectangle budget exceeded",
      ));
    }
    self.free = split
      .iter()
      .enumerate()
      .filter(|(i, r)| {
        !split
          .iter()
          .enumerate()
          .any(|(j, q)| i != &j && q.contains(**r) && (q != *r || j < *i))
      })
      .map(|(_, r)| *r)
      .collect();
    self.width = self.width.max(used.x + used.w);
    self.height = self.height.max(used.y + used.h);
    Ok(())
  }
}
fn crop(image: RgbaImage, origin: [f32; 2], density: f32, id: u32) -> Result<Tile> {
  let mut x0 = image.width();
  let mut y0 = image.height();
  let mut x1 = 0;
  let mut y1 = 0;
  for (index, pixel) in image.as_raw().chunks_exact(4).enumerate() {
    if let [_, _, _, alpha] = pixel {
      if *alpha != 0 {
        let index = u32::try_from(index).map_err(|e| error(Phase::Atlas, id, e))?;
        let x = index % image.width();
        let y = index / image.width();
        x0 = x0.min(x);
        y0 = y0.min(y);
        x1 = x1.max(x + 1);
        y1 = y1.max(y + 1);
      }
    }
  }
  if x1 == 0 {
    return Ok(Tile {
      id,
      pixels: RgbaImage::new(1, 1),
      pivot: [0.0, 0.0],
      density,
    });
  }
  // Keep every nonzero alpha and one sampling pixel around its support.
  x0 = x0.saturating_sub(1);
  y0 = y0.saturating_sub(1);
  x1 = (x1 + 1).min(image.width());
  y1 = (y1 + 1).min(image.height());
  let pixels = image::imageops::crop_imm(&image, x0, y0, x1 - x0, y1 - y0).to_image();
  Ok(Tile {
    id,
    pixels,
    pivot: [
      -origin
        .first()
        .copied()
        .ok_or_else(|| error(Phase::Atlas, id, "missing origin X"))?
        * density
        - x0 as f32,
      -origin
        .get(1)
        .copied()
        .ok_or_else(|| error(Phase::Atlas, id, "missing origin Y"))?
        * density
        - y0 as f32,
    ],
    density,
  })
}
pub(crate) fn pack(
  plan: &BakePlan,
  rasters: &BTreeMap<u32, Vec<u8>>,
  geometries: &BTreeMap<u32, RasterGeometry>,
  name: &str,
  context: &BakeContext<'_>,
) -> Result<Packed> {
  if rasters.len() != plan.rasters.len() {
    return Err(error(
      Phase::Atlas,
      "rasters",
      "raster ID cardinality differs from plan",
    ));
  }
  let mut tiles = Vec::new();
  let mut retained = 0u64;
  let mut compressed = 0usize;
  for request in &plan.rasters {
    context.check()?;
    let bytes = rasters
      .get(&request.character)
      .ok_or_else(|| error(Phase::Atlas, request.character, "missing raster PNG"))?;
    let (origin, expected) = match request.kind {
      RasterKind::Shape {
        origin,
        width,
        height,
      } => (origin, Some((width, height, true))),
      RasterKind::FilteredShape {
        origin,
        width,
        height,
        ..
      } => (origin, Some((width, height, false))),
      RasterKind::SampledFrame { .. } => {
        let geometry = geometries.get(&request.character).ok_or_else(|| {
          error(
            Phase::Atlas,
            request.character,
            "missing sampled-frame geometry from the raster adapter",
          )
        })?;
        (
          geometry.origin,
          Some((geometry.width, geometry.height, false)),
        )
      }
      RasterKind::Bitmap => ([0.0, 0.0], None),
    };
    compressed = compressed.saturating_add(bytes.len());
    if compressed > 64 * 1024 * 1024 {
      return Err(error(
        Phase::Atlas,
        request.character,
        "compressed raster budget exceeded",
      ));
    }
    let dimensions = ImageReader::with_format(Cursor::new(bytes), image::ImageFormat::Png)
      .into_dimensions()
      .map_err(|e| error(Phase::Atlas, request.character, e))?;
    let (width, height) = dimensions;
    if width == 0
      || height == 0
      || width > plan.options.atlas_size.saturating_sub(4)
      || height > plan.options.atlas_size.saturating_sub(4)
    {
      return Err(error(
        Phase::Atlas,
        request.character,
        format!(
          "{width}x{height} does not fit atlas {}; choose a larger atlas or an explicit density",
          plan.options.atlas_size
        ),
      ));
    }
    let density = if matches!(request.kind, RasterKind::Bitmap) {
      1.0
    } else {
      plan.options.density
    };
    if let Some((expected_width, expected_height, rounds_root_size)) = expected {
      // An empty source display rect is a fully transparent sample; the
      // renderer still emits a minimum canvas, which crop() reduces to 1x1.
      if expected_width > 0.0 && expected_height > 0.0 {
        for (expected, actual) in [(expected_width, width), (expected_height, height)] {
          // A sub-pixel source bound cannot produce a raster smaller than the
          // renderer's minimum canvas. Its element geometry still comes from the
          // source bounds, so the larger sample is downscaled rather than
          // approximating the shape. Everything at or above one pixel keeps the
          // tight density guard.
          //
          // resvg 0.48.1 rounds an SVG's root size to whole pixels before
          // applying --zoom and rounds again, so a whole-pixel rounding of the
          // source bound is amplified by the density. That is the rasterizer's
          // declared behavior at this boundary, not a tolerance for a wrong SVG.
          //
          // FFDec's sprite:png canvas truncates a filtered display rect's far
          // edge to whole pixels; a fractional source bound can therefore lose
          // up to 2 px while every visible pixel (including filter glow) is
          // still inside the canvas. The raster is authoritative for content:
          // crop() re-derives the pivot from its alpha support, so a slightly
          // smaller canvas stays aligned. A larger-than-declared canvas would
          // extend past its projected origin and keeps the tighter bound.
          let (under, over) = if expected * density < 1.0 {
            (2.0, 2.0)
          } else if rounds_root_size {
            let tolerance = 0.5 * density + 0.5;
            (tolerance, tolerance)
          } else {
            (2.0, 1.1)
          };
          let delta = expected * density - actual as f32;
          if delta > under || -delta > over {
            return Err(error(
              Phase::Atlas,
              request.character,
              format!(
                "raster dimensions differ from source bounds/density: expected {:.2} ({} x density {density}), actual {actual}, allowed {:.2}..{:.2}",
                expected * density,
                expected,
                expected * density - under,
                expected * density + over
              ),
            ));
          }
        }
      }
    }
    let mut limits = image::Limits::default();
    limits.max_alloc = Some(plan.options.max_pixel_bytes);
    limits.max_image_width = Some(plan.options.atlas_size);
    limits.max_image_height = Some(plan.options.atlas_size);
    let mut reader = ImageReader::with_format(Cursor::new(bytes), image::ImageFormat::Png);
    reader.limits(limits);
    let pixels = reader
      .decode()
      .map_err(|e| error(Phase::Atlas, request.character, e))?
      .into_rgba8();
    context.check()?;
    let tile = crop(pixels, origin, density, request.character)?;
    let (tile_width, tile_height) = tile.pixels.dimensions();
    retained = retained.saturating_add(u64::from(tile_width) * u64::from(tile_height) * 4);
    if retained > plan.options.max_pixel_bytes {
      return Err(error(
        Phase::Atlas,
        request.character,
        "retained input pixel budget exceeded",
      ));
    }
    tiles.push(tile);
  }
  tiles.sort_by_key(|tile| {
    (
      std::cmp::Reverse(tile.pixels.height()),
      std::cmp::Reverse(tile.pixels.width()),
      tile.id,
    )
  });
  let mut pages: Vec<Page> = Vec::new();
  let mut unique = BTreeMap::new();
  let mut elements = Vec::new();
  let mut allocated = 0u64;
  for tile in tiles {
    context.check()?;
    let (w, h) = tile.pixels.dimensions();
    let key = (w, h, sha256(tile.pixels.as_raw()));
    let (page, x, y) = if let Some(location) = unique.get(&key) {
      *location
    } else {
      let mut choices = Vec::new();
      for (page_id, page) in pages.iter().enumerate() {
        for free in &page.free {
          if free.w >= w + 4 && free.h >= h + 4 {
            choices.push((
              (free.w - w - 4).min(free.h - h - 4),
              (free.w - w - 4).max(free.h - h - 4),
              page_id,
              free.y,
              free.x,
            ));
          }
        }
      }
      choices.sort_unstable();
      let (page, x, y) = if let Some((_, _, page, y, x)) = choices.first().copied() {
        (page, x, y)
      } else {
        if pages.len() >= 32 {
          return Err(error(Phase::Atlas, name, "atlas page limit exceeded"));
        }
        let size = plan.options.atlas_size;
        allocated = allocated.saturating_add(u64::from(size) * u64::from(size) * 4);
        if allocated > plan.options.max_pixel_bytes {
          return Err(error(Phase::Atlas, name, "atlas pixel budget exceeded"));
        }
        let page = pages.len();
        pages.push(Page {
          pixels: RgbaImage::new(size, size),
          free: vec![Rect {
            x: 0,
            y: 0,
            w: size,
            h: size,
          }],
          width: 0,
          height: 0,
        });
        (page, 0, 0)
      };
      pages
        .get_mut(page)
        .ok_or_else(|| error(Phase::Atlas, page, "missing page"))?
        .insert(
          Rect {
            x,
            y,
            w: w + 4,
            h: h + 4,
          },
          &tile.pixels,
        )?;
      unique.insert(key, (page, x + 2, y + 2));
      (page, x + 2, y + 2)
    };
    elements.push(Element {
      id: tile.id,
      atlas: u32::try_from(page).map_err(|e| error(Phase::Atlas, page, e))?,
      origin: [x, y],
      size: [w, h],
      pivot: tile.pivot,
      density: tile.density,
    });
  }
  elements.sort_by_key(|element| element.id);
  let mut files = Vec::new();
  let mut decoded_bytes = 0u64;
  for (i, page) in pages.into_iter().enumerate() {
    context.check()?;
    let pixels = image::imageops::crop_imm(&page.pixels, 0, 0, page.width, page.height).to_image();
    decoded_bytes += u64::from(page.width) * u64::from(page.height) * 4;
    let mut bytes = Vec::new();
    {
      let mut encoder = png::Encoder::new(&mut bytes, page.width, page.height);
      encoder.set_color(png::ColorType::Rgba);
      encoder.set_depth(png::BitDepth::Eight);
      encoder.set_compression(png::Compression::High);
      let mut writer = encoder
        .write_header()
        .map_err(|e| error(Phase::Atlas, i, e))?;
      writer
        .write_image_data(pixels.as_raw())
        .map_err(|e| error(Phase::Atlas, i, e))?;
      writer.finish().map_err(|e| error(Phase::Atlas, i, e))?;
    }
    files.push(BakedFile {
      name: format!("{name}-atlas-{i}.png"),
      bytes,
    });
  }
  Ok(Packed {
    files,
    elements,
    decoded_bytes,
  })
}
