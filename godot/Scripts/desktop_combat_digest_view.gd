extends RefCounted
class_name RocoEdgeDesktopCombatDigestView

## The inspector's side-column unified battle digest and round timeline.
##
## Portrait single source of truth:
## - Visible inspector cells already load every pet portrait through
##   `RocoEdgeOfficialRemoteImage` -> `prepare_asset_image` -> `MediaCache::Entry::Image`.
## - This view borrows each cell's loaded `Texture2D` directly and patches
##   inline avatars in place with `RichTextLabel.update_image`, producing zero
##   duplicate disk reads, decodes, masks, or GPU textures.
## - Only when a side's cells are hidden (or detached in headless checks) does
##   this view request `RocoEdgeResourceKey.spirit_icon(portrait_id)` through
##   the exact same `prepare_asset_image` / `MediaCache::Entry::Image` cache.

const CombatLogDigest = preload("res://Scripts/combat_log_digest.gd")
const MediaResultBinding = preload("res://Scripts/media_result_binding.gd")
const AVATAR_FALLBACK_TEXTURE: Texture2D = preload("res://Assets/Official/PetPreview/icon.png")
const DIGEST_VISIBLE := true
const AVATAR_ICON_SIZE := 15
## Bound synchronous native removals even when a round contains many actions.
const MAX_REWRITTEN_PARAGRAPHS := 24

## A round link in the timeline or digest asked to jump to a replay position.
signal replay_seek_requested(position: int)

var _root: Control = null
var _runtime_host: Variant = null
var _attached := false
var _own_cells: Array[RocoEdgeCombatInspectorCell] = []
var _rival_cells: Array[RocoEdgeCombatInspectorCell] = []
## Which digest side each physical inspector cell array currently renders.
## The footer can bind the own roster into the rival panel's cells, so array
## membership alone never identifies the displayed side.
var _own_cells_side: int = RocoEdgeCombatReadSideKind.MY
var _rival_cells_side: int = RocoEdgeCombatReadSideKind.RIVAL
var _own_snapshot: RocoEdgeCombatInspectorSnapshot
var _rival_snapshot: RocoEdgeCombatInspectorSnapshot
var _log_book: RocoEdgeCombatLogDisplayBook
var _replay_frame: RocoEdgeReplayStageView = null
var _digest_has_scrolled := false
var _digest_scroll_previous := 0.0
var _digest_scroll_follow := false
var _digest_scroll_frames := 0
var _digest_round_paragraphs: Dictionary[int, int] = {}
var _digest := CombatLogDigest.DigestBuilder.new()
var _digest_text_shown := ""
var _timeline_text_shown := ""
var _digest_full_rebuilds := 0
var _roster_signature := ""
var _syncing_scroll := false

## Hidden-side fallback lane sharing `prepare_asset_image` / `MediaCache::Entry::Image`.
## Bounded strictly to the active battle roster (at most 12 portrait IDs),
## pruned on roster change and cleared on `clear()` / `bind_host()`.
var _media_binding := MediaResultBinding.new()
var _listening_portrait_images := false
var _portrait_requests: Dictionary[int, int] = {}
var _waiting_portraits: Array[int] = []
var _failed_portraits: Dictionary[int, bool] = {}
var _pending_uploads: Dictionary[int, RocoEdgePreparedImage] = {}
var _hidden_textures: Dictionary[int, Texture2D] = {}

var _digest_jump_latest: Button
var _timeline_scroll: Control
var _timeline_text: RichTextLabel
var _digest_scroll: Control
var _digest_text: RichTextLabel
var _digest_touch_scroll: RocoEdgeTouchScroll = null
var _timeline_touch_scroll: RocoEdgeTouchScroll = null


func _init() -> void:
	_media_binding.discarded.connect(_on_portrait_request_discarded)
	_media_binding.capacity_changed.connect(_retry_waiting_portraits)


