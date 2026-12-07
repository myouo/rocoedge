extends RefCounted
class_name RocoEdgeDesktopCombatDigestView

## The inspector's side-column digest: the compact transcript and its shared
## timeline. This role owns the concise text pipeline, the portrait resolution
## cache and the timeline binding; the full-information waterfall is a delegated
## role (`desktop_combat_digest_waterfall.gd`) because its height ledger and
## scroll window change for different reasons than the transcript. The inspector
## forwards roster snapshots and host bindings; it never renders the digest.

const CombatLogDigest = preload("res://Scripts/combat_log_digest.gd")
const Waterfall = preload("res://Scripts/desktop_combat_digest_waterfall.gd")
## The compact battle digest is shown in the side column below our roster.
const DIGEST_VISIBLE := true
## Mode switching is not offered while the full-information view is hidden; the
## concise digest is the only presented mode. The full-info waterfall stays
## authored so restoring it only requires this switch.
const DIGEST_MODE_TABS_VISIBLE := false
## Cached portrait paths can outlive their files, but probing every portrait on
## every combat receipt turns HP/PP ticks into a filesystem/host-query storm.
## Validate the icon map at most this often; completions invalidate it at once.
const DIGEST_ICON_VALIDATE_MSEC := 1000

## A round link in the timeline or digest asked to jump to a replay position.
signal replay_seek_requested(position: int)


var _root: Control = null
var _runtime_host: Variant = null
var _attached := false

var _own_snapshot: RocoEdgeCombatInspectorSnapshot
var _rival_snapshot: RocoEdgeCombatInspectorSnapshot
var _log_book: RocoEdgeCombatLogDisplayBook
var _replay_frame: RocoEdgeReplayStageView = null
var _digest_has_scrolled := false
## Pending layout-settle state for the digest scroll. The callback rides the
## SceneTree's `process_frame` signal, which Godot disconnects when the owner is
## freed; a coroutine awaiting inside this role would instead resume on a freed
## instance and surface as an engine error.
var _digest_scroll_previous := 0
var _digest_scroll_follow := false
var _digest_scroll_frames := 0
var _digest_mode: int = CombatLogDigest.Mode.CONCISE
var _digest_round_paragraphs: Dictionary[int, int] = {}
var _digest := CombatLogDigest.DigestBuilder.new()
var _digest_text_shown := ""
var _digest_icons: Dictionary[String, String] = {}
var _digest_icons_signature := ""
var _digest_icons_ready := false
## The current map passed its drawability/registration probe. It stays valid
## until the next roster/texture completion or the validation window expires.
var _digest_icons_valid := false
var _digest_icons_validated_msec := 0
## Portrait requests this role issued, keyed by the host's request id. Only a
## completion of our own request may invalidate the icon map: the host signal is
## shared with every other consumer, and rebuilding the digest on each unrelated
## download used to re-request the whole roster from inside the loading phase.
var _digest_icon_requests: Dictionary[int, RocoEdgeResourceKey] = {}
## Portraits this role still wants after the host's bounded image lane refused
## admission. Retried only when an image slot actually frees; a blind retry per
## render is what turned a cold portrait cache into a request storm.
var _digest_icon_waiting: Array[RocoEdgeResourceKey] = []
## Portraits that reached a terminal download failure for the current roster.
## They keep the authored fallback and are retried only when a different roster
## reopens the question, so a dead URL cannot become a per-render retry loop.
var _digest_icon_failed: Array[RocoEdgeResourceKey] = []
## Disk portrait paths already scheduled for local decode/mask upload in this
## roster scope. Kept so a full texture cache cannot turn repeated renders into
## a per-frame prefetch storm; cleared on `asset_texture_ready`, roster change,
## or host rebind.
var _digest_texture_pending: Dictionary[String, bool] = {}
var _waterfall := Waterfall.new()
var _syncing_scroll := false
var _digest_concise_tab: Button
var _digest_full_tab: Button
var _digest_jump_latest: Button
var _timeline_scroll: ScrollContainer
var _timeline_text: RichTextLabel
var _digest_scroll: ScrollContainer
var _digest_text: RichTextLabel


