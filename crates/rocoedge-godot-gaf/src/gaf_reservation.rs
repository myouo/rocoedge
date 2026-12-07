//! Host-owned weak index for bounded, metadata-only GAF preparation horizons.
//!
//! Owners keep a small logical-alias set in an RAII token. The cache indexes
//! them weakly and resolves aliases through its existing global immutable
//! alias table. No GAF bundle, Godot `Gd`, or `MediaLease` is stored here.

use std::{
    collections::{BTreeMap, BTreeSet},
    sync::{Arc, Mutex, MutexGuard, Weak},
};

pub(crate) const MAX_GAF_RESERVATION_OWNERS: usize = 8;
pub(crate) const MAX_GAF_HORIZON_KEYS: usize = 12;

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub(crate) struct GafReservationOwnerId(u64);

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(crate) enum GafReservationError {
    OwnerCapacity,
    OwnerIdExhausted,
    HorizonCapacity,
    EmptyAlias,
    OwnerExpired,
}

struct OwnerState {
    id: GafReservationOwnerId,
    aliases: Mutex<BTreeSet<String>>,
}

struct ReservationState {
    next_owner_id: u64,
    owners: Vec<Weak<OwnerState>>,
    pending_alias_purges: BTreeMap<String, String>,
}

#[derive(Debug, PartialEq, Eq)]
pub(crate) struct DeferredGafAliasPurge {
    pub(crate) alias: String,
    pub(crate) content_identity: String,
}

impl Default for ReservationState {
    fn default() -> Self {
        Self {
            next_owner_id: 1,
            owners: Vec::new(),
            pending_alias_purges: BTreeMap::new(),
        }
    }
}

/// The host cache owns only this weak owner index, never the owner's resources.
pub(crate) struct GafReservationBook {
    state: Arc<Mutex<ReservationState>>,
}

impl Default for GafReservationBook {
    fn default() -> Self {
        Self {
            state: Arc::new(Mutex::new(ReservationState::default())),
        }
    }
}

impl GafReservationBook {
    fn lock(&self) -> MutexGuard<'_, ReservationState> {
        match self.state.lock() {
            Ok(state) => state,
            Err(poisoned) => poisoned.into_inner(),
        }
    }

    fn prune_expired(state: &mut ReservationState) {
        state.owners.retain(|owner| owner.strong_count() > 0);
    }

    /// Open one RAII owner. Its strong metadata token owns the horizon; the
    /// cache keeps only a Weak index and therefore cannot extend that lifetime.
    pub(crate) fn open_owner(&self) -> Result<GafReservationLease, GafReservationError> {
        let mut state = self.lock();
        Self::prune_expired(&mut state);
        if state.owners.len() >= MAX_GAF_RESERVATION_OWNERS {
            return Err(GafReservationError::OwnerCapacity);
        }
        let owner_id = GafReservationOwnerId(state.next_owner_id);
        let Some(next_owner_id) = state.next_owner_id.checked_add(1) else {
            return Err(GafReservationError::OwnerIdExhausted);
        };
        state.next_owner_id = next_owner_id;
        let owner = Arc::new(OwnerState {
            id: owner_id,
            aliases: Mutex::new(BTreeSet::new()),
        });
        state.owners.push(Arc::downgrade(&owner));
        Ok(GafReservationLease {
            owner: Some(owner),
            book: Arc::downgrade(&self.state),
        })
    }

    #[cfg(test)]
    pub(crate) fn alias_is_reserved(&self, alias: &str) -> bool {
        let mut state = self.lock();
        Self::prune_expired(&mut state);
        state.owners.iter().any(|weak_owner| {
            weak_owner
                .upgrade()
                .is_some_and(|owner| lock_aliases(&owner.aliases).contains(alias))
        })
    }

    pub(crate) fn content_is_reserved(
        &self,
        aliases: &BTreeMap<String, String>,
        content_identity: &str,
    ) -> bool {
        let mut state = self.lock();
        Self::prune_expired(&mut state);
        aliases.iter().any(|(alias, identity)| {
            identity == content_identity
                && state.owners.iter().any(|weak_owner| {
                    weak_owner
                        .upgrade()
                        .is_some_and(|owner| lock_aliases(&owner.aliases).contains(alias))
                })
        })
    }

    /// Defer a global immutable-alias purge while any live owner horizon still
    /// references the alias. The caller purges it after a later reconciliation.
    /// Returns true when the caller must leave the alias mapping in place.
    pub(crate) fn defer_alias_purge(&self, alias: &str, content_identity: Option<&str>) -> bool {
        let mut state = self.lock();
        Self::prune_expired(&mut state);
        let reserved = state.owners.iter().any(|weak_owner| {
            weak_owner
                .upgrade()
                .is_some_and(|owner| lock_aliases(&owner.aliases).contains(alias))
        });
        if reserved {
            // A purge targets the resource observed now, never a future bundle
            // that later acquires the same immutable-resource alias.
            if let Some(content_identity) = content_identity {
                state
                    .pending_alias_purges
                    .insert(alias.to_owned(), content_identity.to_owned());
            }
        }
        reserved
    }

    /// Return purges whose last weak-indexed owner has dropped or replaced its
    /// horizon. The cache performs the actual alias/content removal.
    pub(crate) fn take_unreserved_purges(&self) -> Vec<DeferredGafAliasPurge> {
        let mut state = self.lock();
        Self::prune_expired(&mut state);
        let ready: Vec<DeferredGafAliasPurge> = state
            .pending_alias_purges
            .iter()
            .filter(|(alias, _)| {
                !state.owners.iter().any(|weak_owner| {
                    weak_owner
                        .upgrade()
                        .is_some_and(|owner| lock_aliases(&owner.aliases).contains(alias.as_str()))
                })
            })
            .map(|(alias, content_identity)| DeferredGafAliasPurge {
                alias: alias.clone(),
                content_identity: content_identity.clone(),
            })
            .collect();
        for purge in &ready {
            state.pending_alias_purges.remove(&purge.alias);
        }
        ready
    }

    /// Cache teardown invalidates still-live handles. The id counter is not reset,
    /// so a stale token can never bind a later owner by identity reuse.
    pub(crate) fn clear(&self) {
        let mut state = self.lock();
        state.owners.clear();
        state.pending_alias_purges.clear();
    }

    #[cfg(test)]
    fn owner_count(&self) -> usize {
        let mut state = self.lock();
        Self::prune_expired(&mut state);
        state.owners.len()
    }
}

