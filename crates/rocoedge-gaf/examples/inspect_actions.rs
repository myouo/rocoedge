//! Inspect authored action metadata through the production decoder; no playback.
use rocoedge_gaf::GafTimelineAdapter;
use rocoedge_gaf::{GafActionCatalog, GafActionKind, GafBinary, GafObjectKind};
use std::{env, fs, rc::Rc};

fn main() -> Result<(), String> {
  let mut arguments = env::args().skip(1);
  let first = arguments
    .next()
    .ok_or("provide a GAF path or --linkage name")?;
  let (linkage, paths) = if first == "--linkage" {
    let linkage = arguments.next().ok_or("--linkage requires a name")?;
    (linkage, arguments.collect::<Vec<_>>())
  } else {
    (
      "Spirit".to_owned(),
      std::iter::once(first).chain(arguments).collect(),
    )
  };
  for path in paths {
    let bytes = fs::read(&path).map_err(|error| format!("read {path}: {error}"))?;
    let model = GafBinary::read(&bytes).map_err(|error| error.to_string())?;
    let root = model.by_name(&linkage).map_err(|error| error.to_string())?;
    let catalog = GafActionCatalog::new(&model, &linkage).map_err(|error| error.to_string())?;
    println!("model={path} fps={} linkage={linkage}", model.fps());
    if linkage == "Effect" {
      let prepared = model
        .with_full_timeline_sequence(&linkage, "Normal")
        .map_err(|error| error.to_string())?;
      let adapter =
        GafTimelineAdapter::new(Rc::new(prepared), &linkage).map_err(|error| error.to_string())?;
      for marker in ["EATTACK_HIT", "EMAGIC_HIT"] {
        println!(
          "  verified {marker}: {:?}",
          adapter.authored_milestone_count("Normal", marker)
        );
      }
    }
    for (name, sequence) in &root.sequences {
      println!(
        "  {name}: range={sequence:?} capability={:?}",
        catalog.require(name)
      );
      let index = usize::try_from(sequence.start)
        .map_err(|error| format!("{path}: {name} sequence start {}: {error}", sequence.start))?;
      let frame = root.frames.get(index).ok_or_else(|| {
        format!(
          "{path}: {name} sequence start {} outside frames",
          sequence.start
        )
      })?;
      {
        for state in frame.states.iter().filter(|state| state.alpha > 0.0) {
          if let Some(object) = root.objects.get(&state.object) {
            let timeline = if object.kind == GafObjectKind::Timeline {
              model.timelines().get(&object.reference)
            } else {
              None
            };
            let dispatches: Vec<_> = timeline
              .into_iter()
              .flat_map(|timeline| timeline.frames.iter().enumerate())
              .flat_map(|(index, frame)| frame.actions.iter().map(move |action| (index, action)))
              .filter(|(_, action)| action.kind == GafActionKind::Dispatch)
              .filter_map(|(index, action)| action.parameters.first().map(|name| (index, name)))
              .collect();
            println!("    object={} alpha={} kind={:?} timeline={:?} frames={:?} dispatches={dispatches:?}",object.id,state.alpha,object.kind,timeline.and_then(|timeline|timeline.name.as_deref()),timeline.map(|timeline|timeline.frames.len()));
          }
        }
      }
    }
    for timeline in model.timelines().values() {
      let dispatches: Vec<_> = timeline
        .frames
        .iter()
        .enumerate()
        .flat_map(|(index, frame)| frame.actions.iter().map(move |action| (index, action)))
        .filter(|(_, action)| action.kind == GafActionKind::Dispatch)
        .filter_map(|(index, action)| action.parameters.first().map(|name| (index, name)))
        .collect();
      if !dispatches.is_empty() {
        println!(
          "timeline={} name={:?} frames={} dispatches={dispatches:?}",
          timeline.id,
          timeline.name,
          timeline.frames.len()
        );
      }
    }
  }
  Ok(())
}