## Resolve the authored digest nodes and wire their authored signals. Called
## once from the inspector's `_ready`; the panel's own visibility stays with the
## inspector because the stage layout positions it.
func attach(root: Control) -> void:
	if _attached or root == null:
		return
	_attached = true
	_root = root
	_digest_concise_tab = root.get_node("Layout/DigestPanel/Header/ConciseTab") as Button
	_digest_full_tab = root.get_node("Layout/DigestPanel/Header/FullTab") as Button
	_digest_jump_latest = root.get_node("Layout/DigestPanel/Header/JumpLatest") as Button
	_timeline_scroll = root.get_node("Layout/DigestPanel/TimelineScroll") as ScrollContainer
	_timeline_text = root.get_node("Layout/DigestPanel/TimelineScroll/TimelineText") as RichTextLabel
	_digest_scroll = root.get_node("Layout/DigestPanel/Scroll") as ScrollContainer
	_digest_text = root.get_node("Layout/DigestPanel/Scroll/Text") as RichTextLabel
	# Downloaded portraits are registered by the host under absolute cache paths,
	# outside Godot's default res:// + user:// RichTextLabel allowlist. The concise
	# text is authored markup and the formatter escapes every server/pet string,
	# so only this label opts in to the filesystem set; the timeline keeps the
	# default (res:// artwork only). Without it every portrait logs a warning and
	# never draws.
	_digest_text.resource_access_flags = (
		RichTextLabel.RESOURCE_ACCESS_RESOURCES
		| RichTextLabel.RESOURCE_ACCESS_USERDATA
		| RichTextLabel.RESOURCE_ACCESS_FILESYSTEM)
	_digest_concise_tab.visible = DIGEST_MODE_TABS_VISIBLE
	_digest_full_tab.visible = DIGEST_MODE_TABS_VISIBLE
	_digest_concise_tab.button_pressed = (_digest_mode == CombatLogDigest.Mode.CONCISE)
	_digest_full_tab.button_pressed = (_digest_mode == CombatLogDigest.Mode.FULL)
	_digest_concise_tab.pressed.connect(_on_concise_tab_pressed)
	_digest_full_tab.pressed.connect(_on_full_tab_pressed)
	_digest_jump_latest.pressed.connect(jump_to_latest_round)
	_timeline_text.meta_clicked.connect(_on_timeline_meta_clicked)
	_timeline_text.gui_input.connect(_on_timeline_gui_input)
	_digest_text.meta_clicked.connect(_on_digest_meta_clicked)
	_waterfall.attach(root, _timeline_text, _sync_timeline_scroll)
	_waterfall.set_visible(_digest_mode == CombatLogDigest.Mode.FULL)
	_digest_scroll.visible = _digest_mode == CombatLogDigest.Mode.CONCISE
	var bar := _digest_scroll.get_v_scroll_bar()
	if bar != null:
		bar.value_changed.connect(_on_digest_scroll_value_changed)
	var t_bar := _timeline_scroll.get_v_scroll_bar()
	if t_bar != null:
		t_bar.value_changed.connect(_on_timeline_scroll_value_changed)


func _cancel_digest_icon_requests(host: Variant) -> void:
	if is_instance_valid(host) and host.has_method("cancel_asset_request"):
		for request_id: int in _digest_icon_requests.keys():
			if request_id > 0:
				host.cancel_asset_request(request_id)
	_digest_icon_requests.clear()
	_digest_icon_waiting.clear()
	_digest_texture_pending.clear()


## Portrait resolution follows the host, so a rebind invalidates its cache and
## retires request ids the outgoing host will never answer.
func bind_host(runtime_host: Variant) -> void:
	_cancel_digest_icon_requests(_runtime_host)
	_runtime_host = runtime_host
	_digest_icons_ready = false
	_digest_icons_valid = false
	_digest_icons_signature = ""
	_digest_icon_failed.clear()


static func _snapshot_icon_signature(snapshot: RocoEdgeCombatInspectorSnapshot) -> String:
	if snapshot == null:
		return ""
	var parts := PackedStringArray()
	var slots: Array[RocoEdgeCombatInspectorSlot] = []
	slots.assign(snapshot.slots())
	for slot: RocoEdgeCombatInspectorSlot in slots:
		if slot == null:
			continue
		var pet: RocoEdgeCombatInspectorPet = slot.pet()
		if pet == null:
			continue
		parts.append("%d:%d:%d:%s" % [slot.position(), int(pet.portrait_id()), int(pet.spirit_id()), pet.display_name()])
	return "|".join(parts)


