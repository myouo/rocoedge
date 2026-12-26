# lifecycle-exempt: pixels, data — the asset adapter: decoding a texture at runtime is this port's
# whole job, and so is reading the archived fixtures a host-less showcase falls back to. Every
# other archive read in Scripts/ is either waived on its own file or has been routed here.
extends TextureRect
class_name RocoEdgeOfficialRemoteImage

signal load_finished
signal load_failed(message: String)

## Read-only readiness for a containing view's atomic reveal. A terminal
## failure is settled too; its existing error/explicit retry stay on this port.
func is_preparation_pending() -> bool:
	if _host == null: return false # Host-less metadata previews own no preparation job.
	if _same_key(_failed_key, _key): return false
	return _request_id > 0 or _waiting_for_slot or not _pending_path.is_empty() or _uploading_image or _prepared_upload_pending()


## A resumed failure keeps its fallback visible while the retry is in flight.
## The prepared image still has to replace that fallback when it arrives, so
## the upload gate cannot require an empty `texture`.
func _prepared_upload_pending() -> bool:
	return _prepared_image != null and (texture == null or _showing_fallback)

## The stand-in artwork a host-less run shows where a downloaded icon would go.
const PLACEHOLDER_ICON := "res://Assets/Official/PetPreview/icon.png"
## The fixture spirit a host-less run previews, and the archived art it previews with.
const FIXTURE_PREVIEW_SPIRIT := 14
const FIXTURE_PREVIEW_PNG := "res://Assets/Official/PetPreview/14.png"
const FIXTURE_PREVIEW_GAF := "res://Assets/Official/PetPreview/14.gaf.bin"


## The archived stand-in a host-less preview plays. `textures` stays a map because the
## extension takes its atlas images keyed by texture index.
class FixtureGafBundle:
	var bytes: PackedByteArray
	var textures: Dictionary[int, Texture2D]

	func _init(bundle_bytes: PackedByteArray,
			bundle_textures: Dictionary[int, Texture2D]) -> void:
		bytes = bundle_bytes
		textures = bundle_textures


# Typed view entry points, one per kind of icon a view asks for. A key the constructor
# rejects -- a non-positive or out-of-range id -- arrives here as null, and a null key
# clears the slot rather than starting a request the host would only fail to resolve.
func load_spirit_icon(spirit_id: int) -> void:
	load_key(RocoEdgeResourceKey.spirit_icon(spirit_id))

func load_equipment_icon(equipment_type: int, equipment_id: int) -> void:
	load_key(RocoEdgeResourceKey.equipment_icon(equipment_type, equipment_id))

# 装备实例号的低二十位是目录 id，其上三位是部位；只拿到打包实例号的界面用它。
func load_equipment_icon_from_server_id(server_id: int) -> void:
	load_key(RocoEdgeResourceKey.equipment_icon_from_server_id(server_id))

func load_guardian_pet_main(guardian_pet_id: int, level: int) -> void:
	load_key(RocoEdgeResourceKey.guardian_pet_main(guardian_pet_id, level))

func load_guardian_pet_preview(skin_id: int, preview_level: int) -> void:
	load_key(RocoEdgeResourceKey.guardian_pet_preview(skin_id, preview_level))

func load_property_icon(property_id: int) -> void:
	load_key(RocoEdgeResourceKey.property_icon(property_id))

func load_bloodline_icon(bloodline_id: int) -> void:
	load_key(RocoEdgeResourceKey.bloodline_icon(bloodline_id))

func load_item_icon(item_id: int) -> void:
	load_key(RocoEdgeResourceKey.item_icon(item_id))

func load_furniture_icon(furniture_id: int) -> void:
	load_key(RocoEdgeResourceKey.furniture_icon(furniture_id))

var _host: Variant = null
var _binding := preload("res://Scripts/media_result_binding.gd").new()
var _request_id := 0
var _key: RocoEdgeResourceKey = null
var _pending_path := ""
var _file_path := ""
var _failed_key: RocoEdgeResourceKey = null
var _waiting_for_slot := false:
	set(value):
		if not value and not _waiting_for_slot:
			return
		_waiting_for_slot = value
		_sync_slot_available_listener()
