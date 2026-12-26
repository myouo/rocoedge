//! Mixed-purpose roots, replica clocks and preparation failure containment.
use rocoedge_gaf::{
  AnimationFrameStamp, AnimationOutcome, AnimationPlayMode, AnimationRequest, GafCompatibility,
  GafCompatibilityAdjustment, GafModel, GafPlaybackController, GafRuntime,
};
use serde_json::{json, Value};
use std::{
  cell::{Cell, RefCell},
  rc::Rc,
};

fn state(object: u32, alpha: f32, x: f32) -> Value {
  json!({"objectIdRef":object,"depth":object,"alpha":alpha,"hasColorTransform":false,"hasMask":false,"hasEffect":false,"matrix":{"a":1,"b":0,"c":0,"d":1,"tx":x,"ty":0}})
}
fn timeline(
  id: u32,
  name: &str,
  frames: Vec<Value>,
  objects: Vec<Value>,
  sequences: Vec<Value>,
) -> Value {
  json!({"tagId":13,"content":{"id":id,"linkageName":name,"animationFrameCount":frames.len(),"boundingBox":{},"pivotPoint":{},"tags":[{"tagId":10,"content":objects},{"tagId":12,"content":frames},{"tagId":6,"content":sequences},{"tagId":0,"content":null}]}})
}
fn action(name: &str) -> Value {
  json!({"type":4,"scope":"","params":[name,"true"]})
}
fn source() -> Value {
  let child=(1..=3).map(|frame|json!({"frame":frame,"state":[state(12,1.0,0.0)],"actions":if frame==1{vec![action("ATTACK_HIT")]}else if frame==3{vec![action("ATTACK_END")]}else{vec![]}})).collect();
  let root=(1..=4).map(|frame|json!({"frame":frame,"state":[state(10,1.0,frame as f32),state(11,1.0,100.0+frame as f32)],"actions":[]})).collect();
  json!({"header":{"versionMajor":4,"scaleValues":[1.0]},"tags":[{"tagId":9,"content":{"fps":24}},{"tagId":1,"content":{"scale":1.0,"atlases":[{"id":1,"sources":[]}],"elements":[{"elementAtlasId":1,"atlasId":1,"scale":1,"origin":{"x":0,"y":0},"pivot":{"x":0,"y":0},"size":{"x":1,"y":1}}]}},timeline(1,"ATTACK",child,vec![json!({"objectId":12,"elementAtlasIdRef":1,"type":0})],vec![]),timeline(0,"Spirit",root,vec![json!({"objectId":10,"elementAtlasIdRef":1,"type":2}),json!({"objectId":11,"elementAtlasIdRef":1,"type":2})],vec![json!({"id":"ATTACK","start":1,"end":4})]),{"tagId":0,"content":null}]})
}
struct Rig {
  player: GafPlaybackController,
  stamp: Rc<Cell<Option<AnimationFrameStamp>>>,
}
impl Rig {
  fn new(source: &Value) -> Self {
    let model = Rc::new(GafModel::parse(&source.to_string()).unwrap());
    let player = GafPlaybackController::new(model, "Spirit").unwrap();
    let stamp = Rc::new(Cell::new(None));
    let sink = Rc::clone(&stamp);
    player.on_frame_ready(move |f| {
      sink.set(Some(f.stamp));
      Ok(())
    });
    Self { player, stamp }
  }
  fn draw(&self) {
    if let Some(stamp) = self.stamp.take() {
      self.player.acknowledge_draw(stamp);
    }
  }
}

#[test]
fn replica_hits_keep_their_occurrences_and_a_held_root_keeps_its_own_phase() {
  let rig = Rig::new(&source());
  let hits = Rc::new(RefCell::new(Vec::new()));
  let seen = Rc::clone(&hits);
  rig.player.on_milestone_reached(move |m| {
    if m.name == "ATTACK_HIT" {
      seen.borrow_mut().push(m.occurrence);
    }
  });
  assert_eq!(
    rig
      .player
      .authored_milestone_count("ATTACK", "ATTACK_HIT")
      .unwrap(),
    Some(2)
  );
  let request = AnimationRequest {
    action: "ATTACK".into(),
    mode: AnimationPlayMode::Loop,
    stop_at_milestone: None,
  };
  let operation = rig.player.start(&request, None).unwrap();
  rig.draw();
  for _ in 0..6 {
    rig.player.advance(1.0 / 24.0).unwrap();
    rig.draw();
  }
  assert!(!operation.is_settled());
  assert_eq!(*hits.borrow(), vec![1, 2, 3, 4, 5, 6]);
  rig.player.player().with_timeline(|adapter| {
    assert_eq!(
      adapter.runtime().showing_frame(adapter.runtime().root()),
      Some(2),
      "A child end restarted a legitimate animated parent"
    )
  });
  rig.player.stop();
  assert_eq!(
    operation.peek_result().unwrap().outcome(),
    AnimationOutcome::Cancelled
  );
}

