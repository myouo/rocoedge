//! GAF 资产解码、时间轴求值与引擎无关的播放控制。
//!
//! 这一层刻意不依赖 gdext：GAF 的解析、模型构建和逐帧求值全是纯 CPU 状态，
//! 可以脱离 Godot 跑差分测试，直接对照归档的官方 JS 实现与 C# 版的行为。
//! 渲染侧只消费 [`runtime::GafDrawItem`]——已经算好的路径、变换、颜色、
//! 滤镜与遮罩，不需要认识资产结构。

pub mod animation;
pub mod binary;
pub mod compat;
pub mod composition;
pub mod display;
pub mod error;
pub mod math;
pub mod model;
pub mod playback;
pub mod render;
pub mod renderability;
pub mod runtime;
pub mod texture;

pub use animation::{
  AnimationActionDefinition, AnimationDrawReceipt, AnimationEnd, AnimationEndKind, AnimationError,
  AnimationErrorKind, AnimationFrame, AnimationFrameStamp, AnimationInvalidation, AnimationMarker,
  AnimationMilestone, AnimationOperation, AnimationOutcome, AnimationPlayMode,
  AnimationPlaybackController, AnimationPlaybackPolicy, AnimationPlaybackResult,
  AnimationPlaybackState, AnimationRequest, AnimationSample, AnimationSignal, AnimationTimeline,
  AnimationToken, Cancellation, CancellationRegistration, Event, EventId, Handler, MarkerOutcome,
  Slot,
};
pub use binary::GafBinary;
pub use compat::{GafCompatibility, GafFrameAddress};
pub use display::{GafDisplayContent, GafDisplayNode, GafDisplayNodeContent};
pub use error::{GafError, GafErrorKind, GafResult};
pub use math::{Mat3x2, Vec2, Vec4};
pub use model::{
  GafAction, GafActionKind, GafAtlas, GafAtlasRegion, GafBlurPasses, GafColor, GafElement,
  GafElementAtlasLocation, GafFilter, GafFilterKind, GafFilterPolicy, GafFrame, GafModel,
  GafObject, GafObjectKind, GafSequence, GafSourceBlend, GafSourceBlendFrames,
  GafSourceBlendMode, GafSourceBlendPlacement, GafSourceBlendScope, GafState, GafTimeline,
};
pub use playback::{
  GafActionCapability, GafActionCatalog, GafCompatibilityAdjustment, GafCompletionKind,
  GafDrawingFrame, GafPlaybackController, GafRenderFrame, GafTimelineAdapter,
};
pub use render::{FrameReadyHandler, RenderConnection, RenderSource, RenderTarget};
pub use renderability::validate_action_renderability;
pub use runtime::{GafDrawItem, GafFrameEvent, GafInstanceId, GafMaskState, GafRuntime};