var _listening_slot_available := false
var _listening_host_phase := false
## Result signals are shared broadcasts: every listening image queues one deferred
## delivery per emission. Listen only while this node owns an in-flight request, so
## a page of icons cannot multiply the fan-out by the size of the whole UI.
var _listening_asset_request := false
var _retry_count := 0
var _showing_fallback := false
var _resumed_failed_key: RocoEdgeResourceKey = null
@export var fallback_texture: Texture2D = preload(PLACEHOLDER_ICON)
var _prepared_image: RocoEdgePreparedImage
var _upload: RocoEdgeMediaUpload
var _composed_source: WeakRef
var _image_generation := 0
var _uploading_image := false
var _upload_frame_tree: SceneTree
var _upload_frame_callback := Callable()
var _upload_frame_token := 0
var _visibility_container: CanvasItem
# Runtime composition, declared by the scene that owns the layer. A skin's crop, its
# scale into the slot and the hole punched through a card outline are the same numbers
# for every download, so Tools/generate_storage_scene.py authors them next to the node
# and this adapter - the one place allowed to touch pixels - executes them after decode.
# `reference` is the coordinate space `region` is written in, `normalize` centre-crops
# or centre-pads the decode into that space, `canvas` is the blank the pieces land in.
@export var region: Array[Rect2i] = []
@export var stretch: Array[Rect2i] = []
@export var reference := Vector2i.ZERO
@export var normalize := Vector2i.ZERO
@export var canvas := Vector2i.ZERO
@export var mask_hole := Rect2i()


func _ready() -> void:
	_binding.discarded.connect(_image_result_discarded)
	visibility_changed.connect(_load_pending_when_visible.bind(true))
	_visibility_container = get_parent() as CanvasItem
	if _visibility_container != null:
		_visibility_container.visibility_changed.connect(_load_pending_when_visible)
	_apply_authored_rules()
	_load_pending_when_visible()


func bind(runtime_host: Variant) -> void:
	if _host == runtime_host:
		return
	show_local(null)
	_binding.disconnect_all()
	_listening_slot_available = false
	_listening_host_phase = false
	_listening_asset_request = false
	_host = runtime_host


## Whether two keys name the same asset. A key is an object, so `==` compares references
## and every freshly-built one would look new -- which is precisely the repeat request the
## guard below exists to prevent. This was the string comparison of the encoded key.
static func _same_key(left: RocoEdgeResourceKey, right: RocoEdgeResourceKey) -> bool:
	return left != null and right != null and left.equals(right)


func load_key(key: RocoEdgeResourceKey) -> void:
	if key == null:
		show_local(null)
		return
	if _same_key(key, _key):
		# A failed key may retry once when its owner asks for it again (for
		# example an unchanged inspector row that became visible again).
		if _same_key(_failed_key, _key) and not _same_key(_resumed_failed_key, _key):
			resume_failed()
			return
		if (
			texture != null or _prepared_image != null or _request_id > 0 or _waiting_for_slot or not _pending_path.is_empty() or _same_key(_failed_key, _key)
		):
			return
	show_local(null)
	_key = key
	_start_asset_request()


func _sync_slot_available_listener() -> void:
	var want := _waiting_for_slot and _host != null and is_instance_valid(_host)
	if want and is_inside_tree():
		var container := get_parent() as CanvasItem
		if container != null and not container.is_visible_in_tree():
			want = false
	if want:
		if not _listening_slot_available and _host.has_signal("asset_request_slot_available"):
			_listening_slot_available = _binding.connect_to(
				_host, &"asset_request_slot_available", _on_asset_request_slot_available
			)
	elif _listening_slot_available:
		_listening_slot_available = false
		if is_instance_valid(_host):
			_binding.disconnect_from(_host, &"asset_request_slot_available", _on_asset_request_slot_available)
	var want_phase: bool = want and _host.phase() != RocoEdgeHostPhase.READY and _host.has_signal("host_state_changed")
	if want_phase:
		if not _listening_host_phase:
			_listening_host_phase = _binding.connect_to(
				_host, &"host_state_changed", _on_asset_request_slot_available
			)
	elif _listening_host_phase:
		_listening_host_phase = false
		if is_instance_valid(_host):
			_binding.disconnect_from(_host, &"host_state_changed", _on_asset_request_slot_available)