fn lock_aliases(aliases: &Mutex<BTreeSet<String>>) -> std::sync::MutexGuard<'_, BTreeSet<String>> {
    match aliases.lock() {
        Ok(aliases) => aliases,
        Err(poisoned) => poisoned.into_inner(),
    }
}

/// Strong metadata handle held by exactly one GAF resource owner. Dropping it
/// retires the horizon; it contains no bundle and does not charge media bytes.
pub(crate) struct GafReservationLease {
    owner: Option<Arc<OwnerState>>,
    book: Weak<Mutex<ReservationState>>,
}

impl GafReservationLease {
    #[cfg(test)]
    pub(crate) fn owner_id(&self) -> Option<GafReservationOwnerId> {
        self.owner.as_ref().map(|owner| owner.id)
    }

    pub(crate) fn is_valid(&self) -> bool {
        let Some(owner) = self.owner.as_ref() else {
            return false;
        };
        let Some(book) = self.book.upgrade() else {
            return false;
        };
        let book = match book.lock() {
            Ok(book) => book,
            Err(poisoned) => poisoned.into_inner(),
        };
        book.owners.iter().any(|registered| {
            registered.upgrade().is_some_and(|registered| {
                registered.id == owner.id && Arc::ptr_eq(&registered, owner)
            })
        })
    }

    /// Atomically replace this owner's bounded alias horizon. On any error, the
    /// previous set remains untouched.
    pub(crate) fn replace_horizon(
        &mut self,
        aliases: &[String],
    ) -> Result<(), GafReservationError> {
        let owner = self
            .owner
            .as_ref()
            .ok_or(GafReservationError::OwnerExpired)?;
        let Some(book) = self.book.upgrade() else {
            return Err(GafReservationError::OwnerExpired);
        };
        let mut book = match book.lock() {
            Ok(book) => book,
            Err(poisoned) => poisoned.into_inner(),
        };
        GafReservationBook::prune_expired(&mut book);
        let registered = book.owners.iter().any(|weak_owner| {
            weak_owner
                .upgrade()
                .is_some_and(|registered| Arc::ptr_eq(&registered, owner))
        });
        if !registered {
            return Err(GafReservationError::OwnerExpired);
        }
        let mut replacement = BTreeSet::new();
        for alias in aliases {
            if alias.is_empty() {
                return Err(GafReservationError::EmptyAlias);
            }
            replacement.insert(alias.clone());
        }
        if replacement.len() > MAX_GAF_HORIZON_KEYS {
            return Err(GafReservationError::HorizonCapacity);
        }
        *lock_aliases(&owner.aliases) = replacement;
        Ok(())
    }

    /// Explicit reset path; Drop remains the fallback lifecycle owner.
    pub(crate) fn release(&mut self) {
        self.owner = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn keys(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| (*value).to_owned()).collect()
    }

