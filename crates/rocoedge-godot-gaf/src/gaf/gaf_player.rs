//! GAF 播放驱动节点。
//!
//! `Scripts/Presentation/Godot/GafModelPlayer.cs`（61 行）的 1:1 移植。这个节点自己不
//! 播放、也不画，它只做三件事：把播放控制器和渲染器接起来、把引擎的可见性与
//! 逐帧时间喂给控制器、把播放句柄摊平成 `#[func]` 给脚本侧看。
//!
//! # 为什么驱动和渲染器是两个节点
//!
//! C# 里 `GafModelPlayer` 是个 `Node2D`，`GafRenderer` 是它的**子节点**。这不是随手
//! 分的——gdext 的 `&mut` 绑定是按对象的，驱动在自己的 `_process` 里推进播放时持有
//! **自己**的绑定，此刻渲染器没被绑，帧回调才能安全地绑上去改精灵。合成一个节点就
//! 会在 `advance()` 里自己绑自己，直接 panic。这条结构是移植的硬约束，不是风格。
//!
//! # 隐藏即静音
//!
//! C# 用 `SetProcess(NeedsTick && IsVisibleInTree() || NeedsCancellationPump)` 把整个
//! `_Process` 关掉，而不是在 `_Process` 里判断。这样"看不见就不推进"是引擎层面的
//! 事实，不会有别的路径偷偷推进。这里照搬，包括那个取消泵的例外：有外部取消待处理时
//! 即使不可见也得留着 `_Process`，否则取消永远落不到属主循环上。
//!
//! 解码由宿主资源服务交付已准备的 bundle；播放器只绑定模型与引擎资源。
//!
//! 战斗 presenter 通过 `milestone_occurrences` 读取本次播放在绘制回执后确认的
//! 原始 GAF dispatch 事件；采样时的事件先缓存在播放器内，不提前通知画面。
//! C# 的公开 `FrameEvent` 转发和 `FreezeForInspection` 仍未迁入。

use std::{
    cell::RefCell,
    collections::{BTreeMap, BTreeSet},
    rc::Rc,
};

use godot::classes::{INode2D, Node2D, RefCounted, Texture2D};
use godot::prelude::*;

use rocoedge_gaf::{
    AnimationFrameStamp, AnimationOperation, AnimationOutcome, AnimationPlayMode,
    AnimationPlaybackResult, AnimationPlaybackState, AnimationRequest, AnimationToken, EventId,
    GafBinary, GafCompatibilityAdjustment, GafModel, GafPlaybackController, GafRenderFrame,
    RenderConnection, RenderSource, RenderTarget,
};

use crate::gaf::gaf_bundle::RocoEdgeGafBundle;
use crate::gaf::gaf_renderer::{GafRendererTarget, RocoEdgeGafRenderer};

mod composition_fixtures;

#[derive(GodotClass)]
#[class(base=RefCounted, no_init)]
pub struct RocoEdgeGafPlaybackFailure {
    #[base]
    base: Base<RefCounted>,
    token: AnimationToken,
    action: String,
    message: String,
}

/// Opaque preparation result. The host preserves errors and unknown cardinality.
#[derive(GodotClass)]
#[class(base=RefCounted, no_init)]
pub struct RocoEdgeGafMilestoneCount {
    #[base]
    pub(crate) base: Base<RefCounted>,
    pub(crate) value: Result<Option<u32>, String>,
}

#[derive(Default)]
struct PlaybackEvidence {
    presented: bool,
    milestones: BTreeMap<String, i64>,
    failure: Option<String>,
}

/// One selected operation's evidence. Rebinding the scene player cannot
/// replace this handle's completion, draw receipt or authored markers.
#[derive(GodotClass)]
#[class(base=RefCounted, no_init)]
pub struct RocoEdgeGafPlaybackReceipt {
    base: Base<RefCounted>,
    handle: AnimationOperation,
    evidence: Rc<RefCell<PlaybackEvidence>>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, GodotConvert, Var, Export)]
#[godot(via=i32)]
pub enum RocoEdgeGafReceiptOutcome {
    Pending,
    Completed,
    Cancelled,
    Failed,
}

#[godot_api]
impl RocoEdgeGafPlaybackReceipt {
    #[constant]
    const PENDING: i32 = RocoEdgeGafReceiptOutcome::Pending as i32;
    #[constant]
    const COMPLETED: i32 = RocoEdgeGafReceiptOutcome::Completed as i32;
    #[constant]
    const CANCELLED: i32 = RocoEdgeGafReceiptOutcome::Cancelled as i32;
    #[constant]
    const FAILED: i32 = RocoEdgeGafReceiptOutcome::Failed as i32;
    #[func]
    fn has_presented_frame(&self) -> bool {
        self.evidence.borrow().presented
            || self
                .handle
                .peek_result()
                .is_some_and(|result| result.final_frame().is_some())
    }

    #[func]
    fn is_settled(&self) -> bool {
        self.handle.peek_result().is_some()
    }

    #[func]
    fn outcome(&self) -> RocoEdgeGafReceiptOutcome {
        if self.evidence.borrow().failure.is_some() {
            return RocoEdgeGafReceiptOutcome::Failed;
        }
        match self.handle.peek_result().map(|result| result.outcome()) {
            None => RocoEdgeGafReceiptOutcome::Pending,
            Some(AnimationOutcome::Completed) => RocoEdgeGafReceiptOutcome::Completed,
            Some(AnimationOutcome::Cancelled) => RocoEdgeGafReceiptOutcome::Cancelled,
            Some(AnimationOutcome::Failed) => RocoEdgeGafReceiptOutcome::Failed,
        }
    }

