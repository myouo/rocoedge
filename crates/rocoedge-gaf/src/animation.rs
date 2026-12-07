//! 引擎无关的播放控制：动作定义、里程碑计数、绘制回执驱动的步进。
//!
//! 对应 C# 侧的 `AnimationContracts.cs` + `AnimationPlaybackController.cs`。这一层
//! 不认识 GAF，甚至不认识"帧"是什么——`T` 由调用方给，只要求能克隆。渲染器把
//! 绘制完成的事实回报成 [`AnimationFrameStamp`]，控制器才推进下一帧；**没有按
//! 墙钟时间推进的路径**，`Advance` 传入的是"已经过去了多少秒"，不是计时器。
//!
//! # 为什么这里用 `RefCell`，而 [`crate::runtime`] 用竞技场
//!
//! `GafRuntime` 在 `Tick` 期间不回调外部代码，父子关系能用下标表达、别名冲突挡在
//! 编译期。这一层不行：C# 明确允许在 `Sampled`/`MilestoneReached` 回调**内部**再
//! 调 `Start()`（`PlaybackArchitectureChecks.Reenter` 就是这条断言，`AnimationPlaybackChecks`
//! 里也有一条），而 Rust 的 `&mut self` 表达不了重入。所以状态放进 `RefCell`，用一条
//! 纪律换回来：
//!
//! **绝不在持有借用时调用外部回调或 `Waker::wake`。**
//!
//! 每个会触发回调的方法都先把要用的数据在本部读完、把借用放掉，再进回调；回调里
//! 若重入，回来的方法会重新借用并靠 `Current(token)` 判断自己是不是还该继续。
//!
//! # 与 C# 的刻意差异
//!
//! 1. **失败面收窄**：C# 把所有回调都包在 `try/catch` 里，任何回调抛异常都会
//!    `Fault`。Rust 没有可捕获的异常，所以只有"会失败"的回调（绘制提交、取样、
//!    GAF 原始事件）返回 `Result`，其余按 C# 实际语义就是不会失败。
//! 2. **`AnimationOperation::FromTask`**：C# 自带 continuation，本 crate 不拥有调度器，
//!    改由 [`AnimationOperation`] 的显式结果构造把"何时结算"交回调用方。
//! 3. **原子收尾与世代保护**：先提交本操作的状态和全部结果槽，再唤醒等待者。
//!    旧收尾不能覆盖同步重入的新操作；参见本目录 README 的维护契约。

use std::cell::RefCell;
use std::collections::BTreeMap;
use std::fmt;
use std::future::Future;
use std::pin::Pin;
use std::rc::Rc;
use std::sync::atomic::{AtomicI64, Ordering};
use std::task::{Context, Poll, Waker};

/// 播放状态。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AnimationPlaybackState {
  /// 没有在播。
  Stopped,
  /// 可以继续取样。
  Playing,
  /// 暂停；`Advance` 不再推进。
  Paused,
  /// 本帧已经提交给渲染器，等绘制回执。
  AwaitingDraw,
  /// 有限动作已到达终点并收到了它那一帧的回执。
  Completed,
  /// 渲染或取样失败，等 `Stop` 收拾。
  Failed,
}

/// 播放结束的方式。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AnimationOutcome {
  /// 到达声明的终点并收到回执。
  Completed,
  /// 被替换、被取消或被显式停止。
  Cancelled,
  /// 出错。
  Failed,
}

/// 一次播放还回不回到起点。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AnimationPlayMode {
  /// 有限动作：必须有明确的终点规则。
  Once,
  /// 循环，终点规则可缺省。
  Loop,
}

/// 终点判据的种类。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AnimationEndKind {
  /// 某一帧发出了指定信号。
  Signal,
  /// 某条轨道停了。
  Stopped,
  /// 取样满多少帧。
  Frames,
}

/// 一次播放的身份：`(控制器, 序号)`。
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct AnimationToken {
  /// 控制器身份，进程内唯一。
  pub player: i64,
  /// 该控制器上第几次播放。
  pub sequence: i64,
}

/// 某一帧的凭据。绘制回执必须带回**完全相同**的凭据才算数。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AnimationFrameStamp {
  /// 产生这一帧的播放序号。
  pub playback: i64,
  /// 产生这一帧时的取样版本。
  pub revision: i64,
  /// 产生这一帧的控制器身份。
  pub player: i64,
}

/// 让渲染器丢掉手上的绘制结果。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AnimationInvalidation {
  /// 失效发生的时刻。
  pub token: AnimationToken,
  /// 是否连同已提交的画面一起清掉。
  pub clear_drawing: bool,
}

/// 渲染器完成了一次绘制相位。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AnimationDrawReceipt {
  /// 被绘制的帧。
  pub stamp: AnimationFrameStamp,
}

/// 一次播放请求。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AnimationRequest {
  /// 动作名。
  pub action: String,
  /// 单次还是循环。
  pub mode: AnimationPlayMode,
  /// 到某个里程碑就停（等价于把终点改成那个标记）。
  pub stop_at_milestone: Option<String>,
}

impl AnimationRequest {
  /// 单次播放某个动作。
  pub fn once(action: impl Into<String>) -> Self {
    Self {
      action: action.into(),
      mode: AnimationPlayMode::Once,
      stop_at_milestone: None,
    }
  }
}

/// 播完的判据。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AnimationEnd {
  /// 判据种类。
  pub kind: AnimationEndKind,
  /// `Signal`/`Stopped` 用的轨道。
  pub track: String,
  /// `Signal` 用的信号名。
  pub signal: Option<String>,
  /// `Frames` 用的帧数。
  pub frames: i32,
}

/// 一个可以等到的里程碑。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AnimationMarker {
  /// 里程碑名，同一动作内唯一。
  pub name: String,
  /// 报出它的轨道。
  pub track: String,
  /// 轨道上报出的信号名。
  pub signal: String,
}

impl AnimationActionDefinition {
  /// Capability checks and start must enforce the same request contract.
  pub fn validate(&self, mode: AnimationPlayMode) -> Result<(), AnimationError> {
    validate(self, mode)
  }
  /// 按名字取里程碑。
  pub fn marker(&self, name: &str) -> Option<&AnimationMarker> {
    self.markers.iter().find(|marker| marker.name == name)
  }
}

/// 动作定义：素材派生出来的播放剧本。
#[derive(Clone, Debug, PartialEq)]
pub struct AnimationActionDefinition {
  /// 动作名。
  pub name: String,
  /// 交给时间轴的开场片段。
  pub clip: Option<String>,
  /// 终点判据；`Loop` 模式可以为空。
  pub end: Option<AnimationEnd>,
  /// 里程碑表。
  pub markers: Vec<AnimationMarker>,
  /// 覆盖时间轴的帧率。
  pub frames_per_second: Option<f64>,
}

/// 时间轴在一次取样里报出的信号。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AnimationSignal {
  /// 轨道。
  pub track: String,
  /// 首帧编号。
  pub frame: i32,
  /// 信号名。
  pub name: String,
}

/// 一次取样的结果。
#[derive(Clone, Debug, PartialEq)]
pub struct AnimationSample<T> {
  /// 取样时时间轴自报的版本。
  pub revision: i64,
  /// 这一帧要画的东西。
  pub drawing: T,
  /// 这一帧报出的信号。
  pub signals: Vec<AnimationSignal>,
  /// 这一帧停下来的轨道。
  pub stopped_tracks: Vec<String>,
}

/// 一帧画面上屏所需的全部信息。
#[derive(Clone, Debug, PartialEq)]
pub struct AnimationFrame<T> {
  /// 帧凭据。
  pub stamp: AnimationFrameStamp,
  /// 画什么。
  pub drawing: T,
}

