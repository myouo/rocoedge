//! 时间轴指令的有界解释器：没有墙钟，没有播放任务。
//!
//! 全部状态是纯 CPU 的，不含任何引擎对象，因此可以脱离 Godot 与归档的官方 JS
//! 实现逐帧对照。
//!
//! **与 C# 版的唯一结构性差异**：C# 的 `GafInstance` 是引用类型，父子互相持有
//! 指针；这里改成竞技场——实例统一放在 [`GafRuntime::instances`] 里，父子关系
//! 存下标。原因是 `Rc<RefCell<_>>` 会把借用检查推迟到运行期，而本工作区禁止
//! `unwrap`/`panic`，一次 `borrow_mut` 撞车就会变成生产环境的崩溃。下标方案把
//! 别名冲突挡在编译期。语义逐条对齐，`Schedule`/`Tick` 的可见顺序也照抄。

use std::cell::OnceCell;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::compat::{GafCompatibility, GafFrameAddress};
use crate::display::{GafDisplayContent, GafDisplayNode, GafDisplayNodeContent};
use crate::error::{GafError, GafResult};
use crate::math::Mat3x2;
use crate::model::{
  GafAction, GafActionKind, GafColor, GafElement, GafFilter, GafFrame, GafModel, GafObject,
  GafObjectKind, GafState, GafTimeline,
};

/// Small assets retain the old minimum work budget; larger trees may initialize
/// their many distinct child timelines in one frame.
const MIN_ACTION_BUDGET: i32 = 256;

/// A goto/play cycle must stop before it can exhaust the call stack.
const ACTION_DEPTH_LIMIT: usize = 64;

/// 实例图预算。上下文采样把每个 GAF 无法表达的 placement 换成一条替换时间线，
/// 官方资源量级的特效（例如 3103）在采样后可达数千个实例，最大的实测资源
/// （1540）需要 8193；预算仍须挡住递归或指数展开，因此保留一层采样替换的
/// 有界余量，但不随输入增长。
const INSTANCE_BUDGET: i32 = 16384;
/// 单帧显示遍历预算。与实例图预算分离：替换时间线会增加实例，但不放大一帧内
/// 实际绘制的节点数。
const DISPLAY_BUDGET: usize = 4096;

fn action_budget_for_instances(count: usize) -> i32 {
  // A newly active child may be primed and then visited by the scheduler in one tick.
  MIN_ACTION_BUDGET.max((count.min(INSTANCE_BUDGET as usize) as i32).saturating_mul(2))
}

/// 定义嵌套深度上限。
const ANCESTRY_LIMIT: usize = 32;

/// 帧事件。
#[derive(Debug, Clone, PartialEq)]
pub struct GafFrameEvent {
  /// 触发实例的路径。
  pub path: String,
  /// 触发时的显示帧。
  pub frame: i32,
  /// 首个参数，缺省为空串。
  pub name: String,
  /// 原始动作。
  pub action: GafAction,
}

/// 遮罩状态。
#[derive(Debug, Clone, PartialEq)]
pub struct GafMaskState {
  /// 遮罩对象路径。
  pub path: String,
  /// 遮罩元素。
  pub element: GafElement,
  /// 遮罩的世界变换。
  pub transform: Mat3x2,
}

/// 一个待绘制的条目。
#[derive(Debug, Clone, PartialEq)]
pub struct GafDrawItem {
  /// 路径。
  pub path: String,
  /// 显示对象。
  pub object: GafObject,
  /// 世界变换。
  pub transform: Mat3x2,
  /// 级联后的颜色。
  pub color: GafColor,
  /// 自身滤镜在前、继承的在后。
  pub filters: Vec<GafFilter>,
  /// 生效的遮罩链。
  pub masks: Vec<GafMaskState>,
}

/// 竞技场中的实例句柄。
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct GafInstanceId(usize);

/// 播放实例的内部状态。
#[derive(Debug, Clone)]
struct Instance {
  /// 指向的时间轴定义 ID。
  definition: u32,
  /// 路径，形如 `Spirit/144`。
  path: String,
  /// 父实例。
  parent: Option<usize>,
  /// 子实例，按显示对象 ID。
  children: BTreeMap<u32, usize>,
  /// 播放区间起点（含）。
  start: i32,
  /// 播放区间终点（不含）。
  end: i32,
  /// 是否已经做过首次 `flash_goto`。
  started: bool,
  /// 游标。
  current_frame: i32,
  /// 已经落到画面上的帧。`-1` 表示还没画过。
  showing_frame: i32,
  /// 是否在推进。
  running: bool,
  /// 到头后是否回绕。
  looped: bool,
  /// 是否倒放。
  reversed: bool,
  /// 是否在调度表里。
  scheduled: bool,
  /// 是否已登记进 `GafRuntime::scheduled` 列表，避免 O(N) `contains` 扫描。
  in_scheduled_list: bool,
  /// 是否在激活树里。
  active: bool,
}

impl Instance {
  /// 是否停在区间末端。
  fn last(&self) -> bool {
    if self.reversed {
      self.current_frame == self.start
    } else {
      self.current_frame == self.end - 1
    }
  }
}

/// 一次播放的运行时。
pub struct GafRuntime {
  model: Rc<GafModel>,
  compatibility: GafCompatibility,
  instances: Vec<Instance>,
  root: usize,
  scheduled: Vec<usize>,
  /// `tick` 复用的调度快照缓冲，避免每拍堆分配。
  scheduled_scratch: Vec<usize>,
  events: Vec<GafFrameEvent>,
  action_budget: i32,
  action_depth: usize,
  revision: i64,
  composite_display: bool,
}