    #[func]
    fn outcome_label(&self) -> GString {
        match self.outcome() {
            RocoEdgeGafReceiptOutcome::Pending => "Pending",
            RocoEdgeGafReceiptOutcome::Completed => "Completed",
            RocoEdgeGafReceiptOutcome::Cancelled => "Cancelled",
            RocoEdgeGafReceiptOutcome::Failed => "Failed",
        }
        .into()
    }

    #[func]
    fn milestone_occurrences(&self, marker: GString) -> i64 {
        self.evidence
            .borrow()
            .milestones
            .get(&marker.to_string())
            .copied()
            .unwrap_or(0)
    }
}

#[godot_api]
impl RocoEdgeGafPlaybackFailure {
    #[func]
    fn action(&self) -> GString {
        self.action.as_str().into()
    }
    #[func]
    fn message(&self) -> GString {
        self.message.as_str().into()
    }
}

/// GAF 播放驱动节点。
#[derive(GodotClass)]
#[class(base=Node2D)]
pub struct RocoEdgeGafPlayer {
    #[base]
    base: Base<Node2D>,
    state: GafPlayerState,
    retained_bundle: Option<Gd<RocoEdgeGafBundle>>,
    /// Compatibility repairs already reported while this player stayed alive.
    /// An info-level repair is reported once per asset and linkage instead of on every
    /// rebind; unavailable or deferred analyses still warn each time. A pooled player
    /// only ever binds one asset at a time, so the set stays bounded by the repairs of
    /// the assets it actually saw.
    reported_compatibility: BTreeSet<String>,
    #[var(get = get_hit_flash_strength, set = set_hit_flash_strength)]
    hit_flash_strength: f64,
    processing_enabled: Option<bool>,
}

enum GafPlayerState {
    Empty,
    Ready(ReadyGafPlayer),
}

struct ReadyGafPlayer {
    /// Must be dropped before the source and target it unsubscribes from.
    _rendering: RenderConnection<GafRenderFrame>,
    playback: Rc<GafPlaybackController>,
    renderer: Gd<RocoEdgeGafRenderer>,
    milestone_subscription: EventId,
    draw_receipt_subscription: EventId,
    draw_receipts: Rc<RefCell<Vec<AnimationFrameStamp>>>,
    milestones: Rc<RefCell<BTreeMap<AnimationToken, Rc<RefCell<PlaybackEvidence>>>>>,
    /// No operation exists before the first play request; this is genuine absence within Ready.
    operation: Option<TrackedOperation>,
    reported_failure: Option<AnimationToken>,
}

impl Drop for ReadyGafPlayer {
    fn drop(&mut self) {
        self.playback
            .off_milestone_reached(self.milestone_subscription);
        if self.renderer.is_instance_valid() {
            self.renderer
                .bind()
                .off_frame_drawn(self.draw_receipt_subscription);
        }
    }
}

struct TrackedOperation {
    action: String,
    handle: AnimationOperation,
    evidence: Rc<RefCell<PlaybackEvidence>>,
    settlement_reported: bool,
    after: AfterAction,
}

enum AfterAction {
    Hold,
    StartIdle,
    // Keep the finite receipt while the controller renders the idle loop.
    Idle { _handle: AnimationOperation },
    Failed,
}

