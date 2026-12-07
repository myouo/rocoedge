extends Node2D
class_name RocoEdgeCombatGafPresenter

func playback_snapshot() -> RocoEdgeCombatPlaybackSnapshot:
	return _snapshot

func feedback_idle() -> bool:
	return _feedback_ids.is_empty() and _scheduled_feedback.is_empty() and not _feedback_frame_pending

## Media adapter only. Shared Rust owns execution, projection and completion.
## Every player, timer and feedback node is owned by CombatGafPresenter.tscn.
signal presentation_finished(serial: int)
signal presentation_failed(serial: int, message: String)
signal presentation_recovered(serial: int, message: String)
signal display_state_changed(snapshot: RocoEdgeCombatPlaybackSnapshot)
signal actor_withdrawal_started(my_side: bool)
signal preload_started(serial: int, my_total: int, rival_total: int)
signal preload_progress(serial: int, side: String, completed: int, total: int)
signal preload_finished(serial: int)
signal source_contract_progress(progress: RocoEdgeCombatSourceProgress)
signal visual_failed(message: String)
signal media_progress

enum PlaybackRequestKind { OPEN, ADVANCE, RECOVER, DISMISS, CANCEL, RECOVERY_DRAWN }

class RecoveryFrame extends RefCounted:
	var generation: int
	var snapshot: RocoEdgeCombatPlaybackSnapshot
	var callback: Callable
	func _init(selected_generation: int, selected_snapshot: RocoEdgeCombatPlaybackSnapshot, receiver: Callable) -> void:
		generation = selected_generation
		snapshot = selected_snapshot
		callback = receiver.bind(self)

class PlaybackRequest:
	extends RefCounted
	var generation: int
	var kind: PlaybackRequestKind
	var feedback_id := -1

	func _init(next_generation: int, next_kind: PlaybackRequestKind, next_feedback_id := -1) -> void:
		generation = next_generation
		kind = next_kind
		feedback_id = next_feedback_id


class MediaReceipt:
	extends RefCounted

class ActiveResourceBinding extends RefCounted:
	var key: String
	var token: int

	func _init(resource_key: String, resource_token: int) -> void:
		key = resource_key
		token = resource_token

class SignalReceipt:
	extends MediaReceipt
	var value: RocoEdgeCombatPlaybackSignal

	func _init(next_value: RocoEdgeCombatPlaybackSignal) -> void:
		value = next_value

class ContactReceipt:
	extends MediaReceipt
	var cue_id: int
	var occurrence: int

	func _init(next_cue_id: int, next_occurrence: int) -> void:
		cue_id = next_cue_id
		occurrence = next_occurrence

class DrawnMarker:
	extends RefCounted
	var label: String
	var occurrences: int

	func _init(next_label: String, next_occurrences: int) -> void:
		label = next_label
		occurrences = next_occurrences

class SlotGroup:
	extends RefCounted
	var nodes: Array[Node2D]

	func _init(slot_nodes: Array[Node2D]) -> void:
		nodes = slot_nodes

## One stage slot group and the actor it copies its transform from. `side` is the actor side the
## group serves; effect groups anchor without owning a side and keep -1.
class SlotAnchor:
	extends RefCounted
	var group: String
	var anchor: Node2D
	var side: int

	func _init(slot_group: String, slot_anchor: Node2D, slot_side: int) -> void:
		group = slot_group
		anchor = slot_anchor
		side = slot_side

class MediaOperation:
	extends RefCounted
	enum Phase { PREPARED, PLAYING, PRESENTED, DRAINING, EXPIRED, FINISHED }
	var player: Node2D
	var media: RocoEdgeCombatGafMediaPort
	var receipt: RocoEdgeCombatGafMediaPort.PlaybackReceipt
	var declared_markers: Array[String] = []
	var cue_id := -1
	var generation := -1
	var action := ""
	var profile := -1
	var signals: Array[RocoEdgeCombatPlaybackSignal] = []
	var emitted: Dictionary[int, bool] = {}
	var deadline: Timer
	var phase := Phase.PREPARED
	var callback: Callable
	var contact_marker := ""
	var contacts_reported := 0
	# Diagnostic observations only; these clocks never advance playback.
	var selected_usec := Time.get_ticks_usec()
	var started_usec := -1
	var first_frame_usec := -1
	# Terminal draw evidence survives deferred replies and player-slot reuse.
	var completed_markers: Dictionary[int, DrawnMarker] = {}
	# Authored milestone binding for this media's route, asset and action, taken
	# from the checked-in census. See `_bind_milestones`.
	var milestones := RocoEdgeCombatMilestoneTable.MilestoneBinding.new("", "", "", "")

	func _init(
		operation_player: Node2D,
		operation_media: RocoEdgeCombatGafMediaPort,
		operation_cue_id: int,
		operation_action: String,
		operation_generation: int,
		operation_profile: int,
		operation_deadline: Timer,
		operation_markers: Array[String],
		operation_signals: Array[RocoEdgeCombatPlaybackSignal]
	) -> void:
		player = operation_player
		media = operation_media
		cue_id = operation_cue_id
		action = operation_action
		generation = operation_generation
		profile = operation_profile
		deadline = operation_deadline
		declared_markers = operation_markers
		signals = operation_signals

	func start() -> bool:
		if phase != Phase.PREPARED: return receipt != null
		receipt = media.playback_receipt()
		if receipt == null: return false
		started_usec = Time.get_ticks_usec()
		phase = Phase.PLAYING
		return true

	func acknowledge_frame() -> void:
		if phase == Phase.PLAYING:
			first_frame_usec = Time.get_ticks_usec()
			phase = Phase.PRESENTED

	func is_playing() -> bool:
		return phase == Phase.PLAYING or phase == Phase.PRESENTED

	func is_receiving() -> bool:
		return phase == Phase.PREPARED or is_playing() or phase == Phase.DRAINING

	func has_presented_frame() -> bool:
		return phase == Phase.PRESENTED

	func expire() -> void:
		if phase != Phase.FINISHED: phase = Phase.EXPIRED

	func is_expired() -> bool:
		return phase == Phase.EXPIRED

	func finish() -> bool:
		if phase == Phase.FINISHED: return false
		phase = Phase.FINISHED
		return true

## One diagnostic timing sample per cast/effect channel. Missing clocks stay
## explicit, so selection is never substituted for a real first-frame receipt.
class MediaTimingObservation:
	extends RefCounted
	var cue_id: int
	var action: String
	var profile: int
	var has_selection_to_start := false
	var selection_to_start_ms := 0.0
	var has_start_to_first_frame := false
	var start_to_first_frame_ms := 0.0
	var has_first_frame_to_receipt := false
	var first_frame_to_receipt_ms := 0.0

	func _init(operation: MediaOperation, now_usec: int) -> void:
		cue_id = operation.cue_id
		action = operation.action
		profile = operation.profile
		has_selection_to_start = operation.started_usec >= 0
		if has_selection_to_start:
			selection_to_start_ms = (operation.started_usec - operation.selected_usec) / 1000.0
		has_start_to_first_frame = operation.first_frame_usec >= 0 and operation.started_usec >= 0
		if has_start_to_first_frame:
			start_to_first_frame_ms = (operation.first_frame_usec - operation.started_usec) / 1000.0
		has_first_frame_to_receipt = operation.first_frame_usec >= 0
		if has_first_frame_to_receipt:
			first_frame_to_receipt_ms = (now_usec - operation.first_frame_usec) / 1000.0

	func diagnostic_details() -> Dictionary[String, Variant]:
		return {
			"cueId": cue_id,
			"action": action,
			"profile": profile,
			"selectionToStartMs": selection_to_start_ms if has_selection_to_start else null,
			"startToFirstFrameMs": start_to_first_frame_ms if has_start_to_first_frame else null,
			"firstFrameToReceiptMs": first_frame_to_receipt_ms if has_first_frame_to_receipt else null,
		}

	func summary() -> String:
		return "action=%s cueId=%d profile=%d selectionToStartMs=%s startToFirstFrameMs=%s firstFrameToReceiptMs=%s" % [
			action, cue_id, profile,
			("%.3f" % selection_to_start_ms) if has_selection_to_start else "missing",
			("%.3f" % start_to_first_frame_ms) if has_start_to_first_frame else "missing",
			("%.3f" % first_frame_to_receipt_ms) if has_first_frame_to_receipt else "missing",
		]

class RetiredActorAsset extends RefCounted:
	var asset_id: int

	func _init(retired_asset_id: int) -> void:
		asset_id = retired_asset_id

class MediaLoadResult:
	extends RefCounted
	var player: Node2D
	var error: String
	var released_resource_key: String
	var retired_actor_asset: RetiredActorAsset

	func _init(
		next_player: Node2D,
		next_error: String,
		next_released_resource_key: String = "",
		next_retired_actor_asset: RetiredActorAsset = null
	) -> void:
		player = next_player
		error = next_error
		released_resource_key = next_released_resource_key
		retired_actor_asset = next_retired_actor_asset

	func is_ok() -> bool:
		return player != null and error.is_empty()

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _generation := 0
var _active_serial := -1
var _completed_serial := -1
var _session_id := -1
var _revision := -1
var _snapshot: RocoEdgeCombatPlaybackSnapshot
var _requests: Dictionary[int, PlaybackRequest] = {}
var _queued_receipts: Array[MediaReceipt] = []
var _advance_in_flight := false
var _flash_tokens := [-1, -1]
var _flash_actors := ["", ""]
var _feedback_signals: Dictionary[int, RocoEdgeCombatPlaybackSignal] = {}
var _actors: Dictionary[String, Node2D] = {}
var _actor_assets: Dictionary[String, int] = {}
var _effects: Dictionary[String, Node2D] = {}
var _active_resource_bindings: Dictionary[int, ActiveResourceBinding] = {}
# Latest observations, one per cast/effect channel. Retained only for opt-in
# diagnostics, so a cold-load detail burst cannot hide all timings.
var _last_cast_timing: MediaTimingObservation = null
var _last_effect_timing: MediaTimingObservation = null
var _actor_groups: Dictionary[int, Node2D] = {}
var _actor_base_z: Dictionary[int, int] = {}
var _actor_slots: Dictionary[int, SlotGroup] = {}
var _effect_slots: Dictionary[int, SlotGroup] = {}
var _media_ports: Dictionary[Node2D, RocoEdgeCombatGafMediaPort] = {}
var _fixture_media := false
var _operations: Array[MediaOperation] = []
## The authored milestone census, keyed by `route:assetId:action`. The generated
## table exposes a factory rather than a `static var` (process-lifetime state),
## so the presenter builds its copy once and keeps it for this view's lifetime.
var _milestones: Dictionary[String, RocoEdgeCombatMilestoneTable.MilestoneBinding] = {}
# Requested tokens can precede resource completion. Only bound tokens prove
# that retaining a lane across source segments may skip its media selection.
var _bound_tokens := [-1, -1]
var _tokens := [-1, -1]
var _owner: RocoEdgeCombatBattleOwner
var _cancelling := false
var _cancelled_serial := -1
var _pending_presentation: RocoEdgeCombatPresentation
var _pending_owner: RocoEdgeCombatBattleOwner
var _admission_presentation: RocoEdgeCombatPresentation
var _open_in_flight := false
var _capacity_wake := false
var _continuation_candidate := false
var _pending_dismissals: Dictionary[int, bool] = {}
var _effect_token := -1
var _source_hold_cue := -1
var _feedback_ids: Dictionary[int, RocoEdgeCombatNumberFeedback] = {}
# A completed overlay can still be present in an earlier asynchronous reply.
# Its media identity stays consumed until this playback session is released.
var _consumed_feedback_ids: Dictionary[int, bool] = {}
const FEEDBACK_SCENE: PackedScene = preload("res://Scenes/OfficialBattleFeedback.tscn")
const FEEDBACK_POOL_CAPACITY := 64
var _feedback_pool: RocoEdgeScenePool
var _scheduled_feedback: Array[ScheduledFeedback] = []
var _feedback_frame_pending := false
var _actor_totals := [0, 0]
var _actor_completed := [0, 0]
var _diagnostics := RocoEdgeCombatDiagnostics.new()
var _failed := false
var _failed_serial := -1
var _failure_message := ""
var _recovery_frame: RecoveryFrame
var _opening_prepared := false
var _opening_preparation_error := ""
# Actor keys whose opening APPEAR is served by the official D9999 bundle
# because their exact bundle loaded but lacks a usable APPEAR/IDLE contract.
var _opening_placeholder_keys: Dictionary[String, bool] = {}
@onready var _resources: RocoEdgeCombatGafResources = $Resources
@onready var _signal_flush: Timer = $PlaybackSignals
@onready var _source_hold_timer: Timer = $SourceHold
@onready var _feedback_wait: Timer = $FeedbackAdmission
@onready var _recovery_deadline: Timer = $RecoveryDrawDeadline

func _node2d_children(parent: Node) -> Array[Node2D]:
	var children: Array[Node2D] = []
	for child: Node in parent.get_children():
		if child is Node2D: children.append(child)
	return children