## Resolve the authored digest nodes and wire their signals. Passing the
## inspector's own/rival cell arrays lets the digest share cell textures directly.
func attach(
	root: Control,
	own_cells: Array[RocoEdgeCombatInspectorCell] = [],
	rival_cells: Array[RocoEdgeCombatInspectorCell] = []
) -> void:
	if _attached or root == null:
		return
	_attached = true
	_root = root
	_own_cells = own_cells
	_rival_cells = rival_cells
	_digest_jump_latest = root.get_node("Layout/DigestPanel/Header/JumpLatest") as Button
	_timeline_scroll = root.get_node("Layout/DigestPanel/TimelineScroll") as Control
	_timeline_text = root.get_node("Layout/DigestPanel/TimelineScroll/TimelineText") as RichTextLabel
	_digest_scroll = root.get_node("Layout/DigestPanel/Scroll") as Control
	_digest_text = root.get_node("Layout/DigestPanel/Scroll/Text") as RichTextLabel
	_digest_jump_latest.pressed.connect(jump_to_latest_round)
	_timeline_text.meta_clicked.connect(_handle_round_meta_clicked)
	_digest_text.meta_clicked.connect(_handle_round_meta_clicked)
	_digest_scroll.visible = true
	var bar := _digest_v_scroll_bar()
	if bar != null:
		_configure_hidden_scrollbar(bar)
		bar.value_changed.connect(_sync_paired_scroll.bind(true))
		_digest_touch_scroll = RocoEdgeTouchScroll.new(bar)
		_digest_touch_scroll.watch(_digest_text)
	var t_bar := _timeline_v_scroll_bar()
	if t_bar != null:
		_configure_hidden_scrollbar(t_bar)
		t_bar.value_changed.connect(_sync_paired_scroll.bind(false))
		_timeline_touch_scroll = RocoEdgeTouchScroll.new(t_bar)
		_timeline_touch_scroll.watch(_timeline_text)
	_digest_scroll.visibility_changed.connect(_on_digest_visibility_changed)


func _cancel_touch_scroll() -> void:
	if _digest_touch_scroll != null:
		_digest_touch_scroll.cancel()
	if _timeline_touch_scroll != null:
		_timeline_touch_scroll.cancel()


func _on_digest_visibility_changed() -> void:
	if _digest_scroll == null or not _digest_scroll.is_visible_in_tree():
		_cancel_touch_scroll()


static func _configure_hidden_scrollbar(bar: VScrollBar) -> void:
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.modulate.a = 0.0


func _digest_v_scroll_bar() -> VScrollBar:
	return _digest_text.get_v_scroll_bar() if _digest_text != null else null


func _timeline_v_scroll_bar() -> VScrollBar:
	return _timeline_text.get_v_scroll_bar() if _timeline_text != null else null


static func _scroll_max(bar: VScrollBar) -> float:
	if bar == null:
		return 0.0
	return maxf(0.0, bar.max_value - bar.page)


## Rebinding or swapping the footer changes which snapshot an inspector cell
## array displays without changing its array identity. The inspector reports
## that mapping so avatar borrowing follows the visible display, not the name.
func set_cell_sides(own_cells_side: int, rival_cells_side: int) -> void:
	_own_cells_side = own_cells_side
	_rival_cells_side = rival_cells_side


func refresh_avatar_bindings() -> void:
	_sync_avatar_textures()


func _cancel_portrait_requests(host: Variant) -> void:
	if is_instance_valid(host) and host.has_method("cancel_asset_request"):
		for request_id: int in _portrait_requests.keys():
			if request_id > 0:
				host.cancel_asset_request(request_id)
	_media_binding.disconnect_all()
	_listening_portrait_images = false
	_portrait_requests.clear()
	_waiting_portraits.clear()
	_failed_portraits.clear()
	_hidden_textures.clear()
	_pending_uploads.clear()
	_cancel_upload_wake()


func bind_host(runtime_host: Variant) -> void:
	_cancel_portrait_requests(_runtime_host)
	_runtime_host = runtime_host
	_roster_signature = ""
	if _runtime_host != null and not _digest_text_shown.is_empty():
		_sync_avatar_textures()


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
		parts.append("%d:%d:%s" % [slot.position(), int(pet.portrait_id()), pet.display_name()])
	return "|".join(parts)


static func _roster_icon_signature(own: RocoEdgeCombatInspectorSnapshot, rival: RocoEdgeCombatInspectorSnapshot) -> String:
	return "%s//%s" % [_snapshot_icon_signature(own), _snapshot_icon_signature(rival)]


func set_snapshots(own: RocoEdgeCombatInspectorSnapshot, rival: RocoEdgeCombatInspectorSnapshot) -> bool:
	var next_signature := _roster_icon_signature(own, rival)
	var changed := next_signature != _roster_signature
	_own_snapshot = own
	_rival_snapshot = rival
	if changed:
		_roster_signature = next_signature
		_failed_portraits.clear()
		_prune_hidden_textures()
		if not _digest_text_shown.is_empty():
			_sync_avatar_textures()
	return changed


func show_combat_log(book: RocoEdgeCombatLogDisplayBook) -> void:
	if _apply_log_book(book):
		render()


func show_frame(
	own: RocoEdgeCombatInspectorSnapshot,
	rival: RocoEdgeCombatInspectorSnapshot,
	book: RocoEdgeCombatLogDisplayBook
) -> void:
	var roster_changed := set_snapshots(own, rival)
	if _apply_log_book(book):
		render()
	elif roster_changed and not _digest_text_shown.is_empty():
		_sync_avatar_textures()


