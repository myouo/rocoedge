# rocoedge-gaf

Engine-agnostic Rust library for decoding **GAF 5** binary animation files, evaluating nested timelines, planning multi-pass offscreen compositions/masks/filters, and driving deterministic frame-based playback.

## Features

- Zero engine dependencies (`serde_json` + `flate2` only).
- Full GAF 5 binary decoding (`GafBinary::read`) and JSON interchange parsing (`GafModel::parse`).
- Nested MovieClip timelines, frame labels, frame actions/milestones, color transforms, masks, filters, and source-blend overlays (`Add`, `Lighten`, `HardLight`, `Multiply`, `Screen`, `Overlay`).
- Engine-independent `GafPlaybackController` with explicit draw-receipt confirmation and milestone delivery.

## Testing

```bash
cargo test -p rocoedge-gaf
```
