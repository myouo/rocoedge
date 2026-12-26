extends Node2D
class_name RocoEdgeOfficialPetPreview

signal load_failed(message: String)

const MAX_CACHED_PREVIEW_PIXELS := 64 * 1024 * 1024

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _catalog: RocoEdgeOfficialCatalog
var _request_id := 0
var _waiting_for_capacity := false
var _spirit_id := 0
var _player: RocoEdgeGafPlayer = null
var _uploading_bundle: RocoEdgeGafBundle
var _upload: RocoEdgeMediaUpload
var _upload_wakeup := Callable()
@onready var _upload_deadline: Timer = $UploadDeadline
enum Placement { BAG, STORAGE, SPIRIT_BOOK, SUIT_BAY, FIX_TEMPER }
var _placement := Placement.BAG

# CurrentSpirit + SpiritMcLoader / SpiritMcLoaderComponent, H5 1600x900.
# A dedicated idle is nested under the same container transform as Spirit.
const BAG_ANCHOR := Vector2(616, 424)
const STORAGE_ANCHOR := Vector2(450, 450)

## The 图鉴 detail page normalises the idol to this height -- `SpiritIcon.confLoadComplete`
## scales the clip by `_size / clip.height` -- and stands it on the slot the scene authored.
const SPIRIT_BOOK_HEIGHT := 100.0
## The 商店's suit bay mounts `getSpiritIdel(id, false, 200)`: the clip is normalised to 200 tall
## and stands on the `res` container's (140, 220) point, which is where the scene authored the
## node. Same measurement as the book, its own height.
const SUIT_BAY_HEIGHT := 200.0
## How many frames of the idle are unioned to find the clip's box. The clip is sampled rather
## than measured once because a Flash clip's own bounds are a static figure the player does not
## publish, and an idle's first frames are a pose rather than its whole extent.
const SPIRIT_BOOK_MEASURE_FRAMES := 12

func configure_placement(value: Placement) -> void:
	_placement = value
	if value == Placement.FIX_TEMPER:
		# The FixTemper scene authors this preview on its own ctlSp slot, so the
		# node keeps the slot's origin and only the player offset is applied.
		position = Vector2.ZERO
	elif value != Placement.SPIRIT_BOOK and value != Placement.SUIT_BAY:
		position = STORAGE_ANCHOR if value == Placement.STORAGE else BAG_ANCHOR
	if _player != null: _apply_player_placement(_player)


func _apply_player_placement(player: RocoEdgeGafPlayer) -> void:
	if _placement == Placement.SPIRIT_BOOK or _placement == Placement.SUIT_BAY:
		# Both slots are the scene's: the node is authored at the slot's own bottom centre, so
		# there is no anchor to write and the measured box hangs off it instead.
		_place_portrait(player)
		return
	var container_scale := 1.0 if _placement == Placement.STORAGE else 0.8
	var container_offset := Vector2(-1240, -400) if _placement == Placement.STORAGE else Vector2(-1000, -360)
	# Preview-idle pack entries come from the official preview SWF, whose
	# registration point is source-preview based like a dedicated idle. Use the
	# dedicated slot offset for placement while keeping the ordinary Spirit/IDLE
	# linkage that the pack entry actually carries.
	var dedicated_slot := _dedicated_idle or _preview_idle
	var idle_offset := Vector2(1006, 160) if dedicated_slot else Vector2.ZERO
	player.position = container_offset + idle_offset * container_scale
	player.scale = Vector2.ONE * container_scale * (1.22 if dedicated_slot else 1.0)

var _dedicated_idle := false
var _preview_idle := false
var _portrait_frames := 0
var _portrait_sampled := false
var _portrait_bounds := Rect2()
var _cache_key := ""
var _pending_bundle: RocoEdgeGafBundle
var _bundles: Dictionary[String, RocoEdgeGafBundle] = {}
var _bundle_use: Dictionary[String, int] = {}
var _use_order := 0