impl RocoEdgeGafPlayer {
    fn textures_from_dictionary(
        textures: &VarDictionary,
    ) -> Result<BTreeMap<u32, Gd<Texture2D>>, &'static str> {
        let mut loaded = BTreeMap::new();
        for (key, value) in textures.iter_shared() {
            let Some(atlas) = key
                .try_to::<i64>()
                .ok()
                .and_then(|id| u32::try_from(id).ok())
            else {
                return Err("GAF atlas id must be a non-negative integer.");
            };
            let Ok(texture) = value.try_to::<Gd<Texture2D>>() else {
                return Err("GAF atlas texture is not a Texture2D.");
            };
            if loaded.insert(atlas, texture).is_some() {
                return Err("GAF atlas ids must be unique.");
            }
        }
        Ok(loaded)
    }

    fn initialize_model(
        &mut self,
        model: Rc<GafModel>,
        loaded: BTreeMap<u32, Gd<Texture2D>>,
        linkage: &str,
        identity: &str,
    ) -> bool {
        if !matches!(self.state, GafPlayerState::Empty) {
            godot_warn!("rocoedge: GAF player is already initialized.");
            return false;
        }
        let Some(node) = self.base().get_node_or_null("GafRenderer") else {
            godot_warn!("rocoedge: scene-authored GafRenderer is missing");
            return false;
        };
        let mut renderer = match node.try_cast::<RocoEdgeGafRenderer>() {
            Ok(renderer) => renderer,
            Err(node) => {
                godot_warn!(
                    "rocoedge: scene-authored GafRenderer has class {}; expected RocoEdgeGafRenderer",
                    node.get_class()
                );
                return false;
            }
        };
        let bound = renderer.bind_mut().initialize(Rc::clone(&model), loaded);
        if let Err(error) = bound {
            godot_warn!("rocoedge: GAF renderer rejected the asset: {error}");
            renderer.bind_mut().reset_asset();
            return false;
        }
        if self.hit_flash_strength > 0.0 {
            renderer
                .bind_mut()
                .set_hit_flash_strength(self.hit_flash_strength);
        }
        let playback = match GafPlaybackController::new(Rc::clone(&model), linkage) {
            Ok(playback) => Rc::new(playback),
            Err(error) => {
                godot_warn!("rocoedge: GAF playback rejected the linkage: {error}");
                renderer.bind_mut().reset_asset();
                return false;
            }
        };
        for adjustment in playback.compatibility_adjustments() {
            match adjustment {
                // A verified finite-selector repair is normal preparation, not a fault.
                // Report it once per asset instead of warning on every rebind.
                GafCompatibilityAdjustment::HoldFiniteSelector { action, frame } => {
                    let key = format!("{identity}|{linkage}|{action}|{frame}");
                    if self.reported_compatibility.insert(key) {
                        godot_print!(
                            "rocoedge: GAF compatibility repair asset={identity} linkage={linkage} action={action} frame={frame} (finite selector holds its verified frame)"
                        );
                    }
                }
                GafCompatibilityAdjustment::UnavailableAction { action, error } => godot_warn!(
                    "rocoedge: GAF compatibility asset={identity} linkage={linkage} action={action} unavailable: {error}"
                ),
                GafCompatibilityAdjustment::AnalysisDeferred { action, error } => godot_warn!(
                    "rocoedge: GAF compatibility asset={identity} linkage={linkage} action={action} analysis deferred: {error}"
                ),
            }
        }

        let milestones = Rc::new(RefCell::new(BTreeMap::<
            AnimationToken,
            Rc<RefCell<PlaybackEvidence>>,
        >::new()));
        let observed_milestones = Rc::clone(&milestones);
        let weak_playback = Rc::downgrade(&playback);
        let milestone_subscription = playback.on_milestone_reached(move |milestone| {
            if let Some(token) = weak_playback
                .upgrade()
                .and_then(|owner| owner.current_token())
            {
                if token.player == milestone.frame.player
                    && token.sequence == milestone.frame.playback
                {
                    observed_milestones
                        .borrow_mut()
                        .entry(token)
                        .or_default()
                        .borrow_mut()
                        .milestones
                        .insert(milestone.name.clone(), milestone.occurrence);
                }
            }
        });

        let callable = self.base().callable("on_draw_receipt");
        if !renderer.is_connected("draw_receipt", &callable) {
            renderer.connect("draw_receipt", &callable);
        }
        let draw_receipts = Rc::new(RefCell::new(Vec::new()));
        let received = Rc::clone(&draw_receipts);
        let draw_receipt_subscription = renderer.bind().on_frame_drawn(Rc::new(move |receipt| {
            received.borrow_mut().push(receipt.stamp);
        }));

        let source_port: Rc<dyn RenderSource<GafRenderFrame>> = playback.clone();
        let target_port: Rc<dyn RenderTarget<GafRenderFrame>> =
            Rc::new(GafRendererTarget::new(renderer.clone()));
        self.state = GafPlayerState::Ready(ReadyGafPlayer {
            _rendering: RenderConnection::new(source_port, target_port),
            playback,
            renderer,
            milestone_subscription,
            draw_receipt_subscription,
            draw_receipts,
            milestones,
            operation: None,
            reported_failure: None,
        });
        self.refresh_processing();
        true
    }

    fn can_initialize(&self) -> bool {
        matches!(self.state, GafPlayerState::Empty)
    }

    /// 拆掉连接与播放器。
    ///
    /// 顺序不能反：`RenderConnection` 的析构要去**源和渲染器上退订**，源已经没了
    /// 就只能退化成泄漏。C# 的 `_ExitTree` 也是先 `Dispose` 连接再 `Dispose` 播放器。
    fn teardown(&mut self) {
        self.retained_bundle = None;
        if let GafPlayerState::Ready(ready) = &self.state {
            ready.playback.stop();
        }
        self.publish_settlement();
        self.state = GafPlayerState::Empty;
    }

    /// 按当前状态与可见性决定要不要收 `_Process`。对应 C# 的 `RefreshProcessing`。
    fn refresh_processing(&mut self) {
        if let GafPlayerState::Ready(ready) = &self.state {
            let playback = Rc::clone(&ready.playback);
            playback.poll_cancellation();
        }
        self.publish_settlement();
        self.publish_failure();
        let needed = match &self.state {
            GafPlayerState::Ready(ready) => {
                (ready.playback.needs_tick() && self.base().is_visible_in_tree())
                    || ready.playback.needs_cancellation_pump()
            }
            GafPlayerState::Empty => false,
        };
        if self.processing_enabled != Some(needed) {
            self.processing_enabled = Some(needed);
            self.base_mut().set_process(needed);
        }
    }

    /// 起一次播放，记下句柄。
    ///
    /// 收尾必须重新问一次要不要跑 `_Process`：C# 是把 `RefreshProcessing` 订阅在
    /// `StateChanged` 上的，状态一变就重新评估。这里没订阅那个事件（处理器要摸回
    /// 节点自己，得成环），改成在**所有**能改状态的入口手动调一次——`begin`、
    /// `stop`、`process`、可见性变化。漏掉任何一处，表现都是"起了播但画面不动"。
    fn begin(&mut self, request: &AnimationRequest) -> bool {
        self.begin_with_after(request, AfterAction::Hold)
    }

    fn begin_with_after(&mut self, request: &AnimationRequest, after: AfterAction) -> bool {
        self.begin_operation(request, after, false)
    }

    fn begin_operation(
        &mut self,
        request: &AnimationRequest,
        after: AfterAction,
        cycle: bool,
    ) -> bool {
        let GafPlayerState::Ready(ready) = &self.state else {
            return false;
        };
        let playback = Rc::clone(&ready.playback);
        let result = if cycle {
            playback.start_cycle(&request.action)
        } else {
            playback.start(request, None)
        };
        let started = match result {
            Ok(operation) => {
                // `start` 已经结算了被替换的旧操作，先把旧身份报告出去，再换句柄。
                self.publish_settlement();
                if let GafPlayerState::Ready(ready) = &mut self.state {
                    // Rejection leaves the old operation and its receipts intact.
                    // Keep initial events sampled synchronously by the new start.
                    ready
                        .milestones
                        .borrow_mut()
                        .retain(|token, _| *token == operation.token());
                    let evidence = Rc::clone(
                        ready
                            .milestones
                            .borrow_mut()
                            .entry(operation.token())
                            .or_default(),
                    );
                    ready.operation = Some(TrackedOperation {
                        action: request.action.clone(),
                        handle: operation,
                        evidence,
                        settlement_reported: false,
                        after,
                    });
                }
                // 初始化取样/渲染可能同步失败；这种结算同样不应等下一次 `_process`。
                self.publish_settlement();
                true
            }
            Err(error) => {
                godot_warn!("rocoedge: GAF playback rejected: {error}");
                false
            }
        };
        self.refresh_processing();
        started
    }

    /// 把当前 operation 的终态恰好报告一次。
    fn publish_settlement(&mut self) {
        let GafPlayerState::Ready(ready) = &mut self.state else {
            return;
        };
        let playback = Rc::clone(&ready.playback);
        let settlement = ready.operation.as_mut().and_then(|tracked| {
            if tracked.settlement_reported {
                return None;
            }
            let result = tracked.handle.peek_result()?;
            tracked.settlement_reported = true;
            let mut outcome = outcome_name(result.outcome());
            if outcome == "Completed"
                && matches!(tracked.after, AfterAction::StartIdle)
                && playback.current_token() == Some(tracked.handle.token())
            {
                let request = AnimationRequest {
                    action: "IDLE".to_string(),
                    mode: AnimationPlayMode::Loop,
                    stop_at_milestone: None,
                };
                tracked.after = match playback.start(&request, None) {
                    Ok(handle) => AfterAction::Idle { _handle: handle },
                    Err(error) => {
                        outcome = "Failed";
                        let detail = format!("cannot return {} to IDLE: {error}", tracked.action);
                        tracked.evidence.borrow_mut().failure = Some(detail.clone());
                        godot_warn!("rocoedge: {detail}");
                        AfterAction::Failed
                    }
                };
            }
            Some((tracked.action.clone(), outcome))
        });
        if let Some((action, outcome)) = settlement {
            let action = GString::from(action.as_str());
            let outcome = GString::from(outcome);
            self.signals().playback_settled().emit(&action, &outcome);
        }
    }

    fn publish_failure(&mut self) {
        let GafPlayerState::Ready(ready) = &mut self.state else {
            return;
        };
        let Some(tracked) = &ready.operation else {
            return;
        };
        let handle = match &tracked.after {
            AfterAction::Idle { _handle } => _handle,
            _ => &tracked.handle,
        };
        let Some(result) = handle.peek_result() else {
            return;
        };
        let AnimationPlaybackResult::Failed { token, error } = result else {
            return;
        };
        if ready.reported_failure == Some(token) || ready.playback.current_token() != Some(token) {
            return;
        }
        ready.reported_failure = Some(token);
        let action = ready.playback.current_action();
        let message = error.message().to_string();
        let failure = Gd::from_init_fn(|base| RocoEdgeGafPlaybackFailure {
            base,
            token,
            action,
            message,
        });
        self.signals().playback_failed().emit(&failure);
    }

    fn initialize_fixture_source(
        &mut self,
        model_bytes: &[u8],
        textures: &VarDictionary,
        linkage: &str,
        sequence: &str,
        additive_sprites: &[u32],
    ) -> bool {
        if !self.can_initialize() {
            godot_warn!("rocoedge: GAF player is already initialized or loading.");
            return false;
        }
        let loaded = match Self::textures_from_dictionary(textures) {
            Ok(loaded) => loaded,
            Err(error) => {
                godot_warn!("rocoedge: {error}");
                return false;
            }
        };
        let model = match GafBinary::read(model_bytes) {
            Ok(model) => model,
            Err(error) => {
                godot_warn!("rocoedge: GAF binary rejected: {error}");
                return false;
            }
        };
        let model = if additive_sprites.is_empty() {
            model
        } else {
            let root = match model.by_name(linkage) {
                Ok(root) => root.id,
                Err(error) => {
                    godot_warn!("rocoedge: fixture linkage rejected: {error}");
                    return false;
                }
            };
            let placements: Vec<_> = additive_sprites
                .iter()
                .map(|object| rocoedge_gaf::GafSourceBlendPlacement {
                    timeline: root,
                    object: *object,
                    mode: rocoedge_gaf::GafSourceBlendMode::Add,
                    frames: None,
                })
                .collect();
            match model.with_source_blends(&placements) {
                Ok(model) => model,
                Err(error) => {
                    godot_warn!("rocoedge: fixture source blends rejected: {error}");
                    return false;
                }
            }
        };
        let model = if sequence.is_empty() {
            model
        } else {
            match model.with_full_timeline_sequence(linkage, sequence) {
                Ok(model) => model,
                Err(error) => {
                    godot_warn!("rocoedge: fixture sequence rejected: {error}");
                    return false;
                }
            }
        };
        self.initialize_model(Rc::new(model), loaded, linkage, "fixture")
    }

    /// 播放器；没初始化就是 `None`。
    fn controller(&self) -> Option<&Rc<GafPlaybackController>> {
        match &self.state {
            GafPlayerState::Ready(ready) => Some(&ready.playback),
            GafPlayerState::Empty => None,
        }
    }
}

