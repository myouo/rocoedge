#![allow(dead_code)]

//! Godot 4 GDExtension entry point for RocoEdge's GAF 5 playback,
//! multi-pass composition renderer, and bounded media-upload primitives.

use godot::prelude::*;

pub mod decoded_image;
pub mod gaf;
pub mod gaf_reservation;
pub mod media;

pub use gaf::{gaf_bundle, gaf_player, gaf_preparation, gaf_renderer};
pub use media::{device_tier, media_cache, media_upload, preparation, prepared_image};

struct RocoEdgeGodotGafExtension;

#[gdextension]
unsafe impl ExtensionLibrary for RocoEdgeGodotGafExtension {}
