//! Pure conversion over owned source bytes. The CLI is the native composition
//! root; no filesystem, process, network, clock or engine access occurs here.
//! Unknown script/placement semantics fail before rasterization or publication.
mod atlas;
mod encode;
pub(crate) mod filter_bake;
mod sampling;
mod scripts;
mod source;
mod xml;

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, Ordering};

pub use source::{inspect, BakePlan, RasterKind, RasterRequest};

pub type Result<T> = std::result::Result<T, BakeError>;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FilterPolicy {
  /// Reject any visual semantics that are not strictly comparable in GAF.
  #[default]
  Strict,
  /// Keep native semantics and materialize the rest through deterministic
  /// per-frame proxy sampling. No runtime approximation is introduced.
  Contextual,
  /// Retain explicit runtime filter approximation for research use.
  NativeGaf,
}

/// Why a placement was replaced by a deterministic raster sequence.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SamplingReason {
  Filter,
  MorphShape,
  NegativeAlpha,
  MaskedRange,
  IsolatedLayer,
  /// Flash blend mode 11 (alpha) modulates the backdrop, so the whole
  /// display list is precomposed per frame.
  AlphaBlend,
  /// A live text character (`DefineText`/`DefineEditText`) has no GAF element;
  /// its placements are rasterized per frame from the proxy document.
  Text,
  /// Source blend modes precomposed into a flipbook so the baked GAF stays
  /// within the runtime renderer's backdrop-copy and suffix budgets.
  SourceBlend,
}

/// One sampled placement recorded in the bake manifest.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SamplingRecord {
  pub timeline: u32,
  pub object: u32,
  pub depth: i32,
  pub reason: SamplingReason,
  pub first_frame: u32,
  pub frames: u32,
  pub proxy_character: u16,
}

/// Raster geometry measured by the native raster adapter for a sampled frame.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct RasterGeometry {
  pub origin: [f32; 2],
  pub width: f32,
  pub height: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum ConversionNotice {
  RuntimeFilter {
    timeline: u32,
    object: u32,
    frame: u32,
    filter_index: usize,
  },
  FilterQuality {
    timeline: u32,
    object: u32,
    frame: u32,
    filter_index: usize,
    source_passes: u8,
  },
  GroupFilter {
    timeline: u32,
    object: u32,
    frame: u32,
  },
}

/// Verified source compositing that the GAF adapter applies after decoding.
/// These are not invented GAF wire filter numbers; the bake manifest carries
/// the placements so the local-pack adapter can reproduce the source blend.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SourceBlendMode {
  Add,
  Lighten,
  HardLight,
  Multiply,
  Screen,
  Overlay,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SourceBlendFrames {
  pub first_frame: u32,
  pub last_frame: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SourceBlendPlacement {
  pub timeline: u32,
  pub object: u32,
  pub mode: SourceBlendMode,
  /// Inclusive 1-based source frame range. `None` applies to every state.
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub frames: Option<SourceBlendFrames>,
}

impl SourceBlendPlacement {
  #[must_use]
  pub fn gaf(self) -> rocoedge_gaf::GafSourceBlendPlacement {
    rocoedge_gaf::GafSourceBlendPlacement {
      timeline: self.timeline,
      object: self.object,
      frames: self
        .frames
        .map(|frames| rocoedge_gaf::GafSourceBlendFrames {
          first_frame: frames.first_frame,
          last_frame: frames.last_frame,
        }),
      mode: match self.mode {
        SourceBlendMode::Add => rocoedge_gaf::GafSourceBlendMode::Add,
        SourceBlendMode::Lighten => rocoedge_gaf::GafSourceBlendMode::Lighten,
        SourceBlendMode::HardLight => rocoedge_gaf::GafSourceBlendMode::HardLight,
        SourceBlendMode::Multiply => rocoedge_gaf::GafSourceBlendMode::Multiply,
        SourceBlendMode::Screen => rocoedge_gaf::GafSourceBlendMode::Screen,
        SourceBlendMode::Overlay => rocoedge_gaf::GafSourceBlendMode::Overlay,
      },
    }
  }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BakePhase {
  Atlas,
  Cancelled,
  Encode,
  Filter,
  Options,
  Provenance,
  Read,
  Script,
  Serialize,
  Shape,
  Source,
  Timeline,
  Validation,
  Verify,
  Write,
  Xml,
}
impl std::fmt::Display for BakePhase {
  fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
    f.write_str(match self {
      Self::Atlas => "atlas",
      Self::Cancelled => "cancelled",
      Self::Encode => "encode",
      Self::Filter => "filter",
      Self::Options => "options",
      Self::Provenance => "provenance",
      Self::Read => "read",
      Self::Script => "script",
      Self::Serialize => "serialize",
      Self::Shape => "shape",
      Self::Source => "source",
      Self::Timeline => "timeline",
      Self::Validation => "validation",
      Self::Verify => "verify",
      Self::Write => "write",
      Self::Xml => "xml",
    })
  }
}
use BakePhase as Phase;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BakeError {
  pub phase: BakePhase,
  pub resource: String,
  pub detail: String,
}
impl std::fmt::Display for BakeError {
  fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
    write!(f, "{} [{}]: {}", self.phase, self.resource, self.detail)
  }
}
impl std::error::Error for BakeError {}
pub(crate) fn error(phase: BakePhase, resource: impl ToString, detail: impl ToString) -> BakeError {
  BakeError {
    phase,
    resource: resource.to_string(),
    detail: detail.to_string(),
  }
}
pub fn sha256(bytes: &[u8]) -> String {
  format!("{:x}", Sha256::digest(bytes))
}

