//! One host-owned cache for combat, previews and UI images. Leases outlive LRU
//! entries while a player/widget or a queued delivery still owns their resource.
use crate::gaf_reservation::{GafReservationBook, GafReservationError, GafReservationLease};
use crate::{
    gaf::gaf_bundle::{AtlasTextureFingerprint, RocoEdgeGafBundle, SharedGafTextureIndex},
    media::prepared_image::RocoEdgePreparedImage,
};
use godot::{
    classes::{AudioStreamMp3, RefCounted, Texture2D},
    prelude::*,
};
use std::{
    cell::RefCell,
    collections::{BTreeMap, VecDeque},
    rc::{Rc, Weak},
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc,
    },
};

#[derive(Default)]
pub(crate) struct MediaMemory {
    bytes: AtomicU64,
}
impl MediaMemory {
    pub(crate) fn charge(self: &Arc<Self>, bytes: u64) -> MediaLease {
        self.bytes.fetch_add(bytes, Ordering::Relaxed);
        MediaLease {
            owner: Arc::clone(self),
            bytes,
        }
    }
    pub(crate) fn used(&self) -> u64 {
        self.bytes.load(Ordering::Relaxed)
    }
}
pub(crate) struct MediaLease {
    owner: Arc<MediaMemory>,
    bytes: u64,
}
impl MediaLease {
    pub(crate) fn byte_size(&self) -> u64 {
        self.bytes
    }
    pub(crate) fn grow(&mut self, bytes: u64) {
        self.owner.bytes.fetch_add(bytes, Ordering::Relaxed);
        self.bytes = self.bytes.saturating_add(bytes);
    }
    pub(crate) fn set_bytes(&mut self, next: u64) {
        if next > self.bytes {
            self.owner
                .bytes
                .fetch_add(next - self.bytes, Ordering::Relaxed);
        } else if self.bytes > next {
            self.owner
                .bytes
                .fetch_sub(self.bytes - next, Ordering::Relaxed);
        }
        self.bytes = next;
    }
    /// Transfer up to `bytes` of accounted budget from this lease into a new
    /// independent lease with zero net change to `MediaMemory::used()`.
    pub(crate) fn split_off(&mut self, bytes: u64) -> Self {
        let transferred = self.bytes.min(bytes);
        self.bytes -= transferred;
        Self {
            owner: Arc::clone(&self.owner),
            bytes: transferred,
        }
    }
    /// Release up to `bytes` of accounted budget (e.g. when a reused texture
    /// already carries its own lease from another bundle).
    pub(crate) fn release_bytes(&mut self, bytes: u64) {
        let released = self.bytes.min(bytes);
        if released > 0 {
            self.owner.bytes.fetch_sub(released, Ordering::Relaxed);
            self.bytes -= released;
        }
    }
}
impl Drop for MediaLease {
    fn drop(&mut self) {
        self.owner.bytes.fetch_sub(self.bytes, Ordering::Relaxed);
    }
}

/// A texture may outlive its prepared wrapper or LRU entry. Its metadata owns
/// the same accounting group without retaining the wrapper or another texture.
#[derive(GodotClass)]
#[class(base=RefCounted, no_init)]
pub(crate) struct RocoEdgeMediaResourceLease {
    #[base]
    base: Base<RefCounted>,
    _lease: Arc<MediaLease>,
}
impl RocoEdgeMediaResourceLease {
    pub(crate) fn attach(texture: &mut Gd<Texture2D>, lease: Arc<MediaLease>) {
        let token: Gd<Self> = Gd::from_init_fn(|base| Self {
            base,
            _lease: lease,
        });
        texture.set_meta("rocoedge_media_resource_lease", &token.to_variant());
    }

    fn byte_size(&self) -> u64 {
        self._lease.byte_size()
    }

    /// The lease bytes attached to a texture by `attach`, or zero when the
    /// texture carries no token (for example a fixture-created texture).
    pub(crate) fn attached_bytes(texture: &Gd<Texture2D>) -> u64 {
        let value = texture.get_meta("rocoedge_media_resource_lease");
        let Ok(token) = value.try_to::<Gd<Self>>() else {
            return 0;
        };
        let bytes = token.bind().byte_size();
        bytes
    }
}

enum Entry {
    Gaf(Gd<RocoEdgeGafBundle>),
    Image(Gd<RocoEdgePreparedImage>),
    Audio(Gd<AudioStreamMp3>),
}
impl Entry {
    fn in_use(&self) -> bool {
        match self {
            Self::Gaf(value) => value.get_reference_count() > 1,
            Self::Image(value) => value.get_reference_count() > 1,
            Self::Audio(stream) => stream.get_reference_count() > 1,
        }
    }

