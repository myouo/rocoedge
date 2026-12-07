# rocoedge-godot-gaf

Godot 4 GDExtension (`godot` 0.5.5, API 4.7) built on `rocoedge-gaf`.

## Exported Godot Classes

- `RocoEdgeGafPlayer` — `Node2D` playback driver with visibility-gated `_process`, draw-receipt confirmation, hit-flash support, and typed `RocoEdgeGafPlaybackReceipt` / `RocoEdgeGafPlaybackFailure` handles.
- `RocoEdgeGafRenderer` — `Node2D` renderer with bounded dynamic sprite pools, multi-pass offscreen `SubViewport` composition for masks/filters, and source-blend shader support.
- `RocoEdgeGafBundle` — Prepared GAF model + streaming/incremental per-atlas GPU texture upload handle.
- `RocoEdgeGafPreparation` — Bounded metadata-only preparation horizon token.
- `RocoEdgePreparedImage` — Off-thread decoded RGBA8 image wrapper for main-thread texture upload.
- `RocoEdgeMediaUpload` — Frame-budgeted GPU upload admission controller (Required / Interactive / Optional priorities).

## Building

```bash
cargo build -p rocoedge-godot-gaf --release
```