func _ready() -> void:
	for side: int in [RocoEdgeCombatPresentationSide.MY, RocoEdgeCombatPresentationSide.RIVAL]:
		var suffix := "My" if side == RocoEdgeCombatPresentationSide.MY else "Rival"
		var actor_group := get_node("Actors" + suffix) as Node2D
		_actor_groups[side] = actor_group
		_actor_base_z[side] = actor_group.z_index
		var actor_slots := SlotGroup.new(_node2d_children(actor_group))
		_actor_slots[side] = actor_slots
		var effect_slots := SlotGroup.new(_node2d_children(get_node("Effects" + suffix)))
		_effect_slots[side] = effect_slots
		for player: Node2D in actor_slots.nodes + effect_slots.nodes:
			var scene_player := player as Node2D
			if scene_player == null: continue
			var port := RocoEdgeCombatGafMediaPort.new()
			if not port.bind(scene_player, _fixture_media):
				push_error("场景媒体槽位不是 RocoEdgeGafPlayer")
				continue
			_media_ports[scene_player] = port
			port.connect_receipts(_on_frame.bind(scene_player), _on_settled.bind(scene_player), _on_player_failed.bind(scene_player))
	_feedback_pool = RocoEdgeScenePool.new(
		FEEDBACK_SCENE,
		$FeedbackSlots/Origin,
		FEEDBACK_POOL_CAPACITY,
		_on_feedback_slot_created,
		_on_feedback_slot_reset,
	)
	_signal_flush.timeout.connect(_flush_signals)
	_resources.source_contract_progress.connect(_on_source_contract_progress)
	_source_hold_timer.timeout.connect(_on_source_hold_complete)
	_feedback_wait.timeout.connect(_on_feedback_wait)
	_recovery_deadline.timeout.connect(_on_recovery_draw_timeout)

func _on_source_contract_progress(progress: RocoEdgeCombatSourceProgress) -> void:
	# The resource owner already correlated this snapshot to the active
	# contract request. This adapter only forwards it; it never invents a phase.
	source_contract_progress.emit(progress)

func _on_feedback_slot_created(node: Node) -> void:
	var feedback := node as RocoEdgeCombatNumberFeedback
	if feedback == null: return
	feedback.name = "Feedback%d" % _feedback_pool.total_count()
	feedback.completed.connect(_on_feedback_completed.bind(feedback))
	feedback.readable.connect(_on_feedback_readable.bind(feedback))
	feedback.presented.connect(_on_feedback_presented.bind(feedback))

func _on_feedback_slot_reset(node: Node) -> void:
	var feedback := node as RocoEdgeCombatNumberFeedback
	if feedback != null: feedback.cancel()

func enable_fixture_media() -> void:
	# Fixture scene substitutes its authored player scripts before _ready.
	_fixture_media = true

func _media(player: Node2D) -> RocoEdgeCombatGafMediaPort:
	return _media_ports.get(player)

func bind(host: Variant) -> void:
	if _host != host:
		# A new binding starts from the already-cleared unbound state. Retire
		# the outgoing owner once, rather than clearing every slot again.
		if _host != null: reset()
		_binding.disconnect_all()
	_host = host
	_diagnostics.bind(host, "media")
	_resources.bind(host)
	if host != null:
		_binding.connect_to(host, &"combat_playback_admission", _on_playback_admission.bind(host), CONNECT_DEFERRED)
		_binding.connect_to(host, &"combat_playback_capacity_available", _on_playback_capacity_available)
		_binding.connect_to(host, &"combat_playback_ready", _on_playback_ready.bind(host), CONNECT_DEFERRED)
		_binding.connect_to(host, &"combat_playback_failed", _on_playback_failed.bind(host), CONNECT_DEFERRED)

func _exit_tree() -> void:
	reset()
	if _feedback_pool != null:
		_feedback_pool.dispose()
	_binding.disconnect_all()

func configure_stage(own_actor: Node2D, rival_actor: Node2D, own_effect: Node2D, rival_effect: Node2D) -> void:
	var anchors: Array[SlotAnchor] = [
		SlotAnchor.new("ActorsMy", own_actor, RocoEdgeCombatPresentationSide.MY),
		SlotAnchor.new("ActorsRival", rival_actor, RocoEdgeCombatPresentationSide.RIVAL),
		SlotAnchor.new("EffectsMy", own_effect, -1),
		SlotAnchor.new("EffectsRival", rival_effect, -1),
	]
	for entry: SlotAnchor in anchors:
		var slots := get_node(entry.group) as Node2D
		slots.global_transform = entry.anchor.get_global_transform()
		var anchor_z: int = int(entry.anchor.z_index) + int((entry.anchor.get_parent() as CanvasItem).z_index)
		slots.z_index = anchor_z
		if entry.side >= 0:
			_actor_groups[entry.side] = slots
			_actor_base_z[entry.side] = anchor_z
	# Actor groups usually start at -20, while effect groups keep the separate
	# authored -10 layer. Rebind the current shared order after copying anchors.
	if _snapshot != null:
		_apply_actor_display_order(_snapshot.lanes().actor_order())
	else:
		_restore_actor_group_z()

func display_serial() -> int:
	return _active_serial

func opening_resources_ready() -> bool:
	return _opening_prepared

func opening_preparation_resolved() -> bool:
	# A settled media failure admits the server handshake, with hidden bodies.
	# It still needs a shared failed endpoint and actual recovery draw later.
	return _opening_prepared or not _opening_preparation_error.is_empty()

# This text is an external diagnostic record, never an in-process game contract.
func log_diagnostic(event: String, details: Dictionary[String, Variant] = {}, level: int = RocoEdgeCombatDiagnostics.Level.DEBUG) -> void:
	if not _diagnostics.enabled(level): return
	_diagnostics.write(level, event, "generation=%d serial=%d session=%d revision=%d pendingRequests=%d operations=%d queuedReceipts=%d details=%s" % [_generation, _active_serial, _session_id, _revision, _requests.size(), _operations.size(), _queued_receipts.size(), details])

func bundle_cache_stats() -> Vector3i:
	return _resources.stats()

func forecast_resources(presentation: RocoEdgeCombatPresentation) -> void:
	if presentation == null: return
	# Replay can start optional resource preparation before its authored round
	# handoff. This is idempotent resource-owner work and opens no playback lease.
	_forecast_plan_resources(presentation)

## Prewarm the resources of a locally submitted action before its result names
## the actual plan. An already-admitted presentation owns a concrete forecast;
## never replace it with this prediction.
func warm_submitted_action(resources: RocoEdgeCombatSubmittedActionResources) -> void:
	if resources == null or _admission_presentation != null: return
	var preparation := resources.resources()
	if preparation == null or preparation.resources().is_empty(): return
	var forecast := resources.forecast()
	_resources.commit_plan_pet_preparation(forecast)
	_resources.forecast_ordered_plan(forecast, true)

func prepare_opening(
	actors: RocoEdgeCombatOpeningActors,
	shared_resources: RocoEdgeCombatSharedResourcePreparation = null,
	source_lookahead: RocoEdgeCombatSourcePreparation = null,
	roster_sources: RocoEdgeCombatRosterSources = null
) -> String:
	reset()
	# Verified content stays battle-valid; start the lease before any source
	# request can make a freshness decision.
	_resources.begin_battle_lease()
	# Start the compressed-source CDN requests with the opening preparation.
	# Required battle readiness waits for this source contract below.
	var effective_sources: RocoEdgeCombatRosterSources = roster_sources
	if effective_sources == null and source_lookahead != null and not source_lookahead.assets().is_empty():
		effective_sources = RocoEdgeCombatRosterSources.from_lookahead(source_lookahead)
	if effective_sources != null and effective_sources.source_asset_count() > 0:
		_resources.warm_roster_sources(effective_sources)
	var generation := _generation
	var error := await _prepare_opening_resources(actors, shared_resources, generation)
	if generation != _generation: return "开场资源准备已取消"
	if error.is_empty():
		# The whole possible roster/skill-effect source set is a readiness
		# contract. A failure here must keep the loading view rather than start
		# a battle that could later lose a model to the network.
		error = await _resources.await_source_contract()
		if generation != _generation: return "开场资源准备已取消"
	if not error.is_empty():
		_opening_preparation_error = error
		_resources.finish_opening_preparation()
		_hide_actor_side(RocoEdgeCombatPresentationSide.MY)
		_hide_actor_side(RocoEdgeCombatPresentationSide.RIVAL)
		log_diagnostic("opening_media_fallback_selected", {"message": error}, RocoEdgeCombatDiagnostics.Level.WARN)
	return error

func _prepare_opening_resources(
	actors: RocoEdgeCombatOpeningActors,
	shared_resources: RocoEdgeCombatSharedResourcePreparation,
	generation: int
) -> String:
	log_diagnostic("opening_prepare_started", {"myAssetId": actors.my().asset_spirit_id(), "rivalAssetId": actors.rival().asset_spirit_id()})
	_actor_totals = [1, 1]
	_actor_completed = [0, 0]
	preload_started.emit(-1, 1, 1)
	_resources.begin_opening_preparation([actors.my().asset_spirit_id(), actors.rival().asset_spirit_id()], shared_resources)
	# The source battle loader prepares its catalog-owned common ball before
	# signalling frontend readiness. It remains separate from event execution.
	var common_ball: RocoEdgeCombatOptionalNumber = shared_resources.common_ball_effect_asset_id() if shared_resources != null else null
	if common_ball != null:
		var common_key := _resources.ball_bundle_key(common_ball.value())
		if common_key.is_empty(): return "开场通用球资源标识无效"
		var common_bundle: Variant = await _resources.bundle(common_key) # dynamic: resource owner returns a bundle or typed failure text.
		if generation != _generation: return "开场资源准备已取消"
		if common_bundle is String: return common_bundle
		var common_error := await _resources.textures(common_bundle)
		if generation != _generation: return "开场资源准备已取消"
		if not common_error.is_empty(): return common_error
	# Shared reactions are an opening prerequisite, before actor progress reaches
	# completion. Required loading joins any optional request for this same key.
	var shared_bundle: Variant = await _resources.bundle(RocoEdgeCombatGafResources.SHARED_EFFECTS_PATH)
	if generation != _generation: return "开场资源准备已取消"
	if shared_bundle is String: return shared_bundle
	var shared_error := await _resources.textures(shared_bundle)
	if generation != _generation: return "开场资源准备已取消"
	if not shared_error.is_empty(): return shared_error
	for opening: RocoEdgeCombatOpeningActor in [actors.my(), actors.rival()]:
		var requested_asset_id := opening.asset_spirit_id()
		var load: MediaLoadResult = await _ensure_actor(opening.actor(), requested_asset_id, generation, "APPEAR", RocoEdgeGafBundle.PET_COMBAT)
		if generation != _generation: return "开场资源准备已取消"
		if not load.is_ok():
			if requested_asset_id == 9999:
				log_diagnostic("opening_prepare_failed", {"assetId": requested_asset_id, "message": load.error}, RocoEdgeCombatDiagnostics.Level.WARN)
				return load.error
			log_diagnostic("opening_placeholder_selected", {"assetId": requested_asset_id, "reason": load.error}, RocoEdgeCombatDiagnostics.Level.WARN)
			var placeholder: MediaLoadResult = await _ensure_actor(opening.actor(), 9999, generation, "APPEAR", RocoEdgeGafBundle.PET_COMBAT)
			if generation != _generation: return "开场资源准备已取消"
			if not placeholder.is_ok():
				var error := "开场模型 %d 加载失败且内置占位模型 9999 不可用：%s" % [requested_asset_id, placeholder.error]
				log_diagnostic("opening_prepare_failed", {"assetId": requested_asset_id, "message": error}, RocoEdgeCombatDiagnostics.Level.WARN)
				return error
			if not _opening_action_contract_ok(_media(placeholder.player)):
				var error := "开场模型 %d 与占位模型 9999 均不支持 APPEAR 或 IDLE 动作" % requested_asset_id
				log_diagnostic("opening_prepare_failed", {"assetId": requested_asset_id, "message": error}, RocoEdgeCombatDiagnostics.Level.WARN)
				return error
			_opening_placeholder_keys[_actor_key(opening.actor())] = true
			load = placeholder
		elif not _opening_action_contract_ok(_media(load.player)):
			# The exact bundle is usable for combat but cannot play the authored
			# opening. Use the official placeholder for APPEAR/IDLE and rebind the
			# real bundle when a later action names it.
			if requested_asset_id == 9999:
				var error := "开场模型 %d 不支持 APPEAR 或 IDLE 动作" % requested_asset_id
				log_diagnostic("opening_prepare_failed", {"assetId": requested_asset_id, "message": error}, RocoEdgeCombatDiagnostics.Level.WARN)
				return error
			log_diagnostic("opening_placeholder_selected", {"assetId": requested_asset_id}, RocoEdgeCombatDiagnostics.Level.WARN)
			var placeholder: MediaLoadResult = await _ensure_actor(opening.actor(), 9999, generation, "APPEAR", RocoEdgeGafBundle.PET_COMBAT)
			if generation != _generation: return "开场资源准备已取消"
			if not placeholder.is_ok():
				var error := "开场模型 %d 与占位模型 9999 均不可用：%s" % [requested_asset_id, placeholder.error]
				log_diagnostic("opening_prepare_failed", {"assetId": requested_asset_id, "message": error}, RocoEdgeCombatDiagnostics.Level.WARN)
				return error
			if not _opening_action_contract_ok(_media(placeholder.player)):
				var error := "开场模型 %d 与占位模型 9999 均不支持 APPEAR 或 IDLE 动作" % requested_asset_id
				log_diagnostic("opening_prepare_failed", {"assetId": requested_asset_id, "message": error}, RocoEdgeCombatDiagnostics.Level.WARN)
				return error
			_opening_placeholder_keys[_actor_key(opening.actor())] = true
			load = placeholder
		var player := load.player
		# Loading prepares the authored player's resources, never its visible life.
		player.hide()
	_resources.finish_opening_preparation()
	_opening_prepared = true
	log_diagnostic("opening_prepare_completed", {"actorCount": _actors.size()})
	return ""