impl GafRuntime {
  /// 建树并准备播放。
  ///
  /// 定义递归或实例数超预算都会在这里失败，和 C# 在构造期抛异常的位置一致。
  pub fn new(
    model: Rc<GafModel>,
    linkage: &str,
    compatibility: GafCompatibility,
  ) -> GafResult<Self> {
    let root_definition = model.by_name(linkage)?;
    let mut instances = Vec::new();
    let mut constructed = 0;
    let mut ancestry = Vec::with_capacity(ANCESTRY_LIMIT);
    let root = build_instance(
      &model,
      &mut instances,
      &mut constructed,
      root_definition,
      linkage.to_string(),
      None,
      &mut ancestry,
    )?;

    let action_budget = action_budget_for_instances(instances.len());
    let composite_display = if matches!(
      model.filter_policy(),
      crate::GafFilterPolicy::SourceOrdered(_)
    ) {
      true
    } else {
      let mut checked_defs = BTreeSet::new();
      instances
        .iter()
        .filter(|instance| checked_defs.insert(instance.definition))
        .filter_map(|instance| model.timelines().get(&instance.definition))
        .any(|timeline| {
          timeline
            .objects
            .values()
            .any(|object| object.mask && object.kind == GafObjectKind::Timeline)
            || timeline
              .frames
              .iter()
              .flat_map(|frame| &frame.states)
              .any(|state| {
                state.mask.is_some()
                  && timeline
                    .objects
                    .get(&state.object)
                    .is_some_and(|object| object.mask)
              })
            || timeline
              .frames
              .iter()
              .flat_map(|frame| &frame.states)
              .flat_map(|state| &state.filters)
              .any(|filter| {
                matches!(
                  filter.kind,
                  crate::GafFilterKind::SourceBlend(crate::GafSourceBlend {
                    scope: crate::GafSourceBlendScope::IsolatedGroup,
                    ..
                  }) | crate::GafFilterKind::SourceBlend(crate::GafSourceBlend {
                    mode: crate::GafSourceBlendMode::HardLight,
                    ..
                  })
                )
              })
        })
    };
    Ok(Self {
      model,
      compatibility,
      instances,
      root,
      scheduled: Vec::new(),
      scheduled_scratch: Vec::new(),
      events: Vec::new(),
      action_budget,
      action_depth: 0,
      revision: 0,
      composite_display,
    })
  }

  /// 求值策略。
  pub fn compatibility(&self) -> GafCompatibility {
    self.compatibility
  }

  /// 资产定义。
  pub fn model(&self) -> &GafModel {
    &self.model
  }

  /// 根实例。
  pub fn root(&self) -> GafInstanceId {
    GafInstanceId(self.root)
  }

  /// 本拍产生的事件。
  pub fn events(&self) -> &[GafFrameEvent] {
    &self.events
  }

  /// 播放世代。每次 `play`/`stop`/`tick` 自增。
  pub fn revision(&self) -> i64 {
    self.revision
  }

  /// 开始一段动作。
  ///
  /// `Corrected` 下会重置整棵树——新动作是新的播放生命周期，不该继承上一段
  /// 动作遗留的停止子调度；`OfficialReference` 保留这份遗留，因为官方就是
  /// 这么做的。
  pub fn play(&mut self, sequence: Option<&str>) -> GafResult<()> {
    if let Some(name) = sequence {
      let definition_id = self.instance(self.root)?.definition;
      let range = self
        .model
        .timelines()
        .get(&definition_id)
        .and_then(|definition| definition.sequences.get(name))
        .ok_or_else(|| GafError::invalid(format!("Unknown GAF sequence {name:?}.")))?;
      if range.start >= range.end {
        return Err(GafError::invalid(format!(
          "Empty GAF sequence {name:?} cannot be played."
        )));
      }
    }

    self.events.clear();
    self.action_budget = self.action_budget_limit();
    if self.compatibility == GafCompatibility::Corrected {
      self.clear_scheduled();
      self.reset_playback_tree(self.root);
    }
    self.stop_at(self.root, true);
    self.apply_looped(self.root, true, true);
    match sequence {
      Some(name) => self.start_sequence(self.root, name)?,
      None => self.start_all(self.root)?,
    }
    self.revision += 1;
    Ok(())
  }

  /// 停止整棵树。
  pub fn stop(&mut self) {
    self.stop_at(self.root, true);
    if self.compatibility == GafCompatibility::Corrected {
      self.clear_scheduled();
    }
    self.events.clear();
    self.revision += 1;
  }

  fn clear_scheduled(&mut self) {
    for index in self.scheduled.drain(..) {
      if let Some(instance) = self.instances.get_mut(index) {
        instance.in_scheduled_list = false;
      }
    }
  }

  /// 推进一拍。
  ///
  /// 遍历的是调度表的**快照**：本拍内新登记的子实例从下一拍才开始推进。
  /// 这与官方的「新子实例立刻做一次初始 flashStart，调度下一拍再生效」一致。
  pub fn tick(&mut self) -> GafResult<()> {
    self.events.clear();
    self.action_budget = self.action_budget_limit();
    let mut snapshot = std::mem::take(&mut self.scheduled_scratch);
    snapshot.clear();
    snapshot.extend_from_slice(&self.scheduled);
    let mut outcome = Ok(());
    for &index in &snapshot {
      let ready = self
        .instances
        .get(index)
        .is_some_and(|instance| instance.scheduled)
        && self.in_active_tree(index);
      if ready {
        if let Err(error) = self.step(index) {
          outcome = Err(error);
          break;
        }
      }
    }
    self.scheduled_scratch = snapshot;
    outcome?;
    self.revision += 1;
    Ok(())
  }