func _apply_log_book(book: RocoEdgeCombatLogDisplayBook) -> bool:
	if book == null:
		if _log_book == null:
			return false
		_log_book = null
		return true
	if _log_book == book:
		return false
	if _log_book != null and _log_book.same_content(book):
		return false
	_log_book = book
	return true


func render_if_active() -> void:
	if DIGEST_VISIBLE and _log_book != null:
		render()


func set_replay_frame(frame: RocoEdgeReplayStageView) -> void:
	_replay_frame = frame


func is_replay() -> bool:
	return _replay_frame != null


func clear() -> void:
	_cancel_touch_scroll()
	_cancel_portrait_requests(_runtime_host)
	_roster_signature = ""
	_digest_has_scrolled = false
	_timeline_text_shown = ""
	_digest_text_shown = ""
	_log_book = null
	_replay_frame = null
	render()


func render() -> void:
	if not DIGEST_VISIBLE or not _node_ready():
		return
	_digest_scroll.visible = true
	var update: CombatLogDigest.DigestUpdate
	if _log_book != null:
		update = _digest.update(_log_book, _root.theme)
		if not update.changed:
			_sync_avatar_textures()
			return
		_digest_round_paragraphs = update.round_paragraphs
	else:
		update = CombatLogDigest.DigestUpdate.new()
		_digest.reset()
		_digest_round_paragraphs.clear()
	var previous := 0.0
	var follow := true
	var bar := _digest_v_scroll_bar()
	if bar != null:
		var max_prev := _scroll_max(bar)
		previous = bar.value
		follow = not _digest_has_scrolled or max_prev <= 0.0 or previous >= max_prev - 6.0
	var previously_syncing := _syncing_scroll
	_syncing_scroll = true
	_install_timeline_document(_timeline_text, _timeline_text_shown, update.timeline, update.appended_timeline, update.timeline_rewrite)
	_install_digest_document(_digest_text, _digest_text_shown, update.text, update.appended_text, update.text_rewrite)
	_timeline_text_shown = update.timeline
	_digest_text_shown = update.text
	_syncing_scroll = previously_syncing
	_apply_digest_scroll.call_deferred(previous, follow)


## Called when any inspector pet cell finishes loading its portrait artwork.
## Updates every matching inline avatar in place without rebuilding the document.
func on_cell_portrait_loaded(cell: RocoEdgeCombatInspectorCell) -> void:
	if cell == null or _digest_text == null or _digest_text_shown.is_empty():
		return
	var tex := cell.portrait_texture()
	if tex == null:
		return
	var own_index := _own_cells.find(cell)
	if own_index >= 0 and _cell_matches_snapshot_slot(cell, own_index, _own_cells_side):
		_apply_cell_portrait(cell, _own_cells_side, own_index + 1, tex)
	var rival_index := _rival_cells.find(cell)
	if rival_index >= 0 and _cell_matches_snapshot_slot(cell, rival_index, _rival_cells_side):
		_apply_cell_portrait(cell, _rival_cells_side, rival_index + 1, tex)


func _apply_cell_portrait(
	cell: RocoEdgeCombatInspectorCell,
	side: int,
	position: int,
	tex: Texture2D
) -> void:
	var side_prefix := _side_prefix(side)
	if side_prefix.is_empty():
		return
	var pet := cell.current_pet()
	_apply_slot_avatar_keys(side_prefix, position, pet.display_name() if pet != null else "", tex)


func on_asset_request_slot_available() -> void:
	_retry_waiting_portraits()


func _install_digest_document(
	label: RichTextLabel,
	shown: String,
	text: String,
	appended: String,
	rewrite: CombatLogDigest.TailRewrite
) -> void:
	if shown == text and (not text.is_empty() or label.get_paragraph_count() == 0):
		return
	if not shown.is_empty() and not appended.is_empty():
		_append_markup_with_avatars(label, appended)
		return
	if (rewrite != null and not shown.is_empty() and label.is_ready() and rewrite.first > 0
			and rewrite.previous_count - rewrite.first <= MAX_REWRITTEN_PARAGRAPHS
			and label.get_paragraph_count() == rewrite.previous_count):
		label.deselect()
		for _index: int in range(rewrite.first, rewrite.previous_count):
			if not label.remove_paragraph(rewrite.first): break
		if label.get_paragraph_count() == rewrite.first:
			_append_markup_with_avatars(label, rewrite.suffix)
			if label.get_paragraph_count() == rewrite.first + rewrite.suffix.count("\n") + 1:
				return
	if not shown.is_empty():
		_digest_full_rebuilds += 1
	label.clear()
	if not text.is_empty():
		_append_markup_with_avatars(label, text)


