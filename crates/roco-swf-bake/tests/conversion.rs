use std::time::{Duration, Instant};
use roco_swf_bake::{
  bake, bake_with_geometry, inspect, BakeContext, BakeOptions, FilterPolicy, Provenance,
  RasterGeometry, RasterKind, SourceInput,
};
use rocoedge_gaf::{GafActionKind, GafBinary, GafCompatibility, GafObjectKind, GafRuntime};
use std::{collections::BTreeMap, rc::Rc, sync::atomic::AtomicBool};

fn xml(tags: &str, count: u32) -> String {
  format!(
    r#"<swf type="SWF" _xmlExportMajor="2" _xmlExportMinor="2" frameCount="1" frameRate="24">
<displayRect Xmin="0" Ymin="0" Xmax="19200" Ymax="11200"/><tags>
<item type="DefineShape3Tag" shapeId="1"><shapeBounds Xmin="0" Ymin="0" Xmax="80" Ymax="80"/></item>
<item type="DefineSpriteTag" spriteId="10" frameCount="{count}"><subTags>{tags}</subTags></item>
<item type="SymbolClassTag"><tags><item>10</item></tags><names><item>Effect</item></names></item>
</tags></swf>"#
  )
}
const PLACE: &str =
  r#"<item type="PlaceObject2Tag" placeFlagHasCharacter="true" characterId="1" depth="1"/>"#;
fn source() -> String {
  xml(
    &format!(
      r#"<item type="FrameLabelTag" name="Normal"/>{PLACE}<item type="ShowFrameTag"/>
<item type="PlaceObject2Tag" placeFlagMove="true" placeFlagHasMatrix="true" depth="1"><matrix translateX="20" translateY="0"/></item><item type="ShowFrameTag"/>
<item type="RemoveObject2Tag" depth="1"/>{PLACE}<item type="ShowFrameTag"/>"#
    ),
    3,
  )
}
fn scripts(body: &str) -> BTreeMap<String, String> {
  BTreeMap::from([(
    "Effect".into(),
    format!(
      r#"package {{ public class Effect extends MovieClip {{
public function Effect() {{ super(); addFrameScript(1,hit,2,end); }}
internal function hit():* {{ dispatchEvent(new Event("ATTACK_HIT",true)); }}
internal function end():* {{ {body} }} }} }}"#
    ),
  )])
}
fn options() -> BakeOptions {
  BakeOptions {
    linkage: "Effect".into(),
    atlas_size: 64,
    scale: 1.0,
    ..BakeOptions::default()
  }
}
fn png() -> Vec<u8> {
  let mut output = Vec::new();
  {
    let mut encoder = png::Encoder::new(&mut output, 8, 8);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    let mut writer = encoder.write_header().unwrap();
    let mut pixels = vec![0; 8 * 8 * 4];
    pixels[0..4].copy_from_slice(&[200, 40, 60, 1]);
    pixels[4..8].copy_from_slice(&[40, 200, 60, 255]);
    writer.write_image_data(&pixels).unwrap();
    writer.finish().unwrap();
  }
  output
}
fn provenance() -> Provenance {
  Provenance {
    swf_sha256: "a".repeat(64),
    ffdec_sha256: "b".repeat(64),
    ffdec_library_sha256: "d".repeat(64),
    compiler_sha256: "c".repeat(64),
    rasterizer: "fixture/1".into(),
  }
}
fn bundle(source: &str, scripts: &BTreeMap<String, String>) -> roco_swf_bake::BakedBundle {
  let cancel = AtomicBool::new(false);
  let context = BakeContext { cancelled: &cancel };
  let plan = inspect(
    SourceInput {
      xml: source,
      scripts,
    },
    options(),
    &context,
  )
  .unwrap();
  bake(
    &plan,
    &BTreeMap::from([(1, png())]),
    "fixture",
    provenance(),
    &context,
  )
  .unwrap()
}

