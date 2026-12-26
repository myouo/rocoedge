extends RefCounted
class_name RocoEdgeCombatLogDocument

## A read-only presentation projection. Each section keeps its heading, source
## round, entries and paragraph anchor together; no parallel indexed columns.

enum View { BATTLE, DIAGNOSTIC }

class Section extends RefCounted:
	var source_section: RocoEdgeCombatLogDisplaySection
	var entries: Array[RocoEdgeCombatLogDisplayEntry]:
		get:
			if not _loaded:
				_entries = RocoEdgeCombatLogDocument._filter(source_section.entries(), _view)
				_loaded = true
			return _entries
	var paragraph: int
	var link: String
	var markup := ""
	var _entries: Array[RocoEdgeCombatLogDisplayEntry] = []
	var _loaded := false
	var _view: View

	func _init(source: RocoEdgeCombatLogDisplaySection, view: View, paragraph_index: int, jump: String) -> void:
		source_section = source
		_view = view
		paragraph = paragraph_index
		link = jump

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


class PreviewEnd extends RefCounted:
	var battle: int
	var diagnostic: int
	var latest: int
	var rounds: int

	func _init(battle_total: int, diagnostic_total: int, latest_index: int, round_total: int) -> void:
		battle = battle_total
		diagnostic = diagnostic_total
		latest = latest_index
		rounds = round_total


## Incremental compact preview. The collapsed log only needs whole-book entry
## counts and the latest battle section, so a book that extends the previous one
## is counted from its changed tail instead of reprojecting every earlier section.
class PreviewCache extends RefCounted:
	var _source: RocoEdgeCombatLogDisplayBook
	var _ends: Array[PreviewEnd] = []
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
		_ends.clear()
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
		var start := mini(_source.common_prefix_sections(book), _ends.size()) if _source != null else 0
		_ends.resize(start)
		battle_count = _ends[start - 1].battle if start > 0 else 0
		diagnostic_count = _ends[start - 1].diagnostic if start > 0 else 0
		var latest := _ends[start - 1].latest if start > 0 else -1
		var rounds := _ends[start - 1].rounds if start > 0 else 0
		for section: RocoEdgeCombatLogDisplaySection in book.sections_from(start):
			var all_entries := section.entries()
			var entries := RocoEdgeCombatLogDocument._filter(all_entries, View.BATTLE)
			battle_count += entries.size()
			diagnostic_count += all_entries.size() - entries.size()
			# The same inclusion condition as the full Battle Document.
			var has_round := section.round() != null
			if has_round: rounds += 1
			if not entries.is_empty() or has_round:
				latest = _ends.size()
				_latest_section = section
				_latest_entries = entries
			_ends.append(PreviewEnd.new(battle_count, diagnostic_count, latest, rounds))
		if latest < 0:
			_latest_section = null
			_latest_entries.clear()
		elif latest < start and latest != _latest_index:
			# Seeking backwards left no new battle table. Recover the last
			# retained one without materializing the entire old book.
			_latest_section = book.sections_from(latest)[0]
			_latest_entries = RocoEdgeCombatLogDocument._filter(_latest_section.entries(), View.BATTLE)
		_latest_index = latest
		_source = book


# One checkpoint per source section, including those filtered out of this
# view. Only visible sections own a native table and a paragraph anchor.
class SectionEnd extends RefCounted:
	var visible: int
	var entries: int
	var rounds: int

	func _init(visible_count: int, entry_total: int, round_total: int) -> void:
		visible = visible_count
		entries = entry_total
		rounds = round_total


var sections: Array[Section] = []
var bbcode: String:
	get: return markup_from(0)
var preview := ""
var preview_bbcode := ""
var entry_count := 0
var round_count := 0
var end_paragraph := 0
var shared_paragraphs := 0
var _ends: Array[SectionEnd] = []
var _failure_markup := ""
var _rich: RocoEdgeCombatLogText
var _plain: RocoEdgeCombatLogText
var _heading_color := ""
var _summary_color := ""
var _view := View.BATTLE
var _palette: Theme
var _source_book: RocoEdgeCombatLogDisplayBook
# Replay tokens are unsigned. Keep only the identity, never a historical frame.
var _replay_token := -1


func _init(book: RocoEdgeCombatLogDisplayBook, palette: Theme, view: View, replay: RocoEdgeReplayStageView = null) -> void:
	_view = view
	_palette = palette
	_rich = RocoEdgeCombatLogText.new(palette, true)
	_plain = RocoEdgeCombatLogText.new(palette, false)
	_heading_color = palette.get_color("heading", "CombatLog").to_html(false)
	_summary_color = palette.get_color("summary", "CombatLog").to_html(false)
	if view == View.BATTLE and replay != null: _replay_token = replay.token()
	if book != null: _extend(book, 0, replay)