#[godot_api]
impl RocoEdgeGafPlayer {
    #[func]
    fn get_hit_flash_strength(&self) -> f64 {
        self.hit_flash_strength
    }

    #[func]
    fn set_hit_flash_strength(&mut self, strength: f64) {
        if !strength.is_finite() {
            godot_warn!("rocoedge: rejected non-finite hit flash strength");
            return;
        }
        self.hit_flash_strength = strength.clamp(0.0, 1.0);
        if let GafPlayerState::Ready(ready) = &mut self.state {
            if ready.renderer.is_instance_valid() {
                ready
                    .renderer
                    .bind_mut()
                    .set_hit_flash_strength(self.hit_flash_strength);
            }
        }
    }
    /// 播放结算了。参数取的是结算当时的动作名与结算方式，
    /// 所以报告的是**那一次**播放，不是当前这一次。
    #[signal]
    fn playback_settled(action: GString, outcome: GString);

    /// Failures include the exact playback identity, including automatic IDLE.
    /// Consumers connect deferred and reject faults from replaced operations.
    #[signal]
    fn playback_failed(failure: Gd<RocoEdgeGafPlaybackFailure>);

    #[func]
    fn matches_failure(&self, failure: Gd<RocoEdgeGafPlaybackFailure>) -> bool {
        self.controller()
            .is_some_and(|playback| playback.current_token() == Some(failure.bind().token))
    }