static func _roster_icon_signature(own: RocoEdgeCombatInspectorSnapshot, rival: RocoEdgeCombatInspectorSnapshot) -> String:
	return "%s//%s" % [_snapshot_icon_signature(own), _snapshot_icon_signature(rival)]


func set_snapshots(own: RocoEdgeCombatInspectorSnapshot, rival: RocoEdgeCombatInspectorSnapshot) -> bool:
	var next_signature := _roster_icon_signature(own, rival)
	var changed := next_signature != _digest_icons_signature
	if changed:
		# Only a changed portrait roster reopens previously failed/pending icons;
		# HP/PP/buff ticks allocate new snapshot instances with the same portraits.
		_digest_icon_failed.clear()
		_digest_texture_pending.clear()
		_digest_icons_valid = false
	_own_snapshot = own
	_rival_snapshot = rival
	return changed


## The compact log outside the game canvas reads the same typed display book as
## the in-game log, but it is presented in this inspector's own theme.
func show_combat_log(book: RocoEdgeCombatLogDisplayBook) -> void:
	if _apply_log_book(book):
		render()


## Snapshot and log usually come from one read. Apply both before the single
## digest render instead of rebuilding the document for each publication; a
## roster change without a new log still re-resolves its portraits once.
func show_frame(own: RocoEdgeCombatInspectorSnapshot, rival: RocoEdgeCombatInspectorSnapshot, book: RocoEdgeCombatLogDisplayBook) -> void:
	var roster_changed := set_snapshots(own, rival)
	if _apply_log_book(book) or roster_changed:
		render()


func _apply_log_book(book: RocoEdgeCombatLogDisplayBook) -> bool:
	if book == null:
		if _log_book == null:
			return true
		_log_book = null
		return true
	if _log_book == book:
		return false
	if _log_book != null and _log_book.same_content(book):
		return false
	_log_book = book
	return true


## A new roster may resolve portraits the previous digest fell back on.
func render_if_active() -> void:
	if DIGEST_VISIBLE and _log_book != null:
		render()


func set_replay_frame(frame: RocoEdgeReplayStageView) -> void:
	_replay_frame = frame


func is_replay() -> bool:
	return _replay_frame != null


func clear() -> void:
	_cancel_digest_icon_requests(_runtime_host)
	_digest_icons_ready = false
	_digest_icons_valid = false
	_digest_icons_signature = ""
	_digest_icon_failed.clear()
	_log_book = null
	_replay_frame = null
	_waterfall.clear()
	render()


func render() -> void:
	if not DIGEST_VISIBLE or not _node_ready():
		return
	if _digest_mode == CombatLogDigest.Mode.FULL:
		_digest_scroll.visible = false
		_waterfall.set_visible(true)
		_waterfall.render(_log_book, _digest_pet_icons())
		return
	_waterfall.set_visible(false)
	_digest_scroll.visible = true
	var text := ""
	var timeline := ""
	if _log_book != null:
		var update := _digest.update(_log_book, _root.theme, _digest_mode, _digest_pet_icons())
		if not update.changed:
			# The book, theme, mode and pet icons are all unchanged. Keep the
			# installed labels, paragraph map and scroll instead of rebuilding
			# the whole battle a second time for the same frame.
			return
		text = update.text
		timeline = update.timeline
		_digest_round_paragraphs = update.round_paragraphs
	else:
		_digest.reset()
		_digest_round_paragraphs.clear()
	# Without a battle record the digest stays empty; it never installs a
	# placeholder the reader would have to clear once the first round arrives.
	_timeline_text.text = timeline
	var previous := 0
	var follow := true
	if _node_ready():
		var bar := _digest_scroll.get_v_scroll_bar()
		var max_prev := int(bar.max_value - bar.page)
		previous = _digest_scroll.scroll_vertical
		follow = not _digest_has_scrolled or max_prev <= 0 or previous >= max_prev - 6
	_set_digest_text(text)
	_apply_digest_scroll.call_deferred(previous, follow)


## A new round only appends to the digest. Appending parses and lays out the new
## tail instead of re-parsing every earlier round; any replacement that is not a
## pure extension still falls back to a full assignment.
func _set_digest_text(text: String) -> void:
	var shown := _digest_text_shown
	if shown.is_empty():
		_digest_text.text = text
	elif text == shown:
		pass
	elif text.begins_with(shown):
		_digest_text.append_text(text.substr(shown.length()))
	else:
		_digest_text.text = text
	_digest_text_shown = text