/// Limits count source XML/scripts, expanded frame states, retained pixels and
/// final atlas pixels separately. The native supervisor also bounds wall time.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BakeOptions {
  pub linkage: String,
  pub scale: f32,
  pub density: f32,
  pub atlas_size: u32,
  pub max_pixel_bytes: u64,
  pub filter_policy: FilterPolicy,
  /// FFDec XML input bound. A few source movies exceed the default 32 MiB;
  /// raising it is a per-entry input decision, not a semantic relaxation.
  #[serde(default = "default_max_xml_bytes")]
  pub max_xml_bytes: u64,
  /// Add one full-range sequence to the linked root timeline when the source
  /// has no authored frame labels. Preview SWFs expose their idle animation as
  /// the whole `Spirit` timeline; the pack contract still requires an `IDLE`
  /// sequence so preview adapters can request it by name.
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub full_timeline_sequence: Option<String>,
  /// In contextual mode, precompose frames that carry source blend modes into
  /// normal-blend flipbook ranges so runtime source-composite budgets are met.
  #[serde(default, skip_serializing_if = "std::ops::Not::not")]
  pub precompose_source_blends: bool,
}
fn default_max_xml_bytes() -> u64 {
  32 * 1024 * 1024
}
impl Default for BakeOptions {
  fn default() -> Self {
    Self {
      linkage: "Spirit".into(),
      scale: 1.667,
      density: 2.0,
      atlas_size: 2048,
      max_pixel_bytes: 128 * 1024 * 1024,
      filter_policy: FilterPolicy::Strict,
      max_xml_bytes: default_max_xml_bytes(),
      full_timeline_sequence: None,
      precompose_source_blends: false,
    }
  }
}
impl BakeOptions {
  pub fn validate(&self) -> Result<()> {
    if self.linkage.is_empty()
      || self.linkage.len() > 256
      || self
        .full_timeline_sequence
        .as_deref()
        .is_some_and(|value| value.is_empty() || value.len() > 256)
      || !self.scale.is_finite()
      || !(0.1..=8.0).contains(&self.scale)
      || !self.density.is_finite()
      || !(0.25..=8.0).contains(&self.density)
      || !(64..=4096).contains(&self.atlas_size)
      || !self.atlas_size.is_power_of_two()
      || !(1024..=2048 * 1024 * 1024).contains(&self.max_pixel_bytes)
      || !(32 * 1024 * 1024..=256 * 1024 * 1024).contains(&self.max_xml_bytes)
    {
      return Err(error(
        Phase::Options,
        &self.linkage,
        "invalid scale, density, atlas, XML, pixel or sequence option",
      ));
    }
    Ok(())
  }
}

pub struct BakeContext<'a> {
  pub cancelled: &'a AtomicBool,
}
impl BakeContext<'_> {
  pub(crate) fn check(&self) -> Result<()> {
    if self.cancelled.load(Ordering::Acquire) {
      return Err(error(
        Phase::Cancelled,
        "conversion",
        "conversion cancelled",
      ));
    }
    Ok(())
  }
}