#[test]
fn contextual_policy_bounds_expanded_states_for_long_flipbooks() {
  const FRAMES: u32 = 2415;
  let child = format!(
    r#"<item type="DefineSpriteTag" spriteId="11" frameCount="{FRAMES}"><subTags>{PLACE}{}</subTags></item>"#,
    "<item type=\"ShowFrameTag\"/>".repeat(FRAMES as usize)
  );
  let tags = format!(
    r#"{child}<item type="PlaceObject3Tag" placeFlagHasCharacter="true" placeFlagHasFilterList="true" characterId="11" depth="1"><surfaceFilterList><item type="BLURFILTER" blurX="0" blurY="0" passes="1"/></surfaceFilterList></item>{}"#,
    "<item type=\"ShowFrameTag\"/>".repeat(FRAMES as usize)
  );
  let source = xml(&tags, FRAMES);
  let scripts = BTreeMap::from([(
    "Effect".into(),
    "class Effect extends MovieClip { public function Effect(){super();} }".into(),
  )]);
  let cancel = AtomicBool::new(false);
  let context = BakeContext { cancelled: &cancel };
  let mut options = options();
  options.filter_policy = FilterPolicy::Contextual;
  let plan = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options,
    &context,
  )
  .unwrap();
  assert_eq!(
    plan.raster_requests().len(),
    FRAMES as usize,
    "every source frame becomes one sampled raster"
  );
  let expected_chunks = FRAMES.div_ceil(60);
  assert_eq!(
    plan
      .raster_requests()
      .iter()
      .filter(|request| matches!(request.kind, RasterKind::SampledFrame { .. }))
      .count(),
    FRAMES as usize
  );
  let mut rasters = BTreeMap::new();
  let mut geometries = BTreeMap::new();
  for request in plan.raster_requests() {
    rasters.insert(request.character, png());
    geometries.insert(
      request.character,
      RasterGeometry {
        origin: [0.0, 0.0],
        width: 4.0,
        height: 4.0,
      },
    );
  }
  let bundle = bake_with_geometry(
    &plan,
    &rasters,
    &geometries,
    "fixture",
    provenance(),
    &context,
  )
  .unwrap();
  assert_eq!(bundle.manifest.samplings.len(), expected_chunks as usize);
  let model = GafBinary::read(&bundle.files[0].bytes).unwrap();
  let states: usize = model
    .timelines()
    .values()
    .flat_map(|timeline| &timeline.frames)
    .map(|frame| frame.states.len())
    .sum();
  assert!(
    states < (FRAMES as usize) * 8,
    "flipbook snapshots must stay bounded, got {states} states"
  );
}

#[test]
fn contextual_policy_precomposes_a_sampled_mask_range() {
  let source = xml(
    r#"<item type="DefineShape3Tag" shapeId="2"><shapeBounds Xmin="0" Ymin="0" Xmax="80" Ymax="80"/></item>
<item type="DefineShape3Tag" shapeId="3"><shapeBounds Xmin="0" Ymin="0" Xmax="80" Ymax="80"/></item>
<item type="PlaceObject2Tag" placeFlagHasCharacter="true" characterId="1" depth="1"/>
<item type="PlaceObject3Tag" placeFlagHasCharacter="true" placeFlagHasClipDepth="true" clipDepth="10" placeFlagHasFilterList="true" characterId="2" depth="5"><surfaceFilterList><item type="BLURFILTER" blurX="0" blurY="0" passes="1"/></surfaceFilterList></item>
<item type="PlaceObject2Tag" placeFlagHasCharacter="true" characterId="3" depth="6"/>
<item type="ShowFrameTag"/>"#,
    1,
  );
  let scripts = BTreeMap::from([(
    "Effect".into(),
    "class Effect extends MovieClip { public function Effect(){super();} }".into(),
  )]);
  let cancel = AtomicBool::new(false);
  let context = BakeContext { cancelled: &cancel };
  let mut options = options();
  options.filter_policy = FilterPolicy::Contextual;
  let plan = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options,
    &context,
  )
  .unwrap();
  assert_eq!(plan.raster_requests().len(), 1);
  let mut rasters = BTreeMap::new();
  let mut geometries = BTreeMap::new();
  for request in plan.raster_requests() {
    rasters.insert(request.character, png());
    geometries.insert(
      request.character,
      RasterGeometry {
        origin: [0.0, 0.0],
        width: 4.0,
        height: 4.0,
      },
    );
  }
  let bundle = bake_with_geometry(
    &plan,
    &rasters,
    &geometries,
    "fixture",
    provenance(),
    &context,
  )
  .unwrap();
  assert_eq!(bundle.manifest.samplings.len(), 1);
  assert_eq!(
    bundle.manifest.samplings[0].reason,
    roco_swf_bake::SamplingReason::MaskedRange
  );
  assert_eq!(bundle.manifest.samplings[0].depth, 1);
  let model = GafBinary::read(&bundle.files[0].bytes).unwrap();
  let root = model.by_name("Effect").unwrap();
  assert_eq!(root.objects.len(), 1);
  assert!(root.objects.values().all(|object| !object.mask));
}

