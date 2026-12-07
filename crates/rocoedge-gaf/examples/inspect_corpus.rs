//! Validate a downloaded public corpus with the real decoder and playback adapter.
use rocoedge_gaf::{GafBinary, GafCompatibility, GafModel, GafRuntime, GafTimelineAdapter};
use serde_json::{json, Value};
use std::{
  collections::{BTreeMap, BTreeSet},
  env, fs,
  io::{self, Write},
  rc::Rc,
};

fn collect_tags(tags: &Value, kinds: &mut BTreeSet<u64>) {
  if let Some(tags) = tags.as_array() {
    for tag in tags {
      if let Some(kind) = tag.get("tagId").and_then(Value::as_u64) {
        kinds.insert(kind);
      }
      if let Some(nested) = tag.get("content").and_then(|v| v.get("tags")) {
        collect_tags(nested, kinds);
      }
    }
  }
}

fn inspect(entry: &Value, idle_manifest: bool) -> Result<Value, String> {
  let path = entry
    .get("file")
    .and_then(Value::as_str)
    .ok_or("downloaded entry has no file")?;
  let bytes = fs::read(path).map_err(|e| format!("read {path}: {e}"))?;
  let decoded = GafBinary::to_json(&bytes).map_err(|e| e.to_string())?;
  let value: Value = serde_json::from_str(&decoded).map_err(|e| e.to_string())?;
  let mut kinds = BTreeSet::new();
  collect_tags(&value["tags"], &mut kinds);
  let mut result = json!({"path":entry["path"], "header": value["header"], "tags":kinds});
  let mut model = match GafModel::parse(&decoded) {
    Ok(model) => model,
    Err(error) => {
      result["state"] = json!("model_failed");
      result["error"] = json!(error.to_string());
      return Ok(result);
    }
  };
  let empty: Vec<_> = model
    .timelines()
    .values()
    .flat_map(|t| {
      t.sequences
        .iter()
        .filter(|(_, s)| s.start == s.end)
        .map(move |(name, s)| json!({"timeline":t.name,"name":name,"start":s.start,"end":s.end}))
    })
    .collect();
  let mut filters = BTreeMap::new();
  let mut actions = BTreeMap::new();
  let mut mask_states = 0usize;
  for timeline in model.timelines().values() {
    for frame in &timeline.frames {
      for state in &frame.states {
        mask_states += usize::from(state.mask.is_some());
        for filter in &state.filters {
          *filters
            .entry(format!("{:?}", filter.kind))
            .or_insert(0usize) += 1;
        }
      }
      for action in &frame.actions {
        *actions
          .entry(format!("{:?}", action.kind))
          .or_insert(0usize) += 1;
      }
    }
  }
  result["state"] = json!("parsed");
  result["emptyLabels"] = json!(empty);
  result["filters"] = json!(filters);
  result["actions"] = json!(actions);
  result["maskStates"] = json!(mask_states);
  result["timelines"] = json!(model.timelines().len());
  result["elements"] = json!(model.elements().len());
  result["linkages"] = json!(model
    .timelines()
    .values()
    .filter_map(|t| t.name.as_deref())
    .collect::<Vec<_>>());
  result["atlasSources"] = json!(model
    .atlases()
    .iter()
    .map(|a| json!({"id":a.id,"sources":a.sources}))
    .collect::<Vec<_>>());
  result["notices"] = json!(model
    .notices()
    .iter()
    .map(|n| format!("{n:?}"))
    .collect::<Vec<_>>());
  let dedicated = idle_manifest
    || entry
      .get("path")
      .and_then(Value::as_str)
      .is_some_and(|p| p.contains("-idle/"));
  let (linkage, action) = if dedicated {
    model = model
      .with_full_timeline_sequence("rootTimeline", "PREVIEW_IDLE")
      .map_err(|e| e.to_string())?;
    ("rootTimeline", "PREVIEW_IDLE")
  } else {
    ("Spirit", "IDLE")
  };
  let idle = (|| {
    let (cropped, regions) = model.for_sequence(action, linkage)?.crop_atlas_regions()?;
    let mut player = GafRuntime::new(Rc::new(cropped), linkage, GafCompatibility::Corrected)?;
    player.play(Some(action))?;
    let mut maximum_draws = 0;
    for _ in 0..24 {
      player.tick()?;
      maximum_draws = maximum_draws.max(player.draw_list()?.len());
    }
    Ok::<_, rocoedge_gaf::GafError>((regions.len(), maximum_draws))
  })();
  match idle {
    Ok((atlases, maximum_draws)) => {
      result["idle"] =
        json!({"state":"ready","atlases":atlases,"framesChecked":24,"maximumDraws":maximum_draws})
    }
    Err(error) => result["idle"] = json!({"state":"failed","error":error.to_string()}),
  }
  match GafTimelineAdapter::new(Rc::new(model), linkage) {
    Ok(adapter) => {
      result["playback"] =
        json!({"state":"ready","actions":adapter.definitions().keys().collect::<Vec<_>>()})
    }
    Err(error) => result["playback"] = json!({"state":"failed","error":error.to_string()}),
  }
  Ok(result)
}

fn main() -> Result<(), String> {
  let path = env::args()
    .nth(1)
    .ok_or("usage: inspect_corpus <download-manifest.json>")?;
  let document: Value = serde_json::from_slice(&fs::read(&path).map_err(|e| e.to_string())?)
    .map_err(|e| e.to_string())?;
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
      inspect(
        entry,
        matches!(
          document.get("kind").and_then(Value::as_str),
          Some("idle" | "big-manifest" | "small-manifest")
        ),
      )
      .unwrap_or_else(|error| json!({"path":entry["path"],"state":"decode_failed","error":error}))
    };
    serde_json::to_writer(&mut output, &result).map_err(|e| e.to_string())?;
    writeln!(output).map_err(|e| e.to_string())?;
    output.flush().map_err(|e| e.to_string())?;
    if (index + 1) % 128 == 0 {
      eprintln!("GAF inspect {}/{}", index + 1, entries.len());
    }
  }
  Ok(())
}
