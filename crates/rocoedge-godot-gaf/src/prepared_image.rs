//! Decoded pixels cross the worker boundary once; GPU objects stay on Godot's thread.
use crate::media_cache::MediaLease;
use godot::{
    classes::{image, Image, ImageTexture, RefCounted, Texture2D},
    prelude::*,
};

pub(crate) struct DecodedImage {
    pub(crate) width: i32,
    pub(crate) height: i32,
    pub(crate) pixels: Vec<u8>,
}

pub(crate) struct PreparedImage {
    pub(crate) image: DecodedImage,
    pub(crate) lease: MediaLease,
    pub(crate) _permit: tokio::sync::OwnedSemaphorePermit,
}

enum ImageState {
    Pixels {
        decoded: DecodedImage,
        lease: MediaLease,
    },
    Ready(Gd<Texture2D>),
    Failed(String),
}

#[derive(GodotClass)]
#[class(base=RefCounted, no_init)]
pub struct RocoEdgePreparedImage {
    #[base]
    base: Base<RefCounted>,
    state: ImageState,
    bytes: i64,
}

/// Upload decoded pixels on the Godot thread and keep their accounting lease on
/// the texture, so bytes stay counted while a widget or the resource cache owns
/// the drawable texture after eviction from the host's lookup cache.
pub(crate) fn texture_from_decoded(
    decoded: DecodedImage,
    lease: MediaLease,
) -> Option<Gd<Texture2D>> {
    let (width, height) = (decoded.width, decoded.height);
    let pixels = PackedByteArray::from(decoded.pixels.as_slice());
    drop(decoded);
    let mut texture = Image::create_from_data(width, height, false, image::Format::RGBA8, &pixels)
        .and_then(|image| {
            drop(pixels);
            ImageTexture::create_from_image(&image)
        })
        .map(Gd::upcast::<Texture2D>);
    if let Some(texture) = &mut texture {
        crate::media_cache::RocoEdgeMediaResourceLease::attach(texture, std::sync::Arc::new(lease));
    }
    texture
}

impl RocoEdgePreparedImage {
    pub(crate) fn failed(&self) -> bool {
        matches!(self.state, ImageState::Failed(_))
    }
    pub(crate) fn new(prepared: PreparedImage) -> Gd<Self> {
        let bytes = i64::try_from(prepared.image.pixels.len()).unwrap_or(i64::MAX);
        Gd::from_init_fn(|base| Self {
            base,
            bytes,
            state: ImageState::Pixels {
                decoded: prepared.image,
                lease: prepared.lease,
            },
        })
    }
}

#[godot_api]
impl RocoEdgePreparedImage {
    #[func]
    fn byte_size(&self) -> i64 {
        self.bytes
    }
    #[func]
    fn texture(&self) -> Option<Gd<Texture2D>> {
        match &self.state {
            ImageState::Ready(texture) => Some(texture.clone()),
            _ => None,
        }
    }
    #[func]
    fn error_message(&self) -> GString {
        match &self.state {
            ImageState::Failed(message) => message.as_str().into(),
            _ => GString::new(),
        }
    }
    #[func]
    fn upload(&mut self) -> Option<Gd<Texture2D>> {
        if !matches!(&self.state, ImageState::Pixels { .. }) {
            return self.texture();
        }
        let previous = std::mem::replace(
            &mut self.state,
            ImageState::Failed("无法上传图片纹理".into()),
        );
        let ImageState::Pixels { decoded, lease } = previous else {
            self.state = previous;
            return self.texture();
        };
        let texture = texture_from_decoded(decoded, lease);
        self.state = match &texture {
            Some(texture) => ImageState::Ready(texture.clone()),
            None => ImageState::Failed("无法上传图片纹理".into()),
        };
        texture
    }
}