  /// Explicit flat projection, in depth/object order. It cannot represent a
  /// timeline mask; production playback consumes `display_content` instead.
  pub fn draw_list(&self) -> GafResult<Vec<GafDrawItem>> {
    let mut output = Vec::new();
    self.draw(
      self.root,
      Mat3x2::IDENTITY,
      GafColor::IDENTITY,
      &[],
      &[],
      &mut output,
    )?;
    Ok(output)
  }

  /// Read the already evaluated tree without advancing or dispatching events.
  /// The fast path performs exactly the existing flat collection.
  pub fn display_content(&self) -> GafResult<GafDisplayContent> {
    if !self.composite_display || !self.needs_composition(self.root)? {
      return self.draw_list().map(GafDisplayContent::Flat);
    }
    let instance = self.instance(self.root)?;
    let mut remaining = DISPLAY_BUDGET;
    Ok(GafDisplayContent::Composite(GafDisplayNode {
      path: instance.path.clone(),
      transform: Mat3x2::IDENTITY,
      color: GafColor::IDENTITY,
      filters: Vec::new(),
      mask: None,
      content: GafDisplayNodeContent::Group(self.display_children(self.root, 0, &mut remaining)?),
    }))
  }

  fn needs_composition(&self, index: usize) -> GafResult<bool> {
    let instance = self.instance(index)?;
    let definition = self
      .model
      .timelines()
      .get(&instance.definition)
      .ok_or_else(|| GafError::invalid("Composite timeline definition is absent."))?;
    let states = showing_states(definition, instance.showing_frame);
    let state_index = OnceCell::new();
    for state in states {
      if state.alpha + state.color.offset.w <= 0.0 {
        continue;
      }
      let object = definition
        .objects
        .get(&state.object)
        .ok_or_else(|| GafError::invalid("Composite display object is absent."))?;
      if object.mask {
        continue;
      }
      if state.filters.iter().any(|filter| match filter.kind {
        crate::GafFilterKind::SourceBlend(blend) => {
          blend.scope == crate::GafSourceBlendScope::IsolatedGroup
            || blend.mode == crate::GafSourceBlendMode::HardLight
        }
        _ => matches!(
          self.model.filter_policy(),
          crate::GafFilterPolicy::SourceOrdered(_)
        ),
      }) {
        return Ok(true);
      }
      if let Some(mask) = state.mask.and_then(|id| definition.objects.get(&id)) {
        if mask.kind == GafObjectKind::Timeline
          || state_index
            .get_or_init(|| FrameStateIndex::new(states))
            .single(mask.id)?
            .mask
            .is_some()
        {
          return Ok(true);
        }
      }
      if let Some(child) = instance.children.get(&object.id) {
        if self.needs_composition(*child)? {
          return Ok(true);
        }
      }
    }
    Ok(false)
  }

  fn display_children(
    &self,
    index: usize,
    depth: usize,
    remaining: &mut usize,
  ) -> GafResult<Vec<GafDisplayNode>> {
    let instance = self.instance(index)?;
    let definition = self
      .model
      .timelines()
      .get(&instance.definition)
      .ok_or_else(|| GafError::invalid("Composite timeline definition is absent."))?;
    let Some(frame) = showing_frame(definition, instance.showing_frame) else {
      return Ok(Vec::new());
    };
    let mut children = Vec::with_capacity(frame.states.len());
    let state_index = OnceCell::new();
    for state in frame.ordered_states() {
      let object = definition
        .objects
        .get(&state.object)
        .ok_or_else(|| GafError::invalid("Composite display object is absent."))?;
      if object.mask || state.alpha + state.color.offset.w <= 0.0 {
        continue;
      }
      children.push(self.display_node(index, state, depth + 1, remaining, &state_index)?);
    }
    Ok(children)
  }