func _append_markup_with_avatars(label: RichTextLabel, markup: String) -> void:
	if not markup.contains(CombatLogDigest.AVATAR_TOKEN_DELIM):
		label.append_text(markup)
		return
	var segments := markup.split(CombatLogDigest.AVATAR_TOKEN_DELIM)
	for index in range(segments.size()):
		var segment := segments[index]
		if index % 2 == 0:
			if not segment.is_empty():
				label.append_text(segment)
		elif segment.begins_with(CombatLogDigest.AVATAR_TOKEN_PREFIX):
			var key := segment.substr(CombatLogDigest.AVATAR_TOKEN_PREFIX.length())
			var tex := _resolve_avatar_texture(key)
			label.add_image(tex, AVATAR_ICON_SIZE, AVATAR_ICON_SIZE, Color.WHITE, INLINE_ALIGNMENT_CENTER, Rect2(), key)


static func _install_timeline_document(
	label: RichTextLabel,
	shown: String,
	text: String,
	appended: String,
	rewrite: CombatLogDigest.TailRewrite
) -> void:
	if shown == text and (not text.is_empty() or label.text.is_empty()):
		return
	if not shown.is_empty() and not appended.is_empty():
		label.append_text(appended)
		return
	if (rewrite != null and not shown.is_empty() and label.is_ready() and rewrite.first > 0
			and rewrite.previous_count - rewrite.first <= MAX_REWRITTEN_PARAGRAPHS
			and label.get_paragraph_count() == rewrite.previous_count):
		label.deselect()
		for _index: int in range(rewrite.first, rewrite.previous_count):
			if not label.remove_paragraph(rewrite.first): break
		if label.get_paragraph_count() == rewrite.first:
			label.append_text(rewrite.suffix)
			if label.get_paragraph_count() == rewrite.first + rewrite.suffix.count("\n") + 1: return
	if label.text == text:
		label.text = ""
	label.text = text


func _resolve_avatar_texture(key: String) -> Texture2D:
	var cell := _cell_for_avatar_key(key)
	if cell != null:
		var cell_tex := cell.portrait_texture()
		if cell_tex != null:
			return cell_tex
		# Visible inspector cells already own the `prepare_asset_image` request
		# for this slot; keep the placeholder until `on_cell_portrait_loaded`.
		if cell.is_visible_in_tree():
			return AVATAR_FALLBACK_TEXTURE
	var portrait_id := _portrait_id_for_avatar_key(key)
	if portrait_id > 0:
		var cached: Texture2D = _hidden_textures.get(portrait_id)
		if cached != null:
			return cached
		_request_hidden_side_portrait(portrait_id)
	return AVATAR_FALLBACK_TEXTURE


func _sync_avatar_textures() -> void:
	if _digest_text == null or _digest_text_shown.is_empty():
		return
	_sync_side_avatars("my", _own_snapshot)
	_sync_side_avatars("rival", _rival_snapshot)


func _sync_side_avatars(
	side_prefix: String,
	snapshot: RocoEdgeCombatInspectorSnapshot
) -> void:
	if snapshot == null:
		return
	var side := RocoEdgeCombatReadSideKind.MY if side_prefix == "my" else RocoEdgeCombatReadSideKind.RIVAL
	var slots: Array[RocoEdgeCombatInspectorSlot] = []
	slots.assign(snapshot.slots())
	for slot: RocoEdgeCombatInspectorSlot in slots:
		if slot == null or slot.pet() == null:
			continue
		var pet := slot.pet()
		var pos := int(slot.position())
		if pos <= 0:
			continue
		var cell := _visible_cell_for_slot(side, pos, pet)
		if cell != null:
			var cell_tex := cell.portrait_texture()
			if cell_tex != null:
				_apply_slot_avatar_keys(side_prefix, pos, pet.display_name(), cell_tex)
			else:
				# The visible cell owns this portrait's load; never keep the
				# previous pet's borrowed texture at the shared positional key.
				_apply_slot_avatar_keys(side_prefix, pos, pet.display_name(), AVATAR_FALLBACK_TEXTURE)
			continue
		var portrait_id := int(pet.portrait_id())
		if portrait_id <= 0:
			continue
		var tex: Texture2D = _hidden_textures.get(portrait_id)
		if tex != null:
			_apply_slot_avatar_keys(side_prefix, pos, pet.display_name(), tex)
		else:
			_apply_slot_avatar_keys(side_prefix, pos, pet.display_name(), AVATAR_FALLBACK_TEXTURE)
			_request_hidden_side_portrait(portrait_id)


