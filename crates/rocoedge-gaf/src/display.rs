//! Evaluated media structure. Groups and masks share the runtime's one clock.
use crate::{GafColor, GafDrawItem, GafFilter, GafObject, Mat3x2};

/// Ordinary assets retain their exact flat path. Composite assets preserve
/// placement boundaries; flattening those boundaries is not a valid renderer.
#[derive(Debug, Clone, PartialEq)]
pub enum GafDisplayContent {
  Flat(Vec<GafDrawItem>),
  Composite(GafDisplayNode),
}

/// A placement in its parent's coordinate space, including an optional mask
/// expressed in this placement's coordinate space. Mask leaves are alpha-union
/// content, never additional intersecting masks and never ordinary stage draws.
#[derive(Debug, Clone, PartialEq)]
pub struct GafDisplayNode {
  pub(crate) path: String,
  pub(crate) transform: Mat3x2,
  pub(crate) color: GafColor,
  pub(crate) filters: Vec<GafFilter>,
  pub(crate) mask: Option<Box<GafDisplayNode>>,
  pub(crate) content: GafDisplayNodeContent,
}

#[derive(Debug, Clone, PartialEq)]
pub enum GafDisplayNodeContent {
  Sprite(GafObject),
  Group(Vec<GafDisplayNode>),
}

impl GafDisplayNode {
  pub fn draw_count(&self) -> usize {
    match &self.content {
      GafDisplayNodeContent::Sprite(_) => 1,
      GafDisplayNodeContent::Group(children) => children.iter().map(Self::draw_count).sum(),
    }
  }
  pub fn node_count(&self) -> usize {
    1 + self.mask.as_ref().map_or(0, |mask| mask.node_count())
      + match &self.content {
        GafDisplayNodeContent::Sprite(_) => 0,
        GafDisplayNodeContent::Group(children) => children.iter().map(Self::node_count).sum(),
      }
  }

  pub fn timeline_mask_count(&self) -> usize {
    self.mask.as_ref().map_or(0, |mask| {
      usize::from(matches!(mask.content, GafDisplayNodeContent::Group(_)))
        + mask.timeline_mask_count()
    }) + match &self.content {
      GafDisplayNodeContent::Sprite(_) => 0,
      GafDisplayNodeContent::Group(children) => {
        children.iter().map(Self::timeline_mask_count).sum()
      }
    }
  }
}

impl GafDisplayContent {
  pub fn draw_count(&self) -> usize {
    match self {
      Self::Flat(draws) => draws.len(),
      Self::Composite(root) => root.draw_count(),
    }
  }
  /// Existing diagnostic consumers must select how to report composite
  /// geometry explicitly; a composite is never silently treated as flat.
  pub fn flat_draws(&self) -> Option<&[GafDrawItem]> {
    match self {
      Self::Flat(draws) => Some(draws),
      Self::Composite(_) => None,
    }
  }
}