## Pet icons change only when the roster's portrait identities change. Caching
## by portrait signature keeps HP/PP/buff ticks from re-querying twelve portraits.
func _digest_pet_icons() -> Dictionary[String, String]:
	var signature := _roster_icon_signature(_own_snapshot, _rival_snapshot)
	if (
		_digest_icons_ready
		and _digest_icons_signature == signature
		and _digest_icons_valid
		and _digest_icons_still_valid()
	):
		return _digest_icons
	_digest_icons_signature = signature
	_digest_icons = _collect_pet_icons()
	_digest_icons_ready = true
	# Resolution just checked each path; keep the map valid until the next
	# completion or the validation window expires.
	_digest_icons_valid = true
	_digest_icons_validated_msec = Time.get_ticks_msec()
	return _digest_icons


## A cached path can outlive its file (cache pruning or an external cleanup).
## Re-probe after the short validity window; within it, a receipt burst reuses
## the resolved map instead of stat-ing every portrait again.
func _digest_icons_still_valid() -> bool:
	var now := Time.get_ticks_msec()
	if now - _digest_icons_validated_msec < DIGEST_ICON_VALIDATE_MSEC:
		return true
	_digest_icons_validated_msec = now
	if _digest_icons_drawable(_digest_icons) and _digest_icons_registered(_digest_icons):
		return true
	_digest_icons_valid = false
	return false


## A cached path can outlive its file (cache pruning or an external cleanup).
## Re-resolve the roster in that case: the host re-requests the portrait and
## `on_asset_cached` invalidates this map once the replacement lands.
static func _digest_icons_drawable(icons: Dictionary[String, String]) -> bool:
	var checked: Dictionary[String, bool] = {}
	for path: String in icons.values():
		if checked.has(path):
			continue
		checked[path] = true
		if not FileAccess.file_exists(path):
			return false
	return true


## External filesystem portraits stay drawable in RichTextLabel `[img]` tags
## only while the host still owns their registered texture in MediaCache.
func _digest_icons_registered(icons: Dictionary[String, String]) -> bool:
	if _runtime_host == null or not _runtime_host.has_method("ensure_asset_texture"):
		return true
	var checked: Dictionary[String, bool] = {}
	for path: String in icons.values():
		if path.begins_with("res://") or checked.has(path):
			continue
		checked[path] = true
		if not _runtime_host.ensure_asset_texture(path):
			return false
	return true


func on_asset_cached(request_id: int, _path: String) -> void:
	if _digest_icon_requests.erase(request_id):
		# One of our own portraits landed: only now is the resolved icon map stale.
		_digest_icons_ready = false
		_digest_icons_valid = false
		if DIGEST_VISIBLE and _log_book != null:
			render()
		return
	# Another consumer's download freed its image slot. Admit the portraits that
	# were waiting on capacity; unrelated completions never invalidate the map.
	_retry_waiting_digest_icons()


func on_asset_cache_failed(request_id: int, _path: String, error: RocoEdgeRuntimeError) -> void:
	var key: RocoEdgeResourceKey = _digest_icon_requests.get(request_id)
	if key == null:
		return
	_digest_icon_requests.erase(request_id)
	_digest_icon_failed.append(key)
	# The digest keeps its authored fallback for this portrait; the warning names
	# the reason so a dead URL is not mistaken for missing artwork.
	push_warning("战斗摘要头像加载失败，保留占位图：%s" % (error.message() if error != null else ""))
	# A failed download frees its slot too.
	_retry_waiting_digest_icons()


func on_asset_request_slot_available() -> void:
	_retry_waiting_digest_icons()


func on_asset_texture_ready(path: String) -> void:
	# A locally prefetched portrait finished decoding; only completions for our
	# own pending paths (or an untargeted fixture call) rebuild the digest.
	var normalized := path.replace("\\", "/")
	if not normalized.is_empty() and not _digest_texture_pending.erase(normalized):
		return
	_digest_icons_ready = false
	_digest_icons_valid = false
	if DIGEST_VISIBLE and _log_book != null:
		render()