#[test]
fn contextual_policy_samples_a_multipart_layer_group() {
  let source = xml(
    r#"<item type="DefineShape3Tag" shapeId="2"><shapeBounds Xmin="0" Ymin="0" Xmax="80" Ymax="80"/></item>
<item type="DefineSpriteTag" spriteId="11" frameCount="1"><subTags><item type="PlaceObject2Tag" placeFlagHasCharacter="true" characterId="1" depth="1"/><item type="PlaceObject2Tag" placeFlagHasCharacter="true" characterId="2" depth="2"/><item type="ShowFrameTag"/></subTags></item>
<item type="PlaceObject3Tag" placeFlagHasCharacter="true" placeFlagHasBlendMode="true" blendMode="2" characterId="11" depth="1"/>
<item type="ShowFrameTag"/>"#,
    1,
  );
  let scripts = BTreeMap::from([(
    "Effect".into(),
    "class Effect extends MovieClip { public function Effect(){super();} }".into(),
  )]);
  let cancel = AtomicBool::new(false);
  let context = BakeContext { cancelled: &cancel };
  let mut options = options();
  options.filter_policy = FilterPolicy::Contextual;
  let plan = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options,
    &context,
  )
  .unwrap();
  assert_eq!(plan.raster_requests().len(), 1);
  let mut rasters = BTreeMap::new();
  let mut geometries = BTreeMap::new();
  for request in plan.raster_requests() {
    rasters.insert(request.character, png());
    geometries.insert(
      request.character,
      RasterGeometry {
        origin: [0.0, 0.0],
        width: 4.0,
        height: 4.0,
      },
    );
  }
  let bundle = bake_with_geometry(
    &plan,
    &rasters,
    &geometries,
    "fixture",
    provenance(),
    &context,
  )
  .unwrap();
  assert_eq!(bundle.manifest.samplings.len(), 1);
  assert_eq!(
    bundle.manifest.samplings[0].reason,
    roco_swf_bake::SamplingReason::IsolatedLayer
  );
  GafBinary::read(&bundle.files[0].bytes).unwrap();
}