## A borrowed failure icon can represent an unavailable icon in a slot,
## but it cannot serve as the decoded source of a skin or composed atlas.
func has_loaded_artwork() -> bool:
	return texture != null and not _showing_fallback


func _stop_listening_for_asset_request() -> void:
	if not _listening_asset_request: return
	_listening_asset_request = false
	# Admission listeners retire before a request starts. Only this request's
	# filtered result connections remain, including any deferred cache hit.
	_binding.disconnect_all()
	_listening_slot_available = false
	_listening_host_phase = false


func _image_result_discarded(id: int) -> void:
	if id != _request_id: return
	_request_id = 0
	_stop_listening_for_asset_request()
	if _host.phase() != RocoEdgeHostPhase.READY: return
	if _key == null: _pending_path = _file_path
	_waiting_for_slot = true
	_load_pending_when_visible()


func _start_asset_request() -> void:
	if _request_id > 0: return
	var container := get_parent() as CanvasItem
	if (not is_inside_tree() or (container != null and not container.is_visible_in_tree())
			or _host == null or _host.phase() != RocoEdgeHostPhase.READY):
		_waiting_for_slot = true
		return
	var file := not _pending_path.is_empty()
	var prepared: bool = file or _host.has_method("prepare_asset_image")
	if not prepared:
		var cached := str(_host.asset_path(_key))
		if not cached.is_empty():
			_waiting_for_slot = false
			load_path(cached)
			return
	if not _host.can_schedule_asset_image():
		_waiting_for_slot = true
		return
	_waiting_for_slot = false
	_request_id = int(_host.allocate_asset_request_id())
	if _request_id <= 0:
		_settle_failed("图片请求编号无效")
		return
	_listening_asset_request = true
	_binding.observe_request(_host, _request_id, prepared,
		_on_asset_image_ready if prepared else _on_asset_cached,
		_on_asset_image_failed if prepared else _on_asset_cache_failed)
	var accepted: bool
	if file:
		var path := _pending_path
		_pending_path = ""
		accepted = _host.prepare_file_image(_request_id, path)
	elif prepared:
		accepted = _host.prepare_asset_image(_request_id, _key)
	else:
		accepted = _host.cache_asset(_request_id, _key)
	if accepted: return
	_request_id = 0
	_stop_listening_for_asset_request()
	# Capacity can close between the probe and admission. Keep just this
	# intent until the slot notification; a permanent refusal must settle.
	if not _host.can_schedule_asset_image():
		if file: _pending_path = _file_path
		_waiting_for_slot = true
	else:
		_settle_failed("图片准备请求未能启动")


func _release_upload() -> void:
	if _upload != null:
		_upload.release()
		_upload = null


func _cancel_active_request() -> void:
	_image_generation += 1
	_release_upload()
	_cancel_upload_frame_wake()
	_uploading_image = false
	var active_id := _request_id
	_request_id = 0
	_stop_listening_for_asset_request()
	if active_id > 0 and is_instance_valid(_host):
		_host.cancel_asset_request(active_id)


func _cancel_upload_frame_wake() -> void:
	_upload_frame_token += 1
	var tree := _upload_frame_tree
	var callback := _upload_frame_callback
	_upload_frame_tree = null
	_upload_frame_callback = Callable()
	if (
		tree != null
		and is_instance_valid(tree)
		and callback.is_valid()
		and tree.process_frame.is_connected(callback)
	):
		tree.process_frame.disconnect(callback)


