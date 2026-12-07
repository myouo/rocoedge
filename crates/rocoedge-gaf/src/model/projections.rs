//! Explicit, source-reviewed visual projections without changing movie clocks.
use super::*;
use std::ops::Range;

impl GafModel {
  /// Hide selected sprite samples while preserving their geometry and all
  /// authored actions. Mask geometry and named/script-addressable objects are
  /// ineligible; the caller owns the source revision and projection decision.
  pub fn with_hidden_sprite_frames(
    mut self,
    timeline: u32,
    object: u32,
    ranges: &[Range<usize>],
  ) -> GafResult<Self> {
    let target = self
      .timelines
      .get(&timeline)
      .ok_or_else(|| GafError::invalid("Sprite projection timeline is absent."))?;
    let definition = target
      .objects
      .get(&object)
      .ok_or_else(|| GafError::invalid("Sprite projection object is absent."))?;
    if definition.kind != GafObjectKind::Sprite
      || definition.mask
      || target.names.values().any(|id| *id == object)
      || target
        .frames
        .iter()
        .flat_map(|frame| &frame.states)
        .any(|state| state.mask == Some(object))
    {
      return Err(GafError::invalid(
        "Sprite projection cannot hide a mask or named object.",
      ));
    }
    for range in ranges {
      let frames = target
        .frames
        .get(range.clone())
        .filter(|frames| !frames.is_empty())
        .ok_or_else(|| GafError::invalid("Sprite projection frame range is invalid."))?;
      if frames
        .iter()
        .any(|frame| !frame.states.iter().any(|state| state.object == object))
      {
        return Err(GafError::invalid(
          "Sprite projection sample has no object state.",
        ));
      }
    }
    let target = self
      .timelines
      .get_mut(&timeline)
      .ok_or_else(|| GafError::invalid("Sprite projection timeline disappeared."))?;
    for range in ranges {
      let frames = target
        .frames
        .get_mut(range.clone())
        .ok_or_else(|| GafError::invalid("Sprite projection frame range disappeared."))?;
      for state in frames
        .iter_mut()
        .flat_map(|frame| &mut frame.states)
        .filter(|state| state.object == object)
      {
        state.alpha = 0.0;
        state.color.mult.w = 0.0;
        state.color.offset.w = 0.0;
      }
    }
    Ok(self)
  }
}
