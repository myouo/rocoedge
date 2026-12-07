//! Census the authored milestones of every combat effect asset with the real
//! decoder and playback adapter; no playback, no drawing.
//!
//! The combat presenter currently decides which GAF dispatch signal answers a
//! presentation event by probing candidate marker names at runtime
//! (`Scripts/combat_gaf_presenter.gd`). This example turns "which milestones
//! does this asset actually author" into checked-in data instead: it reads the
//! same download manifest the corpus audit writes, and prints one NDJSON record
//! per asset describing every action, its markers, its completion predicate and
//! the authored dispatch count behind each marker.
//!
//! `authoredCounts` is `null` — not `0` — when the marker sits on a branching or
//! replaying track: those have no finite certified cardinality
//! (`GafTimelineAdapter::authored_milestone_count`). `0` means the action is
//! linear and genuinely never dispatches that signal.
use rocoedge_gaf::{GafBinary, GafTimelineAdapter};
use serde_json::{json, Value};
use std::{
  env, fs,
  io::{self, Write},
  rc::Rc,
};

/// The action name the combat presenter plays for skill effect assets.
///
/// `combat_gaf_presenter.gd` prepares skill bundles with a full-timeline
/// sequence named `Normal`; public effect linkages are played by their own
/// sequence label and get no synthetic one.
const PREPARED_SEQUENCE: &str = "Normal";

fn inspect(entry: &Value) -> Result<Value, String> {
  let file = entry
    .get("file")
    .and_then(Value::as_str)
    .ok_or("downloaded entry has no file")?;
  let linkage = entry
    .get("linkage")
    .and_then(Value::as_str)
    .ok_or("downloaded entry has no linkage")?;
  let prepared = entry
    .get("preparedSequence")
    .and_then(Value::as_str)
    .is_some_and(|name| name == PREPARED_SEQUENCE);
  let bytes = fs::read(file).map_err(|error| format!("read {file}: {error}"))?;
  let model = GafBinary::read(&bytes).map_err(|error| error.to_string())?;
  let model = if prepared {
    model
      .with_full_timeline_sequence(linkage, PREPARED_SEQUENCE)
      .map_err(|error| error.to_string())?
  } else {
    model
  };
  let adapter =
    GafTimelineAdapter::new(Rc::new(model), linkage).map_err(|error| error.to_string())?;
  let mut actions = Vec::new();
  for (action, definition) in adapter.definitions() {
    let mut counts = serde_json::Map::new();
    for marker in &definition.markers {
      let count = adapter
        .authored_milestone_count(action, &marker.name)
        .map_err(|error| error.to_string())?;
      counts.insert(marker.name.clone(), json!(count));
    }
    actions.push(json!({
        "action": action,
        "markers": definition.markers.iter().map(|marker| json!({
            "name": marker.name,
            "track": marker.track,
            "signal": marker.signal,
        })).collect::<Vec<_>>(),
        "completion": definition.end.as_ref().map(|end| json!({
            "kind": format!("{:?}", end.kind),
            "track": end.track,
            "signal": end.signal,
            "frames": end.frames,
        })),
        "authoredCounts": counts,
    }));
  }
  Ok(json!({
      "kind": entry["kind"],
      "assetId": entry["assetId"],
      "linkage": linkage,
      "file": file,
      "state": "ready",
      "fps": adapter.definitions().values().next().and_then(|d| d.frames_per_second),
      "actions": actions,
  }))
}

fn main() -> Result<(), String> {
  let path = env::args()
    .nth(1)
    .ok_or("usage: inspect_milestones <milestone-manifest.json>")?;
  let document: Value =
    serde_json::from_slice(&fs::read(&path).map_err(|error| error.to_string())?)
      .map_err(|error| error.to_string())?;
  let entries = document
    .get("models")
    .and_then(Value::as_array)
    .ok_or("manifest has no models")?;
  let stdout = io::stdout();
  let mut output = io::BufWriter::new(stdout.lock());
  for (index, entry) in entries.iter().enumerate() {
    let result = if entry.get("state").and_then(Value::as_str) != Some("downloaded") {
      entry.clone()
    } else {
      inspect(entry).unwrap_or_else(|error| {
        let mut failed = entry.clone();
        failed["state"] = json!("inspect_failed");
        failed["error"] = json!(error);
        failed
      })
    };
    serde_json::to_writer(&mut output, &result).map_err(|error| error.to_string())?;
    writeln!(output).map_err(|error| error.to_string())?;
    output.flush().map_err(|error| error.to_string())?;
    if (index + 1) % 128 == 0 {
      eprintln!("GAF milestone inspect {}/{}", index + 1, entries.len());
    }
  }
  Ok(())
}
