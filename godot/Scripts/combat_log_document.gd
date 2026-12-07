extends RefCounted
class_name RocoEdgeCombatLogDocument

## A read-only presentation projection. Each section keeps its heading, source
## round, entries and paragraph anchor together; no parallel indexed columns.

enum View { BATTLE, DIAGNOSTIC }

class Section extends RefCounted:
	var source_section: RocoEdgeCombatLogDisplaySection
	var entries: Array[RocoEdgeCombatLogDisplayEntry] = []
	var paragraph := 0

	func _init(
		source: RocoEdgeCombatLogDisplaySection,
		source_entries: Array[RocoEdgeCombatLogDisplayEntry],
		paragraph_index: int
	) -> void:
		source_section = source
		entries = source_entries
		paragraph = paragraph_index

	func label() -> String:
		return source_section.label()


class CompactPreview extends RefCounted:
	var plain := ""
	var bbcode := ""
	var battle_entry_count := 0
	var diagnostic_entry_count := 0

	func _init(plain_text := "", rich_text := "", battle_count := 0, diagnostic_count := 0) -> void:
		plain = plain_text
		bbcode = rich_text
		battle_entry_count = battle_count
		diagnostic_entry_count = diagnostic_count

	func populated() -> bool:
		return battle_entry_count + diagnostic_entry_count > 0


## Incremental compact preview. The collapsed log only needs whole-book entry
## counts and the latest battle section, so a book that extends the previous one
## is counted from its changed tail instead of reprojecting every earlier section.
class PreviewCache extends RefCounted:
	var _source: RocoEdgeCombatLogDisplayBook
	var _battle_counts := PackedInt32Array()
	var _diagnostic_counts := PackedInt32Array()
	var _latest_section: RocoEdgeCombatLogDisplaySection
	var _latest_entries: Array[RocoEdgeCombatLogDisplayEntry] = []
	var _latest_index := -1
	var _cached_palette: Theme = null
	var _cached_preview: RocoEdgeCombatLogDocument.CompactPreview = null
	var battle_count := 0
	var diagnostic_count := 0

	func preview(book: RocoEdgeCombatLogDisplayBook, palette: Theme) -> RocoEdgeCombatLogDocument.CompactPreview:
		if book == null:
			reset()
			return RocoEdgeCombatLogDocument.CompactPreview.new()
		if book != _source:
			_update(book)
		elif _cached_preview != null and _cached_palette == palette:
			return _cached_preview
		var failure := book.projection_status().failed_payload()
		var diagnostics := diagnostic_count + (1 if failure != null else 0)
		if _latest_section == null:
			_cached_palette = palette
			_cached_preview = RocoEdgeCombatLogDocument.CompactPreview.new("", "", battle_count, diagnostics)
			return _cached_preview
		var rich := RocoEdgeCombatLogText.new(palette, true)
		var plain := RocoEdgeCombatLogText.new(palette, false)
		_cached_palette = palette
		_cached_preview = RocoEdgeCombatLogDocument.CompactPreview.new(
			RocoEdgeCombatLogDocument._preview_text(_latest_section, _latest_entries, plain),
			RocoEdgeCombatLogDocument._preview_text(_latest_section, _latest_entries, rich),
			battle_count, diagnostics
		)
		return _cached_preview

	func reset() -> void:
		_source = null
		_battle_counts.clear()
		_diagnostic_counts.clear()
		_latest_section = null
		_latest_entries.clear()
		_latest_index = -1
		_cached_palette = null
		_cached_preview = null
		battle_count = 0
		diagnostic_count = 0

	func _update(book: RocoEdgeCombatLogDisplayBook) -> void:
		_cached_palette = null
		_cached_preview = null
		var start := 0
		if _source != null:
			start = mini(int(_source.common_prefix_sections(book)), _battle_counts.size())
		_battle_counts.resize(start)
		_diagnostic_counts.resize(start)
		if _latest_index >= start:
			_latest_index = -1
			_latest_section = null
			_latest_entries.clear()
		var tail := book.sections_from(start)
		for index in range(tail.size()):
			var section := tail[index]
			var battle := 0
			var diagnostic := 0
			var entries: Array[RocoEdgeCombatLogDisplayEntry] = []
			for entry: RocoEdgeCombatLogDisplayEntry in section.entries():
				if RocoEdgeCombatLogText.is_diagnostic(entry):
					diagnostic += 1
				else:
					battle += 1
					entries.append(entry)
			_battle_counts.append(battle)
			_diagnostic_counts.append(diagnostic)
			# The same inclusion condition as the full Battle Document.
			if not entries.is_empty() or section.round() != null:
				_latest_index = start + index
				_latest_section = section
				_latest_entries = entries
		battle_count = 0
		for count in _battle_counts: battle_count += count
		diagnostic_count = 0
		for count in _diagnostic_counts: diagnostic_count += count
		_source = book


