//! JSON → 不可变资产定义。
//!
//! 对齐官方加载器/预加载器的行为：遮罩、文本定义、scale9 数据与全部受支持的
//! 滤镜一律保留，即使渲染器画不出来。这份模型是引擎无关的——`rocoedge-gaf`
//! 不依赖 gdext，渲染侧只消费已经算好的绘制列表。

use std::{
  collections::{BTreeMap, BTreeSet, VecDeque},
  sync::atomic::{AtomicBool, Ordering},
};

use serde_json::{Map, Value};

use crate::compat::{GafCompatibility, GafFrameAddress};
use crate::error::{GafError, GafResult};
use crate::math::{Mat3x2, Vec2, Vec4};

mod entries;
mod projections;

/// 显示对象类别。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafObjectKind {
  /// 精灵。
  Sprite,
  /// 文本域。
  Text,
  /// 子时间轴。
  Timeline,
}

impl GafObjectKind {
  /// 从 JSON 里的类型码构造。
  pub fn from_code(code: i32) -> GafResult<Self> {
    match code {
      0 => Ok(Self::Sprite),
      1 => Ok(Self::Text),
      2 => Ok(Self::Timeline),
      _ => Err(GafError::invalid("Unknown object type.")),
    }
  }
}

/// 帧动作类别。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafActionKind {
  /// 停止。
  Stop,
  /// 播放（优先于既有调度）。
  Play,
  /// 跳到某帧并停止。
  GotoStop,
  /// 跳到某帧并播放。
  GotoPlay,
  /// 派发事件。
  Dispatch,
}

impl GafActionKind {
  /// 从 JSON 里的类型码构造。
  pub fn from_code(code: i32) -> GafResult<Self> {
    match code {
      0 => Ok(Self::Stop),
      1 => Ok(Self::Play),
      2 => Ok(Self::GotoStop),
      3 => Ok(Self::GotoPlay),
      4 => Ok(Self::Dispatch),
      _ => Err(GafError::invalid("Unknown frame action.")),
    }
  }
}

/// 滤镜类别。取值即官方枚举，中间有空洞。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafFilterKind {
  /// 投影。
  DropShadow,
  /// 模糊。
  Blur,
  /// 发光。
  Glow,
  /// 颜色矩阵。
  ColorMatrix,
  /// Verified source compositing on a precomposed raster leaf. This is an
  /// adapter overlay, never an invented GAF wire filter number.
  SourceBlend(GafSourceBlend),
}

/// Source blend modes requiring the current backdrop, applied to one raster.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafSourceBlendMode {
  Add,
  Lighten,
  HardLight,
  Multiply,
  Screen,
  Overlay,
}

/// Independent leaves, proven disjoint raster components, and isolated display
/// groups have distinct compositing boundaries.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafSourceBlendScope {
  Sprite,
  SpriteGroup,
  /// Children overlap or retain their own display structure. Blend the
  /// isolated group once; inheriting this mode onto its leaves is invalid.
  IsolatedGroup,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum GafFilterPolicy {
  #[default]
  H5Baked,
  /// Explicit source projection for rasters whose filters have not been baked.
  SourceOrdered(GafBlurPasses),
}

/// The source adapter must supply the actual quality; GAF does not retain it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafBlurPasses {
  One,
  Two,
  Three,
}

impl GafBlurPasses {
  pub const fn count(self) -> u8 {
    match self {
      Self::One => 1,
      Self::Two => 2,
      Self::Three => 3,
    }
  }
}

impl TryFrom<u8> for GafBlurPasses {
  type Error = GafError;
  fn try_from(value: u8) -> GafResult<Self> {
    match value {
      1 => Ok(Self::One),
      2 => Ok(Self::Two),
      3 => Ok(Self::Three),
      _ => Err(GafError::invalid(format!(
        "Unsupported source blur pass count {value}; supported range is 1..3."
      ))),
    }
  }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GafSourceBlend {
  pub mode: GafSourceBlendMode,
  pub scope: GafSourceBlendScope,
}

/// Inclusive 1-based frame range for a source blend placement. A placement
/// without a range applies to every state of its object.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GafSourceBlendFrames {
  pub first_frame: u32,
  pub last_frame: u32,
}

/// A source-verified placement, independent of resource IDs and engine nodes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GafSourceBlendPlacement {
  pub timeline: u32,
  pub object: u32,
  pub mode: GafSourceBlendMode,
  pub frames: Option<GafSourceBlendFrames>,
}

/// Whether a zero-based frame index falls inside the placement's range.
pub(crate) fn source_blend_frame_selected(
  frames: Option<GafSourceBlendFrames>,
  index: usize,
) -> bool {
  match frames {
    None => true,
    Some(frames) => {
      let frame = u32::try_from(index).ok().and_then(|index| index.checked_add(1));
      frame.is_some_and(|frame| {
        (frames.first_frame..=frames.last_frame).contains(&frame)
      })
    }
  }
}

pub(crate) fn source_blend_ranges_overlap(
  left: Option<GafSourceBlendFrames>,
  right: Option<GafSourceBlendFrames>,
) -> bool {
  match (left, right) {
    (None, _) | (_, None) => true,
    (Some(left), Some(right)) => {
      left.first_frame <= right.last_frame && right.first_frame <= left.last_frame
    }
  }
}

impl GafFilterKind {
  /// 从 JSON 里的类型码构造。
  pub fn from_code(code: i32) -> GafResult<Self> {
    match code {
      0 => Ok(Self::DropShadow),
      1 => Ok(Self::Blur),
      2 => Ok(Self::Glow),
      6 => Ok(Self::ColorMatrix),
      _ => Err(GafError::invalid("Unknown filter.")),
    }
  }

  /// 该滤镜在 JSON 中的载荷字段名。
  pub fn key(self) -> &'static str {
    match self {
      Self::DropShadow => "dropShadow",
      Self::Blur => "blur",
      Self::Glow => "glow",
      Self::ColorMatrix => "colorMatrix",
      Self::SourceBlend(_) => "sourceBlend",
    }
  }
}

/// 颜色矩阵在渲染器中的 20 个分量名，按四行加偏移排列。
pub(crate) const COLOR_MATRIX_RENDER_ORDER: [&str; 20] = [
  "rr", "gr", "br", "ar", "rg", "gg", "bg", "ag", "rb", "gb", "bb", "ab", "ra", "ga", "ba", "aa",
  "r", "g", "b", "a",
];

/// 滤镜及其参数。
#[derive(Debug, Clone)]
pub struct GafFilter {
  /// 类别。
  pub kind: GafFilterKind,
  /// 原始参数对象。
  pub parameters: Value,
  /// Pre-validated color matrix in renderer order (`row0..row3, offset`).
  /// Populated once at parse time so per-frame validation and shader upload
  /// avoid 20-40 `serde_json::Value` map lookups per filtered draw.
  color_matrix: Option<[f32; 20]>,
}

impl PartialEq for GafFilter {
  fn eq(&self, other: &Self) -> bool {
    self.kind == other.kind && self.parameters == other.parameters
  }
}

impl GafFilter {
  /// Construct a filter and pre-parse its color matrix when applicable.
  pub(crate) fn new(kind: GafFilterKind, parameters: Value) -> Self {
    let color_matrix = if kind == GafFilterKind::ColorMatrix {
      parse_color_matrix_value(&parameters)
    } else {
      None
    };
    Self {
      kind,
      parameters,
      color_matrix,
    }
  }

  /// Construct a ColorMatrix filter from already decoded finite binary components.
  pub(crate) fn from_color_matrix(parameters: Value, color_matrix: [f32; 20]) -> Self {
    Self {
      kind: GafFilterKind::ColorMatrix,
      parameters,
      color_matrix: Some(color_matrix),
    }
  }

  /// Pre-validated color matrix components in renderer order
  /// (`rr, gr, br, ar, rg, gg, bg, ag, rb, gb, bb, ab, ra, ga, ba, aa, r, g, b, a`).
  pub fn color_matrix(&self) -> Option<[f32; 20]> {
    self.color_matrix
  }
}

fn parse_color_matrix_value(parameters: &Value) -> Option<[f32; 20]> {
  let mut result = [0.0_f32; 20];
  for (slot, name) in result.iter_mut().zip(COLOR_MATRIX_RENDER_ORDER) {
    let value = parameters.get(name)?.as_f64()? as f32;
    if !value.is_finite() {
      return None;
    }
    *slot = value;
  }
  Some(result)
}

/// 颜色变换：乘数与偏移。
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GafColor {
  /// 乘数。
  pub mult: Vec4,
  /// 偏移。
  pub offset: Vec4,
}