func _on_asset_request_slot_available(phase := RocoEdgeHostPhase.READY, _detail := "") -> void:
	if phase == RocoEdgeHostPhase.READY and _waiting_for_slot:
		_load_pending_when_visible()


static func alpha_mask(source: Texture2D) -> RocoEdgeOfficialAlphaMask:
	# Widgets whose pointer surface follows their artwork ask this port for the mask
	# instead of reading the texture back themselves; building pixels stays here. What
	# crosses the boundary is the hit test, not the `Image`: a decoded image handed out
	# would be the caller's to keep, to hold across frames and to sample a pixel at a
	# time, and that read is the one this file exists to own.
	return RocoEdgeOfficialAlphaMask.from_texture(source)


func show_placeholder() -> void:
	# A host-less run -- a showcase, or a check driving a screen on its own -- still needs
	# something in the slot where a downloaded icon would go. Naming the archived path
	# here keeps it in the port that owns `Assets/`, instead of in each view that happens
	# to have a host-less branch.
	show_local(load(PLACEHOLDER_ICON))


static func fixture_gaf_bundle(spirit_id: int) -> FixtureGafBundle:
	# The pet preview's counterpart: with no host there is no bundle to request, so the
	# archived fixture stands in. Null means "this spirit has no fixture", which the
	# caller reads as nothing to show -- the same answer a failed request gives.
	if spirit_id != FIXTURE_PREVIEW_SPIRIT:
		return null
	var image := Image.load_from_file(ProjectSettings.globalize_path(FIXTURE_PREVIEW_PNG))
	if image == null or image.is_empty():
		return null
	var bytes := FileAccess.get_file_as_bytes(FIXTURE_PREVIEW_GAF)
	if bytes.is_empty():
		return null
	var textures: Dictionary[int, Texture2D] = {}
	textures[1] = ImageTexture.create_from_image(image)
	return FixtureGafBundle.new(bytes, textures)


func show_local(local_texture: Texture2D) -> void:
	_composed_source = null
	_waiting_for_slot = false
	_cancel_active_request()
	_key = null
	_pending_path = ""
	_file_path = ""
	_failed_key = null
	_retry_count = 0
	_showing_fallback = false
	_resumed_failed_key = null
	_prepared_image = null
	texture = local_texture
	tooltip_text = ""


func release_pending() -> void:
	# A hidden slot preserves source identity, but returns active consumers and
	# in-flight work. Its view re-keys it on reopening; MediaCache owns reuse.
	_waiting_for_slot = false
	_cancel_active_request()
	_pending_path = ""
	_failed_key = null
	_retry_count = 0
	var had_fallback := _showing_fallback
	_showing_fallback = false
	_resumed_failed_key = null
	tooltip_text = ""
	# Reopening borrows the shared cache; hidden slots are not another cache.
	if _prepared_image != null or had_fallback:
		texture = null
		_prepared_image = null


func show_png_bytes(bytes: PackedByteArray) -> bool:
	# The login QR arrives as a base64 PNG inside a runtime payload. Decoding it is this
	# port's job, exactly like a downloaded file; the panel that owns the payload only
	# hands over the bytes and never touches an Image itself. A failed decode is reported
	# instead of leaving the caller with an unexplained blank slot.
	if bytes.is_empty():
		var empty_message := "登录二维码图片为空"
		show_local(null)
		push_warning(empty_message)
		load_failed.emit(empty_message)
		return false
	var image := Image.new()
	if image.load_png_from_buffer(bytes) != OK or image.is_empty():
		var decode_message := "登录二维码 PNG 解码失败"
		show_local(null)
		push_warning(decode_message)
		load_failed.emit(decode_message)
		return false
	show_local(_compose_texture(image))
	return true


