extends RefCounted
class_name RocoEdgeCombatGafResourceTypes

## Data classes shared by the combat GAF resource owner and its collaborators.
## They carry construction and field ownership only; behavior stays with the
## single mutable owner of each container.

const SHARED_EFFECTS_PATH := "gaf/buff/buffEffects/buffEffects.gaf.bin"

## Canonical cache-key formats for plan-managed GAF resources. The resource
## facade and the warm planner both map ids to keys through these functions, so
## the plan's id-only lists can never drift from the keys it admits.

static func pet_key(asset_id: int, preparation: int) -> String:
	var base := "h5-pet:%d" % asset_id
	match preparation:
		RocoEdgeGafBundle.PET_OPENING: return base + ":opening"
		RocoEdgeGafBundle.PET_SWITCH: return base + ":switch"
		RocoEdgeGafBundle.PET_IDLE: return base + ":idle"
	return base

static func skill_path(asset_id: int) -> String:
	return "gaf/skill/%d/%d.gaf.bin" % [asset_id, asset_id]

static func ball_path(asset_id: int) -> String:
	return "gaf/effect/%d/%d.gaf.bin" % [asset_id, asset_id]

## True only for a full pet bundle key (no preparation suffix).
static func is_full_pet_key(key: String) -> bool:
	return key.begins_with("h5-pet:") and key.trim_prefix("h5-pet:").find(":") < 0

class ReplayWarmIntent:
	extends RefCounted
	var kind: int
	var asset_id: int
	var first_position: int

	func _init(
		intent_kind: int,
		intent_asset_id: int,
		intent_first_position: int
	) -> void:
		kind = intent_kind
		asset_id = intent_asset_id
		first_position = intent_first_position

## One same-key resource flight. Optional cache refusal transfers its decoded
## bundle only while required waiters are registered; no persistent side cache.
class ResourceLoad:
	extends RefCounted
	var key: String
	var bundle: Object
	var error := ""
	var settled := false
	var generation: int
	var required_waiters := 0
	var committed_pet_consumer := false

	func _init(load_key: String, load_generation: int) -> void:
		key = load_key
		generation = load_generation

class TextureLoad:
	extends RefCounted
	var bundle: RocoEdgeGafBundle
	var timer: Timer
	var generation: int
	var required: bool
	var upload: RocoEdgeMediaUpload
	var settled := false
	var error := ""

	func _init(
		load_bundle: RocoEdgeGafBundle,
		load_timer: Timer,
		load_generation: int,
		load_required: bool,
		load_upload: RocoEdgeMediaUpload
	) -> void:
		bundle = load_bundle
		timer = load_timer
		generation = load_generation
		required = load_required
		upload = load_upload

class SharedEffectWarmJoin:
	extends RefCounted
	var generation: int
	var bundle_ref: WeakRef = null

	func _init(join_generation: int, bundle: Object = null) -> void:
		generation = join_generation
		if bundle != null: bundle_ref = weakref(bundle)

## Persistent optional common-ball intent; this value owns no bundle reference.
class CommonBallWarmIntent:
	extends RefCounted
	var asset_id: int
	var key: String

	func _init(source_asset_id: int) -> void:
		asset_id = source_asset_id
		key = "gaf/effect/%d/%d.gaf.bin" % [asset_id, asset_id]

class AppliedForecast:
	extends RefCounted
	var forecast: RocoEdgeCombatResourceForecast
	var prepare_full: bool
	var priority_pet_ids: Array[int]
	var uses_ordered_intents: bool
	var common_ball_intent: CommonBallWarmIntent

	func _init(
		applied_forecast: RocoEdgeCombatResourceForecast,
		applied_prepare_full: bool,
		applied_priority_pet_ids: Array[int],
		applied_uses_ordered_intents: bool = false,
		applied_common_ball_intent: CommonBallWarmIntent = null
	) -> void:
		forecast = applied_forecast
		prepare_full = applied_prepare_full
		priority_pet_ids = applied_priority_pet_ids.duplicate()
		uses_ordered_intents = applied_uses_ordered_intents
		common_ball_intent = applied_common_ball_intent

class ActiveBundleBinding:
	extends RefCounted
	var key: String
	var token: int
	var generation: int
	var bundle_ref: WeakRef = null

	func _init(
		binding_key: String,
		binding_token: int,
		binding_generation: int,
		active_bundle: Object = null
	) -> void:
		key = binding_key
		token = binding_token
		generation = binding_generation
		if active_bundle != null: bundle_ref = weakref(active_bundle)

## One host request in flight. The manager keys these by the host-issued request
## id. A warm request may attach one same-key ResourceLoad for required callers,
class PendingBundleRequest:
	extends RefCounted
	var request_id: int
	var host: Variant  # dynamic: duck-typed runtime host seam.
	var generation: int
	var timer: Timer
	var warming_key := ""
	var load: ResourceLoad

	func _init(
		pending_request_id: int,
		pending_host: Variant,
		pending_generation: int,
		pending_timer: Timer
	) -> void:
		request_id = pending_request_id
		host = pending_host
		generation = pending_generation
		timer = pending_timer

## What a host bundle request settled with: a bundle, an error, or neither.
class BundleRequestResult:
	extends RefCounted
	var bundle: Variant  # dynamic: native bundle, fixture bundle, or null.
	var error: String
	## User/view cancellation, not a terminal load failure: settle the joined
	## load but never record the key as permanently unwarmable.
	var cancelled := false

	func _init(result_bundle: Variant, result_error: String) -> void:
		bundle = result_bundle
		error = result_error

## Required work owns its existing request timer while waiting for host
## capacity. The queue is bounded by those authored timers and the same deadline.
class RequiredBundleIntent:
	extends RefCounted
	var request_id: int
	var path: String
	var pet_id: int
	var preparation: int
	func _init(id: int, resource_path: String, actor_id: int, scope: int) -> void:
		request_id = id
		path = resource_path
		pet_id = actor_id
		preparation = scope