static func _side_prefix(side: int) -> String:
	if side == RocoEdgeCombatReadSideKind.MY:
		return "my"
	if side == RocoEdgeCombatReadSideKind.RIVAL:
		return "rival"
	return ""


static func _avatar_key_side(key: String) -> int:
	if key.begins_with("my:"):
		return RocoEdgeCombatReadSideKind.MY
	if key.begins_with("rival:"):
		return RocoEdgeCombatReadSideKind.RIVAL
	return -1


func _side_snapshot(side: int) -> RocoEdgeCombatInspectorSnapshot:
	if side == RocoEdgeCombatReadSideKind.MY:
		return _own_snapshot
	if side == RocoEdgeCombatReadSideKind.RIVAL:
		return _rival_snapshot
	return null


func _slot_for_position(
	snapshot: RocoEdgeCombatInspectorSnapshot,
	position: int
) -> RocoEdgeCombatInspectorSlot:
	if snapshot == null or position <= 0:
		return null
	var slots: Array[RocoEdgeCombatInspectorSlot] = []
	slots.assign(snapshot.slots())
	for slot: RocoEdgeCombatInspectorSlot in slots:
		if slot != null and int(slot.position()) == position:
			return slot
	return null


func _slot_for_avatar_key(key: String) -> RocoEdgeCombatInspectorSlot:
	var side := _avatar_key_side(key)
	if side < 0:
		return null
	var rest := key.substr(3) if side == RocoEdgeCombatReadSideKind.MY else key.substr(6)
	var snapshot := _side_snapshot(side)
	if snapshot == null:
		return null
	if rest.is_valid_int():
		return _slot_for_position(snapshot, rest.to_int())
	var slots: Array[RocoEdgeCombatInspectorSlot] = []
	slots.assign(snapshot.slots())
	if rest.begins_with("name:"):
		var target_name := rest.substr(5)
		for slot: RocoEdgeCombatInspectorSlot in slots:
			if slot != null and slot.pet() != null and slot.pet().display_name() == target_name:
				return slot
		return null
	if rest == "default":
		for slot: RocoEdgeCombatInspectorSlot in slots:
			if slot != null and slot.pet() != null:
				return slot
	return null


static func _cell_displays_pet(
	cell: RocoEdgeCombatInspectorCell,
	pet: RocoEdgeCombatInspectorPet
) -> bool:
	if cell == null or pet == null or not cell.is_visible_in_tree():
		return false
	var current := cell.current_pet()
	if current == null:
		return false
	return (
		current.spirit_id() == pet.spirit_id()
		and current.portrait_id() == pet.portrait_id()
		and current.display_name() == pet.display_name()
	)


func _visible_cell_for_slot(
	side: int,
	position: int,
	pet: RocoEdgeCombatInspectorPet
) -> RocoEdgeCombatInspectorCell:
	if side < 0 or position < 1 or pet == null:
		return null
	if _own_cells_side == side and position <= _own_cells.size():
		var own := _own_cells[position - 1]
		if _cell_displays_pet(own, pet):
			return own
	if _rival_cells_side == side and position <= _rival_cells.size():
		var rival := _rival_cells[position - 1]
		if _cell_displays_pet(rival, pet):
			return rival
	return null


func _cell_matches_snapshot_slot(
	cell: RocoEdgeCombatInspectorCell,
	index: int,
	side: int
) -> bool:
	var snapshot := _side_snapshot(side)
	if cell == null or snapshot == null:
		return false
	var slot := _slot_for_position(snapshot, index + 1)
	if slot == null or slot.pet() == null:
		return false
	return _cell_displays_pet(cell, slot.pet())


func _cell_for_avatar_key(key: String) -> RocoEdgeCombatInspectorCell:
	var side := _avatar_key_side(key)
	var slot := _slot_for_avatar_key(key)
	if side < 0 or slot == null or slot.pet() == null:
		return null
	return _visible_cell_for_slot(side, int(slot.position()), slot.pet())


func _portrait_id_for_avatar_key(key: String) -> int:
	var slot := _slot_for_avatar_key(key)
	if slot == null or slot.pet() == null:
		return 0
	return int(slot.pet().portrait_id())


func _apply_slot_avatar_keys(side_prefix: String, position: int, pet_name: String, tex: Texture2D) -> void:
	if _digest_text == null or tex == null:
		return
	_digest_text.update_image("%s:%d" % [side_prefix, position], RichTextLabel.UPDATE_TEXTURE, tex)
	if not pet_name.is_empty():
		_digest_text.update_image("%s:name:%s" % [side_prefix, pet_name], RichTextLabel.UPDATE_TEXTURE, tex)
	if position == 1:
		_digest_text.update_image("%s:default" % side_prefix, RichTextLabel.UPDATE_TEXTURE, tex)