func _ready() -> void:
	visibility_changed.connect(_show_pending_bundle)
	$PetAnimation.playback_failed.connect(_on_playback_failed, CONNECT_DEFERRED)
	set_process(false)

func _on_playback_failed(failure: RocoEdgeGafPlaybackFailure) -> void:
	if _player == null or not _player.matches_failure(failure): return
	var message := str(failure.message())
	_clear_player()
	load_failed.emit("宠物预览播放失败：%s" % message)


func bind(runtime_host: Variant, catalog: RocoEdgeOfficialCatalog) -> void:
	# Both inputs are part of the binding: a preview that has never had a host still
	# needs the catalog, and binding "no host" to it is how a host-less run gets one.
	if _host == runtime_host and _catalog == catalog:
		return
	if is_instance_valid(_host) and _request_id > 0:
		_host.cancel_gaf_bundle_request(_request_id)
	_binding.disconnect_all()
	_clear_player()
	_spirit_id = 0
	_cache_key = ""
	_dedicated_idle = false
	_preview_idle = false
	_bundles.clear()
	_bundle_use.clear()
	_catalog = catalog
	_request_id = 0
	_waiting_for_capacity = false
	_pending_bundle = null
	_host = runtime_host
	if _host != null:
		_binding.connect_to(_host, &"gaf_bundle_ready", _on_bundle_ready)
		_binding.connect_to(_host, &"gaf_bundle_failed", _on_bundle_failed)
		_binding.connect_to(_host, &"asset_request_slot_available", _resume_resource_intent)
		_binding.connect_to(_host, &"host_state_changed", _on_host_phase_changed, CONNECT_DEFERRED)

func _on_host_phase_changed(phase: int, _detail: String) -> void:
	if phase == RocoEdgeHostPhase.READY:
		if _spirit_id > 0 and is_visible_in_tree() and _player == null and _request_id == 0:
			_waiting_for_capacity = false
			show_pet(_spirit_id)
	elif phase in [
		RocoEdgeHostPhase.STOPPING, RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.BOOTSTRAP_FAILED, RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]:
		if _request_id > 0: _host.cancel_gaf_bundle_request(_request_id)
		_request_id = 0
		_waiting_for_capacity = false
		_pending_bundle = null
		_clear_player()


func show_pet(spirit_id: int) -> void:
	if spirit_id == _spirit_id and (_player != null or _request_id > 0 or _pending_bundle != null or _uploading_bundle != null or _waiting_for_capacity): return
	_waiting_for_capacity = false
	if _request_id > 0 and _host != null:
		_host.cancel_gaf_bundle_request(_request_id)
	_spirit_id = spirit_id
	# Runtime selects the live idle resource. Offline fixtures keep the ordinary
	# authored placement; no local table decides production resource routing.
	_dedicated_idle = false
	_preview_idle = false
	_cache_key = str(spirit_id)
	_request_id = 0
	_pending_bundle = null
	_clear_player()
	if spirit_id <= 0: return
	if _shared_cache() and not is_visible_in_tree(): return
	if _host == null:
		var fixture := RocoEdgeOfficialRemoteImage.fixture_gaf_bundle(spirit_id)
		if fixture != null:
			_create_player(fixture.bytes, fixture.textures)
		return
	var cached: RocoEdgeGafBundle = _cached_bundle(_cache_key)
	if cached != null and cached.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_FAILED:
		_erase_cached_bundle(_cache_key)
		_bundle_use.erase(_cache_key)
	elif cached != null:
		_touch_bundle(_cache_key)
		_display_bundle(cached)
		return
	_waiting_for_capacity = true
	_resume_resource_intent()

