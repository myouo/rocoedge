extends Control
class_name RocoEdgeCombatLogPanel

## Presenter for a scene-owned RichTextLabel and navigation. The shared runtime
## owns the book; this node retains only display documents and reading cursors.

signal replay_seek_requested(position: int)

const Document = preload("res://Scripts/combat_log_document.gd")
const View = Document.View
const LogLayout = preload("res://Scripts/combat_log_layout.gd")
@export var palette: Theme

class Cursor extends RefCounted:
	var offset := 0.0
	var inset := 0.0
	var follow_latest := true
	var section_index := 0
	var seen_entries := 0

class ViewState extends RefCounted:
	var document: RocoEdgeCombatLogDocument
	var cursor: Cursor

	func _init(source_document: RocoEdgeCombatLogDocument, source_cursor: Cursor) -> void:
		document = source_document
		cursor = source_cursor

var _battle_state := ViewState.new(null, Cursor.new())
var _diagnostic_state := ViewState.new(null, Cursor.new())
var _preview_cache := Document.PreviewCache.new()
var _installed: RocoEdgeCombatLogDocument
var _view := View.BATTLE
var _restore_generation := 0
var _restoring := false
var _book: RocoEdgeCombatLogDisplayBook
var _replay_frame: RocoEdgeReplayStageView
var _compact_preview: RocoEdgeCombatLogDocument.CompactPreview
var _overview_section: RocoEdgeCombatLogDisplaySection
var _overview_palette: Theme

@onready var _layout := LogLayout.new($Layout/Content/Document, $Layout/Content/Excerpt)
var _body: RichTextLabel:
	get: return _layout.active()
@onready var _empty: Label = $Layout/Content/Empty
@onready var _battle: Button = $Layout/Views/Battle
@onready var _diagnostic: Button = $Layout/Views/Diagnostic
@onready var _previous: Button = $Layout/Navigation/Previous
@onready var _next: Button = $Layout/Navigation/Next
@onready var _latest: Button = $Layout/Navigation/Latest
@onready var _copy: Button = $Layout/Navigation/Copy
@onready var _round_label: Label = $Layout/Navigation/Round
@onready var _statistics: HBoxContainer = $Layout/Views/Statistics
@onready var _critical: RichTextLabel = $Layout/Views/Statistics/Critical
@onready var _evasions: RichTextLabel = $Layout/Views/Statistics/Evasions
@onready var _overview: Control = $Layout/Overview
@onready var _my_skills: RichTextLabel = $Layout/Overview/MySkills
@onready var _rival_skills: RichTextLabel = $Layout/Overview/RivalSkills


func _state(view: View) -> ViewState:
	return _battle_state if view == View.BATTLE else _diagnostic_state


func _clear_documents() -> void:
	_installed = null
	_battle_state.document = null
	_diagnostic_state.document = null


func _ready() -> void:
	_battle.pressed.connect(_select_view.bind(View.BATTLE))
	_diagnostic.pressed.connect(_select_view.bind(View.DIAGNOSTIC))
	_previous.pressed.connect(_step.bind(-1))
	_next.pressed.connect(_step.bind(1))
	_latest.pressed.connect(jump_to_latest)
	_copy.pressed.connect(_copy_current_section)
	for label: RichTextLabel in [_layout.full, _layout.excerpt]:
		label.get_v_scroll_bar().value_changed.connect(_on_scroll.bind(label))
		label.resized.connect(_on_label_resized.bind(label))
		label.meta_clicked.connect(_on_meta_clicked)
	_layout.excerpt.gui_input.connect(_retry_handoff.unbind(1))
	_layout.excerpt.focus_exited.connect(_retry_handoff)
	visibility_changed.connect(_on_visibility)
	clear()


func clear() -> void:
	_restore_generation += 1
	_view = View.BATTLE
	_book = null
	_replay_frame = null
	_preview_cache.reset()
	_compact_preview = Document.CompactPreview.new()
	_clear_documents()
	_battle_state = ViewState.new(null, Cursor.new())
	_diagnostic_state = ViewState.new(null, Cursor.new())
	_retire_full_document_view()
	if is_node_ready() and is_visible_in_tree(): _render()