#[test]
fn wire_roundtrip_and_real_runtime_keep_generations_positions_and_event_frames() {
  let source = source();
  let scripts = scripts("dispatchEvent(new Event(\"ATTACK_END\",true)); stop();");
  let bundle = bundle(&source, &scripts);
  let model = GafBinary::read(&bundle.files[0].bytes).unwrap();
  let root = model.by_name("Effect").unwrap();
  assert_eq!(
    root.objects.len(),
    2,
    "remove/reinsert must create a new instance identity"
  );
  assert_eq!(
    root.frames[0]
      .states
      .iter()
      .filter(|s| s.alpha > 0.0)
      .count(),
    1
  );
  assert_eq!(
    root.frames[2].actions.last().unwrap().kind,
    GafActionKind::Stop
  );
  let mut runtime = GafRuntime::new(Rc::new(model), "Effect", GafCompatibility::Corrected).unwrap();
  runtime.play(None).unwrap();
  runtime.tick().unwrap(); // play schedules; the production runtime draws on its first tick.
  let mut events = Vec::new();
  let mut positions = Vec::new();
  let mut objects = Vec::new();
  for index in 0..5 {
    events.extend(
      runtime
        .events()
        .iter()
        .map(|event| (event.name.clone(), event.frame + 1)),
    ); // Runtime frame addresses are zero-based.
    let draws = runtime.draw_list().unwrap();
    assert_eq!(
      draws.len(),
      1,
      "step {index}, showing {:?}, events {events:?}",
      runtime.showing_frame(runtime.root())
    );
    positions.push(draws[0].transform.m31);
    objects.push(draws[0].object.id);
    runtime.tick().unwrap();
  }
  assert_eq!(
    events,
    vec![("ATTACK_HIT".into(), 2), ("ATTACK_END".into(), 3)]
  );
  assert_eq!(&positions[..3], &[0.0, 1.0, 0.0]);
  assert_eq!(objects[0], objects[1]);
  assert_ne!(objects[1], objects[2]);
}

#[test]
fn source_loop_remains_a_loop_and_does_not_invent_an_end_event() {
  let bundle = bundle(&source(), &scripts("gotoAndPlay(2);"));
  let model = GafBinary::read(&bundle.files[0].bytes).unwrap();
  let mut runtime = GafRuntime::new(Rc::new(model), "Effect", GafCompatibility::Corrected).unwrap();
  runtime.play(None).unwrap();
  let mut names = Vec::new();
  for _ in 0..8 {
    names.extend(runtime.events().iter().map(|event| event.name.clone()));
    runtime.tick().unwrap();
  }
  assert!(names.len() > 1);
  assert!(names.iter().all(|name| name == "ATTACK_HIT"));
}

#[test]
fn tiny_alpha_and_pixel_content_survive_packing_and_output_is_reproducible() {
  let one = bundle(&source(), &scripts("stop();"));
  let two = bundle(&source(), &scripts("stop();"));
  assert_eq!(one.files.len(), 2);
  assert_eq!(one.files[0].bytes, two.files[0].bytes);
  assert_eq!(one.files[1].bytes, two.files[1].bytes);
  let atlas = image::load_from_memory(&one.files[1].bytes)
    .unwrap()
    .into_rgba8();
  assert!(atlas.pixels().any(|pixel| pixel.0 == [200, 40, 60, 1]));
  assert!(atlas.pixels().any(|pixel| pixel.0 == [40, 200, 60, 255]));
}

#[test]
fn unknown_script_and_backdrop_blends_fail_before_publication() {
  let cancel = AtomicBool::new(false);
  let context = BakeContext { cancelled: &cancel };
  for statement in [
    "if (true) { stop(); }",
    "parent.nextFrame();",
    "someHelper();",
  ] {
    let source = source();
    let scripts = scripts(statement);
    let error = inspect(
      SourceInput {
        xml: &source,
        scripts: &scripts,
      },
      options(),
      &context,
    )
    .unwrap_err();
    assert_eq!(error.phase, roco_swf_bake::BakePhase::Script);
  }
  let source = source().replace(
    "characterId=\"1\"",
    "characterId=\"1\" placeFlagHasBlendMode=\"true\" blendMode=\"6\"",
  );
  let scripts = scripts("stop();");
  let error = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options(),
    &context,
  )
  .unwrap_err();
  assert!(error.detail.contains("blend mode 6"));
}

#[test]
fn malformed_inventory_and_cancelled_source_are_distinct_errors() {
  let scripts = scripts("stop();");
  let cancelled = AtomicBool::new(true);
  let context = BakeContext {
    cancelled: &cancelled,
  };
  assert_eq!(
    inspect(
      SourceInput {
        xml: &source(),
        scripts: &scripts
      },
      options(),
      &context
    )
    .unwrap_err()
    .phase,
    roco_swf_bake::BakePhase::Cancelled
  );
  let cancelled = AtomicBool::new(false);
  let context = BakeContext {
    cancelled: &cancelled,
  };
  let source = source().replace("<item>10</item>", "<item>10</item><item>11</item>");
  assert!(inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts
    },
    options(),
    &context
  )
  .unwrap_err()
  .detail
  .contains("cardinality"));
}