    /// Media bytes that dropping this entry would actually release. An active
    /// consumer, a shared texture or an audio stream keeps its allocation.
    fn releasable_bytes(&self) -> u64 {
        match self {
            Self::Gaf(value) if !self.in_use() => value.bind().releasable_bytes(),
            Self::Image(value) if !self.in_use() => value.bind().releasable_bytes(),
            _ => 0,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum PreparationPriority {
    Required,
    Optional,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum EvictionPolicy {
    /// Optional cache admission and pressure trimming never evict battle-required
    /// GAF bundles until the battle lease ends.
    RespectRequiredGaf,
    /// Required battle GAF admission evicts ordinary LRU entries first, then may
    /// reclaim the oldest inactive, unreserved historical required GAF bundle so
    /// long 6v6 battles stay within budget and keep caching new switches/casts.
    AllowInactiveRequiredGaf,
}

/// Pure eviction classification for one `MediaCache` slot so eviction priority
/// is unit-tested without Godot.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum EvictionSlotKind {
    Ordinary,
    InactiveRequiredGaf,
    Pinned,
}

/// Default soft retention budget for `MediaCache`.
/// Desktop uses 4 Bpp RGBA8 (512 MiB per-bundle ceiling -> 2 GiB retention, 4×);
/// mobile shares system RAM with UMA textures (2 Bpp RGBA4444 -> 512 MiB cap to
/// stay clear of Android 4–6 GB LMK kills while still holding two full bundles).
#[cfg(any(target_os = "android", target_os = "ios"))]
const DEFAULT_MEDIA_CACHE_LIMIT: u64 = 512 << 20;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const DEFAULT_MEDIA_CACHE_LIMIT: u64 = 2 << 30;

/// Bounded entry cap across UI images, audio and GAF bundles.
/// A single desktop 6v6 battle simultaneously holds ~80-115 active UI/inspector
/// images plus combat GAFs; `DEFAULT_MEDIA_CACHE_LIMIT` remains the primary
/// memory ceiling.
const MAX_CACHE_ENTRIES: usize = 384;

/// Select the next eviction victim:
/// 1. Ordinary evictable GAF/Image/Audio entries first.
/// 2. Under `AllowInactiveRequiredGaf`, inactive unreserved historical required
///    GAF bundles.
fn select_eviction_candidate(slots: &[EvictionSlotKind], policy: EvictionPolicy) -> Option<usize> {
    if let Some(index) = slots
        .iter()
        .position(|slot| matches!(slot, EvictionSlotKind::Ordinary))
    {
        return Some(index);
    }
    if policy == EvictionPolicy::AllowInactiveRequiredGaf {
        return slots
            .iter()
            .position(|slot| matches!(slot, EvictionSlotKind::InactiveRequiredGaf));
    }
    None
}

/// Best-effort reclamation set when a Required admission cannot fully fit
/// beneath `limit` because pinned active consumers already exceed the budget.
/// Reclaiming evictable dead entries prevents historical battle bundles and
/// ordinary entries from accumulating indefinitely across over-budget battles.
fn plan_best_effort_evictions(slots: &[EvictionSlotKind], policy: EvictionPolicy) -> Vec<usize> {
    if policy != EvictionPolicy::AllowInactiveRequiredGaf {
        return Vec::new();
    }
    slots
        .iter()
        .enumerate()
        .filter_map(|(index, slot)| {
            matches!(
                slot,
                EvictionSlotKind::Ordinary | EvictionSlotKind::InactiveRequiredGaf
            )
            .then_some(index)
        })
        .collect()
}

/// Under OS memory warning or app pause, evict both ordinary entries and
/// inactive unreserved historical required battle GAFs; active consumers and
/// reserved battle horizons remain `Pinned`.
fn is_pressure_evictable(slot: EvictionSlotKind) -> bool {
    matches!(
        slot,
        EvictionSlotKind::Ordinary | EvictionSlotKind::InactiveRequiredGaf
    )
}

/// Plan an eviction sequence without mutating the cache. `slots` and
/// `releasable` are one classification/accounting snapshot taken before any
/// removal. `None` means the target cannot be reached, so the caller must leave
/// every existing entry in place; a successful plan returns the original indices
/// in removal order.
fn plan_evictions(
    slots: &[EvictionSlotKind],
    releasable: &[u64],
    policy: EvictionPolicy,
    limit: u64,
    mut used: u64,
    mut entry_count: usize,
    count_ceiling: usize,
) -> Option<Vec<usize>> {
    let mut remaining = slots.to_vec();
    let mut indices: Vec<usize> = (0..slots.len()).collect();
    let mut plan = Vec::new();
    while entry_count > count_ceiling || used > limit {
        let position = select_eviction_candidate(&remaining, policy)?;
        let index = indices.remove(position);
        remaining.remove(position);
        used = used.saturating_sub(releasable.get(index).copied().unwrap_or(0));
        entry_count = entry_count.saturating_sub(1);
        plan.push(index);
    }
    Some(plan)
}

pub(crate) struct MediaCache {
    pub(crate) memory: Arc<MediaMemory>,
    entries: VecDeque<(String, Entry)>,
    gaf_aliases: BTreeMap<String, String>,
    // Content identities retained by a required battle consumer. Optional
    // admission and LRU eviction cannot reclaim them until the battle ends.
    required_gaf_content: std::collections::BTreeSet<String>,
    // Metadata-only source horizon; it stores aliases, never Gd bundles.
    gaf_reservations: GafReservationBook,
    // Non-owning fingerprint -> InstanceId index shared weakly with bundles so
    // streaming multi-atlas slices can reuse already-uploaded GPU textures.
    shared_gaf_textures: Rc<RefCell<SharedGafTextureIndex>>,
    limit: u64,
    // Decode work is bounded across all views; the permit also accompanies a
    // prepared delivery until the main thread has consumed it.
    pub(crate) required_gaf_decode: Arc<tokio::sync::Semaphore>,
    pub(crate) optional_gaf_decode: Arc<tokio::sync::Semaphore>,
    pub(crate) image_decode: Arc<tokio::sync::Semaphore>,
    /// One optional MP3 job or queued delivery at a time; required GAF work keeps its own slots.
    pub(crate) combat_music_download: Arc<tokio::sync::Semaphore>,
}

impl MediaCache {
    pub(crate) fn new() -> Self {
        let tier = crate::media::device_tier::current_device_tier();
        Self {
            memory: Arc::default(),
            entries: VecDeque::new(),
            gaf_aliases: BTreeMap::new(),
            required_gaf_content: std::collections::BTreeSet::new(),
            gaf_reservations: GafReservationBook::default(),
            shared_gaf_textures: Rc::new(RefCell::new(SharedGafTextureIndex::default())),
            // Soft retention policy shared by desktop and Android. Active
            // consumers may exceed it; this is not a process-RSS ceiling.
            limit: crate::media::device_tier::media_cache_limit(tier, DEFAULT_MEDIA_CACHE_LIMIT),
            required_gaf_decode: Arc::new(tokio::sync::Semaphore::new(1)),
            optional_gaf_decode: Arc::new(tokio::sync::Semaphore::new(1)),
            image_decode: Arc::new(tokio::sync::Semaphore::new(
                crate::media::device_tier::image_decode_permits(tier),
            )),
            combat_music_download: Arc::new(tokio::sync::Semaphore::new(1)),
        }
    }
    pub(crate) fn limit(&self) -> u64 {
        self.limit
    }

    pub(crate) fn used_bytes(&self) -> u64 {
        self.memory.used()
    }

    pub(crate) fn entry_count(&self) -> usize {
        self.entries.len()
    }

    /// Open one metadata-only horizon owner for a combat resource owner.
    pub(crate) fn open_gaf_reservation(&self) -> Result<GafReservationLease, GafReservationError> {
        self.gaf_reservations.open_owner()
    }

    fn classify_slot(&self, entry_key: &str, entry: &Entry) -> EvictionSlotKind {
        if entry.in_use() {
            return EvictionSlotKind::Pinned;
        }
        match entry {
            Entry::Gaf(bundle) => {
                if self.required_gaf_content.contains(entry_key) {
                    if self
                        .gaf_reservations
                        .content_is_reserved(&self.gaf_aliases, entry_key)
                    {
                        EvictionSlotKind::Pinned
                    } else {
                        EvictionSlotKind::InactiveRequiredGaf
                    }
                } else if !bundle.bind().cache_is_fresh()
                    || !self
                        .gaf_reservations
                        .content_is_reserved(&self.gaf_aliases, entry_key)
                {
                    EvictionSlotKind::Ordinary
                } else {
                    EvictionSlotKind::Pinned
                }
            }
            Entry::Image(_) | Entry::Audio(_) => EvictionSlotKind::Ordinary,
        }
    }

    fn slot_kinds(&self) -> Vec<EvictionSlotKind> {
        self.entries
            .iter()
            .map(|(key, entry)| self.classify_slot(key, entry))
            .collect()
    }

    fn evictable_entry_index(&self) -> Option<usize> {
        let slots = self.slot_kinds();
        select_eviction_candidate(&slots, EvictionPolicy::RespectRequiredGaf)
    }

    /// Selection order follows media priority, not slot order. Finish planning
    /// before removing anything, then use descending *original* indices. Merely
    /// reversing a plan like [1, 0] would evict slot 2 instead of slot 1.
    fn make_room(&mut self, count_ceiling: usize, policy: EvictionPolicy) -> bool {
        let used = self.memory.used();
        if used <= self.limit && self.entries.len() <= count_ceiling {
            return true;
        }
        let slots = self.slot_kinds();
        let releasable: Vec<u64> = self
            .entries
            .iter()
            .map(|(_, entry)| entry.releasable_bytes())
            .collect();
        let Some(mut plan) = plan_evictions(
            &slots,
            &releasable,
            policy,
            self.limit,
            used,
            self.entries.len(),
            count_ceiling,
        ) else {
            // Optional admissions remain strictly all-or-nothing so a refused
            // optional insert never evicts reusable entries. Required battle
            // admissions still reclaim dead unreferenced entries when pinned
            // consumers already exceed the soft budget.
            let reclaim = plan_best_effort_evictions(&slots, policy);
            for index in reclaim.into_iter().rev() {
                self.remove_entry_at(index);
            }
            return false;
        };
        plan.sort_unstable();
        for index in plan.into_iter().rev() {
            self.remove_entry_at(index);
        }
        true
    }

    fn trim_to_budget(&mut self) {
        self.make_room(MAX_CACHE_ENTRIES, EvictionPolicy::RespectRequiredGaf);
    }

    /// Flush aliases whose deferred purge became safe after an owner update/drop.
    pub(crate) fn flush_pending_gaf_reservation_purges(&mut self) {
        for purge in self.gaf_reservations.take_unreserved_purges() {
            if self.gaf_aliases.get(&purge.alias) == Some(&purge.content_identity) {
                self.remove_alias_unprotected(&purge.alias);
            }
        }
    }
    #[cfg(debug_assertions)]
    pub(crate) fn set_test_limit(&mut self, limit: u64) {
        self.limit = limit;
        while self.memory.used() > self.limit {
            let Some(index) = self.evictable_entry_index() else {
                break;
            };
            self.remove_entry_at(index);
        }
    }
    pub(crate) fn clear(&mut self) {
        // Outstanding tokens become expired; owner ids are never reused.
        self.gaf_reservations.clear();
        if let Ok(mut shared) = self.shared_gaf_textures.try_borrow_mut() {
            shared.clear();
        }
        self.entries.clear();
        self.gaf_aliases.clear();
        self.required_gaf_content.clear();
    }
    /// Drop inactive GAF bundle lookups after the active pet-model pack
    /// changes. Image, audio and path-texture entries keep their own owners;
    /// a live GAF consumer keeps its immutable bundle reference, only the
    /// alias and lookup entry are released.
    pub(crate) fn clear_gaf_bundles(&mut self) {
        self.flush_pending_gaf_reservation_purges();
        if let Ok(mut shared) = self.shared_gaf_textures.try_borrow_mut() {
            shared.clear();
        }
        let mut index = 0;
        while index < self.entries.len() {
            if matches!(self.entries.get(index), Some((_, Entry::Gaf(_)))) {
                self.remove_entry_at(index);
            } else {
                index += 1;
            }
        }
        self.gaf_aliases.clear();
        self.required_gaf_content.clear();
    }
    /// End the battle's required-retention reservation. Required content
    /// becomes ordinary evictable cache content again, and any over-budget tail
    /// is trimmed back within the soft retention limit.
    pub(crate) fn release_required_gaf(&mut self) {
        self.required_gaf_content.clear();
        self.trim_to_budget();
    }
    /// Presentation pause and OS memory warnings shed all unreferenced,
    /// unreserved retained resources (including historical battle GAFs outside
    /// the active battle horizon) without touching active consumers or pending
    /// deliveries.
    pub(crate) fn release_unused(&mut self) {
        self.flush_pending_gaf_reservation_purges();
        // Under memory pressure do not allocate and reclassify the entire
        // cache for every victim. Active and reserved entries stay pinned.
        for index in (0..self.entries.len()).rev() {
            let Some((key, entry)) = self.entries.get(index) else {
                continue;
            };
            if is_pressure_evictable(self.classify_slot(key, entry)) {
                self.remove_entry_at(index);
            }
        }
    }
    pub(crate) fn remove(&mut self, key: &str) {
        self.flush_pending_gaf_reservation_purges();
        if self
            .gaf_reservations
            .defer_alias_purge(key, self.gaf_aliases.get(key).map(String::as_str))
        {
            // A live owner still needs this global immutable alias.
            return;
        }
        self.remove_alias_unprotected(key);
    }

    fn remove_alias_unprotected(&mut self, key: &str) {
        if let Some(content_key) = self.gaf_aliases.remove(key) {
            if self.gaf_aliases.values().any(|other| other == &content_key) {
                return;
            }
            if let Some(index) = self
                .entries
                .iter()
                .position(|(name, _)| name == &content_key)
            {
                self.remove_entry_at(index);
            }
            return;
        }
        if let Some(index) = self.entries.iter().position(|(name, _)| name == key) {
            let reserved_content = matches!(
                self.entries.get(index).map(|(_, entry)| entry),
                Some(Entry::Gaf(_))
            ) && self
                .gaf_reservations
                .content_is_reserved(&self.gaf_aliases, key);
            if !reserved_content {
                self.remove_entry_at(index);
            }
        }
    }
    pub(crate) fn keys(&mut self, prefix: &str) -> PackedStringArray {
        self.flush_pending_gaf_reservation_purges();
        self.gaf_aliases
            .iter()
            .filter_map(|(alias, content_key)| {
                let present = self.entries.iter().any(|(entry_key, entry)| {
                    entry_key == content_key && matches!(entry, Entry::Gaf(_))
                });
                (alias.starts_with(prefix) && present).then(|| GString::from(alias.as_str()))
            })
            .collect()
    }
    pub(crate) fn gaf(&mut self, key: &str) -> Option<Gd<RocoEdgeGafBundle>> {
        self.flush_pending_gaf_reservation_purges();
        let Some(content_key) = self.gaf_aliases.get(key).cloned() else {
            return None;
        };
        let Some(index) = self
            .entries
            .iter()
            .position(|(name, _)| name == &content_key)
        else {
            self.gaf_aliases.remove(key);
            return None;
        };
        let (usable, fresh) = match self.entries.get(index).map(|(_, entry)| entry) {
            Some(Entry::Gaf(bundle)) => {
                let bound = bundle.bind();
                (bound.is_usable(), bound.cache_is_fresh())
            }
            _ => (false, false),
        };
        if !usable {
            // A bundle whose texture upload failed cannot serve future reads;
            // evict it so subsequent lookups fetch a clean replacement.
            self.remove_entry_at(index);
            return None;
        }
        if !fresh {
            // A stale alias is not drawable through a new read. Keep its
            // bounded content entry for source revalidation: unchanged bytes
            // can renew the existing parsed model and uploaded textures.
            return None;
        }
        let entry = self.entries.remove(index)?;
        let value = match &entry.1 {
            Entry::Gaf(value) => Some(value.clone()),
            _ => None,
        };
        self.entries.push_back(entry);
        value
    }

    /// Main-thread request ownership only. The worker receives a cloned typed
    /// identity, never this Godot object; cancellation drops the request lease.
    pub(crate) fn gaf_revalidation_candidate(
        &mut self,
        alias: &str,
        projection: &str,
    ) -> Option<Gd<RocoEdgeGafBundle>> {
        self.gaf_revalidation_candidate_any(alias, &[projection])
    }

    pub(crate) fn gaf_revalidation_candidate_any(
        &mut self,
        alias: &str,
        projections: &[&str],
    ) -> Option<Gd<RocoEdgeGafBundle>> {
        self.flush_pending_gaf_reservation_purges();
        let content_key = self.gaf_aliases.get(alias)?;
        self.entries.iter().find_map(|(key, entry)| match entry {
            Entry::Gaf(bundle)
                if key == content_key
                    && projections
                        .iter()
                        .any(|proj| bundle.bind().content_identity().projection == *proj)
                    && bundle.bind().is_usable()
                    && bundle.bind().can_revalidate() =>
            {
                Some(bundle.clone())
            }
            _ => None,
        })
    }
    pub(crate) fn shared_gaf_textures_weak(&self) -> Weak<RefCell<SharedGafTextureIndex>> {
        Rc::downgrade(&self.shared_gaf_textures)
    }

    pub(crate) fn streaming_gaf_texture_reuses(&self) -> u64 {
        self.shared_gaf_textures
            .try_borrow()
            .map_or(0, |index| index.streaming_reuses())
    }

    pub(crate) fn take_streaming_gaf_texture_reuses(&self) -> u64 {
        self.shared_gaf_textures
            .try_borrow_mut()
            .map_or(0, |mut index| index.take_streaming_reuses())
    }

    pub(crate) fn gaf_gpu_upload_stats(&self) -> (u64, f64) {
        self.shared_gaf_textures
            .try_borrow()
            .map_or((0, 0.0), |index| index.gpu_upload_stats())
    }

    /// Reuse an already-uploaded GPU texture from any retained GAF bundle whose
    /// slice carries the exact same content fingerprint (e.g. Opening -> CombatPet).
    /// Holds no extra strong references so eviction and teardown leases stay exact.
    pub(crate) fn find_ready_gaf_texture(
        &self,
        fingerprint: &AtlasTextureFingerprint,
    ) -> Option<Gd<Texture2D>> {
        if let Ok(mut index) = self.shared_gaf_textures.try_borrow_mut() {
            if let Some(texture) = index.find_ready(fingerprint) {
                return Some(texture);
            }
        }
        for (_, entry) in self.entries.iter().rev() {
            if let Entry::Gaf(bundle) = entry {
                if let Some(texture) = bundle.bind().find_ready_texture(fingerprint) {
                    return Some(texture);
                }
            }
        }
        None
    }

    pub(crate) fn image(&mut self, key: &str) -> Option<Gd<RocoEdgePreparedImage>> {
        let index = self.entries.iter().position(|(name, _)| name == key)?;
        let entry = self.entries.remove(index)?;
        if matches!(&entry.1, Entry::Image(value) if value.bind().failed()) {
            return None;
        }
        let value = match &entry.1 {
            Entry::Image(value) => Some(value.clone()),
            _ => None,
        };
        self.entries.push_back(entry);
        value
    }
    pub(crate) fn audio(&mut self, key: &str) -> Option<Gd<AudioStreamMp3>> {
        let index = self.entries.iter().position(|(name, _)| name == key)?;
        let entry = self.entries.remove(index)?;
        let value = match &entry.1 {
            Entry::Audio(stream) => Some(stream.clone()),
            _ => None,
        };
        self.entries.push_back(entry);
        value
    }
    fn retain(&mut self, key: String, entry: Entry) -> bool {
        self.retain_with_policy(key, entry, EvictionPolicy::RespectRequiredGaf)
    }

    fn retain_with_policy(&mut self, key: String, entry: Entry, policy: EvictionPolicy) -> bool {
        self.remove(&key);
        // Plan the whole eviction set first. The incoming resource is already
        // charged to `used`, so an impossible admission must refuse without
        // destroying older entries that could still be reused.
        if !self.make_room(MAX_CACHE_ENTRIES.saturating_sub(1), policy) {
            return false;
        }
        self.entries.push_back((key, entry));
        true
    }
    pub(crate) fn retain_gaf(
        &mut self,
        key: String,
        value: Gd<RocoEdgeGafBundle>,
        required: bool,
    ) -> bool {
        self.flush_pending_gaf_reservation_purges();
        let (content_identity, valid_until) = {
            let bundle = value.bind();
            (
                format!("gaf-bundle:{}", bundle.content_identity().cache_key),
                bundle.valid_until(),
            )
        };
        let previous = self.gaf_aliases.get(&key).cloned();
        if let Some(index) = self
            .entries
            .iter()
            .position(|(entry_key, _)| entry_key == &content_identity)
        {
            let existing_usable = matches!(
                self.entries.get(index).map(|(_, entry)| entry),
                Some(Entry::Gaf(existing)) if existing.bind().is_usable()
            );
            if existing_usable {
                if let Some(Entry::Gaf(existing)) =
                    self.entries.get_mut(index).map(|(_, entry)| entry)
                {
                    existing.bind_mut().revalidated_until(valid_until);
                    self.gaf_aliases.insert(key, content_identity.clone());
                    if required {
                        self.required_gaf_content.insert(content_identity.clone());
                    }
                    self.retire_superseded_gaf_content(previous, &content_identity);
                    return true;
                }
            } else {
                // Never keep a `TextureUpload::Failed` bundle over a healthy
                // replacement of the same content identity.
                self.remove_entry_at(index);
            }
        }
        let policy = if required {
            EvictionPolicy::AllowInactiveRequiredGaf
        } else {
            EvictionPolicy::RespectRequiredGaf
        };
        // Temporarily unbind `key` from `previous` (if it points to a different
        // content identity) so `retain_with_policy` can evict the superseded
        // bundle itself when the alias is reserved, instead of refusing the new
        // version because the old version is pinned by the alias being replaced.
        let replaced_previous = previous
            .as_ref()
            .filter(|old| old.as_str() != content_identity.as_str())
            .cloned();
        let mut unpinned_previous_required = false;
        if let Some(old_identity) = &replaced_previous {
            self.gaf_aliases.remove(&key);
            if !self.gaf_aliases.values().any(|alias| alias == old_identity) {
                unpinned_previous_required = self.required_gaf_content.remove(old_identity);
            }
        }
        if !self.retain_with_policy(content_identity.clone(), Entry::Gaf(value), policy) {
            if let Some(old_identity) = replaced_previous {
                if self.entries.iter().any(|(name, _)| name == &old_identity) {
                    self.gaf_aliases.insert(key, old_identity.clone());
                    if unpinned_previous_required {
                        self.required_gaf_content.insert(old_identity);
                    }
                }
            }
            return false;
        }
        self.gaf_aliases.insert(key, content_identity.clone());
        if required {
            self.required_gaf_content.insert(content_identity.clone());
        }
        self.retire_superseded_gaf_content(previous, &content_identity);
        true
    }

    fn retire_superseded_gaf_content(
        &mut self,
        previous: Option<String>,
        current_content_identity: &str,
    ) {
        let Some(previous) = previous.filter(|old| old != current_content_identity) else {
            return;
        };
        if self.gaf_aliases.values().any(|alias| alias == &previous) {
            return;
        }
        // No live alias reaches `previous` anymore: unpin it from
        // `required_gaf_content` even if an active player still holds it, so it
        // cannot linger as an unreachable, non-evictable orphan after release.
        self.required_gaf_content.remove(&previous);
        if let Some(index) = self.entries.iter().position(|(name, _)| name == &previous) {
            if self
                .entries
                .get(index)
                .is_some_and(|(_, entry)| !entry.in_use())
            {
                self.remove_entry_at(index);
            }
        }
    }
    pub(crate) fn retain_image(&mut self, key: String, value: Gd<RocoEdgePreparedImage>) {
        self.retain(key, Entry::Image(value));
    }

    pub(crate) fn retain_audio(&mut self, key: String, stream: Gd<AudioStreamMp3>) -> bool {
        if self.entries.iter().any(|(name, entry)| {
            name == &key
                && matches!(entry, Entry::Audio(stream) if stream.get_reference_count() > 1)
        }) {
            return false;
        }
        self.remove(&key);
        loop {
            let audio_count = self
                .entries
                .iter()
                .filter(|(_, entry)| matches!(entry, Entry::Audio(_)))
                .count();
            let over_audio = audio_count >= 2;
            let over_cache =
                self.entries.len() >= MAX_CACHE_ENTRIES || self.memory.used() > self.limit;
            if !over_audio && !over_cache {
                break;
            }
            let candidate = if over_audio {
                self.entries
                    .iter()
                    .enumerate()
                    .find_map(|(index, (key, entry))| {
                        (matches!(entry, Entry::Audio(_))
                            && matches!(self.classify_slot(key, entry), EvictionSlotKind::Ordinary))
                        .then_some(index)
                    })
            } else {
                self.evictable_entry_index()
            };
            let Some(candidate) = candidate else {
                return false;
            };
            self.remove_entry_at(candidate);
        }
        self.entries.push_back((key, Entry::Audio(stream)));
        true
    }

    /// Evict non-canonical aliases (e.g. a real pet ID redirected to a bundled
    /// fallback during a battle) so a temporary battle fallback cannot poison
    /// subsequent battles for hours after the battle lease ends.
    pub(crate) fn evict_gaf_aliases_for_source_path(&mut self, source_model_path: &str) {
        self.flush_pending_gaf_reservation_purges();
        let aliases: Vec<String> = self
            .gaf_aliases
            .iter()
            .filter_map(|(alias, content_key)| {
                if alias.ends_with(":9999") {
                    return None;
                }
                let matches_source = self.entries.iter().any(|(entry_key, entry)| {
                    entry_key == content_key
                        && matches!(
                            entry,
                            Entry::Gaf(bundle) if bundle.bind().model_path_text() == source_model_path
                        )
                });
                matches_source.then(|| alias.clone())
            })
            .collect();
        for alias in aliases {
            self.remove(&alias);
        }
    }

    fn remove_entry_at(&mut self, index: usize) {
        if let Some((entry_key, Entry::Gaf(_))) = self.entries.remove(index) {
            self.gaf_aliases
                .retain(|_, content_key| content_key != &entry_key);
            self.required_gaf_content.remove(&entry_key);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn resource_accounting_follows_last_owner_including_queued_deliveries() {
        let memory = Arc::new(MediaMemory::default());
        let queued = Arc::new(memory.charge(1024));
        let player = Arc::clone(&queued);
        drop(queued);
        assert_eq!(memory.used(), 1024);
        let image = memory.charge(512);
        assert_eq!(memory.used(), 1536);
        drop(player);
        assert_eq!(memory.used(), 512);
        drop(image);
        assert_eq!(memory.used(), 0);
    }

    #[test]
    fn required_gaf_eviction_reclaims_ordinary_entries_before_inactive_required_gaf() {
        let slots = vec![
            EvictionSlotKind::Pinned,
            EvictionSlotKind::InactiveRequiredGaf,
            EvictionSlotKind::Ordinary,
        ];
        // Ordinary entries are evicted first regardless of policy.
        assert_eq!(
            select_eviction_candidate(&slots, EvictionPolicy::AllowInactiveRequiredGaf),
            Some(2),
        );
        // Without ordinary entries, optional admission leaves inactive required GAFs intact.
        let only_required = vec![
            EvictionSlotKind::Pinned,
            EvictionSlotKind::InactiveRequiredGaf,
        ];
        assert_eq!(
            select_eviction_candidate(&only_required, EvictionPolicy::RespectRequiredGaf),
            None,
        );
        // Required admission reclaims the oldest inactive unreserved required GAF.
        assert_eq!(
            select_eviction_candidate(&only_required, EvictionPolicy::AllowInactiveRequiredGaf),
            Some(1),
        );
    }

    #[test]
    fn media_lease_split_off_and_release_bytes_prevent_shared_texture_double_counting() {
        let memory = Arc::new(MediaMemory::default());
        // Bundle A: 100 model + 400 atlas1 + 600 atlas2 = 1100
        let mut bundle_a = memory.charge(1100);
        let atlas1 = bundle_a.split_off(400);
        let atlas2 = bundle_a.split_off(600);
        assert_eq!(bundle_a.byte_size(), 100);
        assert_eq!(atlas1.byte_size(), 400);
        assert_eq!(atlas2.byte_size(), 600);
        assert_eq!(memory.used(), 1100);

        // Bundle B: 100 model + 400 reused atlas1 = 500 initially, then releases reused 400
        let mut bundle_b = memory.charge(500);
        bundle_b.release_bytes(400);
        assert_eq!(bundle_b.byte_size(), 100);
        assert_eq!(memory.used(), 1200);

        // Dropping Bundle A and its unshared atlas2 immediately frees 100 + 600 = 700,
        // keeping only shared atlas1 (400) + Bundle B model (100) = 500.
        drop(bundle_a);
        drop(atlas2);
        assert_eq!(memory.used(), 500);

        drop(bundle_b);
        drop(atlas1);
        assert_eq!(memory.used(), 0);
    }

    #[test]
    fn eviction_plan_reaches_exact_fit_and_refuses_one_byte_short() {
        let slots = vec![EvictionSlotKind::Ordinary];
        assert_eq!(
            plan_evictions(
                &slots,
                &[100],
                EvictionPolicy::RespectRequiredGaf,
                900,
                1000,
                1,
                10
            ),
            Some(vec![0]),
        );
        // Releasing the victim leaves 901 bytes, one over the limit: the plan
        // must fail without selecting a partial set.
        assert_eq!(
            plan_evictions(
                &slots,
                &[99],
                EvictionPolicy::RespectRequiredGaf,
                900,
                1000,
                1,
                10
            ),
            None,
        );
    }

    #[test]
    fn eviction_plan_removes_multiple_victims_in_selection_order() {
        let slots = vec![
            EvictionSlotKind::Ordinary,
            EvictionSlotKind::Ordinary,
            EvictionSlotKind::Pinned,
        ];
        assert_eq!(
            plan_evictions(
                &slots,
                &[60, 50, 0],
                EvictionPolicy::RespectRequiredGaf,
                900,
                1000,
                3,
                10,
            ),
            Some(vec![0, 1]),
        );
    }

    #[test]
    fn eviction_plan_handles_entry_cap_pressure_without_byte_pressure() {
        let slots = vec![
            EvictionSlotKind::Ordinary,
            EvictionSlotKind::Ordinary,
            EvictionSlotKind::Ordinary,
            EvictionSlotKind::Ordinary,
        ];
        assert_eq!(
            plan_evictions(
                &slots,
                &[0, 0, 0, 0],
                EvictionPolicy::RespectRequiredGaf,
                1000,
                10,
                4,
                2,
            ),
            Some(vec![0, 1]),
        );
    }

    #[test]
    fn eviction_plan_refuses_when_every_entry_is_pinned() {
        let slots = vec![EvictionSlotKind::Pinned, EvictionSlotKind::Pinned];
        assert_eq!(
            plan_evictions(
                &slots,
                &[0, 0],
                EvictionPolicy::RespectRequiredGaf,
                900,
                1000,
                2,
                10,
            ),
            None,
        );
    }

    #[test]
    fn best_effort_reclamation_only_evicts_under_required_policy_and_preserves_pinned() {
        let slots = vec![
            EvictionSlotKind::Pinned,
            EvictionSlotKind::Ordinary,
            EvictionSlotKind::InactiveRequiredGaf,
            EvictionSlotKind::Pinned,
        ];
        assert!(
            plan_best_effort_evictions(&slots, EvictionPolicy::RespectRequiredGaf).is_empty(),
            "Optional admission must stay strictly all-or-nothing"
        );
        assert_eq!(
            plan_best_effort_evictions(&slots, EvictionPolicy::AllowInactiveRequiredGaf),
            vec![1, 2],
            "Required admission over pinned budget must still reclaim dead entries"
        );
    }

    #[test]
    fn pressure_eviction_reclaims_ordinary_and_inactive_required_gaf_only() {
        assert!(is_pressure_evictable(EvictionSlotKind::Ordinary));
        assert!(is_pressure_evictable(EvictionSlotKind::InactiveRequiredGaf));
        assert!(!is_pressure_evictable(EvictionSlotKind::Pinned));
    }
}
