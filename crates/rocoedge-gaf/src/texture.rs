//! Engine-independent packing of a selected atlas region into 16-bit RGBA.
//! The caller owns quality policy, decoding, resource budgets and GPU uploads.

use crate::{GafAtlasRegion, GafElementAtlasLocation, GafError, GafModel, GafResult, Vec2};
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, Ordering};

/// Default maximum width/height for a single GPU upload slice (1024×1024 RGBA8 = 4 MiB).
pub const MAX_UPLOAD_SLICE_DIM: u32 = 1024;

/// Borrowed view of one decoded source atlas supplied to [`slice_large_atlases_cancellable`].
pub struct SourceAtlasBuffer<'a> {
  pub id: u32,
  pub width: u32,
  pub height: u32,
  pub format: AtlasRowFormat,
  pub pixels: &'a [u8],
}

/// One element-packed GPU upload slice produced by [`slice_large_atlases_cancellable`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SlicedAtlas {
  pub id: u32,
  pub width: u32,
  pub height: u32,
  pub format: AtlasRowFormat,
  pub pixels: Vec<u8>,
}

/// Quantize one RGBA8 pixel to the renderer's native-endian R4G4B4A4 word.
pub fn rgba4444_pixel(pixel: [u8; 4]) -> [u8; 2] {
  let [r, g, b, a] = pixel.map(|channel| (u16::from(channel) + 8) / 17);
  ((r << 12) | (g << 8) | (b << 4) | a).to_ne_bytes()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AtlasRowFormat {
  Rgba8,
  Rgba4444,
}

impl AtlasRowFormat {
  pub const fn bytes_per_pixel(self) -> u64 {
    match self {
      Self::Rgba8 => 4,
      Self::Rgba4444 => 2,
    }
  }
}

/// Convert a selected expanded PNG row in the optimized texture codec, without
/// allocating an RGBA8 image or returning temporary rows to the host adapter.
pub fn append_atlas_row(
  output: &mut Vec<u8>,
  source: &[u8],
  channels: usize,
  x: u32,
  width: u32,
  format: AtlasRowFormat,
) -> GafResult<()> {
  if !(1..=4).contains(&channels) || !source.len().is_multiple_of(channels) {
    return Err(GafError::invalid("Invalid atlas row channel layout."));
  }
  let start = (x as usize)
    .checked_mul(channels)
    .ok_or_else(|| GafError::invalid("Atlas row offset overflow."))?;
  let end = (width as usize)
    .checked_mul(channels)
    .and_then(|n| start.checked_add(n))
    .ok_or_else(|| GafError::invalid("Atlas row extent overflow."))?;
  let selected = source
    .get(start..end)
    .ok_or_else(|| GafError::invalid("Atlas row crop exceeds its pixels."))?;
  match (format, channels) {
    (AtlasRowFormat::Rgba8, 4) => {
      output.extend_from_slice(selected);
    }
    (AtlasRowFormat::Rgba8, 3) => {
      output.reserve(width as usize * 4);
      for pixel in selected.chunks_exact(3) {
        if let [r, g, b] = *pixel {
          output.extend_from_slice(&[r, g, b, 255]);
        }
      }
    }
    (AtlasRowFormat::Rgba8, 2) => {
      output.reserve(width as usize * 4);
      for pixel in selected.chunks_exact(2) {
        if let [l, a] = *pixel {
          output.extend_from_slice(&[l, l, l, a]);
        }
      }
    }
    (AtlasRowFormat::Rgba8, 1) => {
      output.reserve(width as usize * 4);
      for &l in selected {
        output.extend_from_slice(&[l, l, l, 255]);
      }
    }
    (AtlasRowFormat::Rgba4444, 4) => {
      output.reserve(width as usize * 2);
      for pixel in selected.chunks_exact(4) {
        if let [r, g, b, a] = *pixel {
          output.extend_from_slice(&rgba4444_pixel([r, g, b, a]));
        }
      }
    }
    (AtlasRowFormat::Rgba4444, 3) => {
      output.reserve(width as usize * 2);
      for pixel in selected.chunks_exact(3) {
        if let [r, g, b] = *pixel {
          output.extend_from_slice(&rgba4444_pixel([r, g, b, 255]));
        }
      }
    }
    (AtlasRowFormat::Rgba4444, 2) => {
      output.reserve(width as usize * 2);
      for pixel in selected.chunks_exact(2) {
        if let [l, a] = *pixel {
          output.extend_from_slice(&rgba4444_pixel([l, l, l, a]));
        }
      }
    }
    (AtlasRowFormat::Rgba4444, 1) => {
      output.reserve(width as usize * 2);
      for &l in selected {
        output.extend_from_slice(&rgba4444_pixel([l, l, l, 255]));
      }
    }
    _ => return Err(GafError::invalid("Unsupported atlas row layout.")),
  }
  Ok(())
}

/// Crop, optionally downsample, and quantize in one pass, without an intermediate
/// cropped/resized RGBA8 allocation. Pixels use native-endian R4G4B4A4 words.
pub fn pack_rgba4444(
  source: &[u8],
  source_width: u32,
  source_height: u32,
  region: GafAtlasRegion,
  target_width: u32,
  target_height: u32,
) -> GafResult<Vec<u8>> {
  pack_rgba4444_cancellable(
    source,
    source_width,
    source_height,
    region,
    target_width,
    target_height,
    &std::sync::atomic::AtomicBool::new(false),
  )
}

/// The host's cancellation owner remains observable during crop/quantization.
pub fn pack_rgba4444_cancellable(
  source: &[u8],
  source_width: u32,
  source_height: u32,
  region: GafAtlasRegion,
  target_width: u32,
  target_height: u32,
  cancelled: &std::sync::atomic::AtomicBool,
) -> GafResult<Vec<u8>> {
  pack_atlas_cancellable(
    source,
    source_width,
    source_height,
    region,
    target_width,
    target_height,
    AtlasRowFormat::Rgba4444,
    cancelled,
  )
}

/// Crop, optionally downsample, and write the selected output pixel format in
/// one pass without intermediate cropped/resized buffers.
#[allow(clippy::too_many_arguments)]
pub fn pack_atlas_cancellable(
  source: &[u8],
  source_width: u32,
  source_height: u32,
  region: GafAtlasRegion,
  target_width: u32,
  target_height: u32,
  format: AtlasRowFormat,
  cancelled: &std::sync::atomic::AtomicBool,
) -> GafResult<Vec<u8>> {
  let (Ok(x), Ok(y), Ok(width), Ok(height)) = (
    u32::try_from(region.x),
    u32::try_from(region.y),
    u32::try_from(region.width),
    u32::try_from(region.height),
  ) else {
    return Err(GafError::invalid("Invalid atlas region."));
  };
  let source_size = u64::from(source_width)
    .checked_mul(u64::from(source_height))
    .and_then(|size| size.checked_mul(4));
  if source_size != Some(source.len() as u64)
    || width == 0
    || height == 0
    || target_width == 0
    || target_height == 0
    || target_width > width
    || target_height > height
    || x.checked_add(width).is_none_or(|end| end > source_width)
    || y.checked_add(height).is_none_or(|end| end > source_height)
  {
    return Err(GafError::invalid("Invalid atlas dimensions or pixels."));
  }
  let target_size = u64::from(target_width)
    .checked_mul(u64::from(target_height))
    .and_then(|size| size.checked_mul(format.bytes_per_pixel()))
    .and_then(|size| usize::try_from(size).ok())
    .ok_or_else(|| GafError::invalid("Atlas allocation exceeds addressable memory."))?;
  let mut packed = Vec::with_capacity(target_size);
  let mut x_byte_offsets = Vec::with_capacity(target_width as usize);
  for column in 0..target_width {
    let source_x = x + sample_coordinate(column, width, target_width);
    let byte_offset = usize::try_from(u64::from(source_x) * 4)
      .map_err(|_| GafError::invalid("Atlas source offset exceeds addressable memory."))?;
    x_byte_offsets.push(byte_offset);
  }
  let row_stride = usize::try_from(u64::from(source_width) * 4)
    .map_err(|_| GafError::invalid("Atlas source offset exceeds addressable memory."))?;
  match format {
    AtlasRowFormat::Rgba8 => {
      for row in 0..target_height {
        if cancelled.load(std::sync::atomic::Ordering::Acquire) {
          return Err(GafError::invalid("GAF pixel packing was cancelled."));
        }
        let source_y = y + sample_coordinate(row, height, target_height);
        let row_start = (source_y as usize)
          .checked_mul(row_stride)
          .ok_or_else(|| GafError::invalid("Atlas source offset exceeds addressable memory."))?;
        let row_slice = source
          .get(row_start..row_start + row_stride)
          .ok_or_else(|| GafError::invalid("Truncated atlas source pixel."))?;
        for &x_off in &x_byte_offsets {
          let pixel = row_slice
            .get(x_off..x_off + 4)
            .ok_or_else(|| GafError::invalid("Truncated atlas source pixel."))?;
          packed.extend_from_slice(pixel);
        }
      }
    }
    AtlasRowFormat::Rgba4444 => {
      for row in 0..target_height {
        if cancelled.load(std::sync::atomic::Ordering::Acquire) {
          return Err(GafError::invalid("GAF pixel packing was cancelled."));
        }
        let source_y = y + sample_coordinate(row, height, target_height);
        let row_start = (source_y as usize)
          .checked_mul(row_stride)
          .ok_or_else(|| GafError::invalid("Atlas source offset exceeds addressable memory."))?;
        let row_slice = source
          .get(row_start..row_start + row_stride)
          .ok_or_else(|| GafError::invalid("Truncated atlas source pixel."))?;
        for &x_off in &x_byte_offsets {
          let pixel = row_slice
            .get(x_off..x_off + 4)
            .and_then(|slice| <[u8; 4]>::try_from(slice).ok())
            .ok_or_else(|| GafError::invalid("Truncated atlas source pixel."))?;
          packed.extend_from_slice(&rgba4444_pixel(pixel));
        }
      }
    }
  }
  Ok(packed)
}

fn sample_coordinate(index: u32, source: u32, target: u32) -> u32 {
  // Nearest source pixel at the destination pixel's center. All dimensions
  // are validated above; integer arithmetic avoids accumulating float error.
  (((u64::from(index) * 2 + 1) * u64::from(source)) / (u64::from(target) * 2)) as u32
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct SourceRect {
  x: u32,
  y: u32,
  w: u32,
  h: u32,
}

type AtlasElementTuple = (u32, f32, f32, f32, f32);

struct ShelfPage {
  width: u32,
  height: u32,
  shelf_y: u32,
  shelf_h: u32,
  cursor_x: u32,
  locked: bool,
  placements: Vec<(SourceRect, u32, u32)>,
}

impl ShelfPage {
  fn new() -> Self {
    Self {
      width: 0,
      height: 0,
      shelf_y: 0,
      shelf_h: 0,
      cursor_x: 0,
      locked: false,
      placements: Vec::new(),
    }
  }

  fn isolated(rect: SourceRect) -> Self {
    Self {
      width: rect.w,
      height: rect.h,
      shelf_y: rect.h,
      shelf_h: 0,
      cursor_x: rect.w,
      locked: true,
      placements: vec![(rect, 0, 0)],
    }
  }

  fn try_place(&mut self, rect: SourceRect, max_dim: u32, pad: u32) -> Option<(u32, u32)> {
    if self.locked {
      return None;
    }
    let need_w = rect.w.checked_add(if self.cursor_x > 0 { pad } else { 0 })?;
    if self.cursor_x.checked_add(need_w)? <= max_dim
      && (self.shelf_h == 0 || rect.h <= self.shelf_h)
      && self.shelf_y.checked_add(rect.h.max(self.shelf_h))? <= max_dim
    {
      let dst_x = self.cursor_x + if self.cursor_x > 0 { pad } else { 0 };
      let dst_y = self.shelf_y;
      self.cursor_x = dst_x + rect.w;
      self.shelf_h = self.shelf_h.max(rect.h);
      self.width = self.width.max(self.cursor_x);
      self.height = self.height.max(dst_y + rect.h);
      self.placements.push((rect, dst_x, dst_y));
      return Some((dst_x, dst_y));
    }
    let next_y = self
      .shelf_y
      .checked_add(self.shelf_h)?
      .checked_add(if self.shelf_h > 0 { pad } else { 0 })?;
    if rect.w <= max_dim && next_y.checked_add(rect.h)? <= max_dim {
      self.shelf_y = next_y;
      self.shelf_h = rect.h;
      self.cursor_x = rect.w;
      self.width = self.width.max(rect.w);
      self.height = self.height.max(next_y + rect.h);
      self.placements.push((rect, 0, next_y));
      return Some((0, next_y));
    }
    None
  }
}

/// One planned destination page for a single source atlas, computed purely from
/// `GafModel` element bounds and source IHDR dimensions before decoding pixels.
#[derive(Clone, Debug)]
pub struct PlannedAtlasPage {
  pub id: u32,
  pub width: u32,
  pub height: u32,
  pub format: AtlasRowFormat,
  placements: Vec<(SourceRect, u32, u32)>,
}

impl PlannedAtlasPage {
  pub fn byte_size(&self) -> u64 {
    u64::from(self.width)
      .saturating_mul(u64::from(self.height))
      .saturating_mul(self.format.bytes_per_pixel())
  }
}

/// Per-source-atlas slicing instructions inside [`AtlasSlicePlan`].
#[derive(Clone, Debug)]
pub enum SourceAtlasPlan {
  Keep { id: u32 },
  Split(Vec<PlannedAtlasPage>),
  DropUnused,
}

/// Complete upfront slicing plan for a `GafModel` so multi-atlas decoders can
/// emit final `<= max_dim × max_dim` slices per atlas as each PNG finishes
/// decoding without waiting for slower sibling atlases.
pub struct AtlasSlicePlan {
  pub rebound_model: GafModel,
  pub per_source: BTreeMap<u32, SourceAtlasPlan>,
  pub total_slices: usize,
  pub total_pixels: u64,
  pub total_bytes: u64,
}

/// Compute a deterministic upfront slicing plan using only `model.elements()`
/// and each source atlas's `(id, width, height, format)` metadata.
pub fn plan_slice_large_atlases(
  model: GafModel,
  source_dims: &[(u32, u32, u32, AtlasRowFormat)],
  max_dim: u32,
) -> GafResult<Option<AtlasSlicePlan>> {
  let max_pixels = u64::from(max_dim).saturating_mul(u64::from(max_dim));
  if max_dim == 0
    || model.elements().is_empty()
    || !source_dims
      .iter()
      .any(|&(_, w, h, _)| u64::from(w) * u64::from(h) > max_pixels)
  {
    return Ok(None);
  }

  let mut elements_by_atlas: BTreeMap<u32, Vec<AtlasElementTuple>> = BTreeMap::new();
  for (&elem_id, elem) in model.elements() {
    elements_by_atlas.entry(elem.atlas).or_default().push((
      elem_id,
      elem.origin.x,
      elem.origin.y,
      elem.size.x,
      elem.size.y,
    ));
  }

  let mut next_atlas_id = 1_u32;
  let mut locations: BTreeMap<u32, GafElementAtlasLocation> = BTreeMap::new();
  let mut per_source: BTreeMap<u32, SourceAtlasPlan> = BTreeMap::new();
  let mut total_slices = 0_usize;
  let mut total_pixels = 0_u64;
  let mut total_bytes = 0_u64;
  let mut any_sliced = false;

  for &(src_id, src_w, src_h, format) in source_dims {
    let Some(atlas_elements) = elements_by_atlas.get(&src_id) else {
      per_source.insert(src_id, SourceAtlasPlan::DropUnused);
      continue;
    };
    let src_pixels = u64::from(src_w) * u64::from(src_h);
    let can_slice = src_pixels > max_pixels;
    let mut keep_unsliced = !can_slice;

    let mut elem_rects: Vec<(u32, SourceRect, f32, f32)> = Vec::new();
    let mut unique_rects: BTreeMap<SourceRect, ()> = BTreeMap::new();
    if can_slice {
      elem_rects.reserve(atlas_elements.len());
      for &(elem_id, ox, oy, sw, sh) in atlas_elements {
        if !ox.is_finite() || !oy.is_finite() || !sw.is_finite() || !sh.is_finite() {
          keep_unsliced = true;
          break;
        }
        let rx = ox.floor() as i64;
        let ry = oy.floor() as i64;
        let rx2 = (ox + sw).ceil() as i64;
        let ry2 = (oy + sh).ceil() as i64;
        let rw = rx2 - rx;
        let rh = ry2 - ry;
        if rx < 0
          || ry < 0
          || rw <= 0
          || rh <= 0
          || rx2 > i64::from(src_w)
          || ry2 > i64::from(src_h)
        {
          keep_unsliced = true;
          break;
        }
        let rect = SourceRect {
          x: rx as u32,
          y: ry as u32,
          w: rw as u32,
          h: rh as u32,
        };
        elem_rects.push((elem_id, rect, ox - rx as f32, oy - ry as f32));
        unique_rects.insert(rect, ());
      }
    }

    if !keep_unsliced {
      let mut rects: Vec<SourceRect> = unique_rects.into_keys().collect();
      rects.sort_by(|a, b| {
        b.h
          .cmp(&a.h)
          .then_with(|| b.w.cmp(&a.w))
          .then_with(|| a.y.cmp(&b.y))
          .then_with(|| a.x.cmp(&b.x))
      });

      const PAD: u32 = 1;
      let mut pages: Vec<ShelfPage> = Vec::new();
      let mut rect_to_dest: BTreeMap<SourceRect, (usize, u32, u32)> = BTreeMap::new();

      for rect in rects {
        if rect.w > max_dim || rect.h > max_dim {
          let page_idx = pages.len();
          pages.push(ShelfPage::isolated(rect));
          rect_to_dest.insert(rect, (page_idx, 0, 0));
          continue;
        }
        let mut placed = None;
        for (page_idx, page) in pages.iter_mut().enumerate() {
          if let Some((dx, dy)) = page.try_place(rect, max_dim, PAD) {
            placed = Some((page_idx, dx, dy));
            break;
          }
        }
        if let Some(dest) = placed {
          rect_to_dest.insert(rect, dest);
        } else {
          let page_idx = pages.len();
          let mut page = ShelfPage::new();
          let Some((dx, dy)) = page.try_place(rect, max_dim, PAD) else {
            keep_unsliced = true;
            break;
          };
          pages.push(page);
          rect_to_dest.insert(rect, (page_idx, dx, dy));
        }
      }

      let total_packed_pixels: u64 = pages.iter().fold(0_u64, |acc, p| {
        acc.saturating_add(u64::from(p.width) * u64::from(p.height))
      });
      if !keep_unsliced && total_packed_pixels > src_pixels.saturating_mul(13) / 10 {
        keep_unsliced = true;
      }

      if !keep_unsliced && !pages.is_empty() {
        let base_id = next_atlas_id;
        let page_count = u32::try_from(pages.len())
          .map_err(|_| GafError::invalid("Sliced atlas count overflow."))?;
        let mut planned_pages = Vec::with_capacity(pages.len());
        for (page_offset, page) in pages.into_iter().enumerate() {
          let page_id = base_id
            .checked_add(page_offset as u32)
            .ok_or_else(|| GafError::invalid("Sliced atlas id overflow."))?;
          let pixels = u64::from(page.width).saturating_mul(u64::from(page.height));
          total_pixels = total_pixels.saturating_add(pixels);
          total_bytes = total_bytes.saturating_add(pixels.saturating_mul(format.bytes_per_pixel()));
          total_slices = total_slices.saturating_add(1);
          planned_pages.push(PlannedAtlasPage {
            id: page_id,
            width: page.width,
            height: page.height,
            format,
            placements: page.placements,
          });
        }
        next_atlas_id = base_id
          .checked_add(page_count)
          .ok_or_else(|| GafError::invalid("Sliced atlas id overflow."))?;
        for (elem_id, rect, frac_x, frac_y) in elem_rects {
          let Some(&(page_offset, dx, dy)) = rect_to_dest.get(&rect) else {
            return Err(GafError::invalid("Missing sliced element destination."));
          };
          locations.insert(
            elem_id,
            GafElementAtlasLocation {
              atlas: base_id + page_offset as u32,
              origin: Vec2::new(dx as f32 + frac_x, dy as f32 + frac_y),
            },
          );
        }
        per_source.insert(src_id, SourceAtlasPlan::Split(planned_pages));
        any_sliced = true;
        continue;
      }
    }

    let kept_id = next_atlas_id;
    next_atlas_id = next_atlas_id
      .checked_add(1)
      .ok_or_else(|| GafError::invalid("Atlas id overflow."))?;
    for &(elem_id, ox, oy, _, _) in atlas_elements {
      locations.insert(
        elem_id,
        GafElementAtlasLocation {
          atlas: kept_id,
          origin: Vec2::new(ox, oy),
        },
      );
    }
    total_pixels = total_pixels.saturating_add(src_pixels);
    total_bytes = total_bytes.saturating_add(src_pixels.saturating_mul(format.bytes_per_pixel()));
    total_slices = total_slices.saturating_add(1);
    per_source.insert(src_id, SourceAtlasPlan::Keep { id: kept_id });
  }

  if !any_sliced || locations.len() != model.elements().len() {
    return Ok(None);
  }
  let rebound_model = model.into_element_atlas_layout(&locations)?;
  Ok(Some(AtlasSlicePlan {
    rebound_model,
    per_source,
    total_slices,
    total_pixels,
    total_bytes,
  }))
}

/// Materialize one planned page from a single decoded source atlas buffer.
pub fn materialize_planned_page_cancellable(
  source: &SourceAtlasBuffer<'_>,
  page: &PlannedAtlasPage,
  cancelled: &AtomicBool,
) -> GafResult<SlicedAtlas> {
  let bpp = source.format.bytes_per_pixel() as usize;
  let expected_len = u64::from(source.width)
    .checked_mul(u64::from(source.height))
    .and_then(|n| n.checked_mul(bpp as u64));
  if expected_len != Some(source.pixels.len() as u64) || source.format != page.format {
    return Err(GafError::invalid("Source atlas buffer mismatch for planned slice."));
  }
  let src_stride = source.width as usize * bpp;
  let dst_stride = page.width as usize * bpp;
  let byte_len = dst_stride
    .checked_mul(page.height as usize)
    .ok_or_else(|| GafError::invalid("Sliced atlas byte size overflow."))?;
  let mut buf = vec![0_u8; byte_len];
  for (idx, &(rect, dx, dy)) in page.placements.iter().enumerate() {
    if idx.is_multiple_of(16) && cancelled.load(Ordering::Acquire) {
      return Err(GafError::invalid("GAF atlas slicing was cancelled."));
    }
    let copy_bytes = rect.w as usize * bpp;
    for row in 0..rect.h {
      let src_start = (rect.y + row) as usize * src_stride + rect.x as usize * bpp;
      let dst_start = (dy + row) as usize * dst_stride + dx as usize * bpp;
      let Some(src_row) = source.pixels.get(src_start..src_start + copy_bytes) else {
        return Err(GafError::invalid("Sliced atlas source read out of bounds."));
      };
      let Some(dst_row) = buf.get_mut(dst_start..dst_start + copy_bytes) else {
        return Err(GafError::invalid("Sliced atlas destination write out of bounds."));
      };
      dst_row.copy_from_slice(src_row);
    }
  }
  Ok(SlicedAtlas {
    id: page.id,
    width: page.width,
    height: page.height,
    format: page.format,
    pixels: buf,
  })
}

/// Repack any decoded atlas larger than `max_dim * max_dim` pixels into tightly
/// trimmed `<= max_dim × max_dim` sub-atlases at element granularity so every
/// GPU upload stays bounded and pixel-identical without shader changes.
///
/// Returns `Ok(None)` when no atlas exceeds the threshold (or slicing would not
/// improve any atlas), allowing callers to retain their existing buffers with
/// zero copies.
pub fn slice_large_atlases_cancellable(
  model: GafModel,
  sources: &[SourceAtlasBuffer<'_>],
  max_dim: u32,
  cancelled: &AtomicBool,
) -> GafResult<Option<(GafModel, Vec<SlicedAtlas>)>> {
  let max_pixels = u64::from(max_dim).saturating_mul(u64::from(max_dim));
  if max_dim == 0
    || model.elements().is_empty()
    || !sources
      .iter()
      .any(|src| u64::from(src.width) * u64::from(src.height) > max_pixels)
  {
    return Ok(None);
  }

  let mut elements_by_atlas: BTreeMap<u32, Vec<AtlasElementTuple>> = BTreeMap::new();
  for (&elem_id, elem) in model.elements() {
    elements_by_atlas.entry(elem.atlas).or_default().push((
      elem_id,
      elem.origin.x,
      elem.origin.y,
      elem.size.x,
      elem.size.y,
    ));
  }

  let mut next_atlas_id = 1_u32;
  let mut locations: BTreeMap<u32, GafElementAtlasLocation> = BTreeMap::new();
  let mut sliced_atlases: Vec<SlicedAtlas> = Vec::new();
  let mut any_sliced = false;

  for src in sources {
    if cancelled.load(Ordering::Acquire) {
      return Err(GafError::invalid("GAF atlas slicing was cancelled."));
    }
    let bpp = src.format.bytes_per_pixel() as usize;
    let expected_len = u64::from(src.width)
      .checked_mul(u64::from(src.height))
      .and_then(|n| n.checked_mul(bpp as u64));
    if expected_len != Some(src.pixels.len() as u64) {
      return Err(GafError::invalid("Source atlas buffer length mismatch."));
    }
    let Some(atlas_elements) = elements_by_atlas.get(&src.id) else {
      // Unreferenced atlas: skip emitting an unused GPU texture.
      continue;
    };
    let src_pixels = u64::from(src.width) * u64::from(src.height);
    let can_slice = src_pixels > max_pixels;
    let mut keep_unsliced = !can_slice;

    let mut elem_rects: Vec<(u32, SourceRect, f32, f32)> = Vec::new();
    let mut unique_rects: BTreeMap<SourceRect, ()> = BTreeMap::new();
    if can_slice {
      elem_rects.reserve(atlas_elements.len());
      for &(elem_id, ox, oy, sw, sh) in atlas_elements {
        if !ox.is_finite() || !oy.is_finite() || !sw.is_finite() || !sh.is_finite() {
          keep_unsliced = true;
          break;
        }
        let rx = ox.floor() as i64;
        let ry = oy.floor() as i64;
        let rx2 = (ox + sw).ceil() as i64;
        let ry2 = (oy + sh).ceil() as i64;
        let rw = rx2 - rx;
        let rh = ry2 - ry;
        if rx < 0
          || ry < 0
          || rw <= 0
          || rh <= 0
          || rx2 > i64::from(src.width)
          || ry2 > i64::from(src.height)
        {
          keep_unsliced = true;
          break;
        }
        let rect = SourceRect {
          x: rx as u32,
          y: ry as u32,
          w: rw as u32,
          h: rh as u32,
        };
        elem_rects.push((elem_id, rect, ox - rx as f32, oy - ry as f32));
        unique_rects.insert(rect, ());
      }
    }

    if !keep_unsliced {
      let mut rects: Vec<SourceRect> = unique_rects.into_keys().collect();
      rects.sort_by(|a, b| {
        b.h
          .cmp(&a.h)
          .then_with(|| b.w.cmp(&a.w))
          .then_with(|| a.y.cmp(&b.y))
          .then_with(|| a.x.cmp(&b.x))
      });

      const PAD: u32 = 1;
      let mut pages: Vec<ShelfPage> = Vec::new();
      let mut rect_to_dest: BTreeMap<SourceRect, (usize, u32, u32)> = BTreeMap::new();

      for rect in rects {
        if rect.w > max_dim || rect.h > max_dim {
          // Single element exceeds max_dim: isolate it in its own tight locked page.
          let page_idx = pages.len();
          pages.push(ShelfPage::isolated(rect));
          rect_to_dest.insert(rect, (page_idx, 0, 0));
          continue;
        }
        let mut placed = None;
        for (page_idx, page) in pages.iter_mut().enumerate() {
          if let Some((dx, dy)) = page.try_place(rect, max_dim, PAD) {
            placed = Some((page_idx, dx, dy));
            break;
          }
        }
        if let Some(dest) = placed {
          rect_to_dest.insert(rect, dest);
        } else {
          let page_idx = pages.len();
          let mut page = ShelfPage::new();
          let Some((dx, dy)) = page.try_place(rect, max_dim, PAD) else {
            keep_unsliced = true;
            break;
          };
          pages.push(page);
          rect_to_dest.insert(rect, (page_idx, dx, dy));
        }
      }

      // Guard against pathological tiny-element padding blowing up memory.
      let total_packed_pixels: u64 = pages
        .iter()
        .fold(0_u64, |acc, p| acc.saturating_add(u64::from(p.width) * u64::from(p.height)));
      if !keep_unsliced && total_packed_pixels > src_pixels.saturating_mul(13) / 10 {
        keep_unsliced = true;
      }

      if !keep_unsliced && !pages.is_empty() {
        let base_id = next_atlas_id;
        let page_count = u32::try_from(pages.len())
          .map_err(|_| GafError::invalid("Sliced atlas count overflow."))?;
        let src_stride = src.width as usize * bpp;
        for (page_offset, page) in pages.into_iter().enumerate() {
          let page_id = base_id
            .checked_add(page_offset as u32)
            .ok_or_else(|| GafError::invalid("Sliced atlas id overflow."))?;
          let dst_stride = page.width as usize * bpp;
          let byte_len = dst_stride
            .checked_mul(page.height as usize)
            .ok_or_else(|| GafError::invalid("Sliced atlas byte size overflow."))?;
          let mut buf = vec![0_u8; byte_len];
          for (idx, (rect, dx, dy)) in page.placements.into_iter().enumerate() {
            if idx.is_multiple_of(16) && cancelled.load(Ordering::Acquire) {
              return Err(GafError::invalid("GAF atlas slicing was cancelled."));
            }
            let copy_bytes = rect.w as usize * bpp;
            for row in 0..rect.h {
              let src_start = (rect.y + row) as usize * src_stride + rect.x as usize * bpp;
              let dst_start = (dy + row) as usize * dst_stride + dx as usize * bpp;
              let Some(src_row) = src.pixels.get(src_start..src_start + copy_bytes) else {
                return Err(GafError::invalid("Sliced atlas source read out of bounds."));
              };
              let Some(dst_row) = buf.get_mut(dst_start..dst_start + copy_bytes) else {
                return Err(GafError::invalid("Sliced atlas destination write out of bounds."));
              };
              dst_row.copy_from_slice(src_row);
            }
          }
          sliced_atlases.push(SlicedAtlas {
            id: page_id,
            width: page.width,
            height: page.height,
            format: src.format,
            pixels: buf,
          });
        }
        next_atlas_id = base_id
          .checked_add(page_count)
          .ok_or_else(|| GafError::invalid("Sliced atlas id overflow."))?;
        for (elem_id, rect, frac_x, frac_y) in elem_rects {
          let Some(&(page_offset, dx, dy)) = rect_to_dest.get(&rect) else {
            return Err(GafError::invalid("Missing sliced element destination."));
          };
          locations.insert(
            elem_id,
            GafElementAtlasLocation {
              atlas: base_id + page_offset as u32,
              origin: Vec2::new(dx as f32 + frac_x, dy as f32 + frac_y),
            },
          );
        }
        any_sliced = true;
        continue;
      }
    }

    // Keep this atlas unsliced under its assigned sequential id.
    let kept_id = next_atlas_id;
    next_atlas_id = next_atlas_id
      .checked_add(1)
      .ok_or_else(|| GafError::invalid("Atlas id overflow."))?;
    for &(elem_id, ox, oy, _, _) in atlas_elements {
      locations.insert(
        elem_id,
        GafElementAtlasLocation {
          atlas: kept_id,
          origin: Vec2::new(ox, oy),
        },
      );
    }
    sliced_atlases.push(SlicedAtlas {
      id: kept_id,
      width: src.width,
      height: src.height,
      format: src.format,
      pixels: src.pixels.to_vec(),
    });
  }

  if !any_sliced || locations.len() != model.elements().len() {
    return Ok(None);
  }
  let rebound = model.into_element_atlas_layout(&locations)?;
  Ok(Some((rebound, sliced_atlases)))
}

#[cfg(test)]
mod tests {
  use super::*;

  fn region(width: i32, height: i32) -> GafAtlasRegion {
    GafAtlasRegion {
      x: 0,
      y: 0,
      width,
      height,
    }
  }

  #[test]
  fn channel_order_alpha_and_rounding_match_r4g4b4a4_words() {
    let packed = pack_rgba4444(&[255, 0, 17, 255, 8, 9, 127, 0], 2, 1, region(2, 1), 2, 1)
      .expect("pack pixels");
    assert_eq!(
      packed,
      [0xf01f_u16.to_ne_bytes(), 0x0170_u16.to_ne_bytes()].concat()
    );
  }

  #[test]
  fn every_channel_has_at_most_eight_levels_of_error() {
    let source: Vec<u8> = (0..=255_u8).flat_map(|value| [value; 4]).collect();
    let packed = pack_rgba4444(&source, 256, 1, region(256, 1), 256, 1).expect("pack gradient");
    for (original, bytes) in (0..=255_u8).zip(packed.chunks_exact(2)) {
      let word = u16::from_ne_bytes([bytes[0], bytes[1]]);
      for shift in [0, 4, 8, 12] {
        let restored = ((word >> shift) & 15) as u8 * 17;
        assert!(restored.abs_diff(original) <= 8);
      }
    }
  }

  #[test]
  fn crop_and_center_sampling_do_not_read_neighbouring_art() {
    let source: Vec<u8> = (0..8).flat_map(|value| [value * 17, 0, 0, 255]).collect();
    let packed = pack_rgba4444(
      &source,
      4,
      2,
      GafAtlasRegion {
        x: 1,
        y: 0,
        width: 2,
        height: 2,
      },
      1,
      1,
    )
    .expect("pack selected region");
    assert_eq!(packed, 0x600f_u16.to_ne_bytes());
    let packed_rgba8 = pack_atlas_cancellable(
      &source,
      4,
      2,
      GafAtlasRegion {
        x: 1,
        y: 0,
        width: 2,
        height: 2,
      },
      1,
      1,
      AtlasRowFormat::Rgba8,
      &std::sync::atomic::AtomicBool::new(false),
    )
    .expect("pack selected RGBA8 region");
    assert_eq!(packed_rgba8, [6 * 17, 0, 0, 255]);
  }

  #[test]
  fn malformed_buffers_regions_and_dimensions_are_errors() {
    for (source, selected, width, height) in [
      (&[0_u8; 3][..], region(1, 1), 1, 1),
      (&[0_u8; 4][..], region(1, 1), 0, 1),
      (&[0_u8; 4][..], region(1, 1), 2, 1),
      (&[0_u8; 4][..], region(0, 1), 1, 1),
      (
        &[0_u8; 4][..],
        GafAtlasRegion {
          x: -1,
          ..region(1, 1)
        },
        1,
        1,
      ),
      (
        &[0_u8; 4][..],
        GafAtlasRegion {
          x: 1,
          ..region(1, 1)
        },
        1,
        1,
      ),
    ] {
      assert!(pack_rgba4444(source, 1, 1, selected, width, height).is_err());
    }
  }

  #[test]
  fn slice_large_atlases_preserves_every_element_pixel_and_bounds_page_size() {
    // Minimal GAF JSON model with 1 atlas and 4 elements across a 256×256 sheet
    // (using max_dim = 128 to exercise multi-page shelf packing, dedup, fractional
    // origin, and an oversized 140×20 element).
    let json = serde_json::json!({
      "header": { "versionMajor": 4, "scaleValues": [1.0] },
      "tags": [
        { "tagId": 9, "content": { "fps": 30 } },
        {
          "tagId": 1,
          "content": {
            "scale": 1.0,
            "atlases": [{ "id": 1, "sources": [{ "source": "a.png", "csf": 1.0 }] }],
            "elements": [
              { "elementAtlasId": 1, "atlasId": 1, "origin": { "x": 10.25, "y": 12.0 }, "size": { "x": 60.0, "y": 80.0 }, "pivot": { "x": 0.0, "y": 0.0 }, "scale": 1.0 },
              { "elementAtlasId": 2, "atlasId": 1, "origin": { "x": 10.25, "y": 12.0 }, "size": { "x": 60.0, "y": 80.0 }, "pivot": { "x": 5.0, "y": 5.0 }, "scale": 1.0 },
              { "elementAtlasId": 3, "atlasId": 1, "origin": { "x": 130.0, "y": 140.0 }, "size": { "x": 90.0, "y": 100.0 }, "pivot": { "x": 0.0, "y": 0.0 }, "scale": 1.0 },
              { "elementAtlasId": 4, "atlasId": 1, "origin": { "x": 0.0, "y": 230.0 }, "size": { "x": 140.0, "y": 20.0 }, "pivot": { "x": 0.0, "y": 0.0 }, "scale": 1.0 }
            ]
          }
        },
        {
          "tagId": 13,
          "content": {
            "id": 1,
            "animationFrameCount": 1,
            "boundingBox": {},
            "pivotPoint": {},
            "linkageName": "Root",
            "tags": [
              { "tagId": 10, "content": [] },
              { "tagId": 12, "content": [{ "frame": 1, "state": [], "actions": [] }] },
              { "tagId": 0, "content": null }
            ]
          }
        }
      ]
    });
    let model = GafModel::from_value(json).expect("parse test model");
    let w = 256_u32;
    let h = 256_u32;
    let mut pixels = vec![0_u8; (w * h * 4) as usize];
    for y in 0..h {
      for x in 0..w {
        let idx = ((y * w + x) * 4) as usize;
        pixels[idx] = (x & 0xff) as u8;
        pixels[idx + 1] = (y & 0xff) as u8;
        pixels[idx + 2] = ((x ^ y) & 0xff) as u8;
        pixels[idx + 3] = 255;
      }
    }
    let src = [SourceAtlasBuffer {
      id: 1,
      width: w,
      height: h,
      format: AtlasRowFormat::Rgba8,
      pixels: &pixels,
    }];
    let cancel = AtomicBool::new(false);
    // Small threshold not exceeded -> None
    assert!(slice_large_atlases_cancellable(model.clone(), &src, 256, &cancel)
      .expect("no-op")
      .is_none());
    let (sliced_model, pages) = slice_large_atlases_cancellable(model.clone(), &src, 128, &cancel)
      .expect("slice")
      .expect("must slice");
    assert!(pages.len() >= 2);
    let page_map: BTreeMap<u32, &SlicedAtlas> = pages.iter().map(|p| (p.id, p)).collect();
    // Deduplicated elements 1 and 2 share exact atlas & origin (preserving .25 fractional x).
    let e1 = &sliced_model.elements()[&1];
    let e2 = &sliced_model.elements()[&2];
    assert_eq!(e1.atlas, e2.atlas);
    assert_eq!(e1.origin, e2.origin);
    assert!((e1.origin.x - e1.origin.x.floor() - 0.25).abs() < 1e-6);
    // Every element's copied pixels match the original sheet bit-for-bit.
    for (&id, orig) in model.elements() {
      let moved = &sliced_model.elements()[&id];
      let page = page_map[&moved.atlas];
      let sx = orig.origin.x.floor() as u32;
      let sy = orig.origin.y.floor() as u32;
      let sw = (orig.origin.x + orig.size.x).ceil() as u32 - sx;
      let sh = (orig.origin.y + orig.size.y).ceil() as u32 - sy;
      let dx = moved.origin.x.floor() as u32;
      let dy = moved.origin.y.floor() as u32;
      for row in 0..sh {
        let s_off = ((sy + row) * w + sx) as usize * 4;
        let d_off = ((dy + row) * page.width + dx) as usize * 4;
        assert_eq!(
          &pixels[s_off..s_off + sw as usize * 4],
          &page.pixels[d_off..d_off + sw as usize * 4]
        );
      }
    }

    // Oversized element (> max_dim) must sit on a locked page that never overlaps smaller elements.
    let (oversized_model, oversized_pages) =
      slice_large_atlases_cancellable(model.clone(), &src, 64, &cancel)
        .expect("oversized slice")
        .expect("must slice with oversized elements");
    let op_map: BTreeMap<u32, &SlicedAtlas> = oversized_pages.iter().map(|p| (p.id, p)).collect();
    for (&id, orig) in model.elements() {
      let moved = &oversized_model.elements()[&id];
      let page = op_map[&moved.atlas];
      let sx = orig.origin.x.floor() as u32;
      let sy = orig.origin.y.floor() as u32;
      let sw = (orig.origin.x + orig.size.x).ceil() as u32 - sx;
      let sh = (orig.origin.y + orig.size.y).ceil() as u32 - sy;
      let dx = moved.origin.x.floor() as u32;
      let dy = moved.origin.y.floor() as u32;
      for row in 0..sh {
        let s_off = ((sy + row) * w + sx) as usize * 4;
        let d_off = ((dy + row) * page.width + dx) as usize * 4;
        assert_eq!(
          &pixels[s_off..s_off + sw as usize * 4],
          &page.pixels[d_off..d_off + sw as usize * 4],
          "oversized element page must not be overwritten by smaller elements (id={id})"
        );
      }
    }
  }
}