    /// A drawn frame has delivered its milestone evidence. Consumers connect
    /// deferred so they can start the next action after this node's bind ends.
    #[signal]
    fn frame_confirmed();

    /// Release asset/playback state while keeping every scene-owned node alive.
    #[func]
    fn reset_asset(&mut self) {
        self.set_hit_flash_strength(0.0);
        let renderer = match &self.state {
            GafPlayerState::Ready(ready) if ready.renderer.is_instance_valid() => {
                Some(ready.renderer.clone())
            }
            _ => None,
        };
        self.teardown();
        if let Some(mut renderer) = renderer {
            let receipt = self.base().callable("on_draw_receipt");
            if renderer.is_instance_valid() {
                if renderer.is_connected("draw_receipt", &receipt) {
                    renderer.disconnect("draw_receipt", &receipt);
                }
                renderer.bind_mut().reset_asset();
            }
        }
        self.refresh_processing();
    }

    /// Import a small offline binary fixture. Production loads use prepared bundles
    /// from the host-owned resource service; this path never spawns a worker.
    #[func]
    fn initialize_binary_fixture(
        &mut self,
        model_bytes: PackedByteArray,
        textures: VarDictionary,
        linkage: GString,
        sequence: GString,
    ) -> bool {
        self.initialize_fixture_source(
            model_bytes.as_slice(),
            &textures,
            &linkage.to_string(),
            &sequence.to_string(),
            &[],
        )
    }

    #[constant]
    const SOURCE_BLEND_NORMAL: i32 = composition_fixtures::RocoEdgeGafFixtureBlend::Normal as i32;
    #[constant]
    const SOURCE_BLEND_ADD: i32 = composition_fixtures::RocoEdgeGafFixtureBlend::Add as i32;
    #[constant]
    const SOURCE_BLEND_LIGHTEN: i32 = composition_fixtures::RocoEdgeGafFixtureBlend::Lighten as i32;
    #[constant]
    const SOURCE_BLEND_HARD_LIGHT: i32 =
        composition_fixtures::RocoEdgeGafFixtureBlend::HardLight as i32;

    #[func]
    fn initialize_composition_fixture(
        &mut self,
        source: GString,
        textures: VarDictionary,
        linkage: GString,
        sequence: GString,
        blend: composition_fixtures::RocoEdgeGafFixtureBlend,
        objects: PackedInt32Array,
        source_ordered_filters: bool,
    ) -> bool {
        self.initialize_composition_source(
            source,
            textures,
            linkage,
            sequence,
            blend,
            objects,
            source_ordered_filters,
        )
    }

    /// Offline renderer regression with explicit, independently additive source sprites.
    #[cfg(debug_assertions)]
    #[func]
    fn initialize_additive_binary_fixture(
        &mut self,
        model_bytes: PackedByteArray,
        textures: VarDictionary,
        linkage: GString,
        sequence: GString,
        objects: PackedInt32Array,
    ) -> bool {
        let sprites = match objects
            .as_slice()
            .iter()
            .map(|id| u32::try_from(*id))
            .collect::<Result<Vec<_>, _>>()
        {
            Ok(sprites) => sprites,
            Err(error) => {
                godot_warn!("rocoedge: invalid additive fixture sprite: {error}");
                return false;
            }
        };
        self.initialize_fixture_source(
            model_bytes.as_slice(),
            &textures,
            &linkage.to_string(),
            &sequence.to_string(),
            &sprites,
        )
    }

    /// Bind a model already decoded while preparing the bundle. The caller handles
    /// the returned result after this method exits, avoiding reentrant signal callbacks.
    #[func]
    fn initialize_bundle(
        &mut self,
        bundle: Gd<RocoEdgeGafBundle>,
        linkage: GString,
        full_timeline_sequence: GString,
    ) -> bool {
        if !self.can_initialize() {
            return false;
        }
        let (model, loaded, model_path) = {
            let bundle = bundle.bind();
            let loaded = match bundle.textures_map_for_player() {
                Ok(textures) => textures,
                Err(error) => {
                    godot_warn!("rocoedge: {error}");
                    return false;
                }
            };
            (bundle.model(), loaded, bundle.model_path_text().to_string())
        };
        let requested_linkage = linkage.to_string();
        let linkage = resolve_noop_fallback_linkage(&model_path, &requested_linkage).to_owned();
        let sequence = full_timeline_sequence.to_string();
        let model = if sequence.is_empty() {
            model
        } else if matches!(model.has_sequence(&linkage, &sequence), Ok(true)) {
            // A prepared skill bundle already carries its synthetic full-range
            // action. Share that model instead of deep-cloning it again on the
            // engine thread for every player that binds the cached bundle.
            model
        } else {
            match model.with_full_timeline_sequence(&linkage, &sequence) {
                Ok(model) => Rc::new(model),
                Err(error) => {
                    godot_warn!("rocoedge: GAF preview sequence rejected: {error}");
                    return false;
                }
            }
        };
        let accepted = self.initialize_model(model, loaded, &linkage, &model_path);
        if accepted {
            self.retained_bundle = Some(bundle);
        }
        accepted
    }

