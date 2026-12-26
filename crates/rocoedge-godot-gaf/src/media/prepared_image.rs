//! Decoded pixels cross the worker boundary once; GPU objects stay on Godot's thread.
use crate::media::media_cache::MediaLease;
use godot::{
    classes::{image, AtlasTexture, Image, ImageTexture, RefCounted, RenderingServer, Texture2D},
    prelude::*,
};
pub(crate) use crate::decoded_image::{DecodedImage, DecodedPixelFormat};

fn godot_format(format: DecodedPixelFormat) -> image::Format {
    match format {
        DecodedPixelFormat::Rgba8 => image::Format::RGBA8,
        DecodedPixelFormat::BptcRgba => image::Format::BPTC_RGBA,
        DecodedPixelFormat::Astc4x4 => image::Format::ASTC_4x4,
    }
}

/// Compact 1-bit alpha hit mask decoded off the main thread from `RUIT v2`
/// payloads and attached to the uploaded `Texture2D` so hit-testing never
/// triggers a GPU-to-CPU `get_image()` readback or software block decompression.
#[derive(GodotClass)]
#[class(base=RefCounted, no_init)]
pub struct RocoEdgeAlphaMaskData {
    #[base]
    base: Base<RefCounted>,
    width: i32,
    height: i32,
    bits: Vec<u8>,
}

impl RocoEdgeAlphaMaskData {
    pub(crate) fn attach(texture: &mut Gd<Texture2D>, width: i32, height: i32, bits: Vec<u8>) {
        let mask: Gd<Self> = Gd::from_init_fn(|base| Self {
            base,
            width,
            height,
            bits,
        });
        texture.set_meta("rocoedge_prebuilt_alpha_mask", &mask.to_variant());
    }
}

#[godot_api]
impl RocoEdgeAlphaMaskData {
    #[func]
    fn width(&self) -> i32 {
        self.width
    }

    #[func]
    fn height(&self) -> i32 {
        self.height
    }

