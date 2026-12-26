//! Typed Godot projection of a fully loaded GAF bundle.

use std::{
    cell::RefCell,
    collections::{BTreeMap, VecDeque},
    rc::{Rc, Weak},
};

use godot::classes::{image, Image, ImageTexture, RefCounted, Texture2D};
use godot::prelude::*;
use std::time::{Duration, Instant};
use rocoedge_gaf::GafModel;

pub(crate) const MAX_ATLAS_DIMENSION: u32 = 8_192;
pub(crate) use rocoedge_gaf::texture::MAX_DECODED_ATLAS_BYTES;

/// Resource preparation scopes, independent of combat execution/completion.
#[derive(Clone, Copy, Debug, PartialEq, Eq, GodotConvert, Var, Export)]
#[godot(via = i32)]
pub enum RocoEdgeGafPetPreparation {
    Combat = 0,
    Opening = 1,
    Switch = 2,
    Idle = 3,
}

pub(crate) struct DecodedGafAtlas {
    pub id: u32,
    pub width: u32,
    pub height: u32,
    pub pixels: GafAtlasPixels,
    /// Precomputed on the background decode/load worker so the main thread
    /// never runs CRC32/FNV64 over multi-megabyte RGBA buffers during delivery
    /// or streaming atlas consumption.
    pub fingerprint: AtlasTextureFingerprint,
}