## The replay index belongs to the recording, so a new media receipt with the
## same token can reuse earlier links. Resolve targets only for new tables.
static func extend(
	previous: RocoEdgeCombatLogDocument,
	book: RocoEdgeCombatLogDisplayBook,
	palette: Theme,
	view: View,
	replay: RocoEdgeReplayStageView = null,
	index: PreviewCache = null
) -> RocoEdgeCombatLogDocument:
	var document := RocoEdgeCombatLogDocument.new(null, palette, view, replay)
	if book == null: return document
	var shared := 0
	if (previous != null and previous._source_book != null and previous._view == view
			and previous._palette == palette and previous._replay_token == document._replay_token):
		shared = mini(previous._source_book.common_prefix_sections(book), previous._ends.size())
		if shared > 0: document._copy_prefix(previous, shared)
	document._extend(book, shared, replay, index)
	return document


func markup_from(first: int) -> String:
	var pieces := PackedStringArray()
	for index: int in range(first, sections.size()):
		pieces.append(table_markup(index))
	return ("\n".join(pieces) + "\n" if not pieces.is_empty() else "") + failure_markup()


func failure_markup() -> String:
	return _failure_markup + "\n" if not _failure_markup.is_empty() else ""


func table_markup(index: int) -> String:
	var section := sections[index]
	if section.markup.is_empty():
		section.markup = _section_piece(section)
	return section.markup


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
	_ends = previous._ends.slice(0, count)
	var checkpoint := _ends[count - 1]
	shared_paragraphs = checkpoint.visible
	entry_count = checkpoint.entries
	round_count = checkpoint.rounds
	sections = previous.sections.slice(0, shared_paragraphs)


func _extend(
	book: RocoEdgeCombatLogDisplayBook,
	start: int,
	replay: RocoEdgeReplayStageView,
	index: PreviewCache = null
) -> void:
	_source_book = book
	# The panel's compact preview has already counted both views. Reuse its
	# per-source checkpoints so opening a long history need not decode every
	# entry before the first visible table. Standalone documents count here.
	var indexed := index != null and index._source == book
	for source: RocoEdgeCombatLogDisplaySection in book.sections_from(start):
		var included: bool
		if indexed:
			var checkpoint := index._ends[_ends.size()]
			var total := checkpoint.battle if _view == View.BATTLE else checkpoint.diagnostic
			included = total > entry_count or (_view == View.BATTLE and checkpoint.rounds > round_count)
			entry_count = total
			round_count = checkpoint.rounds
		else:
			var entries := _filter(source.entries(), _view)
			var has_round := source.round() != null
			if has_round: round_count += 1
			entry_count += entries.size()
			included = not entries.is_empty() or (_view == View.BATTLE and has_round)
		if included:
			var link := ""
			if _view == View.BATTLE and replay != null:
				var number := source.round()
				var target := number.value() if number != null else 0
				if replay.round_target(target) != null:
					link = '  [url=round:%d][hint="跳转至此回合"]↗[/hint][/url]' % target
			sections.append(Section.new(source, _view, sections.size(), link))
		_ends.append(SectionEnd.new(sections.size(), entry_count, round_count))
	end_paragraph = sections.size()
	if _view == View.BATTLE:
		if indexed:
			var compact := index.preview(book, _palette)
			preview = compact.plain
			preview_bbcode = compact.bbcode
		else:
			_build_preview()
	else:
		var failure := book.projection_status().failed_payload()
		if failure != null:
			_failure_markup = "[color=#%s]日志读取中断：%s · %s[/color]" % [_summary_color, RocoEdgeCombatLogText.escape(failure.code()), RocoEdgeCombatLogText.escape(failure.message())]
			# Explicit source newlines count as paragraphs; wrapped lines never do.
			end_paragraph += _failure_markup.count("\n") + 1
			entry_count += 1


func _section_piece(section: Section) -> String:
	var source := section.source_section
	var rows := PackedStringArray()
	for entry: RocoEdgeCombatLogDisplayEntry in section.entries:
		rows.append(_rich.section_row(entry, not rows.is_empty()))
	var label := "[color=#%s][font_size=20][b]%s[/b][/font_size][/color]" % [_heading_color, RocoEdgeCombatLogText.escape(source.label())]
	var highlight := source.highlight_text()
	if not highlight.is_empty():
		# The source summary stays available on the round's native header hint.
		# A quoted native hint treats brackets as text, not nested markup.
		var hint := highlight.replace('"', '＂').replace("\n", " ")
		label = '[hint="%s"]%s[/hint]' % [hint, label]
	label += section.link
	# One full-width table remains one outer native paragraph. Its header
	# precedes the timeline in reading/copy order; nested rows add no anchors.
	return "[table=1][cell expand=1 shrink=false padding=0,6,0,6][center]—  %s  —[/center][/cell][cell expand=1 shrink=false padding=0,2,0,6]%s[/cell][/table]" % [label, "\n".join(rows)]


func _build_preview() -> void:
	if sections.is_empty(): return
	var latest: Section = sections.back()
	preview = _preview_text(latest.source_section, latest.entries, _plain)
	preview_bbcode = _preview_text(latest.source_section, latest.entries, _rich)
