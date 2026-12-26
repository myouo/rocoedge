//! Mask lookups use a per-frame object index without changing their contract.
//!
//! The index must preserve the previous scan's errors (a repeated mask object is
//! a duplicate, an absent one is missing), tolerate unrelated duplicate states,
//! and keep draw order, composite tree shape and flat-frame equality intact.

use std::rc::Rc;

use rocoedge_gaf::{
  GafBlurPasses, GafCompatibility, GafDisplayContent, GafDrawItem, GafModel, GafRuntime,
};
use serde_json::{json, Value};

fn element() -> Value {
  json!({
    "elementAtlasId": 1, "atlasId": 1, "scale": 1,
    "origin": {"x": 0, "y": 0}, "pivot": {"x": 0, "y": 0}, "size": {"x": 16, "y": 16},
  })
}

fn sprite(object: u32) -> Value {
  json!({"objectId": object, "elementAtlasIdRef": 1, "type": 0})
}

fn state(object: u32, mask: Option<u32>, blur: bool) -> Value {
  json!({
    "objectIdRef": object,
    "depth": object,
    "alpha": 1,
    "hasColorTransform": false,
    "hasMask": mask.is_some(),
    "maskObjectIdRef": mask,
    "hasEffect": blur,
    "effect": if blur {
      json!([{"type": 1, "blur": {"blurX": 2, "blurY": 2}}])
    } else {
      json!([])
    },
    "matrix": {"a": 1, "b": 0, "c": 0, "d": 1, "tx": 0, "ty": 0},
  })
}

fn model(objects: &[u32], masks: &[u32], states: &[Value], ordered: bool) -> GafModel {
  let payload = json!({
    "header": {"versionMajor": 4, "scaleValues": [1.0]},
    "tags": [
      {"tagId": 9, "content": {"fps": 24}},
      {"tagId": 1, "content": {
        "scale": 1,
        "atlases": [{"id": 1, "sources": []}],
        "elements": [element()],
      }},
      {"tagId": 13, "content": {
        "id": 0, "linkageName": "Spirit", "animationFrameCount": 2,
        "boundingBox": {}, "pivotPoint": {},
        "tags": [
          {"tagId": 10, "content": objects.iter().map(|id| sprite(*id)).collect::<Vec<Value>>()},
          {"tagId": 11, "content": masks.iter().map(|id| sprite(*id)).collect::<Vec<Value>>()},
          {"tagId": 12, "content": [
            {"frame": 1, "state": states, "actions": []},
            {"frame": 2, "state": [], "actions": []},
          ]},
          {"tagId": 6, "content": [{"id": "IDLE", "start": 1, "end": 2}]},
          {"tagId": 0, "content": null},
        ],
      }},
      {"tagId": 0, "content": null},
    ],
  });
  let parsed = GafModel::parse(&payload.to_string()).expect("synthetic mask model");
  if ordered {
    parsed.with_source_filter_chain(GafBlurPasses::One)
  } else {
    parsed
  }
}

fn runtime(model: &GafModel) -> GafRuntime {
  let mut player = GafRuntime::new(
    Rc::new(model.clone()),
    "Spirit",
    GafCompatibility::Corrected,
  )
  .expect("synthetic Spirit runtime");
  player.play(Some("IDLE")).expect("play IDLE");
  player.tick().expect("first tick");
  player
}

fn drawn_objects(draws: &[GafDrawItem]) -> Vec<u32> {
  draws.iter().map(|draw| draw.object.id).collect()
}

#[test]
fn a_shared_mask_and_unrelated_duplicates_keep_flat_and_composite_order() {
  let states = [
    state(10, Some(12), true),
    state(11, Some(12), false),
    state(12, None, false),
    state(13, None, false),
    state(13, None, false),
  ];
  let model = model(&[10, 11, 13], &[12], &states, true);
  let player = runtime(&model);

  let draws = player.draw_list().expect("shared mask draw list");
  assert_eq!(drawn_objects(&draws), [10, 11, 13]);
  assert_eq!(draws[0].masks.len(), 1);
  assert_eq!(draws[1].masks.len(), 1);
  assert!(draws[2].masks.is_empty());

  let content = player.display_content().expect("shared mask composite");
  assert!(
    matches!(content, GafDisplayContent::Composite(_)),
    "a masked frame with an ordered filter must stay composite"
  );
  assert_eq!(content.draw_count(), 3);
  assert_eq!(
    content.flat_draws(),
    None,
    "a composite frame must not masquerade as a flat draw list"
  );
}

#[test]
fn flat_frames_keep_display_content_equal_to_the_draw_list() {
  let states = [
    state(10, None, false),
    state(13, None, false),
    state(13, None, false),
  ];
  let model = model(&[10, 13], &[], &states, false);
  let player = runtime(&model);

  let draws = player.draw_list().expect("flat draw list");
  assert_eq!(drawn_objects(&draws), [10, 13]);
  assert_eq!(
    player.display_content().expect("flat display content"),
    GafDisplayContent::Flat(draws)
  );
}

#[test]
fn a_missing_mask_state_keeps_its_error() {
  let missing = model(&[10], &[12], &[state(10, Some(12), false)], false);
  let player = runtime(&missing);
  let error = player.draw_list().expect_err("missing mask state");
  assert_eq!(error.to_string(), "Missing GAF mask state.");
  let error = player
    .display_content()
    .expect_err("missing mask state in composite collection");
  assert_eq!(error.to_string(), "Missing GAF mask state.");
}

#[test]
fn nested_masks_resolve_every_level_through_one_index() {
  let states = [
    state(10, Some(12), false),
    state(12, Some(13), false),
    state(13, None, false),
  ];
  let model = model(&[10], &[12, 13], &states, false);
  let player = runtime(&model);

  let draws = player.draw_list().expect("nested mask draw list");
  assert_eq!(drawn_objects(&draws), [10]);
  assert_eq!(draws[0].masks.len(), 1);

  let content = player.display_content().expect("nested mask composite");
  assert_eq!(content.draw_count(), 1);
  let GafDisplayContent::Composite(root) = content else {
    panic!("nested masks must keep composite content");
  };
  // Group root, masked sprite, its mask, and the mask's own mask.
  assert_eq!(root.node_count(), 4);
}