    #[func]
    fn is_opaque(&self, x: i32, y: i32) -> bool {
        if x < 0 || y < 0 || x >= self.width || y >= self.height {
            return false;
        }
        let bit_index = (y as usize)
            .saturating_mul(self.width as usize)
            .saturating_add(x as usize);
        self.bits
            .get(bit_index >> 3)
            .is_some_and(|byte| (byte & (1u8 << (bit_index & 7))) != 0)
    }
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
/// Returns the uploaded texture along with its actual GPU-resident byte count
/// (which expands ~4× when a block-compressed texture falls back to software
/// decompression on unsupported mobile/desktop GPUs).
pub(crate) fn texture_from_decoded(
    decoded: DecodedImage,
    mut lease: MediaLease,
) -> Option<(Gd<Texture2D>, u64)> {
    let (logical_width, logical_height, storage_width, storage_height, format) = (
        decoded.width,
        decoded.height,
        decoded.storage_width,
        decoded.storage_height,
        decoded.format,
    );
    let mask_bytes = decoded
        .alpha_mask
        .as_ref()
        .map_or(0_u64, |mask| u64::try_from(mask.len()).unwrap_or(0));
    let mut accounted_bytes = u64::try_from(decoded.pixels.len())
        .unwrap_or(0)
        .saturating_add(mask_bytes);
    let alpha_mask = decoded.alpha_mask;
    let pixels = PackedByteArray::from(decoded.pixels.as_slice());
    drop(decoded.pixels);
    let mut texture = Image::create_from_data(
        storage_width,
        storage_height,
        false,
        godot_format(format),
        &pixels,
    )
    .and_then(|mut image| {
        drop(pixels);
        if let Some(feature) = format.required_gpu_feature() {
            if !RenderingServer::singleton().has_os_feature(feature) {
                if image.decompress() != godot::global::Error::OK {
                    return None;
                }
                let fallback_rgba8 = u64::try_from(storage_width)
                    .unwrap_or(0)
                    .saturating_mul(u64::try_from(storage_height).unwrap_or(0))
                    .saturating_mul(4);
                accounted_bytes = u64::try_from(image.get_data_size())
                    .ok()
                    .filter(|&size| size > 0)
                    .unwrap_or(fallback_rgba8)
                    .saturating_add(mask_bytes);
            }
        }
        ImageTexture::create_from_image(&image)
    })
    .map(|uploaded| {
        let base: Gd<Texture2D> = uploaded.upcast();
        if storage_width != logical_width || storage_height != logical_height {
            let mut cropped = AtlasTexture::new_gd();
            cropped.set_atlas(&base);
            cropped.set_region(Rect2::new(
                Vector2::ZERO,
                Vector2::new(logical_width as f32, logical_height as f32),
            ));
            cropped.upcast::<Texture2D>()
        } else {
            base
        }
    });
    if let Some(texture) = &mut texture {
        if lease.byte_size() != accounted_bytes {
            lease.set_bytes(accounted_bytes);
        }
        crate::media::media_cache::RocoEdgeMediaResourceLease::attach(
            texture,
            std::sync::Arc::new(lease),
        );
        if let Some(mask_bits) = alpha_mask {
            RocoEdgeAlphaMaskData::attach(texture, logical_width, logical_height, mask_bits);
        }
    }
    texture.map(|tex| (tex, accounted_bytes))
}

impl RocoEdgePreparedImage {
    pub(crate) fn failed(&self) -> bool {
        matches!(self.state, ImageState::Failed(_))
    }
    /// Bytes this cache entry would actually release if it were evicted now.
    /// A ready texture held by a widget or another consumer keeps its lease.
    pub(crate) fn releasable_bytes(&self) -> u64 {
        let bytes = u64::try_from(self.bytes).unwrap_or(0);
        match &self.state {
            ImageState::Pixels { .. } => bytes,
            ImageState::Ready(texture)
                if texture.is_instance_valid() && texture.get_reference_count() <= 1 =>
            {
                bytes
            }
            _ => 0,
        }
    }
    pub(crate) fn new(prepared: PreparedImage) -> Gd<Self> {
        let total = prepared.image.pixels.len().saturating_add(
            prepared
                .image
                .alpha_mask
                .as_ref()
                .map_or(0, Vec::len),
        );
        let bytes = i64::try_from(total).unwrap_or(i64::MAX);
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
        let uploaded = texture_from_decoded(decoded, lease);
        match uploaded {
            Some((texture, actual_bytes)) => {
                self.bytes = i64::try_from(actual_bytes).unwrap_or(i64::MAX);
                self.state = ImageState::Ready(texture.clone());
                Some(texture)
            }
            None => {
                self.state = ImageState::Failed("无法上传图片纹理".into());
                None
            }
        }
    }
    /// Return a CPU `Image` directly from decoded pixels without uploading an
    /// intermediate raw GPU texture or incurring a GPU-to-CPU readback stall.
    /// Keeps the shared `MediaCache` entry intact for any subsequent consumer.
    #[func]
    fn cpu_image(&self) -> Option<Gd<Image>> {
        match &self.state {
            ImageState::Pixels { decoded, .. } => {
                let pixels = PackedByteArray::from(decoded.pixels.as_slice());
                let mut image = Image::create_from_data(
                    decoded.storage_width,
                    decoded.storage_height,
                    false,
                    godot_format(decoded.format),
                    &pixels,
                )?;
                if decoded.format != DecodedPixelFormat::Rgba8 {
                    if image.decompress() != godot::global::Error::OK {
                        return None;
                    }
                    image.convert(image::Format::RGBA8);
                }
                if decoded.storage_width != decoded.width || decoded.storage_height != decoded.height
                {
                    image.crop(decoded.width, decoded.height);
                }
                Some(image)
            }
            ImageState::Ready(texture) => texture.get_image(),
            ImageState::Failed(_) => None,
        }
    }
}
