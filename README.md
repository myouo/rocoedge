# RocoEdge — Open-Source Frontend Architecture & GAF 5 Engine

**English** | [简体中文](README.zh-CN.md)

[![License: MIT OR Apache-2.0](https://img.shields.io/badge/license-MIT%20OR%20Apache--2.0-blue.svg)](LICENSE-MIT)

The backend-independent, asset-free open-source edition of **RocoEdge**: a **Godot 4 + Rust GDExtension** client frontend framework, **GAF 5** animation playback/compositing engine, **SWF → GAF 5** baking toolchain, and Godot 4 engineering quality gates.

> **Scope & Non-Goals**
>
> - **What builds & runs standalone**: All three Rust crates (`rocoedge-gaf`, `roco-swf-bake`, `rocoedge-godot-gaf`) and the Python SWF → GAF driver (`scripts/swf-to-gaf.py`) build and pass all unit/integration tests out of the box with zero external game assets.
> - **What is published as a framework & architecture reference**: The full Godot 4 client frontend under `godot/` (`330+` statically-typed GDScript files, `185` authored `.tscn` scenes, `24` themes, `24` custom shaders) is included in full so developers can inspect the complete architecture, scene-ownership model, presenter/view separation, and UI engineering practices. **It is intentionally not directly runnable as a game client**: all third-party/game art, audio, fonts, and the proprietary backend/protocol/auth runtime (`RocoEdgeRuntimeHost`) have been stripped out.

---

## Architecture Highlights

```text
┌─────────────────────────────────────────────────────────────────────────┐
│ Godot 4 Presentation Layer (godot/)                                     │
│                                                                         │
│  Scenes/ (185 .tscn) ── Level-1 Structural Anchors & Authored Prefabs   │
│  Scripts/ (330+ .gd) ── Strictly Typed Views / Presenters / Rules       │
│    ├── Core/         ── Level-2 Managed Dynamic Nodes (ScenePool,       │
│    │                    ViewSlot, RootBackChain, typed ports)           │
│    ├── Combat Stage  ── GAF Presenter, Resource Horizon, Feedback Pool, │
│    │                    Flash & H5 Dual Battle HUD + Layout Editor      │
│    ├── Inspector     ── Desktop & Mobile Unified Combat Inspector       │
│    └── Modules       ── Shell, Bag, Storage, Catalog, Ladder, Replay... │
│  Assets/Shaders/     ── 9 GAF Blend/Composite Shaders + 15 UI Shaders   │
│  Themes/             ── 24 Light/Dark Desktop & Mobile Theme Resources  │
└───────────────────────────────┬─────────────────────────────────────────┘
                                │ Typed Godot DTOs & Guarded Signals
                                │ (rocoedge_host_binding.gd; no raw JSON)
                                ▼
┌─────────────────────────────────────────────────────────────────────────┐
│ Rust GDExtension & Engine Layer (crates/)                               │
│                                                                         │
│  crates/rocoedge-godot-gaf ── RocoEdgeGafPlayer, RocoEdgeGafRenderer,   │
│                               Multi-Pass SubViewport Compositor,        │
│                               MediaCache, DeviceMemoryTier,             │
│                               PreparationBudget & GPU MediaUpload       │
│  crates/rocoedge-gaf       ── Engine-Agnostic GAF 5 Binary Parser,      │
│                               Timeline Evaluator, Renderability Check   │
│                               & Playback Controller                     │
│  crates/roco-swf-bake      ── Source-Led SWF → GAF 5 Compiler,          │
│                               MaxRects Atlas Packer & Filter Baker      │
└─────────────────────────────────────────────────────────────────────────┘
```

### Key Engineering Patterns Worth Exploring

1. **Two-Tier Scene Ownership Model** (see [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)):
   - **Level 1**: Authored `.tscn` scenes own all static layouts, anchors, timers, and animation tracks. Business scripts never call `Node.new()`, `instantiate()`, `add_child()`, `queue_free()`, or `_draw()`.
   - **Level 2**: Dynamic node lifecycles are strictly isolated inside three audited owners: [`RocoEdgeScenePool`](godot/Scripts/Core/scene_pool.gd), [`RocoEdgeViewSlot`](godot/Scripts/Core/view_slot.gd), and native [`RocoEdgeGafRenderer`](crates/rocoedge-godot-gaf/src/gaf/gaf_renderer.rs).
2. **Startup Compile-Graph Split**:
   - The login/entry tree (`rocoedge_root.gd`) never statically imports heavy gameplay views; `Scenes/GameRuntime.tscn` is lazy-mounted via `RocoEdgeViewSlot` only after entering a session, mediated through `RocoEdgeGameRuntimeContract`.
3. **End-to-End Static GDScript & Lifecycle Gates** (`tools/`):
   - `audit_gdscript_static_types.py` enforces strict typing (rejecting bare `Array`/`Dictionary` outside annotated external boundaries).
   - `audit_gdscript_lifecycle.mjs` enforces node-ownership, bans `_draw()` / process-global `static var`, and keeps resource adapters isolated.
4. **Deferred GPU-Compressed UI Art Pipeline** (`tools/deferred_ui_art.py`, `tools/ui-art-payloads.mjs`, `godot/Scripts/deferred_ui_images.gd`, `godot/addons/rocoedge_resources/`):
   - Replaces heavy hidden-page PNGs with lightweight scene-local placeholder textures backed by content-addressed pre-compressed GPU block payloads (`.uibc7` / `.uiastc` RUIT containers) loaded on visibility and returned to `MediaCache` when hidden.
5. **High-Fidelity GAF 5 Engine + Multi-Pass Compositing** (`crates/rocoedge-gaf`, `crates/rocoedge-godot-gaf`):
   - Supports nested MovieClips, frame milestones confirmed via `RenderingServer.frame_post_draw`, masks, blur/color-matrix filters, preflight renderability budget checks, and Flash source blend modes (`Add`, `Lighten`, `HardLight`, `Multiply`, `Screen`, `Overlay`) using bounded offscreen `SubViewport` passes.
   - Frame-budgeted GPU uploads (`RocoEdgeMediaUpload`: 8 MiB / 2 ms required, 4 MiB / 750 µs optional), device memory tiering (`DeviceMemoryTier`), and RGBA4444 / 1024px atlas slicing keep frame times smooth on desktop and mobile.

---

## Repository Layout

| Path | Contents | Standalone Buildable? |
| --- | --- | --- |
| [`crates/rocoedge-gaf`](crates/rocoedge-gaf) | Engine-agnostic Rust **GAF 5** binary parser, timeline evaluator, composition planner, preflight renderability validator & playback controller | Yes (`cargo test`) |
| [`crates/roco-swf-bake`](crates/roco-swf-bake) | Source-led **SWF → GAF 5** compiler, MaxRects atlas packer, source-blend precomposition & offline filter baker (lib + CLI) | Yes (`cargo test`) |
| [`crates/rocoedge-godot-gaf`](crates/rocoedge-godot-gaf) | **Godot 4 GDExtension** (`godot` 0.5.5, API 4.7) wrapping GAF playback, compositing renderer, device memory tiering & media budgets | Yes (`cargo build` / `cargo test`) |
| [`godot/Scripts`](godot/Scripts) | Complete RocoEdge Godot 4 frontend scripts (`330+` strictly typed `.gd` files) | Framework reference |
| [`godot/Scenes`](godot/Scenes) | Complete authored scene hierarchy (`185` `.tscn` files, zero bundled art assets) | Framework reference |
| [`godot/Assets/Shaders`](godot/Assets/Shaders) | All `24` custom GLSL/Godot shaders (GAF blend/compositing + UI gauges/masks/effects) | Reusable shaders |
| [`godot/Themes`](godot/Themes) | All `24` desktop/mobile light & dark theme resources | Reusable themes |
| [`godot/addons/rocoedge_resources`](godot/addons/rocoedge_resources) | Godot export plugin for pruning retired/build-only UI imports | Reusable addon |
| [`tools/`](tools) | GDScript static-type & lifecycle auditors, deferred UI art pipeline, Windows static-CRT PE checker, PCK verifier & Godot test runner | Engineering reference |
| [`scripts/swf-to-gaf.py`](scripts/swf-to-gaf.py) | End-to-end SWF → GAF 5 native driver (FFDec + `resvg` + `roco-swf-bake`) | Yes (`unittest`) |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | Detailed architectural boundaries, scheduling, memory accounting & playback contracts | Documentation |

---

## Quick Start (Standalone Rust & Tooling)

### 1. Build & Test All Rust Crates

```bash
cargo check --workspace --all-targets
cargo test --workspace
```

### 2. Build the Godot 4 GDExtension Shared Library

```bash
cargo build -p rocoedge-godot-gaf --release
```

Place the resulting library (`librocoedge_godot_gaf.so`, `.dylib`, or `rocoedge_godot_gaf.dll`) under `godot/bin/<platform>/` matching `godot/rocoedge_gaf.gdextension` if integrating the GAF engine into your own Godot 4 project.

### 3. Run SWF → GAF Driver Tests & CLI

```bash
python3 -m unittest discover -s crates/roco-swf-bake/tests -p 'test_*.py' -v
```

To convert a local SWF file into GAF 5 + lossless PNG atlases (requires Python 3.11+, Rust, Java, FFDec 26.3.0, and `resvg` 0.48.1 — pinned hashes in `scripts/swf-bake-tools.json`):

```bash
python3 scripts/swf-to-gaf.py \
  --input /path/to/animation.swf \
  --ffdec /path/to/ffdec_26.3.0/ffdec.jar \
  --output ./out/animation \
  --name animation

cargo run --locked -p roco-swf-bake -- verify ./out/animation
```

---

## License

Dual-licensed under either of:

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE))
- MIT License ([LICENSE-MIT](LICENSE-MIT))

at your option.
