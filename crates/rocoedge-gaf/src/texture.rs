//! Engine-independent atlas packing, slicing, and combat projection scaling
//! rules (`COMBAT_PET_ACTIONS`, `MAX_DECODED_ATLAS_BYTES`,
//! `combat_decoded_atlas_budget`, `combat_pixel_scale`).
//! The caller owns pixel format selection, decoding, resource budgets, and GPU uploads.

use crate::{GafAtlasRegion, GafElementAtlasLocation, GafError, GafModel, GafResult, Vec2};
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, Ordering};

/// Default maximum width/height for a single GPU upload slice (1024×1024 RGBA8 = 4 MiB).
pub const MAX_UPLOAD_SLICE_DIM: u32 = 1024;

/// Maximum decoded pixel count for one combat pet projection (128M px across
/// all projected atlases). Yields 256 MiB in 16-bit RGBA4444 (mobile) and
/// 512 MiB in 32-bit RGBA8 (desktop) so desktop does not lose resolution when
/// uploading native RGBA8 textures.
pub const MAX_COMBAT_ATLAS_PIXELS: u64 = 128 * 1024 * 1024;

/// Reduced combat pet pixel ceiling for low-RAM mobile devices (3–4 GB RAM).
/// 48M px in 16-bit RGBA4444 caps one combat pet at 96 MiB pre-slice (124.8 MiB
/// post-slice), trading resolution on mega-atlas pets for LMK stability.
pub const LOW_RAM_COMBAT_ATLAS_PIXELS: u64 = 48 * 1024 * 1024;

/// Decoded atlas memory budget for 16-bit RGBA4444 / mobile and general GAF
/// bundles (256 MiB across all projected atlases).
pub const MAX_DECODED_ATLAS_BYTES: u64 = MAX_COMBAT_ATLAS_PIXELS * 2;

/// Decoded combat pet atlas memory budget for 32-bit RGBA8 desktop bundles
/// (512 MiB across all projected atlases, matching the 128M-pixel ceiling).
pub const MAX_DESKTOP_DECODED_ATLAS_BYTES: u64 = MAX_COMBAT_ATLAS_PIXELS * 4;

/// Format-aware decoded combat pet atlas byte budget for an explicit pixel ceiling.
pub const fn combat_decoded_atlas_budget_for_pixels(
  format: AtlasRowFormat,
  max_pixels: u64,
) -> u64 {
  max_pixels.saturating_mul(format.bytes_per_pixel())
}

/// Format-aware decoded combat pet atlas byte budget (constant 128M-pixel
/// ceiling: 512 MiB for desktop RGBA8, 256 MiB for mobile RGBA4444).
pub const fn combat_decoded_atlas_budget(format: AtlasRowFormat) -> u64 {
  combat_decoded_atlas_budget_for_pixels(format, MAX_COMBAT_ATLAS_PIXELS)
}

/// Post-slice byte upper bound matching `plan_slice_large_atlases`'s 1.3×
/// shelf-packing guard so derived-cache inspection and output admission accept
/// legitimately sliced bundles whose shelf padding exceeds `pre_slice_budget`.
pub const fn max_sliced_atlas_bytes(pre_slice_budget: u64) -> u64 {
  pre_slice_budget.saturating_mul(13) / 10
}

/// Canonical combat pet action sequences selected on `Spirit` for `CombatPet` projection.
pub const COMBAT_PET_ACTIONS: &[&str] = &[
  "APPEAR",
  "IDLE",
  "MAGIC_START",
  "MAGIC_FOCUS",
  "MAGIC_END",
  "ATTACK",
  "BTS",
  "STB",
  "MISS",
  "DEAD",
  "UNDER_ATTACK",
  "BEAT_DOWN",
  "TRANSFORM",
  "ANTITRANSFORM",
];

/// Compute the ceil-rounded integer pixel dimension for a resampled atlas axis.
pub fn scaled_dimension(value: u32, factor: f32) -> u32 {
  ((value as f32 * factor).ceil() as u32).max(1)
}

/// Sum projected decoded texture bytes across cropped atlas regions at `factor`.
pub fn projected_combat_texture_bytes(
  regions: &BTreeMap<u32, GafAtlasRegion>,
  factor: f32,
  format: AtlasRowFormat,
) -> u64 {
  regions.values().fold(0_u64, |total, region| {
    let width = scaled_dimension(region.width.max(0) as u32, factor);
    let height = scaled_dimension(region.height.max(0) as u32, factor);
    total.saturating_add(u64::from(width) * u64::from(height) * format.bytes_per_pixel())
  })
}