impl GafColor {
  /// 单位变换。
  pub const IDENTITY: Self = Self {
    mult: Vec4::ONE,
    offset: Vec4::ZERO,
  };

  /// 与父级颜色级联。
  ///
  /// 官方 `GAFObject` 只把偏移相加，**不**把子级偏移乘以父级染色——这个
  /// 看似不合理的式子是对齐官方实现的结果，不是笔误。
  pub fn cascade(self, parent: Self) -> Self {
    Self {
      mult: self.mult * parent.mult,
      offset: self.offset + parent.offset,
    }
  }
}

/// 显示对象。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GafObject {
  /// 对象 ID。
  pub id: u32,
  /// 指向元素、文本域或子时间轴的引用。
  pub reference: u32,
  /// 类别。
  pub kind: GafObjectKind,
  /// 是否作为遮罩使用。
  pub mask: bool,
}

/// 图集元素。
#[derive(Debug, Clone, PartialEq)]
pub struct GafElement {
  /// 元素 ID。
  pub id: u32,
  /// 所属图集 ID。
  pub atlas: u32,
  /// 元素缩放。
  pub scale: f32,
  /// 在图集中的原点。
  pub origin: Vec2,
  /// 元素尺寸。
  pub size: Vec2,
  /// 对齐点。
  pub pivot: Vec2,
  /// scale9 网格，存在时才有值。
  pub scale9: Option<Value>,
}

/// 图集与其来源。
#[derive(Debug, Clone, PartialEq)]
pub struct GafAtlas {
  /// 图集 ID。
  pub id: u32,
  /// 图集缩放。
  pub scale: f32,
  /// 「来源名 + csf」列表。
  pub sources: Vec<(String, f32)>,
}

/// 图集包围盒。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GafAtlasRegion {
  /// 左边界。
  pub x: i32,
  /// 上边界。
  pub y: i32,
  /// 宽度。
  pub width: i32,
  /// 高度。
  pub height: i32,
}

/// Location of an unchanged element in a prepared, lossless texture layout.
#[derive(Debug, Clone, Copy)]
pub struct GafElementAtlasLocation {
  pub atlas: u32,
  pub origin: Vec2,
}

/// 一段序列的帧区间，`start` 含、`end` 不含；空区间是作者标签，不可播放。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GafSequence {
  /// 起始帧（0 基）。
  pub start: i32,
  /// 结束帧（不含）。
  pub end: i32,
}

/// 帧动作。
#[derive(Debug, Clone, PartialEq)]
pub struct GafAction {
  /// 类别。
  pub kind: GafActionKind,
  /// 作用域，官方用它把动作定向到具体子时间轴。
  pub scope: String,
  /// 参数。
  pub parameters: Vec<String>,
}

/// 单条显示状态。
#[derive(Debug, Clone, PartialEq)]
pub struct GafState {
  /// 目标显示对象。
  pub object: u32,
  /// 层级深度。
  pub depth: i32,
  /// 透明度。
  pub alpha: f32,
  /// 变换。
  pub matrix: Mat3x2,
  /// 颜色。
  pub color: GafColor,
  /// 遮罩对象。
  pub mask: Option<u32>,
  /// 滤镜。
  pub filters: Vec<GafFilter>,
}

/// 一帧：增量状态与动作。
#[derive(Debug, Clone)]
pub struct GafFrame {
  /// 该帧生效的状态，按对象 ID 升序。
  pub states: Vec<GafState>,
  /// 该帧的动作。
  pub actions: Vec<GafAction>,
  /// Precomputed `(depth, object)` draw order indices when `states` is not
  /// already sorted in draw order. `None` means `states` is already ordered.
  draw_order: Option<Vec<u32>>,
}

impl PartialEq for GafFrame {
  fn eq(&self, other: &Self) -> bool {
    self.states == other.states && self.actions == other.actions
  }
}

impl GafFrame {
  pub(crate) fn empty() -> Self {
    Self {
      states: Vec::new(),
      actions: Vec::new(),
      draw_order: None,
    }
  }

  pub(crate) fn new(states: Vec<GafState>, actions: Vec<GafAction>) -> Self {
    let draw_order = compute_draw_order(&states);
    Self {
      states,
      actions,
      draw_order,
    }
  }

  /// Iterate states in `(depth, object)` draw order without allocating or sorting.
  pub(crate) fn ordered_states(&self) -> OrderedStates<'_> {
    match &self.draw_order {
      None => OrderedStates::Direct(self.states.iter()),
      Some(order) => OrderedStates::Indexed {
        states: &self.states,
        order: order.iter(),
      },
    }
  }
}

pub(crate) enum OrderedStates<'a> {
  Direct(std::slice::Iter<'a, GafState>),
  Indexed {
    states: &'a [GafState],
    order: std::slice::Iter<'a, u32>,
  },
}

impl<'a> Iterator for OrderedStates<'a> {
  type Item = &'a GafState;

  fn next(&mut self) -> Option<Self::Item> {
    match self {
      Self::Direct(iter) => iter.next(),
      Self::Indexed { states, order } => {
        let index = *order.next()? as usize;
        states.get(index)
      }
    }
  }
}

fn compute_draw_order(states: &[GafState]) -> Option<Vec<u32>> {
  if states.len() <= 1 {
    return None;
  }
  let mut already_sorted = true;
  let mut prev = (states.first()?.depth, states.first()?.object);
  for state in states.iter().skip(1) {
    let key = (state.depth, state.object);
    if key < prev {
      already_sorted = false;
      break;
    }
    prev = key;
  }
  if already_sorted {
    return None;
  }
  let mut order: Vec<u32> = (0..states.len() as u32).collect();
  order.sort_by_key(|&idx| {
    states
      .get(idx as usize)
      .map_or((i32::MAX, u32::MAX), |state| (state.depth, state.object))
  });
  Some(order)
}

/// 时间轴定义。
#[derive(Debug, Clone, PartialEq)]
pub struct GafTimeline {
  /// 时间轴 ID。
  pub id: u32,
  /// linkage 名。
  pub name: Option<String>,
  /// 声明帧数。
  pub frame_count: i32,
  /// 包围盒原始 JSON。
  pub bounds: Value,
  /// 对齐点原始 JSON。
  pub pivot: Value,
  /// 显示对象表。
  pub objects: BTreeMap<u32, GafObject>,
  /// 具名对象。
  pub names: BTreeMap<String, u32>,
  /// 序列表。
  pub sequences: BTreeMap<String, GafSequence>,
  /// 帧表，长度等于 `frame_count`。
  pub frames: Vec<GafFrame>,
  /// 官方预加载器构造的稀疏数组最后一个编码记录的位置。仅用于对照，
  /// 生产求值一律以 `frame_count` 为准。
  pub encoded_frame_extent: i32,
}

/// 不可变资产定义。
#[derive(Debug, Clone)]
pub struct GafModel {
  notices: Vec<GafModelNotice>,
  scale: f32,
  fps: i32,
  timelines: BTreeMap<u32, GafTimeline>,
  elements: BTreeMap<u32, GafElement>,
  atlases: Vec<GafAtlas>,
  text_fields: BTreeMap<u32, Value>,
  state_slots: i64,
  filter_policy: GafFilterPolicy,
}

/// Captured authoring irregularities with explicit official playback semantics.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GafModelNotice {
  VerifiedActionAlias {
    timeline: u32,
    requested: String,
    authored: String,
  },
  ReplacedObjectName {
    timeline: u32,
    name: String,
    previous: u32,
    replacement: u32,
  },
  MissingMask {
    timeline: u32,
    frame: usize,
    object: u32,
    mask: u32,
  },
}

#[derive(Clone, Copy)]
struct ParseControl<'a> {
  cancelled: Option<&'a AtomicBool>,
}

impl ParseControl<'_> {
  fn check(self) -> GafResult<()> {
    if self
      .cancelled
      .is_some_and(|cancelled| cancelled.load(Ordering::Relaxed))
    {
      return Err(GafError::invalid("GAF decoding was cancelled."));
    }
    Ok(())
  }
}

impl GafModel {
  pub fn filter_policy(&self) -> GafFilterPolicy {
    self.filter_policy
  }

