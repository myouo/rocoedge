# roco-swf-bake

Bounded, source-led **SWF -> GAF 5** compiler and MaxRects atlas packer.

Produces standard GAF 5 binary configurations (`.gaf.bin`) paired with lossless RGBA PNG atlases and a content-hashed `manifest.json`.

## Capabilities

- Shape 1–4 and exported PNG bitmaps packed into shared RGBA atlases with transparent-edge preservation and deduplicated pixels.
- Nested MovieClips, transforms, color transforms, instance removal/replacement, frame labels, and literal frame events/actions (`stop`, `play`, `gotoAndStop`, `gotoAndPlay`).
- Single-shape masks, color matrices, offline materialization of provably static single-shape filters (blur/glow/drop-shadow), and `source_blends` overlays for `Add` / `Lighten` / `HardLight` / `Multiply` / `Screen` / `Overlay`.
- Explicit rejection of unsupported semantics instead of silent approximation.

## Usage

Use `scripts/swf-to-gaf.py` for end-to-end conversion with FFDec + `resvg`, or invoke the Rust library/CLI directly:

```bash
cargo test -p roco-swf-bake
cargo run -p roco-swf-bake -- verify /path/to/baked-dir
```