/// 一个里程碑的一次出现。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AnimationMilestone {
  /// 属于哪次播放。
  pub token: AnimationToken,
  /// 里程碑名。
  pub name: String,
  /// 在哪一帧被确认。
  pub frame: AnimationFrameStamp,
  /// 这是该里程碑第几次出现，从 1 开始。
  pub occurrence: i64,
}

/// 一次播放的最终结果。variant 携带各自必需的数据，失败不可能缺少原因。
#[derive(Clone, Debug, PartialEq)]
pub enum AnimationPlaybackResult {
  Completed {
    token: AnimationToken,
    /// 非时间轴后端可以完成而没有绘制帧。
    final_frame: Option<AnimationFrameStamp>,
  },
  Cancelled {
    token: AnimationToken,
  },
  Failed {
    token: AnimationToken,
    error: AnimationError,
  },
}

impl AnimationPlaybackResult {
  /// 正常完成。
  pub fn completed(token: AnimationToken, frame: AnimationFrameStamp) -> Self {
    Self::Completed {
      token,
      final_frame: Some(frame),
    }
  }

  fn completed_without_frame(token: AnimationToken) -> Self {
    Self::Completed {
      token,
      final_frame: None,
    }
  }

  /// 被取消。
  pub fn cancelled(token: AnimationToken) -> Self {
    Self::Cancelled { token }
  }

  /// 失败。
  pub fn failed(token: AnimationToken, error: AnimationError) -> Self {
    Self::Failed { token, error }
  }

  pub const fn token(&self) -> AnimationToken {
    match self {
      Self::Completed { token, .. } | Self::Cancelled { token } | Self::Failed { token, .. } => {
        *token
      }
    }
  }

  pub const fn outcome(&self) -> AnimationOutcome {
    match self {
      Self::Completed { .. } => AnimationOutcome::Completed,
      Self::Cancelled { .. } => AnimationOutcome::Cancelled,
      Self::Failed { .. } => AnimationOutcome::Failed,
    }
  }

  pub const fn final_frame(&self) -> Option<AnimationFrameStamp> {
    match self {
      Self::Completed { final_frame, .. } => *final_frame,
      Self::Cancelled { .. } | Self::Failed { .. } => None,
    }
  }

  pub fn error(&self) -> Option<&AnimationError> {
    match self {
      Self::Failed { error, .. } => Some(error),
      Self::Completed { .. } | Self::Cancelled { .. } => None,
    }
  }
}

/// 推进预算。
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct AnimationPlaybackPolicy {
  /// 单次 `Advance` 最多取样几帧。
  pub max_steps_per_advance: i32,
  /// 累计欠下的时间上限（秒）。
  pub max_time_debt_seconds: f64,
  /// 有限动作最多取样几帧，超了就判定终点规则不成立。
  pub max_finite_frames: i32,
}

impl Default for AnimationPlaybackPolicy {
  fn default() -> Self {
    Self {
      max_steps_per_advance: 120,
      max_time_debt_seconds: 30.0,
      max_finite_frames: 10_000,
    }
  }
}

/// 播放层的失败原因。
///
/// C# 靠异常类型分流（`ArgumentException` / `InvalidOperationException` /
/// `OperationCanceledException`），所以这里保留类别，消息逐字照抄。
#[derive(Clone, PartialEq, Eq)]
pub struct AnimationError {
  kind: AnimationErrorKind,
  message: String,
}

/// [`AnimationError`] 的类别。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AnimationErrorKind {
  /// 入参不合法。
  Argument,
  /// 当前状态不允许这个操作。
  State,
  /// 控制器已经释放。
  Disposed,
  /// 被取消。
  Cancelled,
}

impl AnimationError {
  /// 入参不合法。
  pub fn argument(message: impl Into<String>) -> Self {
    Self {
      kind: AnimationErrorKind::Argument,
      message: message.into(),
    }
  }

  /// 状态不成立。
  pub fn state(message: impl Into<String>) -> Self {
    Self {
      kind: AnimationErrorKind::State,
      message: message.into(),
    }
  }

  /// 控制器已释放。
  pub fn disposed(message: impl Into<String>) -> Self {
    Self {
      kind: AnimationErrorKind::Disposed,
      message: message.into(),
    }
  }

  /// 已取消。
  pub fn cancelled(message: impl Into<String>) -> Self {
    Self {
      kind: AnimationErrorKind::Cancelled,
      message: message.into(),
    }
  }

  /// 失败类别。
  pub fn kind(&self) -> AnimationErrorKind {
    self.kind
  }

  /// 错误消息，对应 C# 侧的 `Exception.Message`。
  pub fn message(&self) -> &str {
    &self.message
  }
}

impl fmt::Display for AnimationError {
  fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
    formatter.write_str(&self.message)
  }
}

impl fmt::Debug for AnimationError {
  fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
    write!(formatter, "{:?}({})", self.kind, self.message)
  }
}

impl std::error::Error for AnimationError {}

impl From<crate::error::GafError> for AnimationError {
  fn from(error: crate::error::GafError) -> Self {
    // C# 侧这里是 `InvalidDataException` 从 `IAnimationTimeline.Step()` 冒出来，
    // 被控制器的 try/catch 收成 `Fault`。消息逐字保留，类别归到 `State`。
    Self::state(error.message())
  }
}

/// 一次播放被取消的凭据。
///
/// C# 是 `CancellationTokenSource`。`None` 表示"不可取消"，对应 `default(CancellationToken)`
/// 的 `CanBeCanceled == false`。
#[derive(Clone)]
pub struct Cancellation {
  inner: Rc<RefCell<CancellationInner>>,
}

struct CancellationInner {
  cancelled: bool,
  next_id: u64,
  listeners: Vec<(u64, Rc<dyn Fn()>)>,
}

impl Cancellation {
  /// 新建一个未取消的凭据。
  pub fn new() -> Self {
    Self {
      inner: Rc::new(RefCell::new(CancellationInner {
        cancelled: false,
        next_id: 0,
        listeners: Vec::new(),
      })),
    }
  }

  /// 是否已经请求取消。
  pub fn is_cancellation_requested(&self) -> bool {
    self.inner.borrow().cancelled
  }

  /// 注册一个取消回调。返回的句柄在析构时自动注销。
  ///
  /// **回调里只能碰它自己捕获的句柄**，不要反过来调控制器：C# 那条注释
  /// （"A worker can only settle this captured handle"）说的就是这件事，
  /// 取消可能来自任何线程，而播放状态只在属主循环上动。
  pub fn register(&self, handler: impl Fn() + 'static) -> CancellationRegistration {
    let handler: Rc<dyn Fn()> = Rc::new(handler);
    let id = {
      let mut inner = self.inner.borrow_mut();
      let id = inner.next_id;
      inner.next_id = inner.next_id.wrapping_add(1);
      inner.listeners.push((id, handler));
      id
    };
    CancellationRegistration {
      inner: Rc::clone(&self.inner),
      id,
    }
  }

  /// 请求取消，同步触发所有已注册的回调。
  pub fn cancel(&self) {
    let handlers: Vec<Rc<dyn Fn()>> = {
      let mut inner = self.inner.borrow_mut();
      if inner.cancelled {
        return;
      }
      inner.cancelled = true;
      inner
        .listeners
        .iter()
        .map(|(_, handler)| Rc::clone(handler))
        .collect()
      // 借用在这里结束：回调可能重入 cancel/register。
    };
    for handler in handlers {
      handler();
    }
  }
}

impl Default for Cancellation {
  fn default() -> Self {
    Self::new()
  }
}

/// [`Cancellation::register`] 的句柄。
pub struct CancellationRegistration {
  inner: Rc<RefCell<CancellationInner>>,
  id: u64,
}

