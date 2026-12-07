//! Manual gate for a generated pet-model pack.
//!
//! Every manifest entry must decode, construct the runtime instance graph
//! (which enforces `INSTANCE_BUDGET`), and play IDLE. The pack path is
//! external evidence, so the test stays ignored in the normal suite and is
//! run explicitly with `ROCOEDGE_PET_PACK_MANIFEST`.

use std::{fs, path::PathBuf, rc::Rc};

use rocoedge_gaf::{GafBinary, GafCompatibility, GafRuntime};

#[test]
#[ignore = "requires a generated pack manifest via ROCOEDGE_PET_PACK_MANIFEST"]
fn every_pack_entry_constructs_and_plays_idle() {
  let manifest_path = PathBuf::from(
    std::env::var("ROCOEDGE_PET_PACK_MANIFEST").expect("ROCOEDGE_PET_PACK_MANIFEST"),
  );
  let root = manifest_path.parent().expect("pack root").to_path_buf();
  let manifest: serde_json::Value = serde_json::from_str(
    &fs::read_to_string(&manifest_path).expect("read pack manifest"),
  )
  .expect("parse pack manifest");
  let entries = manifest["entries"].as_array().expect("manifest entries");
  let mut failures = Vec::new();
  for entry in entries {
    let resource_id = entry["resourceId"].as_u64().unwrap_or(0);
    let model_path = entry["model"]["path"].as_str().unwrap_or("");
    let result = (|| -> Result<(), String> {
      let bytes = fs::read(root.join(model_path)).map_err(|error| error.to_string())?;
      let model = GafBinary::read(&bytes).map_err(|error| error.to_string())?;
      let mut runtime = GafRuntime::new(
        Rc::new(model),
        "Spirit",
        GafCompatibility::Corrected,
      )
      .map_err(|error| error.to_string())?;
      runtime
        .play(Some("IDLE"))
        .map_err(|error| error.to_string())?;
      runtime.tick().map_err(|error| error.to_string())?;
      Ok(())
    })();
    if let Err(message) = result {
      failures.push(format!("{resource_id}: {message}"));
    }
  }
  assert!(
    failures.is_empty(),
    "{} pack entries failed:\n{}",
    failures.len(),
    failures.join("\n")
  );
  println!(
    "{} pack entries constructed and played IDLE",
    entries.len()
  );
}