  /// The source adapter must certify that these rasters are unfiltered and
  /// include this policy in their content identity. Official CDN GAFs remain
  /// on H5Baked, preventing a second application of rasterized filters.
  pub fn with_source_filter_chain(mut self, passes: GafBlurPasses) -> Self {
    self.filter_policy = GafFilterPolicy::SourceOrdered(passes);
    self
  }
  /// Attach verified source compositing. Proven disjoint raster groups retain
  /// the existing fast path; other timelines retain their isolated boundary.
  /// Unknown wire filters remain rejected. Validation precedes every mutation.
  pub fn with_source_blends(mut self, placements: &[GafSourceBlendPlacement]) -> GafResult<Self> {
    let mut prepared = Vec::with_capacity(placements.len());
    for (index, placement) in placements.iter().enumerate() {
      if let Some(frames) = placement.frames {
        if frames.first_frame == 0 || frames.last_frame < frames.first_frame {
          return Err(GafError::invalid("Invalid source blend frame range."));
        }
      }
      if placements.iter().enumerate().any(|(other_index, other)| {
        other_index != index
          && other.timeline == placement.timeline
          && other.object == placement.object
          && source_blend_ranges_overlap(other.frames, placement.frames)
      }) {
        return Err(GafError::invalid("Duplicate source blend placement."));
      }
      let timeline = self
        .timelines
        .get(&placement.timeline)
        .ok_or_else(|| GafError::invalid("Source blend timeline is absent."))?;
      let object = timeline
        .objects
        .get(&placement.object)
        .ok_or_else(|| GafError::invalid("Source blend object is absent."))?;
      if object.mask {
        return Err(GafError::invalid(
          "A source blend cannot target mask geometry.",
        ));
      }
      if object.kind == GafObjectKind::Sprite {
        if timeline
          .frames
          .iter()
          .enumerate()
          .filter(|(index, _)| source_blend_frame_selected(placement.frames, *index))
          .flat_map(|(_, frame)| &frame.states)
          .filter(|state| state.object == placement.object)
          .any(|state| {
            state
              .filters
              .iter()
              .any(|filter| matches!(filter.kind, GafFilterKind::SourceBlend(_)))
          })
        {
          return Err(GafError::invalid(
            "Source sprite blend is already selected.",
          ));
        }
        prepared.push((*placement, GafSourceBlendScope::Sprite));
        continue;
      }
      let leaf = self
        .timelines
        .get(&object.reference)
        .filter(|_| object.kind == GafObjectKind::Timeline)
        .ok_or_else(|| GafError::invalid("Source blend requires a sampled raster timeline."))?;
      let simple = !leaf
        .objects
        .values()
        .any(|object| object.kind != GafObjectKind::Sprite || object.mask)
        && !leaf.frames.iter().any(|frame| {
          !frame.actions.is_empty()
            || frame
              .states
              .iter()
              .any(|state| !state.filters.is_empty() || state.mask.is_some())
        });
      if timeline
        .frames
        .iter()
        .enumerate()
        .filter(|(index, _)| source_blend_frame_selected(placement.frames, *index))
        .flat_map(|(_, frame)| &frame.states)
        .any(|state| {
          state.object == placement.object
            && state
              .filters
              .iter()
              .any(|filter| matches!(filter.kind, GafFilterKind::SourceBlend(_)))
        })
      {
        return Err(GafError::invalid("Source group blend is already selected."));
      }
      let separated = simple
        && self.validate_separated_source_sprites(leaf)?
        && !placements.iter().any(|other| other.timeline == leaf.id);
      prepared.push((
        *placement,
        if separated {
          GafSourceBlendScope::SpriteGroup
        } else {
          GafSourceBlendScope::IsolatedGroup
        },
      ));
    }
    for (placement, scope) in prepared {
      let timeline = self
        .timelines
        .get_mut(&placement.timeline)
        .ok_or_else(|| GafError::invalid("Source blend timeline disappeared."))?;
      for (index, frame) in timeline.frames.iter_mut().enumerate() {
        if !source_blend_frame_selected(placement.frames, index) {
          continue;
        }
        for state in frame
          .states
          .iter_mut()
          .filter(|state| state.object == placement.object)
        {
          state.filters.push(GafFilter::new(
            GafFilterKind::SourceBlend(GafSourceBlend {
              mode: placement.mode,
              scope,
            }),
            Value::Null,
          ));
        }
      }
    }
    Ok(self)
  }

  fn validate_separated_source_sprites(&self, leaf: &GafTimeline) -> GafResult<bool> {
    let mut states = BTreeMap::new();
    for frame in &leaf.frames {
      for state in &frame.states {
        if state.alpha < 0.0 {
          states.remove(&state.object);
        } else {
          states.insert(state.object, state);
        }
      }
      let mut rectangles: Vec<(f32, f32, f32, f32)> = Vec::new();
      for state in states
        .values()
        .filter(|state| state.alpha + state.color.offset.w > 0.0)
      {
        if rectangles.len() >= 32 {
          return Ok(false);
        }
        let element = leaf
          .objects
          .get(&state.object)
          .and_then(|object| self.elements.get(&object.reference))
          .ok_or_else(|| GafError::invalid("Source sprite element is absent."))?;
        if !element.scale.is_finite() || element.scale <= 0.0 || element.scale9.is_some() {
          return Err(GafError::invalid("Invalid source sprite geometry."));
        }
        let transform = Mat3x2::from_scale_uniform(1.0 / element.scale) * state.matrix;
        let mut min_x = f32::INFINITY;
        let mut min_y = f32::INFINITY;
        let mut max_x = f32::NEG_INFINITY;
        let mut max_y = f32::NEG_INFINITY;
        for x in [-element.pivot.x, element.size.x - element.pivot.x] {
          for y in [-element.pivot.y, element.size.y - element.pivot.y] {
            let px = x * transform.m11 + y * transform.m21 + transform.m31;
            let py = x * transform.m12 + y * transform.m22 + transform.m32;
            min_x = min_x.min(px);
            min_y = min_y.min(py);
            max_x = max_x.max(px);
            max_y = max_y.max(py);
          }
        }
        if ![min_x, min_y, max_x, max_y].into_iter().all(f32::is_finite) {
          return Err(GafError::invalid("Invalid source sprite bounds."));
        }
        if rectangles
          .iter()
          .any(|&(x1, y1, x2, y2)| min_x < x2 && x1 < max_x && min_y < y2 && y1 < max_y)
        {
          return Ok(false);
        }
        rectangles.push((min_x, min_y, max_x, max_y));
      }
    }
    Ok(true)
  }

  /// 空模型。`fps` 的默认值 24 是有意义的：资产里没有 tag 9 时，
  /// `parse` 的 `fps > 0` 校验就靠它通过。
  fn empty() -> Self {
    Self {
      notices: Vec::new(),
      scale: 0.0,
      fps: 24,
      timelines: BTreeMap::new(),
      elements: BTreeMap::new(),
      atlases: Vec::new(),
      text_fields: BTreeMap::new(),
      state_slots: 0,
      filter_policy: GafFilterPolicy::H5Baked,
    }
  }

  /// 资产整体缩放。
  pub fn scale(&self) -> f32 {
    self.scale
  }

  /// 帧率。
  pub fn fps(&self) -> i32 {
    self.fps
  }

  pub fn notices(&self) -> &[GafModelNotice] {
    &self.notices
  }

  /// 时间轴表。
  pub fn timelines(&self) -> &BTreeMap<u32, GafTimeline> {
    &self.timelines
  }

  /// Replace selected frame scripts on one uniquely named timeline. Asset
  /// adapters own source/revision validation; this preserves every drawing
  /// state and rejects absent/out-of-range script destinations.
  pub fn with_frame_actions(
    mut self,
    timeline: &str,
    scripts: &[(usize, Vec<GafAction>)],
  ) -> GafResult<Self> {
    let id = self.by_name(timeline)?.id;
    let target = self
      .timelines
      .get_mut(&id)
      .ok_or_else(|| GafError::invalid(format!("Missing GAF timeline {timeline}")))?;
    for (frame, _) in scripts {
      if target.frames.get(*frame).is_none() {
        return Err(GafError::invalid(format!(
          "{timeline} script frame {frame} outside timeline"
        )));
      }
    }
    for (frame, actions) in scripts {
      let target_frame = target.frames.get_mut(*frame).ok_or_else(|| {
        GafError::invalid(format!("{timeline} script frame {frame} outside timeline"))
      })?;
      target_frame.actions.clone_from(actions);
    }
    Ok(self)
  }

  /// 元素表。
  pub fn elements(&self) -> &BTreeMap<u32, GafElement> {
    &self.elements
  }

  /// 图集表。
  pub fn atlases(&self) -> &[GafAtlas] {
    &self.atlases
  }

