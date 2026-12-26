//! Account-free CPU probe. Compare the same release profile and inputs.
//! No engine, texture decode, rendering or disk I/O inside the timed batches.
use std::{env, fs, hint::black_box, rc::Rc};

use std::time::Instant;
use rocoedge_gaf::{GafBinary, GafCompatibility, GafModel, GafRuntime};
use serde_json::{json, Value};

fn dense_model(count: u32) -> Result<GafModel, String> {
  let objects: Vec<Value> = (1..=count)
    .map(|id| json!({"objectId": id, "elementAtlasIdRef": 1, "type": 2}))
    .collect();
  let states: Vec<Value> = (1..=count)
    .map(|id| {
      json!({
        "objectIdRef": id, "depth": id, "alpha": 1,
        "hasColorTransform": false, "hasMask": false, "hasEffect": false,
        "matrix": {"a":1,"b":0,"c":0,"d":1,"tx":0,"ty":0}
      })
    })
    .collect();
  let model = json!({
    "header":{"versionMajor":4,"scaleValues":[1.0]},
    "tags":[
      {"tagId":9,"content":{"fps":24}},
      {"tagId":1,"content":{"scale":1,"atlases":[{"id":1,"sources":[]}],"elements":[
        {"elementAtlasId":1,"atlasId":1,"scale":1,"origin":{"x":0,"y":0},"pivot":{"x":0,"y":0},"size":{"x":1,"y":1}}
      ]}},
      {"tagId":13,"content":{"id":1,"linkageName":"Nested","animationFrameCount":1,"boundingBox":{},"pivotPoint":{},"tags":[
        {"tagId":10,"content":[{"objectId":1,"elementAtlasIdRef":1,"type":0}]},
        {"tagId":12,"content":[{"frame":1,"state":states.first().into_iter().collect::<Vec<_>>(),"actions":[]}]},
        {"tagId":0,"content":null}
      ]}},
      {"tagId":13,"content":{"id":0,"linkageName":"Spirit","animationFrameCount":2,"boundingBox":{},"pivotPoint":{},"tags":[
        {"tagId":10,"content":objects},
        {"tagId":12,"content":[{"frame":1,"state":states,"actions":[]},{"frame":2,"state":states,"actions":[]}]},
        {"tagId":6,"content":[{"id":"IDLE","start":1,"end":2}]},
        {"tagId":0,"content":null}
      ]}},
      {"tagId":0,"content":null}
    ]
  });
  GafModel::parse(&model.to_string()).map_err(|error| error.to_string())
}

fn measure(label: &str, model: GafModel, expected_draws: Option<usize>) -> Result<(), String> {
  let mut player = GafRuntime::new(Rc::new(model), "Spirit", GafCompatibility::Corrected)
    .map_err(|error| error.to_string())?;
  player
    .play(Some("IDLE"))
    .map_err(|error| error.to_string())?;
  for _ in 0..64 {
    player.tick().map_err(|error| error.to_string())?;
  }
  let draws = player
    .display_content()
    .map_err(|error| error.to_string())?
    .draw_count();
  if draws == 0 || expected_draws.is_some_and(|expected| expected != draws) {
    return Err(format!("{label}: unexpected draw count {draws}"));
  }
  const BATCH: u64 = 256;
  let mut times = Vec::new();
  for _ in 0..21 {
    let started = Instant::now();
    for _ in 0..BATCH {
      player.tick().map_err(|error| error.to_string())?;
      black_box(&player);
    }
    times.push(started.elapsed().as_nanos() / u128::from(BATCH));
  }
  times.sort_unstable();
  println!(
    "{label} instances={} draws={draws} median_ns={} p95_ns={}",
    player.instances().count(),
    times[10],
    times[19]
  );
  Ok(())
}

fn main() -> Result<(), String> {
  for count in [8, 64, 256, 1024] {
    measure(
      &format!("dense-{count}"),
      dense_model(count)?,
      Some(count as usize),
    )?;
  }
  for path in env::args().skip(1) {
    let bytes = fs::read(&path).map_err(|error| format!("{path}: {error}"))?;
    measure(
      &path,
      GafBinary::read(&bytes).map_err(|error| error.to_string())?,
      None,
    )?;
  }
  Ok(())
}