/// Select the largest scale factor in `[0.25, 1.0]` whose ceil-rounded atlas
/// dimensions fit within `budget` bytes for `format`.
pub fn combat_pixel_scale_for_budget(
  regions: &BTreeMap<u32, GafAtlasRegion>,
  format: AtlasRowFormat,
  budget: u64,
) -> GafResult<f32> {
  if projected_combat_texture_bytes(regions, 1.0, format) <= budget {
    return Ok(1.0);
  }
  let mut low = 0.25_f32;
  let mut high = 1.0_f32;
  if projected_combat_texture_bytes(regions, low, format) > budget {
    return Err(GafError::invalid(
      "Combat pet exceeds its decoded atlas budget even at 25% resolution",
    ));
  }
  // Ceil-rounded dimensions, rather than coarse quality tiers, decide the
  // largest scale that really fits. An 8 MiB excess must not discard 44% of pixels.
  for _ in 0..24 {
    let candidate = (low + high) / 2.0;
    if projected_combat_texture_bytes(regions, candidate, format) <= budget {
      low = candidate;
    } else {
      high = candidate;
    }
  }
  Ok(low)
}

/// Select the largest scale factor in `[0.25, 1.0]` whose ceil-rounded atlas
/// dimensions fit within [`combat_decoded_atlas_budget`] for `format`.
pub fn combat_pixel_scale(
  regions: &BTreeMap<u32, GafAtlasRegion>,
  format: AtlasRowFormat,
) -> GafResult<f32> {
  combat_pixel_scale_for_budget(regions, format, combat_decoded_atlas_budget(format))
}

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
  let row_stride = usize::try_from(u64::from(source_width) * 4)
    .map_err(|_| GafError::invalid("Atlas source offset exceeds addressable memory."))?;
  if target_width == width && target_height == height {
    let x_byte_start = usize::try_from(u64::from(x) * 4)
      .map_err(|_| GafError::invalid("Atlas source offset exceeds addressable memory."))?;
    let x_byte_end = usize::try_from(u64::from(x + width) * 4)
      .map_err(|_| GafError::invalid("Atlas source offset exceeds addressable memory."))?;
    for row in 0..target_height {
      if cancelled.load(std::sync::atomic::Ordering::Acquire) {
        return Err(GafError::invalid("GAF pixel packing was cancelled."));
      }
      let source_y = y + row;
      let row_start = (source_y as usize)
        .checked_mul(row_stride)
        .ok_or_else(|| GafError::invalid("Atlas source offset exceeds addressable memory."))?;
      let row_slice = source
        .get(row_start + x_byte_start..row_start + x_byte_end)
        .ok_or_else(|| GafError::invalid("Truncated atlas source pixel."))?;
      match format {
        AtlasRowFormat::Rgba8 => packed.extend_from_slice(row_slice),
        AtlasRowFormat::Rgba4444 => {
          for pixel in row_slice.chunks_exact(4) {
            if let [r, g, b, a] = *pixel {
              packed.extend_from_slice(&rgba4444_pixel([r, g, b, a]));
            }
          }
        }
      }
    }
    return Ok(packed);
  }

  // Downsampling uses an exact alpha-weighted box/area filter over each
  // destination pixel's source footprint so non-integer scales (e.g. 0.949× or
  // 0.671×) keep thin 1px Flash outlines intact without dropping scanlines or
  // bleeding transparent RGB into sprite edges.
  let x_spans = build_area_spans(x, width, target_width);
  let y_spans = build_area_spans(y, height, target_height);
  for y_span in &y_spans {
    if cancelled.load(std::sync::atomic::Ordering::Acquire) {
      return Err(GafError::invalid("GAF pixel packing was cancelled."));
    }
    for x_span in &x_spans {
      let mut sum_w = 0.0_f32;
      let mut sum_wa = 0.0_f32;
      let mut sum_r = 0.0_f32;
      let mut sum_g = 0.0_f32;
      let mut sum_b = 0.0_f32;
      for sy in y_span.start..y_span.end {
        let wy = axis_overlap_weight(sy, y_span);
        let row_start = (sy as usize)
          .checked_mul(row_stride)
          .ok_or_else(|| GafError::invalid("Atlas source offset exceeds addressable memory."))?;
        let row_slice = source
          .get(row_start..row_start + row_stride)
          .ok_or_else(|| GafError::invalid("Truncated atlas source pixel."))?;
        for sx in x_span.start..x_span.end {
          let w = wy * axis_overlap_weight(sx, x_span);
          let off = (sx as usize) * 4;
          let pixel = row_slice
            .get(off..off + 4)
            .ok_or_else(|| GafError::invalid("Truncated atlas source pixel."))?;
          if let [r, g, b, a] = *pixel {
            let alpha = f32::from(a);
            let wa = w * alpha;
            sum_w += w;
            sum_wa += wa;
            sum_r += wa * f32::from(r);
            sum_g += wa * f32::from(g);
            sum_b += wa * f32::from(b);
          }
        }
      }
      let out_a = if sum_w > 0.0 {
        (sum_wa / sum_w).round().clamp(0.0, 255.0) as u8
      } else {
        0
      };
      let pixel = if sum_wa > 0.0 {
        [
          (sum_r / sum_wa).round().clamp(0.0, 255.0) as u8,
          (sum_g / sum_wa).round().clamp(0.0, 255.0) as u8,
          (sum_b / sum_wa).round().clamp(0.0, 255.0) as u8,
          out_a,
        ]
      } else {
        [0, 0, 0, 0]
      };
      match format {
        AtlasRowFormat::Rgba8 => packed.extend_from_slice(&pixel),
        AtlasRowFormat::Rgba4444 => packed.extend_from_slice(&rgba4444_pixel(pixel)),
      }
    }
  }
  Ok(packed)
}