impl CancellationRegistration {
  /// 注销。重复调用无副作用。
  pub fn dispose(&mut self) {
    let mut inner = self.inner.borrow_mut();
    inner.listeners.retain(|(id, _)| *id != self.id);
  }
}

impl Drop for CancellationRegistration {
  fn drop(&mut self) {
    self.dispose();
  }
}

/// 单次完成槽：先到者胜，重复完成被忽略。
///
/// 可直接 `.await`。所有的"唤醒"都发生在借用释放之后，避免在持有借用时倒回控制流。
/// 公开只是因为它是 [`AnimationOperation::completion`] 的返回类型，没有别的入口。
pub struct Slot<T> {
  inner: Rc<RefCell<SlotInner<T>>>,
}

struct SlotInner<T> {
  value: Option<T>,
  wakers: Vec<Waker>,
}

impl<T> Slot<T> {
  fn new() -> Self {
    Self {
      inner: Rc::new(RefCell::new(SlotInner {
        value: None,
        wakers: Vec::new(),
      })),
    }
  }

  /// Commit a settlement before any waiter can reenter its owner.
  fn settle(&self, value: T) -> Option<Vec<Waker>> {
    let mut inner = self.inner.borrow_mut();
    if inner.value.is_some() {
      return None;
    }
    inner.value = Some(value);
    Some(std::mem::take(&mut inner.wakers))
  }

  #[cfg(test)]
  fn try_set(&self, value: T) -> bool {
    let Some(wakers) = self.settle(value) else {
      return false;
    };
    for waker in wakers {
      waker.wake();
    }
    true
  }

  fn is_set(&self) -> bool {
    self.inner.borrow().value.is_some()
  }
}

impl<T> Clone for Slot<T> {
  fn clone(&self) -> Self {
    Self {
      inner: Rc::clone(&self.inner),
    }
  }
}

impl<T: Clone> Future for Slot<T> {
  type Output = T;

  fn poll(self: Pin<&mut Self>, context: &mut Context<'_>) -> Poll<T> {
    let mut inner = self.inner.borrow_mut();
    if let Some(value) = inner.value.as_ref() {
      return Poll::Ready(value.clone());
    }
    if !inner
      .wakers
      .iter()
      .any(|registered| registered.will_wake(context.waker()))
    {
      inner.wakers.push(context.waker().clone());
    }
    Poll::Pending
  }
}

/// `AsTask()` 那一侧的结算状态：完成 / 取消 / 失败三选一。
#[derive(Clone, Debug, PartialEq)]
enum TaskOutcome {
  Completed,
  Cancelled,
  Failed(AnimationError),
}

/// 一次里程碑等待的结果：等到了，或者被取消/结算掉了。
pub type MarkerOutcome = Result<AnimationMilestone, AnimationError>;

/// 一次播放的可等待句柄。
///
/// C# 里 `Completion` 是"一定给结果"的 `Task<AnimationPlaybackResult>`，`AsTask()` 是
/// 会取消/会抛的 `Task`。这里保持同样的三分：`.completion()` 永不取消，
/// `.as_task()` 把取消和失败折成 `Err`。
#[derive(Clone)]
pub struct AnimationOperation {
  token: AnimationToken,
  completion: Slot<AnimationPlaybackResult>,
  task: Slot<TaskOutcome>,
  markers: Rc<RefCell<BTreeMap<String, Slot<MarkerOutcome>>>>,
  milestone_reached: Rc<Event<AnimationMilestone>>,
}

impl AnimationOperation {
  fn new(token: AnimationToken, markers: impl IntoIterator<Item = String>) -> Self {
    let markers: BTreeMap<String, Slot<MarkerOutcome>> = markers
      .into_iter()
      .map(|name| (name, Slot::new()))
      .collect();
    Self {
      token,
      completion: Slot::new(),
      task: Slot::new(),
      markers: Rc::new(RefCell::new(markers)),
      milestone_reached: Rc::new(Event::new()),
    }
  }

  /// 已结算的操作，用于非时间轴后端与测试替身。
  ///
  /// C# 的 `FromTask` 自带 continuation；本 crate 不拥有调度器，所以由调用方
  /// 在外部任务落地时调这里。**不会用计时器伪造完成。**
  fn from_result(result: impl FnOnce(AnimationToken) -> AnimationPlaybackResult) -> Self {
    let operation = Self::new(AnimationToken::new(AnimationIdentity::next(), 1), []);
    let _ = operation.finish(result(operation.token));
    operation
  }

  /// 已完成的空操作。
  pub fn completed() -> Self {
    Self::from_result(AnimationPlaybackResult::completed_without_frame)
  }

  /// 属于哪次播放。
  pub fn token(&self) -> AnimationToken {
    self.token
  }

  /// 订阅里程碑到达。
  pub fn on_milestone_reached(&self, handler: impl Fn(&AnimationMilestone) + 'static) -> EventId {
    self.milestone_reached.subscribe(Rc::new(handler))
  }

  /// 退订里程碑到达。
  pub fn off_milestone_reached(&self, id: EventId) {
    self.milestone_reached.unsubscribe(id);
  }

  /// 最终结果，永不取消。
  pub fn completion(&self) -> Slot<AnimationPlaybackResult> {
    self.completion.clone()
  }

  /// 等一个具名里程碑。
  ///
  /// 名字不在定义里时立刻返回 `Err`，对应 C# 的 `ArgumentException("Unknown action milestone.")`。
  pub fn wait_for_milestone(
    &self,
    name: &str,
  ) -> Result<impl Future<Output = MarkerOutcome>, AnimationError> {
    let slot = self
      .markers
      .borrow()
      .get(name)
      .cloned()
      .ok_or_else(|| AnimationError::argument("Unknown action milestone."))?;
    Ok(slot)
  }

  /// 任务句柄：完成给 `Ok`，取消/失败给 `Err`。
  pub fn as_task(&self) -> impl Future<Output = Result<(), AnimationError>> {
    let task = self.task.clone();
    async move {
      match task.await {
        TaskOutcome::Completed => Ok(()),
        TaskOutcome::Cancelled => Err(AnimationError::cancelled("Animation was cancelled.")),
        TaskOutcome::Failed(error) => Err(error),
      }
    }
  }

  /// 结果是否已经定下。
  ///
  /// C# 在 `Play` 里写的是 `Completion.IsCompletedSuccessfully`——听着像"成功完成"，
  /// 但 `Completion` 这个 task 从不 fault、也从不 cancel，所以它实际只表示"已定"。
  /// 这里按它**实际**的语义取名。
  pub fn is_settled(&self) -> bool {
    self.completion.is_set()
  }

  /// 已定结果的一次快照，不清空。
  pub fn peek_result(&self) -> Option<AnimationPlaybackResult> {
    self.completion.inner.borrow().value.clone()
  }

  fn observe(&self, milestone: AnimationMilestone) -> Vec<Waker> {
    // 里程碑名字来自 `run.Definition.Markers`，键就由同一张表建出来，
    // 所以取不到只能是定义被绕过——静默跳过，不 panic。
    let slot = self.markers.borrow().get(&milestone.name).cloned();
    slot
      .and_then(|slot| slot.settle(Ok(milestone)))
      .unwrap_or_default()
  }

  fn seal(&self) {
    self.milestone_reached.clear();
  }

  /// 结算。已经结算过则返回 `false` 且什么都不做。
  fn finish(&self, result: AnimationPlaybackResult) -> bool {
    let Some(wakers) = self.settle(result) else {
      return false;
    };
    for waker in wakers {
      waker.wake();
    }
    true
  }

