//! Prepare aliases once, without rewriting authored labels, scripts or events.
use super::*;
use crate::playback::GafActionCatalog;

impl GafModel {
  /// Resolve missing requested selectors from a uniquely named, verified
  /// controller. Exact selectors always win, including empty/invalid ones.
  /// An arbitrary spelling such as STE is not evidence by itself.
  /// Consuming the prepared model avoids cloning healthy assets on this path.
  pub fn with_verified_action_aliases(
    mut self,
    linkage: &str,
    requested: &[&str],
  ) -> GafResult<Self> {
    let root = self.by_name(linkage)?;
    if requested
      .iter()
      .all(|name| root.sequences.contains_key(*name))
    {
      return Ok(self);
    }
    let catalog = GafActionCatalog::new(&self, linkage)?;
    let mut aliases = Vec::new();
    for name in requested {
      if root.sequences.contains_key(*name) {
        continue;
      }
      let mut candidates = catalog.actions.iter().filter(|action| {
        let mut controllers = action.controllers();
        let Some(controller) = controllers.next() else {
          return false;
        };
        // A name on one replica does not certify an entire parallel group.
        if controllers.next().is_some() {
          return false;
        }
        let Some(object) = root.objects.get(&controller) else {
          return false;
        };
        let named = self
          .timelines
          .get(&object.reference)
          .is_some_and(|timeline| {
            timeline
              .name
              .as_deref()
              .is_some_and(|n| n.eq_ignore_ascii_case(name))
          });
        if !named || object.mask {
          return false;
        }
        let Some(range) = root.sequences.get(&action.name) else {
          return false;
        };
        let frames = usize::try_from(range.start)
          .ok()
          .zip(usize::try_from(range.end).ok())
          .and_then(|(start, end)| root.frames.get(start..end));
        let Some(frames) = frames else {
          return false;
        };
        let ambiguous = frames
          .iter()
          .flat_map(|frame| &frame.states)
          .filter(|state| state.alpha > 0.0 && state.object != controller)
          .filter_map(|state| root.objects.get(&state.object))
          .filter(|object| object.kind == GafObjectKind::Timeline)
          .any(|object| {
            self
              .timelines
              .get(&object.reference)
              .is_some_and(|timeline| {
                timeline
                  .name
                  .as_deref()
                  .is_some_and(|n| n.eq_ignore_ascii_case(name))
              })
          });
        !ambiguous
      });
      if let Some(candidate) = candidates.next() {
        if candidates.next().is_none() {
          if let Some(sequence) = root.sequences.get(&candidate.name) {
            aliases.push(((*name).to_owned(), candidate.name.clone(), *sequence));
          }
        }
      }
    }
    let root_id = root.id;
    let target = self.timelines.get_mut(&root_id).ok_or_else(|| {
      GafError::invalid("Verified action alias root disappeared during preparation.")
    })?;
    for (requested, authored, sequence) in aliases {
      target.sequences.insert(requested.clone(), sequence);
      self.notices.push(GafModelNotice::VerifiedActionAlias {
        timeline: root_id,
        requested,
        authored,
      });
    }
    Ok(self)
  }

  /// Explicitly alias missing action sequences on the bundled placeholder model
  /// (for example `TRANSFORM` / `ANTITRANSFORM` -> `APPEAR` on `D9999`) so
  /// combat fallback never fails mid-round on an unauthored transform cue.
  /// Existing sequences on `linkage` are never overwritten.
  pub fn with_explicit_fallback_action_aliases(
    mut self,
    linkage: &str,
    fallbacks: &[(&str, &str)],
  ) -> GafResult<Self> {
    let root_id = self.by_name(linkage)?.id;
    let target = self.timelines.get_mut(&root_id).ok_or_else(|| {
      GafError::invalid("Fallback action alias root disappeared during preparation.")
    })?;
    let mut added = Vec::new();
    for &(requested, authored) in fallbacks {
      if target.sequences.contains_key(requested) {
        continue;
      }
      if let Some(&sequence) = target.sequences.get(authored) {
        target.sequences.insert(requested.to_owned(), sequence);
        added.push((requested.to_owned(), authored.to_owned()));
      }
    }
    for (requested, authored) in added {
      self.notices.push(GafModelNotice::VerifiedActionAlias {
        timeline: root_id,
        requested,
        authored,
      });
    }
    Ok(self)
  }