    /// 单次播放一个动作。
    #[func]
    fn play_action(&mut self, action: GString) -> bool {
        self.begin(&AnimationRequest::once(action.to_string()))
    }

    /// Return to IDLE as soon as the finite action's final draw is acknowledged,
    /// preserving that action's completion and milestone receipts for its caller.
    #[func]
    fn play_action_then_idle(&mut self, action: GString) -> bool {
        let idle = AnimationRequest {
            action: "IDLE".to_string(),
            mode: AnimationPlayMode::Loop,
            stop_at_milestone: None,
        };
        if !self
            .controller()
            .is_some_and(|playback| playback.supports(&idle))
        {
            return false;
        }
        self.begin_with_after(
            &AnimationRequest::once(action.to_string()),
            AfterAction::StartIdle,
        )
    }

    /// 循环播放一个动作。
    #[func]
    fn play_loop(&mut self, action: GString) -> bool {
        self.begin(&AnimationRequest {
            action: action.to_string(),
            mode: AnimationPlayMode::Loop,
            stop_at_milestone: None,
        })
    }

    /// 播放到指定 GAF 里程碑，并在该帧真正绘制后结算。
    ///
    /// 此方法真的停止素材。起手的 MAGIC_START 只释放特效，调用方应让原素材继续，
    /// 并从绘制确认的里程碑报告该事件；不能在释放帧冻结起手或用定时器代替。
    #[func]
    fn play_until_milestone(&mut self, action: GString, milestone: GString) -> bool {
        self.begin(&AnimationRequest {
            action: action.to_string(),
            mode: AnimationPlayMode::Once,
            stop_at_milestone: Some(milestone.to_string()),
        })
    }

    /// Check an action without starting or replacing playback.
    #[func]
    fn supports_action(&self, action: GString) -> bool {
        self.controller().is_some_and(|playback| {
            playback.supports(&AnimationRequest {
                action: action.to_string(),
                mode: AnimationPlayMode::Loop,
                stop_at_milestone: None,
            })
        })
    }

    #[func]
    fn supports_cycle_action(&self, action: GString) -> bool {
        self.controller()
            .is_some_and(|playback| playback.supports_cycle(&action.to_string()))
    }

    #[func]
    fn play_cycle(&mut self, action: GString) -> bool {
        self.begin_operation(
            &AnimationRequest::once(action.to_string()),
            AfterAction::Hold,
            true,
        )
    }

    #[func]
    fn play_cycle_then_idle(&mut self, action: GString) -> bool {
        let idle = AnimationRequest {
            action: "IDLE".into(),
            mode: AnimationPlayMode::Loop,
            stop_at_milestone: None,
        };
        if !self
            .controller()
            .is_some_and(|playback| playback.supports(&idle))
        {
            return false;
        }
        self.begin_operation(
            &AnimationRequest::once(action.to_string()),
            AfterAction::StartIdle,
            true,
        )
    }

    /// Check that a single play can settle from an asset-derived rule.
    #[func]
    fn supports_finite_action(&self, action: GString) -> bool {
        self.controller()
            .is_some_and(|playback| playback.supports_finite(&action.to_string()))
    }

    /// Check an asset-declared milestone without starting or replacing playback.
    #[func]
    fn supports_milestone(&self, action: GString, milestone: GString) -> bool {
        self.controller().is_some_and(|playback| {
            playback.supports(&AnimationRequest {
                action: action.to_string(),
                mode: AnimationPlayMode::Once,
                stop_at_milestone: Some(milestone.to_string()),
            })
        })
    }

    #[func]
    fn authored_milestone_count(
        &self,
        action: GString,
        milestone: GString,
    ) -> Gd<RocoEdgeGafMilestoneCount> {
        let value = self
            .controller()
            .ok_or_else(|| "GAF asset is not initialized".to_owned())
            .and_then(|playback| {
                playback
                    .authored_milestone_count(&action.to_string(), &milestone.to_string())
                    .map_err(|error| error.to_string())
            });
        Gd::from_init_fn(|base| RocoEdgeGafMilestoneCount { base, value })
    }

    /// Number of times this event has appeared in the current playback after a draw receipt.
    #[func]
    fn milestone_occurrences(&self, milestone: GString) -> i64 {
        let GafPlayerState::Ready(ready) = &self.state else {
            return 0;
        };
        let Some(operation) = &ready.operation else {
            return 0;
        };
        ready
            .milestones
            .borrow()
            .get(&operation.handle.token())
            .and_then(|events| {
                events
                    .borrow()
                    .milestones
                    .get(&milestone.to_string())
                    .copied()
            })
            .unwrap_or(0)
    }