func show_composed_from(source: RocoEdgeOfficialRemoteImage) -> void:
	if source == null:
		show_local(null)
		return
	var source_texture := source.texture
	if source_texture == null:
		show_local(null)
		return
	if _composed_source != null and _composed_source.get_ref() == source_texture and (texture != null or _upload_frame_callback.is_valid()):
		return
	# Prefer CPU pixels directly from the prepared image to avoid a GPU-to-CPU
	# `Texture2D.get_image()` readback stall on GL Compatibility / ANGLE.
	var image: Image = null
	if source._prepared_image != null:
		image = source._prepared_image.cpu_image()
	if image == null or image.is_empty():
		image = source_texture.get_image()
	if image == null or image.is_empty():
		show_local(null)
		return
	var composed := _compose(image)
	show_local(null)
	_composed_source = weakref(source_texture)
	_upload_composed_image(composed, _image_generation)


func show_composed(source: Texture2D) -> void:
	# The owning view hands over an image it already paid to decode; the rules the
	# scene declared still run here, because building the pixels is the adapter's job
	# and not the view's. A null or unreadable source clears the slot, which is what
	# show_local() does for a caller that has nothing to show.
	if source == null:
		show_local(null)
		return
	if _composed_source != null and _composed_source.get_ref() == source and (texture != null or _upload_frame_callback.is_valid()): return
	var image := source.get_image()
	if image == null or image.is_empty():
		show_local(null)
		return
	var composed := _compose(image)
	show_local(null)
	_composed_source = weakref(source)
	_upload_composed_image(composed, _image_generation)

func has_composed_source(source: Texture2D) -> bool:
	return source != null and texture != null and _composed_source != null and _composed_source.get_ref() == source

func _upload_composed_image(image: Image, generation: int) -> void:
	if generation != _image_generation or not is_inside_tree(): return
	if _host is RocoEdgeRuntimeHost:
		if _upload == null: _upload = _host.open_media_upload(RocoEdgeMediaUpload.INTERACTIVE)
		if not _upload.admit(Engine.get_process_frames(), image.get_data_size()):
			_uploading_image = true
			_upload_frame_token += 1
			_upload_frame_tree = get_tree()
			_upload_frame_callback = _resume_composed_upload.bind(image, generation, _upload_frame_token)
			var error := _upload_frame_tree.process_frame.connect(_upload_frame_callback, CONNECT_ONE_SHOT)
			if error != OK:
				_cancel_active_request()
				_settle_failed("组合图片上传等待未能启动")
			return
	texture = _texture_from_pixels(image)
	_resumed_failed_key = null
	_showing_fallback = false
	if _upload != null: _upload.release()
	_upload = null
	_uploading_image = false
	if texture == null:
		_settle_failed("组合图片纹理上传失败")
		return
	load_finished.emit()

func _resume_composed_upload(image: Image, generation: int, token: int) -> void:
	if token != _upload_frame_token: return
	_upload_frame_tree = null
	_upload_frame_callback = Callable()
	_upload_composed_image(image, generation)


func _has_composition() -> bool:
	return (
		normalize != Vector2i.ZERO
		or not region.is_empty()
		or (mask_hole.size.x > 0 and mask_hole.size.y > 0)
	)


func _apply_authored_rules() -> void:
	# A layer may carry its composed look as an authored texture instead of a download:
	# the selected storage cell outline is an atlas region with a hole punched in it.
	if texture == null or not _has_composition():
		return
	var source := texture.get_image()
	if source == null or source.is_empty():
		return
	texture = _compose_texture(source)


func _compose_texture(source: Image) -> Texture2D:
	return _texture_from_pixels(_compose(source))

func _texture_from_pixels(image: Image) -> Texture2D:
	var result := ImageTexture.create_from_image(image)
	if result != null and _host is RocoEdgeRuntimeHost: _host.account_composed_image(result, image.get_data_size())
	return result

func _projection_byte_size(source_bytes: int) -> int:
	if not _has_composition(): return 0
	var output_size := canvas if not region.is_empty() else normalize
	return output_size.x * output_size.y * 4 if output_size != Vector2i.ZERO else source_bytes