  /// Build a minimal, 4-frame transparent `Effect` model for combat skill
  /// fallback when a remote skill effect GAF times out or fails to load.
  ///
  /// Uses a single 1x1 transparent atlas (`id = 1`) and dispatches the censused
  /// skill and buff-effect milestones in strict causal order across frames 0..4:
  /// - Frame 0: `ESCAES_END` (magic focus enter)
  /// - Frame 1: `EATTACK_HIT`, `EMAGIC_HIT`, `EFFECT_HIT` (exact single authored contact)
  /// - Frame 2: `EMAGIC_FOCUS_END` (magic focus exit / early magic end)
  /// - Frame 3: `EATTACK_END`, `EMAGIC_END`, `EFFECT_END`, `Stop` (terminal completion)
  pub fn synthetic_noop_skill_effect() -> Self {
    let dispatch = |event: &str| GafAction {
      kind: GafActionKind::Dispatch,
      scope: String::new(),
      parameters: vec![event.to_owned()],
    };
    let placed_state = |object: u32| GafState {
      object,
      depth: 1,
      alpha: 1.0,
      matrix: Mat3x2::IDENTITY,
      color: GafColor::IDENTITY,
      mask: None,
      filters: Vec::new(),
    };

    // Single flat root timeline ("Effect"): 4 frames placing a 1x1 transparent
    // sprite (object 1 -> element 1 -> atlas 1) with ordered milestones.
    // `GafTimelineAdapter` exposes `Normal` over the full root timeline and
    // `BLANK` over the declared 0..4 sequence, both with exact milestone counts.
    let mut root_objects = BTreeMap::new();
    root_objects.insert(
      1,
      GafObject {
        id: 1,
        reference: 1,
        kind: GafObjectKind::Sprite,
        mask: false,
      },
    );
    let mut root_sequences = BTreeMap::new();
    root_sequences.insert("Normal".to_owned(), GafSequence { start: 0, end: 4 });
    root_sequences.insert("BLANK".to_owned(), GafSequence { start: 0, end: 4 });
    let root_timeline = GafTimeline {
      id: 0,
      name: Some("Effect".to_owned()),
      frame_count: 4,
      bounds: Value::Null,
      pivot: Value::Null,
      objects: root_objects,
      names: BTreeMap::new(),
      sequences: root_sequences,
      frames: vec![
        GafFrame::new(vec![placed_state(1)], vec![dispatch("ESCAES_END")]),
        GafFrame::new(
          vec![placed_state(1)],
          vec![
            dispatch("EATTACK_HIT"),
            dispatch("EMAGIC_HIT"),
            dispatch("EFFECT_HIT"),
          ],
        ),
        GafFrame::new(vec![placed_state(1)], vec![dispatch("EMAGIC_FOCUS_END")]),
        GafFrame::new(
          vec![placed_state(1)],
          vec![
            dispatch("EATTACK_END"),
            dispatch("EMAGIC_END"),
            dispatch("EFFECT_END"),
            GafAction {
              kind: GafActionKind::Stop,
              scope: String::new(),
              parameters: Vec::new(),
            },
          ],
        ),
      ],
      encoded_frame_extent: 4,
    };

    let mut timelines = BTreeMap::new();
    timelines.insert(0, root_timeline);

    let mut elements = BTreeMap::new();
    elements.insert(
      1,
      GafElement {
        id: 1,
        atlas: 1,
        scale: 1.0,
        origin: Vec2::new(0.0, 0.0),
        size: Vec2::new(1.0, 1.0),
        pivot: Vec2::new(0.0, 0.0),
        scale9: None,
      },
    );

    let atlases = vec![GafAtlas {
      id: 1,
      scale: 1.0,
      sources: vec![("__fallback_noop___1.png".to_owned(), 1.0)],
    }];

    Self {
      notices: Vec::new(),
      scale: 1.0,
      fps: 24,
      timelines,
      elements,
      atlases,
      text_fields: BTreeMap::new(),
      state_slots: 4,
      filter_policy: GafFilterPolicy::default(),
    }
  }
}

#[cfg(test)]
mod noop_skill_effect_tests {
  use std::cell::RefCell;
  use std::rc::Rc;

  use super::*;
  use crate::animation::{AnimationPlayMode, AnimationRequest};
  use crate::playback::GafPlaybackController;