  /// Weight of owned model payload allocations for host resource admission.
  /// Includes vector capacities and string/JSON payloads; allocator headers,
  /// B-tree node padding and Rc/controller allocations are not measured here.
  pub fn allocation_weight(&self) -> u64 {
    use std::mem::size_of;
    fn json(value: &Value) -> usize {
      match value {
        Value::String(value) => value.capacity(),
        Value::Array(values) => {
          values.capacity() * size_of::<Value>() + values.iter().map(json).sum::<usize>()
        }
        Value::Object(values) => {
          values.len() * size_of::<(String, Value)>()
            + values
              .iter()
              .map(|(key, value)| key.capacity() + json(value))
              .sum::<usize>()
        }
        _ => 0,
      }
    }
    let mut bytes = self.notices.capacity() * size_of::<GafModelNotice>()
      + self.atlases.capacity() * size_of::<GafAtlas>()
      + self.elements.len() * size_of::<(u32, GafElement)>()
      + self.timelines.len() * size_of::<(u32, GafTimeline)>()
      + self.text_fields.len() * size_of::<(u32, Value)>();
    for notice in &self.notices {
      bytes += match notice {
        GafModelNotice::VerifiedActionAlias {
          requested,
          authored,
          ..
        } => requested.capacity() + authored.capacity(),
        GafModelNotice::ReplacedObjectName { name, .. } => name.capacity(),
        GafModelNotice::MissingMask { .. } => 0,
      };
    }
    for atlas in &self.atlases {
      bytes += atlas.sources.capacity() * size_of::<(String, f32)>();
      bytes += atlas
        .sources
        .iter()
        .map(|(name, _)| name.capacity())
        .sum::<usize>();
    }
    for element in self.elements.values() {
      if let Some(value) = &element.scale9 {
        bytes += json(value);
      }
    }
    for value in self.text_fields.values() {
      bytes += json(value);
    }
    for timeline in self.timelines.values() {
      bytes += timeline.name.as_ref().map_or(0, String::capacity)
        + json(&timeline.bounds)
        + json(&timeline.pivot);
      bytes += timeline.objects.len() * size_of::<(u32, GafObject)>()
        + timeline.names.len() * size_of::<(String, u32)>()
        + timeline.sequences.len() * size_of::<(String, GafSequence)>()
        + timeline.frames.capacity() * size_of::<GafFrame>();
      bytes += timeline
        .names
        .keys()
        .chain(timeline.sequences.keys())
        .map(String::capacity)
        .sum::<usize>();
      for frame in &timeline.frames {
        bytes += frame.states.capacity() * size_of::<GafState>()
          + frame.actions.capacity() * size_of::<GafAction>();
        for state in &frame.states {
          bytes += state.filters.capacity() * size_of::<GafFilter>();
          for filter in &state.filters {
            bytes += json(&filter.parameters);
          }
        }
        for action in &frame.actions {
          bytes += action.scope.capacity() + action.parameters.capacity() * size_of::<String>();
          bytes += action
            .parameters
            .iter()
            .map(String::capacity)
            .sum::<usize>();
        }
      }
    }
    bytes as u64
  }

  /// 文本域表。
  pub fn text_fields(&self) -> &BTreeMap<u32, Value> {
    &self.text_fields
  }

  /// 按 linkage 名取时间轴，要求唯一。
  pub fn by_name(&self, name: &str) -> GafResult<&GafTimeline> {
    let mut found: Option<&GafTimeline> = None;
    for timeline in self.timelines.values() {
      if timeline.name.as_deref() == Some(name) {
        if found.is_some() {
          return Err(GafError::invalid("Ambiguous GAF timeline name."));
        }
        found = Some(timeline);
      }
    }
    found.ok_or_else(|| GafError::invalid("Missing GAF timeline."))
  }

  /// Whether the uniquely named timeline already owns this exact sequence.
  ///
  /// Callers use this before [`Self::with_full_timeline_sequence`] to tell an
  /// authored sequence from the synthetic projection and to reuse a model
  /// that a bundle already expanded.
  pub fn has_sequence(&self, linkage: &str, sequence: &str) -> GafResult<bool> {
    Ok(self.by_name(linkage)?.sequences.contains_key(sequence))
  }

  /// Add one synthetic full-range sequence to a uniquely named timeline.
  ///
  /// Official `PetIdle_Big` previews expose a self-running `rootTimeline`
  /// without authored sequences. Presentation adapters still need an
  /// explicit operation so nested timelines keep advancing and retain a
  /// normal cancellation owner.
  pub fn with_full_timeline_sequence(&self, linkage: &str, sequence: &str) -> GafResult<Self> {
    if sequence.is_empty() {
      return Err(GafError::invalid("Synthetic GAF sequence name is empty."));
    }
    let timeline = self.by_name(linkage)?;
    if timeline.frame_count <= 0 {
      return Err(GafError::invalid(
        "Synthetic GAF sequence timeline is empty.",
      ));
    }
    let timeline_id = timeline.id;
    let mut model = self.clone();
    let target = model
      .timelines
      .get_mut(&timeline_id)
      .ok_or_else(|| GafError::invalid("Synthetic GAF sequence timeline disappeared."))?;
    if target.sequences.contains_key(sequence) {
      return Err(GafError::invalid("Duplicate synthetic GAF sequence."));
    }
    target.sequences.insert(
      sequence.to_string(),
      GafSequence {
        start: 0,
        end: target.frame_count,
      },
    );
    Ok(model)
  }

  /// 裁掉图集外的空白，并把元素原点平移到新坐标系。
  pub fn crop_atlas_regions(&self) -> GafResult<(Self, BTreeMap<u32, GafAtlasRegion>)> {
    self.clone().into_cropped_atlas_regions()
  }

  /// Crop an exclusively owned projection without copying its frame/state buffers.
  pub fn into_cropped_atlas_regions(mut self) -> GafResult<(Self, BTreeMap<u32, GafAtlasRegion>)> {
    // 先按图集聚合包围盒。使用 f64 避免大坐标 + 尺寸在 f32 下向下舍入 1 ULP。
    let mut extents: BTreeMap<u32, (f64, f64, f64, f64)> = BTreeMap::new();
    for element in self.elements.values() {
      let ox = f64::from(element.origin.x);
      let oy = f64::from(element.origin.y);
      let rx = ox + f64::from(element.size.x);
      let ry = oy + f64::from(element.size.y);
      let entry = extents.entry(element.atlas).or_insert((
        f64::INFINITY,
        f64::INFINITY,
        f64::NEG_INFINITY,
        f64::NEG_INFINITY,
      ));
      entry.0 = entry.0.min(ox);
      entry.1 = entry.1.min(oy);
      entry.2 = entry.2.max(rx);
      entry.3 = entry.3.max(ry);
    }

    let mut bounds = BTreeMap::new();
    for (atlas, (min_x, min_y, max_x, max_y)) in extents {
      let x = min_x.floor() as i32;
      let y = min_y.floor() as i32;
      bounds.insert(
        atlas,
        GafAtlasRegion {
          x,
          y,
          width: max_x.ceil() as i32 - x,
          height: max_y.ceil() as i32 - y,
        },
      );
    }

    for element in self.elements.values_mut() {
      let region = bounds
        .get(&element.atlas)
        .ok_or_else(|| GafError::invalid("Invalid preview atlas region."))?;
      if region.x < 0 || region.y < 0 || region.width <= 0 || region.height <= 0 {
        return Err(GafError::invalid("Invalid preview atlas region."));
      }
      let ox = (f64::from(element.origin.x) - f64::from(region.x)) as f32;
      let oy = (f64::from(element.origin.y) - f64::from(region.y)) as f32;
      let (ox, sw) = clamp_element_axis_to_limit(ox, element.size.x, region.width as u32)?;
      let (oy, sh) = clamp_element_axis_to_limit(oy, element.size.y, region.height as u32)?;
      element.origin = Vec2::new(ox, oy);
      element.size = Vec2::new(sw, sh);
    }
    // Preserve the existing cropped projection's diagnostic/parser state.
    self.notices.clear();
    self.state_slots = 0;
    Ok((self, bounds))
  }

  /// Adjust atlas coordinates for a resampled texture while preserving the
  /// element's rendered size (the renderer applies `1 / element.scale`).
  pub fn with_atlas_pixel_scale(&self, factor: f32) -> GafResult<Self> {
    if !factor.is_finite() || factor <= 0.0 || factor > 1.0 {
      return Err(GafError::invalid("Invalid GAF atlas pixel scale."));
    }
    self.clone().into_atlas_pixel_scale(factor)
  }

  /// Rescale an exclusively owned model while retaining all timeline allocations.
  pub fn into_atlas_pixel_scale(mut self, factor: f32) -> GafResult<Self> {
    if !factor.is_finite() || factor <= 0.0 || factor > 1.0 {
      return Err(GafError::invalid("Invalid GAF atlas pixel scale."));
    }
    for element in self.elements.values_mut() {
      element.origin = Vec2::new(element.origin.x * factor, element.origin.y * factor);
      element.size = Vec2::new(element.size.x * factor, element.size.y * factor);
      element.pivot = Vec2::new(element.pivot.x * factor, element.pivot.y * factor);
      element.scale *= factor;
    }
    Ok(self)
  }

