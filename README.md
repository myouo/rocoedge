# RocoEdge Open-Source Engine Components

Backend-independent, asset-free 2D animation and Godot 4 presentation infrastructure extracted from RocoEdge.

This repository intentionally contains **no game assets, no protocol/network code, and no proprietary backend services**. Every crate and Godot component here is self-contained and dual-licensed under **MIT OR Apache-2.0**.

## Components

| Path | Description |
| --- | --- |
| `crates/rocoedge-gaf` | Engine-agnostic Rust **GAF 5** binary parser, timeline evaluator, offscreen composition planner, and playback state machine. |
| `crates/roco-swf-bake` | Source-led **SWF -> GAF 5** compiler, MaxRects atlas packer, and offline filter baker (Rust library + CLI). |
| `crates/rocoedge-godot-gaf` | **Godot 4 GDExtension** (`godot` 0.5.5, API 4.7) providing `RocoEdgeGafPlayer`, `RocoEdgeGafRenderer` (dynamic sprite pool + multi-pass composition viewports + source blend modes), `RocoEdgeGafBundle`, `RocoEdgePreparedImage`, `RocoEdgeMediaUpload` frame-budgeted GPU uploads, and `MediaCache` / `PreparationBudget`. |
| `godot/` | Reusable Godot 4 package containing all 9 GAF shaders (`Assets/Shaders/gaf*.gdshader`), player/renderer/warmup scenes (`Scenes/`), and bounded lifecycle UI utilities (`RocoEdgeScenePool`, `RocoEdgeViewSlot`, `RocoEdgeRootBackChain`, `RocoEdgeAnimatedValue`). |
| `scripts/swf-to-gaf.py` | Native driver orchestrating FFDec + `resvg` + `roco-swf-bake` with phase caching and deterministic verification. |

## Quick Start

### Build & Test Rust Crates

```bash
cargo test --workspace
```

### Build the Godot 4 GDExtension

```bash
cargo build -p rocoedge-godot-gaf --release
```

Copy the compiled shared library (`target/release/librocoedge_godot_gaf.so`, `.dylib`, or `rocoedge_godot_gaf.dll`) into `godot/bin/<platform>/` matching `godot/rocoedge_gaf.gdextension`.

### Run SWF -> GAF Driver Unit Tests

```bash
python3 -m unittest discover -s crates/roco-swf-bake/tests -p 'test_*.py' -v
```

### Convert a Local SWF to GAF 5

Requires Python 3.11+, Rust, Java, FFDec 26.3.0, and `resvg` 0.48.1 (exact pinned versions in `scripts/swf-bake-tools.json`):

```bash
python3 scripts/swf-to-gaf.py \
  --input /path/to/animation.swf \
  --ffdec /path/to/ffdec_26.3.0/ffdec.jar \
  --output ./out/animation \
  --name animation
```

Verify a baked GAF bundle:

```bash
cargo run -p roco-swf-bake -- verify ./out/animation
```

## License

Dual-licensed under either of:

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE))
- MIT License ([LICENSE-MIT](LICENSE-MIT))

at your option.