  #[test]
  fn synthetic_noop_skill_effect_satisfies_all_skill_actions_and_milestones() {
    let model = GafModel::synthetic_noop_skill_effect();
    let controller = GafPlaybackController::new(Rc::new(model), "Effect").expect("Effect player");
    for action in ["Normal", "BLANK"] {
      assert_eq!(
        controller
          .authored_milestone_count(action, "EATTACK_HIT")
          .expect("physical hit count"),
        Some(1)
      );
      assert_eq!(
        controller
          .authored_milestone_count(action, "EMAGIC_HIT")
          .expect("magic hit count"),
        Some(1)
      );
      assert_eq!(
        controller
          .authored_milestone_count(action, "EFFECT_HIT")
          .expect("buff effect hit count"),
        Some(1)
      );
      for marker in [
        "ESCAES_END",
        "EATTACK_HIT",
        "EMAGIC_HIT",
        "EFFECT_HIT",
        "EMAGIC_FOCUS_END",
        "EATTACK_END",
        "EMAGIC_END",
        "EFFECT_END",
      ] {
        let req = AnimationRequest {
          action: action.to_owned(),
          mode: AnimationPlayMode::Once,
          stop_at_milestone: Some(marker.to_owned()),
        };
        assert!(
          controller.supports(&req),
          "noop effect {action} must support milestone {marker}"
        );
      }
    }

    // Play `Normal` until `EATTACK_END` and verify strict causal milestone order.
    let seen: Rc<RefCell<Vec<String>>> = Rc::new(RefCell::new(Vec::new()));
    let seen_cb = Rc::clone(&seen);
    let _sub = controller.on_milestone_reached(move |milestone| {
      seen_cb.borrow_mut().push(milestone.name.clone());
    });
    let pending_stamp = Rc::new(RefCell::new(None));
    let stamp_cb = Rc::clone(&pending_stamp);
    let _frame_sub = controller.on_frame_ready(move |frame| {
      *stamp_cb.borrow_mut() = Some(frame.stamp);
      Ok(())
    });
    let drive = |op: &crate::animation::AnimationOperation| {
      for _ in 0..32 {
        if op.is_settled() {
          return;
        }
        let next = pending_stamp.borrow_mut().take();
        if let Some(stamp) = next {
          controller.acknowledge_draw(stamp);
        } else {
          controller.advance(1.0 / 24.0).expect("advance frame");
        }
      }
    };
    let operation = controller
      .start(
        &AnimationRequest {
          action: "Normal".to_owned(),
          mode: AnimationPlayMode::Once,
          stop_at_milestone: Some("EATTACK_END".to_owned()),
        },
        None,
      )
      .expect("start Normal until EATTACK_END");
    drive(&operation);
    assert!(operation.is_settled(), "noop effect must settle cleanly");
    let milestones = seen.borrow();
    let idx = |name: &str| {
      milestones
        .iter()
        .position(|entry| entry == name)
        .unwrap_or_else(|| panic!("missing milestone {name} in {milestones:?}"))
    };
    assert!(idx("ESCAES_END") < idx("EATTACK_HIT"));
    assert!(idx("EATTACK_HIT") < idx("EMAGIC_FOCUS_END"));
    assert!(idx("EMAGIC_FOCUS_END") < idx("EATTACK_END"));
    drop(milestones);

    // Also verify early-end magic skills stopping at `EMAGIC_FOCUS_END` still hit first.
    seen.borrow_mut().clear();
    let magic_op = controller
      .start(
        &AnimationRequest {
          action: "Normal".to_owned(),
          mode: AnimationPlayMode::Once,
          stop_at_milestone: Some("EMAGIC_FOCUS_END".to_owned()),
        },
        None,
      )
      .expect("start Normal until EMAGIC_FOCUS_END");
    drive(&magic_op);
    assert!(magic_op.is_settled(), "magic early-end must settle cleanly");
    let magic_milestones = seen.borrow();
    let midx = |name: &str| {
      magic_milestones
        .iter()
        .position(|entry| entry == name)
        .unwrap_or_else(|| panic!("missing milestone {name} in {magic_milestones:?}"))
    };
    assert!(midx("ESCAES_END") < midx("EMAGIC_HIT"));
    assert!(midx("EMAGIC_HIT") < midx("EMAGIC_FOCUS_END"));
  }
}