  /// Rescale an exclusively owned model for target integer atlas dimensions,
  /// clamping any sub-pixel IEEE-754 `f32` rounding overshoot so every element's
  /// `(origin, size)` stays strictly enclosed inside `[0, width] × [0, height]`
  /// in both `f32` and `f64` arithmetic.
  pub fn into_atlas_pixel_scale_bounded(
    self,
    factor: f32,
    target_dims: &BTreeMap<u32, (u32, u32)>,
  ) -> GafResult<Self> {
    let mut scaled = self.into_atlas_pixel_scale(factor)?;
    for element in scaled.elements.values_mut() {
      let Some(&(width, height)) = target_dims.get(&element.atlas) else {
        return Err(GafError::invalid(format!(
          "Missing scaled atlas {} dimensions for element {}.",
          element.atlas, element.id
        )));
      };
      let (ox, sw) = clamp_element_axis_to_limit(element.origin.x, element.size.x, width)?;
      let (oy, sh) = clamp_element_axis_to_limit(element.origin.y, element.size.y, height)?;
      element.origin = Vec2::new(ox, oy);
      element.size = Vec2::new(sw, sh);
    }
    Ok(scaled)
  }

  /// Verify that every element matches the renderer's exact `Rect2::encloses`
  /// and geometry invariants against the prepared atlas dimensions.
  pub fn validate_atlas_element_bounds(
    &self,
    atlas_dims: &BTreeMap<u32, (u32, u32)>,
  ) -> GafResult<()> {
    for element in self.elements.values() {
      let Some(&(width, height)) = atlas_dims.get(&element.atlas) else {
        return Err(GafError::invalid(format!(
          "GAF element {} references missing atlas {}.",
          element.id, element.atlas
        )));
      };
      if width == 0 || height == 0 {
        return Err(GafError::invalid(format!(
          "GAF atlas {} has zero dimensions ({width}x{height}) for element {}.",
          element.atlas, element.id
        )));
      }
      if !element.scale.is_finite()
        || element.scale <= 0.0
        || !(1.0 / element.scale).is_finite()
        || element.scale9.is_some()
        || !element.origin.x.is_finite()
        || !element.origin.y.is_finite()
        || !element.size.x.is_finite()
        || !element.size.y.is_finite()
        || !element.pivot.x.is_finite()
        || !element.pivot.y.is_finite()
        || element.size.x <= 0.0
        || element.size.y <= 0.0
      {
        return Err(GafError::invalid(format!(
          "GAF element {} has unsupported geometry (atlas={}, origin=({},{}), size=({},{}), scale={}, scale9={}).",
          element.id,
          element.atlas,
          element.origin.x,
          element.origin.y,
          element.size.x,
          element.size.y,
          element.scale,
          element.scale9.is_some(),
        )));
      }
      let end_x = element.origin.x + element.size.x;
      let end_y = element.origin.y + element.size.y;
      if element.origin.x < 0.0
        || element.origin.y < 0.0
        || end_x > width as f32
        || end_y > height as f32
      {
        return Err(GafError::invalid(format!(
          "GAF element {} exceeds atlas {} bounds ({width}x{height}): origin=({:.6},{:.6}), size=({:.6},{:.6}), end=({:.6},{:.6}).",
          element.id,
          element.atlas,
          element.origin.x,
          element.origin.y,
          element.size.x,
          element.size.y,
          end_x,
          end_y,
        )));
      }
    }
    Ok(())
  }

  /// Rebind prepared textures without changing element geometry or playback.
  /// Source PNG metadata is intentionally absent on the new, resident atlases.
  pub fn with_element_atlas_layout(
    &self,
    locations: &BTreeMap<u32, GafElementAtlasLocation>,
  ) -> GafResult<Self> {
    self.clone().into_element_atlas_layout(locations)
  }

  /// Consuming counterpart of [`Self::with_element_atlas_layout`] that avoids
  /// cloning frame and state tables when the model is exclusively owned.
  pub fn into_element_atlas_layout(
    mut self,
    locations: &BTreeMap<u32, GafElementAtlasLocation>,
  ) -> GafResult<Self> {
    if locations.len() != self.elements.len()
      || locations.keys().any(|id| !self.elements.contains_key(id))
    {
      return Err(GafError::invalid("Incomplete GAF element texture layout."));
    }
    let mut atlases = BTreeSet::new();
    for (id, element) in &mut self.elements {
      let location = locations
        .get(id)
        .ok_or_else(|| GafError::invalid("Missing GAF element texture location."))?;
      if !location.origin.x.is_finite()
        || !location.origin.y.is_finite()
        || location.origin.x < 0.0
        || location.origin.y < 0.0
      {
        return Err(GafError::invalid("Invalid GAF element texture location."));
      }
      element.atlas = location.atlas;
      element.origin = location.origin;
      atlases.insert(location.atlas);
    }
    self.atlases = atlases
      .into_iter()
      .map(|id| GafAtlas {
        id,
        scale: 1.0,
        sources: Vec::new(),
      })
      .collect();
    Ok(self)
  }

  /// 抽出某段序列及其可达帧，保留完整的子时间轴（含遮罩与帧动作），
  /// 但丢弃根上的其它动作——背包预览不该把战斗用的图集一并载入。
  pub fn for_sequence(&self, sequence: &str, linkage: &str) -> GafResult<Self> {
    self.for_sequences(&[sequence], linkage)
  }

  /// Keep the union of named actions and all frames reachable from them.
  /// Combat needs several motions from one pet model but must not decode
  /// atlases referenced only by unrelated authored sequences.
  pub fn for_sequences(&self, sequences: &[&str], linkage: &str) -> GafResult<Self> {
    if sequences.is_empty() {
      return Err(GafError::invalid("No GAF sequences were selected."));
    }
    let root = self.by_name(linkage)?;
    let mut retained_sequences = BTreeMap::new();
    let mut reachable: BTreeSet<i32> = BTreeSet::new();
    for name in sequences {
      let range = root
        .sequences
        .get(*name)
        .copied()
        .ok_or_else(|| GafError::invalid("Missing preview sequence."))?;
      if range.start == range.end {
        return Err(GafError::invalid(format!(
          "GAF sequence {name} is an authoring label with no frames."
        )));
      }
      retained_sequences.insert((*name).to_string(), range);
      reachable.extend(range.start..range.end);
    }

    // 从序列区间出发，沿 goto 动作做可达性闭包。
    let mut pending: VecDeque<i32> = reachable.iter().copied().collect();
    while let Some(index) = pending.pop_front() {
      let frame = root
        .frames
        .get(index.max(0) as usize)
        .ok_or_else(|| GafError::invalid("Invalid preview frame target."))?;
      for action in &frame.actions {
        if !matches!(
          action.kind,
          GafActionKind::GotoPlay | GafActionKind::GotoStop
        ) {
          continue;
        }
        let target = GafFrameAddress::decode(
          action.parameters.first().map(String::as_str),
          GafCompatibility::Corrected,
        )?;
        if target < 0 || target >= root.frame_count {
          return Err(GafError::invalid("Invalid preview frame target."));
        }
        let end = if action.kind == GafActionKind::GotoPlay {
          root.frame_count
        } else {
          target + 1
        };
        for frame_index in target..end {
          if reachable.insert(frame_index) {
            pending.push_back(frame_index);
          }
        }
      }
    }

    let frames: Vec<GafFrame> = root
      .frames
      .iter()
      .enumerate()
      .map(|(index, frame)| {
        if reachable.contains(&(index as i32)) {
          frame.clone()
        } else {
          GafFrame::empty()
        }
      })
      .collect();

    // 裁到只留闭包帧引用到的对象（遮罩也算）。
    let mut ids: BTreeSet<u32> = BTreeSet::new();
    for frame in &frames {
      for state in &frame.states {
        ids.insert(state.object);
        if let Some(mask) = state.mask {
          ids.insert(mask);
        }
      }
    }

    let trimmed = GafTimeline {
      id: root.id,
      name: root.name.clone(),
      frame_count: root.frame_count,
      bounds: root.bounds.clone(),
      pivot: root.pivot.clone(),
      encoded_frame_extent: root.encoded_frame_extent,
      frames,
      objects: root
        .objects
        .iter()
        .filter(|(id, _)| ids.contains(id))
        .map(|(id, object)| (*id, *object))
        .collect(),
      names: root
        .names
        .iter()
        .filter(|(_, id)| ids.contains(id))
        .map(|(name, id)| (name.clone(), *id))
        .collect(),
      sequences: retained_sequences,
    };

    let mut preview = Self::empty();
    preview.scale = self.scale;
    preview.fps = self.fps;
    preview.notices = self.notices.clone();
    Self::adopt_timeline(&mut preview, self, &trimmed)?;

    let atlas_ids: BTreeSet<u32> = preview.elements.values().map(|e| e.atlas).collect();
    preview.atlases = self
      .atlases
      .iter()
      .filter(|atlas| atlas_ids.contains(&atlas.id))
      .cloned()
      .collect();

    Ok(preview)
  }