func _collect_pet_icons() -> Dictionary[String, String]:
	var icons: Dictionary[String, String] = {}
	_collect_snapshot_pet_icons(_own_snapshot, RocoEdgeCombatReadSideKind.MY, "my", icons)
	_collect_snapshot_pet_icons(_rival_snapshot, RocoEdgeCombatReadSideKind.RIVAL, "rival", icons)
	return icons


func _collect_snapshot_pet_icons(snapshot: RocoEdgeCombatInspectorSnapshot, _side_kind: int, side_prefix: String, out_map: Dictionary[String, String]) -> void:
	if snapshot == null:
		return
	var slots: Array[RocoEdgeCombatInspectorSlot] = []
	slots.assign(snapshot.slots())
	for slot: RocoEdgeCombatInspectorSlot in slots:
		if slot == null:
			continue
		var pet: RocoEdgeCombatInspectorPet = slot.pet()
		if pet == null:
			continue
		var pet_name := pet.display_name()
		var portrait_id := int(pet.portrait_id())
		var spirit_id := int(pet.spirit_id())
		var icon_path := _resolve_pet_icon_path(portrait_id, spirit_id, pet_name)
		if not icon_path.is_empty():
			out_map["%s:%s" % [side_prefix, pet_name]] = icon_path
			out_map["%s:%d" % [side_prefix, slot.position()]] = icon_path
			if not out_map.has(pet_name):
				out_map[pet_name] = icon_path


func _resolve_pet_icon_path(portrait_id: int, spirit_id: int, pet_name: String) -> String:
	if _runtime_host != null and _runtime_host.has_method("asset_path"):
		if portrait_id > 0:
			var key: RocoEdgeResourceKey = RocoEdgeResourceKey.spirit_icon(portrait_id)
			if key != null:
				var path := _load_or_request_pet_icon(key)
				if not path.is_empty():
					return path
		if spirit_id != portrait_id and spirit_id > 0:
			var spirit_key: RocoEdgeResourceKey = RocoEdgeResourceKey.spirit_icon(spirit_id)
			if spirit_key != null:
				var path := _load_or_request_pet_icon(spirit_key)
				if not path.is_empty():
					return path
	var candidates: Array[String] = [
		"res://Assets/Official/PetPreview/%d.png" % portrait_id,
		"res://Assets/Official/PetPreview/%d.png" % spirit_id,
		"res://Tests/Fixtures/CombatInspector/portrait-%d.png" % portrait_id,
		"res://Tests/Fixtures/CombatInspector/portrait-%d.png" % spirit_id,
	]
	for candidate: String in candidates:
		if ResourceLoader.exists(candidate):
			# Bundled images resolve through Godot's importer on their own; the
			# host only replaces them with a circular-masked upload when the
			# source file is readable (editor and local builds).
			if FileAccess.file_exists(candidate):
				_prefetch_digest_texture(candidate)
			return candidate
	if CombatLogDigest.KNOWN_PET_ICONS.has(pet_name):
		var known: String = CombatLogDigest.KNOWN_PET_ICONS[pet_name]
		if FileAccess.file_exists(known):
			_prefetch_digest_texture(known)
		return known
	return ""


## A cached portrait only becomes drawable once the host registered it as a
## texture; the decode runs on a worker, so a miss keeps the caller on its
## fallback until `on_asset_texture_ready` re-renders.
func _ensure_digest_texture(path: String) -> bool:
	if _runtime_host == null or not _runtime_host.has_method("ensure_asset_texture"):
		return true
	if _runtime_host.ensure_asset_texture(path):
		return true
	_prefetch_digest_texture(path)
	return false


func _prefetch_digest_texture(path: String) -> void:
	var normalized := path.replace("\\", "/")
	if normalized.is_empty() or _digest_texture_pending.has(normalized):
		return
	if _runtime_host != null and _runtime_host.has_method("prefetch_asset_texture"):
		if _runtime_host.prefetch_asset_texture(normalized):
			_digest_texture_pending[normalized] = true