    /// Deferred frame signals only wake the caller. This query proves that the
    /// selected operation, rather than its predecessor, has actually drawn.
    #[func]
    fn has_presented_frame(&self) -> bool {
        let GafPlayerState::Ready(ready) = &self.state else {
            return false;
        };
        ready.operation.as_ref().is_some_and(|operation| {
            operation.evidence.borrow().presented
                || operation
                    .handle
                    .peek_result()
                    .is_some_and(|result| result.final_frame().is_some())
        })
    }

    #[func]
    fn playback_receipt(&self) -> Option<Gd<RocoEdgeGafPlaybackReceipt>> {
        let GafPlayerState::Ready(ready) = &self.state else {
            return None;
        };
        ready.operation.as_ref().map(|operation| {
            Gd::from_init_fn(|base| RocoEdgeGafPlaybackReceipt {
                base,
                handle: operation.handle.clone(),
                evidence: Rc::clone(&operation.evidence),
            })
        })
    }

    /// 停下来。画面保留，只停止推进。
    #[func]
    fn stop(&mut self) {
        if let GafPlayerState::Ready(ready) = &self.state {
            ready.playback.stop();
        }
        self.refresh_processing();
    }

    /// Cancel the old operation and retain only a verified physical drawing.
    /// The shared recovery endpoint owns the actor/asset identity check.
    #[func]
    fn hold_presented_frame(&mut self) -> bool {
        let retained = match &mut self.state {
            GafPlayerState::Ready(ready) => {
                let valid = if ready.renderer.is_instance_valid() {
                    match ready.renderer.bind_mut().restore_presented_drawing() {
                        Ok(valid) => valid,
                        Err(error) => {
                            godot_warn!("rocoedge: recovery pose is unavailable: {error}");
                            false
                        }
                    }
                } else {
                    false
                };
                ready.playback.player().stop(!valid);
                if let Some(operation) = &mut ready.operation {
                    operation.after = AfterAction::Hold;
                }
                valid
            }
            GafPlayerState::Empty => false,
        };
        self.refresh_processing();
        retained
    }

    /// 可见性变了。接 [`CanvasItem::visibility_changed`]，对应 C# 的同名订阅。
    ///
    /// [`CanvasItem::visibility_changed`]: godot::classes::CanvasItem
    #[func]
    fn refresh_processing_signal(&mut self) {
        self.refresh_processing();
    }

    /// 渲染器交了一次绘制回执。接渲染器的 `draw_receipt`。
    ///
    /// 参数是给信号签名配平的：`draw_receipt(revision)` 带一个参数，而被调方
    /// 少收参数 Godot 会直接报错——**错误信息是空的**，只留下
    /// `Error calling from signal ... to callable: <名字>: .`，很难倒推。所以这个
    /// 参数不是可选的，`visibility_changed` 那条走上面那个零参版本。
    #[func]
    fn on_draw_receipt(&mut self, _revision: i64) {
        let GafPlayerState::Ready(ready) = &mut self.state else {
            return;
        };
        let current = ready.playback.current_token();
        let receipts = std::mem::take(&mut *ready.draw_receipts.borrow_mut());
        let operation_drawn = ready.operation.as_ref().is_some_and(|operation| {
            let token = operation.handle.token();
            receipts
                .iter()
                .any(|stamp| stamp.player == token.player && stamp.playback == token.sequence)
        });
        if operation_drawn {
            if let Some(operation) = &ready.operation {
                operation.evidence.borrow_mut().presented = true;
            }
        }
        // The Godot signal only wakes the owner. Milestone evidence comes
        // from the renderer's typed receipt, including playback identity.
        let latest_drawn = receipts.iter().any(|stamp| {
            current.is_some_and(|token| {
                stamp.player == token.player
                    && stamp.playback == token.sequence
                    && stamp.revision == ready.playback.revision()
            })
        });
        if !latest_drawn && !operation_drawn {
            return;
        }
        self.refresh_processing();
        self.signals().frame_confirmed().emit();
    }

    /// 最近一次播放是否已经结算。
    ///
    /// 对应 C# 的 `operation.Completion.IsCompleted`：**换帧不等于结算**，有限动作
    /// 要等它最后一帧的绘制回执真的回来。
    #[func]
    fn is_settled(&self) -> bool {
        matches!(
            &self.state,
            GafPlayerState::Ready(ready)
                if ready.operation.as_ref().is_some_and(|operation| operation.handle.peek_result().is_some())
        )
    }

    /// 结算方式：`"Completed"` / `"Cancelled"` / `"Failed"`；还没结算就是空串。
    #[func]
    fn outcome(&self) -> GString {
        if let GafPlayerState::Ready(ready) = &self.state {
            if let Some(TrackedOperation {
                after: AfterAction::Failed,
                ..
            }) = &ready.operation
            {
                return GString::from("Failed");
            }
        }
        let result = match &self.state {
            GafPlayerState::Ready(ready) => ready
                .operation
                .as_ref()
                .and_then(|operation| operation.handle.peek_result()),
            GafPlayerState::Empty => None,
        };
        match result {
            Some(result) => GString::from(outcome_name(result.outcome())),
            None => GString::new(),
        }
    }

    /// 播放状态名。取值与 C# 的 `AnimationPlaybackState` 同名。
    #[func]
    fn state(&self) -> GString {
        match self.controller() {
            Some(playback) => GString::from(state_name(playback.state())),
            None => GString::from(state_name(AnimationPlaybackState::Stopped)),
        }
    }

    /// 当前动作名；没在播时是空串。
    #[func]
    fn current_action(&self) -> GString {
        match self.controller() {
            Some(playback) => GString::from(&playback.current_action()),
            None => GString::new(),
        }
    }