  /// Resolve every handle atomically; the owner wakes only after committing its state.
  fn settle(&self, result: AnimationPlaybackResult) -> Option<Vec<Waker>> {
    let mut wakers = self.completion.settle(result.clone())?;
    let task = match &result {
      AnimationPlaybackResult::Completed { .. } => TaskOutcome::Completed,
      AnimationPlaybackResult::Cancelled { .. } => TaskOutcome::Cancelled,
      AnimationPlaybackResult::Failed { error, .. } => TaskOutcome::Failed(error.clone()),
    };
    if let Some(waiters) = self.task.settle(task) {
      wakers.extend(waiters);
    }
    let marker_count = {
      let markers = self.markers.borrow();
      markers.len()
    };
    // Settle all slots without invoking user code or holding a borrow across a wake.
    let slots: Vec<Slot<MarkerOutcome>> = {
      let markers = self.markers.borrow();
      markers.values().cloned().collect()
    };
    for slot in slots {
      if let Some(waiters) = slot.settle(Err(AnimationError::cancelled(
        "Action milestone will not be reached.",
      ))) {
        wakers.extend(waiters);
      }
    }
    if result.outcome() != AnimationOutcome::Completed || marker_count == 0 {
      self.seal();
    }
    Some(wakers)
  }
}

/// 播放句柄的进程内身份发号器。
struct AnimationIdentity;

impl AnimationIdentity {
  fn next() -> i64 {
    static NEXT: AtomicI64 = AtomicI64::new(0);
    NEXT.fetch_add(1, Ordering::Relaxed) + 1
  }
}

/// 事件订阅句柄。
///
/// 每个事件的编号各自从 0 开始，退订时要交回给**同一个**事件。
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct EventId(usize);

/// 不会失败的事件处理器。`Rc` 是因为派发前要快照，快照里得是共享所有权。
pub type Handler<T> = Rc<dyn Fn(&T)>;

/// 会失败的事件处理器。
pub(crate) type FallibleHandler<T> = Rc<dyn Fn(&T) -> Result<(), AnimationError>>;

/// 不会失败的事件。
///
/// 公开是因为 C# 在两个端口上都用 `event`：播放侧发帧、渲染侧发绘制回执。
/// 渲染器不在这个 crate 里（它要 gdext），所以回执事件得能被它持有。
/// 派发前快照、编号从 0 起、退订置空不搬位——这些都是与 C# 多播委托对齐的
/// 行为，见 [`Event::emit`]。
pub struct Event<T> {
  handlers: RefCell<Vec<Option<Handler<T>>>>,
}

impl<T> Event<T> {
  /// 空事件表。
  pub fn new() -> Self {
    Self {
      handlers: RefCell::new(Vec::new()),
    }
  }

  /// 订阅，返回退订句柄。
  pub fn subscribe(&self, handler: Handler<T>) -> EventId {
    let mut handlers = self.handlers.borrow_mut();
    let id = handlers.len();
    handlers.push(Some(handler));
    EventId(id)
  }

  /// 退订。**只置空、不搬位**：否则已经发出去的句柄会指到别人身上。
  pub fn unsubscribe(&self, id: EventId) {
    if let Some(slot) = self.handlers.borrow_mut().get_mut(id.0) {
      *slot = None;
    }
  }

  /// 清空。析构路径用，此时句柄不再有意义。
  pub fn clear(&self) {
    self.handlers.borrow_mut().clear();
  }

  /// 派发。**先快照再调用**：回调里增删订阅不影响本轮，与 C# 多播委托一致。
  pub fn emit(&self, value: &T) {
    self.emit_while(value, || true);
  }

  /// A replaced operation must not deliver the rest of its subscriber snapshot.
  pub(crate) fn emit_while(&self, value: &T, current: impl Fn() -> bool) {
    let single: Option<Handler<T>> = {
      let handlers = self.handlers.borrow();
      let mut active = handlers.iter().flatten();
      match (active.next(), active.next()) {
        (None, _) => return,
        (Some(only), None) => Some(Rc::clone(only)),
        (Some(_), Some(_)) => None,
      }
    };
    if let Some(handler) = single {
      if current() {
        handler(value);
      }
      return;
    }
    let snapshot: Vec<Handler<T>> = self.handlers.borrow().iter().flatten().cloned().collect();
    for handler in snapshot {
      if !current() {
        break;
      }
      handler(value);
    }
  }
}

impl<T> Default for Event<T> {
  fn default() -> Self {
    Self::new()
  }
}

/// 会失败的事件：当前操作的第一个 `Err` 中止本轮；被替换回调的错误不能 fault 新操作。
///
/// 只有"渲染器提交"这类真会失败的回调走这里，语义对应 C# 把回调包在
/// `try/catch` 里的那几处。
pub(crate) struct FallibleEvent<T> {
  handlers: RefCell<Vec<Option<FallibleHandler<T>>>>,
}

impl<T> FallibleEvent<T> {
  pub(crate) fn new() -> Self {
    Self {
      handlers: RefCell::new(Vec::new()),
    }
  }

  pub(crate) fn subscribe(&self, handler: FallibleHandler<T>) -> EventId {
    let mut handlers = self.handlers.borrow_mut();
    let id = handlers.len();
    handlers.push(Some(handler));
    EventId(id)
  }

  pub(crate) fn unsubscribe(&self, id: EventId) {
    if let Some(slot) = self.handlers.borrow_mut().get_mut(id.0) {
      *slot = None;
    }
  }

  pub(crate) fn clear(&self) {
    self.handlers.borrow_mut().clear();
  }

  pub(crate) fn emit_while(
    &self,
    value: &T,
    current: impl Fn() -> bool,
  ) -> Result<(), AnimationError> {
    let single: Option<FallibleHandler<T>> = {
      let handlers = self.handlers.borrow();
      let mut active = handlers.iter().flatten();
      match (active.next(), active.next()) {
        (None, _) => return Ok(()),
        (Some(only), None) => Some(Rc::clone(only)),
        (Some(_), Some(_)) => None,
      }
    };
    if let Some(handler) = single {
      if current() {
        if let Err(error) = handler(value) {
          if current() {
            return Err(error);
          }
        }
      }
      return Ok(());
    }
    let snapshot: Vec<FallibleHandler<T>> =
      self.handlers.borrow().iter().flatten().cloned().collect();
    for handler in snapshot {
      if !current() {
        break;
      }
      if let Err(error) = handler(value) {
        // The old callback cannot fault a replacement selected during that callback.
        if current() {
          return Err(error);
        }
        break;
      }
    }
    Ok(())
  }
}

/// 一次播放的全部可变状态。
struct Run {
  operation: AnimationOperation,
  definition: AnimationActionDefinition,
  mode: AnimationPlayMode,
  cancellation: Option<Cancellation>,
  registration: Option<CancellationRegistration>,
  frames: i32,
  frame_duration: f64,
  ending: bool,
  restart: bool,
  submitted: Option<AnimationFrameStamp>,
  pending: Vec<AnimationMarker>,
  counts: BTreeMap<String, i64>,
}

/// 控制器本体状态。
struct Inner<T> {
  state: AnimationPlaybackState,
  run: Option<Run>,
  revision: i64,
  sequence: i64,
  debt: f64,
  paused: bool,
  disposed: bool,
  pending_drawing: Option<AnimationFrame<T>>,
}

/// 逐帧取样、按绘制回执推进的播放控制器。
///
/// 两个类型参数：`T` 是"一帧要画什么"，由时间轴产出、原样交给渲染器；`P` 是时间轴
/// 自己。C# 只有一个 `T`，因为接口在那里是引用类型；Rust 想拿到单态化就得把时间轴
/// 也写进类型里。要求 `T: Clone` 是因为同一帧既要以 `&` 交给 `Sampled`、又要被提交
/// 给渲染器持有；C# 里靠引用共享，Rust 里只能复制一份
/// （[`crate::playback::GafDrawingFrame`] 持 `Rc`，复制很便宜）。
pub struct AnimationPlaybackController<T: Clone, P: AnimationTimeline<T>> {
  player: i64,
  policy: AnimationPlaybackPolicy,
  timeline: RefCell<P>,
  inner: RefCell<Inner<T>>,
  frame_ready: FallibleEvent<AnimationFrame<T>>,
  sampled: FallibleEvent<AnimationSample<T>>,
  milestone_reached: Event<AnimationMilestone>,
  frame_invalidated: Event<AnimationInvalidation>,
  state_changed: Event<()>,
  failed: Event<AnimationError>,
}

