//! Source-pinned corpus regression. The same runner builds against the pre-change library.
//! Captures actual submitted draw streams and drawn marker order, without a GPU or game session.
use rocoedge_gaf::{
  AnimationFrameStamp, AnimationPlayMode, AnimationRequest, GafBinary, GafModel,
  GafPlaybackController, Mat3x2,
};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
  cell::{Cell, RefCell},
  collections::BTreeMap,
  error::Error,
  fs,
  io::{self, Write},
  rc::Rc,
};
type Result<T> = std::result::Result<T, Box<dyn Error>>;

fn matrix(hash: &mut Sha256, m: Mat3x2) {
  for n in [m.m11, m.m12, m.m21, m.m22, m.m31, m.m32] {
    hash.update(n.to_bits().to_le_bytes());
  }
}
fn text(hash: &mut Sha256, s: &str) {
  hash.update((s.len() as u64).to_le_bytes());
  hash.update(s.as_bytes());
}

fn probe(
  model: Rc<GafModel>,
  linkage: &str,
  action: &str,
  held: bool,
  cycle_allowed: bool,
) -> Result<Value> {
  let source = GafPlaybackController::new(Rc::clone(&model), linkage)?;
  let request = AnimationRequest {
    action: action.into(),
    mode: if held {
      AnimationPlayMode::Loop
    } else {
      AnimationPlayMode::Once
    },
    stop_at_milestone: None,
  };
  let cycle = !held && !source.supports(&request) && cycle_allowed && source.supports_cycle(action);
  if !source.supports(&request) && !cycle {
    let detail = source
      .player()
      .with_timeline(|a| match a.resolve(&request) {
        Ok(d) => format!("{:?}", d.validate(request.mode)),
        Err(e) => e.to_string(),
      });
    return Ok(json!({"action":action,"held":held,"state":"unavailable","detail":detail}));
  }
  let stamp = Rc::new(Cell::<Option<AnimationFrameStamp>>::new(None));
  let sink = Rc::clone(&stamp);
  let hash = Rc::new(RefCell::new(Sha256::new()));
  let capture = Rc::clone(&hash);
  capture
    .borrow_mut()
    .update(format!("{:?}", model.elements()).as_bytes());
  let draws = Rc::new(Cell::new(0u32));
  let submitted = Rc::clone(&draws);
  let maximum = Rc::new(Cell::new(0usize));
  let max = Rc::clone(&maximum);
  source.on_frame_ready(move |frame| {
    sink.set(Some(frame.stamp));
    submitted.set(submitted.get() + 1);
    max.set(max.get().max(frame.content.draw_count()));
    let mut hash = capture.borrow_mut();
    hash.update((frame.content.draw_count() as u64).to_le_bytes());
    let Some(draws) = frame.content.flat_draws() else {
      // Composite geometry is a different explicit stream. Preserve the old
      // digest byte-for-byte for ordinary inputs and fingerprint this tree too.
      text(&mut hash, &format!("{:?}", frame.content));
      return Ok(());
    };
    for draw in draws {
      text(&mut hash, &draw.path);
      hash.update(draw.object.id.to_le_bytes());
      hash.update(draw.object.reference.to_le_bytes());
      text(&mut hash, &format!("{:?}", draw.object.kind));
      matrix(&mut hash, draw.transform);
      for v in [draw.color.mult, draw.color.offset] {
        for f in [v.x, v.y, v.z, v.w] {
          hash.update(f.to_bits().to_le_bytes());
        }
      }
      hash.update((draw.filters.len() as u64).to_le_bytes());
      if !draw.filters.is_empty() {
        text(&mut hash, &format!("{:?}", draw.filters));
      }
      hash.update((draw.masks.len() as u64).to_le_bytes());
      for mask in &draw.masks {
        text(&mut hash, &format!("{mask:?}"));
      }
    }
    Ok(())
  });
  let markers = Rc::new(RefCell::new(BTreeMap::<String, u32>::new()));
  let counts = Rc::clone(&markers);
  let order = Rc::new(RefCell::new(Vec::<String>::new()));
  let observed = Rc::clone(&order);
  source.on_milestone_reached(move |m| {
    *counts.borrow_mut().entry(m.name.clone()).or_default() += 1;
    observed
      .borrow_mut()
      .push(format!("{}:{}", m.name, m.occurrence));
  });
  let operation = if cycle {
    source.start_cycle(action)?
  } else {
    source.start(&request, None)?
  };
  let mut error = None;
  let mut advances = 0;
  let budget = if held { 96 } else { 10_001 };
  for _ in 0..budget {
    if let Some(stamp) = stamp.take() {
      source.acknowledge_draw(stamp);
    }
    if operation.is_settled() {
      break;
    }
    if let Err(e) = source.advance(1.0 / f64::from(model.fps())) {
      error = Some(e.to_string());
      break;
    }
    advances += 1;
  }
  if let Some(stamp) = stamp.take() {
    source.acknowledge_draw(stamp);
  }
  let outcome = operation.peek_result();
  let state = match &outcome {
    Some(r) => format!("{:?}", r.outcome()).to_ascii_lowercase(),
    None if held => "held".into(),
    None => "unsettled".into(),
  };
  if let Some(e) = outcome.as_ref().and_then(|o| o.error()) {
    error = Some(e.to_string());
  }
  let result = json!({"action":action,"held":held,"explicitCycle":cycle,"state":state,"advances":advances,"submittedFrames":draws.get(),"maximumDrawItems":maximum.get(),"markers":*markers.borrow(),"markerOrder":*order.borrow(),"drawSha256":format!("{:x}",hash.borrow().clone().finalize()),"error":error});
  source.stop();
  Ok(result)
}