func present(presentation: RocoEdgeCombatPresentation, owner: RocoEdgeCombatBattleOwner = null) -> bool:
	if presentation == null or _host == null: return false
	if _cancelling:
		# A decision may settle again while cancellation is in flight. The
		# authority frontier retires its predecessor; retain only the latest plan.
		_pending_presentation = presentation
		_pending_owner = owner
		return true
	var serial := presentation.serial()
	if serial == _failed_serial:
		call_deferred("_repeat_failed", serial, _generation)
		return true
	if serial == _completed_serial:
		call_deferred("_repeat_completed", serial, _generation)
		return true
	if serial == _active_serial: return true
	var previous_snapshot := _snapshot
	var continuation := previous_snapshot != null and previous_snapshot.status().kind() in [RocoEdgeCombatPlaybackStatus.COMPLETE, RocoEdgeCombatPlaybackStatus.CANCELLED] and previous_snapshot.overlays().number_style().kind() == RocoEdgeCombatPlaybackNumberStyle.ORIGINAL_FLASH and presentation.trigger().kind() != RocoEdgeCombatPresentationTrigger.BATTLE_OPENING
	_release_execution(false, continuation)
	_owner = owner
	_continuation_candidate = continuation
	if continuation: _tokens = _bound_tokens.duplicate()
	# Retain ownership until the backend transfers this lease to the new one.
	_session_id = previous_snapshot.session_id() if previous_snapshot != null else -1
	_snapshot = previous_snapshot
	_active_serial = serial
	_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.MEDIA, "%d:opening" % serial, RocoEdgeCombatDiagnostics.Level.INFO, "presentation_started", "generation=%d serial=%d previousSession=%d trigger=%d" % [_generation, serial, _session_id, presentation.trigger().kind()])
	_failed = false
	if presentation.trigger().kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING:
		if not opening_preparation_resolved():
			_clear_players()
			_resources.reset()
	else:
		_opening_preparation_error = ""
	_forecast_plan_resources(presentation)
	_release_inactive_resource_bindings(presentation.initial_state().stage())
	# Loading requires shared reactions and both full opening actors. Optional
	# forecasts never add a whole-plan presentation prerequisite.
	_actor_totals = [1, 1] if presentation.trigger().kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING and not opening_preparation_resolved() else [0, 0]
	_actor_completed = [0, 0]
	preload_started.emit(serial, _actor_totals[0], _actor_totals[1])
	if presentation.trigger().kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING and opening_preparation_resolved():
		preload_finished.emit(serial)
	_admission_presentation = presentation
	return _request_open()

func _forecast_plan_resources(presentation: RocoEdgeCombatPresentation) -> void:
	var forecast := RocoEdgeCombatResourceForecast.for_presentation(presentation)
	# Join the next selected actor before optional dispatch can complete/refuse.
	# Its pending delivery is owned by this concrete plan, independently of the
	# later SWITCH_IN cue; forecasts still never form a playback barrier.
	if presentation.trigger().kind() != RocoEdgeCombatPresentationTrigger.BATTLE_OPENING:
		_resources.commit_plan_pet_preparation(forecast)
	_resources.forecast_ordered_plan(
		forecast,
		presentation.trigger().kind() != RocoEdgeCombatPresentationTrigger.BATTLE_OPENING
	)


func warm_roster_sources(roster: RocoEdgeCombatRosterSources) -> void:
	_resources.warm_roster_sources(roster)

## Replay-only required gate: first uses up to `through_position` must be fully
## decoded and uploaded before authored playback continues.
func prepare_replay_cue(
	manifest: RocoEdgeReplayResourceManifest,
	position: int
) -> String:
	return await _resources.prepare_replay_cue(manifest, position)

## Replay-only optional lookahead; the timeline is deterministic, so this never
## guesses future live actions.
func warm_replay_lookahead(
	manifest: RocoEdgeReplayResourceManifest,
	after_position: int,
	through_position: int
) -> void:
	_resources.enqueue_replay_lookahead(manifest, after_position, through_position)

## Keep optional lookahead uploads out of the authored ROUND transition; the
## required current-cue gate remains independent and resumes after the caption.
func set_replay_warm_paused(paused: bool) -> void:
	_resources.set_replay_warm_paused(paused)

func _request_open() -> bool:
	if _admission_presentation == null or _open_in_flight: return true
	_open_in_flight = true
	_capacity_wake = false
	var ticket: RocoEdgeRequestTicket = _host.combat_playback_open(_admission_presentation, _snapshot, _owner, true, true, true, true, true)
	if ticket == null:
		_open_in_flight = false
		_fail("宿主拒绝建立共享播放会话")
		return false
	_track_request(ticket, PlaybackRequestKind.OPEN)
	return true

func _track_request(ticket: RocoEdgeRequestTicket, kind: PlaybackRequestKind, feedback_id := -1) -> void:
	_requests[ticket.request_id()] = PlaybackRequest.new(_generation, kind, feedback_id)

func _repeat_completed(serial: int, generation: int) -> void:
	if generation == _generation and serial == _completed_serial: presentation_finished.emit(serial)

func _repeat_failed(serial: int, generation: int) -> void:
	if generation != _generation or serial != _failed_serial: return
	if _snapshot != null and _snapshot.status().kind() == RocoEdgeCombatPlaybackStatus.RECOVERED:
		presentation_recovered.emit(serial, _failure_message)
	elif _recovery_frame == null:
		for request: PlaybackRequest in _requests.values():
			if request.kind in [PlaybackRequestKind.RECOVER, PlaybackRequestKind.RECOVERY_DRAWN]: return
		presentation_failed.emit(serial, _failure_message)

func _retire_cues() -> void:
	_cancel_recovery_frame()
	if _admission_presentation != null:
		_resources.retire_plan_pet_preparation(RocoEdgeCombatResourceForecast.for_presentation(_admission_presentation))
	_generation += 1
	_last_cast_timing = null
	_last_effect_timing = null
	_signal_flush.stop()
	_source_hold_timer.stop()
	_source_hold_cue = -1
	_requests.clear()
	_queued_receipts.clear()
	_advance_in_flight = false
	_feedback_signals.clear()
	for player: Node2D in _actors.values() + _effects.values():
		(player.get_node("HitFlash") as AnimationPlayer).stop()
		(player.get_node("HitFlash") as AnimationPlayer).play("RESET")
	for operation: MediaOperation in _operations.duplicate(): _finish_operation(operation)
	_operations.clear()
	for player: Node2D in _effects.values(): _media(player).stop(); player.hide()
	_effect_token = -1
	media_progress.emit()

func _clear_feedback() -> void:
	_cancel_feedback_frame()
	_feedback_wait.stop()
	_scheduled_feedback.clear()
	if _feedback_pool != null: _feedback_pool.release_all()
	_feedback_ids.clear()
	_consumed_feedback_ids.clear()
	_pending_dismissals.clear()

func _release_execution(close := true, retain_feedback := false) -> void:
	_retire_cues()
	if not retain_feedback:
		_clear_feedback()
		for player: Node2D in _actors.values() + _effects.values():
			(player.get_node("HitFlash") as AnimationPlayer).stop()
			(player.get_node("HitFlash") as AnimationPlayer).play("RESET")
	if close and is_instance_valid(_host): _host.combat_playback_retire_view()
	_session_id = -1
	_revision = -1
	_snapshot = null
	_tokens = [-1, -1]
	_open_in_flight = false
	_admission_presentation = null
	_continuation_candidate = false
	_cancelling = false
	_pending_presentation = null
	_pending_owner = null

func _on_playback_capacity_available() -> void:
	_capacity_wake = true
	if _admission_presentation != null and not _open_in_flight and not _cancelling:
		_request_open()

func _on_playback_admission(request_id: int, admission: RocoEdgeCombatPlaybackAdmission, origin_host: Variant) -> void:
	var opened := admission.opened_payload()
	if origin_host != _host or not _requests.has(request_id):
		if opened != null and is_instance_valid(origin_host): origin_host.combat_playback_close(opened.snapshot().session_id())
		return
	_open_in_flight = false
	if opened != null:
		if _cancelling:
			_requests.erase(request_id)
			_session_id = opened.snapshot().session_id()
			_revision = -1
			_admission_presentation = null
			_request_cancel()
			return
		_admission_presentation = null
		# Resolve viewing policies in Rust. Keep candidate media during admission,
		# then reconcile against the executor's actual number style.
		if _continuation_candidate and opened.snapshot().overlays().number_style().kind() != RocoEdgeCombatPlaybackNumberStyle.ORIGINAL_FLASH:
			_clear_feedback()
			_tokens = [-1, -1]
		_continuation_candidate = false
		_on_playback_ready(request_id, opened.snapshot(), origin_host)
		return
	_requests.erase(request_id)
	if admission.kind() == RocoEdgeCombatPlaybackAdmission.BUSY and not _cancelling:
		# A release can arrive before the busy response. Consume that wake once;
		# a repeated rejection waits for another capacity event, never a timer.
		if _capacity_wake: call_deferred("_request_open")
		return
	_admission_presentation = null
	if _cancelling: _request_cancel()

func owns_cancellation(cancellation: RocoEdgeCombatPresentationCancellation) -> bool:
	return cancellation != null and _owner != null and _owner.same_owner(cancellation.owner()) and _active_serial > 0 and _active_serial <= cancellation.through_serial()

func cancel_through(cancellation: RocoEdgeCombatPresentationCancellation) -> void:
	if not owns_cancellation(cancellation) or _active_serial <= _cancelled_serial: return
	_cancelled_serial = _active_serial
	_cancelling = true
	# An admitted-but-undelivered open still owns its eventual lease. Retain
	# that request until its admission reply, then cancel the correct lease.
	var opens: Dictionary[int, PlaybackRequest] = {}
	for id in _requests:
		if _requests[id].kind == PlaybackRequestKind.OPEN: opens[id] = _requests[id]
	_retire_cues()
	_tokens = _bound_tokens.duplicate()
	for id in opens:
		opens[id].generation = _generation
		_requests[id] = opens[id]
	if not _open_in_flight: _request_cancel()

func _request_cancel() -> void:
	_admission_presentation = null
	if _session_id <= 0:
		_finish_cancellation()
		return
	var ticket: RocoEdgeRequestTicket = _host.combat_playback_cancel(_session_id)
	if ticket == null:
		_cancellation_failed("宿主拒绝取消已退役的演出")
		return
	_track_request(ticket, PlaybackRequestKind.CANCEL)

func _cancellation_failed(message: String) -> void:
	if _session_id > 0: _host.combat_playback_close(_session_id)
	_session_id = -1
	_snapshot = null
	_revision = -1
	visual_failed.emit(message)
	_finish_cancellation()

func _finish_cancellation() -> void:
	_cancelling = false
	var next := _pending_presentation
	var next_owner := _pending_owner
	_pending_presentation = null
	_pending_owner = null
	if next != null: present(next, next_owner)

func _flush_dismissals() -> void:
	if _open_in_flight or _admission_presentation != null or _cancelling or _session_id <= 0: return
	# Do not let dismiss_feedback overtake an in-flight or queued ADVANCE that
	# still carries HpNumberPresented/FeedbackReadable for the same feedback id.
	if _advance_in_flight or not _queued_receipts.is_empty(): return
	for id: int in _pending_dismissals.keys():
		var in_flight := false
		for request: PlaybackRequest in _requests.values():
			if request.generation == _generation and request.kind == PlaybackRequestKind.DISMISS and request.feedback_id == id: in_flight = true
		if in_flight: continue
		var ticket: RocoEdgeRequestTicket = _host.combat_playback_dismiss_feedback(_session_id, id)
		if ticket == null: _fail("宿主拒绝关闭飘字反馈 %d" % id); return
		_track_request(ticket, PlaybackRequestKind.DISMISS, id)

func reset() -> void:
	_release_execution()
	_resources.reset()
	_clear_players()
	_active_serial = -1
	_completed_serial = -1
	_failed_serial = -1
	_failure_message = ""
	_opening_prepared = false
	_opening_preparation_error = ""
	_opening_placeholder_keys.clear()
	_owner = null
	_cancelled_serial = -1
	_bound_tokens = [-1, -1]
	display_state_changed.emit(null)

func clear_unavailable_presentation() -> void:
	# Retire media/leases while retaining the independently prepared bundles.
	_release_execution()
	_clear_players()
	_active_serial = -1
	_completed_serial = -1
	_opening_prepared = false
	_opening_preparation_error = ""
	_opening_placeholder_keys.clear()
	display_state_changed.emit(null)