func _resume_resource_intent() -> void:
	if not _waiting_for_capacity or _host == null or _spirit_id <= 0 or not is_visible_in_tree(): return
	if not _host.can_schedule_gaf_bundle(): return
	_waiting_for_capacity = false
	_request_id = int(_host.allocate_asset_request_id())
	var accepted := false
	if _request_id > 0:
		accepted = _host.cache_gaf_pet_preview_bundle(_request_id, _spirit_id)
	if not accepted:
		_waiting_for_capacity = _request_id > 0 and not _host.can_schedule_gaf_bundle()
		_request_id = 0
		if not _waiting_for_capacity: load_failed.emit("宠物预览资源请求失败")

func _on_bundle_ready(request_id: int, _model_path: String, bundle: RocoEdgeGafBundle) -> void:
	if request_id <= 0 or request_id != _request_id: return
	_request_id = 0
	if bundle.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_FAILED:
		_reject_upload(bundle)
		return
	if not is_visible_in_tree():
		if bundle.pixel_count() <= MAX_CACHED_PREVIEW_PIXELS:
			if not _shared_cache(): _pending_bundle = bundle
			_store_bundle(_cache_key, bundle)
		return
	# A synchronous upload or bind failure can notify a listener that clears
	# or retargets this slot. Never publish the old bundle after that callback.
	_store_bundle(_cache_key, bundle)
	_display_bundle(bundle)


func _show_pending_bundle() -> void:
	if not is_visible_in_tree():
		if _shared_cache():
			_waiting_for_capacity = false
			if _request_id > 0:
				_host.cancel_gaf_bundle_request(_request_id)
				_request_id = 0
			_clear_player()
			_pending_bundle = null
		return
	if _pending_bundle == null:
		if _spirit_id > 0 and _player == null:
			show_pet(_spirit_id)
		return
	var bundle := _pending_bundle
	_pending_bundle = null
	_display_bundle(bundle)


func _display_bundle(bundle: RocoEdgeGafBundle) -> void:
	_clear_player()
	# A warm binding performs no upload and must not wait behind this frame's
	# spent budget or another consumer's pending priority.
	if bundle.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_READY:
		_bind_prepared_bundle(bundle)
		return
	_uploading_bundle = bundle
	_upload = _host.open_media_upload(RocoEdgeMediaUpload.INTERACTIVE)
	_upload_deadline.start(60.0)
	_prepare_preview_bundle()


func _release_upload() -> void:
	if _upload_wakeup.is_valid() and is_inside_tree():
		var frame := get_tree().process_frame
		if frame.is_connected(_upload_wakeup):
			frame.disconnect(_upload_wakeup)
	_upload_wakeup = Callable()
	if _upload != null: _upload.release()
	_upload = null
	_uploading_bundle = null
	if _upload_deadline != null: _upload_deadline.stop()


func _prepare_preview_bundle() -> void:
	var bundle := _uploading_bundle
	if bundle == null: return
	if not is_visible_in_tree():
		_release_upload()
		if not _shared_cache():
			_pending_bundle = bundle
		return
	# Another consumer can settle a shared upload while this one waits behind
	# a required battle upload, or the bundle may already be ready when a
	# minimized/0-FPS window resumes. Check terminal status before the deadline.
	match bundle.texture_upload_status():
		RocoEdgeGafBundle.TEXTURES_FAILED:
			_reject_upload(bundle)
			return
		RocoEdgeGafBundle.TEXTURES_READY:
			_release_upload()
			_bind_prepared_bundle(bundle)
			return
	if _upload_deadline.is_stopped():
		_clear_player()
		load_failed.emit("宠物预览纹理准备超时")
		return
	var progressed := false
	while _upload.admit(Engine.get_process_frames(), bundle.next_atlas_byte_size()):
		var status := bundle.upload_next_atlas()
		if status == RocoEdgeGafBundle.TEXTURES_FAILED:
			_reject_upload(bundle)
			return
		if status == RocoEdgeGafBundle.TEXTURES_READY:
			_release_upload()
			_bind_prepared_bundle(bundle)
			return
		progressed = true
	if progressed:
		# Restarting the deadline tracks stalled progress rather than penalizing
		# a window whose frame cadence is currently throttled.
		_upload_deadline.start(60.0)
	# Retire this exact wake-up on hide/rebind. A blocked preview must not
	# retain its bundle in a suspended coroutine after its owner has changed.
	_upload_wakeup = _resume_preview_upload.bind(_upload.get_instance_id())
	get_tree().process_frame.connect(_upload_wakeup, CONNECT_ONE_SHOT)