#[test]
fn atlas_exhaustion_can_retry_without_poisoning_validated_source() {
  let source = source();
  let scripts = scripts("stop();");
  let cancelled = AtomicBool::new(false);
  let context = BakeContext {
    cancelled: &cancelled,
  };
  let mut options = options();
  options.max_pixel_bytes = 4096;
  let plan = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options,
    &context,
  )
  .unwrap();
  let error = bake(
    &plan,
    &BTreeMap::from([(1, png())]),
    "fixture",
    provenance(),
    &context,
  )
  .err()
  .unwrap();
  assert!(error.detail.contains("atlas pixel budget"));
  let healthy = bundle(&source, &scripts);
  assert!(GafBinary::read(&healthy.files[0].bytes).is_ok());
}

#[test]
fn sub_pixel_source_bounds_accept_the_renderer_minimum_raster() {
  let source = xml(
    r#"<item type="PlaceObject2Tag" placeFlagHasCharacter="true" characterId="1" depth="1"/><item type="ShowFrameTag"/>"#,
    1,
  )
  .replace(
    r#"<shapeBounds Xmin="0" Ymin="0" Xmax="80" Ymax="80"/>"#,
    r#"<shapeBounds Xmin="0" Ymin="0" Xmax="1" Ymax="2"/>"#,
  );
  let scripts = BTreeMap::from([(
    "Effect".into(),
    "class Effect extends MovieClip { public function Effect(){super();} }".into(),
  )]);
  let cancel = AtomicBool::new(false);
  let context = BakeContext { cancelled: &cancel };
  let plan = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options(),
    &context,
  )
  .unwrap();
  let mut tiny = Vec::new();
  {
    let mut encoder = png::Encoder::new(&mut tiny, 2, 2);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    let mut writer = encoder.write_header().unwrap();
    writer.write_image_data(&[255u8; 2 * 2 * 4]).unwrap();
    writer.finish().unwrap();
  }
  let bundle = bake(
    &plan,
    &BTreeMap::from([(1, tiny)]),
    "fixture",
    provenance(),
    &context,
  )
  .expect("a sub-pixel shape keeps the renderer's minimum raster");
  let model = GafBinary::read(&bundle.files[0].bytes).unwrap();
  assert_eq!(model.elements().len(), 1);
}

#[test]
fn xml_entities_and_ffdec_quoted_identifiers_keep_original_identity() {
  let source = source()
    .replace("Normal", "A&amp;B")
    .replace("<item>Effect</item>", "<item>123.Effect</item>");
  let script =
    r#"package §123§ { class Effect extends MovieClip { public function Effect() { super(); } } }"#;
  let scripts = BTreeMap::from([("123.Effect".into(), script.into())]);
  let cancelled = AtomicBool::new(false);
  let context = BakeContext {
    cancelled: &cancelled,
  };
  let mut options = options();
  options.linkage = "123.Effect".into();
  let plan = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options,
    &context,
  )
  .unwrap();
  let bundle = bake(
    &plan,
    &BTreeMap::from([(1, png())]),
    "fixture",
    provenance(),
    &context,
  )
  .unwrap();
  let model = GafBinary::read(&bundle.files[0].bytes).unwrap();
  assert!(model
    .by_name("123.Effect")
    .unwrap()
    .sequences
    .contains_key("A&B"));
}