#[test]
fn a_different_activation_window_is_not_certified_as_a_synchronous_replica() {
  let mut raw = source();
  raw["tags"][3]["content"]["tags"][1]["content"][0]["state"][1]["alpha"] = json!(-1.0);
  let rig = Rig::new(&raw);
  assert!(!rig.player.supports(&AnimationRequest::once("ATTACK")));
  assert!(!rig.player.supports_cycle("ATTACK"));
}

#[test]
fn a_bad_descendant_in_one_selector_does_not_disable_other_actions() {
  let mut raw = source();
  let root = &mut raw["tags"][3]["content"];
  root["animationFrameCount"] = json!(6);
  root["tags"][0]["content"]
    .as_array_mut()
    .unwrap()
    .push(json!({"objectId":20,"elementAtlasIdRef":2,"type":2}));
  root["tags"][1]["content"].as_array_mut().unwrap().extend([json!({"frame":5,"state":[state(20,1.0,0.0),state(10,-1.0,0.0),state(11,-1.0,0.0)],"actions":[]}),json!({"frame":6,"state":[state(20,-1.0,0.0)],"actions":[]})]);
  root["tags"][2]["content"]
    .as_array_mut()
    .unwrap()
    .push(json!({"id":"DEAD","start":5,"end":6}));
  let broken = timeline(
    3,
    "Broken",
    vec![json!({"frame":1,"state":[],"actions":[{"type":3,"scope":"","params":["7"]}]})],
    vec![],
    vec![],
  );
  let dead=timeline(2,"DEAD",(1..=3).map(|f|json!({"frame":f,"state":[state(21,1.0,0.0)],"actions":if f==3{vec![action("DEAD_END")]}else{vec![]}})).collect(),vec![json!({"objectId":21,"elementAtlasIdRef":3,"type":2})],vec![]);
  {
    let tags = raw["tags"].as_array_mut().unwrap();
    let end = tags.pop().unwrap();
    tags.extend([broken, dead, end]);
  }
  let rig = Rig::new(&raw);
  assert!(rig.player.compatibility_adjustments().iter().any(
    |v| matches!(v,GafCompatibilityAdjustment::UnavailableAction{action,..} if action=="DEAD")
  ));
  assert!(!rig.player.supports(&AnimationRequest::once("DEAD")));
  let good = rig
    .player
    .start(&AnimationRequest::once("ATTACK"), None)
    .unwrap();
  for _ in 0..10 {
    rig.draw();
    if good.is_settled() {
      break;
    }
    rig.player.advance(1.0 / 24.0).unwrap();
  }
  rig.draw();
  assert_eq!(
    good.peek_result().unwrap().outcome(),
    AnimationOutcome::Completed
  );
}

#[test]
fn an_inconclusive_control_budget_preserves_a_normally_completing_movie() {
  let mut raw = source();
  let root = &mut raw["tags"][3]["content"];
  root["animationFrameCount"] = json!(900);
  root["tags"][0]["content"] = json!([{"objectId":10,"elementAtlasIdRef":1,"type":2}]);
  root["tags"][1]["content"] = json!((1..=900)
    .map(|f| json!({"frame":f,"state":[state(10,if f==900{-1.0}else{1.0},0.0)],"actions":[]}))
    .collect::<Vec<_>>());
  root["tags"][2]["content"] = json!([{"id":"ATTACK","start":1,"end":900}]);
  let child = &mut raw["tags"][2]["content"];
  child["tags"][0]["content"] = json!((100..400)
    .map(|id| json!({"objectId":id,"elementAtlasIdRef":3,"type":2}))
    .collect::<Vec<_>>());
  for f in child["tags"][1]["content"].as_array_mut().unwrap() {
    f["state"] = json!((100..400).map(|id| state(id, 1.0, 0.0)).collect::<Vec<_>>());
  }
  raw["tags"].as_array_mut().unwrap().push(timeline(
    3,
    "Decoration",
    vec![json!({"frame":1,"state":[state(900,1.0,0.0)],"actions":[]})],
    vec![json!({"objectId":900,"elementAtlasIdRef":1,"type":0})],
    vec![],
  ));
  let rig = Rig::new(&raw);
  assert!(rig.player.compatibility_adjustments().iter().any(
    |v| matches!(v,GafCompatibilityAdjustment::AnalysisDeferred{action,..} if action=="ATTACK")
  ));
  let good = rig
    .player
    .start(&AnimationRequest::once("ATTACK"), None)
    .unwrap();
  for _ in 0..10 {
    rig.draw();
    if good.is_settled() {
      break;
    }
    rig.player.advance(1.0 / 24.0).unwrap();
  }
  rig.draw();
  assert_eq!(
    good.peek_result().unwrap().outcome(),
    AnimationOutcome::Completed
  );
}