func _reject_upload(bundle: RocoEdgeGafBundle) -> void:
	var message := str(bundle.texture_upload_error())
	_clear_player()
	# The native cache already drops an unusable entry on lookup. Never
	# evict a newer successful replacement for this same pet.
	if _cached_bundle(_cache_key) == bundle:
		_erase_cached_bundle(_cache_key)
		_bundle_use.erase(_cache_key)
	load_failed.emit("宠物预览纹理准备失败：%s" % message)


func _resume_preview_upload(upload_id: int) -> void:
	if _upload == null or _upload.get_instance_id() != upload_id: return
	_upload_wakeup = Callable()
	_prepare_preview_bundle()


func _bind_prepared_bundle(bundle: RocoEdgeGafBundle) -> void:
	_dedicated_idle = bundle.is_dedicated_idle()
	_preview_idle = bundle.is_preview_idle()
	var player := get_node("PetAnimation") as RocoEdgeGafPlayer
	player.reset_asset()
	_player = player
	var accepted := player.initialize_bundle(
		bundle,
		"rootTimeline" if _dedicated_idle else "Spirit",
		""
	)
	if accepted:
		_on_initialized(true, "", player)
	else:
		_clear_player()
		_erase_cached_bundle(_cache_key)
		_bundle_use.erase(_cache_key)
		load_failed.emit("宠物预览播放器拒绝资源")


func _shared_cache() -> bool:
	return is_instance_valid(_host) and _host.has_method("retained_gaf_bundle")

func _cached_bundle(key: String) -> RocoEdgeGafBundle:
	return _host.retained_gaf_bundle("preview:" + key) if _shared_cache() else _bundles.get(key)

func _erase_cached_bundle(key: String) -> void:
	if _shared_cache(): _host.release_gaf_bundle("preview:" + key)
	else: _bundles.erase(key)

func _touch_bundle(key: String) -> void:
	if _shared_cache(): return
	_use_order += 1
	_bundle_use[key] = _use_order


func _store_bundle(key: String, bundle: RocoEdgeGafBundle) -> void:
	if _shared_cache():
		_host.retain_gaf_bundle("preview:" + key, bundle)
		return
	if bundle.pixel_count() > MAX_CACHED_PREVIEW_PIXELS:
		return
	_bundles[key] = bundle
	_touch_bundle(key)
	var pixels := 0
	for cached: RocoEdgeGafBundle in _bundles.values():
		pixels += cached.pixel_count()
	while _bundles.size() > 2 or pixels > MAX_CACHED_PREVIEW_PIXELS:
		var oldest_key := ""
		for candidate: String in _bundles:
			if candidate != key and (oldest_key.is_empty() or int(_bundle_use[candidate]) < int(_bundle_use[oldest_key])):
				oldest_key = candidate
		if oldest_key.is_empty():
			break
		pixels -= _bundles[oldest_key].pixel_count()
		_bundles.erase(oldest_key)
		_bundle_use.erase(oldest_key)


func _on_bundle_failed(request_id: int, _model_path: String, error: RocoEdgeRuntimeError) -> void:
	if request_id > 0 and request_id == _request_id:
		_request_id = 0
		load_failed.emit("宠物预览加载失败：%s" % error.message())


func _create_player(bytes: PackedByteArray,
		textures: Dictionary[int, Texture2D]) -> void:
	if bytes.is_empty():
		load_failed.emit("宠物预览模型为空")
		return
	var player := get_node("PetAnimation") as RocoEdgeGafPlayer
	player.reset_asset()
	_player = player
	var accepted: bool = player.initialize_binary_fixture(bytes, textures, "rootTimeline" if _dedicated_idle else "Spirit", "PREVIEW_IDLE" if _dedicated_idle else "")
	_on_initialized(accepted, "离线宠物模型无法初始化" if not accepted else "", player)