fn check_official_loader(bundle: &roco_swf_bake::BakedBundle) {
  let parsed = GafBinary::read(&bundle.files[0].bytes).expect("baked GAF binary must decode");
  let exported_json = GafBinary::to_json(&bundle.files[0].bytes).expect("baked GAF JSON must serialize");
  let reparsed = rocoedge_gaf::GafModel::parse(&exported_json).expect("exported GAF JSON must parse");
  assert_eq!(parsed.timelines().len(), reparsed.timelines().len());
  let Ok(loader_script) = std::env::var("ROCO_SWF_BAKE_OFFICIAL_LOADER") else {
    return;
  };
  let directory = tempfile::tempdir().unwrap();
  let model = directory.path().join("fixture.gaf.bin");
  let json = directory.path().join("model.json");
  std::fs::write(&model, &bundle.files[0].bytes).unwrap();
  std::fs::write(&json, exported_json).unwrap();
  let log = directory.path().join("oracle.log");
  let output = std::fs::File::create(&log).unwrap();
  let mut child = std::process::Command::new("node")
    .arg(&loader_script)
    .arg(&model)
    .arg(&json)
    .stdin(std::process::Stdio::null())
    .stdout(output.try_clone().unwrap())
    .stderr(output)
    .spawn()
    .unwrap();
  let start = Instant::now();
  let status = loop {
    if let Some(status) = child.try_wait().unwrap() {
      break status;
    }
    if start.elapsed() > Duration::from_secs(12) {
      child.kill().unwrap();
      child.wait().unwrap();
      panic!("official loader oracle exceeded its 12-second deadline");
    }
    std::thread::sleep(Duration::from_millis(10));
  };
  let log = std::fs::read_to_string(log).unwrap();
  assert!(status.success(), "{log}");
  assert!(log.contains("OFFICIAL_GAF_LOADER_OK"), "{log}");
  let path = directory.path().to_path_buf();
  directory.close().unwrap();
  assert!(!path.exists(), "oracle temporary directory was not removed");
}

#[test]
fn generated_binary_matches_the_archived_first_party_javascript_loader() {
  check_official_loader(&bundle(&source(), &scripts("stop();")));
}