func _on_playback_ready(request_id: int, snapshot: RocoEdgeCombatPlaybackSnapshot, origin_host: Variant) -> void:
	if origin_host != _host:
		log_diagnostic("playback_reply_ignored", {"requestId": request_id, "reason": "host_rebound", "replySerial": snapshot.serial()})
		if is_instance_valid(origin_host): origin_host.combat_playback_close(snapshot.session_id())
		return
	var request: PlaybackRequest = _requests.get(request_id)
	if request == null:
		log_diagnostic("playback_reply_ignored", {"requestId": request_id, "reason": "request_retired", "replySerial": snapshot.serial()})
		if snapshot.session_id() != _session_id and is_instance_valid(origin_host): origin_host.combat_playback_close(snapshot.session_id())
		return
	_requests.erase(request_id)
	if request.kind == PlaybackRequestKind.ADVANCE and request.generation == _generation:
		_advance_in_flight = false
	var recovery := request.kind == PlaybackRequestKind.RECOVER
	if request.generation != _generation or (not recovery and request.kind != PlaybackRequestKind.CANCEL and snapshot.serial() != _active_serial):
		log_diagnostic("playback_reply_ignored", {"requestId": request_id, "reason": "generation_or_serial", "replySerial": snapshot.serial(), "requestGeneration": request.generation})
		if snapshot.session_id() != _session_id and is_instance_valid(_host): _host.combat_playback_close(snapshot.session_id())
		return
	if request.kind == PlaybackRequestKind.OPEN:
		_session_id = snapshot.session_id()
		var survivors: Dictionary[int, bool] = {}
		for feedback in snapshot.overlays().visual_feedbacks():
			var id := _feedback_id(feedback)
			if _consumed_feedback_ids.has(id): survivors[id] = true
		_consumed_feedback_ids = survivors
	if request.kind == PlaybackRequestKind.DISMISS: _pending_dismissals.erase(request.feedback_id)
	if snapshot.session_id() != _session_id:
		log_diagnostic("playback_reply_ignored", {"requestId": request_id, "reason": "session", "replySession": snapshot.session_id(), "replyRevision": snapshot.revision()})
		return
	if snapshot.revision() < _revision:
		log_diagnostic("playback_reply_ignored", {"requestId": request_id, "reason": "revision", "replySession": snapshot.session_id(), "replyRevision": snapshot.revision()})
		# A synchronous bind_effect may have published a newer snapshot while this
		# same-owner Advance was still in flight. Keep that snapshot, but release
		# the queued receipts now that the older Advance has returned.
		if request.kind == PlaybackRequestKind.ADVANCE:
			_wake_queued_receipts_after_advance(request, snapshot)
			_flush_dismissals()
		return
	if request.kind == PlaybackRequestKind.OPEN and not _opening_preparation_error.is_empty():
		_snapshot = snapshot
		_revision = snapshot.revision()
		_fail("跳过开场动画：%s" % _opening_preparation_error)
		return
	_publish_snapshot(snapshot, request.generation)
	if request.kind == PlaybackRequestKind.CANCEL:
		_finish_cancellation()
	if request.generation != _generation: return
	if request.kind == PlaybackRequestKind.ADVANCE:
		_wake_queued_receipts_after_advance(request, snapshot)
	_flush_dismissals()
	if recovery:
		log_diagnostic("stage_recovery_accepted", {"failedSerial": _failed_serial, "status": snapshot.status().kind()}, RocoEdgeCombatDiagnostics.Level.INFO)
		if snapshot.serial() == _failed_serial and snapshot.status().kind() == RocoEdgeCombatPlaybackStatus.FAILED:
			_arm_recovery_frame(snapshot, request.generation)
		else:
			presentation_failed.emit(_failed_serial, _failure_message)
	if request.kind == PlaybackRequestKind.RECOVERY_DRAWN and snapshot.status().kind() == RocoEdgeCombatPlaybackStatus.RECOVERED:
		log_diagnostic("stage_recovery_drawn", {"serial": snapshot.serial(), "revision": snapshot.revision()}, RocoEdgeCombatDiagnostics.Level.WARN)
		presentation_recovered.emit(_failed_serial, _failure_message)

func _publish_snapshot(snapshot: RocoEdgeCombatPlaybackSnapshot, generation: int) -> void:
	if snapshot == null or snapshot.session_id() != _session_id or snapshot.revision() < _revision: return
	# Authority may retire media while a synchronous effect binding is in
	# progress, before the read notification reaches this view. Every snapshot
	# publication, including that binding, must revoke the old receipt owners.
	if snapshot.status().kind() == RocoEdgeCombatPlaybackStatus.CANCELLED and not _cancelling and snapshot.serial() == _active_serial and snapshot.serial() > _cancelled_serial:
		_cancelled_serial = snapshot.serial()
		_retire_cues()
		_tokens = _bound_tokens.duplicate()
		_publish_snapshot(snapshot, _generation)
		_flush_dismissals()
		return
	_revision = snapshot.revision()
	_snapshot = snapshot
	_resources.apply_effect_resource_horizon(snapshot.future_effect_resources())
	# Source display-list order is shared playback state. Apply it before either
	# actor lane can await resource work or return through an unchanged token.
	_apply_actor_display_order(snapshot.lanes().actor_order())
	for operation in _operations:
		if operation.generation != generation or not operation.is_receiving(): continue
		operation.signals.clear()
		for pending in snapshot.pending_signals():
			if pending.cue_id() == operation.cue_id: operation.signals.append(pending)
	# A reply can expose a new dependency after its media has already ended.
	# Wake the retained receipt owner before binding another cue to that slot.
	media_progress.emit()
	if generation != _generation: return
	display_state_changed.emit(snapshot)
	if generation != _generation: return
	if snapshot.status().kind() in [RocoEdgeCombatPlaybackStatus.FAILED, RocoEdgeCombatPlaybackStatus.RECOVERED]:
		_render_recovered_endpoint(snapshot)
		return
	_render_pet(snapshot.lanes().my_pet(), RocoEdgeCombatPresentationSide.MY, generation)
	if generation != _generation: return
	_render_pet(snapshot.lanes().rival_pet(), RocoEdgeCombatPresentationSide.RIVAL, generation)
	if generation != _generation: return
	_release_retired_resource_bindings()
	_render_effect(snapshot.lanes().effect(), generation)
	if generation != _generation: return
	_render_source_hold(snapshot.lanes().source_hold())
	_render_feedback(snapshot.overlays().visual_feedbacks())
	if generation != _generation: return
	if snapshot.status().kind() == RocoEdgeCombatPlaybackStatus.COMPLETE and not _cancelling and _active_serial > _cancelled_serial and _completed_serial != _active_serial:
		if _admission_presentation != null:
			_resources.retire_plan_pet_preparation(RocoEdgeCombatResourceForecast.for_presentation(_admission_presentation))
		_completed_serial = _active_serial
		_resume_visible_idle(snapshot)
		_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.MEDIA, "%d:complete" % _active_serial, RocoEdgeCombatDiagnostics.Level.INFO, "presentation_finished", "generation=%d serial=%d session=%d revision=%d pendingSignals=%d queuedReceipts=%d%s" % [_generation, _active_serial, _session_id, _revision, snapshot.pending_signals().size(), _queued_receipts.size(), _media_timing_summary()])
		presentation_finished.emit(_active_serial)

## The authored result movie may end on a finite reaction. Keep the visible body
## alive with its IDLE loop while the next authored ROUND/decision interval runs;
## never leave it frozen on the completed frame.
func _resume_visible_idle(snapshot: RocoEdgeCombatPlaybackSnapshot) -> void:
	var resumed := 0
	var lanes: Array[RocoEdgeCombatPlaybackPetState] = [snapshot.lanes().my_pet(), snapshot.lanes().rival_pet()]
	for index: int in lanes.size():
		var lane := lanes[index]
		if lane == null: continue
		var actor := lane.rendered_actor()
		if actor == null: continue
		var motion := lane.motion().kind()
		# A defeated, departing or blank body must not be resurrected by an idle
		# loop; only recoverable action poses return to the authored IDLE.
		if motion in [RocoEdgeCombatPlaybackMotion.DEAD, RocoEdgeCombatPlaybackMotion.BEAT_DOWN, RocoEdgeCombatPlaybackMotion.SWITCH_OUT, RocoEdgeCombatPlaybackMotion.BLANK]: continue
		var player: Node2D = _actors.get(_actor_key(actor))
		if player == null or not player.visible: continue
		var media := _media(player)
		if not media.supports_action("IDLE"): continue
		if media.current_action() == "IDLE": continue
		var retained := false
		for operation: MediaOperation in _operations:
			if operation.player == player:
				retained = true
				break
		if retained: continue
		if media.play_loop("IDLE"): resumed += 1
	if resumed > 0:
		log_diagnostic("presentation_idle_resumed", {"actors": resumed}, RocoEdgeCombatDiagnostics.Level.DEBUG)

func _render_source_hold(hold: RocoEdgeCombatPlaybackSourceHold) -> void:
	if hold == null:
		_source_hold_timer.stop()
		_source_hold_cue = -1
		return
	if _source_hold_cue == hold.cue_id(): return
	_source_hold_cue = hold.cue_id()
	_source_hold_timer.start(float(hold.duration_ms()) / 1000.0)

func _on_source_hold_complete() -> void:
	if _snapshot == null or _failed or _source_hold_cue < 0: return
	for pending in _snapshot.pending_signals():
		if pending.cue_id() == _source_hold_cue and pending.event().kind() == RocoEdgeCombatPlaybackEvent.SOURCE_HOLD_COMPLETE:
			_queued_receipts.append(SignalReceipt.new(pending))
			if _signal_flush.is_stopped(): _signal_flush.start()
			return

func _on_playback_failed(request_id: int, error: RocoEdgeRuntimeError, origin_host: Variant) -> void:
	var code := error.code()
	var message := error.message()
	if origin_host != _host:
		log_diagnostic("playback_reply_ignored", {"requestId": request_id, "reason": "failure_host_rebound", "code": code})
		return
	var request: PlaybackRequest = _requests.get(request_id)
	_requests.erase(request_id)
	if request != null and request.kind == PlaybackRequestKind.OPEN: _open_in_flight = false
	if request == null or request.generation != _generation:
		log_diagnostic("playback_reply_ignored", {"requestId": request_id, "reason": "failure_request_retired", "code": code})
		return
	if request.kind == PlaybackRequestKind.ADVANCE: _advance_in_flight = false
	if request.kind == PlaybackRequestKind.CANCEL:
		# Cleanup failure cannot apply the remainder of an authoritatively
		# retired movie. Close its lease and retain the last displayed facts.
		_cancellation_failed("取消已退役的演出失败 %s：%s" % [code, message])
		return
	if request.kind == PlaybackRequestKind.OPEN and _cancelling:
		visual_failed.emit("已退役演出的准入失败 %s：%s" % [code, message])
		_request_cancel()
		return
	if request.kind in [PlaybackRequestKind.RECOVER, PlaybackRequestKind.RECOVERY_DRAWN]:
		log_diagnostic("presentation_recovery_failed", {"requestId": request_id, "code": code, "message": message}, RocoEdgeCombatDiagnostics.Level.WARN)
		_release_execution()
		_hide_actor_side(RocoEdgeCombatPresentationSide.MY)
		_hide_actor_side(RocoEdgeCombatPresentationSide.RIVAL)
		display_state_changed.emit(null)
		presentation_failed.emit(_failed_serial, "%s；舞台恢复失败 %s：%s" % [_failure_message, code, message])
		return
	_fail("共享执行器 %s：%s" % [code, message])

func _fail(message: String) -> void:
	if _failed: return
	log_diagnostic("presentation_failed", {"message": message}, RocoEdgeCombatDiagnostics.Level.WARN)
	_failed = true
	var serial := _active_serial
	var previous := _snapshot
	var failed_session := _session_id
	_failed_serial = serial
	_failure_message = message
	_release_execution(false)
	_session_id = failed_session
	_snapshot = previous
	for player: Node2D in _effects.values(): _media(player).stop(); player.hide()
	for player: Node2D in _actors.values():
		_media(player).hold_presented_frame()
		player.hide()
	display_state_changed.emit(null)
	if failed_session > 0:
		var ticket: RocoEdgeRequestTicket = _host.combat_playback_recover(failed_session, serial, message)
		if ticket != null:
			_track_request(ticket, PlaybackRequestKind.RECOVER)
			return
	_release_execution()
	presentation_failed.emit(serial, message)

func _render_recovered_endpoint(snapshot: RocoEdgeCombatPlaybackSnapshot) -> void:
	# ActorCurrent retains its exact binding. Explicit form/skin replacements
	# must match the retained asset; an unavailable replacement stays hidden.
	var lanes: Array[RocoEdgeCombatPlaybackPetState] = [snapshot.lanes().my_pet(), snapshot.lanes().rival_pet()]
	for side: int in range(lanes.size()):
		var state := lanes[side]
		var actor := state.rendered_actor()
		var retained: Node2D = _actors.get(_actor_key(actor)) if actor != null else null
		var asset := state.asset().asset_override_payload()
		var matches_asset := retained != null and _actor_assets.has(_actor_key(actor)) and (asset == null or int(_actor_assets[_actor_key(actor)]) == asset.spirit_id())
		if matches_asset:
			matches_asset = _is_player_bound_to(retained, _resources.pet_bundle_key(int(_actor_assets[_actor_key(actor)]), RocoEdgeGafBundle.PET_COMBAT))
		var held := false
		if state.motion().kind() != RocoEdgeCombatPlaybackMotion.BLANK and matches_asset:
			held = _media(retained).hold_presented_frame()
		for player: Node2D in _actor_slots[side].nodes:
			if held and player == retained: player.show()
			else: _media(player).stop(); player.hide()
		if actor != null and state.motion().kind() != RocoEdgeCombatPlaybackMotion.BLANK and not held:
			log_diagnostic("recovery_body_unavailable", {"serial": snapshot.serial(), "actor": _actor_key(actor)}, RocoEdgeCombatDiagnostics.Level.WARN)
		_tokens[side] = state.token()
		_bound_tokens[side] = state.token()
	for player: Node2D in _effects.values(): _media(player).stop(); player.hide()

func _arm_recovery_frame(snapshot: RocoEdgeCombatPlaybackSnapshot, generation: int) -> void:
	_cancel_recovery_frame()
	if generation != _generation or snapshot.serial() != _active_serial: return
	_recovery_frame = RecoveryFrame.new(generation, snapshot, _on_recovery_frame_drawn)
	RenderingServer.frame_post_draw.connect(_recovery_frame.callback)
	_recovery_deadline.start()

func _cancel_recovery_frame() -> void:
	if _recovery_deadline != null: _recovery_deadline.stop()
	if _recovery_frame == null: return
	if RenderingServer.frame_post_draw.is_connected(_recovery_frame.callback):
		RenderingServer.frame_post_draw.disconnect(_recovery_frame.callback)
	_recovery_frame.callback = Callable()
	_recovery_frame = null

func _on_recovery_frame_drawn(frame: RecoveryFrame) -> void:
	if _recovery_frame != frame: return
	if frame.generation != _generation or _snapshot == null or frame.snapshot.session_id() != _session_id or frame.snapshot.revision() != _revision or frame.snapshot.serial() != _active_serial:
		_cancel_recovery_frame()
		return
	if not is_visible_in_tree(): return
	_cancel_recovery_frame()
	var ticket: RocoEdgeRequestTicket = _host.combat_playback_recovery_drawn(_session_id, frame.snapshot.serial(), frame.snapshot.revision())
	if ticket == null:
		presentation_failed.emit(_failed_serial, "%s；恢复画面的确认请求未能提交" % _failure_message)
		return
	_track_request(ticket, PlaybackRequestKind.RECOVERY_DRAWN)