  /// 把一条时间轴及其递归依赖搬进 `preview`。
  ///
  /// 先登记再递归，这样时间轴之间的环会被「已存在即返回」截断。
  fn adopt_timeline(preview: &mut Self, source: &Self, timeline: &GafTimeline) -> GafResult<()> {
    if preview.timelines.contains_key(&timeline.id) {
      return Ok(());
    }
    preview.timelines.insert(timeline.id, timeline.clone());

    for object in timeline.objects.values() {
      match object.kind {
        GafObjectKind::Timeline => {
          let child = source
            .timelines
            .get(&object.reference)
            .ok_or_else(|| GafError::invalid("Unresolved GAF object."))?;
          Self::adopt_timeline(preview, source, child)?;
        }
        GafObjectKind::Sprite => {
          let element = source
            .elements
            .get(&object.reference)
            .ok_or_else(|| GafError::invalid("Unresolved GAF object."))?;
          preview.elements.insert(object.reference, element.clone());
        }
        GafObjectKind::Text => {
          let field = source
            .text_fields
            .get(&object.reference)
            .ok_or_else(|| GafError::invalid("Unresolved GAF object."))?;
          preview.text_fields.insert(object.reference, field.clone());
        }
      }
    }

    Ok(())
  }

  /// 解析官方加载器格式的 JSON。
  pub fn parse(json: &str) -> GafResult<Self> {
    let root: Value =
      serde_json::from_str(json).map_err(|_| GafError::invalid("Malformed GAF JSON."))?;
    Self::from_value(root)
  }

  /// 从已经解码的官方加载器值建模。JSON 入口走这里。
  pub(crate) fn from_value(root: Value) -> GafResult<Self> {
    Self::from_value_control(root, ParseControl { cancelled: None })
  }

  fn source_scale(root: &Value) -> GafResult<f32> {
    let header = get(root, "header")?;
    let legacy = int(header, "versionMajor")? == 3;
    let scale = if legacy {
      let mut candidates: Vec<f32> = Vec::new();
      for tag in as_array(get(root, "tags")?)? {
        let id = tag.get("tagId").and_then(Value::as_i64).unwrap_or(-1);
        if id != 1 && id != 8 {
          continue;
        }
        if let Some(scale) = get(tag, "content")?.get("scale").and_then(Value::as_f64) {
          candidates.push(scale as f32);
        }
      }
      candidates.sort_by(|a, b| {
        (a - 1.0)
          .abs()
          .partial_cmp(&(b - 1.0).abs())
          .unwrap_or(std::cmp::Ordering::Equal)
      });
      candidates.first().copied().unwrap_or(1.0)
    } else {
      as_array(get(header, "scaleValues")?)?
        .first()
        .and_then(Value::as_f64)
        .ok_or_else(|| GafError::invalid("Invalid atlas scale."))? as f32
    };

    if !scale.is_finite() || scale <= 0.0 {
      return Err(GafError::invalid("Invalid atlas scale."));
    }
    Ok(scale)
  }

  fn from_value_control(root: Value, control: ParseControl<'_>) -> GafResult<Self> {
    control.check()?;
    let header = get(&root, "header")?;
    let major = header
      .get("versionMajor")
      .and_then(Value::as_i64)
      .ok_or_else(|| GafError::invalid("Missing or invalid GAF field versionMajor."))?;
    if !(3..=5).contains(&major) {
      return Err(GafError::invalid("Unsupported GAF version."));
    }
    let legacy = major == 3;

    let mut model = Self::empty();

    // 老版本没有全局缩放，改为从图集标签上取；多个候选时取最接近 1 的。
    model.scale = Self::source_scale(&root)?;

    if legacy {
      // 老资产只有一个隐式根时间轴。
      let mut synthesized = Map::new();
      synthesized.insert("id".to_string(), Value::from(0));
      synthesized.insert("linkageName".to_string(), Value::from("root"));
      synthesized.insert(
        "animationFrameCount".to_string(),
        header
          .get("framesCount")
          .cloned()
          .ok_or_else(|| GafError::invalid("Missing GAF field framesCount."))?,
      );
      synthesized.insert(
        "boundingBox".to_string(),
        header
          .get("frameSize")
          .cloned()
          .ok_or_else(|| GafError::invalid("Missing GAF field frameSize."))?,
      );
      synthesized.insert(
        "pivotPoint".to_string(),
        header
          .get("pivot")
          .cloned()
          .ok_or_else(|| GafError::invalid("Missing GAF field pivot."))?,
      );
      synthesized.insert(
        "tags".to_string(),
        root
          .get("tags")
          .cloned()
          .ok_or_else(|| GafError::invalid("Missing GAF field tags."))?,
      );
      model.read_timeline(&Value::Object(synthesized), control)?;
    } else {
      for tag in as_array(get(&root, "tags")?)? {
        control.check()?;
        let id = int(tag, "tagId")?;
        match id {
          13 => model.read_timeline(get(tag, "content")?, control)?,
          9 => model.fps = int(get(tag, "content")?, "fps")?,
          1 | 8 => model.read_atlas(get(tag, "content")?, control)?,
          0 => {}
          _ => {
            return Err(GafError::invalid(format!(
              "Unsupported top-level GAF tag {id}."
            )))
          }
        }
      }
    }

    model.finish_and_validate()
  }

  pub(crate) fn new_direct(scale: f32) -> GafResult<Self> {
    if !scale.is_finite() || scale <= 0.0 {
      return Err(GafError::invalid("Invalid atlas scale."));
    }
    let mut model = Self::empty();
    model.scale = scale;
    Ok(model)
  }

  pub(crate) fn set_fps_direct(&mut self, fps: i32) {
    self.fps = fps;
  }

  pub(crate) fn push_atlas_direct(&mut self, parsed: GafAtlas) -> GafResult<()> {
    match self.atlases.iter().find(|existing| existing.id == parsed.id) {
      Some(existing) if existing != &parsed => {
        Err(GafError::invalid("Conflicting duplicate GAF atlas."))
      }
      Some(_) => Ok(()),
      None => {
        self.atlases.push(parsed);
        Ok(())
      }
    }
  }

  pub(crate) fn insert_element_direct(&mut self, parsed: GafElement) -> GafResult<()> {
    match self.elements.get(&parsed.id) {
      Some(existing) if existing != &parsed => {
        Err(GafError::invalid("Conflicting duplicate GAF element."))
      }
      Some(_) => Ok(()),
      None => {
        self.elements.insert(parsed.id, parsed);
        Ok(())
      }
    }
  }

  pub(crate) fn insert_text_field_direct(&mut self, id: u32, field: Value) -> GafResult<()> {
    match self.text_fields.get(&id) {
      Some(existing) if existing != &field => {
        Err(GafError::invalid("Conflicting duplicate GAF text field."))
      }
      Some(_) => Ok(()),
      None => {
        self.text_fields.insert(id, field);
        Ok(())
      }
    }
  }

  pub(crate) fn charge_state_slots_direct(
    &mut self,
    count: usize,
    timeline_id: u32,
  ) -> GafResult<()> {
    self.state_slots += count as i64;
    if self.state_slots > 1_000_000 {
      return Err(GafError::invalid(format!(
        "Expanded GAF display states exceed budget ({} slots in timeline {timeline_id}).",
        self.state_slots
      )));
    }
    Ok(())
  }

  pub(crate) fn push_notice_direct(&mut self, notice: GafModelNotice) {
    self.notices.push(notice);
  }

  pub(crate) fn insert_timeline_direct(&mut self, timeline: GafTimeline) -> GafResult<()> {
    if self.timelines.contains_key(&timeline.id) {
      return Err(GafError::invalid("Duplicate GAF timeline."));
    }
    self.timelines.insert(timeline.id, timeline);
    Ok(())
  }

  pub(crate) fn into_atlases_direct(self) -> Vec<GafAtlas> {
    self.atlases
  }

