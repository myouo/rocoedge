//! Prepare aliases once, without rewriting authored labels, scripts or events.
use super::*;
use crate::playback::GafActionCatalog;

impl GafModel {
  /// Resolve missing requested selectors from a uniquely named, verified
  /// controller. Exact selectors always win, including empty/invalid ones.
  /// An arbitrary spelling such as STE is not evidence by itself.
  /// Consuming the prepared model avoids cloning healthy assets on this path.
  pub fn with_verified_action_aliases(
    mut self,
    linkage: &str,
    requested: &[&str],
  ) -> GafResult<Self> {
    let root = self.by_name(linkage)?;
    if requested
      .iter()
      .all(|name| root.sequences.contains_key(*name))
    {
      return Ok(self);
    }
    let catalog = GafActionCatalog::new(&self, linkage)?;
    let mut aliases = Vec::new();
    for name in requested {
      if root.sequences.contains_key(*name) {
        continue;
      }
      let mut candidates = catalog.actions.iter().filter(|action| {
        let mut controllers = action.controllers();
        let Some(controller) = controllers.next() else {
          return false;
        };
        // A name on one replica does not certify an entire parallel group.
        if controllers.next().is_some() {
          return false;
        }
        let Some(object) = root.objects.get(&controller) else {
          return false;
        };
        let named = self
          .timelines
          .get(&object.reference)
          .is_some_and(|timeline| {
            timeline
              .name
              .as_deref()
              .is_some_and(|n| n.eq_ignore_ascii_case(name))
          });
        if !named || object.mask {
          return false;
        }
        let Some(range) = root.sequences.get(&action.name) else {
          return false;
        };
        let frames = usize::try_from(range.start)
          .ok()
          .zip(usize::try_from(range.end).ok())
          .and_then(|(start, end)| root.frames.get(start..end));
        let Some(frames) = frames else {
          return false;
        };
        let ambiguous = frames
          .iter()
          .flat_map(|frame| &frame.states)
          .filter(|state| state.alpha > 0.0 && state.object != controller)
          .filter_map(|state| root.objects.get(&state.object))
          .filter(|object| object.kind == GafObjectKind::Timeline)
          .any(|object| {
            self
              .timelines
              .get(&object.reference)
              .is_some_and(|timeline| {
                timeline
                  .name
                  .as_deref()
                  .is_some_and(|n| n.eq_ignore_ascii_case(name))
              })
          });
        !ambiguous
      });
      if let Some(candidate) = candidates.next() {
        if candidates.next().is_none() {
          if let Some(sequence) = root.sequences.get(&candidate.name) {
            aliases.push(((*name).to_owned(), candidate.name.clone(), *sequence));
          }
        }
      }
    }
    let root_id = root.id;
    let target = self.timelines.get_mut(&root_id).ok_or_else(|| {
      GafError::invalid("Verified action alias root disappeared during preparation.")
    })?;
    for (requested, authored, sequence) in aliases {
      target.sequences.insert(requested.clone(), sequence);
      self.notices.push(GafModelNotice::VerifiedActionAlias {
        timeline: root_id,
        requested,
        authored,
      });
    }
    Ok(self)
  }
}