  fn display_node<'a>(
    &'a self,
    index: usize,
    state: &GafState,
    depth: usize,
    remaining: &mut usize,
    state_index: &OnceCell<FrameStateIndex<'a>>,
  ) -> GafResult<GafDisplayNode> {
    if depth >= ANCESTRY_LIMIT || *remaining == 0 {
      return Err(GafError::invalid(
        "Composite display tree exceeds its node/depth budget.",
      ));
    }
    *remaining -= 1;
    let instance = self.instance(index)?;
    let definition = self
      .model
      .timelines()
      .get(&instance.definition)
      .ok_or_else(|| GafError::invalid("Composite timeline definition is absent."))?;
    let object = definition
      .objects
      .get(&state.object)
      .ok_or_else(|| GafError::invalid("Composite display object is absent."))?;
    let content = match object.kind {
      GafObjectKind::Sprite => GafDisplayNodeContent::Sprite(*object),
      GafObjectKind::Timeline => {
        let child = instance
          .children
          .get(&object.id)
          .ok_or_else(|| GafError::invalid("Composite child instance is absent."))?;
        GafDisplayNodeContent::Group(self.display_children(*child, depth, remaining)?)
      }
      GafObjectKind::Text => {
        return Err(GafError::invalid(
          "Composite text rendering is unsupported.",
        ))
      }
    };
    let mask = match state.mask.filter(|id| definition.objects.contains_key(id)) {
      None => None,
      Some(id) => {
        let states = showing_states(definition, instance.showing_frame);
        let mask_state = state_index
          .get_or_init(|| FrameStateIndex::new(states))
          .single(id)?;
        let mut mask = self.display_node(index, mask_state, depth + 1, remaining, state_index)?;
        let inverse = state
          .matrix
          .invert()
          .filter(|inverse| inverse.is_finite())
          .ok_or_else(|| {
            GafError::invalid("Composite masked placement has a singular transform.")
          })?;
        mask.transform = mask.transform * inverse;
        Some(Box::new(mask))
      }
    };
    Ok(GafDisplayNode {
      path: format!("{}/{}", instance.path, object.id),
      transform: state.matrix,
      color: state.color,
      filters: state.filters.clone(),
      mask,
      content,
    })
  }

  /// 按点分路径取实例。
  pub fn named(&self, name: &str) -> Option<GafInstanceId> {
    let mut current = self.root;
    for part in name.split('.') {
      let instance = self.instances.get(current)?;
      let definition = self.model.timelines().get(&instance.definition)?;
      let object = definition.names.get(part)?;
      current = *instance.children.get(object)?;
    }
    Some(GafInstanceId(current))
  }

  /// 取子实例。
  pub fn child(&self, parent: GafInstanceId, object: u32) -> Option<GafInstanceId> {
    self
      .instances
      .get(parent.0)?
      .children
      .get(&object)
      .copied()
      .map(GafInstanceId)
  }

  /// 全部实例及其路径，按构造顺序。
  ///
  /// 差分测试用它按路径索引实例——归档的官方轨迹是「路径 → 状态」的映射，
  /// 而 `named` 只覆盖时间轴上具名的对象。
  pub fn instances(&self) -> impl Iterator<Item = (GafInstanceId, &str)> {
    self
      .instances
      .iter()
      .enumerate()
      .map(|(index, instance)| (GafInstanceId(index), instance.path.as_str()))
  }

  /// 实例路径。
  pub fn path(&self, id: GafInstanceId) -> Option<&str> {
    self
      .instances
      .get(id.0)
      .map(|instance| instance.path.as_str())
  }

  /// 实例指向的时间轴定义 ID。
  ///
  /// 播放层要靠它去 `GafModel::timelines()` 里取这个实例自己的帧表——同一棵树上
  /// 不同实例指向不同时间轴，[`Self::model`] 只能给到整份资产。
  pub fn definition_of(&self, id: GafInstanceId) -> Option<u32> {
    self.instances.get(id.0).map(|instance| instance.definition)
  }

  /// 游标所在帧。
  pub fn current_frame(&self, id: GafInstanceId) -> Option<i32> {
    self
      .instances
      .get(id.0)
      .map(|instance| instance.current_frame)
  }

  /// 已经落到画面上的帧。
  pub fn showing_frame(&self, id: GafInstanceId) -> Option<i32> {
    self
      .instances
      .get(id.0)
      .map(|instance| instance.showing_frame)
  }

  /// 是否在推进。
  pub fn running(&self, id: GafInstanceId) -> Option<bool> {
    self.instances.get(id.0).map(|instance| instance.running)
  }

  /// 是否回绕。
  pub fn looped(&self, id: GafInstanceId) -> Option<bool> {
    self.instances.get(id.0).map(|instance| instance.looped)
  }

  /// 是否倒放。
  pub fn reversed(&self, id: GafInstanceId) -> Option<bool> {
    self.instances.get(id.0).map(|instance| instance.reversed)
  }

  /// 是否在调度表里。
  pub fn scheduled(&self, id: GafInstanceId) -> Option<bool> {
    self.instances.get(id.0).map(|instance| instance.scheduled)
  }

  /// 是否在激活树里。
  pub fn active(&self, id: GafInstanceId) -> Option<bool> {
    self.instances.get(id.0).map(|instance| instance.active)
  }

  /// 暂停推进，不影响子级。
  pub fn pause(&mut self, id: GafInstanceId) {
    self.set_running(id.0, false, false);
  }

  /// Pin the already realized selector pose, including its pending cursor.
  /// Ordinary pause preserves that cursor and may realize its next frame once.
  /// Do not seek/re-realize here: descendants and current events must survive.
  pub(crate) fn hold_realized_frame(&mut self, id: GafInstanceId) -> GafResult<()> {
    let instance = self.instance_mut(id.0)?;
    if instance.showing_frame < 0 {
      return Err(GafError::invalid(
        "Cannot hold a GAF frame before realization.",
      ));
    }
    instance.current_frame = instance.showing_frame;
    instance.running = false;
    Ok(())
  }

  /// 恢复推进，不影响子级。
  pub fn resume(&mut self, id: GafInstanceId) {
    self.set_running(id.0, true, false);
  }

  /// 停止，可选递归。
  pub fn stop_instance(&mut self, id: GafInstanceId, recursive: bool) {
    self.stop_at(id.0, recursive);
  }

  /// 设置回绕，可选递归。
  pub fn set_looped(&mut self, id: GafInstanceId, value: bool, recursive: bool) {
    self.apply_looped(id.0, value, recursive);
  }

  /// 设置倒放。
  pub fn set_reversed(&mut self, id: GafInstanceId, value: bool) {
    if let Some(instance) = self.instances.get_mut(id.0) {
      instance.reversed = value;
    }
  }

  /// 绝对跳帧。帧号越界返回 `false`。
  pub fn seek(&mut self, id: GafInstanceId, frame: i32, play: bool) -> GafResult<bool> {
    let (definition_id, ..) = {
      let instance = self.instance(id.0)?;
      (instance.definition,)
    };
    let frame_count = self
      .model
      .timelines()
      .get(&definition_id)
      .ok_or_else(|| GafError::invalid("Unresolved GAF object."))?
      .frame_count;
    if frame < 0 || frame >= frame_count {
      return Ok(false);
    }
    self.restore_range_for(id.0, frame)?;
    self.instance_mut(id.0)?.current_frame = frame;
    self.realize(id.0, false)?;
    // 不带播放的定位要把停止传播给子级，带播放的则传播推进。
    self.set_running(id.0, play, !play);
    Ok(true)
  }

  /// 内部：按下标取实例。
  fn instance(&self, index: usize) -> GafResult<&Instance> {
    self
      .instances
      .get(index)
      .ok_or_else(|| GafError::invalid("Unknown GAF instance."))
  }

  /// 内部：按下标可变取实例。
  fn instance_mut(&mut self, index: usize) -> GafResult<&mut Instance> {
    self
      .instances
      .get_mut(index)
      .ok_or_else(|| GafError::invalid("Unknown GAF instance."))
  }

  /// 是否整条父链都处于激活状态。
  fn in_active_tree(&self, index: usize) -> bool {
    let mut current = Some(index);
    while let Some(pointer) = current {
      let Some(instance) = self.instances.get(pointer) else {
        return false;
      };
      if !instance.active {
        return false;
      }
      current = instance.parent;
    }
    true
  }

  /// 扣一次动作预算。
  fn consume_budget(&mut self, index: usize) -> GafResult<()> {
    self.action_budget -= 1;
    if self.action_budget < 0 {
      let instance = self.instance(index)?;
      return Err(GafError::invalid(format!(
        "GAF frame action recursion exceeded budget at {} frame {}.",
        instance.path, instance.current_frame
      )));
    }
    Ok(())
  }

  fn action_budget_limit(&self) -> i32 {
    action_budget_for_instances(self.instances.len())
  }

  /// 登记到调度表。
  fn schedule(&mut self, index: usize) {
    if let Some(instance) = self.instances.get_mut(index) {
      if !instance.in_scheduled_list {
        instance.in_scheduled_list = true;
        self.scheduled.push(index);
      }
      instance.scheduled = true;
    }
  }

  /// 记录一个派发事件。名字取首个参数，缺省为空串。
  fn push_event(&mut self, index: usize, action: &GafAction) -> GafResult<()> {
    let instance = self.instance(index)?;
    self.events.push(GafFrameEvent {
      path: instance.path.clone(),
      frame: instance.showing_frame,
      name: action.parameters.first().cloned().unwrap_or_default(),
      action: action.clone(),
    });
    Ok(())
  }

  /// 设置推进状态。
  fn set_running(&mut self, index: usize, running: bool, recursive: bool) {
    if let Some(instance) = self.instances.get_mut(index) {
      instance.running = running;
    }
    if recursive {
      let children: Vec<usize> = match self.instances.get(index) {
        Some(instance) => instance.children.values().copied().collect(),
        None => Vec::new(),
      };
      for child in children {
        self.set_running(child, running, true);
      }
    }
  }

  /// 停止并可选地传播给子级。
  fn stop_at(&mut self, index: usize, recursive: bool) {
    if let Some(instance) = self.instances.get_mut(index) {
      instance.scheduled = false;
    }
    self.set_running(index, false, recursive);
  }

  /// 设置回绕并可选地传播给子级。
  fn apply_looped(&mut self, index: usize, value: bool, recursive: bool) {
    if let Some(instance) = self.instances.get_mut(index) {
      instance.looped = value;
    }
    if recursive {
      let children: Vec<usize> = match self.instances.get(index) {
        Some(instance) => instance.children.values().copied().collect(),
        None => Vec::new(),
      };
      for child in children {
        self.apply_looped(child, value, true);
      }
    }
  }

  /// 把整棵子树恢复到出厂状态。
  fn reset_playback_tree(&mut self, index: usize) {
    let children: Vec<usize> = {
      let Some(instance) = self.instances.get_mut(index) else {
        return;
      };
      let frame_count = self
        .model
        .timelines()
        .get(&instance.definition)
        .map_or(0, |definition| definition.frame_count);
      instance.start = 0;
      instance.end = frame_count;
      instance.reversed = false;
      instance.current_frame = 0;
      instance.showing_frame = -1;
      instance.running = false;
      instance.scheduled = false;
      instance.in_scheduled_list = false;
      instance.active = true;
      instance.started = false;
      instance.children.values().copied().collect()
    };
    for child in children {
      self.reset_playback_tree(child);
    }
  }

  /// 按序列开始播放。
  fn start_sequence(&mut self, index: usize, name: &str) -> GafResult<()> {
    let definition_id = self.instance(index)?.definition;
    let range = self
      .model
      .timelines()
      .get(&definition_id)
      .and_then(|definition| definition.sequences.get(name).copied())
      .filter(|range| range.start < range.end)
      .ok_or_else(|| GafError::invalid("Unknown GAF sequence."))?;
    {
      let instance = self.instance_mut(index)?;
      instance.start = range.start;
      instance.end = range.end;
      instance.current_frame = range.start;
    }
    self.schedule(index);
    self.set_running(index, true, true);
    Ok(())
  }

  /// 从头播放整条时间轴。
  fn start_all(&mut self, index: usize) -> GafResult<()> {
    let definition_id = self.instance(index)?.definition;
    let frame_count = self
      .model
      .timelines()
      .get(&definition_id)
      .ok_or_else(|| GafError::invalid("Unresolved GAF object."))?
      .frame_count;
    {
      let instance = self.instance_mut(index)?;
      instance.start = 0;
      instance.end = frame_count;
      instance.current_frame = 0;
    }
    self.schedule(index);
    self.set_running(index, true, true);
    Ok(())
  }

  /// 推进一拍。
  fn step(&mut self, index: usize) -> GafResult<()> {
    if self.action_depth >= ACTION_DEPTH_LIMIT {
      let instance = self.instance(index)?;
      return Err(GafError::invalid(format!(
        "GAF frame action recursion exceeded depth at {} frame {}.",
        instance.path, instance.current_frame
      )));
    }
    self.action_depth += 1;
    let result = self.step_inner(index);
    self.action_depth -= 1;
    result
  }

  fn step_inner(&mut self, index: usize) -> GafResult<()> {
    self.consume_budget(index)?;

    let (same, last, running, looped) = {
      let instance = self.instance(index)?;
      (
        instance.showing_frame == instance.current_frame && instance.current_frame >= 0,
        instance.last(),
        instance.running,
        instance.looped,
      )
    };
    // 非循环播到头就停下；注意这一步在 realize 之前，与官方一致。
    if running && last && !looped {
      self.set_running(index, false, false);
    }

    self.realize(index, same)?;

    // 重新读一遍：动作可能刚刚改过 Running。
    let (running, last, looped, reversed, current, start, end) = {
      let instance = self.instance(index)?;
      (
        instance.running,
        instance.last(),
        instance.looped,
        instance.reversed,
        instance.current_frame,
        instance.start,
        instance.end,
      )
    };
    if running {
      let next = if last {
        if looped {
          if reversed {
            end - 1
          } else {
            start
          }
        } else {
          current
        }
      } else if reversed {
        current - 1
      } else {
        current + 1
      };
      self.instance_mut(index)?.current_frame = next;
    }
    Ok(())
  }

  fn set_child_active(&mut self, index: usize, object: u32, active: bool) -> GafResult<()> {
    if let Some(child) = self.instance(index)?.children.get(&object).copied() {
      self.instance_mut(child)?.active = active;
    }
    Ok(())
  }

  /// 把当前帧的状态落到实例上，并执行该帧的动作。
  fn realize(&mut self, index: usize, same: bool) -> GafResult<()> {
    if same {
      return Ok(());
    }

    let (definition_id, current, previous_frame, has_children) = {
      let instance = self.instance(index)?;
      (
        instance.definition,
        instance.current_frame,
        instance.showing_frame,
        !instance.children.is_empty(),
      )
    };
    let model = Rc::clone(&self.model);
    let definition = model
      .timelines()
      .get(&definition_id)
      .ok_or_else(|| GafError::invalid("Unresolved GAF object."))?;

    if self.compatibility == GafCompatibility::OfficialReference
      && current > definition.encoded_frame_extent
    {
      return Ok(());
    }
    if self.compatibility == GafCompatibility::Corrected
      && (current < 0 || current >= definition.frame_count)
    {
      return Err(GafError::invalid("GAF playback escaped timeline bounds."));
    }

    let frame = usize::try_from(current)
      .ok()
      .and_then(|position| definition.frames.get(position));
    let next: &[GafState] = frame.map_or(&[], |f| f.states.as_slice());

    // 仅在存在子时间轴时执行子实例激活/初始化与状态差分；叶节点时间轴零扫描、零克隆。
    if has_children {
      // 本帧新出现的子实例先做一次初始 flash_goto；消失的停用，出现的启用。
      for state in next {
        let child = self.instance(index)?.children.get(&state.object).copied();
        let Some(child) = child else {
          continue;
        };
        if !self.instance(child)?.started {
          self.instance_mut(child)?.started = true;
          self.flash_goto(child, 0, true)?;
        }
        if state.alpha < 0.0 {
          let start = self.instance(child)?.start;
          self.instance_mut(child)?.current_frame = start;
        }
      }

      // 二进制与 JSON 解码都从 BTreeMap 生成按对象 ID 唯一升序的状态快照。
      // 合并扫描只在成员变化时查子实例，不能改用按绘制深度排序的 ordered_states。
      // 首次 flash_goto 全部成功后再修改激活树，以保留递归动作失败时的原状态。
      let mut previous = showing_states(definition, previous_frame).iter().peekable();
      for state in next {
        while let Some(old) = previous.next_if(|old| old.object < state.object) {
          self.set_child_active(index, old.object, false)?;
        }
        if previous.next_if(|old| old.object == state.object).is_none() {
          self.set_child_active(index, state.object, true)?;
        }
      }
      for old in previous {
        self.set_child_active(index, old.object, false)?;
      }
    }

    {
      let instance = self.instance_mut(index)?;
      instance.showing_frame = current;
    }

    let Some(actions) = frame.map(|f| f.actions.as_slice()) else {
      return Ok(());
    };
    for action in actions {
      match action.kind {
        GafActionKind::Stop => {
          let instance = self.instance_mut(index)?;
          instance.scheduled = false;
          instance.running = false;
        }
        GafActionKind::Play => {
          self.schedule(index);
          let instance = self.instance_mut(index)?;
          instance.running = true;
          instance.looped = true;
        }
        GafActionKind::GotoStop | GafActionKind::GotoPlay => {
          let destination = GafFrameAddress::decode(
            action.parameters.first().map(String::as_str),
            self.compatibility,
          )?;
          if self.compatibility == GafCompatibility::Corrected
            && destination >= definition.frame_count
          {
            return Err(GafError::invalid("GAF goto target outside timeline."));
          }
          self.flash_goto(index, destination, action.kind == GafActionKind::GotoPlay)?;
        }
        GafActionKind::Dispatch => self.push_event(index, action)?,
      }
    }
    Ok(())
  }

  /// 跳到某帧。
  ///
  /// 帧地址属于整条时间轴。官方实现会把它夹到当前序列的终点——而那个终点
  /// 本身是开区间边界，于是产生了一个已知的越界读数，这里照抄。
  fn flash_goto(&mut self, index: usize, frame: i32, play: bool) -> GafResult<()> {
    self.restore_range_for(index, frame)?;
    // `end` 至少为 1（帧数校验保证），所以这个夹取不会出现 min > max。
    let target = if self.compatibility == GafCompatibility::OfficialReference {
      let end = self.instance(index)?.end;
      frame.max(0).min(end)
    } else {
      frame
    };
    self.instance_mut(index)?.current_frame = target;
    self.step(index)?;

    if play {
      self.schedule(index);
      let instance = self.instance_mut(index)?;
      instance.running = true;
      instance.looped = true;
    } else {
      let instance = self.instance_mut(index)?;
      instance.scheduled = false;
      instance.running = false;
    }
    Ok(())
  }

  /// 帧地址跑到当前序列之外时，把区间还原成整条时间轴。
  fn restore_range_for(&mut self, index: usize, frame: i32) -> GafResult<()> {
    if self.compatibility != GafCompatibility::Corrected {
      return Ok(());
    }
    let (start, end, definition_id) = {
      let instance = self.instance(index)?;
      (instance.start, instance.end, instance.definition)
    };
    if frame < start || frame >= end {
      let frame_count = self
        .model
        .timelines()
        .get(&definition_id)
        .ok_or_else(|| GafError::invalid("Unresolved GAF object."))?
        .frame_count;
      let instance = self.instance_mut(index)?;
      instance.start = 0;
      instance.end = frame_count;
    }
    Ok(())
  }

  /// 递归收集绘制项。
  #[allow(clippy::too_many_arguments)]
  fn draw(
    &self,
    index: usize,
    transform: Mat3x2,
    parent_color: GafColor,
    parent_filters: &[GafFilter],
    parent_masks: &[GafMaskState],
    output: &mut Vec<GafDrawItem>,
  ) -> GafResult<()> {
    let Some(instance) = self.instances.get(index) else {
      return Ok(());
    };
    let Some(definition) = self.model.timelines().get(&instance.definition) else {
      return Ok(());
    };
    let Some(frame) = showing_frame(definition, instance.showing_frame) else {
      return Ok(());
    };
    let state_index = OnceCell::new();

    for state in frame.ordered_states() {
      // 完全透明的状态不进绘制列表。
      if state.alpha + state.color.offset.w <= 0.0 {
        continue;
      }
      // `GafModel::parse` 已经保证状态引用的对象一定存在。
      let Some(object) = definition.objects.get(&state.object) else {
        continue;
      };
      // 遮罩对象本身不绘制。
      if object.mask {
        continue;
      }

      let world = state.matrix * transform;
      let color = state.color.cascade(parent_color);
      let has_local_mask = state
        .mask
        .is_some_and(|mask| definition.objects.contains_key(&mask));

      if object.kind == GafObjectKind::Timeline {
        if let Some(&child) = instance.children.get(&object.id) {
          let owned_filters: Option<Vec<GafFilter>> = if state.filters.is_empty() {
            None
          } else {
            Some(
              state
                .filters
                .iter()
                .chain(parent_filters)
                .cloned()
                .collect(),
            )
          };
          let filters_slice = owned_filters.as_deref().unwrap_or(parent_filters);
          let owned_masks: Option<Vec<GafMaskState>> = if has_local_mask {
            let Some(mask) = state.mask else {
              continue;
            };
            let mask_state = state_index
              .get_or_init(|| FrameStateIndex::new(&frame.states))
              .single(mask)?;
            let Some(mask_object) = definition.objects.get(&mask) else {
              continue;
            };
            if mask_object.kind != GafObjectKind::Sprite {
              return Err(GafError::invalid(
                "Official mask renderer requires a sprite mask.",
              ));
            }
            let Some(element) = self.model.elements().get(&mask_object.reference) else {
              continue;
            };
            let mut list = Vec::with_capacity(parent_masks.len() + 1);
            list.extend_from_slice(parent_masks);
            list.push(GafMaskState {
              path: format!("{}/{}", instance.path, mask),
              element: element.clone(),
              transform: mask_state.matrix * transform,
            });
            Some(list)
          } else {
            None
          };
          let masks_slice = owned_masks.as_deref().unwrap_or(parent_masks);
          self.draw(child, world, color, filters_slice, masks_slice, output)?;
        }
      } else {
        // 自身滤镜排在继承来的之前。
        let filters: Vec<GafFilter> = if state.filters.is_empty() {
          if parent_filters.is_empty() {
            Vec::new()
          } else {
            parent_filters.to_vec()
          }
        } else {
          let mut list = Vec::with_capacity(state.filters.len() + parent_filters.len());
          list.extend(state.filters.iter().cloned());
          list.extend(parent_filters.iter().cloned());
          list
        };

        let masks = if has_local_mask {
          let Some(mask) = state.mask else {
            continue;
          };
          let mask_state = state_index
            .get_or_init(|| FrameStateIndex::new(&frame.states))
            .single(mask)?;
          let Some(mask_object) = definition.objects.get(&mask) else {
            continue;
          };
          if mask_object.kind != GafObjectKind::Sprite {
            return Err(GafError::invalid(
              "Official mask renderer requires a sprite mask.",
            ));
          }
          let Some(element) = self.model.elements().get(&mask_object.reference) else {
            continue;
          };
          let mut list = Vec::with_capacity(parent_masks.len() + 1);
          list.extend_from_slice(parent_masks);
          list.push(GafMaskState {
            path: format!("{}/{}", instance.path, mask),
            element: element.clone(),
            transform: mask_state.matrix * transform,
          });
          list
        } else if parent_masks.is_empty() {
          Vec::new()
        } else {
          parent_masks.to_vec()
        };

        output.push(GafDrawItem {
          path: format!("{}/{}", instance.path, object.id),
          object: *object,
          transform: world,
          color,
          filters,
          masks,
        });
      }
    }
    Ok(())
  }
}