## A cold cache reports its destination path before the file exists. Request the
## asset in that case too, not only when the host has no path yet; otherwise a
## fresh install never fetches a portrait and keeps the bundled fallback forever.
## `on_asset_cached` re-renders the digest once the request settles.
func _load_or_request_pet_icon(key: RocoEdgeResourceKey) -> String:
	# The host reports a filesystem path. Normalize separators so Windows cache
	# paths match Godot's resource-path cache used by the digest's path check.
	var path := str(_runtime_host.asset_path(key)).replace("\\", "/")
	if not path.is_empty() and (ResourceLoader.exists(path) or FileAccess.file_exists(path)):
		if _ensure_digest_texture(path):
			return path
		# The file is already on disk; wait for `asset_texture_ready` instead of
		# calling `cache_asset`, which immediately echoes `asset_cached` and turns
		# a full texture cache into an infinite per-frame render loop.
		return ""
	_request_digest_icon(key)
	return ""


func _allocate_digest_asset_request_id() -> int:
	if _runtime_host == null:
		return 0
	if _runtime_host.has_method("allocate_asset_request_id"):
		return int(_runtime_host.allocate_asset_request_id())
	if _runtime_host.has_method("allocate_request_id"):
		return int(_runtime_host.allocate_request_id())
	return 0


func _has_digest_asset_allocator() -> bool:
	return _runtime_host != null and (
		_runtime_host.has_method("allocate_asset_request_id")
		or _runtime_host.has_method("allocate_request_id")
	)


## Ask the host for a portrait at most once per unresolved key. The digest
## re-resolves its icons whenever the roster or the log changes, so an
## unguarded request here re-enters the host for every slot on every render.
func _request_digest_icon(key: RocoEdgeResourceKey) -> void:
	if _runtime_host == null:
		return
	if not _runtime_host.has_method("cache_asset") or not _has_digest_asset_allocator():
		return
	if _digest_icon_failed.any(func(failed: RocoEdgeResourceKey) -> bool: return failed.equals(key)):
		return
	if _digest_icon_waiting.any(func(waiting: RocoEdgeResourceKey) -> bool: return waiting.equals(key)):
		return
	for requested: RocoEdgeResourceKey in _digest_icon_requests.values():
		if requested.equals(key):
			return
	var has_capacity_check: bool = _runtime_host.has_method("can_schedule_asset_image")
	if has_capacity_check and not _runtime_host.can_schedule_asset_image():
		_digest_icon_waiting.append(key)
		return
	var request_id := _allocate_digest_asset_request_id()
	if request_id <= 0:
		return
	if not _runtime_host.cache_asset(request_id, key):
		if not has_capacity_check or not _runtime_host.can_schedule_asset_image():
			_digest_icon_waiting.append(key)
		else:
			# The lane still has capacity, so cache_asset refused this key permanently.
			_digest_icon_failed.append(key)
		return
	_digest_icon_requests[request_id] = key


## A slot freed: admit waiting portraits while the host's image lane has room.
## `can_schedule_asset_image` is the same bound `cache_asset` enforces, so an
## admitted request is not refused; a refusal while capacity stays available is
## retired as failed so one invalid key cannot head-of-line block the queue.
func _retry_waiting_digest_icons() -> void:
	if _digest_icon_waiting.is_empty() or _runtime_host == null:
		return
	if not _runtime_host.has_method("cache_asset") or not _has_digest_asset_allocator():
		return
	var has_capacity_check: bool = _runtime_host.has_method("can_schedule_asset_image")
	while not _digest_icon_waiting.is_empty():
		if has_capacity_check and not _runtime_host.can_schedule_asset_image():
			return
		var key: RocoEdgeResourceKey = _digest_icon_waiting[0]
		var request_id := _allocate_digest_asset_request_id()
		if request_id <= 0:
			return
		if not _runtime_host.cache_asset(request_id, key):
			if not has_capacity_check or not _runtime_host.can_schedule_asset_image():
				return
			_digest_icon_waiting.remove_at(0)
			_digest_icon_failed.append(key)
			continue
		_digest_icon_waiting.remove_at(0)
		_digest_icon_requests[request_id] = key


func _on_concise_tab_pressed() -> void:
	set_mode(CombatLogDigest.Mode.CONCISE)


func _on_full_tab_pressed() -> void:
	set_mode(CombatLogDigest.Mode.FULL)


func set_mode(mode: int) -> void:
	_digest_mode = mode
	if _digest_concise_tab != null:
		_digest_concise_tab.button_pressed = (_digest_mode == CombatLogDigest.Mode.CONCISE)
	if _digest_full_tab != null:
		_digest_full_tab.button_pressed = (_digest_mode == CombatLogDigest.Mode.FULL)
	if _node_ready():
		_digest_scroll.visible = _digest_mode == CombatLogDigest.Mode.CONCISE
		_waterfall.set_visible(_digest_mode == CombatLogDigest.Mode.FULL)
	render()