func _compose(source: Image) -> Image:
	if not _has_composition():
		return source
	var composed := source
	if normalize != Vector2i.ZERO:
		composed = _normalize_canvas(composed, normalize)
	if not region.is_empty():
		var staged := _blank_image(canvas)
		for index in range(region.size()):
			_place_piece(composed, staged, reference, region[index], stretch[index])
		composed = staged
	if mask_hole.size.x > 0 and mask_hole.size.y > 0:
		if composed == source:
			# An atlas hands back its cached image; punching through it in place would
			# erase the region for every other node sharing the atlas.
			composed = source.duplicate() as Image
		if composed.get_format() != Image.FORMAT_RGBA8:
			composed.convert(Image.FORMAT_RGBA8)
		composed.fill_rect(mask_hole, Color.TRANSPARENT)
	return composed


func _blank_image(size: Vector2i) -> Image:
	var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	return image


func _normalize_canvas(source: Image, size: Vector2i) -> Image:
	var target := _blank_image(size)
	var copy_size := Vector2i(mini(source.get_width(), size.x), mini(source.get_height(), size.y))
	var source_position := Vector2i(maxi(0, (source.get_width() - size.x) / 2), maxi(0, (source.get_height() - size.y) / 2))
	var target_position := Vector2i(maxi(0, (size.x - source.get_width()) / 2), maxi(0, (size.y - source.get_height()) / 2))
	target.blit_rect(source, Rect2i(source_position, copy_size), target_position)
	return target


func _place_piece(source: Image, target: Image, space: Vector2i, from_rect: Rect2i, to_rect: Rect2i) -> void:
	var left := clampi(roundi(float(from_rect.position.x) * source.get_width() / space.x), 0, source.get_width() - 1)
	var top := clampi(roundi(float(from_rect.position.y) * source.get_height() / space.y), 0, source.get_height() - 1)
	var right := clampi(roundi(float(from_rect.end.x) * source.get_width() / space.x), left + 1, source.get_width())
	var bottom := clampi(roundi(float(from_rect.end.y) * source.get_height() / space.y), top + 1, source.get_height())
	var piece := source.get_region(Rect2i(left, top, right - left, bottom - top))
	if piece.get_format() != Image.FORMAT_RGBA8:
		piece.convert(Image.FORMAT_RGBA8)
	piece.resize(to_rect.size.x, to_rect.size.y, Image.INTERPOLATE_BILINEAR)
	target.blit_rect(piece, Rect2i(Vector2i.ZERO, to_rect.size), to_rect.position)


func retry_failed() -> void:
	# An explicit retry has to leave the image in a state where the caller's next
	# load_key() on the same key starts a fresh request. `_failed_key` alone is not
	# enough: the automatic retry latches `_waiting_for_slot` on a failure, and a
	# request may still be in flight, either of which makes that load a no-op.
	_cancel_active_request()
	_waiting_for_slot = false
	_failed_key = null
	_retry_count = 0
	_resumed_failed_key = null
	tooltip_text = ""
	if _showing_fallback:
		_showing_fallback = false
		texture = null
	if texture == null: _prepared_image = null


## Terminal failure: keep the key intent, show a borrowed fallback and emit the
## error. A later show or explicit retry may start one bounded fresh request.
func _settle_failed(message: String) -> void:
	var already := _same_key(_failed_key, _key) or _showing_fallback
	_stop_listening_for_asset_request()
	_failed_key = _key
	tooltip_text = message
	_request_id = 0
	_waiting_for_slot = false
	_release_upload()
	_uploading_image = false
	_prepared_image = null
	if _key != null:
		_show_fallback(message, already)
	else:
		texture = null
	load_failed.emit(message)


func _show_fallback(message: String, already_failed: bool) -> void:
	var fallback := fallback_texture
	if fallback == null:
		fallback = load(PLACEHOLDER_ICON) as Texture2D
	if fallback == null:
		texture = null
		if not already_failed:
			push_warning("远程图片加载失败，且占位图不可用：" + message)
		return
	texture = fallback
	_showing_fallback = true
	if not already_failed:
		push_warning("远程图片加载失败，显示占位图：" + message)


