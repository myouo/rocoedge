use std::time::Instant;
use std::{collections::BTreeSet, env, fs, rc::Rc};

use rocoedge_gaf::{GafBinary, GafTimelineAdapter};

fn main() -> Result<(), String> {
  let path = env::args()
    .nth(1)
    .ok_or_else(|| "usage: inspect_preview <model.gaf.bin>".to_string())?;
  let bytes = fs::read(&path).map_err(|error| format!("read {path}: {error}"))?;
  if let Some(destination) = env::args().nth(2).filter(|arg| arg != "--actions") {
    let json = GafBinary::to_json(&bytes).map_err(|error| error.to_string())?;
    fs::write(&destination, json).map_err(|error| format!("write {destination}: {error}"))?;
  }
  let parse_started = Instant::now();
  let model = GafBinary::read(&bytes).map_err(|error| error.to_string())?;
  if env::args().any(|arg| arg == "--actions") {
    let adapter =
      GafTimelineAdapter::new(Rc::new(model), "Spirit").map_err(|error| error.to_string())?;
    for (name, definition) in adapter.definitions() {
      println!(
        "{name}: end={:?} markers={:?}",
        definition.end,
        definition
          .markers
          .iter()
          .map(|marker| (&marker.name, &marker.track))
          .collect::<Vec<_>>()
      );
    }
    return Ok(());
  }
  let parse_millis = parse_started.elapsed().as_millis();
  let slice_started = Instant::now();
  let preview = model
    .for_sequence("IDLE", "Spirit")
    .map_err(|error| error.to_string())?;
  let (cropped, regions) = preview
    .crop_atlas_regions()
    .map_err(|error| error.to_string())?;
  let slice_millis = slice_started.elapsed().as_millis();
  let all: BTreeSet<_> = model.atlases().iter().map(|atlas| atlas.id).collect();
  let needed: BTreeSet<_> = preview.atlases().iter().map(|atlas| atlas.id).collect();
  let cropped_pixels: i64 = regions
    .values()
    .map(|region| i64::from(region.width) * i64::from(region.height))
    .sum();
  println!(
        "atlases: full={} idle={} ids={needed:?}; cropped RGBA={} MiB; timelines={} elements={}; parse={} ms slice+crop={} ms",
        all.len(),
        needed.len(),
        cropped_pixels * 4 / (1024 * 1024),
        cropped.timelines().len(),
        cropped.elements().len(),
        parse_millis,
        slice_millis
    );
  let actions: Vec<_> = model
    .by_name("Spirit")
    .map_err(|error| error.to_string())?
    .sequences
    .iter()
    .filter(|(name, range)| name.as_str() != "Normal" && range.start < range.end)
    .map(|(name, _)| name.as_str())
    .collect();
  for action in &actions {
    let slice = model
      .for_sequence(action, "Spirit")
      .map_err(|error| error.to_string())?;
    let (_, regions) = slice
      .crop_atlas_regions()
      .map_err(|error| error.to_string())?;
    let pixels: i64 = regions
      .values()
      .map(|r| i64::from(r.width) * i64::from(r.height))
      .sum();
    let used: f32 = slice.elements().values().map(|e| e.size.x * e.size.y).sum();
    println!(
      "{action}: {} atlases; {} MiB cropped; {} MiB element pixels",
      regions.len(),
      pixels * 4 / 1024 / 1024,
      used * 4.0 / 1024.0 / 1024.0
    );
  }
  let combat = model
    .for_sequences(&actions, "Spirit")
    .map_err(|error| error.to_string())?;
  let (_, regions) = combat
    .crop_atlas_regions()
    .map_err(|error| error.to_string())?;
  let pixels: i64 = regions
    .values()
    .map(|r| i64::from(r.width) * i64::from(r.height))
    .sum();
  println!(
    "all sequences: {} atlases; {} MiB cropped",
    regions.len(),
    pixels * 4 / 1024 / 1024
  );
  Ok(())
}