fn inspect(input: &Value) -> Result<Value> {
  let path = input["path"].as_str().ok_or("model path absent")?;
  if input["state"] != "downloaded" {
    return Ok(json!({"path":path,"state":"resource_unavailable","source":input}));
  }
  let file = input["file"].as_str().ok_or("body file absent")?;
  let bytes = fs::read(file)?;
  let digest = format!("{:x}", Sha256::digest(&bytes));
  if input["sha256"] != digest {
    return Err(format!("source pin mismatch {path}").into());
  }
  let model = match GafBinary::read(&bytes) {
    Ok(model) => model,
    Err(error) => {
      return Ok(
        json!({"path":path,"state":"decode_failed","error":error.to_string(),"sha256":digest}),
      )
    }
  };
  let mut row = json!({"path":path,"category":input["category"],"sha256":digest,"state":"parsed","fps":model.fps()});
  match input["category"].as_str().ok_or("category absent")? {
    "pet" => {
      let root = match model.by_name("Spirit") {
        Ok(root) => root,
        Err(error) => {
          return Ok(
            json!({"path":path,"state":"linkage_unavailable","error":error.to_string(),"sha256":digest}),
          )
        }
      };
      let labels: Vec<_> = root.sequences.keys().cloned().collect();
      let model = Rc::new(model);
      let mut cases = Vec::new();
      for action in [
        "STB",
        "BTS",
        "APPEAR",
        "ATTACK",
        "UNDER_ATTACK",
        "BEAT_DOWN",
        "MISS",
        "MAGIC_END",
        "DEAD",
        "IDLE",
        "MAGIC_START",
        "MAGIC_FOCUS",
      ] {
        if !labels.iter().any(|s| s == action) {
          cases.push(json!({"action":action,"state":"label_unavailable"}));
          continue;
        }
        cases.push(
          probe(
            Rc::clone(&model),
            "Spirit",
            action,
            matches!(action, "IDLE" | "MAGIC_START" | "MAGIC_FOCUS"),
            true,
          )
          .unwrap_or_else(
            |e| json!({"action":action,"state":"preparation_failed","error":e.to_string()}),
          ),
        );
      }
      row["cases"] = json!(cases);
    }
    "idle_big" | "idle_small" => {
      let model = Rc::new(model.with_full_timeline_sequence("rootTimeline", "PREVIEW_IDLE")?);
      row["cases"] = json!([probe(model, "rootTimeline", "PREVIEW_IDLE", true, false)?]);
    }
    "effect" => {
      let mut cases = Vec::new();
      for declaration in input["declarations"]
        .as_array()
        .ok_or("effect declarations absent")?
      {
        let linkage = declaration["linkage"].as_str().ok_or("linkage absent")?;
        if model.by_name(linkage).is_err() {
          cases.push(json!({"linkage":linkage,"state":"linkage_unavailable"}));
          continue;
        }
        let prepared = if declaration["preparedSequence"] == "Normal" {
          model.with_full_timeline_sequence(linkage, "Normal")?
        } else {
          model.clone()
        };
        let prepared = Rc::new(prepared);
        let mut actions = vec!["Normal"];
        if declaration["kind"] == "capture" {
          actions.extend([
            "BALL_APPEAR",
            "BALL_APPEAR2",
            "BALL_RECIEVE",
            "BALL_GETSUCCESS",
            "BALL_GETFAILED",
            "BALL_SMOKE",
          ]);
        }
        for action in actions {
          let mut result = probe(
            Rc::clone(&prepared),
            linkage,
            action,
            false,
            action != "Normal",
          )
          .unwrap_or_else(
            |e| json!({"action":action,"state":"preparation_failed","error":e.to_string()}),
          );
          result["linkage"] = json!(linkage);
          cases.push(result);
        }
      }
      row["cases"] = json!(cases);
    }
    value => return Err(format!("unknown category {value} at {path}").into()),
  }
  Ok(row)
}

fn main() -> Result<()> {
  let args: Vec<_> = std::env::args().skip(1).collect();
  let manifest = args
    .first()
    .ok_or("usage: regress_playback <downloads.json> [shard] [shards]")?;
  let shard = args
    .get(1)
    .map(|s| s.parse::<usize>())
    .transpose()?
    .unwrap_or(0);
  let shards = args
    .get(2)
    .map(|s| s.parse::<usize>())
    .transpose()?
    .unwrap_or(1);
  if shards == 0 || shard >= shards {
    return Err("invalid shard".into());
  }
  let data: Value = serde_json::from_slice(&fs::read(manifest)?)?;
  let entries = data["models"].as_array().ok_or("models absent")?;
  let stdout = io::stdout();
  let mut output = io::BufWriter::new(stdout.lock());
  let mut checked = 0;
  for (index, input) in entries
    .iter()
    .enumerate()
    .filter(|(i, _)| i % shards == shard)
  {
    let result = inspect(input)?;
    serde_json::to_writer(&mut output, &result)?;
    writeln!(output)?;
    output.flush()?;
    checked += 1;
    if checked % 128 == 0 {
      eprintln!("GAF_CORPUS_PROGRESS shard={shard} checked={checked} index={index}");
    }
  }
  eprintln!("GAF_CORPUS_DONE shard={shard} resources={checked}");
  Ok(())
}