func set_log_book(book: RocoEdgeCombatLogDisplayBook) -> void:
	if book == null:
		clear()
		return
	if _book == book: return
	if _book != null and _book.same_content(book): return
	_remember_scroll_anchor()
	_book = book
	_compact_preview = _preview_cache.preview(book, palette)
	# Retain the installed documents: `_ensure_document` extends their unchanged
	# prefix instead of formatting every earlier round again.
	_restore_generation += 1
	if not populated():
		clear()
		return
	if is_node_ready() and is_visible_in_tree():
		_render()
	else:
		_retire_full_document_view()


func _ensure_document(view: View) -> RocoEdgeCombatLogDocument:
	var state := _state(view)
	if state.document != null and state.document.source_book() == _book:
		return state.document
	state.document = Document.extend(state.document, _book, palette, view, _replay_frame, _preview_cache)
	return state.document


func _retire_full_document_view() -> void:
	if not is_node_ready(): return
	_restoring = true
	_cancel_layout()
	_layout.clear()
	_overview.hide()
	_overview_section = null
	_overview_palette = null
	if not _my_skills.text.is_empty(): _my_skills.text = ""
	if not _rival_skills.text.is_empty(): _rival_skills.text = ""
	_clear_documents()
	_restoring = false


func _remember_scroll_anchor(retire_pending_navigation: bool = false) -> void:
	if not is_node_ready() or _state(_view).document == null: return
	# A pending navigation has changed cursor intent but not yet changed the
	# displayed scroll position. Book replacement keeps that intent; hide retires
	# the deferred movement and anchors back to the still-visible document.
	if _restoring and not retire_pending_navigation: return
	var cursor := _state(_view).cursor
	var value := _body.get_v_scroll_bar().value
	cursor.offset = value
	if not retire_pending_navigation: return
	cursor.section_index = _section_at_offset(value)
	cursor.inset = value - _section_offset(cursor.section_index)


func _section_offset(index: int) -> float:
	if index < _layout.first or index >= _layout.limit: return 0.0
	return _body.get_paragraph_offset(index - _layout.first)


func _section_at_offset(value: float) -> int:
	var low := _layout.first
	var high := _layout.limit
	while low < high:
		var middle := (low + high) >> 1
		if _section_offset(middle) <= value + 8.0:
			low = middle + 1
		else:
			high = middle
	return maxi(_layout.first, low - 1)


func populated() -> bool:
	return _compact_preview != null and _compact_preview.populated()


func preview_text() -> String:
	if not populated(): return ""
	var preview := _compact_preview.plain
	return preview if not preview.is_empty() else "等待战斗记录"

func preview_bbcode() -> String:
	if not populated(): return ""
	var preview := _compact_preview.bbcode
	return preview if not preview.is_empty() else "等待战斗记录"


func _select_view(view: View) -> void:
	if _view == view: return
	_state(_view).cursor.offset = _body.get_v_scroll_bar().value
	_view = view
	_body.deselect()
	_render()


func _render() -> void:
	if not is_node_ready() or not is_visible_in_tree(): return
	var previous := _state(_view).document
	var document := _ensure_document(_view)
	var cursor := _state(_view).cursor
	_restoring = true
	_battle.set_pressed_no_signal(_view == View.BATTLE)
	_diagnostic.set_pressed_no_signal(_view == View.DIAGNOSTIC)
	_render_statistics()
	_empty.visible = document.entry_count == 0 and document.sections.is_empty()
	_empty.text = "等待战斗日志" if _view == View.BATTLE else "暂无诊断日志"
	var last := maxi(0, document.sections.size() - 1)
	cursor.section_index = last if cursor.follow_latest else clampi(cursor.section_index, 0, last)
	if cursor.follow_latest: cursor.seen_entries = document.entry_count
	if _installed != document:
		_layout.install(document, previous == _installed and _installed != null, cursor.section_index)
		_installed = document
		if _layout.pending: _schedule_layout()
		else: _cancel_layout()
		if not cursor.follow_latest:
			cursor.offset = _section_offset(cursor.section_index) + cursor.inset
	_update_navigation()
	_schedule_restore()


func _on_label_resized(label: RichTextLabel) -> void:
	if label == _body: _schedule_restore()