  pub(crate) fn finish_and_validate(mut self) -> GafResult<Self> {
    if self.fps <= 0 || self.timelines.is_empty() {
      return Err(GafError::invalid("Incomplete GAF asset."));
    }

    // 引用完整性：对象必须能解析，状态引用的对象/遮罩必须在同一时间轴内。
    for timeline in self.timelines.values() {
      for object in timeline.objects.values() {
        let resolved = match object.kind {
          GafObjectKind::Timeline => self.timelines.contains_key(&object.reference),
          GafObjectKind::Sprite => self.elements.contains_key(&object.reference),
          GafObjectKind::Text => self.text_fields.contains_key(&object.reference),
        };
        if !resolved {
          return Err(GafError::invalid("Unresolved GAF object."));
        }
      }
      for (frame_index, frame) in timeline.frames.iter().enumerate() {
        for state in &frame.states {
          if !timeline.objects.contains_key(&state.object) {
            return Err(GafError::invalid("Unresolved display object/mask."));
          }
          if let Some(mask) = state.mask {
            match timeline.objects.get(&mask) {
              Some(object) if object.mask => {}
              // Official GAFTimeLine applies a mask only when its local
              // object exists. Retain the sourced reference and report
              // recovery; draw() follows that same conditional.
              None => self.notices.push(GafModelNotice::MissingMask {
                timeline: timeline.id,
                frame: frame_index,
                object: state.object,
                mask,
              }),
              Some(_) => {
                return Err(GafError::invalid(
                  "Mask reference points to a non-mask object.",
                ))
              }
            }
          }
        }
      }
    }

    Ok(self)
  }

  /// 读一个图集标签。缩放不匹配的图集会被整块忽略。
  fn read_atlas(&mut self, content: &Value, control: ParseControl<'_>) -> GafResult<()> {
    control.check()?;
    let scale = number(content, "scale")?;
    if scale != self.scale {
      return Ok(());
    }

    for atlas in as_array(get(content, "atlases")?)? {
      control.check()?;
      let id = uint(atlas, "id")?;
      let mut sources = Vec::new();
      for source in as_array(get(atlas, "sources")?)? {
        sources.push((string(source, "source")?, number(source, "csf")?));
      }
      let parsed = GafAtlas { id, scale, sources };
      match self.atlases.iter().find(|existing| existing.id == id) {
        Some(existing) if existing != &parsed => {
          return Err(GafError::invalid("Conflicting duplicate GAF atlas."));
        }
        Some(_) => {}
        None => self.atlases.push(parsed),
      }
    }

    for element in as_array(get(content, "elements")?)? {
      control.check()?;
      let id = uint(element, "elementAtlasId")?;
      let scale9 = if optional_flag(element, "hasScale9Grid")? {
        Some(
          element
            .get("scale9GridRect")
            .cloned()
            .ok_or_else(|| GafError::invalid("Missing GAF field scale9GridRect."))?,
        )
      } else {
        None
      };
      let parsed = GafElement {
        id,
        atlas: uint(element, "atlasId")?,
        scale: number(element, "scale")?,
        origin: point(element, "origin")?,
        size: point(element, "size")?,
        pivot: point(element, "pivot")?,
        scale9,
      };
      match self.elements.get(&id) {
        Some(existing) if existing != &parsed => {
          return Err(GafError::invalid("Conflicting duplicate GAF element."));
        }
        Some(_) => {}
        None => {
          self.elements.insert(id, parsed);
        }
      }
    }

    Ok(())
  }

  /// 读一条时间轴标签。
  fn read_timeline(&mut self, content: &Value, control: ParseControl<'_>) -> GafResult<()> {
    control.check()?;
    let timeline_id = uint(content, "id")?;
    let count = int(content, "animationFrameCount")?;
    if !(1..=100_000).contains(&count) {
      return Err(GafError::invalid("Invalid timeline length."));
    }

    let mut objects: BTreeMap<u32, GafObject> = BTreeMap::new();
    let mut names: BTreeMap<String, u32> = BTreeMap::new();
    let mut sequences: BTreeMap<String, GafSequence> = BTreeMap::new();
    let mut frames = vec![GafFrame::empty(); count as usize];
    let mut encoded_extent = 0;

    for tag in as_array(get(content, "tags")?)? {
      control.check()?;
      let kind = int(tag, "tagId")?;
      if kind == 0 {
        continue;
      }
      let value = get(tag, "content")?;
      match kind {
        1 | 8 => self.read_atlas(value, control)?,
        2 | 3 | 10 | 11 => {
          let masked = kind == 2 || kind == 11;
          for object in as_array(value)? {
            let id = uint(object, "objectId")?;
            let code = match object.get("type") {
              Some(kind_value) => as_i32(kind_value)?,
              None => 0,
            };
            if objects.contains_key(&id) {
              return Err(GafError::invalid("Duplicate GAF object."));
            }
            objects.insert(
              id,
              GafObject {
                id,
                reference: uint(object, "elementAtlasIdRef")?,
                kind: GafObjectKind::from_code(code)?,
                mask: masked,
              },
            );
          }
        }
        4 | 12 => {
          // 帧记录是增量流：先累积状态表，再落成该帧的快照。
          let mut states: BTreeMap<u32, GafState> = BTreeMap::new();
          for record in as_array(value)? {
            control.check()?;
            let index = int(record, "frame")? - 1;
            if index < 0 || index >= count {
              return Err(GafError::invalid("Frame outside timeline."));
            }
            encoded_extent = encoded_extent.max(index + 1);

            if let Some(Value::Array(changes)) = record.get("state") {
              for change in changes {
                let parsed = self.read_state(change, control)?;
                if parsed.alpha == 0.0 {
                  states.remove(&parsed.object);
                } else {
                  states.insert(parsed.object, parsed);
                }
              }
            }

            let mut actions = Vec::new();
            if let Some(Value::Array(list)) = record.get("actions") {
              for action in list {
                let kind = GafActionKind::from_code(int(action, "type")?)?;
                let scope = string(action, "scope")?;
                let mut parameters = Vec::new();
                for parameter in as_array(get(action, "params")?)? {
                  let parameter = parameter
                    .as_str()
                    .ok_or_else(|| GafError::invalid("Expected a GAF action parameter string."))?;
                  parameters.push(parameter.to_string());
                }
                actions.push(GafAction {
                  kind,
                  scope,
                  parameters,
                });
              }
            }

            self.state_slots += states.len() as i64;
            if self.state_slots > 1_000_000 {
              return Err(GafError::invalid(format!(
                "Expanded GAF display states exceed budget ({} slots in timeline {timeline_id}).",
                self.state_slots
              )));
            }

            let slot = frames
              .get_mut(index as usize)
              .ok_or_else(|| GafError::invalid("Frame outside timeline."))?;
            *slot = GafFrame::new(states.values().cloned().collect(), actions);
          }
        }
        5 => {
          for entry in as_array(value)? {
            let name = string(entry, "name")?;
            let replacement = uint(entry, "objectId")?;
            if let Some(previous) = names.insert(name.clone(), replacement) {
              self.notices.push(GafModelNotice::ReplacedObjectName {
                timeline: uint(content, "id")?,
                name,
                previous,
                replacement,
              });
            }
          }
        }
        6 => {
          for entry in as_array(value)? {
            let id = string(entry, "id")?;
            let start = int(entry, "start")? - 1;
            let end = int(entry, "end")?;
            // Official pet 1886 includes translated authoring labels such
            // as 呼吸 [1, 0] immediately before the playable IDLE [1, 5].
            // Preserve those empty half-open ranges without treating them
            // as animations; reversed and out-of-bounds ranges still fail.
            if start < 0 || end < start || end > count {
              return Err(GafError::invalid(format!(
                "Invalid sequence {id}: start={} end={end} timeline_frames={count}.",
                start + 1
              )));
            }
            if sequences.contains_key(&id) {
              return Err(GafError::invalid("Duplicate GAF sequence."));
            }
            sequences.insert(id, GafSequence { start, end });
          }
        }
        7 => {
          for field in as_array(value)? {
            let id = uint(field, "id")?;
            match self.text_fields.get(&id) {
              Some(existing) if existing != field => {
                return Err(GafError::invalid("Conflicting duplicate GAF text field."));
              }
              Some(_) => {}
              None => {
                self.text_fields.insert(id, field.clone());
              }
            }
          }
        }
        9 => self.fps = int(value, "fps")?,
        13 => self.read_timeline(value, control)?,
        _ => return Err(GafError::invalid(format!("Unknown GAF tag {kind}."))),
      }
    }

    let timeline = GafTimeline {
      id: uint(content, "id")?,
      name: content
        .get("linkageName")
        .and_then(Value::as_str)
        .map(str::to_owned),
      frame_count: count,
      bounds: content
        .get("boundingBox")
        .cloned()
        .ok_or_else(|| GafError::invalid("Missing GAF field boundingBox."))?,
      pivot: content
        .get("pivotPoint")
        .cloned()
        .ok_or_else(|| GafError::invalid("Missing GAF field pivotPoint."))?,
      objects,
      names,
      sequences,
      frames,
      encoded_frame_extent: encoded_extent,
    };
    if self.timelines.contains_key(&timeline.id) {
      return Err(GafError::invalid("Duplicate GAF timeline."));
    }
    self.timelines.insert(timeline.id, timeline);

    Ok(())
  }