func _on_recovery_draw_timeout() -> void:
	if _recovery_frame == null: return
	_cancel_recovery_frame()
	presentation_failed.emit(_failed_serial, "%s；恢复画面未在绘制期限内呈现" % _failure_message)

func _hide_actor_side(side: int) -> void:
	for player: Node2D in _actor_slots[side].nodes:
		_media(player).stop(); player.hide()

func _actor_binding_failed(side: int, message: String) -> void:
	_hide_actor_side(side)
	if _failed: visual_failed.emit(message)
	else: _fail(message)

func _opening_action_contract_ok(media: RocoEdgeCombatGafMediaPort) -> bool:
	return media.supports_action("IDLE") \
		and (media.supports_finite_action("APPEAR") or media.supports_cycle_action("APPEAR"))

## The opening override is scoped to the active battle-opening presentation.
## A later plan always binds the actor's real asset again.
func _opening_uses_placeholder(key: String) -> bool:
	if not _opening_placeholder_keys.has(key): return false
	return _admission_presentation != null \
		and _admission_presentation.trigger().kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING

func _render_pet(state: RocoEdgeCombatPlaybackPetState, side: int, generation: int) -> void:
	var flash_actor := state.rendered_actor()
	var flash_key := _actor_key(flash_actor) if flash_actor != null else ""
	if flash_key != _flash_actors[side]:
		_flash_actors[side] = flash_key
		_flash_tokens[side] = state.hit_flash_token()
	if state.token() == _tokens[side]:
		var bound_actor := state.rendered_actor()
		if bound_actor != null and _actors.has(_actor_key(bound_actor)):
			_render_hit_flash(state, side, _actors[_actor_key(bound_actor)])
		return
	var selected_usec := Time.get_ticks_usec()
	_tokens[side] = state.token()
	if state.playback() == null and state.rendered_actor() != null:
		var retained_player: Node2D = _actors.get(_actor_key(state.rendered_actor()))
		for other: Node2D in _actor_slots[side].nodes:
			if other != retained_player: _media(other).stop(); other.hide()
		if retained_player != null: _render_hit_flash(state, side, retained_player)
		_bound_tokens[side] = state.token()
		return
	var actor := state.rendered_actor()
	if actor == null:
		_hide_actor_side(side)
		_bound_tokens[side] = state.token()
		return
	var motion := state.motion().kind()
	var key := _actor_key(actor)
	if motion == RocoEdgeCombatPlaybackMotion.BLANK:
		_flash_tokens[side] = state.hit_flash_token()
		_hide_actor_side(side)
		_bound_tokens[side] = state.token()
		return
	var asset := state.asset().asset_override_payload()
	var asset_id := asset.spirit_id() if asset != null else int(_actor_assets.get(key, actor.spirit_id()))
	var retained: Node2D = _actors.get(key)
	for other: Node2D in _actor_slots[side].nodes:
		if other != retained: _media(other).stop(); other.hide()
	var spec := state.playback()
	var action := spec.label() if spec != null else "IDLE"
	if action == "APPEAR" and _opening_uses_placeholder(key):
		asset_id = 9999
	var preparation := RocoEdgeGafBundle.PET_COMBAT
	# Keep the outgoing idle alive while required media is still preparing.
	# Upgrading an entry-only player retires its movie, so bind it only after
	# the current skill effect is ready to admit the cast in the same handoff.
	var effect_preparation := spec.prepare_skill_effect_asset_id() if spec != null else null
	if effect_preparation != null:
		var effect_asset := int(effect_preparation.value())
		var prepared: MediaLoadResult = await _ensure_effect(side, "%d:Effect:%d" % [side, effect_asset], "gaf/skill/%d/%d.gaf.bin" % [effect_asset, effect_asset], "Effect", generation)
		if generation != _generation or state.token() != _tokens[side]: return
		if not prepared.is_ok(): _fail(prepared.error); return
	var load: MediaLoadResult = await _ensure_actor(actor, asset_id, generation, action, preparation, state.token())
	if generation != _generation or state.token() != _tokens[side]: return
	if not load.is_ok(): _actor_binding_failed(side, load.error); return
	var player := load.player
	if state.token() != _tokens[side]: return
	for other: Node2D in _actor_slots[side].nodes:
		if other != player: _media(other).stop(); other.hide()
	# Actor layer order belongs to the authored side group. Reused player slots
	# keep one neutral local depth, independent of their current motion.
	player.z_index = 0
	player.show()
	var latest := _snapshot.lanes().my_pet() if side == RocoEdgeCombatPresentationSide.MY else _snapshot.lanes().rival_pet()
	_render_hit_flash(latest, side, player)
	if spec == null: return
	if motion == RocoEdgeCombatPlaybackMotion.IDLE:
		if not _media(player).play_loop("IDLE"): _actor_binding_failed(side, "宠物 GAF 拒绝 IDLE actor=%s asset=%d" % [key, asset_id]); return
		_bound_tokens[side] = state.token()
		return
	if motion == RocoEdgeCombatPlaybackMotion.MAGIC_FOCUS:
		# Focus is a held cue. Official controllers may branch or stop on their
		# focus frame; finite-cycle validation is not a valid capability for it.
		if not _media(player).play_loop("MAGIC_FOCUS"):
			_fail("GAF 拒绝蓄力动作"); return
		_bound_tokens[side] = state.token()
		return
	var ball: Node2D = null
	var ball_id := 0
	if spec.ball_effect_asset_id() != null:
		ball_id = int(spec.ball_effect_asset_id().value())
		var ball_load: MediaLoadResult = await _ensure_effect(side, "%d:Ball:%d" % [side, ball_id], "gaf/effect/%d/%d.gaf.bin" % [ball_id, ball_id], "Effect", generation)
		if generation != _generation or state.token() != _tokens[side]: return
		if not ball_load.is_ok(): _fail(ball_load.error); return
		ball = ball_load.player
		# Unspecified legacy plans retain their compound cue. Sourced Flash
		# plans put BALL_APPEAR2 in the shared effect lane and never enter here.
		if motion == RocoEdgeCombatPlaybackMotion.SWITCH_IN:
			player.hide()
			var appear_error := await _play_auxiliary(ball, ball_id, "BALL_APPEAR2", generation)
			if generation != _generation or state.token() != _tokens[side]: return
			if not appear_error.is_empty(): _fail(appear_error); return
			player.show()
	if motion == RocoEdgeCombatPlaybackMotion.SWITCH_OUT: actor_withdrawal_started.emit(side == RocoEdgeCombatPresentationSide.MY)
	var operation := _begin_operation(player, state.cue_id().value(), action, generation)
	if operation == null: _fail("场景的媒体等待计时器容量不足"); return
	operation.selected_usec = selected_usec
	var ball_operation: MediaOperation
	if ball != null and motion == RocoEdgeCombatPlaybackMotion.SWITCH_OUT:
		ball_operation = _begin_operation(
			ball, -1, "BALL_RECIEVE", generation, RocoEdgeCombatPlaybackEffectProfile.CAPTURE
		)
		if ball_operation == null: _finish_operation(operation); _fail("换宠球等待容量不足"); return
		var ball_unresolved := _bind_milestones(ball_operation, ball_id)
		if not ball_unresolved.is_empty():
			_finish_operation(ball_operation); _finish_operation(operation); _fail(ball_unresolved); return
		ball.show()
		if not _start_until(ball, "BALL_RECIEVE", ball_operation.milestones.complete):
			_finish_operation(ball_operation); _finish_operation(operation); _fail("换宠球拒绝 BALL_RECIEVE"); return
		if not ball_operation.start(): _finish_operation(ball_operation); _finish_operation(operation); _fail("换宠球缺少播放回执"); return
	var accepted: bool
	var continues: bool = spec.continue_after_completion() and _media(player).supports_milestone(action, "MAGIC_START")
	if continues:
		accepted = _media(player).play_loop(action)
	else:
		accepted = _start_once(player, action)
	if not accepted: _finish_operation(operation); _fail("GAF 拒绝动作 %s actor=%s asset=%d" % [action, key, asset_id]); return
	if not operation.start(): _finish_operation(operation); _fail("宠物动作缺少播放回执"); return
	_bound_tokens[side] = state.token()
	var error := await _wait_release(operation, RocoEdgeCombatPlaybackEvent.MAGIC_START) if continues else await _wait_operation(operation)
	if ball_operation != null:
		var ball_error := await _wait_operation(ball_operation)
		if error.is_empty(): error = ball_error
		if generation == _generation: ball.hide()
		_finish_operation(ball_operation)
	if generation != _generation: _finish_operation(operation); return
	if not error.is_empty(): _finish_operation(operation); _fail(error); return
	if not continues:
		error = await _drain_completed(operation)
		if generation != _generation: _finish_operation(operation); return
		if not error.is_empty(): _finish_operation(operation); _fail(error); return
	_finish_operation(operation)

func _render_hit_flash(state: RocoEdgeCombatPlaybackPetState, side: int, player: Node2D) -> void:
	if state.hit_flash_token() == _flash_tokens[side]: return
	_flash_tokens[side] = state.hit_flash_token()
	if state.hit_flash_token() > 0 and player.visible:
		(player.get_node("HitFlash") as AnimationPlayer).play("hit_flash")

func _render_effect(effect: RocoEdgeCombatPlaybackEffectState, generation: int) -> void:
	if effect == null:
		for player: Node2D in _effects.values():
			if _media(player).is_settled(): player.hide()
		return
	var skill := effect.skill_payload()
	var public := effect.public_payload()
	var id := skill.id() if skill != null else public.id()
	if id == _effect_token: return
	var selected_usec := Time.get_ticks_usec()
	_effect_token = id
	var side := RocoEdgeCombatPresentationSide.MY if (skill.layout().kind() if skill != null else public.layout().kind()) == RocoEdgeCombatPlaybackLayout.LEFT else RocoEdgeCombatPresentationSide.RIVAL
	var playback := skill.playback() if skill != null else public.playback()
	var profile := playback.profile().kind()
	var asset_id := skill.resource().resolved_asset_payload().asset_id() if skill != null else public.effect_id()
	var path := "gaf/skill/%d/%d.gaf.bin" % [asset_id, asset_id] if skill != null else "gaf/effect/%d/%d.gaf.bin" % [asset_id, asset_id] if profile == RocoEdgeCombatPlaybackEffectProfile.CAPTURE else "gaf/buff/buffEffects/buffEffects.gaf.bin"
	var linkage := "Effect" if skill != null or profile == RocoEdgeCombatPlaybackEffectProfile.CAPTURE else "Effect_%d" % asset_id
	var key := "%d:%s:%d" % [side, linkage, asset_id]
	var load: MediaLoadResult = await _ensure_effect(side, key, path, linkage, generation)
	if generation != _generation: return
	if not load.is_ok(): _fail(load.error); return
	var player := load.player
	if id != _effect_token: return
	var selector := playback.selector().label_payload()
	var action := selector.value() if selector != null else "Normal"
	var cue_id := skill.cue_id() if skill != null else public.cue_id()
	var operation := _begin_operation(player, cue_id, action, generation, profile)
	if operation == null: _fail("场景的媒体等待计时器容量不足"); return
	operation.selected_usec = selected_usec
	var unresolved := _bind_milestones(operation, asset_id)
	if not unresolved.is_empty(): _finish_operation(operation); _fail(unresolved); return
	operation.contact_marker = operation.milestones.contact
	if skill != null:
		var survey: RocoEdgeGafMilestoneCount = _media(player).authored_milestone_count(action, operation.contact_marker)
		var binding: RocoEdgeCombatPlaybackEffectBinding = _host.combat_playback_bind_effect(_session_id, cue_id, survey)
		var failure := binding.failure()
		if failure != null:
			_finish_operation(operation)
			_fail("特效命中绑定 %s：%s" % [failure.code(), failure.message()])
			return
		_publish_snapshot(binding.snapshot(), generation)
		if generation != _generation or _failed: _finish_operation(operation); return
	player.show()
	var accepted := _start_until(player, action, operation.milestones.complete)
	if not accepted: _finish_operation(operation); _fail("GAF 特效拒绝 %s/%s" % [linkage, action]); return
	if not operation.start(): _finish_operation(operation); _fail("特效缺少播放回执"); return
	var error := await _wait_operation(operation)
	if generation != _generation: _finish_operation(operation); return
	if not error.is_empty(): _finish_operation(operation); _fail(error); return
	player.hide()
	error = await _drain_completed(operation)
	if generation != _generation: _finish_operation(operation); return
	if not error.is_empty(): _finish_operation(operation); _fail(error); return
	_finish_operation(operation)

func _begin_operation(player: Node2D, cue_id: int, action: String, generation: int, profile := -1) -> MediaOperation:
	var used: Array[Timer] = []
	for active in _operations: used.append(active.deadline)
	var timer: Timer
	for candidate in $CueDeadlines.get_children():
		if not used.has(candidate): timer = candidate; break
	if timer == null: return null
	var media := _media(player)
	var declared_markers: Array[String] = []
	for marker: String in ["ATTACK_HIT", "MAGIC_START"]:
		if media.supports_milestone(action, marker): declared_markers.append(marker)
	var signals: Array[RocoEdgeCombatPlaybackSignal] = []
	for pending in _snapshot.pending_signals():
		if pending.cue_id() == cue_id: signals.append(pending)
	var operation := MediaOperation.new(
		player, media, cue_id, action, generation, profile, timer, declared_markers, signals
	)
	operation.callback = func() -> void:
		if operation.generation == _generation:
			operation.expire()
			media_progress.emit()
	timer.timeout.connect(operation.callback)
	timer.start()
	_operations.append(operation)
	return operation