func _retry_handoff() -> void:
	if _layout.selection_held and is_visible_in_tree(): _schedule_layout()


func _schedule_layout() -> void:
	var tree := get_tree()
	if not tree.process_frame.is_connected(_advance_layout):
		tree.process_frame.connect(_advance_layout, CONNECT_ONE_SHOT)


func _cancel_layout() -> void:
	if is_inside_tree() and get_tree().process_frame.is_connected(_advance_layout):
		get_tree().process_frame.disconnect(_advance_layout)


func _exit_tree() -> void:
	_restore_generation += 1
	_cancel_layout()
	_retire_full_document_view()


func _advance_layout() -> void:
	if not is_visible_in_tree() or not _layout.pending or _installed == null: return
	var cursor := _state(_view).cursor
	var was_restoring := _restoring
	_restoring = true
	_layout.advance(_installed)
	if _layout.pending:
		_restoring = was_restoring
		if _layout.selection_held: return
		_schedule_layout()
		# The reader can move beyond either edge while the history is built.
		if not cursor.follow_latest and not was_restoring and _body.get_selection_from() < 0 and (
				(cursor.section_index == _layout.first and _layout.first > 0)
				or (cursor.section_index == _layout.limit - 1 and _layout.limit < _installed.sections.size())):
			_restoring = true
			_layout.show_window(_installed, cursor.section_index)
		else:
			return
	if not cursor.follow_latest:
		cursor.offset = _section_offset(cursor.section_index) + cursor.inset
	_schedule_restore()


func _render_statistics() -> void:
	_statistics.visible = _view == View.BATTLE
	var statistics: RocoEdgeCombatLogOutcomeStatistics = _book.outcome_statistics() if _book != null else null
	_statistics.tooltip_text = statistics.description() if statistics != null else "记录未包含完整技能结果，统计不可用"
	_critical.text = _ratio("暴", str(statistics.my_side().critical_hits()) if statistics != null else "—", str(statistics.rival_side().critical_hits()) if statistics != null else "—")
	_evasions.text = _ratio("闪", str(statistics.my_side().evasions()) if statistics != null else "—", str(statistics.rival_side().evasions()) if statistics != null else "—")


func _ratio(label: String, mine: String, rival: String) -> String:
	return "%s [color=#%s]%s[/color]:[color=#%s]%s[/color]" % [label, palette.get_color("mine", "CombatLog").to_html(false), mine, palette.get_color("rival", "CombatLog").to_html(false), rival]


func set_replay_frame(frame: RocoEdgeReplayStageView) -> void:
	# Only changing the round index invalidates markup, never a media receipt.
	var same_replay := (_replay_frame == null and frame == null) or (_replay_frame != null and frame != null and _replay_frame.token() == frame.token())
	_replay_frame = frame
	if same_replay: return
	_remember_scroll_anchor()
	_clear_documents()
	if is_node_ready() and is_visible_in_tree(): _render()


# dynamic: RichTextLabel metadata is an external engine Variant boundary.
func _on_meta_clicked(meta: Variant) -> void:
	if _replay_frame == null or not (meta is String): return
	var value := str(meta)
	if not value.begins_with("round:"): return
	var round_value := value.trim_prefix("round:")
	if not round_value.is_valid_int(): return
	var target := _replay_frame.round_target(int(round_value))
	if target != null: replay_seek_requested.emit(target.position())



func _schedule_restore() -> void:
	if not is_node_ready() or not is_visible_in_tree() or _state(_view).document == null: return
	_restore_generation += 1
	_restoring = true
	call_deferred("_restore_scroll", _restore_generation)


func _restore_scroll(generation: int) -> void:
	if generation != _restore_generation or not is_node_ready() or not is_visible_in_tree() or _state(_view).document == null: return
	var cursor := _state(_view).cursor
	_body.get_v_scroll_bar().value = _latest_offset() if cursor.follow_latest else cursor.offset
	call_deferred("_finish_restore", generation)


func _finish_restore(generation: int) -> void:
	if generation != _restore_generation or not is_visible_in_tree() or _state(_view).document == null: return
	_state(_view).cursor.offset = _body.get_v_scroll_bar().value
	_restoring = false
	_update_navigation()