fn filtered(filter: &str) -> String {
  source().replacen(PLACE, &format!(r#"<item type="PlaceObject3Tag" placeFlagHasCharacter="true" characterId="1" depth="1" placeFlagHasFilterList="true"><surfaceFilterList>{filter}</surfaceFilterList></item>"#), 1)
}

#[test]
fn strict_filters_are_materialized_and_native_projection_retains_notice() {
  let source = filtered(r#"<item type="BLURFILTER" blurX="4" blurY="2" passes="3"/>"#);
  let scripts = scripts("stop();");
  let cancelled = AtomicBool::new(false);
  let context = BakeContext {
    cancelled: &cancelled,
  };
  let strict = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options(),
    &context,
  )
  .unwrap();
  assert!(strict.filter_proxy_xml().unwrap().contains("passes=\"3\""));
  assert!(strict
    .raster_requests()
    .iter()
    .any(|r| matches!(r.kind, roco_swf_bake::RasterKind::FilteredShape { .. })));
  let mut opts = options();
  opts.filter_policy = roco_swf_bake::FilterPolicy::NativeGaf;
  let plan = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    opts,
    &context,
  )
  .unwrap();
  let bundle = bake(
    &plan,
    &BTreeMap::from([(1, png())]),
    "fixture",
    provenance(),
    &context,
  )
  .unwrap();
  assert_eq!(bundle.manifest.notices.len(), 2);
  assert!(matches!(
    bundle.manifest.notices.iter().find(|notice| matches!(
      notice,
      roco_swf_bake::ConversionNotice::FilterQuality { .. }
    )),
    Some(roco_swf_bake::ConversionNotice::FilterQuality {
      source_passes: 3,
      ..
    })
  ));
  check_official_loader(&bundle);
}

#[test]
fn color_matrix_row_offsets_match_source_and_official_wire_order() {
  let values = (1..=20)
    .map(|n| format!("<item>{n}</item>"))
    .collect::<String>();
  let source = filtered(&format!(
    r#"<item type="COLORMATRIXFILTER"><matrix>{values}</matrix></item>"#
  ));
  let result = bundle(&source, &scripts("stop();"));
  let model = GafBinary::read(&result.files[0].bytes).unwrap();
  let state = model.by_name("Effect").unwrap().frames[0]
    .states
    .iter()
    .find(|state| state.alpha > 0.0)
    .unwrap();
  assert_eq!(state.filters[0].parameters["r"], 5.0);
  assert_eq!(state.filters[0].parameters["rg"], 6.0);
  assert_eq!(state.filters[0].parameters["g"], 10.0);
  assert_eq!(state.filters[0].parameters["a"], 20.0);
  check_official_loader(&result);
}

#[test]
fn shape_mask_references_survive_native_draw_projection() {
  let source = xml(
    r#"<item type="PlaceObject2Tag" placeFlagHasCharacter="true" characterId="1" depth="1" placeFlagHasClipDepth="true" clipDepth="2"/>
  <item type="PlaceObject2Tag" placeFlagHasCharacter="true" characterId="1" depth="2"/><item type="ShowFrameTag"/>"#,
    1,
  );
  let scripts = BTreeMap::from([(
    "Effect".into(),
    "class Effect extends MovieClip { public function Effect(){super();} }".into(),
  )]);
  let result = bundle(&source, &scripts);
  let model = GafBinary::read(&result.files[0].bytes).unwrap();
  let mut runtime = GafRuntime::new(Rc::new(model), "Effect", GafCompatibility::Corrected).unwrap();
  runtime.play(None).unwrap();
  runtime.tick().unwrap();
  let draws = runtime.draw_list().unwrap();
  assert_eq!(draws.len(), 1);
  assert_eq!(draws[0].masks.len(), 1);
  check_official_loader(&result);
}

#[test]
fn source_blend_add_is_recorded_for_the_local_pack_adapter() {
  let source = xml(
    r#"<item type="PlaceObject2Tag" placeFlagHasCharacter="true" placeFlagHasBlendMode="true" blendMode="8" characterId="1" depth="1"/><item type="ShowFrameTag"/>"#,
    1,
  );
  let result = bundle(
    &source,
    &BTreeMap::from([(
      "Effect".into(),
      "class Effect extends MovieClip { public function Effect(){super();} }".into(),
    )]),
  );
  assert_eq!(
    result.manifest.source_blends,
    vec![roco_swf_bake::SourceBlendPlacement {
      timeline: 10,
      object: 1,
      mode: roco_swf_bake::SourceBlendMode::Add,
      frames: None,
    }]
  );
  check_official_loader(&result);
}

#[test]
fn blend_modes_multiply_screen_and_overlay_map_to_source_placements() {
  for (blend, mode) in [
    (3, roco_swf_bake::SourceBlendMode::Multiply),
    (4, roco_swf_bake::SourceBlendMode::Screen),
    (13, roco_swf_bake::SourceBlendMode::Overlay),
  ] {
    let source = xml(
      &format!(
        r#"<item type="PlaceObject2Tag" placeFlagHasCharacter="true" placeFlagHasBlendMode="true" blendMode="{blend}" characterId="1" depth="1"/><item type="ShowFrameTag"/>"#
      ),
      1,
    );
    let result = bundle(
      &source,
      &BTreeMap::from([(
        "Effect".into(),
        "class Effect extends MovieClip { public function Effect(){super();} }".into(),
      )]),
    );
    assert_eq!(
      result.manifest.source_blends,
      vec![roco_swf_bake::SourceBlendPlacement {
        timeline: 10,
        object: 1,
        mode,
        frames: None,
      }],
      "blend mode {blend}"
    );
    check_official_loader(&result);
  }
}

#[test]
fn unsupported_blend_mode_still_rejects_in_strict_policy() {
  let source = xml(
    r#"<item type="PlaceObject2Tag" placeFlagHasCharacter="true" placeFlagHasBlendMode="true" blendMode="6" characterId="1" depth="1"/><item type="ShowFrameTag"/>"#,
    1,
  );
  let scripts = BTreeMap::from([(
    "Effect".into(),
    "class Effect extends MovieClip { public function Effect(){super();} }".into(),
  )]);
  let cancel = AtomicBool::new(false);
  let context = BakeContext { cancelled: &cancel };
  let error = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options(),
    &context,
  )
  .expect_err("blend mode 6 (darken) has no verified GAF source blend");
  assert_eq!(error.phase, roco_swf_bake::BakePhase::Timeline);
  assert!(error.detail.contains("blend mode 6"), "{error:?}");
}