    /// 取样版本。等绘制回执时它不该动——可见性检查盯的就是这个。
    #[func]
    fn playback_revision(&self) -> i64 {
        self.controller().map_or(0, |playback| playback.revision())
    }

    /// 有限动作是否已经走到终点、正等最后一帧的回执。
    #[func]
    fn awaiting_terminal_draw(&self) -> bool {
        self.controller()
            .is_some_and(|playback| playback.awaiting_terminal_draw())
    }

    /// 渲染器池子里的精灵数。大于 0 才说明这一帧真的画出了东西。
    #[func]
    fn pooled_sprites(&self) -> i64 {
        match &self.state {
            GafPlayerState::Ready(ready) if ready.renderer.is_instance_valid() => {
                ready.renderer.bind().pooled_sprites()
            }
            _ => 0,
        }
    }

    #[func]
    fn trim_idle_surfaces(&mut self) {
        if let GafPlayerState::Ready(ready) = &mut self.state {
            if ready.renderer.is_instance_valid() {
                ready.renderer.bind_mut().trim_idle_surfaces();
            }
        } else if let Some(node) = self.base().get_node_or_null("GafRenderer") {
            if let Ok(mut renderer) = node.try_cast::<RocoEdgeGafRenderer>() {
                renderer.bind_mut().trim_idle_surfaces();
            }
        }
    }

    #[func]
    fn content_bounds(&self) -> Rect2 {
        match &self.state {
            GafPlayerState::Ready(ready) if ready.renderer.is_instance_valid() => {
                ready.renderer.bind().content_bounds()
            }
            _ => Rect2::default(),
        }
    }
}

#[godot_api]
impl INode2D for RocoEdgeGafPlayer {
    fn init(base: Base<Node2D>) -> Self {
        Self {
            base,
            state: GafPlayerState::Empty,
            retained_bundle: None,
            reported_compatibility: BTreeSet::new(),
            hit_flash_strength: 0.0,
            processing_enabled: None,
        }
    }

    fn ready(&mut self) {
        let callable = self.base().callable("refresh_processing_signal");
        self.base_mut().connect("visibility_changed", &callable);
        self.refresh_processing();
    }

    fn process(&mut self, delta: f64) {
        if let GafPlayerState::Ready(ready) = &self.state {
            let playback = Rc::clone(&ready.playback);
            if let Err(error) = playback.advance(delta) {
                // 控制器自己已经把这次失败记进 `Failed` 了，这里只是别让它无声无息。
                godot_warn!("rocoedge: GAF advance failed: {error}");
            }
        }
        self.refresh_processing();
    }

    fn exit_tree(&mut self) {
        let callable = self.base().callable("refresh_processing_signal");
        if self.base().is_connected("visibility_changed", &callable) {
            self.base_mut().disconnect("visibility_changed", &callable);
        }
        let receipt = self.base().callable("on_draw_receipt");
        if let GafPlayerState::Ready(ready) = &self.state {
            if ready.renderer.is_instance_valid()
                && ready.renderer.is_connected("draw_receipt", &receipt)
            {
                let mut renderer = ready.renderer.clone();
                renderer.disconnect("draw_receipt", &receipt);
            }
        }
        // 渲染器不在这里释放：它是子节点，随父节点一起走，和 C# 一样。
        self.teardown();
    }
}

/// 状态名，与 C# 的 `AnimationPlaybackState` 成员同名。
fn state_name(state: AnimationPlaybackState) -> &'static str {
    match state {
        AnimationPlaybackState::Stopped => "Stopped",
        AnimationPlaybackState::Playing => "Playing",
        AnimationPlaybackState::Paused => "Paused",
        AnimationPlaybackState::AwaitingDraw => "AwaitingDraw",
        AnimationPlaybackState::Completed => "Completed",
        AnimationPlaybackState::Failed => "Failed",
    }
}

/// 结算名，与 C# 的 `AnimationOutcome` 成员同名。
fn outcome_name(outcome: AnimationOutcome) -> &'static str {
    match outcome {
        AnimationOutcome::Completed => "Completed",
        AnimationOutcome::Cancelled => "Cancelled",
        AnimationOutcome::Failed => "Failed",
    }
}

/// Maps `buffEffects` `Effect_<id>` linkages onto the synthetic transparent
/// `"Effect"` root timeline when a battle fell back to the zero-network noop
/// effect bundle. Normal bundles keep their exact requested linkage.
pub(crate) const NOOP_SKILL_EFFECT_FALLBACK_PATH: &str = "gaf/skill/fallback0/fallback0.gaf.bin";

fn resolve_noop_fallback_linkage<'a>(model_path: &str, linkage: &'a str) -> &'a str {
    if model_path == NOOP_SKILL_EFFECT_FALLBACK_PATH
        && linkage.starts_with("Effect_")
    {
        "Effect"
    } else {
        linkage
    }
}

#[cfg(test)]
mod linkage_fallback_tests {
    use super::{resolve_noop_fallback_linkage, NOOP_SKILL_EFFECT_FALLBACK_PATH};

    #[test]
    fn noop_effect_fallback_maps_buff_effect_linkages_to_root_effect() {
        assert_eq!(
            resolve_noop_fallback_linkage(NOOP_SKILL_EFFECT_FALLBACK_PATH, "Effect_30012"),
            "Effect"
        );
        assert_eq!(
            resolve_noop_fallback_linkage(NOOP_SKILL_EFFECT_FALLBACK_PATH, "Effect"),
            "Effect"
        );
        assert_eq!(
            resolve_noop_fallback_linkage(
                "gaf/buff/buffEffects/buffEffects.gaf.bin",
                "Effect_30012"
            ),
            "Effect_30012"
        );
    }
}