func _update_avatar_for_portrait_id(portrait_id: int, tex: Texture2D) -> void:
	if _digest_text == null or _digest_text_shown.is_empty() or tex == null:
		return
	var pairs: Array[Variant] = [["my", _own_snapshot], ["rival", _rival_snapshot]]
	for pair: Variant in pairs:
		var side_prefix := str(pair[0])
		var snapshot: RocoEdgeCombatInspectorSnapshot = pair[1]
		if snapshot == null:
			continue
		var slots: Array[RocoEdgeCombatInspectorSlot] = []
		slots.assign(snapshot.slots())
		for slot: RocoEdgeCombatInspectorSlot in slots:
			if slot != null and slot.pet() != null and int(slot.pet().portrait_id()) == portrait_id:
				_apply_slot_avatar_keys(side_prefix, int(slot.position()), slot.pet().display_name(), tex)


func _prune_hidden_textures() -> void:
	var active: Dictionary[int, bool] = {}
	for snapshot: RocoEdgeCombatInspectorSnapshot in [_own_snapshot, _rival_snapshot]:
		if snapshot == null:
			continue
		var slots: Array[RocoEdgeCombatInspectorSlot] = []
		slots.assign(snapshot.slots())
		for slot: RocoEdgeCombatInspectorSlot in slots:
			if slot != null and slot.pet() != null and int(slot.pet().portrait_id()) > 0:
				active[int(slot.pet().portrait_id())] = true
	for pid: int in _hidden_textures.keys():
		if not active.has(pid):
			_hidden_textures.erase(pid)

	for pid: int in _pending_uploads.keys():
		if not active.has(pid):
			_pending_uploads.erase(pid)
	if _pending_uploads.is_empty():
		_cancel_upload_wake()
	for pid: int in _waiting_portraits.duplicate():
		if not active.has(pid):
			_waiting_portraits.erase(pid)
	for id: int in _portrait_requests.keys():
		if active.has(_portrait_requests[id]):
			continue
		_portrait_requests.erase(id)
		if is_instance_valid(_runtime_host) and _runtime_host.has_method("cancel_asset_request"):
			_runtime_host.cancel_asset_request(id)
	_sync_portrait_image_listeners()


func _sync_portrait_image_listeners() -> void:
	var want := not _portrait_requests.is_empty() and _runtime_host != null and is_instance_valid(_runtime_host)
	if want == _listening_portrait_images:
		return
	_listening_portrait_images = want
	if want:
		if _runtime_host.has_signal("asset_image_ready"):
			_media_binding.connect_to(_runtime_host, &"asset_image_ready", _on_portrait_image_ready, CONNECT_DEFERRED)
		if _runtime_host.has_signal("asset_image_failed"):
			_media_binding.connect_to(_runtime_host, &"asset_image_failed", _on_portrait_image_failed, CONNECT_DEFERRED)
	else:
		_media_binding.disconnect_all()


## Returns 1 if submitted, 0 if capacity-blocked (keep waiting), -1 if terminal/invalid.
func _try_submit_portrait_request(portrait_id: int) -> int:
	if _runtime_host == null or not _runtime_host.has_method("prepare_asset_image"):
		return -1
	var key := RocoEdgeResourceKey.spirit_icon(portrait_id)
	if key == null:
		_failed_portraits[portrait_id] = true
		return -1
	if _runtime_host.has_method("phase") and int(_runtime_host.phase()) != RocoEdgeHostPhase.READY:
		return 0
	var has_capacity_check: bool = _runtime_host.has_method("can_schedule_asset_image")
	if has_capacity_check and not _runtime_host.can_schedule_asset_image():
		return 0
	var request_id := _allocate_asset_request_id()
	if request_id <= 0:
		return -1
	_portrait_requests[request_id] = portrait_id
	_sync_portrait_image_listeners()
	if not _runtime_host.prepare_asset_image(request_id, key):
		_portrait_requests.erase(request_id)
		_sync_portrait_image_listeners()
		if not has_capacity_check or not _runtime_host.can_schedule_asset_image():
			return 0
		_failed_portraits[portrait_id] = true
		return -1
	return 1


func _request_hidden_side_portrait(portrait_id: int) -> void:
	if portrait_id <= 0 or _hidden_textures.has(portrait_id) or _pending_uploads.has(portrait_id) or _failed_portraits.has(portrait_id):
		return
	if _waiting_portraits.has(portrait_id) or _portrait_requests.values().has(portrait_id):
		return
	if _try_submit_portrait_request(portrait_id) == 0:
		_waiting_portraits.append(portrait_id)