## One bounded automatic resume per failed key intent. The adapter owns this
## because consumers early-return on unchanged content and would miss a retry.
func resume_failed() -> bool:
	if _key == null or not _same_key(_failed_key, _key): return false
	if _same_key(_resumed_failed_key, _key): return false
	if _host == null or _host.phase() != RocoEdgeHostPhase.READY: return false
	_resumed_failed_key = _key
	_cancel_active_request()
	_failed_key = null
	# The show retry is the one additional request; do not also spend the
	# transient automatic retry inside it.
	_retry_count = 1
	_waiting_for_slot = true
	# Keep any visible fallback while the retry is in flight so a repeated
	# failure does not flash the slot blank.
	_prepared_image = null
	tooltip_text = ""
	_load_pending_when_visible()
	return true


func load_path(path: String) -> void:
	_composed_source = null
	_failed_key = null
	_showing_fallback = false
	_resumed_failed_key = null
	_file_path = path
	_pending_path = path
	_load_pending_when_visible()


func load_imported_path(path: String) -> void:
	show_local(null)
	load_path(path)


func _load_pending_when_visible(own_visibility_changed := false) -> void:
	if not is_inside_tree():
		return
	# A skin layer may hide itself until load_finished supplies its texture. Gate
	# decoding on the containing view, otherwise that layer can never become visible.
	var container := get_parent() as CanvasItem
	if container != null and not container.is_visible_in_tree():
		_sync_slot_available_listener()
		if _request_id > 0:
			_waiting_for_slot = true
			_cancel_active_request()
			if _key == null: _pending_path = _file_path
		elif _upload_frame_callback.is_valid():
			_cancel_active_request()
		if _prepared_image != null:
			_cancel_active_request()
			texture = null
			_prepared_image = null
			if _key != null:
				_waiting_for_slot = not _same_key(_failed_key, _key)
			elif _failed_key == null:
				_pending_path = _file_path
		return
	# Some surfaces hide themselves to reveal the authored default on
	# failure. Only a real show should spend their one automatic resume.
	if own_visibility_changed and not visible: return
	if _same_key(_failed_key, _key) and not _same_key(_resumed_failed_key, _key):
		resume_failed()
		return
	if _waiting_for_slot and _key != null and _pending_path.is_empty():
		_sync_slot_available_listener()
		_start_asset_request()
	if _prepared_upload_pending() and not _uploading_image:
		_upload_prepared_image(_prepared_image, _image_generation)
	if _pending_path.is_empty():
		return
	if _host != null and _host.has_method("prepare_file_image"):
		_start_asset_request()
		return
	var path := _pending_path
	_pending_path = ""
	var image: Image
	# Only host-less fixtures use synchronous local decoding.
	image = Image.load_from_file(path)
	if image != null and not image.is_empty():
		texture = _compose_texture(image)
		_resumed_failed_key = null
		_showing_fallback = false
		tooltip_text = ""
		load_finished.emit()
	else:
		_settle_failed("图片解码失败")


func _on_asset_image_ready(request_id: int, prepared: RocoEdgePreparedImage) -> void:
	if request_id != _request_id: return
	_request_id = 0
	_stop_listening_for_asset_request()
	_prepared_image = prepared
	_load_pending_when_visible()

