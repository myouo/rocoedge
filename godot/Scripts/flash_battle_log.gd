extends RefCounted

## Original Flash full-log presentation over the shared typed display model.
## The shared Rust projection owns event wording, classification and metrics;
## this formatter only applies Flash's 12px plain-text colors and round headers.
## Sections are cached per source so live updates format the tail.

const COLOR_MY := "a9d367"
const COLOR_RIVAL := "a37ef8"
const COLOR_SKILL := "72c0f3"
const COLOR_DEFAULT := "ffffff"


class SectionRecord extends RefCounted:
	var round_number: int
	var body: String

	func _init(p_round_number: int, p_body: String) -> void:
		round_number = p_round_number
		body = p_body

	func markup(replay: RocoEdgeReplayStageView) -> String:
		var pieces := PackedStringArray()
		if round_number >= 0:
			var heading := "————第%d回合————" % round_number
			if replay != null and replay.round_target(round_number) != null:
				pieces.append(
					'[url=round:%d][hint="跳转至此回合"]%s[/hint][/url]'
					% [round_number, heading]
				)
			else:
				pieces.append(heading)
		if not body.is_empty():
			pieces.append(body)
		return "\n".join(pieces)


var _source: RocoEdgeCombatLogDisplayBook = null
var _sections: Array[SectionRecord] = []
var _rendered_source: RocoEdgeCombatLogDisplayBook = null
var _rendered_replay_token := -1
var _rendered_markup := ""


func reset() -> void:
	_source = null
	_sections.clear()
	_rendered_source = null
	_rendered_replay_token = -1
	_rendered_markup = ""


func source_book() -> RocoEdgeCombatLogDisplayBook:
	return _source


func markup(
	book: RocoEdgeCombatLogDisplayBook,
	replay: RocoEdgeReplayStageView
) -> String:
	if book == null:
		reset()
		return ""
	var token := _replay_identity(replay)
	if _rendered_source == book and _rendered_replay_token == token:
		return _rendered_markup
	_sync_book(book)
	var pieces := PackedStringArray()
	for record: SectionRecord in _sections:
		var piece := record.markup(replay)
		if not piece.is_empty():
			pieces.append(piece)
	_rendered_markup = "\n".join(pieces)
	_rendered_source = book
	_rendered_replay_token = token
	return _rendered_markup


func _sync_book(book: RocoEdgeCombatLogDisplayBook) -> void:
	if _source == book:
		return
	var start := 0
	if _source != null:
		start = mini(int(_source.common_prefix_sections(book)), _sections.size())
		_sections.resize(start)
	_append_sections(book, start)
	_source = book


func _append_sections(book: RocoEdgeCombatLogDisplayBook, start: int) -> void:
	for section: RocoEdgeCombatLogDisplaySection in book.sections_from(start):
		var round_number := -1
		var round_opt: RocoEdgeCombatOptionalNumber = section.round()
		if round_opt != null:
			round_number = int(round_opt.value())
		_sections.append(SectionRecord.new(round_number, _format_section(section)))


static func _replay_identity(replay: RocoEdgeReplayStageView) -> int:
	return -1 if replay == null else replay.token()


static func _format_section(section: RocoEdgeCombatLogDisplaySection) -> String:
	var lines := PackedStringArray()
	for entry: RocoEdgeCombatLogDisplayEntry in section.entries():
		if RocoEdgeCombatLogText.is_diagnostic(entry):
			continue
		var line := _format_entry(entry)
		if not line.is_empty():
			lines.append(line)
	return "\n".join(lines)


static func _format_entry(entry: RocoEdgeCombatLogDisplayEntry) -> String:
	var pieces := PackedStringArray()
	for part: RocoEdgeCombatLogDisplayPart in entry.parts():
		match part.kind():
			RocoEdgeCombatLogDisplayPart.TEXT:
				var payload: RocoEdgeCombatLogDisplayPartTextPayload = part.text_payload()
				pieces.append(RocoEdgeCombatLogText.escape(payload.text()))
			RocoEdgeCombatLogDisplayPart.FIELD:
				var payload: RocoEdgeCombatLogDisplayPartFieldPayload = part.field_payload()
				pieces.append(RocoEdgeCombatLogText.escape(payload.text()))
			RocoEdgeCombatLogDisplayPart.PET:
				var payload: RocoEdgeCombatLogDisplayPartPetPayload = part.pet_payload()
				var side := payload.side().kind()
				var pet_text := payload.text()
				if pet_text.is_empty():
					pet_text = _side_label(side)
				if not pet_text.is_empty():
					pieces.append(
						"[color=#%s]【%s】[/color]"
						% [_side_color(side), RocoEdgeCombatLogText.escape(pet_text)]
					)
			RocoEdgeCombatLogDisplayPart.SKILL_USE:
				var payload: RocoEdgeCombatLogDisplayPartSkillUsePayload = part.skill_use_payload()
				var actor: RocoEdgeCombatReadLogCombatant = payload.actor()
				var side := actor.side().kind()
				pieces.append(
					"[color=#%s]【%s】[/color]使用了[color=#%s]【%s】[/color]"
					% [
						_side_color(side),
						RocoEdgeCombatLogText.escape(actor.name()),
						COLOR_SKILL,
						RocoEdgeCombatLogText.escape(payload.skill_name()),
					]
				)
			RocoEdgeCombatLogDisplayPart.LABEL:
				var payload: RocoEdgeCombatLogDisplayPartLabelPayload = part.label_payload()
				pieces.append(
					"〔%s〕 " % RocoEdgeCombatLogText.escape(payload.text())
				)
			RocoEdgeCombatLogDisplayPart.HP_EXPRESSION:
				var payload: RocoEdgeCombatLogDisplayPartHpExpressionPayload = part.hp_expression_payload()
				var terms := PackedStringArray()
				for term: RocoEdgeCombatLogDisplayMetric in payload.terms():
					terms.append(RocoEdgeCombatLogText.escape(term.text()))
				pieces.append("".join(terms))
	var wrote_metric := false
	for metric: RocoEdgeCombatLogDisplayMetric in entry.metrics():
		pieces.append(
			(" · " if wrote_metric else " ")
			+ RocoEdgeCombatLogText.escape(metric.text())
		)
		wrote_metric = true
	var text := "".join(pieces)
	if text.is_empty():
		return RocoEdgeCombatLogText.escape(entry.text())
	return text


static func _side_color(side: int) -> String:
	if side == RocoEdgeCombatReadSideKind.MY:
		return COLOR_MY
	if side == RocoEdgeCombatReadSideKind.RIVAL:
		return COLOR_RIVAL
	return COLOR_DEFAULT


static func _side_label(side: int) -> String:
	if side == RocoEdgeCombatReadSideKind.MY:
		return "我方"
	if side == RocoEdgeCombatReadSideKind.RIVAL:
		return "敌方"
	return ""