#[derive(Clone, Copy)]
struct AreaSpan {
  start: u32,
  end: u32,
  first_weight: f32,
  last_weight: f32,
}

fn build_area_spans(origin: u32, source: u32, target: u32) -> Vec<AreaSpan> {
  let scale = f64::from(source) / f64::from(target);
  let max_end = origin + source;
  let mut spans = Vec::with_capacity(target as usize);
  for index in 0..target {
    let f0 = f64::from(index) * scale;
    let f1 = (f64::from(index + 1) * scale).min(f64::from(source));
    let i0 = (f0.floor() as u32).min(source.saturating_sub(1));
    let mut i1 = (f1.ceil() as u32).clamp(i0 + 1, source);
    if i1 <= i0 {
      i1 = (i0 + 1).min(source);
    }
    let start = origin + i0;
    let end = (origin + i1).min(max_end);
    let (first_weight, last_weight) = if end == start + 1 {
      let w = (f1 - f0).max(1e-6) as f32;
      (w, w)
    } else {
      let first = (f64::from(i0 + 1) - f0).clamp(0.0, 1.0) as f32;
      let last = (f1 - f64::from(i1 - 1)).clamp(0.0, 1.0) as f32;
      (first, last)
    };
    spans.push(AreaSpan {
      start,
      end,
      first_weight,
      last_weight,
    });
  }
  spans
}