impl<T: Clone, P: AnimationTimeline<T>> AnimationPlaybackController<T, P> {
  /// 用一条时间轴建控制器。
  ///
  /// 时间轴自报的帧率必须落在 `(0, 240]`，否则立即失败——这条在 C# 里是构造期
  /// 抛 `ArgumentException("Invalid playback clock policy.")`。
  pub fn new(
    timeline: P,
    policy: AnimationPlaybackPolicy,
    frames_per_second: f64,
  ) -> Result<Self, AnimationError> {
    if !frames_per_second.is_finite()
      || frames_per_second <= 0.0
      || frames_per_second > 240.0
      || policy.max_steps_per_advance < 1
      || policy.max_steps_per_advance > 10_000
      || !policy.max_time_debt_seconds.is_finite()
      || policy.max_time_debt_seconds <= 0.0
      || policy.max_finite_frames < 1
    {
      return Err(AnimationError::argument("Invalid playback clock policy."));
    }
    Ok(Self {
      player: AnimationIdentity::next(),
      policy,
      timeline: RefCell::new(timeline),
      inner: RefCell::new(Inner {
        state: AnimationPlaybackState::Stopped,
        run: None,
        revision: 0,
        sequence: 0,
        debt: 0.0,
        paused: false,
        disposed: false,
        pending_drawing: None,
      }),
      frame_ready: FallibleEvent::new(),
      sampled: FallibleEvent::new(),
      milestone_reached: Event::new(),
      frame_invalidated: Event::new(),
      state_changed: Event::new(),
      failed: Event::new(),
    })
  }

  /// 当前状态。
  pub fn state(&self) -> AnimationPlaybackState {
    self.inner.borrow().state
  }

  /// 当前动作名；没在播时是空串。
  pub fn current_action(&self) -> String {
    self
      .inner
      .borrow()
      .run
      .as_ref()
      .map(|run| run.definition.name.clone())
      .unwrap_or_default()
  }

  /// 当前播放的凭据。
  pub fn current_token(&self) -> Option<AnimationToken> {
    self
      .inner
      .borrow()
      .run
      .as_ref()
      .map(|run| run.operation.token())
  }

  /// 还需要继续取样。
  pub fn needs_tick(&self) -> bool {
    self.inner.borrow().state == AnimationPlaybackState::Playing
  }

  /// 有待处理的取消，需要属主定期泵一下。
  pub fn needs_cancellation_pump(&self) -> bool {
    let inner = self.inner.borrow();
    let Some(run) = inner.run.as_ref() else {
      return false;
    };
    run.cancellation.is_some()
      && matches!(
        inner.state,
        AnimationPlaybackState::Playing
          | AnimationPlaybackState::Paused
          | AnimationPlaybackState::AwaitingDraw
      )
  }

  /// 有限动作已经走到终点、正等最后一帧的绘制回执。
  pub fn awaiting_terminal_draw(&self) -> bool {
    let inner = self.inner.borrow();
    inner.state == AnimationPlaybackState::AwaitingDraw
      && inner
        .run
        .as_ref()
        .is_some_and(|run| run.ending && run.mode == AnimationPlayMode::Once)
  }

  /// 取样版本，每推进一帧加一。
  pub fn revision(&self) -> i64 {
    self.inner.borrow().revision
  }

  /// 订阅"该画这一帧了"。回调返回 `Err` 会让播放进入 `Failed`。
  pub fn on_frame_ready(
    &self,
    handler: impl Fn(&AnimationFrame<T>) -> Result<(), AnimationError> + 'static,
  ) -> EventId {
    self.frame_ready.subscribe(Rc::new(handler))
  }

  /// 退订绘制提交。
  pub fn off_frame_ready(&self, id: EventId) {
    self.frame_ready.unsubscribe(id);
  }

  /// 订阅取样。回调返回 `Err` 会让播放进入 `Failed`。
  pub fn on_sampled(
    &self,
    handler: impl Fn(&AnimationSample<T>) -> Result<(), AnimationError> + 'static,
  ) -> EventId {
    self.sampled.subscribe(Rc::new(handler))
  }

  /// 退订取样。
  pub fn off_sampled(&self, id: EventId) {
    self.sampled.unsubscribe(id);
  }

  /// 订阅里程碑到达。
  pub fn on_milestone_reached(&self, handler: impl Fn(&AnimationMilestone) + 'static) -> EventId {
    self.milestone_reached.subscribe(Rc::new(handler))
  }

  /// 退订里程碑到达。
  pub fn off_milestone_reached(&self, id: EventId) {
    self.milestone_reached.unsubscribe(id);
  }

  /// 订阅画面失效。
  pub fn on_frame_invalidated(
    &self,
    handler: impl Fn(&AnimationInvalidation) + 'static,
  ) -> EventId {
    self.frame_invalidated.subscribe(Rc::new(handler))
  }

  /// 退订画面失效。
  pub fn off_frame_invalidated(&self, id: EventId) {
    self.frame_invalidated.unsubscribe(id);
  }

  /// 订阅状态变化。
  pub fn on_state_changed(&self, handler: impl Fn() + 'static) -> EventId {
    self.state_changed.subscribe(Rc::new(move |_| handler()))
  }

  /// 订阅失败。
  pub fn on_failed(&self, handler: impl Fn(&AnimationError) + 'static) -> EventId {
    self.failed.subscribe(Rc::new(handler))
  }

  /// 时间轴自报的帧率。
  pub fn frames_per_second(&self) -> f64 {
    self.timeline.borrow().frames_per_second()
  }

  /// 借时间轴做只读查询（比如把请求解析成定义）。
  ///
  /// 用闭包而不是返回 `Ref`，是为了不让借用跑到调用方去。**闭包里不许回调
  /// 播放器**——那会拿着时间轴的共享借用去要独占借用。
  pub fn with_timeline<R>(&self, read: impl FnOnce(&P) -> R) -> R {
    read(&self.timeline.borrow())
  }