fn showing_frame(definition: &GafTimeline, showing: i32) -> Option<&GafFrame> {
  usize::try_from(showing)
    .ok()
    .and_then(|pos| definition.frames.get(pos))
}

fn showing_states(definition: &GafTimeline, showing: i32) -> &[GafState] {
  showing_frame(definition, showing).map_or(&[], |frame| frame.states.as_slice())
}

/// Per-frame object index: one O(S) scan, then unique state lookup by object.
///
/// A masked collection previously rescanned the whole frame for every masked
/// object, expanding M masked objects and S states into M × S checks. The index
/// is built lazily on the first mask lookup, lives only for that frame, and
/// preserves the scan's error semantics: a repeated object is a duplicate and an
/// absent object is missing.
struct FrameStateIndex<'a> {
  states: &'a [GafState],
  first: BTreeMap<u32, usize>,
  duplicated: BTreeSet<u32>,
}

impl<'a> FrameStateIndex<'a> {
  fn new(states: &'a [GafState]) -> Self {
    let mut first = BTreeMap::new();
    let mut duplicated = BTreeSet::new();
    for (index, state) in states.iter().enumerate() {
      if first.insert(state.object, index).is_some() {
        duplicated.insert(state.object);
      }
    }
    Self {
      states,
      first,
      duplicated,
    }
  }