impl DecodedGafAtlas {
    pub(crate) fn new(id: u32, width: u32, height: u32, pixels: GafAtlasPixels) -> Self {
        let fingerprint = AtlasTextureFingerprint::compute(width, height, &pixels);
        Self {
            id,
            width,
            height,
            pixels,
            fingerprint,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) struct AtlasTextureFingerprint {
    pub width: u32,
    pub height: u32,
    pub format_tag: u8,
    pub byte_len: u64,
    pub pixel_crc32: u32,
    pub pixel_fnv64: u64,
}

impl AtlasTextureFingerprint {
    pub(crate) fn compute(width: u32, height: u32, pixels: &GafAtlasPixels) -> Self {
        let bytes = pixels.bytes();
        let format_tag = match pixels {
            GafAtlasPixels::Rgba8(_) => 1,
            GafAtlasPixels::Rgba4444(_) => 2,
            GafAtlasPixels::BptcRgba(_) => 3,
        };
        let pixel_crc32 = crc32fast::hash(bytes);
        // Combine hardware-accelerated CRC32 with sampled FNV-1a across head,
        // tail, and strided samples for a fast 96-bit content fingerprint.
        let mut fnv = 0xcbf2_9ce4_8422_2325_u64;
        for &b in bytes.iter().take(64) {
            fnv ^= u64::from(b);
            fnv = fnv.wrapping_mul(0x0000_0100_0000_01b3);
        }
        let step = (bytes.len() / 512).max(1);
        for &b in bytes.iter().step_by(step) {
            fnv ^= u64::from(b);
            fnv = fnv.wrapping_mul(0x0000_0100_0000_01b3);
        }
        for &b in bytes.iter().rev().take(64) {
            fnv ^= u64::from(b);
            fnv = fnv.wrapping_mul(0x0000_0100_0000_01b3);
        }
        Self {
            width,
            height,
            format_tag,
            byte_len: bytes.len() as u64,
            pixel_crc32,
            pixel_fnv64: fnv,
        }
    }
}

/// Main-thread non-owning index of uploaded GAF textures keyed by content
/// fingerprint. Stores Godot `InstanceId`s only, so cache eviction and
/// `MediaLease` byte accounting are never altered by this lookup. Owned by
/// `MediaCache` via `Rc<RefCell<_>>` and referenced weakly by `RocoEdgeGafBundle`
/// so streaming multi-atlas slices can also reuse already-uploaded GPU textures.
#[derive(Default)]
pub(crate) struct SharedGafTextureIndex {
    entries: BTreeMap<AtlasTextureFingerprint, InstanceId>,
    streaming_reuses: u64,
    gpu_upload_count: u64,
    gpu_upload_max_ms: f64,
}

impl SharedGafTextureIndex {
    pub(crate) fn register(
        &mut self,
        fingerprint: AtlasTextureFingerprint,
        texture: &Gd<Texture2D>,
    ) -> Option<InstanceId> {
        if !texture.is_instance_valid() {
            return None;
        }
        let instance_id = texture.instance_id();
        self.entries.insert(fingerprint, instance_id);
        Some(instance_id)
    }

    pub(crate) fn find_ready(
        &mut self,
        fingerprint: &AtlasTextureFingerprint,
    ) -> Option<Gd<Texture2D>> {
        let id = *self.entries.get(fingerprint)?;
        match Gd::<Texture2D>::try_from_instance_id(id) {
            Ok(texture) if texture.is_instance_valid() => Some(texture),
            _ => {
                self.entries.remove(fingerprint);
                None
            }
        }
    }

    pub(crate) fn unregister(
        &mut self,
        fingerprint: &AtlasTextureFingerprint,
        instance_id: InstanceId,
    ) {
        if self.entries.get(fingerprint).copied() == Some(instance_id) {
            self.entries.remove(fingerprint);
        }
    }

    pub(crate) fn record_streaming_reuse(&mut self) {
        self.streaming_reuses = self.streaming_reuses.saturating_add(1);
    }

    pub(crate) fn streaming_reuses(&self) -> u64 {
        self.streaming_reuses
    }

    pub(crate) fn take_streaming_reuses(&mut self) -> u64 {
        std::mem::take(&mut self.streaming_reuses)
    }

    /// Record one main-thread `upload_atlas()` call (`ImageTexture::create_from_image`)
    /// per decoded atlas (unit: atlas, distinct from per-bundle delivery counts and
    /// excluding zero-upload shared-texture reuses). Measures main-thread Godot
    /// texture creation/submission time rather than asynchronous GPU completion.
    pub(crate) fn record_gpu_upload(&mut self, elapsed: Duration) {
        self.gpu_upload_count = self.gpu_upload_count.saturating_add(1);
        let ms = elapsed.as_secs_f64() * 1000.0;
        if ms.is_finite() && ms > self.gpu_upload_max_ms {
            self.gpu_upload_max_ms = ms;
        }
    }

    pub(crate) fn gpu_upload_stats(&self) -> (u64, f64) {
        (self.gpu_upload_count, self.gpu_upload_max_ms)
    }

    pub(crate) fn clear(&mut self) {
        self.entries.clear();
    }

    #[cfg(test)]
    pub(crate) fn len(&self) -> usize {
        self.entries.len()
    }
}

pub(crate) struct StreamingAtlasSource {
    pub rx: tokio::sync::mpsc::Receiver<Result<DecodedGafAtlas, String>>,
    pub remaining: usize,
    pub cancelled: std::sync::Arc<std::sync::atomic::AtomicBool>,
    pub abort: tokio::task::AbortHandle,
}

impl Drop for StreamingAtlasSource {
    fn drop(&mut self) {
        // Only abort an incomplete stream; once all slices have been received
        // (`remaining == 0`), let the tracked worker finish its final derived-
        // cache flush while host shutdown/cancellation retains its own handle.
        if self.remaining > 0 {
            self.cancelled
                .store(true, std::sync::atomic::Ordering::Release);
            self.abort.abort();
        }
    }
}

pub(crate) enum GafAtlasPixels {
    Rgba8(Vec<u8>),
    Rgba4444(Vec<u8>),
    BptcRgba(Vec<u8>),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum GafBundleAssetRole {
    Model,
    Atlas { atlas_id: u32 },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct GafBundleAssetIdentity {
    pub role: GafBundleAssetRole,
    pub key: GafBundleAssetKey,
    pub correction: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum GafBundleSourcePath {
    Remote(String),
    LocalPack {
        pack_id: String,
        pack_version: String,
        path: String,
    },
}

impl GafBundleSourcePath {
    pub fn display(&self) -> String {
        match self {
            Self::Remote(path) => path.clone(),
            Self::LocalPack {
                pack_id,
                pack_version,
                path,
            } => format!("pack:{pack_id}@{pack_version}/{path}"),
        }
    }

    pub fn remote(&self) -> Option<&str> {
        match self {
            Self::Remote(path) => Some(path.as_str()),
            Self::LocalPack { .. } => None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GafBundleContentSha256(pub String);

impl GafBundleContentSha256 {
    pub fn as_str(&self) -> &str {
        self.0.as_str()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum GafBundleAssetKey {
    ContentRevision {
        path: String,
        sha256: String,
    },
    VerifiedOverride {
        path: String,
        sha256: String,
        source_sha256: String,
        revision: &'static str,
    },
    LocalPack {
        pack_id: String,
        pack_version: String,
        path: String,
        sha256: String,
        pack_revision: u64,
    },
}

impl GafBundleAssetKey {
    pub fn source(&self) -> Result<(GafBundleSourcePath, GafBundleContentSha256), String> {
        match self {
            Self::ContentRevision { path, sha256 }
            | Self::VerifiedOverride { path, sha256, .. } => Ok((
                GafBundleSourcePath::Remote(path.clone()),
                GafBundleContentSha256(sha256.clone()),
            )),
            Self::LocalPack {
                pack_id,
                pack_version,
                path,
                sha256,
                ..
            } => Ok((
                GafBundleSourcePath::LocalPack {
                    pack_id: pack_id.clone(),
                    pack_version: pack_version.clone(),
                    path: path.clone(),
                },
                GafBundleContentSha256(sha256.clone()),
            )),
        }
    }

    pub fn cache_key(&self) -> String {
        match self {
            Self::ContentRevision { path, sha256 } => {
                format!(
                    "rocoedge-gaf-revision-v1|{}:{path}|{}:{sha256}",
                    path.len(),
                    sha256.len()
                )
            }
            Self::VerifiedOverride {
                path,
                sha256,
                source_sha256,
                revision,
            } => {
                let mut key = String::from("rocoedge-verified-override-v1");
                for value in [
                    path.as_str(),
                    sha256.as_str(),
                    source_sha256.as_str(),
                    revision,
                ] {
                    key.push_str(&format!("|{}:{value}", value.len()));
                }
                key
            }
            Self::LocalPack {
                pack_id,
                pack_version,
                path,
                sha256,
                pack_revision,
            } => {
                let mut key = String::from("rocoedge-local-pack-v1");
                let rev = pack_revision.to_string();
                for value in [
                    pack_id.as_str(),
                    pack_version.as_str(),
                    path.as_str(),
                    sha256.as_str(),
                    rev.as_str(),
                ] {
                    key.push_str(&format!("|{}:{value}", value.len()));
                }
                key
            }
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct GafBundleContentIdentity {
    pub projection: String,
    pub assets: Vec<GafBundleAssetIdentity>,
    pub source_model_path: GafBundleSourcePath,
    pub source_model_sha256: GafBundleContentSha256,
    pub source_atlas_sha256s: Vec<(u32, GafBundleContentSha256)>,
    /// Length-prefixed typed keys plus projection; this is a cache identity,
    /// not a digest or an official source revision.
    pub cache_key: String,
}

impl GafAtlasPixels {
    pub(crate) fn bytes(&self) -> &[u8] {
        match self {
            Self::Rgba8(bytes) | Self::Rgba4444(bytes) | Self::BptcRgba(bytes) => bytes,
        }
    }
    fn format(&self) -> image::Format {
        match self {
            Self::Rgba8(_) => image::Format::RGBA8,
            Self::Rgba4444(_) => image::Format::RGBA4444,
            Self::BptcRgba(_) => image::Format::BPTC_RGBA,
        }
    }
}

pub(crate) struct PreparedGafBundle {
    pub dedicated_idle: bool,
    /// Authored from an official preview idle SWF. It uses the ordinary
    /// `Spirit`/`IDLE` linkage, but the preview presentation places it on the
    /// dedicated-idle slot because its coordinates are source-preview based.
    pub preview_idle: bool,
    pub model_path: String,
    pub content_identity: GafBundleContentIdentity,
    pub valid_until: Instant,
    pub model: GafModel,
    pub model_bytes: std::sync::Arc<[u8]>,
    pub model_memory_bytes: u64,
    pub atlases: Vec<DecodedGafAtlas>,
    pub streaming: Option<StreamingAtlasSource>,
    pub total_atlas_count: usize,
    pub total_pixel_count: u64,
    pub total_texture_bytes: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, GodotConvert, Var, Export)]
#[godot(via = i32)]
pub enum RocoEdgeGafUploadStatus {
    Pending = 0,
    Ready = 1,
    Failed = 2,
}

impl PreparedGafBundle {
    pub(crate) fn byte_size(&self) -> u64 {
        let tex_bytes = if self.total_texture_bytes > 0 {
            self.total_texture_bytes
        } else {
            self.atlases.iter().fold(0_u64, |bytes, atlas| {
                bytes.saturating_add(atlas.pixels.bytes().len() as u64)
            })
        };
        self.model_memory_bytes.saturating_add(tex_bytes)
    }
}

#[derive(Clone, Debug)]
pub(crate) struct GafTextureUploadError {
    atlas_id: Option<u32>,
    operation: String,
}

impl std::fmt::Display for GafTextureUploadError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self.atlas_id {
            Some(id) => write!(f, "GAF atlas {id}: {}", self.operation),
            None => write!(f, "GAF texture preparation: {}", self.operation),
        }
    }
}

enum PendingAtlas {
    Decoded {
        atlas: DecodedGafAtlas,
        fingerprint: AtlasTextureFingerprint,
    },
    Reused {
        id: u32,
        texture: Gd<Texture2D>,
        fingerprint: AtlasTextureFingerprint,
        /// Bytes still charged to the receiving bundle's lease that must be
        /// released when this reused entry is consumed (`0` if already released).
        release_bytes: u64,
    },
}

// The bundle owns both the pending decoded pixels and the uploaded textures.
// Dropping it cancels any remaining streaming decode task immediately.
enum TextureUpload {
    Pending {
        atlases: VecDeque<PendingAtlas>,
        stream: Option<StreamingAtlasSource>,
        textures: BTreeMap<u32, Gd<Texture2D>>,
        fingerprints: BTreeMap<u32, AtlasTextureFingerprint>,
    },
    Ready {
        textures: BTreeMap<u32, Gd<Texture2D>>,
        fingerprints: BTreeMap<u32, AtlasTextureFingerprint>,
    },
    Failed(GafTextureUploadError),
}

fn pending_from_streamed_atlas(
    atlas: DecodedGafAtlas,
    shared_textures: &Weak<RefCell<SharedGafTextureIndex>>,
) -> PendingAtlas {
    let fingerprint = atlas.fingerprint;
    if let Some(index) = shared_textures.upgrade() {
        if let Ok(mut guard) = index.try_borrow_mut() {
            if let Some(texture) = guard.find_ready(&fingerprint) {
                let id = atlas.id;
                let release_bytes = atlas.pixels.bytes().len() as u64;
                drop(atlas);
                guard.record_streaming_reuse();
                return PendingAtlas::Reused {
                    id,
                    texture,
                    fingerprint,
                    release_bytes,
                };
            }
        }
    }
    PendingAtlas::Decoded { atlas, fingerprint }
}

impl TextureUpload {
    /// Poll non-blocking streaming slices. Returns `true` when the upload state
    /// transitioned into `TextureUpload::Failed` and dropped pending pixel data.
    fn poll_stream_nonblocking(
        &mut self,
        shared_textures: &Weak<RefCell<SharedGafTextureIndex>>,
    ) -> bool {
        let TextureUpload::Pending {
            atlases, stream, ..
        } = self
        else {
            return false;
        };
        let mut failed_msg = None;
        let mut clear_stream = false;
        if let Some(src) = stream.as_mut() {
            while src.remaining > 0 {
                match src.rx.try_recv() {
                    Ok(Ok(atlas)) => {
                        atlases.push_back(pending_from_streamed_atlas(atlas, shared_textures));
                        src.remaining = src.remaining.saturating_sub(1);
                    }
                    Ok(Err(message)) => {
                        failed_msg = Some(message);
                        break;
                    }
                    Err(tokio::sync::mpsc::error::TryRecvError::Empty) => break,
                    Err(tokio::sync::mpsc::error::TryRecvError::Disconnected) => {
                        failed_msg = Some("streaming atlas decoder disconnected".to_string());
                        break;
                    }
                }
            }
            if src.remaining == 0 {
                clear_stream = true;
            }
        }
        if let Some(message) = failed_msg {
            *self = TextureUpload::Failed(GafTextureUploadError {
                atlas_id: None,
                operation: message,
            });
            return true;
        }
        if clear_stream {
            if let TextureUpload::Pending { stream, .. } = self {
                *stream = None;
            }
        }
        false
    }
}

fn upload_atlas(
    atlas: DecodedGafAtlas,
    mut lease: crate::media::media_cache::MediaLease,
) -> Result<(u32, Gd<Texture2D>), GafTextureUploadError> {
    let atlas_id = atlas.id;
    let failure = |operation: &str| GafTextureUploadError {
        atlas_id: Some(atlas_id),
        operation: operation.to_owned(),
    };
    let width_u32 = atlas.width;
    let height_u32 = atlas.height;
    let width = i32::try_from(width_u32).map_err(|_| failure("width exceeds Godot's range"))?;
    let height = i32::try_from(height_u32).map_err(|_| failure("height exceeds Godot's range"))?;
    let format = atlas.pixels.format();
    let pixels = PackedByteArray::from(atlas.pixels.bytes());
    // Drop the Rust Vec<u8> immediately after copying into PackedByteArray so
    // the CPU buffer and GPU Image/ImageTexture don't coexist at peak memory.
    drop(atlas);
    let mut image = Image::create_from_data(width, height, false, format, &pixels)
        .ok_or_else(|| failure("cannot create image"))?;
    drop(pixels);
    if matches!(format, image::Format::BPTC_RGBA)
        && !godot::classes::RenderingServer::singleton().has_os_feature("bptc")
    {
        if image.decompress() != godot::global::Error::OK {
            return Err(failure("cannot decompress BC7 on unsupported GPU"));
        }
        let fallback_rgba8 = u64::from(width_u32)
            .saturating_mul(u64::from(height_u32))
            .saturating_mul(4);
        let decompressed_bytes = u64::try_from(image.get_data_size())
            .ok()
            .filter(|&size| size > 0)
            .unwrap_or(fallback_rgba8);
        if lease.byte_size() != decompressed_bytes {
            lease.set_bytes(decompressed_bytes);
        }
    }
    let mut texture = ImageTexture::create_from_image(&image)
        .map(Gd::upcast)
        .ok_or_else(|| failure("cannot create texture"))?;
    crate::media::media_cache::RocoEdgeMediaResourceLease::attach(
        &mut texture,
        std::sync::Arc::new(lease),
    );
    Ok((atlas_id, texture))
}

#[derive(GodotClass)]
#[class(base=RefCounted, no_init)]
pub struct RocoEdgeGafBundle {
    #[base]
    base: Base<RefCounted>,
    model_path: String,
    source_model_path: String,
    source_model_sha256: String,
    source_atlas_sha256s: Vec<String>,
    dedicated_idle: bool,
    preview_idle: bool,
    model: Rc<GafModel>,
    model_bytes: std::sync::Arc<[u8]>,
    model_memory_bytes: u64,
    content_identity: GafBundleContentIdentity,
    valid_until: Instant,
    atlas_count: usize,
    pixel_count: u64,
    texture_byte_size: u64,
    upload: RefCell<TextureUpload>,
    shared_textures: Weak<RefCell<SharedGafTextureIndex>>,
    registered_shared_textures: RefCell<Vec<(AtlasTextureFingerprint, InstanceId)>>,
    lease: RefCell<crate::media::media_cache::MediaLease>,
}

impl Drop for RocoEdgeGafBundle {
    fn drop(&mut self) {
        if let Some(index) = self.shared_textures.upgrade() {
            if let Ok(mut guard) = index.try_borrow_mut() {
                for (fingerprint, instance_id) in
                    self.registered_shared_textures.get_mut().drain(..)
                {
                    guard.unregister(&fingerprint, instance_id);
                }
            }
        }
    }
}

impl RocoEdgeGafBundle {
    pub(crate) fn from_prepared_with_shared<F>(
        prepared: PreparedGafBundle,
        mut lease: crate::media::media_cache::MediaLease,
        shared_textures: Weak<RefCell<SharedGafTextureIndex>>,
        mut find_shared_texture: F,
    ) -> Gd<Self>
    where
        F: FnMut(&AtlasTextureFingerprint) -> Option<Gd<Texture2D>>,
    {
        let atlas_count = if prepared.total_atlas_count > 0 {
            prepared.total_atlas_count
        } else {
            prepared.atlases.len()
        };
        let texture_byte_size = if prepared.total_texture_bytes > 0 {
            prepared.total_texture_bytes
        } else {
            prepared
                .atlases
                .iter()
                .map(|atlas| atlas.pixels.bytes().len() as u64)
                .sum()
        };
        let pixel_count = if prepared.total_pixel_count > 0 {
            prepared.total_pixel_count
        } else {
            prepared.atlases.iter().fold(0_u64, |total, atlas| {
                total.saturating_add(u64::from(atlas.width) * u64::from(atlas.height))
            })
        };
        let source_model_path = prepared.content_identity.source_model_path.display();
        let source_model_sha256 = prepared
            .content_identity
            .source_model_sha256
            .as_str()
            .to_owned();
        let source_atlas_sha256s = prepared
            .content_identity
            .source_atlas_sha256s
            .iter()
            .map(|(_, sha256)| sha256.as_str().to_owned())
            .collect();
        let mut pending_atlases = VecDeque::with_capacity(prepared.atlases.len());
        for atlas in prepared.atlases {
            let fingerprint = atlas.fingerprint;
            if let Some(texture) = find_shared_texture(&fingerprint) {
                let id = atlas.id;
                let byte_size = atlas.pixels.bytes().len() as u64;
                drop(atlas);
                // The shared texture already carries its own per-atlas MediaLease;
                // release its bytes from this bundle to prevent double-counting.
                lease.release_bytes(byte_size);
                pending_atlases.push_back(PendingAtlas::Reused {
                    id,
                    texture,
                    fingerprint,
                    release_bytes: 0,
                });
            } else {
                pending_atlases.push_back(PendingAtlas::Decoded { atlas, fingerprint });
            }
        }
        Gd::from_init_fn(|base| Self {
            base,
            lease: RefCell::new(lease),
            model_path: prepared.model_path,
            source_model_path,
            source_model_sha256,
            source_atlas_sha256s,
            dedicated_idle: prepared.dedicated_idle,
            preview_idle: prepared.preview_idle,
            model: Rc::new(prepared.model),
            model_bytes: prepared.model_bytes,
            model_memory_bytes: prepared.model_memory_bytes,
            content_identity: prepared.content_identity,
            valid_until: prepared.valid_until,
            atlas_count,
            pixel_count,
            texture_byte_size,
            upload: RefCell::new(TextureUpload::Pending {
                atlases: pending_atlases,
                stream: prepared.streaming,
                textures: BTreeMap::new(),
                fingerprints: BTreeMap::new(),
            }),
            shared_textures,
            registered_shared_textures: RefCell::new(Vec::new()),
        })
    }

    pub(crate) fn find_ready_texture(
        &self,
        fingerprint: &AtlasTextureFingerprint,
    ) -> Option<Gd<Texture2D>> {
        let state = self.upload.borrow();
        let (textures, fingerprints) = match &*state {
            TextureUpload::Ready {
                textures,
                fingerprints,
            } => (textures, fingerprints),
            TextureUpload::Pending {
                textures,
                fingerprints,
                ..
            } => (textures, fingerprints),
            TextureUpload::Failed(_) => return None,
        };
        for (&id, fp) in fingerprints {
            if fp == fingerprint {
                if let Some(tex) = textures.get(&id) {
                    if tex.is_instance_valid() {
                        return Some(tex.clone());
                    }
                }
            }
        }
        None
    }

    pub(crate) fn model(&self) -> Rc<GafModel> {
        Rc::clone(&self.model)
    }

    pub(crate) fn model_path_text(&self) -> &str {
        &self.model_path
    }

    pub(crate) fn content_identity(&self) -> &GafBundleContentIdentity {
        &self.content_identity
    }

    pub(crate) fn valid_until(&self) -> Instant {
        self.valid_until
    }

    pub(crate) fn cache_is_fresh(&self) -> bool {
        Instant::now() < self.valid_until
    }

    pub(crate) fn is_usable(&self) -> bool {
        !matches!(&*self.upload.borrow(), TextureUpload::Failed(_))
    }

    pub(crate) fn can_revalidate(&self) -> bool {
        self.content_identity.source_model_path.remote().is_some() && self.is_usable()
    }

    #[cfg(debug_assertions)]
    pub(crate) fn expire_for_fixture(&mut self) {
        self.valid_until = Instant::now();
    }

    pub(crate) fn revalidated_until(&mut self, valid_until: Instant) {
        if valid_until > self.valid_until {
            self.valid_until = valid_until;
        }
    }

    pub(crate) fn textures_map_for_player(
        &self,
    ) -> Result<BTreeMap<u32, Gd<Texture2D>>, GafTextureUploadError> {
        match &*self.upload.borrow() {
            TextureUpload::Ready { textures, .. } => Ok(textures.clone()),
            TextureUpload::Failed(error) => Err(error.clone()),
            TextureUpload::Pending { .. } => Err(GafTextureUploadError {
                atlas_id: None,
                operation: "textures must be prepared before player initialization".to_owned(),
            }),
        }
    }

    pub(crate) fn textures_for_player(&self) -> Result<VarDictionary, GafTextureUploadError> {
        let map = self.textures_map_for_player()?;
        let mut dict = VarDictionary::new();
        for (id, texture) in map {
            let _ = dict.insert(i64::from(id), &texture.to_variant());
        }
        Ok(dict)
    }
}

#[godot_api]
impl RocoEdgeGafBundle {
    #[func]
    pub(crate) fn is_dedicated_idle(&self) -> bool {
        self.dedicated_idle
    }
    #[func]
    pub(crate) fn is_preview_idle(&self) -> bool {
        self.preview_idle
    }
    #[func]
    fn model_path(&self) -> GString {
        GString::from(self.model_path.as_str())
    }

    #[func]
    fn source_model_path(&self) -> GString {
        GString::from(self.source_model_path.as_str())
    }

    #[func]
    fn is_local_override(&self) -> bool {
        self.content_identity
            .assets
            .iter()
            .any(|asset| matches!(asset.key, GafBundleAssetKey::VerifiedOverride { .. }))
    }

    #[func]
    fn source_model_sha256(&self) -> GString {
        GString::from(self.source_model_sha256.as_str())
    }

    #[func]
    fn source_atlas_sha256s(&self) -> PackedStringArray {
        PackedStringArray::from_iter(self.source_atlas_sha256s.iter().map(GString::from))
    }

    #[func]
    fn model_bytes(&self) -> PackedByteArray {
        PackedByteArray::from(self.model_bytes.as_ref())
    }

    #[func]
    fn model_byte_size(&self) -> i64 {
        i64::try_from(self.model_memory_bytes).unwrap_or(i64::MAX)
    }

    #[func]
    fn atlas_count(&self) -> i64 {
        i64::try_from(self.atlas_count).unwrap_or(i64::MAX)
    }

    #[func]
    fn pixel_count(&self) -> i64 {
        i64::try_from(self.pixel_count).unwrap_or(i64::MAX)
    }

    #[func]
    fn texture_byte_size(&self) -> i64 {
        i64::try_from(self.texture_byte_size).unwrap_or(i64::MAX)
    }

    #[constant]
    const PET_COMBAT: i32 = RocoEdgeGafPetPreparation::Combat as i32;
    #[constant]
    const PET_OPENING: i32 = RocoEdgeGafPetPreparation::Opening as i32;
    #[constant]
    const PET_SWITCH: i32 = RocoEdgeGafPetPreparation::Switch as i32;
    #[constant]
    const PET_IDLE: i32 = RocoEdgeGafPetPreparation::Idle as i32;

    /// Inspect the next indivisible upload before spending the shared frame budget.
    /// Returns `-1` while a streaming multi-atlas bundle is still decoding the next
    /// slice off-thread so `MediaUpload.admit()` yields cleanly without blocking.
    #[func]
    fn next_atlas_byte_size(&self) -> i64 {
        let mut state = self.upload.borrow_mut();
        if state.poll_stream_nonblocking(&self.shared_textures) {
            self.lease.borrow_mut().set_bytes(self.model_memory_bytes);
        }
        match &*state {
            TextureUpload::Pending {
                atlases, stream, ..
            } => match atlases.front() {
                Some(PendingAtlas::Decoded { atlas, .. }) => {
                    i64::try_from(atlas.pixels.bytes().len()).unwrap_or(i64::MAX)
                }
                Some(PendingAtlas::Reused { .. }) => 0,
                None if stream.is_some() => -1,
                None => 0,
            },
            _ => 0,
        }
    }

    #[constant]
    const TEXTURES_PENDING: i32 = RocoEdgeGafUploadStatus::Pending as i32;
    #[constant]
    const TEXTURES_READY: i32 = RocoEdgeGafUploadStatus::Ready as i32;
    #[constant]
    const TEXTURES_FAILED: i32 = RocoEdgeGafUploadStatus::Failed as i32;

    #[func]
    fn texture_upload_status(&self) -> RocoEdgeGafUploadStatus {
        let mut state = self.upload.borrow_mut();
        if state.poll_stream_nonblocking(&self.shared_textures) {
            self.lease.borrow_mut().set_bytes(self.model_memory_bytes);
        }
        match &*state {
            TextureUpload::Ready { .. } => RocoEdgeGafUploadStatus::Ready,
            TextureUpload::Failed(_) => RocoEdgeGafUploadStatus::Failed,
            TextureUpload::Pending { .. } => RocoEdgeGafUploadStatus::Pending,
        }
    }

    /// Perform one unit of main-thread upload work. A caller spending a frame budget
    /// uploads several atlases per call loop and yields when the budget is spent;
    /// an effect never uploads an entire bundle at the moment a skill hits or a
    /// property stage changes.
    #[func]
    fn upload_next_atlas(&self) -> RocoEdgeGafUploadStatus {
        let mut state = self.upload.borrow_mut();
        if state.poll_stream_nonblocking(&self.shared_textures) {
            self.lease.borrow_mut().set_bytes(self.model_memory_bytes);
        }
        match &mut *state {
            TextureUpload::Ready { .. } => return RocoEdgeGafUploadStatus::Ready,
            TextureUpload::Failed(_) => return RocoEdgeGafUploadStatus::Failed,
            TextureUpload::Pending {
                atlases,
                stream,
                textures,
                fingerprints,
            } => {
                // If a direct caller bypassed `next_atlas_byte_size()` while a
                // streaming worker is still decoding the next slice, wait for
                // exactly one slice so upload_calls stays bounded by atlas_count.
                if atlases.is_empty() {
                    if let Some(src) = stream.as_mut() {
                        if src.remaining > 0 {
                            match src.rx.blocking_recv() {
                                Some(Ok(atlas)) => {
                                    atlases.push_back(pending_from_streamed_atlas(
                                        atlas,
                                        &self.shared_textures,
                                    ));
                                    src.remaining = src.remaining.saturating_sub(1);
                                    if src.remaining == 0 {
                                        *stream = None;
                                    }
                                }
                                Some(Err(message)) => {
                                    *state = TextureUpload::Failed(GafTextureUploadError {
                                        atlas_id: None,
                                        operation: message,
                                    });
                                    self.lease.borrow_mut().set_bytes(self.model_memory_bytes);
                                    return RocoEdgeGafUploadStatus::Failed;
                                }
                                None => {
                                    *state = TextureUpload::Failed(GafTextureUploadError {
                                        atlas_id: None,
                                        operation: "streaming atlas decoder disconnected"
                                            .to_owned(),
                                    });
                                    self.lease.borrow_mut().set_bytes(self.model_memory_bytes);
                                    return RocoEdgeGafUploadStatus::Failed;
                                }
                            }
                        } else {
                            *stream = None;
                        }
                    }
                }
                // One atlas is the GPU upload's indivisible unit.
                if let Some(pending) = atlases.pop_front() {
                    match pending {
                        PendingAtlas::Reused {
                            id,
                            texture,
                            fingerprint,
                            release_bytes,
                        } => {
                            if release_bytes > 0 {
                                self.lease.borrow_mut().release_bytes(release_bytes);
                            }
                            textures.insert(id, texture);
                            fingerprints.insert(id, fingerprint);
                        }
                        PendingAtlas::Decoded { atlas, fingerprint } => {
                            let atlas_bytes = atlas.pixels.bytes().len() as u64;
                            let texture_lease = self.lease.borrow_mut().split_off(atlas_bytes);
                            let upload_start = Instant::now();
                            let upload_result = upload_atlas(atlas, texture_lease);
                            let upload_elapsed = upload_start.elapsed();
                            match upload_result {
                                Ok((atlas_id, texture)) => {
                                    if let Some(index) = self.shared_textures.upgrade() {
                                        if let Ok(mut guard) = index.try_borrow_mut() {
                                            guard.record_gpu_upload(upload_elapsed);
                                            if let Some(instance_id) =
                                                guard.register(fingerprint, &texture)
                                            {
                                                self.registered_shared_textures
                                                    .borrow_mut()
                                                    .push((fingerprint, instance_id));
                                            }
                                        }
                                    }
                                    textures.insert(atlas_id, texture);
                                    fingerprints.insert(atlas_id, fingerprint);
                                }
                                Err(error) => {
                                    *state = TextureUpload::Failed(error);
                                    self.lease.borrow_mut().set_bytes(self.model_memory_bytes);
                                    return RocoEdgeGafUploadStatus::Failed;
                                }
                            }
                        }
                    }
                }
                if !atlases.is_empty() || stream.is_some() {
                    return RocoEdgeGafUploadStatus::Pending;
                }
                let ready_textures = std::mem::take(textures);
                let ready_fingerprints = std::mem::take(fingerprints);
                *state = TextureUpload::Ready {
                    textures: ready_textures,
                    fingerprints: ready_fingerprints,
                };
            }
        }
        RocoEdgeGafUploadStatus::Ready
    }

    #[func]
    fn texture_upload_error(&self) -> GString {
        match &*self.upload.borrow() {
            TextureUpload::Failed(error) => GString::from(error.to_string().as_str()),
            _ => GString::new(),
        }
    }

    #[cfg(debug_assertions)]
    #[func]
    fn fixture_fail_texture_upload(&self, message: GString) {
        *self.upload.borrow_mut() = TextureUpload::Failed(GafTextureUploadError {
            atlas_id: None,
            operation: message.to_string(),
        });
        self.lease.borrow_mut().set_bytes(self.model_memory_bytes);
    }

    /// Bytes this bundle would actually release if its cache entry were evicted
    /// now. The bundle lease covers the model and not-yet-uploaded atlases;
    /// uploaded textures carry split-off leases and only count when this bundle
    /// is their last strong holder. A texture shared with a widget or another
    /// bundle keeps its lease and is conservatively excluded.
    pub(crate) fn releasable_bytes(&self) -> u64 {
        let mut bytes = self
            .lease
            .try_borrow()
            .map(|lease| lease.byte_size())
            .unwrap_or(0);
        let Ok(upload) = self.upload.try_borrow() else {
            return bytes;
        };
        let mut add_exclusive = |texture: &Gd<Texture2D>| {
            if texture.is_instance_valid() && texture.get_reference_count() <= 1 {
                bytes = bytes.saturating_add(
                    crate::media::media_cache::RocoEdgeMediaResourceLease::attached_bytes(texture),
                );
            }
        };
        match &*upload {
            TextureUpload::Pending {
                atlases, textures, ..
            } => {
                for texture in textures.values() {
                    add_exclusive(texture);
                }
                for atlas in atlases {
                    if let PendingAtlas::Reused { texture, .. } = atlas {
                        add_exclusive(texture);
                    }
                }
            }
            TextureUpload::Ready { textures, .. } => {
                for texture in textures.values() {
                    add_exclusive(texture);
                }
            }
            TextureUpload::Failed(_) => {}
        }
        bytes
    }

    /// Read-only compatibility accessor. Preparation has an explicit owner;
    /// this method never performs GPU work as a side effect of initialization.
    #[func]
    fn textures(&self) -> VarDictionary {
        match self.textures_for_player() {
            Ok(textures) => textures,
            Err(error) => {
                godot_error!("rocoedge: {error}");
                VarDictionary::new()
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decoded_gaf_atlas_precomputes_content_fingerprint_at_construction() {
        let pixels_a = vec![17_u8; 64 * 64 * 4];
        let pixels_b = pixels_a.clone();
        let mut pixels_c = pixels_a.clone();
        pixels_c[4096] ^= 0x55;

        let atlas_a = DecodedGafAtlas::new(1, 64, 64, GafAtlasPixels::Rgba8(pixels_a));
        let atlas_b = DecodedGafAtlas::new(9, 64, 64, GafAtlasPixels::Rgba8(pixels_b));
        let atlas_c = DecodedGafAtlas::new(1, 64, 64, GafAtlasPixels::Rgba8(pixels_c));
        let atlas_4444 = DecodedGafAtlas::new(
            1,
            64,
            64,
            GafAtlasPixels::Rgba4444(vec![17_u8; 64 * 64 * 2]),
        );

        assert_eq!(
            atlas_a.fingerprint,
            AtlasTextureFingerprint::compute(64, 64, &atlas_a.pixels)
        );
        assert_eq!(
            atlas_a.fingerprint, atlas_b.fingerprint,
            "identical pixel content across different atlas IDs must share one fingerprint"
        );
        assert_ne!(atlas_a.fingerprint, atlas_c.fingerprint);
        assert_ne!(atlas_a.fingerprint, atlas_4444.fingerprint);
    }

    #[test]
    fn shared_gaf_texture_index_tracks_streaming_reuses_and_clears_cleanly() {
        let mut index = SharedGafTextureIndex::default();
        assert_eq!(index.len(), 0);
        index.record_streaming_reuse();
        index.record_streaming_reuse();
        assert_eq!(index.take_streaming_reuses(), 2);
        assert_eq!(index.take_streaming_reuses(), 0);
        index.record_gpu_upload(Duration::from_micros(4_250));
        index.record_gpu_upload(Duration::from_micros(18_500));
        index.record_gpu_upload(Duration::from_micros(2_000));
        let (count, max_ms) = index.gpu_upload_stats();
        assert_eq!(count, 3);
        assert!((max_ms - 18.5).abs() < 0.01, "unexpected max_ms={max_ms}");
        index.clear();
        assert_eq!(
            index.gpu_upload_stats().0,
            3,
            "clearing cached texture pointers must retain lifetime GPU upload stats"
        );
    }
}