  /// 开始一次播放，替换掉上一次。
  pub fn start(
    &self,
    definition: AnimationActionDefinition,
    mode: AnimationPlayMode,
    cancellation: Option<&Cancellation>,
  ) -> Result<AnimationOperation, AnimationError> {
    if self.inner.borrow().disposed {
      return Err(AnimationError::disposed(
        "Animation playback controller was disposed.",
      ));
    }
    if cancellation.is_some_and(Cancellation::is_cancellation_requested) {
      return Err(AnimationError::cancelled(
        "Animation playback was cancelled.",
      ));
    }
    definition.validate(mode)?;

    let frames_per_second = self.timeline.borrow().frames_per_second();
    let fps = definition.frames_per_second.unwrap_or(frames_per_second);
    let frame_duration = 1.0 / fps;

    let (token, previous) = {
      let mut inner = self.inner.borrow_mut();
      inner.sequence = inner.sequence.wrapping_add(1);
      (
        AnimationToken::new(self.player, inner.sequence),
        inner.run.take(),
      )
    };
    let operation = AnimationOperation::new(
      token,
      definition.markers.iter().map(|marker| marker.name.clone()),
    );
    let registration = cancellation.map(|cancellation| {
      let handle = operation.clone();
      cancellation.register(move || {
        let _ = handle.finish(AnimationPlaybackResult::cancelled(handle.token));
      })
    });
    let run = Run {
      operation: operation.clone(),
      definition,
      mode,
      cancellation: cancellation.cloned(),
      registration,
      frames: 0,
      frame_duration,
      ending: false,
      restart: false,
      submitted: None,
      pending: Vec::new(),
      counts: BTreeMap::new(),
    };
    {
      let mut inner = self.inner.borrow_mut();
      inner.run = Some(run);
      inner.debt = 0.0;
      inner.paused = false;
      inner.pending_drawing = None;
    }
    // 换人之前先把旧的结掉：它的绘制回执从此不再作数。
    if let Some(mut previous) = previous {
      if let Some(mut registration) = previous.registration.take() {
        registration.dispose();
      }
      let _ = previous
        .operation
        .finish(AnimationPlaybackResult::cancelled(
          previous.operation.token(),
        ));
    }

    // 运行期错误**不回给调用方**：C# 的 `Start` 把异常收进 `Fault` 后就返回
    // 句柄，失败由 `Failed` 事件和句柄结果报告。只有入参校验才会抛。
    match self.begin(token) {
      Ok(()) => {
        if self.is_current(token) {
          self.state_changed.emit(&());
        }
      }
      Err(error) => self.fault(token, error),
    }
    Ok(operation)
  }

  /// `Start` 的"挂上去之后"那一段：停旧时间轴、开场、取第一帧。
  fn begin(&self, token: AnimationToken) -> Result<(), AnimationError> {
    // Cancelling the previous handle can synchronously start a newer operation.
    if !self.is_current(token) {
      return Ok(());
    }
    self.timeline.borrow_mut().stop();
    self.inner.borrow_mut().state = AnimationPlaybackState::Playing;
    if self.poll_cancellation() {
      return Ok(());
    }
    let selected = {
      let inner = self.inner.borrow();
      inner
        .run
        .as_ref()
        .filter(|run| run.operation.token() == token)
        .map(|run| (run.definition.clone(), run.mode))
    };
    let Some((definition, mode)) = selected else {
      return Ok(());
    };
    self.timeline.borrow_mut().start_action(&definition, mode)?;
    self.step(token, true)
  }

  /// 按真实流逝时间推进。
  ///
  /// 与 C# 的差异：C# 把运行期异常吞进 `Fault` 只走事件，这里同一个错误**既**
  /// `Fault` 也回给调用方——状态与事件序列不变，只是更好断言。
  pub fn advance(&self, seconds: f64) -> Result<(), AnimationError> {
    if !seconds.is_finite() || seconds < 0.0 {
      return Err(AnimationError::argument(
        "Animation advance must be a finite, non-negative number of seconds.",
      ));
    }
    if self.poll_cancellation() || !self.needs_tick() {
      return Ok(());
    }
    let Some((token, frame_duration)) = self.active_run() else {
      return Ok(());
    };
    match self.advance_inner(token, frame_duration, seconds) {
      Ok(()) => Ok(()),
      Err(error) => {
        self.fault(token, error.clone());
        if self.is_current(token) {
          Err(error)
        } else {
          // The failed old handle retains its error; its synchronous waiter
          // already selected a different operation for the caller to drive.
          Ok(())
        }
      }
    }
  }

  fn advance_inner(
    &self,
    token: AnimationToken,
    frame_duration: f64,
    seconds: f64,
  ) -> Result<(), AnimationError> {
    {
      let mut inner = self.inner.borrow_mut();
      if seconds > self.policy.max_time_debt_seconds - inner.debt {
        return Err(AnimationError::state(
          "Animation time debt exceeded its budget.",
        ));
      }
      inner.debt += seconds;
    }
    let mut steps = 0;
    while steps < self.policy.max_steps_per_advance
      && self.inner.borrow().debt >= frame_duration
      && self.needs_tick()
      && self.is_current(token)
    {
      self.inner.borrow_mut().debt -= frame_duration;
      self.step(token, false)?;
      steps += 1;
    }
    self.submit(token)
  }

  /// 收到绘制回执：确认里程碑、结算终点、放行下一帧。
  ///
  /// 凭据必须与当前提交**完全一致**（含控制器身份），否则返回 `false`——重复
  /// 确认、过期确认、别人的确认都不算数。
  pub fn acknowledge_draw(&self, stamp: AnimationFrameStamp) -> bool {
    if self.poll_cancellation() {
      return false;
    }
    // 第一段：校验并取出待确认的里程碑。不碰回调。
    struct Snapshot {
      operation: AnimationOperation,
      token: AnimationToken,
      cancellation: Option<Cancellation>,
      registration: Option<CancellationRegistration>,
      ending: bool,
      mode: AnimationPlayMode,
    }
    let (snapshot, milestones) = {
      let mut inner = self.inner.borrow_mut();
      if inner.state != AnimationPlaybackState::AwaitingDraw {
        return false;
      }
      let player = self.player;
      let paused = inner.paused;
      let Some(run) = inner.run.as_mut() else {
        return false;
      };
      if run.submitted != Some(stamp) || stamp.player != player {
        return false;
      }
      run.submitted = None;
      let pending = std::mem::take(&mut run.pending);
      let mut milestones = Vec::with_capacity(pending.len());
      for marker in &pending {
        let count = run.counts.entry(marker.name.clone()).or_insert(0);
        *count += 1;
        milestones.push(AnimationMilestone {
          token: run.operation.token(),
          name: marker.name.clone(),
          frame: stamp,
          occurrence: *count,
        });
      }
      let snapshot = Snapshot {
        operation: run.operation.clone(),
        token: run.operation.token(),
        cancellation: run.cancellation.clone(),
        registration: if run.ending && run.mode == AnimationPlayMode::Once {
          run.registration.take()
        } else {
          None
        },
        ending: run.ending,
        mode: run.mode,
      };
      if run.ending && run.mode == AnimationPlayMode::Loop {
        run.restart = true;
      }
      // Commit the owner before a marker/completion waiter can start its successor.
      inner.state = if snapshot.ending && snapshot.mode == AnimationPlayMode::Once {
        AnimationPlaybackState::Completed
      } else if paused {
        AnimationPlaybackState::Paused
      } else {
        AnimationPlaybackState::Playing
      };
      (snapshot, milestones)
    };

    // Resolve markers and the terminal handle together, then wake with no borrowed state.
    let mut wakers = Vec::new();
    for milestone in &milestones {
      wakers.extend(snapshot.operation.observe(milestone.clone()));
    }

    if snapshot.ending && snapshot.mode == AnimationPlayMode::Once {
      if let Some(mut registration) = snapshot.registration {
        registration.dispose();
      }
      if let Some(waiters) = snapshot
        .operation
        .settle(AnimationPlaybackResult::completed(snapshot.token, stamp))
      {
        wakers.extend(waiters);
      }
    }
    for waker in wakers {
      waker.wake();
    }
    self
      .state_changed
      .emit_while(&(), || self.is_current(snapshot.token));

    // 第四段：通知里程碑。任何一次通知都可能重入或取消，每步都复核。
    for milestone in &milestones {
      if !self.is_current(snapshot.token)
        || snapshot
          .cancellation
          .as_ref()
          .is_some_and(Cancellation::is_cancellation_requested)
      {
        break;
      }
      snapshot
        .operation
        .milestone_reached
        .emit_while(milestone, || self.is_receiving(snapshot.token));
      if self.is_receiving(snapshot.token) {
        self
          .milestone_reached
          .emit_while(milestone, || self.is_receiving(snapshot.token));
      }
    }
    if snapshot.ending && snapshot.mode == AnimationPlayMode::Once {
      snapshot.operation.seal();
    }
    true
  }

