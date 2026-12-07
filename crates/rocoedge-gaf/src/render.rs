//! 引擎侧的渲染端口，以及把播放源与渲染器接起来的连接。
//!
//! 对应 C# 的 `Scripts/Presentation/Animation/AnimationRendering.cs`：
//! `IAnimationRenderSource<TFrame>` / `IAnimationRenderer<TFrame>` /
//! `AnimationRenderConnection<TFrame>`。这一层仍然不碰 gdext——它只描述"谁能发帧"
//! 和"谁能画帧"，真正的渲染器在 `rocoedge` crate 里。
//!
//! 三处与 C# 不同，都是所有权模型决定的，不是走样：
//!
//! - **端口方法一律收 `&self`**。C# 的渲染器是引用类型，`Submit` 里改自己的字段
//!   天经地义；Rust 侧的渲染器是个 gdext 节点，回调发生时它有没有被绑定由调用方
//!   决定，端口上写死 `&mut self` 会把这个决定提前锁死。内部可变性留给实现自己挑。
//! - **订阅交回 [`EventId`]，退订要还回去**。C# 用 `-=` 比委托实例，Rust 没有可比的
//!   东西，所以句柄是显式的。
//! - **回调的失败是返回值，不是异常**。`submit` 返回 `Err` 会被播放侧收成
//!   `Failed`——与 C# 把 `Submit` 抛出的异常收进 `Failed` 是同一条路径。

use std::rc::Rc;

use crate::animation::{AnimationDrawReceipt, AnimationError, AnimationInvalidation, EventId};
use crate::playback::{GafPlaybackController, GafRenderFrame};

/// 帧提交的处理器。
///
/// 和 [`Event<T>`] 那套「不失败」的处理器分开：提交是会失败的，失败要顺着
/// `Failed` 回到播放句柄上，所以这里得是 `Result`。
///
/// [`Event<T>`]: crate::animation::Event
pub type FrameReadyHandler<TFrame> = Rc<dyn Fn(&TFrame) -> Result<(), AnimationError>>;

/// 播放侧端口：发布帧、接收引擎的绘制回执。
///
/// 对应 C# 的 `IAnimationRenderSource<TFrame>`。
pub trait RenderSource<TFrame> {
  /// 订阅绘制提交。
  fn on_frame_ready(&self, handler: FrameReadyHandler<TFrame>) -> EventId;

  /// 退订绘制提交。
  fn off_frame_ready(&self, id: EventId);

  /// 订阅画面失效。
  fn on_frame_invalidated(&self, handler: Rc<dyn Fn(&AnimationInvalidation)>) -> EventId;

  /// 退订画面失效。
  fn off_frame_invalidated(&self, id: EventId);

  /// 收到绘制回执。重复回执与过期回执都不接受。
  fn acknowledge_receipt(&self, receipt: AnimationDrawReceipt) -> bool;
}

/// 引擎侧端口：应用帧、报告绘制相位已完成。
///
/// 对应 C# 的 `IAnimationRenderer<TFrame>`。
pub trait RenderTarget<TFrame> {
  /// 订阅绘制回执。
  ///
  /// C# 的 `Action<AnimationDrawReceipt>` 是按值传的；这里按引用，和 [`Event<T>`]
  /// 的处理器约定一致——回执是 `Copy`，差别只在签名上。
  ///
  /// [`Event<T>`]: crate::animation::Event
  fn on_frame_drawn(&self, handler: Rc<dyn Fn(&AnimationDrawReceipt)>) -> EventId;

  /// 退订绘制回执。
  fn off_frame_drawn(&self, id: EventId);

  /// 应用一帧。失败会被播放侧收成 `Failed`。
  fn submit(&self, frame: &TFrame) -> Result<(), AnimationError>;

  /// 画面作废。
  fn invalidate(&self, invalidation: &AnimationInvalidation);
}

/// 把一次播放源和一个渲染器接起来，并保证三处订阅一起拆掉。
///
/// C# 侧这个类的价值全在 `Dispose`：三处订阅必须同生同死，漏掉任何一处都会留下
/// 一条指向已释放对象的回调。Rust 侧同理——[`Drop`] 拆订阅，成对的 `Rc` 也随之
/// 松开，否则"源的回调握着渲染器、渲染器的回调握着源"就是一个环。
pub struct RenderConnection<TFrame> {
  source: Rc<dyn RenderSource<TFrame>>,
  target: Rc<dyn RenderTarget<TFrame>>,
  frame_ready: EventId,
  frame_invalidated: EventId,
  frame_drawn: EventId,
}

impl<TFrame: 'static> RenderConnection<TFrame> {
  /// 接上。构造完成后源与渲染器即互为对方的回调持有者。
  pub fn new(source: Rc<dyn RenderSource<TFrame>>, target: Rc<dyn RenderTarget<TFrame>>) -> Self {
    let submitting = Rc::clone(&target);
    let frame_ready = source.on_frame_ready(Rc::new(move |frame| submitting.submit(frame)));

    let invalidating = Rc::clone(&target);
    let frame_invalidated = source.on_frame_invalidated(Rc::new(move |invalidation| {
      invalidating.invalidate(invalidation)
    }));

    let acknowledging = Rc::clone(&source);
    // C# 的 `Acknowledge` 顺手判了空：`Dispose` 之后回执还要走到这里，
    // 此时 `_binding` 已经是 `null`。Rust 侧拆订阅时就摘掉了处理器，
    // 不会再有这一拍，所以这里不需要对应的判断。
    let frame_drawn = target.on_frame_drawn(Rc::new(move |receipt: &AnimationDrawReceipt| {
      acknowledging.acknowledge_receipt(*receipt);
    }));

    Self {
      source,
      target,
      frame_ready,
      frame_invalidated,
      frame_drawn,
    }
  }

  /// 这一连接指向的渲染器。
  pub fn target(&self) -> &Rc<dyn RenderTarget<TFrame>> {
    &self.target
  }
}

impl<TFrame> Drop for RenderConnection<TFrame> {
  fn drop(&mut self) {
    self.source.off_frame_ready(self.frame_ready);
    self.source.off_frame_invalidated(self.frame_invalidated);
    self.target.off_frame_drawn(self.frame_drawn);
  }
}

impl RenderSource<GafRenderFrame> for GafPlaybackController {
  fn on_frame_ready(&self, handler: FrameReadyHandler<GafRenderFrame>) -> EventId {
    GafPlaybackController::on_frame_ready(self, move |frame| handler(frame))
  }

  fn off_frame_ready(&self, id: EventId) {
    GafPlaybackController::off_frame_ready(self, id);
  }

  fn on_frame_invalidated(&self, handler: Rc<dyn Fn(&AnimationInvalidation)>) -> EventId {
    GafPlaybackController::on_frame_invalidated(self, move |invalidation| handler(invalidation))
  }

  fn off_frame_invalidated(&self, id: EventId) {
    GafPlaybackController::off_frame_invalidated(self, id);
  }

  fn acknowledge_receipt(&self, receipt: AnimationDrawReceipt) -> bool {
    GafPlaybackController::acknowledge_receipt(self, receipt)
  }
}