func _finish_operation(operation: MediaOperation) -> void:
	if not operation.finish(): return
	if operation.deadline != null:
		operation.deadline.stop()
		if operation.deadline.timeout.is_connected(operation.callback): operation.deadline.timeout.disconnect(operation.callback)
	# The closure captures this RefCounted operation. Disconnecting the timer
	# removes the observer, but the operation must also release its own capture.
	operation.callback = Callable()
	operation.receipt = null
	_operations.erase(operation)
	_release_retired_resource_bindings()
	_release_retired_effect_bindings()

func _release_retired_effect_bindings() -> void:
	var released_keys: Array[String] = []
	for key: String in _effects.keys():
		var player: Node2D = _effects[key]
		if player.visible: continue
		var retained := false
		for operation: MediaOperation in _operations:
			if operation.player == player:
				retained = true
				break
		if retained: continue
		_effects.erase(key)
		var released_key := _release_player(player, true)
		if not released_key.is_empty() and not released_keys.has(released_key): released_keys.append(released_key)
	for key: String in released_keys: _wake_released_resource(key)

func _on_frame(player: Node2D) -> void:
	if not is_instance_valid(player) or _operations.is_empty(): return
	# This signal only wakes receipt owners; it does not identify an operation.
	var matched := false
	for operation: MediaOperation in _operations.duplicate():
		if operation.player != player or operation.generation != _generation or not operation.is_playing(): continue
		if operation.receipt == null or not operation.receipt.has_presented_frame(): continue
		matched = true
		if not operation.has_presented_frame():
			log_diagnostic("media_first_frame", {"cueId": operation.cue_id, "action": operation.action, "profile": operation.profile})
		operation.acknowledge_frame()
		_collect_contacts(operation)
		for pending: RocoEdgeCombatPlaybackSignal in operation.signals:
			var kind: int = pending.event().kind()
			if kind == RocoEdgeCombatPlaybackEvent.PET_MOTION_STARTED:
				_report(operation, pending)
				continue
			var milestone := _milestone(operation, kind)
			if not milestone.is_empty() and operation.receipt.milestone_occurrences(milestone) > 0:
				_report(operation, pending)
	if matched:
		media_progress.emit()

func _collect_contacts(operation: MediaOperation) -> void:
	if operation.contact_marker.is_empty() or not operation.is_playing() or _failed or operation.generation != _generation or operation.receipt == null or not operation.receipt.has_presented_frame(): return
	var observed: int = operation.receipt.milestone_occurrences(operation.contact_marker)
	var queued := false
	while operation.contacts_reported < observed:
		if operation.contacts_reported == 0: _log_media_timing(operation, "effect_first_contact")
		operation.contacts_reported += 1
		# This dedicated receipt becomes the same EffectContact signal in the
		# shared advance API. Preserve one receipt per observed occurrence, while
		# suppressing the duplicate generic pending signal for this cue.
		operation.emitted[RocoEdgeCombatPlaybackEvent.EFFECT_CONTACT] = true
		_queued_receipts.append(ContactReceipt.new(operation.cue_id, operation.contacts_reported))
		queued = true
	if not queued: return
	# The shared advance is synchronous on the engine thread, so an idle lane
	# can report this real contact immediately. While paused or already waiting
	# for a reply, the scene-owned timer coalesces it instead.
	if not _advance_in_flight and _session_id > 0 and can_process():
		_signal_flush.stop()
		_flush_signals()
	elif _signal_flush.is_stopped():
		_signal_flush.start()

func _on_settled(_action: String, _outcome: String, _player: Node2D) -> void:
	media_progress.emit()

func _on_player_failed(failure: RocoEdgeGafPlaybackFailure, player: Node2D) -> void:
	if not is_instance_valid(player): return
	if not _media(player).matches_failure(failure): return
	for operation in _operations:
		if operation.player == player and operation.generation == _generation:
			_fail("GAF %s：%s" % [failure.action(), failure.message()])
			return
	if player in _actors.values() and player.is_visible_in_tree() and _active_serial > 0:
		_actor_binding_failed(RocoEdgeCombatPresentationSide.MY if player in _actor_slots[RocoEdgeCombatPresentationSide.MY].nodes else RocoEdgeCombatPresentationSide.RIVAL, "GAF 保持动作 %s：%s" % [failure.action(), failure.message()])

func _milestone(operation: MediaOperation, event: int) -> String:
	match event:
		RocoEdgeCombatPlaybackEvent.ATTACK_HIT: return "ATTACK_HIT"
		RocoEdgeCombatPlaybackEvent.MAGIC_START: return "MAGIC_START"
		RocoEdgeCombatPlaybackEvent.EFFECT_FOCUS_ENTER: return operation.milestones.focus_enter
		RocoEdgeCombatPlaybackEvent.EFFECT_FOCUS_EXIT: return operation.milestones.focus_exit
		RocoEdgeCombatPlaybackEvent.EFFECT_CONTACT: return operation.milestones.contact
	return ""

func _route(profile: int) -> String:
	match profile:
		RocoEdgeCombatPlaybackEffectProfile.MAGIC: return "magic"
		RocoEdgeCombatPlaybackEffectProfile.PHYSICAL: return "physical"
		RocoEdgeCombatPlaybackEffectProfile.CAPTURE: return "capture"
	return "public"

## Resolve one media's milestones from the authored census table.
##
## The table records what each effect asset really dispatches, keyed by route,
## asset and action, so the presenter looks the answer up instead of probing
## candidate names in a fixed order. Signal presence and signal role are separate:
## `ESCAES_END` ends chanting, while ball appearance is not a target contact.
## A known action with no contact marker binds zero contacts and still retains
## its authored focus/completion callbacks.
##
## The table decides *which* signal to wait for. The media still decides whether
## the asset can deliver it: a loaded bundle that lost a sub-timeline answers
## `supports_milestone` with false, and that stays a degradation rather than a
## failed cue. It is recorded as a diagnostic instead, so drift is visible
## without turning a playable asset into a battle failure.
##
## An absent row is different in kind: it means the asset was never censused at
## all. Falling back to a guess there is the behaviour this table exists to
## remove, so it fails.
func _bind_milestones(operation: MediaOperation, asset_id: int) -> String:
	var key := "%s:%d:%s" % [_route(operation.profile), asset_id, operation.action]
	if _milestones.is_empty():
		_milestones = RocoEdgeCombatMilestoneTable.milestones()
	var binding: RocoEdgeCombatMilestoneTable.MilestoneBinding = _milestones.get(key)
	if binding == null: return "特效里程碑未普查 %s" % key
	operation.milestones = RocoEdgeCombatMilestoneTable.MilestoneBinding.new(
		_deliver_milestone(operation, key, binding.focus_enter),
		_deliver_milestone(operation, key, binding.contact),
		_deliver_milestone(operation, key, binding.focus_exit),
		_deliver_milestone(operation, key, binding.complete))
	return ""


## The table's answer, filtered through what the loaded asset can actually deliver. A missing
## marker is the census saying the asset does not author it; a marker the asset authors but the
## media cannot reach is a degradation, recorded so drift stays visible.
func _deliver_milestone(operation: MediaOperation, key: String, marker: String) -> String:
	if marker.is_empty(): return ""
	if not operation.media.supports_milestone(operation.action, marker):
		log_diagnostic("effect_milestone_missing", {"key": key, "milestone": marker})
		return ""
	if not operation.declared_markers.has(marker): operation.declared_markers.append(marker)
	return marker

func _report(operation: MediaOperation, signal_value: RocoEdgeCombatPlaybackSignal) -> void:
	if _failed or operation.generation != _generation: return
	var kind: int = signal_value.event().kind()
	if operation.emitted.has(kind): return
	operation.emitted[kind] = true
	var releases_cast := kind in [RocoEdgeCombatPlaybackEvent.MAGIC_START, RocoEdgeCombatPlaybackEvent.ATTACK_HIT]
	if releases_cast:
		_log_media_timing(operation, "cast_release")
	_queue_signal(signal_value)
	# The authored release starts the next effect. Keep FIFO/admission ownership,
	# but do not add a coalescer-frame wait at this real media boundary.
	if releases_cast and not _advance_in_flight and _session_id > 0:
		_signal_flush.stop()
		_flush_signals()

func _log_media_timing(operation: MediaOperation, event: String) -> void:
	if not _diagnostics.enabled(RocoEdgeCombatDiagnostics.Level.DEBUG): return
	# Missing observations remain absent. In particular, selection is never
	# substituted for a real first-frame receipt. Existing detail budgets apply.
	var observation := MediaTimingObservation.new(operation, Time.get_ticks_usec())
	if event == "cast_release": _last_cast_timing = observation
	else: _last_effect_timing = observation
	log_diagnostic(event, observation.diagnostic_details())

func _media_timing_summary() -> String:
	var parts := PackedStringArray()
	if _last_cast_timing != null: parts.append("lastCastTiming={%s}" % _last_cast_timing.summary())
	if _last_effect_timing != null: parts.append("lastEffectTiming={%s}" % _last_effect_timing.summary())
	return "" if parts.is_empty() else " " + " ".join(parts)

func _report_completed(operation: MediaOperation) -> void:
	# Assets without a separate hit marker use their actual final drawn frame.
	for pending in operation.signals:
		var kind: int = pending.event().kind()
		var marker: DrawnMarker = operation.completed_markers.get(kind)
		if not operation.emitted.has(kind) and marker != null and marker.occurrences == 0:
			_fail("GAF %s 在 %s 实际绘制前结束" % [operation.action, marker.label])
			return
		_report(operation, pending)

func _drain_completed(operation: MediaOperation) -> String:
	_collect_contacts(operation)
	# Capture both focus boundaries even when the shared executor is still
	# waiting for focus-enter. Never query this player's next playback as proof.
	for kind: int in [RocoEdgeCombatPlaybackEvent.ATTACK_HIT, RocoEdgeCombatPlaybackEvent.MAGIC_START, RocoEdgeCombatPlaybackEvent.EFFECT_FOCUS_ENTER, RocoEdgeCombatPlaybackEvent.EFFECT_FOCUS_EXIT, RocoEdgeCombatPlaybackEvent.EFFECT_CONTACT]:
		var marker := _milestone(operation, kind)
		# Undeclared start markers retain the actual terminal-frame fallback.
		# Only a declared marker can provide evidence of a missing draw.
		if not marker.is_empty() and operation.declared_markers.has(marker):
			operation.completed_markers[kind] = DrawnMarker.new(marker, operation.receipt.milestone_occurrences(marker))
	operation.phase = MediaOperation.Phase.DRAINING
	while operation.generation == _generation and not operation.is_expired():
		_report_completed(operation)
		if operation.generation != _generation: return "媒体回执已取消"
		if operation.signals.is_empty(): return ""
		await media_progress
	return "媒体回执已取消" if operation.generation != _generation else "GAF %s 等待回执接纳超时" % operation.action

func _queue_signal(value: RocoEdgeCombatPlaybackSignal) -> void:
	_queued_receipts.append(SignalReceipt.new(value))
	if _signal_flush.is_stopped(): _signal_flush.start()

func _wake_queued_receipts_after_advance(request: PlaybackRequest, reply: RocoEdgeCombatPlaybackSnapshot) -> void:
	if request.kind != PlaybackRequestKind.ADVANCE or request.generation != _generation: return
	if reply == null or reply.session_id() != _session_id or reply.serial() != _active_serial: return
	if _session_id <= 0 or _queued_receipts.is_empty() or _failed or _advance_in_flight: return
	# Replay pauses the presenter through its parent process mode, not Timer.paused.
	# Retain the scene-owned wake while paused; immediate continuation is only safe
	# when this view can process.
	if not can_process():
		if _signal_flush.is_stopped(): _signal_flush.start()
		return
	_signal_flush.stop()
	_flush_signals()

func _flush_signals() -> void:
	if _session_id <= 0 or _queued_receipts.is_empty() or _failed or _advance_in_flight: return
	var ticket: RocoEdgeRequestTicket
	if _queued_receipts.front() is ContactReceipt:
		var contact := _queued_receipts.pop_front() as ContactReceipt
		ticket = _host.combat_playback_effect_contact(_session_id, contact.cue_id, contact.occurrence)
	else:
		var batch: Array[RocoEdgeCombatPlaybackSignal] = []
		while not _queued_receipts.is_empty() and batch.size() < 64 and _queued_receipts.front() is SignalReceipt:
			batch.append((_queued_receipts.pop_front() as SignalReceipt).value)
		ticket = _host.combat_playback_advance(_session_id, batch)
	if ticket == null: _fail("宿主拒绝媒体回执"); return
	_advance_in_flight = true
	_track_request(ticket, PlaybackRequestKind.ADVANCE)

# Delayed numbers retain data, not a visible slot. A source HP block has at
# most 255 entries (hit_times: u8); one bounded admission queue leaves the
# authored 64 slots available for numbers whose start time has arrived.
const SOURCE_NUMBER_QUEUE_CAPACITY := 256
class ScheduledFeedback:
	extends RefCounted
	var value: RocoEdgeCombatPlaybackVisualFeedback
	var remaining_seconds: float
	func _init(feedback: RocoEdgeCombatPlaybackVisualFeedback, seconds: float) -> void:
		value = feedback
		remaining_seconds = seconds

func _feedback_id(feedback: RocoEdgeCombatPlaybackVisualFeedback) -> int:
	match feedback.kind():
		RocoEdgeCombatPlaybackVisualFeedback.HP: return feedback.hp_payload().value().id()
		RocoEdgeCombatPlaybackVisualFeedback.MISS: return feedback.miss_payload().value().id()
		RocoEdgeCombatPlaybackVisualFeedback.IMMUNITY: return feedback.immunity_payload().value().id()
		RocoEdgeCombatPlaybackVisualFeedback.NOTICE: return feedback.notice_payload().value().id()
	return -1