  /// 收到渲染器的绘制回执。
  pub fn acknowledge_receipt(&self, receipt: AnimationDrawReceipt) -> bool {
    self.acknowledge_draw(receipt.stamp)
  }

  /// 把外部线程请求的取消落到属主循环上。
  pub fn poll_cancellation(&self) -> bool {
    let (requested, state) = {
      let inner = self.inner.borrow();
      let requested = inner
        .run
        .as_ref()
        .and_then(|run| run.cancellation.as_ref())
        .is_some_and(Cancellation::is_cancellation_requested);
      (requested, inner.state)
    };
    if !requested
      || matches!(
        state,
        AnimationPlaybackState::Completed | AnimationPlaybackState::Failed
      )
    {
      return false;
    }
    self.stop(false);
    true
  }

  /// 暂停推进（不影响已经提交的帧）。
  pub fn pause(&self) {
    if self.inner.borrow().disposed {
      return;
    }
    self.inner.borrow_mut().paused = true;
    if self.inner.borrow().state == AnimationPlaybackState::Playing {
      self.inner.borrow_mut().state = AnimationPlaybackState::Paused;
      self.state_changed.emit(&());
    }
  }

  /// 继续推进。
  pub fn resume(&self) {
    if self.inner.borrow().disposed || self.poll_cancellation() {
      return;
    }
    self.inner.borrow_mut().paused = false;
    if self.inner.borrow().state == AnimationPlaybackState::Paused {
      self.inner.borrow_mut().state = AnimationPlaybackState::Playing;
      self.state_changed.emit(&());
    }
  }

  /// 停止并作废当前播放。
  pub fn stop(&self, clear: bool) {
    let (run, invalidated) = {
      let mut inner = self.inner.borrow_mut();
      inner.debt = 0.0;
      inner.paused = false;
      inner.pending_drawing = None;
      inner.state = AnimationPlaybackState::Stopped;
      inner.sequence = inner.sequence.wrapping_add(1);
      (
        inner.run.take(),
        AnimationInvalidation {
          token: AnimationToken::new(self.player, inner.sequence),
          clear_drawing: clear,
        },
      )
    };
    self.timeline.borrow_mut().stop();
    let mut wakers = Vec::new();
    if let Some(mut run) = run {
      if let Some(mut registration) = run.registration.take() {
        registration.dispose();
      }
      if let Some(waiters) = run
        .operation
        .settle(AnimationPlaybackResult::cancelled(run.operation.token()))
      {
        wakers.extend(waiters);
      }
    }
    self.frame_invalidated.emit_while(&invalidated, || {
      self.inner.borrow().sequence == invalidated.token.sequence
    });
    for waker in wakers {
      waker.wake();
    }
    self.state_changed.emit_while(&(), || {
      self.inner.borrow().sequence == invalidated.token.sequence
    });
  }

  /// 释放。之后的 `start` 会失败，回调被清空。
  pub fn dispose(&self) {
    {
      let mut inner = self.inner.borrow_mut();
      if inner.disposed {
        return;
      }
      inner.disposed = true;
    }
    self.stop(true);
    self.frame_ready.clear();
    self.sampled.clear();
    self.milestone_reached.clear();
    self.frame_invalidated.clear();
    self.state_changed.clear();
    self.failed.clear();
  }

  /// 当前 run 的凭据与帧长。
  fn active_run(&self) -> Option<(AnimationToken, f64)> {
    self
      .inner
      .borrow()
      .run
      .as_ref()
      .map(|run| (run.operation.token(), run.frame_duration))
  }

  /// 这个凭据是不是还是当前那次播放。
  fn is_current(&self, token: AnimationToken) -> bool {
    self
      .inner
      .borrow()
      .run
      .as_ref()
      .is_some_and(|run| run.operation.token() == token)
  }

  pub(crate) fn is_receiving(&self, token: AnimationToken) -> bool {
    let inner = self.inner.borrow();
    !inner.disposed
      && inner.run.as_ref().is_some_and(|run| {
        run.operation.token() == token
          && !run
            .cancellation
            .as_ref()
            .is_some_and(Cancellation::is_cancellation_requested)
      })
  }

  /// 取一帧。
  ///
  /// 顺序照抄 C#：重放 → 预算 → 取样 → 回调 → 归纳里程碑与终点 → 提交。
  fn step(&self, token: AnimationToken, submit_frame: bool) -> Result<(), AnimationError> {
    if !self.is_current(token) || self.poll_cancellation() {
      return Ok(());
    }
    // 重放（循环回到起点）与有限帧预算，都在取样之前。
    {
      let mut inner = self.inner.borrow_mut();
      let max_finite_frames = self.policy.max_finite_frames;
      let Some(run) = inner
        .run
        .as_mut()
        .filter(|run| run.operation.token() == token)
      else {
        return Ok(());
      };
      if run.restart {
        run.restart = false;
        run.frames = 0;
        self
          .timeline
          .borrow_mut()
          .start_action(&run.definition, run.mode)?;
      }
      if run.mode == AnimationPlayMode::Once && run.frames >= max_finite_frames {
        return Err(AnimationError::state(
          "Finite animation did not reach its declared end within budget.",
        ));
      }
    }

    let sample = self.timeline.borrow_mut().step()?;
    let revision = {
      let mut inner = self.inner.borrow_mut();
      if inner
        .run
        .as_ref()
        .is_none_or(|run| run.operation.token() != token)
      {
        return Ok(());
      }
      inner.revision = inner
        .revision
        .checked_add(1)
        .ok_or_else(|| AnimationError::state("Animation revision overflowed."))?;
      let revision = inner.revision;
      if let Some(run) = inner.run.as_mut() {
        run.frames += 1;
      }
      revision
    };

    // 回调前不持有任何借用：`Sampled` 里可以重入 `start`。
    //
    // 原件原样转发，**不**把 `sample.revision` 换成控制器的 `revision`：C# 这里是
    // `Sampled?.Invoke(sample)`，两个计数器互不相干——时间轴报的是它自己解码到了
    // 第几版，控制器数的是它推进了几帧。帧凭据（`AnimationFrameStamp::revision`）
    // 用的是后者。
    self
      .sampled
      .emit_while(&sample, || self.is_receiving(token))?;
    if !self.is_current(token) || self.poll_cancellation() {
      return Ok(());
    }

    let awaiting = {
      let mut inner = self.inner.borrow_mut();
      if inner
        .run
        .as_ref()
        .is_none_or(|run| run.operation.token() != token)
      {
        return Ok(());
      }
      let signals = &sample.signals;
      let stopped_tracks = &sample.stopped_tracks;
      let player = self.player;
      let Some(run) = inner.run.as_mut() else {
        return Ok(());
      };
      // 保序展开：定义里的顺序不是事件顺序，同一帧撞两次就是两次出现。
      let mut pending = Vec::new();
      for signal in signals {
        for marker in &run.definition.markers {
          if signal.track == marker.track && signal.name == marker.signal {
            pending.push(marker.clone());
          }
        }
      }
      let ending = match run.definition.end.as_ref() {
        Some(end) => match end.kind {
          AnimationEndKind::Signal => end.signal.as_ref().is_some_and(|name| {
            signals
              .iter()
              .any(|signal| signal.track == end.track && signal.name == *name)
          }),
          AnimationEndKind::Stopped => stopped_tracks.contains(&end.track),
          AnimationEndKind::Frames => run.frames >= end.frames,
        },
        None => false,
      };
      run.ending = ending;
      run.pending = pending;
      let stamp = AnimationFrameStamp {
        playback: token.sequence,
        revision,
        player,
      };
      run.submitted = Some(stamp);
      let awaiting = run.ending || !run.pending.is_empty();
      inner.pending_drawing = Some(AnimationFrame {
        stamp,
        // The sample is owned here and is not read after this point; moving the
        // drawing list avoids cloning every sprite, filter and string per frame.
        drawing: sample.drawing,
      });
      if awaiting {
        inner.state = AnimationPlaybackState::AwaitingDraw;
      }
      awaiting
    };
    if submit_frame || awaiting {
      self.submit(token)?;
    }
    Ok(())
  }

