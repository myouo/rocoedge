//! One host-owned cache for combat, previews and UI images. Leases outlive LRU
//! entries while a player/widget or a queued delivery still owns their resource.
use crate::gaf_reservation::{GafReservationBook, GafReservationError, GafReservationLease};
use crate::{gaf_bundle::RocoEdgeGafBundle, prepared_image::RocoEdgePreparedImage};
use godot::{
    classes::{AudioStreamMp3, RefCounted, Texture2D},
    prelude::*,
};
use std::{
    collections::{BTreeMap, VecDeque},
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
}

enum Entry {
    Gaf(Gd<RocoEdgeGafBundle>),
    Image(Gd<RocoEdgePreparedImage>),
    Audio(Gd<AudioStreamMp3>),
    /// A texture registered into Godot's resource cache for path-based `[img]`
    /// tags. This entry is the host's bounded lookup and, on 4.8's weak resource
    /// cache, its last strong owner: dropping it frees the drawable unless a
    /// widget or another consumer still holds a reference. The attached lease
    /// accounts the pixel bytes while either owner lives.
    Texture(Gd<Texture2D>),
}
impl Entry {
    fn in_use(&self) -> bool {
        match self {
            Self::Gaf(value) => value.get_reference_count() > 1,
            Self::Image(value) => value.get_reference_count() > 1,
            Self::Audio(stream) => stream.get_reference_count() > 1,
            // The lookup entry is always evictable. A consumer that still draws
            // the texture owns its own strong reference; without one, 4.8's weak
            // resource cache releases the drawable together with this entry.
            Self::Texture(_) => false,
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

/// Bounded entry cap across UI images, digest portraits, audio and GAF bundles.
/// A single desktop 6v6 battle simultaneously holds ~80-115 active UI/inspector
/// images plus combat GAFs and digest portraits; the 1 GiB byte budget (`limit`)
/// remains the primary memory ceiling.
const MAX_CACHE_ENTRIES: usize = 384;

pub(crate) struct MediaCache {
    pub(crate) memory: Arc<MediaMemory>,
    entries: VecDeque<(String, Entry)>,
    gaf_aliases: BTreeMap<String, String>,
    // Content identities retained by a required battle consumer. Optional
    // admission and LRU eviction cannot reclaim them until the battle ends.
    required_gaf_content: std::collections::BTreeSet<String>,
    // Metadata-only source horizon; it stores aliases, never Gd bundles.
    gaf_reservations: GafReservationBook,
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
        Self {
            memory: Arc::default(),
            entries: VecDeque::new(),
            gaf_aliases: BTreeMap::new(),
            required_gaf_content: std::collections::BTreeSet::new(),
            gaf_reservations: GafReservationBook::default(),
            // Soft retention policy shared by desktop and Android. Active
            // consumers may exceed it; this is not a process-RSS ceiling.
            limit: 1 << 30,
            required_gaf_decode: Arc::new(tokio::sync::Semaphore::new(1)),
            optional_gaf_decode: Arc::new(tokio::sync::Semaphore::new(1)),
            image_decode: Arc::new(tokio::sync::Semaphore::new(2)),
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

    /// Eviction respects actual consumers and source-horizon aliases.
    fn entry_is_evictable(&self, entry_key: &str, entry: &Entry) -> bool {
        if entry.in_use() {
            return false;
        }
        match entry {
            Entry::Gaf(bundle) => {
                if self.required_gaf_content.contains(entry_key) {
                    return false;
                }
                // A stale, unconsumed candidate is useful for revalidation but
                // cannot reserve space against valid new content. An admitted
                // revalidation request itself holds a counted consumer lease.
                !bundle.bind().cache_is_fresh()
                    || !self
                        .gaf_reservations
                        .content_is_reserved(&self.gaf_aliases, entry_key)
            }
            Entry::Image(_) | Entry::Audio(_) | Entry::Texture(_) => true,
        }
    }

    fn evictable_entry_index(&self) -> Option<usize> {
        self.entries
            .iter()
            .enumerate()
            .find_map(|(index, (key, entry))| self.entry_is_evictable(key, entry).then_some(index))
    }

    fn evictable_entry_index_with_policy(&self, policy: EvictionPolicy) -> Option<usize> {
        if let Some(index) = self.evictable_entry_index() {
            return Some(index);
        }
        if policy != EvictionPolicy::AllowInactiveRequiredGaf {
            return None;
        }
        self.entries
            .iter()
            .enumerate()
            .find_map(|(index, (key, entry))| {
                if entry.in_use() {
                    return None;
                }
                match entry {
                    Entry::Gaf(_)
                        if self.required_gaf_content.contains(key)
                            && !self
                                .gaf_reservations
                                .content_is_reserved(&self.gaf_aliases, key) =>
                    {
                        Some(index)
                    }
                    _ => None,
                }
            })
    }

    fn trim_to_budget(&mut self) {
        while self.entries.len() > MAX_CACHE_ENTRIES || self.memory.used() > self.limit {
            let Some(index) = self.evictable_entry_index() else {
                break;
            };
            self.remove_entry_at(index);
        }
    }

    /// Read-only preflight before main-thread GPU upload for an optional entry:
    /// returns false only when `retain` is guaranteed to refuse admission because
    /// the cache is already over budget and no ordinary evictable entry exists.
    pub(crate) fn can_attempt_optional_retention(&self, key: &str) -> bool {
        if self.entries.len() < MAX_CACHE_ENTRIES && self.memory.used() <= self.limit {
            return true;
        }
        if self.entries.iter().any(|(name, _)| name == key) {
            return true;
        }
        self.evictable_entry_index().is_some()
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
    /// Presentation pause can shed retained resources without touching active
    /// consumers, pending deliveries or the selected preparation horizon.
    pub(crate) fn release_unused(&mut self) {
        self.flush_pending_gaf_reservation_purges();
        while let Some(index) = self.evictable_entry_index() {
            self.remove_entry_at(index);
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
        let fresh = match self.entries.get(index).map(|(_, entry)| entry) {
            Some(Entry::Gaf(bundle)) => bundle.bind().cache_is_fresh(),
            _ => false,
        };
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
        self.flush_pending_gaf_reservation_purges();
        let content_key = self.gaf_aliases.get(alias)?;
        self.entries.iter().find_map(|(key, entry)| match entry {
            Entry::Gaf(bundle)
                if key == content_key
                    && bundle.bind().content_identity().projection == projection
                    && bundle.bind().can_revalidate() =>
            {
                Some(bundle.clone())
            }
            _ => None,
        })
    }
    /// Reuse an already-uploaded GPU texture from any retained GAF bundle whose
    /// slice carries the exact same content fingerprint (e.g. Opening -> CombatPet).
    /// Holds no extra strong references so eviction and teardown leases stay exact.
    pub(crate) fn find_ready_gaf_texture(
        &self,
        fingerprint: &crate::gaf_bundle::AtlasTextureFingerprint,
    ) -> Option<Gd<Texture2D>> {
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
    /// A texture previously registered for path-based `[img]` tags.
    pub(crate) fn asset_texture(&mut self, key: &str) -> Option<Gd<Texture2D>> {
        let index = self.entries.iter().position(|(name, _)| name == key)?;
        if !matches!(
            self.entries.get(index).map(|(_, entry)| entry),
            Some(Entry::Texture(_))
        ) {
            return None;
        }
        let entry = self.entries.remove(index)?;
        let value = match &entry.1 {
            Entry::Texture(value) => Some(value.clone()),
            _ => None,
        };
        self.entries.push_back(entry);
        value
    }
    /// Retain a registered texture so later lookups skip Godot's resource cache
    /// scan. A refused admission leaves the texture in Godot's cache and its
    /// attached lease intact; only this bounded lookup loses the entry.
    pub(crate) fn retain_asset_texture(&mut self, key: String, texture: Gd<Texture2D>) -> bool {
        self.retain(key, Entry::Texture(texture))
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
        // This is a retained-resource budget, not a claim about total process
        // RSS. Active resources and one bounded decode may exceed it; they are
        // counted and never destroyed to satisfy an optional cache admission.
        while self.entries.len() >= MAX_CACHE_ENTRIES || self.memory.used() > self.limit {
            // A reservation changes eviction eligibility only; it never bypasses
            // the existing byte/entry admission limits.
            let Some(index) = self.evictable_entry_index_with_policy(policy) else {
                return false;
            };
            self.remove_entry_at(index);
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
                Some(Entry::Gaf(existing)) if existing.bind().can_revalidate()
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
        if !self.retain_with_policy(content_identity.clone(), Entry::Gaf(value), policy) {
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
            let candidate = self
                .entries
                .iter()
                .enumerate()
                .find_map(|(index, (key, entry))| {
                    (self.entry_is_evictable(key, entry)
                        && (!over_audio || matches!(entry, Entry::Audio(_))))
                    .then_some(index)
                });
            let Some(candidate) = candidate else {
                return false;
            };
            self.remove_entry_at(candidate);
        }
        self.entries.push_back((key, Entry::Audio(stream)));
        true
    }

    fn remove_entry_at(&mut self, index: usize) {
        if let Some((entry_key, _)) = self.entries.get(index) {
            let entry_key = entry_key.clone();
            self.gaf_aliases
                .retain(|_, content_key| content_key != &entry_key);
            self.required_gaf_content.remove(&entry_key);
        }
        self.entries.remove(index);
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
}