func _sync_feedback_wait() -> void:
	if not _feedback_wait.is_stopped():
		var elapsed := _feedback_wait.wait_time - _feedback_wait.time_left
		_feedback_wait.stop()
		for queued in _scheduled_feedback:
			queued.remaining_seconds = maxf(0.0, queued.remaining_seconds - elapsed)

func _render_feedback(feedbacks: Array[RocoEdgeCombatPlaybackVisualFeedback]) -> void:
	var original := _snapshot.overlays().number_style().kind() == RocoEdgeCombatPlaybackNumberStyle.ORIGINAL_FLASH
	var new_batch := original and _scheduled_feedback.is_empty() and _feedback_ids.is_empty()
	if original:
		_sync_feedback_wait()
		var live: Dictionary[int, bool] = {}
		for feedback in feedbacks: live[_feedback_id(feedback)] = true
		# Source deleteAllNm removes visible and not-yet-visible numbers together.
		for id: int in _feedback_ids.keys():
			if not live.has(id):
				var slot: RocoEdgeCombatNumberFeedback = _feedback_ids[id]
				slot.cancel()
				_feedback_ids.erase(id)
				_feedback_signals.erase(id)
				if _feedback_pool != null: _feedback_pool.release(slot)
		for index in range(_scheduled_feedback.size() - 1, -1, -1):
			if not live.has(_feedback_id(_scheduled_feedback[index].value)):
				_scheduled_feedback.remove_at(index)
	for feedback in feedbacks:
		var id := _feedback_id(feedback)
		if _consumed_feedback_ids.has(id): continue
		if original:
			if _scheduled_feedback.size() >= SOURCE_NUMBER_QUEUE_CAPACITY:
				# Retain unadmitted data in the shared snapshot. Completion wakes
				# admission; a rejected identity is never marked consumed.
				break
			var frames := feedback.hp_payload().value().start_delay_frames() if feedback.kind() == RocoEdgeCombatPlaybackVisualFeedback.HP else 0
			_scheduled_feedback.append(ScheduledFeedback.new(feedback, maxf(0.0, float(frames - 1) / 24.0)))
			_consumed_feedback_ids[id] = true
		else:
			if not _show_feedback(feedback, false):
				_fail("场景预置的飘字槽位容量不足"); return
			_consumed_feedback_ids[id] = true
	if original:
		if _scheduled_feedback.is_empty():
			_cancel_feedback_frame()
		elif new_batch:
			if not _feedback_frame_pending:
				_feedback_frame_pending = true
				get_tree().process_frame.connect(_start_source_feedback, CONNECT_ONE_SHOT)
		elif not _feedback_frame_pending:
			_pump_source_feedback()

func _cancel_feedback_frame() -> void:
	if _feedback_frame_pending:
		if get_tree().process_frame.is_connected(_start_source_feedback): get_tree().process_frame.disconnect(_start_source_feedback)
		_feedback_frame_pending = false

func _start_source_feedback() -> void:
	_feedback_frame_pending = false
	_pump_source_feedback()

func _show_feedback(feedback: RocoEdgeCombatPlaybackVisualFeedback, original: bool) -> bool:
	if _feedback_pool == null: return false
	var slot := _feedback_pool.acquire(false) as RocoEdgeCombatNumberFeedback
	if slot == null: return false
	var id := _feedback_id(feedback)
	var actor: RocoEdgeCombatPresentationPetActor
	match feedback.kind():
		RocoEdgeCombatPlaybackVisualFeedback.HP: actor = feedback.hp_payload().value().actor()
		RocoEdgeCombatPlaybackVisualFeedback.MISS: actor = feedback.miss_payload().value().actor()
		RocoEdgeCombatPlaybackVisualFeedback.IMMUNITY: actor = feedback.immunity_payload().value().actor()
		RocoEdgeCombatPlaybackVisualFeedback.NOTICE: actor = feedback.notice_payload().value().actor()
	for pending in _snapshot.pending_signals():
		if pending.cue_id() == id and pending.event().kind() == RocoEdgeCombatPlaybackEvent.FEEDBACK_READABLE:
			_feedback_signals[id] = pending
	_feedback_ids[id] = slot
	var side := actor.side().kind()
	if feedback.kind() == RocoEdgeCombatPlaybackVisualFeedback.NOTICE and feedback.notice_payload().value().placement().kind() == RocoEdgeCombatPlaybackNoticePlacement.OWN_SIDE:
		side = RocoEdgeCombatPresentationSide.MY
	var offset: Vector2 = ($OwnFeedbackAnchor if side == RocoEdgeCombatPresentationSide.MY else $RivalFeedbackAnchor).position
	if original: offset = ($OwnSourceFeedbackAnchor if side == RocoEdgeCombatPresentationSide.MY else $RivalSourceFeedbackAnchor).position
	match feedback.kind():
		RocoEdgeCombatPlaybackVisualFeedback.HP: slot.show_hp(feedback.hp_payload().value(), original, 0 if original else -1)
		RocoEdgeCombatPlaybackVisualFeedback.MISS: slot.show_miss(original)
		RocoEdgeCombatPlaybackVisualFeedback.IMMUNITY: slot.show_immunity(original)
		RocoEdgeCombatPlaybackVisualFeedback.NOTICE: slot.show_notice(feedback.notice_payload().value(), original)
	if original:
		slot.position = offset
	else:
		var active: Array[RocoEdgeCombatNumberFeedback] = []
		active.assign(_feedback_ids.values())
		slot.position = RocoEdgeCombatFeedbackLayout.origin(offset, slot, active)
	log_diagnostic("feedback_shown", {"feedbackId": id, "cueId": id, "side": side, "text": slot.get_node("Text").text, "x": slot.position.x, "y": slot.position.y})
	return true

func _pump_source_feedback() -> void:
	while not _scheduled_feedback.is_empty():
		var next := 0
		for index in range(1, _scheduled_feedback.size()):
			if _scheduled_feedback[index].remaining_seconds < _scheduled_feedback[next].remaining_seconds: next = index
		var queued := _scheduled_feedback[next]
		if queued.remaining_seconds > 0.00001:
			_feedback_wait.start(queued.remaining_seconds)
			return
		if not _show_feedback(queued.value, true): return
		_scheduled_feedback.remove_at(next)

func _on_feedback_wait() -> void:
	for queued in _scheduled_feedback:
		queued.remaining_seconds = maxf(0.0, queued.remaining_seconds - _feedback_wait.wait_time)
	_pump_source_feedback()

func _on_feedback_presented(slot: RocoEdgeCombatNumberFeedback) -> void:
	if _snapshot == null: return
	for id: int in _feedback_ids.keys():
		if _feedback_ids[id] != slot: continue
		for pending in _snapshot.pending_signals():
			if pending.cue_id() == id and pending.event().kind() == RocoEdgeCombatPlaybackEvent.HP_NUMBER_PRESENTED:
				_queue_signal(pending)
				return


func _on_feedback_readable(slot: RocoEdgeCombatNumberFeedback) -> void:
	for id: int in _feedback_ids.keys():
		if _feedback_ids[id] == slot:
			log_diagnostic("feedback_readable", {"feedbackId": id, "backendReceiptRequired": _feedback_signals.has(id)})
			if _feedback_signals.has(id):
				_queue_signal(_feedback_signals[id])
				_feedback_signals.erase(id)
			return

func _on_feedback_completed(slot: RocoEdgeCombatNumberFeedback) -> void:
	for id: int in _feedback_ids.keys():
		if _feedback_ids[id] != slot: continue
		log_diagnostic("feedback_completed", {"feedbackId": id})
		_feedback_ids.erase(id)
		_feedback_signals.erase(id)
		if _feedback_pool != null: _feedback_pool.release(slot)
		_pending_dismissals[id] = true
		_flush_dismissals()
		if _snapshot != null and _snapshot.overlays().number_style().kind() == RocoEdgeCombatPlaybackNumberStyle.ORIGINAL_FLASH:
			_render_feedback(_snapshot.overlays().visual_feedbacks())
		media_progress.emit()
		return
	if _feedback_pool != null: _feedback_pool.release(slot)

func _ensure_actor(actor: RocoEdgeCombatPresentationPetActor, asset_id: int, generation: int, action := "APPEAR", preparation := RocoEdgeGafBundle.PET_COMBAT, token := -1) -> MediaLoadResult:
	var key := _actor_key(actor)
	var resource_key := _resources.pet_bundle_key(asset_id, preparation)
	var bound_player: Node2D = _actors.get(key)
	if _is_player_bound_to(bound_player, resource_key) and _media(bound_player).supports_action(action): return MediaLoadResult.new(bound_player, "")
	var started := Time.get_ticks_usec()
	log_diagnostic("actor_prepare_started", {"actor": key, "assetId": asset_id, "scope": preparation})
	# Dynamic resource boundary: a bundle object on success or a String error.
	var bundle: Variant = await _resources.pet(asset_id, preparation)
	if bundle is String: return MediaLoadResult.new(null, bundle)
	var side := actor.side().kind()
	if generation != _generation or (token >= 0 and token != _tokens[side]): return MediaLoadResult.new(null, "演员资源请求已取消")
	var decoded := Time.get_ticks_usec()
	log_diagnostic("actor_download_completed", {"actor": key, "assetId": asset_id, "elapsedMs": (decoded - started) / 1000.0})
	var error := await _resources.textures(bundle)
	if not error.is_empty(): return MediaLoadResult.new(null, error)
	log_diagnostic("actor_textures_ready", {"actor": key, "assetId": asset_id, "uploadMs": (Time.get_ticks_usec() - decoded) / 1000.0})
	if generation != _generation or (token >= 0 and token != _tokens[side]): return MediaLoadResult.new(null, "演员资源请求已取消")
	bound_player = _actors.get(key)
	if _is_player_bound_to(bound_player, resource_key) and _media(bound_player).supports_action(action): return MediaLoadResult.new(bound_player, "")
	var existing: Node2D = _actors.get(key)
	var player: Node2D
	var deferred_released_key := ""
	var retired_actor_asset: RetiredActorAsset = null
	if existing != null:
		# The shared lane selected a new motion. Rebind this authored slot only
		# after its required scope is ready; retain the actor's scene identity.
		player = existing
		var existing_asset_id := int(_actor_assets.get(key, -1))
		if existing_asset_id > 0: retired_actor_asset = RetiredActorAsset.new(existing_asset_id)
		deferred_released_key = _release_player(player, true)
	else:
		var acquired: MediaLoadResult = _acquire(side, false, true)
		if not acquired.is_ok(): return acquired
		player = acquired.player
		deferred_released_key = acquired.released_resource_key
		retired_actor_asset = acquired.retired_actor_asset
	(player.get_node("HitFlash") as AnimationPlayer).stop()
	(player.get_node("HitFlash") as AnimationPlayer).play("RESET")
	if not _media(player).initialize_bundle(bundle, "Spirit", ""):
		_release_player(player, true)
		if retired_actor_asset != null and retired_actor_asset.asset_id != asset_id:
			_resources.retire_current_pet(retired_actor_asset.asset_id)
		_wake_released_resource(deferred_released_key)
		return MediaLoadResult.new(null, "GAF 拒绝演员资源 %d" % asset_id)
	var active_binding := _bind_active_resource(player, resource_key, bundle)
	if active_binding == null:
		_release_player(player, true)
		if retired_actor_asset != null and retired_actor_asset.asset_id != asset_id:
			_resources.retire_current_pet(retired_actor_asset.asset_id)
		_wake_released_resource(deferred_released_key)
		return MediaLoadResult.new(null, "无法登记演员资源绑定 %d" % asset_id)
	_actors[key] = player
	_actor_assets[key] = asset_id
	if retired_actor_asset != null and retired_actor_asset.asset_id != asset_id:
		_resources.retire_current_pet(retired_actor_asset.asset_id)
	_resources.retain_active_bundle_if_possible(player.get_instance_id(), active_binding.key, active_binding.token, bundle)
	_wake_released_resource(deferred_released_key)
	log_diagnostic("actor_initialized", {"actor": key, "assetId": asset_id, "scope": preparation, "totalMs": (Time.get_ticks_usec() - started) / 1000.0})
	if preparation != RocoEdgeGafBundle.PET_COMBAT: _resources.warm_combat_pet(asset_id)
	player.set_meta("presentation_name", "Actor_%s:%d:%d" % ["my" if side == RocoEdgeCombatPresentationSide.MY else "rival", actor.position(), actor.spirit_id()])
	if existing == null: _actor_completed[side] += 1
	if _active_serial == -1:
		preload_progress.emit(-1, "my", _actor_completed[0] + _actor_completed[1], 2)
	else:
		preload_progress.emit(_active_serial, "my" if side == RocoEdgeCombatPresentationSide.MY else "rival", mini(_actor_completed[side], _actor_totals[side]), _actor_totals[side])
	if _actor_completed[0] >= _actor_totals[0] and _actor_completed[1] >= _actor_totals[1]: preload_finished.emit(_active_serial)
	return MediaLoadResult.new(player, "")