fn reset_selector(hit_frame: usize, bad_tail: bool) -> Value {
  let mut raw = source();
  raw["tags"][2] = timeline(
    1,
    "ATTACK",
    (1..=6)
      .map(|f| {
        let mut events = vec![];
        if f == hit_frame {
          events.push(action("ATTACK_HIT"));
        }
        if f == 6 {
          events.push(action("ATTACK_END"));
        }
        json!({"frame":f,"state":[state(12,1.0,0.0)],"actions":events})
      })
      .collect(),
    vec![json!({"objectId":12,"elementAtlasIdRef":1,"type":0})],
    vec![],
  );
  raw["tags"][3] = timeline(0, "Spirit", (1..=5).map(|f| json!({"frame":f,"state":[state(10,if f==3{0.0}else if f==5{-1.0}else{1.0},0.0)],"actions":[]})).collect(),vec![json!({"objectId":10,"elementAtlasIdRef":1,"type":2})],vec![json!({"id":"ATTACK","start":1,"end":5})]);
  if bad_tail {
    // The first drawn contact is valid. A later descendant fails before the
    // full action end, so default-action preparation must not reject contact.
    let child = &mut raw["tags"][2]["content"]["tags"];
    child[0]["content"]
      .as_array_mut()
      .unwrap()
      .push(json!({"objectId":13,"elementAtlasIdRef":3,"type":2}));
    for f in child[1]["content"].as_array_mut().unwrap() {
      f["state"].as_array_mut().unwrap().push(state(13, 1.0, 0.0));
    }
    let tags = raw["tags"].as_array_mut().unwrap();
    let end = tags.pop().unwrap();
    tags.extend([
      timeline(
        3,
        "BrokenTail",
        vec![
          json!({"frame":1,"state":[],"actions":[]}),
          json!({"frame":2,"state":[],"actions":[{"type":3,"scope":"","params":["99"]}]}),
        ],
        vec![],
        vec![],
      ),
      end,
    ]);
  }
  raw
}

#[test]
fn a_reachable_partial_endpoint_keeps_its_original_selector_gap() {
  let rig = Rig::new(&reset_selector(3, false));
  assert!(rig
    .player
    .compatibility_adjustments()
    .iter()
    .any(|a| matches!(a, GafCompatibilityAdjustment::HoldFiniteSelector { .. })));
  let draws = Rc::new(RefCell::new(Vec::new()));
  let sink = Rc::clone(&draws);
  rig.player.on_frame_ready(move |frame| {
    sink.borrow_mut().push(frame.content.draw_count());
    Ok(())
  });
  let request = AnimationRequest {
    action: "ATTACK".into(),
    mode: AnimationPlayMode::Once,
    stop_at_milestone: Some("ATTACK_HIT".into()),
  };
  let op = rig.player.start(&request, None).unwrap();
  for _ in 0..8 {
    rig.draw();
    if op.is_settled() {
      break;
    }
    rig.player.advance(1.0 / 24.0).unwrap();
  }
  assert_eq!(
    op.peek_result().unwrap().outcome(),
    AnimationOutcome::Completed
  );
  assert_eq!(
    draws.borrow().as_slice(),
    &[1, 1, 0, 1],
    "default END repair changed an already reachable partial movie"
  );
  rig
    .player
    .player()
    .with_timeline(|a| assert_eq!(a.runtime().showing_frame(a.runtime().root()), Some(3)));
}

#[test]
fn an_unreachable_partial_endpoint_uses_its_own_positive_counterfactual() {
  let rig = Rig::new(&reset_selector(5, false));
  let request = AnimationRequest {
    action: "ATTACK".into(),
    mode: AnimationPlayMode::Once,
    stop_at_milestone: Some("ATTACK_HIT".into()),
  };
  let op = rig.player.start(&request, None).unwrap();
  for _ in 0..12 {
    rig.draw();
    if op.is_settled() {
      break;
    }
    rig.player.advance(1.0 / 24.0).unwrap();
  }
  assert_eq!(
    op.peek_result().unwrap().outcome(),
    AnimationOutcome::Completed
  );
  assert_eq!(
    rig
      .player
      .authored_milestone_count("ATTACK", "ATTACK_HIT")
      .unwrap(),
    Some(1)
  );
}