func _on_initialized(success: bool, error: String, player: RocoEdgeGafPlayer) -> void:
	if player != _player: return
	if not success:
		_clear_player()
		load_failed.emit("宠物预览播放失败：%s" % error)
		return
	player.visible = true
	if _placement == Placement.SPIRIT_BOOK or _placement == Placement.SUIT_BAY:
		_begin_portrait_measurement(player)
	else:
		_apply_player_placement(player)
	if not player.play_loop("PREVIEW_IDLE" if _dedicated_idle else "IDLE"):
		_clear_player()
		_erase_cached_bundle(_cache_key)
		_bundle_use.erase(_cache_key)
		load_failed.emit("宠物预览缺少待机动画")


## The 图鉴 detail page stands the species' idle clip on the slot the scene authored,
## normalised to `SPIRIT_BOOK_HEIGHT` tall and centred on it. The clip's box is per species and
## is in no constant -- the archived fixture's idle draws 313 units tall and a dedicated
## idle's 400 -- so the port measures the clip it is showing rather than scaling all of them
## by a number that would fit exactly one.
##
## The measurement needs the clip to be playing, and `RocoEdgeGafPlayer` only ticks a clip that
## is visible in the tree, so the player is made transparent for the first frames instead of
## hidden: a transparent clip ticks and is laid out exactly as a visible one is.
func _begin_portrait_measurement(player: RocoEdgeGafPlayer) -> void:
	_portrait_frames = SPIRIT_BOOK_MEASURE_FRAMES
	_portrait_sampled = false
	_portrait_bounds = Rect2()
	player.modulate.a = 0.0
	set_process(true)


func _process(_delta: float) -> void:
	if _portrait_frames <= 0:
		return
	if _player == null or not is_instance_valid(_player):
		_portrait_frames = 0
		set_process(false)
		return
	var rect := _player.content_bounds()
	if rect.size != Vector2.ZERO:
		_portrait_bounds = _portrait_bounds.merge(rect) if _portrait_sampled else rect
		_portrait_sampled = true
	_portrait_frames -= 1
	if _portrait_frames > 0:
		return
	set_process(false)
	_player.modulate.a = 1.0
	_place_portrait(_player)


func _place_portrait(player: RocoEdgeGafPlayer) -> void:
	if not _portrait_sampled or _portrait_bounds.size.y <= 0.0:
		return
	var height := SUIT_BAY_HEIGHT if _placement == Placement.SUIT_BAY else SPIRIT_BOOK_HEIGHT
	var fit := height / _portrait_bounds.size.y
	player.scale = Vector2.ONE * fit
	player.position = -Vector2(_portrait_bounds.get_center().x, _portrait_bounds.end.y) * fit


## Drop the portrait and whatever it was waiting on. A shop bay reuses one node across a whole
## shelf and a page turn, so a slot that stops naming a pet has to stop holding the last one.
func clear_pose() -> void:
	_waiting_for_capacity = false
	if _request_id > 0 and is_instance_valid(_host):
		_host.cancel_gaf_bundle_request(_request_id)
	_request_id = 0
	_spirit_id = 0
	_cache_key = ""
	_pending_bundle = null
	_clear_player()


func _clear_player() -> void:
	_release_upload()
	_portrait_frames = 0
	_portrait_sampled = false
	set_process(false)
	if _player != null and is_instance_valid(_player):
		_player.modulate.a = 1.0
		_player.stop()
		_player.reset_asset()
		_player.hide()
	_player = null


func _exit_tree() -> void:
	bind(null, _catalog)
	_clear_player()
	_pending_bundle = null
	_bundles.clear()
	_bundle_use.clear()