  /// 把手上的待提交帧交给渲染器。
  fn submit(&self, token: AnimationToken) -> Result<(), AnimationError> {
    if !self.is_current(token) {
      return Ok(());
    }
    let frame = { self.inner.borrow_mut().pending_drawing.take() };
    let Some(frame) = frame else {
      return Ok(());
    };
    // 渲染器可能同步失败，也可能重入；这两件事都要求此刻没有借用。
    self
      .frame_ready
      .emit_while(&frame, || self.is_receiving(token))?;
    if !self.is_current(token) {
      return Ok(());
    }
    let awaiting = {
      let inner = self.inner.borrow();
      inner.state == AnimationPlaybackState::AwaitingDraw
    };
    if awaiting {
      self
        .state_changed
        .emit_while(&(), || self.is_current(token));
    }
    Ok(())
  }

  /// 出错：结算句柄、停时间轴、作废画面。
  fn fault(&self, token: AnimationToken, error: AnimationError) {
    if !self.is_current(token) {
      return;
    }
    let (operation, invalidated) = {
      let mut inner = self.inner.borrow_mut();
      if inner
        .run
        .as_ref()
        .is_none_or(|run| run.operation.token() != token)
      {
        return;
      }
      inner.pending_drawing = None;
      inner.debt = 0.0;
      inner.state = AnimationPlaybackState::Failed;
      inner.sequence = inner.sequence.wrapping_add(1);
      let invalidated = AnimationInvalidation {
        token: AnimationToken::new(self.player, inner.sequence),
        clear_drawing: true,
      };
      let Some(run) = inner.run.as_mut() else {
        return;
      };
      run.submitted = None;
      if let Some(mut registration) = run.registration.take() {
        registration.dispose();
      }
      (run.operation.clone(), invalidated)
    };
    self.timeline.borrow_mut().stop();
    let wakers = operation
      .settle(AnimationPlaybackResult::failed(token, error.clone()))
      .unwrap_or_default();
    self
      .frame_invalidated
      .emit_while(&invalidated, || self.is_current(token));
    for waker in wakers {
      waker.wake();
    }
    if !self.is_current(token) {
      return;
    }
    self
      .state_changed
      .emit_while(&(), || self.is_current(token));
    if self.is_current(token) {
      self.failed.emit_while(&error, || self.is_current(token));
    }
  }
}

impl<T: Clone, P: AnimationTimeline<T>> Drop for AnimationPlaybackController<T, P> {
  fn drop(&mut self) {
    self.dispose();
  }
}

/// 时间轴：一次取一帧，解码素材而不是读时钟。
///
/// `start`/`step` 会失败——GAF 的 `Tick()` 会在超出预算时中止一段播放，C# 里那个
/// 异常从 `IAnimationTimeline<T>.Step()` 冒出来后被控制器的 `try/catch` 接住
/// 转成 `Fault`。`stop` 在 C# 侧不会抛，所以不返回 `Result`。
pub trait AnimationTimeline<T> {
  /// 自报帧率。
  fn frames_per_second(&self) -> f64;

  /// 从头开始（可以指定片段）。
  fn start(&mut self, clip: Option<&str>) -> Result<(), AnimationError>;

  /// Select an explicit playback contract. Raw/loop inspection retains authored semantics.
  fn start_action(
    &mut self,
    definition: &AnimationActionDefinition,
    _mode: AnimationPlayMode,
  ) -> Result<(), AnimationError> {
    self.start(definition.clip.as_deref())
  }

  /// 取下一帧。
  fn step(&mut self) -> Result<AnimationSample<T>, AnimationError>;

  /// 停下。
  fn stop(&mut self);
}

/// 校验动作定义。
///
/// C# 还检查 `Enum.IsDefined`，Rust 的枚举天然不会有越界值，那两条省掉。
fn validate(
  definition: &AnimationActionDefinition,
  mode: AnimationPlayMode,
) -> Result<(), AnimationError> {
  let blank = |value: &str| value.trim().is_empty();
  let mut names: Vec<&str> = definition
    .markers
    .iter()
    .map(|marker| marker.name.as_str())
    .collect();
  names.sort_unstable();
  names.dedup();
  if blank(&definition.name)
    || definition.markers.len() > 128
    || definition
      .markers
      .iter()
      .any(|marker| blank(&marker.name) || blank(&marker.track) || blank(&marker.signal))
    || names.len() != definition.markers.len()
  {
    return Err(AnimationError::argument("Invalid action definition."));
  }
  if mode == AnimationPlayMode::Once && definition.end.is_none() {
    return Err(AnimationError::argument(
      "A finite action needs an explicit completion rule.",
    ));
  }
  if let Some(fps) = definition.frames_per_second {
    if !fps.is_finite() || fps <= 0.0 || fps > 240.0 {
      return Err(AnimationError::argument("Invalid action frame rate."));
    }
  }
  if let Some(end) = definition.end.as_ref() {
    let frames_bad = end.kind == AnimationEndKind::Frames && end.frames <= 0;
    let track_bad = end.kind != AnimationEndKind::Frames && blank(&end.track);
    let signal_bad = end.kind == AnimationEndKind::Signal
      && end.signal.as_ref().is_none_or(|signal| blank(signal));
    if frames_bad || track_bad || signal_bad {
      return Err(AnimationError::argument("Invalid action completion rule."));
    }
  }
  Ok(())
}

impl AnimationToken {
  /// 构造一个播放凭据。
  pub fn new(player: i64, sequence: i64) -> Self {
    Self { player, sequence }
  }
}

#[cfg(test)]
mod slot_tests {
  use std::{
    future::Future,
    pin::Pin,
    sync::{
      atomic::{AtomicUsize, Ordering},
      Arc,
    },
    task::{Context, Poll, Wake, Waker},
  };

  use super::Slot;

  struct WakeCount(AtomicUsize);

  impl Wake for WakeCount {
    fn wake(self: Arc<Self>) {
      self.0.fetch_add(1, Ordering::Relaxed);
    }
  }

  fn poll<T: Clone>(slot: &mut Slot<T>, waker: &Waker) -> Poll<T> {
    let mut context = Context::from_waker(waker);
    Pin::new(slot).poll(&mut context)
  }

  #[test]
  fn completion_is_stable_and_wakes_every_waiter() {
    let slot = Slot::new();
    let mut first = slot.clone();
    let mut second = slot.clone();
    let first_count = Arc::new(WakeCount(AtomicUsize::new(0)));
    let second_count = Arc::new(WakeCount(AtomicUsize::new(0)));
    let first_waker = Waker::from(Arc::clone(&first_count));
    let second_waker = Waker::from(Arc::clone(&second_count));

    assert_eq!(poll(&mut first, &first_waker), Poll::Pending);
    assert_eq!(poll(&mut second, &second_waker), Poll::Pending);
    assert!(slot.try_set(7));
    assert_eq!(first_count.0.load(Ordering::Relaxed), 1);
    assert_eq!(second_count.0.load(Ordering::Relaxed), 1);

    assert_eq!(poll(&mut first, &first_waker), Poll::Ready(7));
    assert_eq!(poll(&mut second, &second_waker), Poll::Ready(7));
    assert!(slot.is_set());
    assert!(!slot.try_set(8));

    let mut late = slot.clone();
    assert_eq!(poll(&mut late, &first_waker), Poll::Ready(7));
  }
}