#[test]
fn a_valid_early_marker_survives_a_later_preparation_error_in_the_same_action() {
  let rig = Rig::new(&reset_selector(1, true));
  assert!(!rig.player.supports_finite("ATTACK"));
  let request = AnimationRequest {
    action: "ATTACK".into(),
    mode: AnimationPlayMode::Once,
    stop_at_milestone: Some("ATTACK_HIT".into()),
  };
  assert!(
    rig.player.supports(&request),
    "late failure disabled a valid first contact"
  );
  assert_eq!(
    rig
      .player
      .authored_milestone_count("ATTACK", "ATTACK_HIT")
      .unwrap(),
    Some(1)
  );
  let op = rig.player.start(&request, None).unwrap();
  rig.draw();
  assert_eq!(
    op.peek_result().unwrap().outcome(),
    AnimationOutcome::Completed
  );
}

#[test]
fn a_selector_hold_does_not_realize_its_pending_reset_frame() {
  let mut raw = reset_selector(3, false);
  raw["tags"][3] = timeline(
    0,
    "Spirit",
    vec![
      json!({"frame":1,"state":[state(10,1.0,0.0)],"actions":[]}),
      json!({"frame":2,"state":[state(10,-1.0,0.0)],"actions":[]}),
    ],
    vec![json!({"objectId":10,"elementAtlasIdRef":1,"type":2})],
    vec![json!({"id":"ATTACK","start":1,"end":2})],
  );
  let rig = Rig::new(&raw);
  let draws = Rc::new(RefCell::new(Vec::new()));
  let sink = Rc::clone(&draws);
  rig.player.on_frame_ready(move |frame| {
    sink.borrow_mut().push(frame.content.draw_count());
    Ok(())
  });
  let op = rig
    .player
    .start(&AnimationRequest::once("ATTACK"), None)
    .unwrap();
  for _ in 0..12 {
    rig.draw();
    if op.is_settled() {
      break;
    }
    rig.player.advance(1.0 / 24.0).unwrap();
  }
  assert_eq!(
    op.peek_result().unwrap().outcome(),
    AnimationOutcome::Completed
  );
  assert!(
    draws.borrow().iter().all(|count| *count == 1),
    "holding the selector advanced into an invisible reset frame"
  );
  rig
    .player
    .player()
    .with_timeline(|a| assert_eq!(a.runtime().showing_frame(a.runtime().root()), Some(0)));
}

#[test]
fn child_activity_follows_frame_membership_independent_of_draw_order() {
  let mut raw = source();
  let root = &mut raw["tags"][3]["content"]["tags"];
  root[0]["content"] = json!([
    {"objectId": 10, "elementAtlasIdRef": 1, "type": 2},
    {"objectId": 11, "elementAtlasIdRef": 1, "type": 2},
    {"objectId": 12, "elementAtlasIdRef": 1, "type": 0},
    {"objectId": 13, "elementAtlasIdRef": 1, "type": 2}
  ]);
  let mut front = state(10, 1.0, 10.0);
  front["depth"] = json!(20);
  let frames = &mut root[1]["content"];
  frames[0]["state"] = json!([state(13, 1.0, 13.0), state(12, 1.0, 12.0), front]);
  frames[1]["state"] = json!([
    state(10, 0.0, 0.0),
    state(11, 1.0, 11.0),
    state(13, 0.0, 0.0)
  ]);
  frames[2]["state"] = json!([state(11, 0.0, 0.0), state(12, 0.0, 0.0)]);
  frames[3]["state"] = json!([
    state(13, 1.0, 13.0),
    state(10, 1.0, 10.0),
    state(10, 1.0, 20.0)
  ]);
  let model = Rc::new(GafModel::parse(&raw.to_string()).unwrap());
  for mode in [
    GafCompatibility::Corrected,
    GafCompatibility::OfficialReference,
  ] {
    let mut rig = GafRuntime::new(Rc::clone(&model), "Spirit", mode).unwrap();
    let children = [10, 11, 13].map(|id| rig.child(rig.root(), id).unwrap());
    rig.play(Some("ATTACK")).unwrap();
    // A never-shown child is initially active but unscheduled. Removing a
    // sibling must not change this. Re-entry must not replay first-start events.
    for (active, draws) in [
      ([true, true, true], 3),
      ([false, true, false], 2),
      ([false, false, false], 0),
      ([true, false, true], 2),
      ([true, false, true], 3),
    ] {
      rig.tick().unwrap();
      assert_eq!(children.map(|id| rig.active(id).unwrap()), active);
      assert_eq!(rig.draw_list().unwrap().len(), draws);
      if rig.revision() == 2 {
        assert_eq!(rig.scheduled(children[1]), Some(false));
        assert_eq!(rig.events().len(), 2);
      }
    }
  }
}