func _latest_offset() -> float:
	var document := _state(_view).document
	if document.sections.is_empty(): return 0.0
	var end := document.end_paragraph - _layout.first
	if _layout.limit < document.sections.size(): end = _layout.limit - _layout.first
	return maxf(0.0, _body.get_paragraph_offset(end) - _body.size.y)


func _on_scroll(value: float, label: RichTextLabel) -> void:
	if _restoring or label != _body or _state(_view).document == null: return
	var state := _state(_view)
	var cursor := state.cursor
	cursor.offset = value
	var follow := _layout.limit == state.document.sections.size() and value >= _latest_offset() - 8.0
	var section := _section_at_offset(value)
	cursor.inset = value - _section_offset(section)
	if cursor.follow_latest == follow and cursor.section_index == section: return
	cursor.follow_latest = follow
	if follow: cursor.seen_entries = state.document.entry_count
	cursor.section_index = section
	_update_navigation()


func _step(delta: int) -> void:
	if _state(_view).document == null: return
	var sections := _state(_view).document.sections
	if sections.is_empty(): return
	var cursor := _state(_view).cursor
	cursor.section_index = clampi(cursor.section_index + delta, 0, sections.size() - 1)
	cursor.follow_latest = false
	cursor.inset = 0.0
	if cursor.section_index < _layout.first or cursor.section_index >= _layout.limit:
		_restoring = true
		_layout.show_window(_installed, cursor.section_index)
	cursor.offset = _section_offset(cursor.section_index)
	_schedule_restore()
	_update_navigation()


func jump_to_latest() -> void:
	if _state(_view).document == null: return
	_state(_view).cursor.follow_latest = true
	_state(_view).cursor.section_index = maxi(0, _state(_view).document.sections.size() - 1)
	_state(_view).cursor.seen_entries = _state(_view).document.entry_count
	if _layout.pending and _layout.limit < _installed.sections.size():
		_restoring = true
		_layout.show_window(_installed, _state(_view).cursor.section_index)
	_schedule_restore()
	_update_navigation()


func _update_navigation() -> void:
	var document := _state(_view).document
	var cursor := _state(_view).cursor
	var empty := document.sections.is_empty()
	_previous.disabled = empty or cursor.section_index == 0
	_next.disabled = empty or cursor.section_index >= document.sections.size() - 1
	_latest.disabled = empty
	_copy.disabled = empty
	var unread := maxi(0, document.entry_count - cursor.seen_entries) if not cursor.follow_latest else 0
	_latest.text = "最新 (+%d)" % unread if unread > 0 else "最新"
	_round_label.text = "—" if empty else document.sections[cursor.section_index].label()
	_overview.visible = _view == View.BATTLE and not empty and document.sections[cursor.section_index].source_section.round() != null
	if _overview.visible:
		var source := document.sections[cursor.section_index].source_section
		if source != _overview_section or palette != _overview_palette:
			_overview_section = source
			_overview_palette = palette
			var formatter := RocoEdgeCombatLogText.new(palette, true)
			_my_skills.text = formatter.skills_text(source, true)
			_rival_skills.text = formatter.skills_text(source, false)
	else:
		_overview_section = null


func _copy_current_section() -> void:
	if _state(_view).document == null: return
	var document := _state(_view).document
	if document.sections.is_empty(): return
	var section := document.sections[_state(_view).cursor.section_index]
	var lines := PackedStringArray([section.label()])
	for entry in section.entries:
		var attachment := entry.attachment()
		var resumed := attachment.resumed_payload()
		if (entry.category().kind() == RocoEdgeCombatLogDisplayCategory.ACTION or resumed != null) and lines.size() > 1:
			lines.append("")
		if resumed != null: lines.append(resumed.source_label())
		var prefix := "  ↳ " if attachment.kind() != RocoEdgeCombatLogDisplayAttachment.STANDALONE else ""
		lines.append(prefix + entry.text())
	DisplayServer.clipboard_set("\n".join(lines))


func _on_visibility() -> void:
	if not is_node_ready(): return
	if not is_visible_in_tree():
		_remember_scroll_anchor(true)
		_restore_generation += 1
		_retire_full_document_view()
	else:
		_render()