var sections: Array[Section] = []
var bbcode := ""
var preview := ""
var preview_bbcode := ""
var entry_count := 0
var round_count := 0
var end_paragraph := 0
var _pieces := PackedStringArray()
var _rich: RocoEdgeCombatLogText
var _plain: RocoEdgeCombatLogText
var _heading_color := ""
var _summary_color := ""
var _seekable_rounds := PackedInt32Array()
var _view := View.BATTLE
var _palette: Theme
var _source_book: RocoEdgeCombatLogDisplayBook
# One entry per source section, so an extended book can keep its unchanged
# prefix instead of reformatting every earlier round.
var _section_pieces := PackedStringArray()
var _section_entries := PackedInt32Array()
var _section_rounds := PackedByteArray()
var _section_paragraphs := PackedInt32Array()
var _section_objects: Array[Section] = []


func _init(book: RocoEdgeCombatLogDisplayBook, palette: Theme, view: View, seekable_rounds := PackedInt32Array()) -> void:
	_view = view
	_palette = palette
	_rich = RocoEdgeCombatLogText.new(palette, true)
	_plain = RocoEdgeCombatLogText.new(palette, false)
	_heading_color = palette.get_color("heading", "CombatLog").to_html(false)
	_summary_color = palette.get_color("summary", "CombatLog").to_html(false)
	_seekable_rounds = seekable_rounds if view == View.BATTLE else PackedInt32Array()
	_extend(book, 0)


## Keep any unchanged leading sections of `previous` and format only the tail of
## `book`. Falls back to a full build when the view, palette, seekable rounds or
## source lineage differ.
static func extend(
	previous: RocoEdgeCombatLogDocument,
	book: RocoEdgeCombatLogDisplayBook,
	palette: Theme,
	view: View,
	seekable_rounds := PackedInt32Array()
) -> RocoEdgeCombatLogDocument:
	var normalized := seekable_rounds if view == View.BATTLE else PackedInt32Array()
	if previous != null and book != null and previous._source_book != null:
		if previous._view == view and previous._palette == palette and previous._seekable_rounds == normalized:
			var shared := int(previous._source_book.common_prefix_sections(book))
			shared = mini(shared, previous._section_pieces.size())
			var document := RocoEdgeCombatLogDocument.new(null, palette, view, normalized)
			document._copy_prefix(previous, shared)
			document._extend(book, shared)
			return document
	return RocoEdgeCombatLogDocument.new(book, palette, view, normalized)


