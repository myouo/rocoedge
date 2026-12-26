extends RefCounted

## The panel owns both authored labels and the one-shot frame subscription.
## During a large change one shows the reader's actual tables while the other
## assembles the complete, selectable history in chronological order.
const TRAILING_LINES := 24
const WINDOW_TABLES := 6
const IMMEDIATE_TABLES := 12
const MAX_REPLACED_TABLES := 8
const MAX_REMOVALS := 32
const MAX_ADDITIONS := 6
# Soft main-thread slice. A single table and its native shaping are indivisible.
const SLICE_USEC := 4000

var full: RichTextLabel
var excerpt: RichTextLabel
var pending := false
var selection_held := false
var first := 0
var limit := 0
var _valid := 0
var _paragraphs := 0


func _init(document_label: RichTextLabel, window_label: RichTextLabel) -> void:
	full = document_label
	excerpt = window_label


func active() -> RichTextLabel:
	return excerpt if pending else full


func clear() -> void:
	pending = false
	selection_held = false
	first = 0
	limit = 0
	_valid = 0
	_paragraphs = 0
	excerpt.hide()
	_clear_label(excerpt)
	_clear_label(full)


static func _clear_label(label: RichTextLabel) -> void:
	label.deselect()
	# append_text changes the native items, not the last assigned string.
	if not label.text.is_empty(): label.text = ""


func install(document: RocoEdgeCombatLogDocument, reuse: bool, focus: int) -> void:
	selection_held = false
	var total := document.sections.size()
	var keep := mini(_valid, document.shared_paragraphs) if reuse else 0
	if keep > 0 and (not full.is_ready() or full.get_paragraph_count() != _paragraphs + 1):
		keep = 0
	if (not pending and keep > 0 and _valid == keep and total == keep
			and _paragraphs == keep + TRAILING_LINES and document.end_paragraph == total):
		return
	_valid = keep
	if total > IMMEDIATE_TABLES and (pending or total - keep > MAX_ADDITIONS
			or _paragraphs - keep > MAX_REPLACED_TABLES + TRAILING_LINES):
		if keep == 0:
			_clear_label(full)
			_paragraphs = 0
		pending = true
		full.hide()
		show_window(document, focus)
		return
	if keep == 0 or _paragraphs - keep > MAX_REMOVALS or not _trim(keep):
		_clear_label(full)
		full.text = document.bbcode + "\n".repeat(TRAILING_LINES)
	else:
		full.append_text(document.markup_from(keep) + "\n".repeat(TRAILING_LINES))
		if full.get_paragraph_count() != document.end_paragraph + TRAILING_LINES + 1:
			_clear_label(full)
			full.text = document.bbcode + "\n".repeat(TRAILING_LINES)
	_finish(document)


func show_window(document: RocoEdgeCombatLogDocument, focus: int) -> void:
	var total := document.sections.size()
	first = clampi(focus - WINDOW_TABLES / 2, 0, maxi(0, total - WINDOW_TABLES))
	limit = mini(total, first + WINDOW_TABLES)
	var pieces := PackedStringArray()
	for i: int in range(first, limit):
		pieces.append(document.table_markup(i))
	var tail := document.failure_markup() if limit == total else ""
	excerpt.text = "\n".join(pieces) + "\n" + tail + "\n".repeat(TRAILING_LINES)
	excerpt.show()


## Remove at the first changed paragraph with native invalidation enabled.
## There is always an empty paragraph after the last newline.
func _trim(start: int) -> bool:
	full.deselect()
	for i: int in range(start, _paragraphs):
		if not full.remove_paragraph(start): return false
	_paragraphs = start
	return full.get_paragraph_count() == start + 1


func advance(document: RocoEdgeCombatLogDocument) -> void:
	if not pending: return
	if selection_held:
		_try_handoff(document)
		return
	var deadline := Time.get_ticks_usec() + SLICE_USEC
	if _paragraphs > _valid:
		var start := maxi(_valid, _paragraphs - MAX_REMOVALS)
		if not _trim(start):
			_clear_label(full)
			_valid = 0
			_paragraphs = 0
		elif _paragraphs > _valid or Time.get_ticks_usec() >= deadline:
			return
	var pieces := PackedStringArray()
	var total := document.sections.size()
	while _valid < total and pieces.size() < MAX_ADDITIONS:
		pieces.append(document.table_markup(_valid))
		_valid += 1
		if Time.get_ticks_usec() >= deadline: break
	var chunk := "\n".join(pieces) + "\n" if not pieces.is_empty() else ""
	if _valid == total:
		chunk += document.failure_markup() + "\n".repeat(TRAILING_LINES)
	if _paragraphs == 0: full.text = chunk
	else: full.append_text(chunk)
	# Shape this batch now. Deferring all layout until the final swap would
	# merely move the long stall from the first frame to the last.
	full.get_content_height()
	_paragraphs = _valid
	var expected := document.end_paragraph + TRAILING_LINES if _valid == total else _valid
	if full.get_paragraph_count() != expected + 1:
		# Unexpected native paragraph boundaries cannot safely be patched.
		_clear_label(full)
		full.text = document.bbcode + "\n".repeat(TRAILING_LINES)
		_valid = total
	if _valid == total: _try_handoff(document)


func _try_handoff(document: RocoEdgeCombatLogDocument) -> void:
	# Native labels can transfer Select All but cannot recreate an arbitrary
	# range. Keep a partial selection until the next input or focus change.
	var selected := excerpt.get_selection_from()
	var all_selected := selected == 0 and excerpt.get_selection_to() == excerpt.get_total_character_count() - 1
	selection_held = selected >= 0 and not all_selected
	if selection_held: return
	_finish(document)
	if all_selected: full.select_all()


func _finish(document: RocoEdgeCombatLogDocument) -> void:
	var restore_focus := excerpt.has_focus()
	pending = false
	first = 0
	limit = document.sections.size()
	_valid = limit
	_paragraphs = document.end_paragraph + TRAILING_LINES
	excerpt.hide()
	_clear_label(excerpt)
	full.visible = document.entry_count > 0 or limit > 0
	if restore_focus and full.visible: full.grab_focus()