func _retry_waiting_portraits() -> void:
	while not _waiting_portraits.is_empty():
		var portrait_id: int = _waiting_portraits[0]
		if _hidden_textures.has(portrait_id) or _pending_uploads.has(portrait_id) or _failed_portraits.has(portrait_id) or _portrait_requests.values().has(portrait_id):
			_waiting_portraits.remove_at(0)
			continue
		var outcome := _try_submit_portrait_request(portrait_id)
		if outcome == 0:
			break
		_waiting_portraits.remove_at(0)
	_sync_portrait_image_listeners()


func _on_portrait_image_ready(request_id: int, prepared: RocoEdgePreparedImage) -> void:
	var portrait_id: int = int(_portrait_requests.get(request_id, 0))
	if portrait_id <= 0:
		return
	_portrait_requests.erase(request_id)
	if prepared != null:
		_pending_uploads[portrait_id] = prepared
		_flush_portrait_uploads()
	else:
		_failed_portraits[portrait_id] = true
	_retry_waiting_portraits()


func _cancel_upload_wake() -> void:
	if not _inside_tree(): return
	var tree := _tree()
	if tree.process_frame.is_connected(_flush_portrait_uploads):
		tree.process_frame.disconnect(_flush_portrait_uploads)


func _flush_portrait_uploads() -> void:
	for portrait_id: int in _pending_uploads.keys():
		var prepared := _pending_uploads[portrait_id]
		var tex := prepared.texture()
		if tex == null:
			if not _inside_tree() or not is_instance_valid(_runtime_host):
				_pending_uploads.clear()
				return
			if not _runtime_host.admit_image_upload(Engine.get_process_frames(), prepared.byte_size()):
				var tree := _tree()
				if not tree.process_frame.is_connected(_flush_portrait_uploads):
					tree.process_frame.connect(_flush_portrait_uploads, CONNECT_ONE_SHOT)
				return
			tex = prepared.upload()
		_pending_uploads.erase(portrait_id)
		if tex != null:
			_hidden_textures[portrait_id] = tex
			_update_avatar_for_portrait_id(portrait_id, tex)
		else:
			_failed_portraits[portrait_id] = true
			push_warning("Digest portrait upload failed: " + prepared.error_message())


func _on_portrait_image_failed(request_id: int, error: RocoEdgeRuntimeError) -> void:
	var portrait_id: int = int(_portrait_requests.get(request_id, 0))
	if portrait_id <= 0:
		return
	_portrait_requests.erase(request_id)
	var retryable: bool = error != null and int(error.retryability()) == RocoEdgeRuntimeError.RETRYABILITY_RETRYABLE
	if retryable and _runtime_host != null and _runtime_host.has_method("can_schedule_asset_image") and not _runtime_host.can_schedule_asset_image():
		if not _waiting_portraits.has(portrait_id):
			_waiting_portraits.append(portrait_id)
	else:
		_failed_portraits[portrait_id] = true
	_retry_waiting_portraits()


func _on_portrait_request_discarded(request_id: int) -> void:
	if _portrait_requests.erase(request_id):
		_retry_waiting_portraits()


func _allocate_asset_request_id() -> int:
	if _runtime_host == null:
		return 0
	if _runtime_host.has_method("allocate_asset_request_id"):
		return int(_runtime_host.allocate_asset_request_id())
	if _runtime_host.has_method("allocate_request_id"):
		return int(_runtime_host.allocate_request_id())
	return 0


func _handle_round_meta_clicked(meta: Variant) -> void:
	var value := str(meta)
	if not value.begins_with("round:"):
		return
	var suffix := value.substr(6)
	if not suffix.is_valid_int():
		return
	var round_num := int(suffix)
	if _replay_frame != null:
		var target := _replay_frame.round_target(round_num)
		if target != null:
			replay_seek_requested.emit(target.position())
	jump_to_round(round_num)


func jump_to_round(round_number: int) -> void:
	if not _node_ready(): return
	var bar := _digest_v_scroll_bar()
	if _digest_text == null or bar == null: return
	var latest_round := _digest.latest_round()
	if latest_round >= 0 and round_number >= latest_round:
		jump_to_latest_round()
		return
	if not _digest_round_paragraphs.has(round_number): return
	var paragraph := _digest_round_paragraphs[round_number]
	var count := _digest_text.get_paragraph_count()
	var offset := 0.0
	if count == _digest.paragraph_count() and paragraph < count:
		offset = _digest_text.get_paragraph_offset(paragraph)
	elif count > 0:
		offset = _round_scroll_offset(round_number)
		if offset <= 0.0: offset = _digest_text.get_paragraph_offset(mini(paragraph, count - 1))
	var max_d := _scroll_max(bar)
	if round_number > 0 and offset <= 0.0:
		if latest_round > 0:
			offset = (float(round_number) / float(latest_round)) * max_d
	var prev_sync := _syncing_scroll
	_syncing_scroll = true
	bar.value = clampf(offset, 0.0, max_d)
	_syncing_scroll = prev_sync
	_digest_has_scrolled = true
	_sync_timeline_scroll(round_number, latest_round)