static func compact_preview(book: RocoEdgeCombatLogDisplayBook, palette: Theme) -> CompactPreview:
	if book == null:
		return CompactPreview.new()
	var sections := book.sections()
	var battle_count := 0
	var diagnostic_count := 0
	var latest_battle_section: RocoEdgeCombatLogDisplaySection
	var latest_battle_entries: Array[RocoEdgeCombatLogDisplayEntry] = []
	for source: RocoEdgeCombatLogDisplaySection in sections:
		var battle_entries: Array[RocoEdgeCombatLogDisplayEntry] = []
		for entry: RocoEdgeCombatLogDisplayEntry in source.entries():
			if RocoEdgeCombatLogText.is_diagnostic(entry):
				diagnostic_count += 1
			else:
				battle_count += 1
				battle_entries.append(entry)
		# This is exactly the inclusion condition in the full Battle Document.
		if not battle_entries.is_empty() or source.round() != null:
			latest_battle_section = source
			latest_battle_entries = battle_entries
	var failure := book.projection_status().failed_payload()
	if failure != null: diagnostic_count += 1
	if latest_battle_section == null:
		return CompactPreview.new("", "", battle_count, diagnostic_count)
	var rich := RocoEdgeCombatLogText.new(palette, true)
	var plain := RocoEdgeCombatLogText.new(palette, false)
	return CompactPreview.new(
		_preview_text(latest_battle_section, latest_battle_entries, plain),
		_preview_text(latest_battle_section, latest_battle_entries, rich),
		battle_count, diagnostic_count
	)


static func _preview_text(source: RocoEdgeCombatLogDisplaySection, entries: Array[RocoEdgeCombatLogDisplayEntry], formatter: RocoEdgeCombatLogText) -> String:
	if source.concise() != null:
		var concise_text := formatter.concise_preview(source, _my_skills_first(entries))
		if not concise_text.is_empty():
			return concise_text
	var lines := PackedStringArray()
	if source.round() != null:
		var mine_first := _my_skills_first(entries)
		lines.append(formatter.skills_text(source, mine_first))
		lines.append(formatter.skills_text(source, not mine_first))
	for index in range(entries.size() - 1, -1, -1):
		var entry: RocoEdgeCombatLogDisplayEntry = entries[index]
		if entry.category().kind() == RocoEdgeCombatLogDisplayCategory.SETTLEMENT: continue
		lines.append(formatter.entry_text(entry, true))
		break
	return "\n".join(lines)


static func _my_skills_first(entries: Array[RocoEdgeCombatLogDisplayEntry]) -> bool:
	# Highlights aggregate by side, so their order cannot establish who acted
	# first. Use the first sourced skill title in the shared display timeline;
	# leading consequences and implicit settlements do not establish that order.
	for entry in entries:
		for part in entry.parts():
			if part.kind() != RocoEdgeCombatLogDisplayPart.SKILL_USE: continue
			var mine := part.skill_use_payload().actor().side().kind() == RocoEdgeCombatReadSideKind.MY
			return mine
	# No observed skill use yet: retain both explicit empty placeholders.
	return true


static func _filter(entries: Array[RocoEdgeCombatLogDisplayEntry], view: View) -> Array[RocoEdgeCombatLogDisplayEntry]:
	var result: Array[RocoEdgeCombatLogDisplayEntry] = []
	for entry in entries:
		if RocoEdgeCombatLogText.is_diagnostic(entry) == (view == View.DIAGNOSTIC): result.append(entry)
	return result


func source_book() -> RocoEdgeCombatLogDisplayBook:
	return _source_book


func _copy_prefix(previous: RocoEdgeCombatLogDocument, count: int) -> void:
	_section_pieces = previous._section_pieces.slice(0, count)
	_section_entries = previous._section_entries.slice(0, count)
	_section_rounds = previous._section_rounds.slice(0, count)
	_section_paragraphs = previous._section_paragraphs.slice(0, count)
	_section_objects.assign(previous._section_objects.slice(0, count))


func _extend(book: RocoEdgeCombatLogDisplayBook, start: int) -> void:
	if start <= 0:
		_section_pieces.clear()
		_section_entries.clear()
		_section_rounds.clear()
		_section_paragraphs.clear()
		_section_objects.clear()
		start = 0
	if book != null:
		for source: RocoEdgeCombatLogDisplaySection in book.sections_from(start):
			_extend_section(source)
		_source_book = book
	_refresh()