  /// 读一条显示状态。矩阵的平移分量在这里乘以全局缩放。
  fn read_state(&self, state: &Value, control: ParseControl<'_>) -> GafResult<GafState> {
    control.check()?;
    let alpha = number(state, "alpha")?;
    let matrix = get(state, "matrix")?;

    let mut color = GafColor {
      mult: Vec4::new(1.0, 1.0, 1.0, alpha),
      offset: Vec4::ZERO,
    };
    // Official normalized JSON omits false optional state flags in older captures.
    if optional_flag(state, "hasColorTransform")? {
      let transform = get(state, "colorTransform")?;
      // 注意 alpha 取自外层，colorTransform 里的 alphaMultiplier 被忽略；
      // alphaOffset 也只进偏移分量。这是官方行为。
      color = GafColor {
        mult: Vec4::new(
          number(transform, "redMultiplier")?,
          number(transform, "greenMultiplier")?,
          number(transform, "blueMultiplier")?,
          alpha,
        ),
        offset: Vec4::new(
          number(transform, "redOffset")?,
          number(transform, "greenOffset")?,
          number(transform, "blueOffset")?,
          number(transform, "alphaOffset")?,
        ),
      };
    }

    let mut filters = Vec::new();
    if optional_flag(state, "hasEffect")? {
      for filter in as_array(get(state, "effect")?)? {
        let kind = GafFilterKind::from_code(int(filter, "type")?)?;
        let parameters = filter
          .get(kind.key())
          .cloned()
          .ok_or_else(|| GafError::invalid("Unknown filter."))?;
        filters.push(GafFilter::new(kind, parameters));
      }
    }

    Ok(GafState {
      object: uint(state, "objectIdRef")?,
      depth: int(state, "depth")?,
      alpha,
      matrix: Mat3x2::new(
        number(matrix, "a")?,
        number(matrix, "b")?,
        number(matrix, "c")?,
        number(matrix, "d")?,
        number(matrix, "tx")? * self.scale,
        number(matrix, "ty")? * self.scale,
      ),
      color,
      mask: if optional_flag(state, "hasMask")? {
        Some(read_mask(get(state, "maskObjectIdRef")?)?)
      } else {
        None
      },
      filters,
    })
  }
}

/// 遮罩引用。官方 JSON 里 tag 4 会把它包一层，tag 12 和本仓库的解码器则是平铺的。
fn read_mask(value: &Value) -> GafResult<u32> {
  if value.is_object() {
    as_u32(get(value, "maskObjectIdRef")?)
  } else {
    as_u32(value)
  }
}

/// 取字段。
fn get<'a>(value: &'a Value, key: &str) -> GafResult<&'a Value> {
  value
    .get(key)
    .ok_or_else(|| GafError::invalid(format!("Missing GAF field {key}.")))
}

/// 取数组。
fn as_array(value: &Value) -> GafResult<&[Value]> {
  value
    .as_array()
    .map(Vec::as_slice)
    .ok_or_else(|| GafError::invalid("Expected a GAF array."))
}

/// 取整数。
fn as_i32(value: &Value) -> GafResult<i32> {
  value
    .as_i64()
    .and_then(|raw| i32::try_from(raw).ok())
    .ok_or_else(|| GafError::invalid("Expected a GAF integer."))
}

/// 取无符号整数。
fn as_u32(value: &Value) -> GafResult<u32> {
  value
    .as_u64()
    .and_then(|raw| u32::try_from(raw).ok())
    .ok_or_else(|| GafError::invalid("Expected a GAF integer."))
}

/// 按字段名取整数。
fn int(value: &Value, key: &str) -> GafResult<i32> {
  as_i32(get(value, key)?)
}

/// 按字段名取无符号整数。
fn uint(value: &Value, key: &str) -> GafResult<u32> {
  as_u32(get(value, key)?)
}

/// 按字段名取浮点。整数也能取。
fn number(value: &Value, key: &str) -> GafResult<f32> {
  let raw = get(value, key)?
    .as_f64()
    .ok_or_else(|| GafError::invalid(format!("Expected a GAF number in {key}.")))?;
  let number = raw as f32;
  if !number.is_finite() {
    return Err(GafError::invalid(format!(
      "GAF number in {key} is outside the finite f32 range."
    )));
  }
  Ok(number)
}

/// 按字段名取字符串。
fn string(value: &Value, key: &str) -> GafResult<String> {
  get(value, key)?
    .as_str()
    .map(str::to_owned)
    .ok_or_else(|| GafError::invalid("Expected a GAF string."))
}

/// 按字段名取点。
fn point(value: &Value, key: &str) -> GafResult<Vec2> {
  let source = get(value, key)?;
  Ok(Vec2::new(number(source, "x")?, number(source, "y")?))
}

/// 布尔标志。既接受 `true`/`false`，也接受非零数——
/// 官方 JSON 两处都用过，归档夹具的规范化形式也保留了两种写法。
fn flag(value: &Value, key: &str) -> GafResult<bool> {
  match get(value, key)? {
    Value::Bool(flag) => Ok(*flag),
    Value::Number(raw) => raw
      .as_i64()
      .map(|number| number != 0)
      .ok_or_else(|| GafError::invalid(format!("Invalid numeric GAF flag in {key}."))),
    _ => Err(GafError::invalid(format!(
      "Expected a boolean GAF flag in {key}."
    ))),
  }
}

/// Official legacy JSON omits optional flags when false; wrong types still remain parse errors.
fn optional_flag(value: &Value, key: &str) -> GafResult<bool> {
  match value.get(key) {
    None => Ok(false),
    Some(_) => flag(value, key),
  }
}

/// Maximum sub-pixel rounding overshoot tolerated when clamping scaled/cropped
/// element coordinates back inside integer atlas dimensions. Genuine out-of-bounds
/// geometry (e.g. an element sticking out by pixels) still fails validation.
const MAX_SUBPIXEL_CLAMP_OVERSHOOT: f64 = 1e-2;

/// Clamp tiny IEEE-754 `f32` rounding overshoot on a single axis so both
/// `origin + size <= limit as f32` (matching Godot `Rect2::encloses`) and
/// `f64::from(origin) + f64::from(size) <= f64::from(limit)` (matching integer
/// slice-rect calculation) hold without silently accepting genuine out-of-bounds
/// geometry.
fn clamp_element_axis_to_limit(origin: f32, size: f32, limit: u32) -> GafResult<(f32, f32)> {
  if !origin.is_finite() || !size.is_finite() || size <= 0.0 || limit == 0 || origin < 0.0 {
    return Err(GafError::invalid(format!(
      "Invalid GAF element axis bounds (origin={origin}, size={size}, limit={limit})."
    )));
  }
  let origin = if origin == 0.0 { 0.0 } else { origin };
  let limit_f = limit as f32;
  let limit_d = f64::from(limit);
  if origin + size <= limit_f && f64::from(origin) + f64::from(size) <= limit_d {
    return Ok((origin, size));
  }
  let overshoot = (f64::from(origin) + f64::from(size)) - limit_d;
  if overshoot > MAX_SUBPIXEL_CLAMP_OVERSHOOT {
    return Err(GafError::invalid(format!(
      "GAF element exceeds atlas limit {limit} by {overshoot:.6}px (origin={origin}, size={size})."
    )));
  }
  let mut adjusted_origin = (limit_f - size).min(origin).max(0.0);
  while adjusted_origin > 0.0
    && (adjusted_origin + size > limit_f || f64::from(adjusted_origin) + f64::from(size) > limit_d)
  {
    adjusted_origin = f32::from_bits(adjusted_origin.to_bits().saturating_sub(1));
  }
  let mut adjusted_size = size;
  while adjusted_size > 0.0
    && (adjusted_origin + adjusted_size > limit_f
      || f64::from(adjusted_origin) + f64::from(adjusted_size) > limit_d)
  {
    adjusted_size = f32::from_bits(adjusted_size.to_bits().saturating_sub(1));
  }
  if adjusted_size <= 0.0
    || adjusted_origin + adjusted_size > limit_f
    || f64::from(adjusted_origin) + f64::from(adjusted_size) > limit_d
  {
    return Err(GafError::invalid(format!(
      "Unable to clamp GAF element within atlas limit {limit} (origin={origin}, size={size})."
    )));
  }
  Ok((adjusted_origin, adjusted_size))
}