/// Scripts are keyed by their fully qualified SymbolClass name, not file order.
pub struct SourceInput<'a> {
  pub xml: &'a str,
  pub scripts: &'a BTreeMap<String, String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Provenance {
  pub swf_sha256: String,
  pub ffdec_sha256: String,
  pub ffdec_library_sha256: String,
  pub compiler_sha256: String,
  pub rasterizer: String,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FileRecord {
  pub name: String,
  pub bytes: usize,
  pub sha256: String,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Manifest {
  pub schema_version: u32,
  pub converter: String,
  pub source: Provenance,
  pub source_xml_sha256: String,
  pub source_scripts_sha256: String,
  pub options: BakeOptions,
  pub linkage: String,
  pub fps: u8,
  pub timelines: usize,
  pub elements: usize,
  pub decoded_atlas_bytes: u64,
  pub files: Vec<FileRecord>,
  pub notices: Vec<ConversionNotice>,
  /// Source composite placements that the GAF adapter applies after decoding.
  /// Older manifests omit this field; it then means no source blends.
  #[serde(default)]
  pub source_blends: Vec<SourceBlendPlacement>,
  /// Placements materialized by deterministic per-frame proxy sampling.
  /// Older manifests omit this field; it then means no sampled placements.
  #[serde(default)]
  pub samplings: Vec<SamplingRecord>,
}
pub struct BakedFile {
  pub name: String,
  pub bytes: Vec<u8>,
}
pub struct BakedBundle {
  pub manifest: Manifest,
  pub files: Vec<BakedFile>,
}
/// Raster PNGs must correspond exactly to the plan's character IDs. They are
/// rendered at `density` from FFDec's unfiltered local shape bounds.
pub fn bake(
  plan: &BakePlan,
  rasters: &BTreeMap<u32, Vec<u8>>,
  name: &str,
  provenance: Provenance,
  context: &BakeContext<'_>,
) -> Result<BakedBundle> {
  bake_with_geometry(plan, rasters, &BTreeMap::new(), name, provenance, context)
}

/// Bake with native-adapter geometry for contextual sampled frames. Ordinary
/// shapes and static filter proxies carry their geometry in the plan; sampled
/// proxy sprites are measured by the raster adapter because their display
/// rectangle depends on source animation, filters and masks.
pub fn bake_with_geometry(
  plan: &BakePlan,
  rasters: &BTreeMap<u32, Vec<u8>>,
  geometries: &BTreeMap<u32, RasterGeometry>,
  name: &str,
  provenance: Provenance,
  context: &BakeContext<'_>,
) -> Result<BakedBundle> {
  context.check()?;
  if name.is_empty()
    || name.len() > 80
    || !name
      .bytes()
      .all(|c| c.is_ascii_alphanumeric() || b"_-".contains(&c))
  {
    return Err(error(
      Phase::Options,
      name,
      "asset name must contain only ASCII letters, digits, _ or -",
    ));
  }
  for hash in [
    &provenance.swf_sha256,
    &provenance.ffdec_sha256,
    &provenance.ffdec_library_sha256,
    &provenance.compiler_sha256,
  ] {
    if hash.len() != 64 || !hash.bytes().all(|c| c.is_ascii_hexdigit()) {
      return Err(error(Phase::Provenance, hash, "expected a SHA256 digest"));
    }
  }
  if provenance.rasterizer.is_empty() || provenance.rasterizer.len() > 256 {
    return Err(error(
      Phase::Provenance,
      "rasterizer",
      "missing or excessive rasterizer identity",
    ));
  }
  let packed = atlas::pack(plan, rasters, geometries, name, context)?;
  let model = encode::encode(plan, &packed, context)?;
  let checked =
    rocoedge_gaf::GafBinary::read(&model).map_err(|e| error(Phase::Validation, name, e))?;
  let checked = if plan.source_blends.is_empty() {
    checked
  } else {
    let placements: Vec<_> = plan
      .source_blends
      .iter()
      .map(|placement| (*placement).gaf())
      .collect();
    checked
      .with_source_blends(&placements)
      .map_err(|e| error(Phase::Validation, name, e))?
  };
  let checked = std::rc::Rc::new(checked);
  rocoedge_gaf::GafRuntime::new(
    checked,
    &plan.options.linkage,
    rocoedge_gaf::GafCompatibility::Corrected,
  )
  .map_err(|e| error(Phase::Validation, name, e))?;
  let mut files = vec![BakedFile {
    name: format!("{name}.gaf.bin"),
    bytes: model,
  }];
  files.extend(packed.files);
  let records = files
    .iter()
    .map(|file| FileRecord {
      name: file.name.clone(),
      bytes: file.bytes.len(),
      sha256: sha256(&file.bytes),
    })
    .collect();
  Ok(BakedBundle {
    manifest: Manifest {
      schema_version: 1,
      converter: concat!("roco-swf-bake/", env!("CARGO_PKG_VERSION")).into(),
      source: provenance,
      source_xml_sha256: plan.xml_sha.clone(),
      source_scripts_sha256: plan.scripts_sha.clone(),
      options: plan.options.clone(),
      linkage: plan.options.linkage.clone(),
      fps: plan.fps,
      timelines: plan.timelines.len(),
      elements: packed.elements.len(),
      decoded_atlas_bytes: packed.decoded_bytes,
      files: records,
      notices: plan.notices.clone(),
      source_blends: plan.source_blends.clone(),
      samplings: plan.samplings.clone(),
    },
    files,
  })
}
