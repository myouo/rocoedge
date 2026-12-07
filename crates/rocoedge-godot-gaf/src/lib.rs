#![allow(dead_code)]

//! Godot 4 GDExtension entry point for RocoEdge's GAF 5 playback,
//! multi-pass composition renderer, and bounded media-upload primitives.

use godot::prelude::*;

pub mod gaf_bundle;
pub mod gaf_player;
pub mod gaf_preparation;
pub mod gaf_renderer;
pub mod gaf_reservation;
pub mod media_cache;
pub mod media_upload;
pub mod preparation;
pub mod prepared_image;

struct RocoEdgeGodotGafExtension;

#[gdextension]
unsafe impl ExtensionLibrary for RocoEdgeGodotGafExtension {}