func _ensure_effect(side: int, key: String, path: String, linkage: String, generation: int) -> MediaLoadResult:
	var bound_player: Node2D = _effects.get(key)
	if _is_player_bound_to(bound_player, path): return MediaLoadResult.new(bound_player, "")
	var side_name: String = "my" if side == RocoEdgeCombatPresentationSide.MY else "rival"
	var started_usec := Time.get_ticks_usec()
	log_diagnostic("effect_prepare_started", {"path": path, "key": key, "side": side_name})
	# Dynamic resource boundary: a bundle object on success or a String error.
	var bundle: Variant = await _resources.bundle(path)
	if bundle is String: return MediaLoadResult.new(null, bundle)
	if generation != _generation: return MediaLoadResult.new(null, "特效资源请求已取消")
	var decoded_usec := Time.get_ticks_usec()
	log_diagnostic("effect_download_completed", {"path": path, "key": key, "side": side_name, "elapsedMs": (decoded_usec - started_usec) / 1000.0})
	var error := await _resources.textures(bundle)
	if not error.is_empty(): return MediaLoadResult.new(null, error)
	log_diagnostic("effect_textures_ready", {"path": path, "key": key, "side": side_name, "uploadMs": (Time.get_ticks_usec() - decoded_usec) / 1000.0})
	if generation != _generation: return MediaLoadResult.new(null, "特效资源请求已取消")
	bound_player = _effects.get(key)
	if _is_player_bound_to(bound_player, path): return MediaLoadResult.new(bound_player, "")
	var acquired: MediaLoadResult = _acquire(side, true, true)
	if not acquired.is_ok(): return acquired
	var player := acquired.player
	if not _media(player).initialize_bundle(bundle, linkage, "Normal" if path.begins_with("gaf/skill/") else ""):
		_release_player(player, true)
		_wake_released_resource(acquired.released_resource_key)
		return MediaLoadResult.new(null, "GAF 拒绝特效资源 %s" % path)
	var active_binding := _bind_active_resource(player, path, bundle)
	if active_binding == null:
		_release_player(player, true)
		_wake_released_resource(acquired.released_resource_key)
		return MediaLoadResult.new(null, "无法登记特效资源绑定 %s" % path)
	_effects[key] = player
	_resources.retain_active_bundle_if_possible(player.get_instance_id(), active_binding.key, active_binding.token, bundle)
	_wake_released_resource(acquired.released_resource_key)
	log_diagnostic("effect_initialized", {"path": path, "key": key, "side": side_name, "totalMs": (Time.get_ticks_usec() - started_usec) / 1000.0})
	player.set_meta("presentation_name", "%s_%s:%d" % ["BallEffect" if path.begins_with("gaf/effect/") else "SharedEffect" if path.begins_with("gaf/buff/") else "Effect", "my" if side == RocoEdgeCombatPresentationSide.MY else "rival", int(key.get_slice(":", 2))])
	return MediaLoadResult.new(player, "")

func _acquire(side: int, effect: bool, defer_resource_wake: bool = false) -> MediaLoadResult:
	var slots: Array[Node2D] = _effect_slots[side].nodes if effect else _actor_slots[side].nodes
	var owners: Dictionary[String, Node2D] = _effects if effect else _actors
	for player: Node2D in slots:
		if not owners.values().has(player):
			var released_key := _release_player(player, defer_resource_wake)
			return MediaLoadResult.new(player, "", released_key)
	for key: String in owners.keys():
		var player: Node2D = owners[key]
		if slots.has(player) and not player.is_visible_in_tree():
			var retired_actor_asset: RetiredActorAsset = null
			var released_actor_asset_id := int(_actor_assets.get(key, -1)) if not effect else -1
			if released_actor_asset_id > 0: retired_actor_asset = RetiredActorAsset.new(released_actor_asset_id)
			owners.erase(key)
			if not effect: _actor_assets.erase(key)
			var released_key := _release_player(player, defer_resource_wake)
			return MediaLoadResult.new(player, "", released_key, retired_actor_asset)
	return MediaLoadResult.new(null, "场景预置的媒体槽位容量不足")

func _has_owned_resource_binding(player: Node2D) -> bool:
	return player != null and is_instance_valid(player) and _active_resource_bindings.has(player.get_instance_id())

func _active_binding_key(player: Node2D) -> String:
	if not _has_owned_resource_binding(player): return ""
	var binding: ActiveResourceBinding = _active_resource_bindings[player.get_instance_id()]
	return binding.key

func _is_player_bound_to(player: Node2D, resource_key: String) -> bool:
	return not resource_key.is_empty() and _active_binding_key(player) == resource_key

func _bind_active_resource(player: Node2D, resource_key: String, bundle: Object) -> ActiveResourceBinding:
	if player == null or not is_instance_valid(player) or resource_key.is_empty():
		push_error("Cannot register an empty active GAF player resource binding")
		return null
	var owner_id := player.get_instance_id()
	var existing: ActiveResourceBinding = _active_resource_bindings.get(owner_id)
	if existing != null and existing.key != resource_key:
		push_error("Authored GAF player retained a different active resource binding during initialization")
		return null
	var token := _resources.bind_active_bundle_key(owner_id, resource_key, bundle)
	if token <= 0: return null
	var binding := ActiveResourceBinding.new(resource_key, token)
	_active_resource_bindings[owner_id] = binding
	return binding

func _wake_released_resource(resource_key: String) -> void:
	_resources.media_consumer_changed(not resource_key.is_empty(), resource_key)

func _release_player(player: Node2D, defer_resource_wake: bool = false) -> String:
	(player.get_node("HitFlash") as AnimationPlayer).stop()
	(player.get_node("HitFlash") as AnimationPlayer).play("RESET")
	_media(player).clear_hit_flash()
	player.z_index = 0
	_media(player).stop()
	player.hide()
	var owner_id := player.get_instance_id()
	var binding: ActiveResourceBinding = _active_resource_bindings.get(owner_id)
	var released_key := ""
	if binding != null:
		_active_resource_bindings.erase(owner_id)
		if _resources.unbind_active_bundle_key(owner_id, binding.key, binding.token):
			released_key = binding.key
	_media(player).reset_asset()
	if not defer_resource_wake: _wake_released_resource(released_key)
	return released_key

func _release_retired_resource_bindings() -> void:
	if _snapshot == null: return
	var stage := _snapshot.projection().stage()
	var slots: Array[RocoEdgeCombatPlaybackStageSlot] = [stage.my(), stage.rival()]
	var lanes: Array[RocoEdgeCombatPlaybackPetState] = [_snapshot.lanes().my_pet(), _snapshot.lanes().rival_pet()]
	var current: Dictionary[String, bool] = {}
	for side: int in range(slots.size()):
		var slot := slots[side]
		if slot.kind() == RocoEdgeCombatPlaybackStageSlot.OCCUPIED:
			current[_actor_key(slot.occupied_payload().actor())] = true
		elif slot.kind() == RocoEdgeCombatPlaybackStageSlot.VACANT:
			# Legacy plans may lack an initial stage identity. Their selected
			# nonblank lane still owns its resource while it is being prepared.
			var lane := lanes[side]
			if lane.rendered_actor() != null and lane.motion().kind() != RocoEdgeCombatPlaybackMotion.BLANK:
				current[_actor_key(lane.rendered_actor())] = true
	for key: String in _actors.keys():
		var player: Node2D = _actors[key]
		if current.has(key) or player.visible or not _actor_assets.has(key): continue
		var retained_by_operation := false
		for operation: MediaOperation in _operations:
			if operation.player == player:
				retained_by_operation = true
				break
		if retained_by_operation or not _media(player).supports_action("IDLE"): continue
		# A completed withdrawal can settle after the replacement has occupied
		# the stage. Both stages retire the old binding; pending receipts do not.
		var retired_asset_id := int(_actor_assets.get(key, -1))
		var released_key := _release_player(player, true)
		if retired_asset_id > 0: _resources.retire_current_pet(retired_asset_id)
		_wake_released_resource(released_key)

func _release_inactive_resource_bindings(stage: RocoEdgeCombatPresentationStageSnapshot) -> void:
	# A hidden, retired actor must not keep a full bundle outside the host's LRU.
	# Keep its authored slot identity, and retain the current/visible actors.
	var current: Dictionary[String, bool] = {}
	var slots: Array[RocoEdgeCombatPresentationStageSlot] = [stage.my(), stage.rival()]
	for slot: RocoEdgeCombatPresentationStageSlot in slots:
		if slot.kind() == RocoEdgeCombatPresentationStageSlot.OCCUPIED:
			current[_actor_key(slot.occupied_payload().actor())] = true
	for key: String in _actors.keys():
		var player: Node2D = _actors[key]
		if current.has(key) or player.visible or not _actor_assets.has(key): continue
		var retired_asset_id := int(_actor_assets.get(key, -1))
		var released_key := _release_player(player, true)
		if retired_asset_id > 0: _resources.retire_current_pet(retired_asset_id)
		_actor_assets.erase(key)
		_wake_released_resource(released_key)
	# Previous effect cues were retired by _release_execution. Their cached
	# bundles can be rebound cheaply; idle scene slots do not own past effects.
	var released_effect_keys: Array[String] = []
	for player: Node2D in _effects.values():
		var released_key := _release_player(player, true)
		if not released_key.is_empty() and not released_effect_keys.has(released_key): released_effect_keys.append(released_key)
	_effects.clear()
	for released_key: String in released_effect_keys: _wake_released_resource(released_key)

func _start_once(player: Node2D, action: String) -> bool:
	if _media(player).supports_finite_action(action): return _media(player).play_action(action)
	if _media(player).supports_cycle_action(action): return _media(player).play_cycle(action)
	return false

func _start_until(player: Node2D, action: String, complete: String) -> bool:
	return _media(player).play_until_milestone(action, complete) if not complete.is_empty() else _start_once(player, action)

func _play_auxiliary(player: Node2D, asset_id: int, action: String, generation: int) -> String:
	var operation := _begin_operation(player, -1, action, generation)
	if operation == null: return "场景的媒体等待计时器容量不足"
	operation.profile = RocoEdgeCombatPlaybackEffectProfile.CAPTURE
	var unresolved := _bind_milestones(operation, asset_id)
	if not unresolved.is_empty():
		_finish_operation(operation)
		return unresolved
	player.show()
	if not _start_until(player, action, operation.milestones.complete):
		_finish_operation(operation)
		return "换宠球拒绝 %s" % action
	if not operation.start(): _finish_operation(operation); return "换宠球缺少播放回执"
	var error := await _wait_operation(operation)
	if generation == _generation: player.hide()
	_finish_operation(operation)
	return error

func _wait_release(operation: MediaOperation, event: int) -> String:
	while operation.generation == _generation and not operation.is_expired():
		if operation.emitted.has(event): return ""
		if operation.receipt.is_settled(): return "GAF %s 在起手事件前停止：%s" % [operation.action, operation.receipt.outcome_label()]
		await media_progress
	return "起手媒体已取消" if operation.generation != _generation else "GAF %s 等待起手事件超时" % operation.action

func _wait_operation(operation: MediaOperation) -> String:
	while operation.generation == _generation and not operation.is_expired():
		if operation.receipt.is_settled() and (operation.has_presented_frame() or operation.receipt.outcome() != RocoEdgeGafPlaybackReceipt.COMPLETED):
			break
		await media_progress
	if operation.generation != _generation: return "媒体请求已取消"
	if operation.is_expired(): return "媒体动作 %s 等待绘制回执超时" % operation.action
	if operation.receipt.outcome() != RocoEdgeGafPlaybackReceipt.COMPLETED: return "GAF %s 未完成：%s" % [operation.action, operation.receipt.outcome_label()]
	return ""

func _actor_key(actor: RocoEdgeCombatPresentationPetActor) -> String:
	return "%d:%d:%d" % [actor.side().kind(), actor.position(), actor.spirit_id()]

func _apply_actor_display_order(order: RocoEdgeCombatActorDisplayOrder) -> void:
	_reset_actor_slot_relative_z()
	var my_base := int(_actor_base_z.get(RocoEdgeCombatPresentationSide.MY, 0))
	var rival_base := int(_actor_base_z.get(RocoEdgeCombatPresentationSide.RIVAL, 0))
	# Rust's back-to-front value is the only front-order authority. The back
	# group stays at its configured anchor depth; the front group receives rank 1.
	match order.kind():
		RocoEdgeCombatActorDisplayOrder.MY_BEHIND_RIVAL:
			_set_actor_group_z(RocoEdgeCombatPresentationSide.MY, my_base)
			_set_actor_group_z(RocoEdgeCombatPresentationSide.RIVAL, rival_base + 1)
		RocoEdgeCombatActorDisplayOrder.RIVAL_BEHIND_MY:
			_set_actor_group_z(RocoEdgeCombatPresentationSide.MY, my_base + 1)
			_set_actor_group_z(RocoEdgeCombatPresentationSide.RIVAL, rival_base)
		_:
			_restore_actor_group_z()

func _set_actor_group_z(side: int, value: int) -> void:
	var group: Node2D = _actor_groups.get(side)
	if group != null and group.z_index != value:
		group.z_index = value

func _restore_actor_group_z() -> void:
	for side: int in [RocoEdgeCombatPresentationSide.MY, RocoEdgeCombatPresentationSide.RIVAL]:
		_set_actor_group_z(side, int(_actor_base_z.get(side, 0)))

func _reset_actor_slot_relative_z() -> void:
	for side: int in _actor_slots:
		for player: Node2D in _actor_slots[side].nodes:
			if player.z_index != 0:
				player.z_index = 0

func _visible_actor(side: int) -> Node2D:
	for player: Node2D in _actor_slots[side].nodes:
		if player.is_visible_in_tree(): return player
	return null

func _clear_players() -> void:
	var released_keys: Array[String] = []
	for side: int in _actor_slots:
		for player: Node2D in _actor_slots[side].nodes + _effect_slots[side].nodes:
			var released_key := _release_player(player, true)
			if not released_key.is_empty() and not released_keys.has(released_key): released_keys.append(released_key)
	for released_key: String in released_keys: _wake_released_resource(released_key)
	# A cleared/reset view has no source order; COMPLETE snapshots do not call
	# this path and keep their last Rust-projected ordering.
	_restore_actor_group_z()
	_actors.clear()
	_actor_assets.clear()
	_effects.clear()
	_cancel_feedback_frame()
	_feedback_wait.stop()
	_scheduled_feedback.clear()
	if _feedback_pool != null: _feedback_pool.release_all()
	_feedback_ids.clear()