#[test]
fn contextual_policy_samples_an_animated_filtered_sprite() {
  let source = xml(
    r#"<item type="DefineSpriteTag" spriteId="11" frameCount="2"><subTags><item type="PlaceObject2Tag" placeFlagHasCharacter="true" characterId="1" depth="1"/><item type="ShowFrameTag"/><item type="ShowFrameTag"/></subTags></item>
<item type="PlaceObject3Tag" placeFlagHasCharacter="true" placeFlagHasFilterList="true" characterId="11" depth="1"><surfaceFilterList><item type="BLURFILTER" blurX="0" blurY="0" passes="1"/></surfaceFilterList></item><item type="ShowFrameTag"/>"#,
    1,
  );
  let scripts = BTreeMap::from([(
    "Effect".into(),
    "class Effect extends MovieClip { public function Effect(){super();} }".into(),
  )]);
  let cancel = AtomicBool::new(false);
  let context = BakeContext { cancelled: &cancel };
  let mut options = options();
  options.filter_policy = FilterPolicy::Contextual;
  let plan = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options,
    &context,
  )
  .unwrap();
  let sampled: Vec<_> = plan
    .raster_requests()
    .iter()
    .filter(|request| matches!(request.kind, RasterKind::SampledFrame { .. }))
    .collect();
  assert_eq!(
    sampled.len(),
    1,
    "the animated filtered sprite must be sampled"
  );
  assert!(plan
    .filter_proxy_xml()
    .expect("sampling proxy XML")
    .contains("DefineSpriteTag"));
  let mut rasters = BTreeMap::new();
  let mut geometries = BTreeMap::new();
  for request in plan.raster_requests() {
    if matches!(request.kind, RasterKind::SampledFrame { .. }) {
      rasters.insert(request.character, png());
      geometries.insert(
        request.character,
        RasterGeometry {
          origin: [0.0, 0.0],
          width: 4.0,
          height: 4.0,
        },
      );
    } else {
      rasters.insert(request.character, png());
    }
  }
  let bundle = bake_with_geometry(
    &plan,
    &rasters,
    &geometries,
    "fixture",
    provenance(),
    &context,
  )
  .unwrap();
  assert_eq!(bundle.manifest.samplings.len(), 1);
  let model = GafBinary::read(&bundle.files[0].bytes).unwrap();
  let root = model.by_name("Effect").unwrap();
  assert_eq!(root.objects.len(), 1);
  assert_eq!(
    root.objects.values().next().unwrap().kind,
    GafObjectKind::Timeline
  );
  GafRuntime::new(Rc::new(model), "Effect", GafCompatibility::Corrected).unwrap();
}

#[test]
fn full_timeline_sequence_names_an_unlabeled_preview_timeline() {
  let source = xml(&format!("{PLACE}<item type=\"ShowFrameTag\"/>"), 1);
  let scripts = BTreeMap::from([(
    "Effect".into(),
    "class Effect extends MovieClip { public function Effect(){super();} }".into(),
  )]);
  let cancel = AtomicBool::new(false);
  let context = BakeContext { cancelled: &cancel };
  let mut options = options();
  options.full_timeline_sequence = Some("IDLE".into());
  let plan = inspect(
    SourceInput {
      xml: &source,
      scripts: &scripts,
    },
    options,
    &context,
  )
  .unwrap();
  let bundle = bake(
    &plan,
    &BTreeMap::from([(1, png())]),
    "fixture",
    provenance(),
    &context,
  )
  .unwrap();
  let model = GafBinary::read(&bundle.files[0].bytes).unwrap();
  assert!(model.has_sequence("Effect", "IDLE").unwrap());
}