func _extend_section(source: RocoEdgeCombatLogDisplaySection) -> void:
	var entries := _filter(source.entries(), _view)
	var included := not entries.is_empty() or (_view == View.BATTLE and source.round() != null)
	var piece := "" if not included else _section_piece(source, entries)
	_section_pieces.append(piece)
	_section_entries.append(entries.size() if included else 0)
	_section_rounds.append(1 if source.round() != null else 0)
	# One full-width table is exactly one outer native paragraph; nested cell
	# newlines never move a round anchor.
	_section_paragraphs.append(1 if included else 0)
	_section_objects.append(Section.new(source, entries, 0) if included else null)


func _section_piece(source: RocoEdgeCombatLogDisplaySection, entries: Array[RocoEdgeCombatLogDisplayEntry]) -> String:
	var rows := PackedStringArray()
	for entry: RocoEdgeCombatLogDisplayEntry in entries:
		var line := _rich.entry_text(entry)
		if (entry.category().kind() == RocoEdgeCombatLogDisplayCategory.ACTION or entry.attachment().kind() == RocoEdgeCombatLogDisplayAttachment.RESUMED) and not rows.is_empty():
			# Spacing separates actions while every sourced effect stays visible.
			line = "[font_size=3]\n[/font_size]" + line
		rows.append(line)
	var label := "[color=#%s][font_size=20][b]%s[/b][/font_size][/color]" % [_heading_color, RocoEdgeCombatLogText.escape(source.label())]
	if not source.highlight_text().is_empty():
		# The source summary stays available on the round's native header hint.
		# A quoted native hint treats brackets as text, not nested markup.
		var hint := source.highlight_text().replace('"', '＂').replace("\n", " ")
		label = '[hint="%s"]%s[/hint]' % [hint, label]
	var round_number := source.round().value() if source.round() != null else 0
	if round_number in _seekable_rounds:
		label += '  [url=round:%d][hint="跳转至此回合"]↗[/hint][/url]' % round_number
	# One full-width table remains one outer native paragraph. Its header
	# precedes the timeline in reading/copy order; nested rows add no anchors.
	return "[table=1][cell expand=1 shrink=false padding=0,6,0,6][center]—  %s  —[/center][/cell][cell expand=1 shrink=false padding=0,2,0,6]%s[/cell][/table]" % [label, "\n".join(rows)]


func _refresh() -> void:
	sections.clear()
	_pieces.clear()
	entry_count = 0
	round_count = 0
	end_paragraph = 0
	for index in range(_section_pieces.size()):
		round_count += _section_rounds[index]
		entry_count += _section_entries[index]
		var piece := _section_pieces[index]
		if piece.is_empty(): continue
		var section: Section = _section_objects[index]
		if section != null:
			section.paragraph = end_paragraph
			sections.append(section)
		_pieces.append(piece)
		end_paragraph += _section_paragraphs[index]
	if _view == View.DIAGNOSTIC and _source_book != null:
		var failure := _source_book.projection_status().failed_payload()
		if failure != null:
			var paragraph := "[color=#%s]日志读取中断：%s · %s[/color]" % [_summary_color, RocoEdgeCombatLogText.escape(failure.code()), RocoEdgeCombatLogText.escape(failure.message())]
			_pieces.append(paragraph)
			# Explicit source newlines count as paragraphs; wrapped lines never do.
			end_paragraph += paragraph.count("\n") + 1
			entry_count += 1
	bbcode = "\n".join(_pieces) + "\n" if not _pieces.is_empty() else ""
	preview = ""
	preview_bbcode = ""
	if _view == View.BATTLE: _build_preview()


func _build_preview() -> void:
	if sections.is_empty(): return
	var latest: Section = sections.back()
	preview = _preview_text(latest.source_section, latest.entries, _plain)
	preview_bbcode = _preview_text(latest.source_section, latest.entries, _rich)