func _on_timeline_meta_clicked(meta: Variant) -> void:
	var value := str(meta)
	if value.begins_with("round:"):
		var round_num := int(value.substr(6))
		jump_to_round(round_num)


func _on_timeline_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			if _timeline_scroll != null:
				_timeline_scroll.scroll_vertical -= 30
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			if _timeline_scroll != null:
				_timeline_scroll.scroll_vertical += 30


func _on_digest_meta_clicked(meta: Variant) -> void:
	var value := str(meta)
	if value.begins_with("round:"):
		var round_num := int(value.substr(6))
		if _replay_frame != null:
			var target := _replay_frame.round_target(round_num)
			if target != null:
				replay_seek_requested.emit(target.position())
		jump_to_round(round_num)


func jump_to_round(round_number: int) -> void:
	if not _node_ready(): return
	if _digest_mode == CombatLogDigest.Mode.FULL:
		_waterfall.select(_log_book, _digest_pet_icons(), round_number)
		return
	if _digest_text == null or _digest_scroll == null: return
	var bar := _digest_scroll.get_v_scroll_bar()
	var latest_round := -1
	if _log_book != null:
		for section in _log_book.sections():
			var value := section.round()
			if value != null:
				latest_round = value.value()
	if latest_round >= 0 and round_number >= latest_round:
		jump_to_latest_round()
		return
	if not _digest_round_paragraphs.has(round_number): return
	# Tables lay out their cells' internal newlines differently from the raw
	# block text, so paragraph indices computed by the formatter drift down the
	# document. Resolve the round's rendered line first; the paragraph map is
	# only a fallback for content that cannot be found in the parsed text.
	var offset := _round_scroll_offset(round_number)
	if offset <= 0 and round_number > 0:
		var p: int = _digest_round_paragraphs[round_number]
		var p_count := _digest_text.get_paragraph_count()
		if p >= p_count:
			p = maxi(0, p_count - 1)
		offset = int(_digest_text.get_paragraph_offset(p))
	if round_number > 0 and offset <= 0:
		if bar != null and latest_round > 0:
			offset = int((float(round_number) / float(latest_round)) * (bar.max_value - bar.page))
	_digest_scroll.scroll_vertical = offset
	_digest_has_scrolled = true
	_sync_timeline_scroll(round_number, latest_round)


func _round_scroll_offset(round_number: int) -> int:
	var label := _round_label(round_number)
	if label.is_empty():
		return 0
	var parsed := _digest_text.get_parsed_text()
	var index := parsed.find(label)
	if index < 0:
		return 0
	var line := _digest_text.get_character_line(index)
	if line < 0:
		return 0
	return maxi(0, int(_digest_text.get_line_offset(line)))


func _round_label(round_number: int) -> String:
	if _log_book == null:
		return ""
	for section in _log_book.sections():
		var value := section.round()
		if value != null and value.value() == round_number:
			return section.label()
	return ""


func _sync_timeline_scroll(round_number: int, latest_round: int) -> void:
	if _timeline_scroll == null or latest_round <= 0:
		return
	var t_bar := _timeline_scroll.get_v_scroll_bar()
	if t_bar == null or t_bar.max_value <= 0:
		return
	var ratio := clampf(float(round_number) / float(latest_round), 0.0, 1.0)
	_timeline_scroll.scroll_vertical = int(ratio * (t_bar.max_value - t_bar.page))


func jump_to_latest_round() -> void:
	if not _node_ready(): return
	if _digest_mode == CombatLogDigest.Mode.FULL:
		_waterfall.jump_to_latest(_log_book, _digest_pet_icons())
		return
	if _digest_scroll == null: return
	var bar := _digest_scroll.get_v_scroll_bar()
	_digest_scroll.scroll_vertical = int(bar.max_value - bar.page)
	if _timeline_scroll != null:
		var t_bar := _timeline_scroll.get_v_scroll_bar()
		if t_bar != null and t_bar.max_value > t_bar.page:
			_timeline_scroll.scroll_vertical = int(t_bar.max_value - t_bar.page)
	_digest_has_scrolled = false