    #[test]
    fn weak_owner_drop_releases_horizon_and_deferred_alias_purge() {
        let book = GafReservationBook::default();
        let mut owner = book.open_owner().expect("owner slot is available");
        owner
            .replace_horizon(&keys(&["combat:h5-pet:2585"]))
            .expect("horizon fits");
        assert!(book.alias_is_reserved("combat:h5-pet:2585"));
        assert!(book.defer_alias_purge("combat:h5-pet:2585", Some("original-content")));
        drop(owner);
        assert!(!book.alias_is_reserved("combat:h5-pet:2585"));
        assert_eq!(
            book.take_unreserved_purges(),
            vec![DeferredGafAliasPurge {
                alias: "combat:h5-pet:2585".into(),
                content_identity: "original-content".into()
            }]
        );
    }

    #[test]
    fn removing_an_absent_reserved_alias_cannot_purge_a_future_delivery() {
        let book = GafReservationBook::default();
        let mut owner = book.open_owner().expect("owner slot");
        owner
            .replace_horizon(&keys(&["future"]))
            .expect("bounded horizon");
        assert!(book.defer_alias_purge("future", None));
        owner.release();
        assert!(book.take_unreserved_purges().is_empty());
    }

    #[test]
    fn replacement_is_atomic_and_supersedes_only_the_replacing_owner() {
        let book = GafReservationBook::default();
        let mut owner = book.open_owner().expect("owner slot is available");
        let mut other = book.open_owner().expect("second owner slot is available");
        owner
            .replace_horizon(&keys(&["current", "old-next"]))
            .expect("initial horizon fits");
        other
            .replace_horizon(&keys(&["shared"]))
            .expect("other horizon fits");
        let overflow: Vec<String> = (0..=MAX_GAF_HORIZON_KEYS)
            .map(|index| format!("candidate-{index}"))
            .collect();
        assert_eq!(
            owner.replace_horizon(&overflow),
            Err(GafReservationError::HorizonCapacity)
        );
        assert!(book.alias_is_reserved("current"));
        assert!(book.alias_is_reserved("old-next"));
        assert!(book.alias_is_reserved("shared"));
        owner
            .replace_horizon(&keys(&["current", "new-next"]))
            .expect("replacement fits");
        assert!(book.alias_is_reserved("current"));
        assert!(!book.alias_is_reserved("old-next"));
        assert!(book.alias_is_reserved("new-next"));
        assert!(book.alias_is_reserved("shared"));
    }

    #[test]
    fn cache_clear_invalidates_live_handles_without_reusing_owner_ids() {
        let book = GafReservationBook::default();
        let mut old = book.open_owner().expect("owner slot is available");
        let old_id = old.owner_id().expect("token has an owner id");
        old.replace_horizon(&keys(&["current"]))
            .expect("horizon fits");
        book.clear();
        assert_eq!(
            old.replace_horizon(&keys(&["stale"])),
            Err(GafReservationError::OwnerExpired)
        );
        let new = book.open_owner().expect("cache can admit a new owner");
        assert!(new.owner_id().expect("new token has an id") > old_id);
        assert!(!book.alias_is_reserved("current"));
    }

    #[test]
    fn owner_and_key_caps_are_busy_and_leave_previous_state_unchanged() {
        let book = GafReservationBook::default();
        let mut owners: Vec<GafReservationLease> = Vec::new();
        for _ in 0..MAX_GAF_RESERVATION_OWNERS {
            owners.push(book.open_owner().expect("owner capacity is available"));
        }
        assert_eq!(
            book.open_owner().err(),
            Some(GafReservationError::OwnerCapacity)
        );
        owners[0]
            .replace_horizon(&keys(&["old-a", "old-b"]))
            .expect("previous horizon fits");
        let too_many: Vec<String> = (0..=MAX_GAF_HORIZON_KEYS)
            .map(|index| format!("key-{index}"))
            .collect();
        assert_eq!(
            owners[0].replace_horizon(&too_many),
            Err(GafReservationError::HorizonCapacity)
        );
        assert!(book.alias_is_reserved("old-a"));
        assert!(book.alias_is_reserved("old-b"));
        assert_eq!(book.owner_count(), MAX_GAF_RESERVATION_OWNERS);
    }

    #[test]
    fn shared_content_identity_is_reserved_through_any_global_alias() {
        let book = GafReservationBook::default();
        let mut owner = book.open_owner().expect("owner slot is available");
        owner
            .replace_horizon(&keys(&["combat:current"]))
            .expect("horizon fits");
        let mut aliases = BTreeMap::new();
        aliases.insert("combat:current".to_owned(), "content:shared".to_owned());
        aliases.insert(
            "preview:same-content".to_owned(),
            "content:shared".to_owned(),
        );
        aliases.insert("combat:future".to_owned(), "content:other".to_owned());
        assert!(book.content_is_reserved(&aliases, "content:shared"));
        assert!(!book.content_is_reserved(&aliases, "content:other"));
        owner
            .replace_horizon(&[])
            .expect("empty horizon releases keys");
        assert!(!book.content_is_reserved(&aliases, "content:shared"));
    }
}
