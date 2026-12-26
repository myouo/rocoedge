//! Thin native file adapter. The Python entry owns FFDec/resvg children and
//! atomic publication; the reusable library receives bytes only.
use clap::{Args, Parser, Subcommand};
use roco_swf_bake::BakePhase as Phase;
use roco_swf_bake::{
  bake_with_geometry, inspect, sha256, BakeContext, BakeError, BakeOptions, FilterPolicy, Manifest,
  Provenance, RasterGeometry, SourceInput,
};
use std::{
  collections::{BTreeMap, BTreeSet},
  fs,
  io::Read,
  path::{Path, PathBuf},
  sync::atomic::AtomicBool,
};

#[derive(Parser)]
#[command(version, about = "Source-led SWF to compatible GAF 5.9 compiler")]
struct Cli {
  #[command(subcommand)]
  command: Command,
}
#[derive(Subcommand)]
enum Command {
  Plan {
    #[command(flatten)]
    input: Input,
    #[arg(long)]
    proxy_xml: Option<PathBuf>,
  },
  Pack {
    #[command(flatten)]
    input: Input,
    #[arg(long)]
    rasters: PathBuf,
    #[arg(long)]
    geometry: Option<PathBuf>,
    #[arg(long)]
    output: PathBuf,
    #[arg(long)]
    name: String,
    #[arg(long)]
    swf_sha256: String,
    #[arg(long)]
    ffdec_sha256: String,
    #[arg(long)]
    ffdec_library_sha256: String,
    #[arg(long)]
    compiler_sha256: String,
    #[arg(long)]
    rasterizer: String,
  },
  Verify {
    directory: PathBuf,
  },
  VerifyPack {
    directory: PathBuf,
  },
}
#[derive(Args)]
struct Input {
  #[arg(long)]
  xml: PathBuf,
  #[arg(long)]
  scripts: PathBuf,
  #[arg(long, default_value = "Spirit")]
  linkage: String,
  #[arg(long, default_value_t = 1.667)]
  scale: f32,
  #[arg(long, default_value_t = 2.0)]
  density: f32,
  #[arg(long, default_value_t = 2048)]
  atlas_size: u32,
  #[arg(long, default_value_t = 128)]
  pixel_budget_mib: u64,
  #[arg(long, default_value_t = 32 * 1024 * 1024)]
  max_xml_bytes: u64,
  /// Add this sequence over the whole linked root timeline when the source has
  /// no authored frame labels (used for preview-only idle SWFs).
  #[arg(long)]
  full_timeline_sequence: Option<String>,
  #[arg(long, value_enum, default_value = "strict")]
  filter_policy: CliFilterPolicy,
  /// Precompose frames with source blend modes into normal-blend flipbooks.
  #[arg(long)]
  precompose_source_blends: bool,
}
#[derive(Clone, Copy, clap::ValueEnum)]
enum CliFilterPolicy {
  Strict,
  Contextual,
  NativeGaf,
}
impl From<CliFilterPolicy> for FilterPolicy {
  fn from(value: CliFilterPolicy) -> Self {
    match value {
      CliFilterPolicy::Strict => Self::Strict,
      CliFilterPolicy::Contextual => Self::Contextual,
      CliFilterPolicy::NativeGaf => Self::NativeGaf,
    }
  }
}
fn failure(
  phase: Phase,
  path: impl std::fmt::Display,
  detail: impl std::fmt::Display,
) -> BakeError {
  BakeError {
    phase,
    resource: path.to_string(),
    detail: detail.to_string(),
  }
}
fn read(path: &Path, limit: usize) -> Result<Vec<u8>, BakeError> {
  let mut bytes = Vec::new();
  fs::File::open(path)
    .map_err(|e| failure(Phase::Read, path.display(), e))?
    .take(limit as u64 + 1)
    .read_to_end(&mut bytes)
    .map_err(|e| failure(Phase::Read, path.display(), e))?;
  if bytes.len() > limit {
    return Err(failure(
      Phase::Read,
      path.display(),
      format!("exceeds {limit} bytes"),
    ));
  }
  Ok(bytes)
}
fn scripts(root: &Path) -> Result<BTreeMap<String, String>, BakeError> {
  let mut directories = vec![(root.to_path_buf(), 0)];
  let mut result = BTreeMap::new();
  let mut total = 0usize;
  while let Some((directory, depth)) = directories.pop() {
    if depth > 32 {
      return Err(failure(
        Phase::Read,
        directory.display(),
        "script directory nesting exceeds 32",
      ));
    }
    for entry in
      fs::read_dir(&directory).map_err(|e| failure(Phase::Read, directory.display(), e))?
    {
      let entry = entry.map_err(|e| failure(Phase::Read, directory.display(), e))?;
      let path = entry.path();
      let kind = entry
        .file_type()
        .map_err(|e| failure(Phase::Read, path.display(), e))?;
      if kind.is_symlink() {
        return Err(failure(
          Phase::Read,
          path.display(),
          "source symlinks unsupported",
        ));
      }
      if kind.is_dir() {
        directories.push((path, depth + 1));
      } else if path.extension().is_some_and(|extension| extension == "as") {
        let bytes = read(&path, 1024 * 1024)?;
        total = total.saturating_add(bytes.len());
        if result.len() >= 10_000 || total > 32 * 1024 * 1024 {
          return Err(failure(
            Phase::Read,
            root.display(),
            "script inventory budget exceeded",
          ));
        }
        let relative = path
          .strip_prefix(root)
          .map_err(|e| failure(Phase::Read, path.display(), e))?
          .with_extension("");
        let parts = relative
          .iter()
          .map(|part| {
            part
              .to_str()
              .ok_or_else(|| failure(Phase::Read, path.display(), "non UTF-8 class path"))
          })
          .collect::<Result<Vec<_>, _>>()?;
        let name = parts
          .iter()
          .map(|part| {
            part
              .strip_prefix('§')
              .and_then(|part| part.strip_suffix('§'))
              .unwrap_or(part)
          })
          .collect::<Vec<_>>()
          .join(".");
        let source =
          String::from_utf8(bytes).map_err(|e| failure(Phase::Read, path.display(), e))?;
        if result.insert(name.clone(), source).is_some() {
          return Err(failure(Phase::Read, name, "duplicate class source"));
        }
      }
    }
  }
  Ok(result)
}
fn plan(input: Input, context: &BakeContext<'_>) -> Result<roco_swf_bake::BakePlan, BakeError> {
  let max_xml_bytes = usize::try_from(input.max_xml_bytes)
    .map_err(|_| failure(Phase::Options, "max XML bytes", "exceeds platform size"))?;
  let xml = String::from_utf8(read(&input.xml, max_xml_bytes)?)
    .map_err(|e| failure(Phase::Read, input.xml.display(), e))?;
  let scripts = scripts(&input.scripts)?;
  let max_pixel_bytes = input
    .pixel_budget_mib
    .checked_mul(1024 * 1024)
    .ok_or_else(|| failure(Phase::Options, "pixel budget", "overflow"))?;
  inspect(
    SourceInput {
      xml: &xml,
      scripts: &scripts,
    },
    BakeOptions {
      linkage: input.linkage,
      scale: input.scale,
      density: input.density,
      atlas_size: input.atlas_size,
      max_pixel_bytes,
      filter_policy: input.filter_policy.into(),
      max_xml_bytes: input.max_xml_bytes,
      full_timeline_sequence: input.full_timeline_sequence,
      precompose_source_blends: input.precompose_source_blends,
    },
    context,
  )
}
fn write_json(value: &impl serde::Serialize) -> Result<(), BakeError> {
  println!(
    "{}",
    serde_json::to_string_pretty(value).map_err(|e| failure(Phase::Serialize, "result", e))?
  );
  Ok(())
}
fn safe_file(name: &str) -> bool {
  !name.is_empty()
    && name.len() <= 128
    && name
      .bytes()
      .all(|c| c.is_ascii_alphanumeric() || b"._-".contains(&c))
    && name != "."
    && name != ".."
}
fn verify(directory: &Path) -> Result<Manifest, BakeError> {
  let manifest: Manifest =
    serde_json::from_slice(&read(&directory.join("manifest.json"), 1024 * 1024)?)
      .map_err(|e| failure(Phase::Verify, directory.display(), e))?;
  manifest.options.validate()?;
  if manifest.linkage != manifest.options.linkage {
    return Err(failure(
      Phase::Verify,
      directory.display(),
      "linkage/options mismatch",
    ));
  }
  if manifest.schema_version != 1
    || manifest.files.len() > 33
    || manifest.decoded_atlas_bytes > manifest.options.max_pixel_bytes
  {
    return Err(failure(
      Phase::Verify,
      directory.display(),
      "unsupported schema or bundle budget",
    ));
  }
  if manifest.options.filter_policy == FilterPolicy::Strict && !manifest.notices.is_empty() {
    return Err(failure(
      Phase::Verify,
      directory.display(),
      "strict bundle contains approximation notices",
    ));
  }
  let mut names = BTreeSet::new();
  let mut model = None;
  let mut png_sizes = BTreeMap::new();
  let mut pixel_bytes = 0u64;
  for file in &manifest.files {
    if !safe_file(&file.name) || !names.insert(file.name.clone()) {
      return Err(failure(
        Phase::Verify,
        &file.name,
        "unsafe/duplicate filename",
      ));
    }
    let bytes = read(&directory.join(&file.name), 64 * 1024 * 1024)?;
    if bytes.len() != file.bytes || sha256(&bytes) != file.sha256 {
      return Err(failure(Phase::Verify, &file.name, "size/SHA256 mismatch"));
    }
    if file.name.ends_with(".gaf.bin") {
      if model.is_some() {
        return Err(failure(Phase::Verify, &file.name, "multiple GAF models"));
      }
      model = Some(
        rocoedge_gaf::GafBinary::read(&bytes).map_err(|e| failure(Phase::Verify, &file.name, e))?,
      );
    } else if file.name.ends_with(".png") {
      let (width, height) =
        image::ImageReader::with_format(std::io::Cursor::new(&bytes), image::ImageFormat::Png)
          .into_dimensions()
          .map_err(|e| failure(Phase::Verify, &file.name, e))?;
      if width == 0 || height == 0 || width > 4096 || height > 4096 {
        return Err(failure(
          Phase::Verify,
          &file.name,
          "invalid atlas dimensions",
        ));
      }
      pixel_bytes = pixel_bytes.saturating_add(u64::from(width) * u64::from(height) * 4);
      if pixel_bytes > manifest.options.max_pixel_bytes {
        return Err(failure(
          Phase::Verify,
          &file.name,
          "decoded pixel budget exceeded",
        ));
      }
      let mut limits = image::Limits::default();
      limits.max_alloc = Some(manifest.options.max_pixel_bytes);
      let mut reader =
        image::ImageReader::with_format(std::io::Cursor::new(&bytes), image::ImageFormat::Png);
      reader.limits(limits);
      reader
        .decode()
        .map_err(|e| failure(Phase::Verify, &file.name, e))?;
      png_sizes.insert(file.name.clone(), (width, height));
    } else {
      return Err(failure(
        Phase::Verify,
        &file.name,
        "unexpected bundle file type",
      ));
    }
  }
  let model =
    model.ok_or_else(|| failure(Phase::Verify, directory.display(), "missing GAF model"))?;
  let model = if manifest.source_blends.is_empty() {
    model
  } else {
    let placements: Vec<_> = manifest
      .source_blends
      .iter()
      .map(|placement| (*placement).gaf())
      .collect();
    model
      .with_source_blends(&placements)
      .map_err(|e| failure(Phase::Verify, directory.display(), e))?
  };
  if pixel_bytes != manifest.decoded_atlas_bytes || model.fps() != i32::from(manifest.fps) {
    return Err(failure(
      Phase::Verify,
      directory.display(),
      "manifest pixel/FPS mismatch",
    ));
  }
  model
    .by_name(&manifest.linkage)
    .map_err(|e| failure(Phase::Verify, &manifest.linkage, e))?;
  let mut selected = BTreeMap::new();
  for atlas in model.atlases() {
    let [(name, _)] = atlas.sources.as_slice() else {
      return Err(failure(
        Phase::Verify,
        atlas.id,
        "expected one atlas source",
      ));
    };
    let size = png_sizes
      .get(name)
      .copied()
      .ok_or_else(|| failure(Phase::Verify, name, "missing declared atlas"))?;
    selected.insert(atlas.id, size);
  }
  if selected.len() != png_sizes.len() {
    return Err(failure(
      Phase::Verify,
      directory.display(),
      "unreferenced/missing PNG",
    ));
  }
  for element in model.elements().values() {
    let (width, height) = selected
      .get(&element.atlas)
      .copied()
      .ok_or_else(|| failure(Phase::Verify, element.id, "missing element atlas"))?;
    if element.origin.x < 0.0
      || element.origin.y < 0.0
      || element.origin.x + element.size.x > width as f32
      || element.origin.y + element.size.y > height as f32
    {
      return Err(failure(
        Phase::Verify,
        element.id,
        "element rectangle outside atlas",
      ));
    }
  }
  Ok(manifest)
}
fn read_geometry(path: Option<&Path>) -> Result<BTreeMap<u32, RasterGeometry>, BakeError> {
  let Some(path) = path else {
    return Ok(BTreeMap::new());
  };
  let raw: BTreeMap<String, RasterGeometry> =
    serde_json::from_slice(&read(path, 16 * 1024 * 1024)?)
      .map_err(|e| failure(Phase::Read, path.display(), e))?;
  let mut result = BTreeMap::new();
  for (key, value) in raw {
    let id: u32 = key.parse().map_err(|_| {
      failure(
        Phase::Read,
        path.display(),
        format!("invalid raster id {key:?}"),
      )
    })?;
    if result.insert(id, value).is_some() {
      return Err(failure(Phase::Read, path.display(), "duplicate raster id"));
    }
  }
  Ok(result)
}
fn run() -> Result<(), BakeError> {
  let cancelled = AtomicBool::new(false);
  let context = BakeContext {
    cancelled: &cancelled,
  };
  match Cli::parse().command {
    Command::Plan { input, proxy_xml } => {
      let plan = plan(input, &context)?;
      if let (Some(path), Some(xml)) = (proxy_xml, plan.filter_proxy_xml()) {
        fs::write(&path, xml).map_err(|e| failure(Phase::Write, path.display(), e))?;
      }
      write_json(&plan)
    }
    Command::Pack {
      input,
      rasters,
      geometry,
      output,
      name,
      swf_sha256,
      ffdec_sha256,
      ffdec_library_sha256,
      compiler_sha256,
      rasterizer,
    } => {
      let plan = plan(input, &context)?;
      let mut images = BTreeMap::new();
      for request in plan.raster_requests() {
        images.insert(
          request.character,
          read(
            &rasters.join(format!("{}.png", request.character)),
            32 * 1024 * 1024,
          )?,
        );
      }
      let geometries = read_geometry(geometry.as_deref())?;
      let bundle = bake_with_geometry(
        &plan,
        &images,
        &geometries,
        &name,
        Provenance {
          swf_sha256,
          ffdec_sha256,
          ffdec_library_sha256,
          compiler_sha256,
          rasterizer,
        },
        &context,
      )?;
      fs::create_dir(&output).map_err(|e| failure(Phase::Write, output.display(), e))?;
      for file in &bundle.files {
        fs::write(output.join(&file.name), &file.bytes)
          .map_err(|e| failure(Phase::Write, &file.name, e))?;
      }
      fs::write(
        output.join("manifest.json"),
        serde_json::to_vec_pretty(&bundle.manifest)
          .map_err(|e| failure(Phase::Serialize, "manifest", e))?,
      )
      .map_err(|e| failure(Phase::Write, output.display(), e))?;
      write_json(&verify(&output)?)
    }
    Command::Verify { directory } => write_json(&verify(&directory)?),
    Command::VerifyPack { directory } => write_json(&verify_pack(&directory)?),
  }
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct PackManifestScan {
  entries: Vec<PackEntryScan>,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct PackEntryScan {
  resource_id: u32,
  #[serde(default)]
  preview_idle: bool,
  model: PackFileScan,
  #[serde(default)]
  source_blends: Vec<roco_swf_bake::SourceBlendPlacement>,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct PackFileScan {
  path: String,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct PackScanFailure {
  resource_id: u32,
  preview_idle: bool,
  error: String,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct PackScanReport {
  total: usize,
  passed: usize,
  failed: Vec<PackScanFailure>,
}

fn verify_pack(directory: &Path) -> Result<PackScanReport, BakeError> {
  let manifest: PackManifestScan =
    serde_json::from_slice(&read(&directory.join("manifest.json"), 32 * 1024 * 1024)?)
      .map_err(|e| failure(Phase::Verify, directory.display(), e))?;
  let mut passed = 0usize;
  let mut failed = Vec::new();
  for entry in &manifest.entries {
    let model_path = directory.join(&entry.model.path);
    let bytes = match read(&model_path, 32 * 1024 * 1024) {
      Ok(bytes) => bytes,
      Err(err) => {
        failed.push(PackScanFailure {
          resource_id: entry.resource_id,
          preview_idle: entry.preview_idle,
          error: err.to_string(),
        });
        continue;
      }
    };
    let model = match rocoedge_gaf::GafBinary::read(&bytes) {
      Ok(model) => model,
      Err(err) => {
        failed.push(PackScanFailure {
          resource_id: entry.resource_id,
          preview_idle: entry.preview_idle,
          error: err.to_string(),
        });
        continue;
      }
    };
    let model = if entry.source_blends.is_empty() {
      model
    } else {
      let placements: Vec<_> = entry.source_blends.iter().map(|p| (*p).gaf()).collect();
      match model.with_source_blends(&placements) {
        Ok(model) => model,
        Err(err) => {
          failed.push(PackScanFailure {
            resource_id: entry.resource_id,
            preview_idle: entry.preview_idle,
            error: err.to_string(),
          });
          continue;
        }
      }
    };
    let model = std::rc::Rc::new(model);
    let linkage = if model.by_name("Spirit").is_ok() {
      "Spirit"
    } else {
      "rootTimeline"
    };
    let actions: Vec<String> = match model.by_name(linkage) {
      Ok(root) => {
        let mut names: Vec<String> = root.sequences.keys().cloned().collect();
        names.sort();
        if names.is_empty() {
          vec!["Normal".to_string()]
        } else {
          names
        }
      }
      Err(err) => {
        failed.push(PackScanFailure {
          resource_id: entry.resource_id,
          preview_idle: entry.preview_idle,
          error: err.to_string(),
        });
        continue;
      }
    };
    match rocoedge_gaf::validate_action_renderability(&model, linkage, &actions, 1.0, None) {
      Ok(()) => passed += 1,
      Err(err) => failed.push(PackScanFailure {
        resource_id: entry.resource_id,
        preview_idle: entry.preview_idle,
        error: err.to_string(),
      }),
    }
  }
  Ok(PackScanReport {
    total: manifest.entries.len(),
    passed,
    failed,
  })
}
fn main() {
  if let Err(error) = run() {
    match serde_json::to_string(&error) {
      Ok(json) => eprintln!("{json}"),
      Err(_) => eprintln!("{error}"),
    }
    std::process::exit(1);
  }
}