## Follow new rounds only while the reader is at the bottom; a reader who
## scrolled up keeps their place instead of being pulled to the latest block.
func _apply_digest_scroll(previous: int, follow: bool) -> void:
	if not _node_ready(): return
	_digest_scroll_previous = previous
	_digest_scroll_follow = follow
	_digest_scroll_frames = 4
	_schedule_digest_scroll_frame()


## fit_content publishes the table's height a few layout frames after the text
## changes; scrolling before that clamps the value back to zero. The wake-up
## runs on the SceneTree signal so teardown cannot resume a freed owner.
func _schedule_digest_scroll_frame() -> void:
	if not _inside_tree() or not _node_ready() or _digest_scroll == null: return
	var tree := _tree()
	if tree == null: return
	var callback := Callable(self, "_on_digest_scroll_frame")
	if not tree.process_frame.is_connected(callback):
		tree.process_frame.connect(callback, CONNECT_ONE_SHOT)


func _on_digest_scroll_frame() -> void:
	if not _inside_tree() or not _node_ready() or _digest_scroll == null: return
	var bar := _digest_scroll.get_v_scroll_bar()
	var max_bottom := int(bar.max_value - bar.page)
	_digest_scroll_frames -= 1
	if max_bottom <= 0 and _digest_scroll_frames > 0:
		_schedule_digest_scroll_frame()
		return
	var follow := _digest_scroll_follow
	if follow:
		_digest_scroll.scroll_vertical = max_bottom
		_digest_has_scrolled = false
	else:
		_digest_scroll.scroll_vertical = mini(_digest_scroll_previous, max_bottom)
	if _timeline_scroll != null:
		var t_bar := _timeline_scroll.get_v_scroll_bar()
		if t_bar != null and t_bar.max_value > t_bar.page:
			var max_t := t_bar.max_value - t_bar.page
			if follow:
				_timeline_scroll.scroll_vertical = int(max_t)
			elif max_bottom > 0:
				var ratio := clampf(float(_digest_scroll.scroll_vertical) / float(max_bottom), 0.0, 1.0)
				_timeline_scroll.scroll_vertical = int(ratio * max_t)
	_digest_scroll_frames = 0


func _on_digest_scroll_value_changed(val: float) -> void:
	if _syncing_scroll or not _node_ready() or _timeline_scroll == null or _digest_scroll == null:
		return
	var bar := _digest_scroll.get_v_scroll_bar()
	var t_bar := _timeline_scroll.get_v_scroll_bar()
	if bar == null or t_bar == null:
		return
	var max_d := bar.max_value - bar.page
	var max_t := t_bar.max_value - t_bar.page
	if max_d > 0.0 and max_t > 0.0:
		_syncing_scroll = true
		var ratio := clampf(val / max_d, 0.0, 1.0)
		_timeline_scroll.scroll_vertical = int(ratio * max_t)
		_syncing_scroll = false
	if max_d > 0.0 and val < max_d - 6.0:
		_digest_has_scrolled = true
	elif max_d > 0.0 and val >= max_d - 6.0:
		_digest_has_scrolled = false


func _on_timeline_scroll_value_changed(val: float) -> void:
	if _syncing_scroll or not _node_ready() or _timeline_scroll == null or _digest_scroll == null:
		return
	var bar := _digest_scroll.get_v_scroll_bar()
	var t_bar := _timeline_scroll.get_v_scroll_bar()
	if bar == null or t_bar == null:
		return
	var max_d := bar.max_value - bar.page
	var max_t := t_bar.max_value - t_bar.page
	if max_d > 0.0 and max_t > 0.0:
		_syncing_scroll = true
		var ratio := clampf(val / max_t, 0.0, 1.0)
		_digest_scroll.scroll_vertical = int(ratio * max_d)
		_syncing_scroll = false
	if max_d > 0.0 and _digest_scroll.scroll_vertical < max_d - 6.0:
		_digest_has_scrolled = true
	elif max_d > 0.0 and _digest_scroll.scroll_vertical >= max_d - 6.0:
		_digest_has_scrolled = false


func _node_ready() -> bool:
	return _root != null and is_instance_valid(_root) and _root.is_node_ready()


func _inside_tree() -> bool:
	return _root != null and is_instance_valid(_root) and _root.is_inside_tree()


func _tree() -> SceneTree:
	return _root.get_tree() if _root != null and is_instance_valid(_root) else null