  /// 取唯一的匹配状态，多于一条时报错——对齐 LINQ 的 `SingleOrDefault`。
  fn single(&self, object: u32) -> GafResult<&'a GafState> {
    if self.duplicated.contains(&object) {
      return Err(GafError::invalid("Duplicate GAF display state."));
    }
    self
      .first
      .get(&object)
      .and_then(|index| self.states.get(*index))
      .ok_or_else(|| GafError::invalid("Missing GAF mask state."))
  }
}

/// 深度优先建出实例树。
///
/// 祖先栈按 DFS 入栈/出栈维护，与按分支复制 `BTreeSet` 完全等价但零堆分配。
#[allow(clippy::too_many_arguments)]
fn build_instance(
  model: &GafModel,
  instances: &mut Vec<Instance>,
  constructed: &mut i32,
  definition: &GafTimeline,
  path: String,
  parent: Option<usize>,
  ancestry: &mut Vec<u32>,
) -> GafResult<usize> {
  if ancestry.len() >= ANCESTRY_LIMIT || ancestry.contains(&definition.id) {
    return Err(GafError::invalid("Recursive GAF definition."));
  }
  ancestry.push(definition.id);
  *constructed += 1;
  if *constructed > INSTANCE_BUDGET {
    ancestry.pop();
    return Err(GafError::invalid(format!(
      "GAF instance graph exceeds budget ({constructed} > {INSTANCE_BUDGET})."
    )));
  }

  let index = instances.len();
  instances.push(Instance {
    definition: definition.id,
    path,
    parent,
    children: BTreeMap::new(),
    start: 0,
    end: definition.frame_count,
    started: false,
    current_frame: 0,
    showing_frame: -1,
    running: false,
    looped: false,
    reversed: false,
    scheduled: false,
    in_scheduled_list: false,
    active: true,
  });

  for object in definition.objects.values() {
    if object.kind != GafObjectKind::Timeline {
      continue;
    }
    let Some(child_definition) = model.timelines().get(&object.reference) else {
      ancestry.pop();
      return Err(GafError::invalid("Unresolved GAF object."));
    };
    let child_path = match instances.get(index) {
      Some(instance) => format!("{}/{}", instance.path, object.id),
      None => format!("/{}", object.id),
    };
    let child = match build_instance(
      model,
      instances,
      constructed,
      child_definition,
      child_path,
      Some(index),
      ancestry,
    ) {
      Ok(child) => child,
      Err(error) => {
        ancestry.pop();
        return Err(error);
      }
    };
    if let Some(instance) = instances.get_mut(index) {
      instance.children.insert(object.id, child);
    }
  }

  ancestry.pop();
  Ok(index)
}

#[cfg(test)]
mod tests {
  use super::*;

  fn state(object: u32) -> GafState {
    GafState {
      object,
      depth: i32::try_from(object).unwrap_or(i32::MAX),
      alpha: 1.0,
      matrix: Mat3x2::IDENTITY,
      color: GafColor::IDENTITY,
      mask: None,
      filters: Vec::new(),
    }
  }

  #[test]
  fn frame_state_index_preserves_unique_scan_semantics() {
    let states = [state(10), state(12), state(12), state(13)];
    let index = FrameStateIndex::new(&states);
    let error = index.single(12).expect_err("duplicate mask state");
    assert_eq!(error.to_string(), "Duplicate GAF display state.");
    assert_eq!(index.single(10).expect("unique state").object, 10);
    assert_eq!(
      index
        .single(13)
        .expect("unrelated duplicate is tolerated")
        .object,
      13
    );
    let error = index.single(99).expect_err("missing mask state");
    assert_eq!(error.to_string(), "Missing GAF mask state.");
  }
}