func _on_asset_image_failed(request_id: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if request_id != _request_id: return
	if _key == null:
		_request_id = 0
		_stop_listening_for_asset_request()
		tooltip_text = message
		load_failed.emit(message)
		return
	_on_asset_cache_failed(request_id, "", error)

func _upload_prepared_image(prepared: RocoEdgePreparedImage, generation: int) -> void:
	if generation != _image_generation or not is_inside_tree() or prepared != _prepared_image:
		if generation == _image_generation:
			_release_upload()
			_uploading_image = false
		return
	_uploading_image = true
	var needs_compose := _has_composition()
	var ready := prepared.texture()
	var composed_source: Image = null
	if ready == null or needs_compose:
		var container := get_parent() as CanvasItem
		if container != null and not container.is_visible_in_tree():
			_release_upload()
			_uploading_image = false
			return
		if _host == null:
			_release_upload()
			_uploading_image = false
			return
		if _upload == null and _host is RocoEdgeRuntimeHost:
			_upload = _host.open_media_upload(RocoEdgeMediaUpload.INTERACTIVE)
		var upload_bytes := _projection_byte_size(prepared.byte_size()) if needs_compose else prepared.byte_size()
		var admitted: bool = _upload.admit(Engine.get_process_frames(), upload_bytes) if _upload != null else _host.admit_image_upload(Engine.get_process_frames(), upload_bytes)
		if not admitted:
			_schedule_upload_frame_wake(prepared, generation)
			return
		if needs_compose:
			composed_source = prepared.cpu_image()
			if composed_source == null or composed_source.is_empty():
				_release_upload()
				_uploading_image = false
				var failure := prepared.error_message()
				_settle_failed(failure if not failure.is_empty() else "图片解码失败")
				return
		else:
			if ready == null: ready = prepared.upload()
			if ready == null:
				_release_upload()
				_uploading_image = false
				_settle_failed(prepared.error_message())
				return
	if generation != _image_generation or not is_inside_tree() or prepared != _prepared_image:
		if generation == _image_generation:
			_release_upload()
			_uploading_image = false
		return
	_uploading_image = false
	texture = _compose_texture(composed_source) if needs_compose else ready
	_resumed_failed_key = null
	_showing_fallback = false
	_release_upload()
	tooltip_text = ""
	load_finished.emit()


func _schedule_upload_frame_wake(prepared: RocoEdgePreparedImage, generation: int) -> void:
	if generation != _image_generation or not is_inside_tree():
		if generation == _image_generation:
			_release_upload()
			_uploading_image = false
		return
	if _upload_frame_callback.is_valid():
		return
	var tree := get_tree()
	_upload_frame_token += 1
	var callback := Callable(self, "_resume_prepared_image_upload").bind(
		prepared,
		generation,
		_upload_frame_token,
	)
	var error := tree.process_frame.connect(callback, CONNECT_ONE_SHOT)
	if error != OK:
		_release_upload()
		_uploading_image = false
		_settle_failed("图片上传等待未能启动")
		return
	_upload_frame_tree = tree
	_upload_frame_callback = callback


func _resume_prepared_image_upload(prepared: RocoEdgePreparedImage, generation: int, token: int) -> void:
	if token != _upload_frame_token:
		return
	_upload_frame_tree = null
	_upload_frame_callback = Callable()
	if generation != _image_generation or not is_inside_tree() or prepared != _prepared_image:
		if generation == _image_generation:
			_release_upload()
			_uploading_image = false
		return
	_uploading_image = false
	_upload_prepared_image(prepared, generation)


func _on_asset_cached(request_id: int, path: String) -> void:
	# The request id is the whole claim: it is unique for as long as it is in flight, and
	# the host hands ids out from a counter that never rewinds, so no later request can
	# arrive under an id an earlier one already used. The payload used to carry the key
	# too, and comparing it here was the weaker half of this test.
	if request_id != _request_id:
		return
	_request_id = 0
	_stop_listening_for_asset_request()
	if path.is_empty():
		_settle_failed("图片缓存未返回文件路径")
	else:
		load_path(path)

func _on_asset_cache_failed(request_id: int, _path: String, error: RocoEdgeRuntimeError) -> void:
	if request_id != _request_id:
		return
	_request_id = 0
	_stop_listening_for_asset_request()
	if _retry_count < 1 and _host != null and _host.phase() == RocoEdgeHostPhase.READY:
		_retry_count += 1
		_waiting_for_slot = true
		call_deferred("_load_pending_when_visible")
	else:
		_settle_failed(error.message())


func _exit_tree() -> void:
	if _visibility_container != null and is_instance_valid(_visibility_container):
		var callback := Callable(self, "_load_pending_when_visible")
		if _visibility_container.visibility_changed.is_connected(callback):
			_visibility_container.visibility_changed.disconnect(callback)
	_visibility_container = null
	bind(null)
