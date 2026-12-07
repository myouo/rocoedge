use super::*;
use std::time::{Duration, Instant};
use std::{
  fs,
  path::Path,
  process::{Command, Stdio},
};

fn run(command: &mut Command, directory: &Path, name: &str) {
  let log = directory.join(format!("{name}.log"));
  let output = fs::File::create(&log).unwrap();
  let mut child = command
    .stdin(Stdio::null())
    .stdout(output.try_clone().unwrap())
    .stderr(output)
    .spawn()
    .unwrap();
  let started = Instant::now();
  let status = loop {
    if let Some(status) = child.try_wait().unwrap() {
      break status;
    }
    if started.elapsed() > Duration::from_secs(45) {
      child.kill().unwrap();
      child.wait().unwrap();
      panic!("{name} exceeded deadline");
    }
    std::thread::sleep(Duration::from_millis(10));
  };
  assert!(status.success(), "{}", fs::read_to_string(log).unwrap());
}
fn java(jar: &Path, directory: &Path) -> Command {
  let mut command = Command::new("java");
  command
    .arg("-Xmx512m")
    .arg(format!("-Duser.home={}", directory.display()))
    .arg("-Djava.awt.headless=true")
    .arg("-jar")
    .arg(jar);
  command
}

#[test]
#[ignore = "requires the pinned FFDec SDK; mandatory in the dedicated SWF bake CI job"]
fn native_filter_pixels_preserve_halo_origin_and_quality() {
  let jar = std::path::PathBuf::from(
    std::env::var_os("ROCO_SWF_BAKE_FFDEC").expect("set ROCO_SWF_BAKE_FFDEC"),
  );
  let spec: serde_json::Value = serde_json::from_str(include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../../scripts/swf-bake-tools.json"
  )))
  .unwrap();
  assert_eq!(
    sha256(&fs::read(&jar).unwrap()),
    spec["ffdec"]["launcherSha256"].as_str().unwrap()
  );
  assert_eq!(
    sha256(&fs::read(jar.parent().unwrap().join("lib/ffdec_lib.jar")).unwrap()),
    spec["ffdec"]["librarySha256"].as_str().unwrap()
  );
  let temporary = tempfile::Builder::new()
    .prefix("roco-swf-filter-")
    .tempdir()
    .unwrap();
  let d = temporary.path();
  let fixture = d.join("square.swf");
  let xml_path = d.join("square.xml");
  let proxy_path = d.join("proxy.xml");
  let swf_path = d.join("proxy.swf");
  run(
    Command::new("python3")
      .arg(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/tests/fixtures/square.py"
      ))
      .arg(&fixture),
    d,
    "fixture",
  );
  run(
    java(&jar, d).arg("-swf2xml").arg(&fixture).arg(&xml_path),
    d,
    "source",
  );
  let cancelled = std::sync::atomic::AtomicBool::new(false);
  let context = BakeContext {
    cancelled: &cancelled,
  };
  let root = crate::xml::parse(
    &fs::read_to_string(xml_path).unwrap(),
    32 * 1024 * 1024,
    &context,
  )
  .unwrap();
  let shape = root
    .child("tags")
    .unwrap()
    .children
    .iter()
    .find(|n| n.attrs.get("type").is_some_and(|s| s == "DefineShape3Tag"))
    .unwrap();
  let projected = proxy(
    shape,
    65001,
    65002,
    &Color::default(),
    &[Filter::Glow {
      color: [0, 0, 255, 255],
      x: 4.4,
      y: 3.3,
      strength: 1.0,
      inner: false,
      knockout: false,
      passes: 3,
    }],
  )
  .unwrap();
  let mut writer = Writer::new(Vec::new());
  write_node(&mut writer, &root, &projected.nodes, 0).unwrap();
  fs::write(&proxy_path, writer.into_inner()).unwrap();
  run(
    java(&jar, d)
      .arg("-xml2swf")
      .arg(&proxy_path)
      .arg(&swf_path),
    d,
    "proxy",
  );
  run(
    java(&jar, d)
      .args([
        "-format",
        "sprite:png",
        "-selectid",
        "65002",
        "-zoom",
        "2",
        "-export",
        "sprite",
      ])
      .arg(d.join("frames"))
      .arg(&swf_path),
    d,
    "pixels",
  );
  let image = image::open(d.join("frames/DefineSprite_65002/1.png"))
    .unwrap()
    .into_rgba8();
  assert_eq!(image.width(), (projected.width * 2.0).ceil() as u32);
  assert_eq!(image.height(), (projected.height * 2.0).ceil() as u32);
  // This coordinate catches the missing automatic FFDec filter outset: the
  // square is only four source units wide, narrower than that old origin error.
  let x = ((-projected.origin[0] + 2.0) * 2.0).round() as u32;
  let y = ((-projected.origin[1] + 2.0) * 2.0).round() as u32;
  assert_eq!(image.get_pixel_checked(x, y).unwrap().0, [240, 40, 60, 255]);
  assert!(
    image
      .pixels()
      .any(|p| p.0[2] > p.0[0] && p.0[3] > 0 && p.0[3] < 255),
    "source blue halo was omitted"
  );
  for x in 0..image.width() {
    assert_eq!(image.get_pixel_checked(x, 0).unwrap().0[3], 0);
    assert_eq!(
      image.get_pixel_checked(x, image.height() - 1).unwrap().0[3],
      0
    );
  }
  for y in 0..image.height() {
    assert_eq!(image.get_pixel_checked(0, y).unwrap().0[3], 0);
    assert_eq!(
      image.get_pixel_checked(image.width() - 1, y).unwrap().0[3],
      0
    );
  }
  println!("NATIVE_FILTER_PIXELS_OK");
  let path = d.to_path_buf();
  temporary.close().unwrap();
  assert!(!path.exists());
}