func _round_scroll_offset(round_number: int) -> int:
	var label := _digest.round_label(round_number)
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


func _sync_timeline_scroll(round_number: int, latest_round: int) -> void:
	if _timeline_text == null or latest_round <= 0:
		return
	var t_bar := _timeline_v_scroll_bar()
	var max_t := _scroll_max(t_bar)
	if max_t <= 0.0:
		return
	var ratio := clampf(float(round_number) / float(latest_round), 0.0, 1.0)
	var prev_sync := _syncing_scroll
	_syncing_scroll = true
	t_bar.value = ratio * max_t
	_syncing_scroll = prev_sync


func jump_to_latest_round() -> void:
	if not _node_ready(): return
	var bar := _digest_v_scroll_bar()
	if bar == null: return
	var prev_sync := _syncing_scroll
	_syncing_scroll = true
	bar.value = _scroll_max(bar)
	var t_bar := _timeline_v_scroll_bar()
	var max_t := _scroll_max(t_bar)
	if t_bar != null and max_t > 0.0:
		t_bar.value = max_t
	_syncing_scroll = prev_sync
	_digest_has_scrolled = false


func _apply_digest_scroll(previous: float, follow: bool) -> void:
	if not _node_ready(): return
	_digest_scroll_previous = previous
	_digest_scroll_follow = follow
	_digest_scroll_frames = 4
	_schedule_digest_scroll_frame()


func _schedule_digest_scroll_frame() -> void:
	if not _inside_tree() or not _node_ready() or _digest_text == null: return
	var tree := _tree()
	if tree == null: return
	var callback := Callable(self, "_on_digest_scroll_frame")
	if not tree.process_frame.is_connected(callback):
		tree.process_frame.connect(callback, CONNECT_ONE_SHOT)


func _on_digest_scroll_frame() -> void:
	if not _inside_tree() or not _node_ready() or _digest_text == null: return
	var bar := _digest_v_scroll_bar()
	if bar == null: return
	var max_bottom := _scroll_max(bar)
	_digest_scroll_frames -= 1
	if max_bottom <= 0.0 and _digest_scroll_frames > 0:
		_schedule_digest_scroll_frame()
		return
	var follow := _digest_scroll_follow
	var prev_sync := _syncing_scroll
	_syncing_scroll = true
	if follow:
		bar.value = max_bottom
		_digest_has_scrolled = false
	else:
		bar.value = clampf(_digest_scroll_previous, 0.0, max_bottom)
	var t_bar := _timeline_v_scroll_bar()
	var max_t := _scroll_max(t_bar)
	if t_bar != null and max_t > 0.0:
		if follow:
			t_bar.value = max_t
		elif max_bottom > 0.0:
			var ratio := clampf(bar.value / max_bottom, 0.0, 1.0)
			t_bar.value = ratio * max_t
	_syncing_scroll = prev_sync
	_digest_scroll_frames = 0


func _sync_paired_scroll(val: float, from_digest: bool) -> void:
	if _syncing_scroll or not _node_ready() or _timeline_text == null or _digest_text == null:
		return
	var bar := _digest_v_scroll_bar()
	var t_bar := _timeline_v_scroll_bar()
	if bar == null or t_bar == null:
		return
	var max_d := _scroll_max(bar)
	var max_t := _scroll_max(t_bar)
	if max_d > 0.0 and max_t > 0.0:
		_syncing_scroll = true
		if from_digest:
			t_bar.value = clampf(val / max_d, 0.0, 1.0) * max_t
		else:
			bar.value = clampf(val / max_t, 0.0, 1.0) * max_d
		_syncing_scroll = false
	var digest_val := val if from_digest else bar.value
	if max_d > 0.0:
		_digest_has_scrolled = digest_val < max_d - 6.0


func _node_ready() -> bool:
	return _root != null and is_instance_valid(_root) and _root.is_node_ready()


func _inside_tree() -> bool:
	return _root != null and is_instance_valid(_root) and _root.is_inside_tree()


func _tree() -> SceneTree:
	return _root.get_tree() if _root != null and is_instance_valid(_root) else null