#[inline]
fn axis_overlap_weight(coord: u32, span: &AreaSpan) -> f32 {
  if coord == span.start {
    span.first_weight
  } else if coord + 1 == span.end {
    span.last_weight
  } else {
    1.0
  }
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
    let need_w = rect
      .w
      .checked_add(if self.cursor_x > 0 { pad } else { 0 })?;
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

/// Portable OpenGL ES 3.0 texture dimension ceiling (`GL_MAX_TEXTURE_SIZE = 4096`
/// on many older/mid-range Mali, Adreno and PowerVR mobile GPUs). Atlases wider
/// or taller than this must still be sliced even when their total pixel area is
/// small (strip atlases) or shelf packing slightly exceeds the 1.3× heuristic.
pub const MAX_PORTABLE_GPU_TEXTURE_DIM: u32 = 4_096;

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
    || !source_dims.iter().any(|&(_, w, h, _)| {
      u64::from(w) * u64::from(h) > max_pixels
        || w > MAX_PORTABLE_GPU_TEXTURE_DIM
        || h > MAX_PORTABLE_GPU_TEXTURE_DIM
    })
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
    let exceeds_portable_gpu_dim =
      src_w > MAX_PORTABLE_GPU_TEXTURE_DIM || src_h > MAX_PORTABLE_GPU_TEXTURE_DIM;
    let can_slice = src_pixels > max_pixels || exceeds_portable_gpu_dim;
    let mut keep_unsliced = !can_slice;

    let mut elem_rects: Vec<(u32, SourceRect, f32, f32, f32, f32)> = Vec::new();
    let mut unique_rects: BTreeMap<SourceRect, ()> = BTreeMap::new();
    if can_slice {
      elem_rects.reserve(atlas_elements.len());
      for &(elem_id, ox, oy, sw, sh) in atlas_elements {
        if !ox.is_finite()
          || !oy.is_finite()
          || !sw.is_finite()
          || !sh.is_finite()
          || sw <= 0.0
          || sh <= 0.0
        {
          keep_unsliced = true;
          break;
        }
        let ox_d = f64::from(ox);
        let oy_d = f64::from(oy);
        let rx = ox_d.floor() as i64;
        let ry = oy_d.floor() as i64;
        let rx2 = (ox_d + f64::from(sw)).ceil() as i64;
        let ry2 = (oy_d + f64::from(sh)).ceil() as i64;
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
        let frac_x = (ox_d - rx as f64) as f32;
        let frac_y = (oy_d - ry as f64) as f32;
        elem_rects.push((elem_id, rect, frac_x, frac_y, sw, sh));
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
      if !keep_unsliced
        && !exceeds_portable_gpu_dim
        && total_packed_pixels > src_pixels.saturating_mul(13) / 10
      {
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
        for (elem_id, rect, frac_x, frac_y, sw, sh) in elem_rects {
          let Some(&(page_offset, dx, dy)) = rect_to_dest.get(&rect) else {
            return Err(GafError::invalid("Missing sliced element destination."));
          };
          let Some(page) = planned_pages.get(page_offset) else {
            return Err(GafError::invalid("Missing sliced atlas page dimensions."));
          };
          let origin_x = relocate_origin_within_span(dx, rect.w, frac_x, sw, page.width)?;
          let origin_y = relocate_origin_within_span(dy, rect.h, frac_y, sh, page.height)?;
          locations.insert(
            elem_id,
            GafElementAtlasLocation {
              atlas: base_id + page_offset as u32,
              origin: Vec2::new(origin_x, origin_y),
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
    return Err(GafError::invalid(
      "Source atlas buffer mismatch for planned slice.",
    ));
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
        return Err(GafError::invalid(
          "Sliced atlas destination write out of bounds.",
        ));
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
    || !sources.iter().any(|src| {
      u64::from(src.width) * u64::from(src.height) > max_pixels
        || src.width > MAX_PORTABLE_GPU_TEXTURE_DIM
        || src.height > MAX_PORTABLE_GPU_TEXTURE_DIM
    })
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
    let exceeds_portable_gpu_dim =
      src.width > MAX_PORTABLE_GPU_TEXTURE_DIM || src.height > MAX_PORTABLE_GPU_TEXTURE_DIM;
    let can_slice = src_pixels > max_pixels || exceeds_portable_gpu_dim;
    let mut keep_unsliced = !can_slice;

    let mut elem_rects: Vec<(u32, SourceRect, f32, f32, f32, f32)> = Vec::new();
    let mut unique_rects: BTreeMap<SourceRect, ()> = BTreeMap::new();
    if can_slice {
      elem_rects.reserve(atlas_elements.len());
      for &(elem_id, ox, oy, sw, sh) in atlas_elements {
        if !ox.is_finite()
          || !oy.is_finite()
          || !sw.is_finite()
          || !sh.is_finite()
          || sw <= 0.0
          || sh <= 0.0
        {
          keep_unsliced = true;
          break;
        }
        let ox_d = f64::from(ox);
        let oy_d = f64::from(oy);
        let rx = ox_d.floor() as i64;
        let ry = oy_d.floor() as i64;
        let rx2 = (ox_d + f64::from(sw)).ceil() as i64;
        let ry2 = (oy_d + f64::from(sh)).ceil() as i64;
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
        let frac_x = (ox_d - rx as f64) as f32;
        let frac_y = (oy_d - ry as f64) as f32;
        elem_rects.push((elem_id, rect, frac_x, frac_y, sw, sh));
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
      let total_packed_pixels: u64 = pages.iter().fold(0_u64, |acc, p| {
        acc.saturating_add(u64::from(p.width) * u64::from(p.height))
      });
      if !keep_unsliced
        && !exceeds_portable_gpu_dim
        && total_packed_pixels > src_pixels.saturating_mul(13) / 10
      {
        keep_unsliced = true;
      }

      if !keep_unsliced && !pages.is_empty() {
        let base_id = next_atlas_id;
        let page_count = u32::try_from(pages.len())
          .map_err(|_| GafError::invalid("Sliced atlas count overflow."))?;
        let page_dims: Vec<(u32, u32)> = pages.iter().map(|p| (p.width, p.height)).collect();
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
                return Err(GafError::invalid(
                  "Sliced atlas destination write out of bounds.",
                ));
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
        for (elem_id, rect, frac_x, frac_y, sw, sh) in elem_rects {
          let Some(&(page_offset, dx, dy)) = rect_to_dest.get(&rect) else {
            return Err(GafError::invalid("Missing sliced element destination."));
          };
          let Some(&(page_w, page_h)) = page_dims.get(page_offset) else {
            return Err(GafError::invalid("Missing sliced atlas page dimensions."));
          };
          let origin_x = relocate_origin_within_span(dx, rect.w, frac_x, sw, page_w)?;
          let origin_y = relocate_origin_within_span(dy, rect.h, frac_y, sh, page_h)?;
          locations.insert(
            elem_id,
            GafElementAtlasLocation {
              atlas: base_id + page_offset as u32,
              origin: Vec2::new(origin_x, origin_y),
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

/// Relocate an element's single-axis origin into its copied integer pixel span
/// `[dest, dest + span]` on a sliced page.
///
/// Shifting a sub-pixel fraction from a smaller integer coordinate to a larger
/// `dest` can bump `dest as f32 + frac` up by 1 ULP so that
/// `(dest as f32 + frac) + size > (dest + span) as f32`. Nudging `origin` down
/// by the minimal IEEE-754 ULPs keeps the element strictly inside its own copied
/// pixel span, preventing both `Rect2::encloses` failures at the page border and
/// sub-pixel bleed into neighbouring packed sprites.
fn relocate_origin_within_span(
  dest: u32,
  span: u32,
  frac: f32,
  size: f32,
  page_dim: u32,
) -> GafResult<f32> {
  if !frac.is_finite() || !size.is_finite() || size <= 0.0 || span == 0 {
    return Err(GafError::invalid("Invalid sliced element span or size."));
  }
  let span_end = dest
    .checked_add(span)
    .ok_or_else(|| GafError::invalid("Sliced element destination overflow."))?;
  if span_end > page_dim {
    return Err(GafError::invalid(
      "Sliced element span exceeds target page dimensions.",
    ));
  }
  let min_origin = dest as f32;
  let max_end = span_end as f32;
  let max_end_d = f64::from(span_end);
  let mut origin = (min_origin + frac.clamp(0.0, 1.0)).max(min_origin);
  if origin + size > max_end || f64::from(origin) + f64::from(size) > max_end_d {
    origin = (max_end - size).min(origin).max(min_origin);
    while origin > min_origin
      && (origin + size > max_end || f64::from(origin) + f64::from(size) > max_end_d)
    {
      origin = f32::from_bits(origin.to_bits().saturating_sub(1));
    }
  }
  if origin < min_origin
    || origin + size > max_end
    || f64::from(origin) + f64::from(size) > max_end_d
  {
    return Err(GafError::invalid(format!(
      "Relocated element exceeds sliced span [{dest}, {span_end}] (frac={frac}, size={size})."
    )));
  }
  Ok(origin)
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
  fn crop_and_area_resampling_do_not_read_neighbouring_art() {
    // 4×2 sheet: columns 0 and 3 sit outside the 2×2 crop at x=1..3 and carry
    // bright green so any out-of-crop read would pollute the green channel.
    let mut source: Vec<u8> = (0..8).flat_map(|value| [value * 17, 0, 0, 255]).collect();
    for row in 0..2 {
      for col in [0_usize, 3_usize] {
        let off = (row * 4 + col) * 4;
        source[off + 1] = 255;
      }
    }
    // Crop (1,0)-(3,2) contains red values [17, 34, 85, 102], average = 59.5 -> 60.
    // Quantized RGBA4444 nibble: (60 + 8) / 17 = 4 -> 0x400f.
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
    assert_eq!(packed, 0x400f_u16.to_ne_bytes());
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
    assert_eq!(packed_rgba8, [60, 0, 0, 255]);
  }

  #[test]
  fn area_downsampling_avoids_transparent_halo_and_preserves_thin_strokes() {
    // Opaque pure red beside fully transparent black: alpha-weighted averaging
    // keeps RGB at pure red (255, 0, 0) with 50% alpha instead of dark (128, 0, 0).
    let edge = [255_u8, 0, 0, 255, 0, 0, 0, 0];
    let down = pack_atlas_cancellable(
      &edge,
      2,
      1,
      region(2, 1),
      1,
      1,
      AtlasRowFormat::Rgba8,
      &AtomicBool::new(false),
    )
    .expect("area downsample alpha edge");
    assert_eq!(down, [255, 0, 0, 128]);

    // A 1px opaque dark line at x=1 inside a 3px transparent row: nearest-neighbor
    // at 3 -> 2 drops column 1 completely (`sample_coordinate` picks 0 and 2), while
    // area filtering preserves non-zero coverage of the stroke.
    let stroke = [0_u8, 0, 0, 0, 20, 20, 20, 255, 0, 0, 0, 0];
    let preserved = pack_atlas_cancellable(
      &stroke,
      3,
      1,
      region(3, 1),
      2,
      1,
      AtlasRowFormat::Rgba8,
      &AtomicBool::new(false),
    )
    .expect("area downsample thin stroke");
    assert!(preserved[3] > 0 && preserved[7] > 0);
    assert_eq!(preserved[0..3], [20, 20, 20]);
    assert_eq!(preserved[4..7], [20, 20, 20]);
  }

  #[test]
  fn combat_pixel_scale_preserves_constant_pixel_ceiling_across_desktop_and_mobile() {
    assert_eq!(
      combat_decoded_atlas_budget(AtlasRowFormat::Rgba4444),
      256 * 1024 * 1024
    );
    assert_eq!(
      combat_decoded_atlas_budget(AtlasRowFormat::Rgba8),
      512 * 1024 * 1024
    );
    assert_eq!(
      max_sliced_atlas_bytes(combat_decoded_atlas_budget(AtlasRowFormat::Rgba8)),
      (512 * 1024 * 1024_u64 * 13) / 10
    );
    // 100M px (400 MiB RGBA8 / 200 MiB RGBA4444) fits at 1.0x on both desktop and mobile.
    let big_fit: BTreeMap<u32, GafAtlasRegion> =
      (1..=25).map(|id| (id, region(2000, 2000))).collect();
    assert_eq!(
      combat_pixel_scale(&big_fit, AtlasRowFormat::Rgba8).unwrap(),
      1.0
    );
    assert_eq!(
      combat_pixel_scale(&big_fit, AtlasRowFormat::Rgba4444).unwrap(),
      1.0
    );
    // 150M px (like D3018: ~572 MiB RGBA8) selects the identical ~0.94x scale on both platforms.
    let huge: BTreeMap<u32, GafAtlasRegion> = (1..=45).map(|id| (id, region(1826, 1826))).collect();
    let desktop_scale = combat_pixel_scale(&huge, AtlasRowFormat::Rgba8).unwrap();
    let mobile_scale = combat_pixel_scale(&huge, AtlasRowFormat::Rgba4444).unwrap();
    assert!((desktop_scale - mobile_scale).abs() < 1e-6);
    assert!(desktop_scale > 0.90 && desktop_scale < 1.0);
    assert!(
      projected_combat_texture_bytes(&huge, desktop_scale, AtlasRowFormat::Rgba8)
        <= combat_decoded_atlas_budget(AtlasRowFormat::Rgba8)
    );
  }

  #[test]
  fn desktop_rgba8_budget_restores_full_resolution_for_previously_shrunk_pet_scales() {
    // Pre-fix desktop counted RGBA8 bytes against the mobile 256 MiB byte cap
    // (64 Mi-pixel budget), shrinking pets between 64 and 128 Mi-pixels.
    // These synthetic square regions reproduce the pre-fix scale factors
    // reported for the affected official corpus; the shared 128M-pixel ceiling
    // must restore full resolution on desktop RGBA8 without shrinking mobile.
    let legacy_desktop_budget = 256 * 1024 * 1024_u64;
    for (name, dimension) in [
      ("D133081", 8330), // ~0.983x under the old 256 MiB RGBA8 cap
      ("D2810", 9240),   // ~0.887x
      ("D3300", 9895),   // ~0.828x
      ("D3266", 10155),  // ~0.807x
      ("D3316", 10645),  // ~0.770x
    ] {
      let regions: BTreeMap<u32, GafAtlasRegion> = [(1, region(dimension, dimension))].into();
      let desktop_bytes = projected_combat_texture_bytes(&regions, 1.0, AtlasRowFormat::Rgba8);
      assert!(
        desktop_bytes > legacy_desktop_budget,
        "{name} fixture must exceed the pre-fix 256 MiB RGBA8 budget at 1.0x"
      );
      assert!(
        desktop_bytes <= combat_decoded_atlas_budget(AtlasRowFormat::Rgba8),
        "{name} fixture must fit the shared 128M-pixel desktop budget"
      );
      assert_eq!(
        combat_pixel_scale(&regions, AtlasRowFormat::Rgba8).unwrap(),
        1.0,
        "{name} must keep full resolution on desktop RGBA8"
      );
      assert_eq!(
        combat_pixel_scale(&regions, AtlasRowFormat::Rgba4444).unwrap(),
        1.0,
        "{name} must keep full resolution on mobile RGBA4444"
      );
    }

    // D3018 (~148.8M px) also exceeded the legacy 128M-pixel RGBA4444 ceiling:
    // the old 256 MiB RGBA8 cap selected ~0.672x, while the shared pixel ceiling
    // selects the same ~0.95x scale on desktop RGBA8 and mobile RGBA4444.
    let d3018: BTreeMap<u32, GafAtlasRegion> = [(1, region(12200, 12200))].into();
    let desktop_scale = combat_pixel_scale(&d3018, AtlasRowFormat::Rgba8).unwrap();
    let mobile_scale = combat_pixel_scale(&d3018, AtlasRowFormat::Rgba4444).unwrap();
    let legacy_scale =
      (((legacy_desktop_budget / 4) as f64) / (12200.0_f64 * 12200.0_f64)).sqrt() as f32;
    assert!((desktop_scale - mobile_scale).abs() < 1e-6);
    assert!(desktop_scale > 0.94 && desktop_scale < 1.0);
    assert!((legacy_scale - 0.6716).abs() < 0.003);
    assert!(desktop_scale > legacy_scale + 0.25);
    assert!(
      projected_combat_texture_bytes(&d3018, desktop_scale, AtlasRowFormat::Rgba8)
        <= combat_decoded_atlas_budget(AtlasRowFormat::Rgba8)
    );
    assert!(
      projected_combat_texture_bytes(&d3018, desktop_scale + 0.001, AtlasRowFormat::Rgba8)
        > combat_decoded_atlas_budget(AtlasRowFormat::Rgba8)
    );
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
    assert!(
      slice_large_atlases_cancellable(model.clone(), &src, 256, &cancel)
        .expect("no-op")
        .is_none()
    );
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

  #[test]
  fn slice_large_atlases_clamps_d3316_and_d3092_subpixel_relocation_ulp_overshoot() {
    // Reproduces real official pets D3316 (`origin=(0.467285,0.328613), size=(128.532761,405.609375)`
    // relocated to `dx=870` on a 999px-wide page -> naive `870.467285 + 128.532761 = 999.000061 > 999.0`)
    // and D3092 (`origin=(0.0,0.244507), size=(1761.724609,458.755524)` -> naive `459.000031 > 459.0`),
    // plus a deterministic sweep of sub-pixel fractional widths/heights across shelf offsets.
    let mut elements = vec![
      // Large anchor elements that push the D3316 sprite onto `dx = 870` on page 1.
      serde_json::json!({
        "elementAtlasId": 1, "atlasId": 1,
        "origin": { "x": 10.0, "y": 10.0 },
        "size": { "x": 869.0, "y": 407.0 },
        "pivot": { "x": 0.0, "y": 0.0 }, "scale": 0.76965725
      }),
      // Exact D3316 element dimensions with fractional origin.
      serde_json::json!({
        "elementAtlasId": 183, "atlasId": 1,
        "origin": { "x": 10.467285_f64, "y": 500.328613_f64 },
        "size": { "x": 128.532761_f64, "y": 405.609375_f64 },
        "pivot": { "x": 0.0, "y": 0.0 }, "scale": 0.76965725
      }),
      // Exact D3092 oversized-width element with fractional y origin.
      serde_json::json!({
        "elementAtlasId": 46, "atlasId": 1,
        "origin": { "x": 0.0, "y": 1000.244507_f64 },
        "size": { "x": 1761.724609_f64, "y": 458.755524_f64 },
        "pivot": { "x": 0.0, "y": 0.0 }, "scale": 0.7068652
      }),
    ];
    // Deterministic sweep of fractional origins and complementary sizes whose sum
    // sits right on an integer boundary (`frac + (k - frac) == k`), the exact class
    // of inputs that triggers 1-ULP overshoot when shifted to larger shelf offsets.
    let mut next_id = 200_u32;
    for i in 1..=60_u32 {
      let factor = 0.7068652_f32 + (i as f32) * 0.0031_f32;
      let raw_ox = 17.0_f32 + (i as f32) * 23.0_f32;
      let raw_oy = 1500.0_f32 + ((i % 10) as f32) * 41.0_f32;
      let raw_sw = 61.0_f32 + ((i * 7) % 190) as f32;
      let raw_sh = 53.0_f32 + ((i * 11) % 130) as f32;
      let ox = raw_ox * factor;
      let oy = raw_oy * factor;
      let sw = raw_sw * factor;
      let sh = raw_sh * factor;
      elements.push(serde_json::json!({
        "elementAtlasId": next_id, "atlasId": 1,
        "origin": { "x": ox, "y": oy },
        "size": { "x": sw, "y": sh },
        "pivot": { "x": 0.0, "y": 0.0 }, "scale": factor
      }));
      next_id += 1;
    }

    let json = serde_json::json!({
      "header": { "versionMajor": 4, "scaleValues": [1.0] },
      "tags": [
        { "tagId": 9, "content": { "fps": 30 } },
        {
          "tagId": 1,
          "content": {
            "scale": 1.0,
            "atlases": [{ "id": 1, "sources": [{ "source": "a.png", "csf": 1.0 }] }],
            "elements": elements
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
    let model = GafModel::from_value(json).expect("parse regression model");
    let src_w = 1800_u32;
    let src_h = 2000_u32;
    let src_dims = [(1_u32, src_w, src_h, AtlasRowFormat::Rgba8)];

    // 1. Streaming slice planner path (`plan_slice_large_atlases`).
    let plan = plan_slice_large_atlases(model.clone(), &src_dims, MAX_UPLOAD_SLICE_DIM)
      .expect("plan slice")
      .expect("must split large atlas");
    let mut plan_page_dims = BTreeMap::new();
    match plan.per_source.get(&1).expect("atlas 1 plan") {
      SourceAtlasPlan::Split(pages) => {
        for p in pages {
          plan_page_dims.insert(p.id, (p.width, p.height));
        }
      }
      other => panic!("expected Split plan, got {other:?}"),
    }
    plan
      .rebound_model
      .validate_atlas_element_bounds(&plan_page_dims)
      .expect("planned streaming model must satisfy exact Rect2::encloses bounds");

    // 2. Non-streaming buffer slicer path (`slice_large_atlases_cancellable`).
    let pixels = vec![0_u8; (src_w as usize) * (src_h as usize) * 4];
    let src = [SourceAtlasBuffer {
      id: 1,
      width: src_w,
      height: src_h,
      format: AtlasRowFormat::Rgba8,
      pixels: &pixels,
    }];
    let cancel = AtomicBool::new(false);
    let (sliced_model, sliced_pages) =
      slice_large_atlases_cancellable(model.clone(), &src, MAX_UPLOAD_SLICE_DIM, &cancel)
        .expect("slice buffer")
        .expect("must slice large atlas buffer");
    let sliced_dims: BTreeMap<u32, (u32, u32)> = sliced_pages
      .iter()
      .map(|p| (p.id, (p.width, p.height)))
      .collect();
    sliced_model
      .validate_atlas_element_bounds(&sliced_dims)
      .expect("buffer-sliced model must satisfy exact Rect2::encloses bounds");

    // Both paths must agree identically on every element's atlas and relocated origin.
    assert_eq!(plan_page_dims, sliced_dims);
    for (&id, planned_elem) in plan.rebound_model.elements() {
      let sliced_elem = sliced_model.elements().get(&id).expect("sliced elem");
      assert_eq!(planned_elem.atlas, sliced_elem.atlas);
      assert_eq!(planned_elem.origin, sliced_elem.origin);
      assert_eq!(planned_elem.size, sliced_elem.size);
    }
  }

  #[test]
  fn strip_atlas_over_4096_px_is_always_sliced_on_both_paths() {
    // 8192x128 has the same pixel count as 1024x1024, so a pure pixel-area
    // threshold would skip slicing and upload an 8192px texture that fails or
    // crashes on GL_MAX_TEXTURE_SIZE = 4096 mobile GPUs.
    let json = serde_json::json!({
      "header": { "versionMajor": 4, "scaleValues": [1.0] },
      "tags": [
        { "tagId": 9, "content": { "fps": 30 } },
        {
          "tagId": 1,
          "content": {
            "scale": 1.0,
            "atlases": [{ "id": 1, "sources": [{ "source": "strip.png", "csf": 1.0 }] }],
            "elements": [
              { "elementAtlasId": 1, "atlasId": 1, "origin": { "x": 0.0, "y": 0.0 }, "size": { "x": 200.0, "y": 100.0 }, "pivot": { "x": 0.0, "y": 0.0 }, "scale": 1.0 },
              { "elementAtlasId": 2, "atlasId": 1, "origin": { "x": 7900.0, "y": 0.0 }, "size": { "x": 200.0, "y": 100.0 }, "pivot": { "x": 0.0, "y": 0.0 }, "scale": 1.0 }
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
    let model = GafModel::from_value(json).expect("parse strip model");
    let src_w = 8192_u32;
    let src_h = 128_u32;
    let src_dims = [(1_u32, src_w, src_h, AtlasRowFormat::Rgba8)];

    let plan = plan_slice_large_atlases(model.clone(), &src_dims, MAX_UPLOAD_SLICE_DIM)
      .expect("plan strip slice")
      .expect("strip atlas > 4096px must be sliced");
    match plan.per_source.get(&1).expect("atlas 1") {
      SourceAtlasPlan::Split(pages) => {
        assert!(!pages.is_empty());
        for page in pages {
          assert!(page.width <= MAX_PORTABLE_GPU_TEXTURE_DIM);
          assert!(page.height <= MAX_PORTABLE_GPU_TEXTURE_DIM);
        }
      }
      other => panic!("expected Split for >4096px strip atlas, got {other:?}"),
    }

    let pixels = vec![0_u8; (src_w as usize) * (src_h as usize) * 4];
    let src = [SourceAtlasBuffer {
      id: 1,
      width: src_w,
      height: src_h,
      format: AtlasRowFormat::Rgba8,
      pixels: &pixels,
    }];
    let cancel = AtomicBool::new(false);
    let (_sliced_model, pages) =
      slice_large_atlases_cancellable(model, &src, MAX_UPLOAD_SLICE_DIM, &cancel)
        .expect("slice strip buffer")
        .expect("strip atlas buffer > 4096px must be sliced");
    assert!(!pages.is_empty());
    for page in &pages {
      assert!(page.width <= MAX_PORTABLE_GPU_TEXTURE_DIM);
      assert!(page.height <= MAX_PORTABLE_GPU_TEXTURE_DIM);
    }
  }
}
