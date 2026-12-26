extends RefCounted
class_name RocoEdgeCombatLogText

## Bind shared display fragments to Godot markup; no combat-event interpretation.
var _palette: Theme
var _rich: bool

## The real bold numeric face already used by the inspector's HP/PP readouts.
## The official face's simulated bold (variation_embolden 0.4) is too subtle at
## the compact HUD's 13px, so a sourced critical delta uses this face instead.
const CRITICAL_NUMBER_FONT := "res://Assets/UI/CombatInspector/InspectorNumbersBold.ttf"
const CRITICAL_NUMBER_FONT_SIZE := 16
const CRITICAL_NUMBER_OUTLINE_SIZE := 1
const CRITICAL_NUMBER_OUTLINE_COLOR := "#091020"
const CRITICAL_DAMAGE_BG_COLOR := "#ff4d5a38"
const CRITICAL_HEAL_BG_COLOR := "#34d39938"
const CRITICAL_NEUTRAL_BG_COLOR := "#94a3b830"

func _init(palette: Theme, rich: bool) -> void:
	_palette = palette
	_rich = rich

static func is_diagnostic(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	return entry.channel().kind() == RocoEdgeCombatLogDisplayChannel.DIAGNOSTIC

func entry_text(entry: RocoEdgeCombatLogDisplayEntry, compact := false) -> String:
	if not _rich: return entry.text()
	return _rich_entry(entry, compact, entry.category().kind(), entry.attachment())


func section_row(entry: RocoEdgeCombatLogDisplayEntry, after_first: bool) -> String:
	# The typed accessors project new native objects. Use each once for both
	# the visual spacing between actions and the contents of the line.
	var category := entry.category().kind()
	var attachment := entry.attachment()
	var line := _rich_entry(entry, false, category, attachment)
	if after_first and (category == RocoEdgeCombatLogDisplayCategory.ACTION or attachment.kind() == RocoEdgeCombatLogDisplayAttachment.RESUMED):
		return "[font_size=3]\n[/font_size]" + line
	return line


func _rich_entry(entry: RocoEdgeCombatLogDisplayEntry, compact: bool, category: int, attachment: RocoEdgeCombatLogDisplayAttachment) -> String:
	var parts := entry.parts()
	if compact and entry.context().kind() == RocoEdgeCombatReadLogContext.EFFECT:
		# Compact summaries omit the parent action. Keep the standalone
		# target unless an HP expression needs the shared metric formatting.
		var expression := false
		for part in parts:
			if part.kind() == RocoEdgeCombatLogDisplayPart.HP_EXPRESSION:
				expression = true
				break
		if not expression: return "[font_size=14]%s[/font_size]" % _text(entry.text())
	var settlement := category == RocoEdgeCombatLogDisplayCategory.SETTLEMENT
	var has_skill_title := false
	var pieces := PackedStringArray()
	for part in parts:
		match part.kind():
			RocoEdgeCombatLogDisplayPart.HP_EXPRESSION:
				var value := part.hp_expression_payload()
				var terms := PackedStringArray()
				for term in value.terms():
					terms.append(_metric(term.text(), term.tone().kind()))
				var hint := value.explanation().replace("[", "［").replace("]", "］").replace('"', "＂")
				pieces.append('[hint="%s"]%s[/hint]' % [hint, "".join(terms)])
			RocoEdgeCombatLogDisplayPart.TEXT:
				pieces.append(_text(part.text_payload().text()))
			RocoEdgeCombatLogDisplayPart.PET:
				var value := part.pet_payload()
				var mine := value.side().kind() == RocoEdgeCombatReadSideKind.MY
				pieces.append("[font_size=14]%s[/font_size]" % _colored("[%s] %s" % ["我方" if mine else "敌方", value.text()], "summary"))
			RocoEdgeCombatLogDisplayPart.FIELD:
				pieces.append(_colored(part.field_payload().text(), "field"))
			RocoEdgeCombatLogDisplayPart.SKILL_USE:
				var value := part.skill_use_payload()
				var actor := value.actor()
				var mine := actor.side().kind() == RocoEdgeCombatReadSideKind.MY
				pieces.append("%s [b]「%s」[/b]  [font_size=14]%s[/font_size]" % [_colored("[我方]" if mine else "[敌方]", "mine" if mine else "rival"), _text(value.skill_name()), _colored(actor.name(), "summary")])
				has_skill_title = true
			RocoEdgeCombatLogDisplayPart.LABEL:
				pieces.append("[font_size=13]%s[/font_size] " % _colored("〔%s〕" % part.label_payload().text(), "summary"))
	var wrote_metric := false
	for metric in entry.metrics():
		var tone := metric.tone().kind()
		var neutral := tone == RocoEdgeCombatLogDisplayTone.NEUTRAL
		if compact and neutral: continue
		var formatted := _metric(metric.text(), tone)
		pieces.append((" · " if wrote_metric else " ") + ("[font_size=14]%s[/font_size]" % formatted if neutral else formatted))
		wrote_metric = true
	var text := "".join(pieces)
	if not compact and attachment.kind() != RocoEdgeCombatLogDisplayAttachment.STANDALONE:
		var resumed := attachment.resumed_payload()
		var source := "[font_size=13]%s[/font_size]\n" % _colored(resumed.source_label(), "summary") if resumed != null else ""
		# A separate native arrow cell keeps wrapped lines in the effect lane.
		return source + "[table=2][cell padding=8,0,4,0][font_size=16]%s [/font_size][/cell][cell expand=1 shrink=false padding=0,0,0,0][font_size=16]%s[/font_size][/cell][/table]" % [_colored("↳", "summary"), text]
	if settlement:
		return "[font_size=14][color=#%s]%s[/color][/font_size]" % [_palette.get_color("summary", "CombatLog").to_html(false), text]
	if category == RocoEdgeCombatLogDisplayCategory.ACTION:
		return "[font_size=18]%s[/font_size]" % (text if has_skill_title else "[b]%s[/b]" % text)
	return "[font_size=16]%s[/font_size]" % text


func _metric(text: String, tone: int) -> String:
	match tone:
		RocoEdgeCombatLogDisplayTone.DAMAGE: return _colored(text, "damage")
		RocoEdgeCombatLogDisplayTone.HEAL: return _colored(text, "heal")
		RocoEdgeCombatLogDisplayTone.NEUTRAL: return _colored(text, "neutral")
	push_error("Unknown combat log metric tone: %s" % tone)
	return _text(text)


func skills_text(section: RocoEdgeCombatLogDisplaySection, mine: bool) -> String:
	var names := PackedStringArray()
	for highlight in section.highlights():
		if highlight.kind() != RocoEdgeCombatLogDisplayHighlight.SKILLS: continue
		var value := highlight.skills_payload()
		if (value.side().kind() == RocoEdgeCombatReadSideKind.MY) == mine:
			names.append_array(value.skills())
	var label := "[我方]" if mine else "[敌方]"
	var skills := "、".join(names) if not names.is_empty() else "—"
	return "%s：%s" % [_colored(label, "mine" if mine else "rival"), "[b]%s[/b]" % _text(skills)] if _rich else "%s：%s" % [label, skills]


## Compact battle-stage summary rendered inside the bottom-left HUD box
## (`H5_86_combat_info_txt`): actions (skills with chained `第x段`, switches,
## death switches), per-pet HP change chains, and ordered field transitions.
func concise_preview(section: RocoEdgeCombatLogDisplaySection, mine_first: bool) -> String:
	var concise := section.concise()
	if concise == null:
		return ""
	var groups := PackedStringArray()
	var first_side := RocoEdgeCombatReadSideKind.MY if mine_first else RocoEdgeCombatReadSideKind.RIVAL
	var second_side := RocoEdgeCombatReadSideKind.RIVAL if mine_first else RocoEdgeCombatReadSideKind.MY
	var first_actions := concise.my_actions() if mine_first else concise.rival_actions()
	var second_actions := concise.rival_actions() if mine_first else concise.my_actions()
	var is_round := section.round() != null

	var action_rows := PackedStringArray()
	var first_line := _concise_action_line(first_side, first_actions, is_round)
	if not first_line.is_empty():
		action_rows.append(first_line)
	var second_line := _concise_action_line(second_side, second_actions, is_round)
	if not second_line.is_empty():
		action_rows.append(second_line)
	if not action_rows.is_empty():
		groups.append("\n".join(action_rows))

	var hp_rows := PackedStringArray()
	for line: String in _concise_hp_lines(RocoEdgeCombatReadSideKind.MY, concise.my_hp_changes()):
		hp_rows.append(line)
	for line: String in _concise_hp_lines(RocoEdgeCombatReadSideKind.RIVAL, concise.rival_hp_changes()):
		hp_rows.append(line)
	if not hp_rows.is_empty():
		groups.append("\n".join(hp_rows))

	var field_line := _concise_field_line(concise.field_transitions(), is_round)
	if not field_line.is_empty():
		groups.append(field_line)

	if groups.is_empty():
		return ""
	var separator := "\n[font_size=4]\n[/font_size]" if _rich else "\n\n"
	return separator.join(groups)


func _concise_action_line(
	side: int,
	actions: Array[RocoEdgeCombatLogDisplayConciseAction],
	show_empty: bool
) -> String:
	var items := PackedStringArray()
	for action: RocoEdgeCombatLogDisplayConciseAction in actions:
		var formatted := _concise_action_item(action)
		if not formatted.is_empty():
			items.append(formatted)
	if items.is_empty() and not show_empty:
		return ""
	var mine := side == RocoEdgeCombatReadSideKind.MY
	var role := "mine" if mine else "rival"
	var tag := "[我方]:" if mine else "[敌方]:"
	if items.is_empty():
		if _rich:
			return "[font_size=13]%s %s[/font_size]" % [_colored(tag, role), _colored("—", "summary")]
		return "%s —" % tag
	if _rich:
		var sep := _colored("、", "summary")
		return "[font_size=13]%s %s[/font_size]" % [_colored(tag, role), sep.join(items)]
	return "%s %s" % [tag, "、".join(items)]


func _concise_action_item(action: RocoEdgeCombatLogDisplayConciseAction) -> String:
	match action.kind():
		RocoEdgeCombatLogDisplayConciseAction.SKILL:
			var p := action.skill_payload()
			if p == null:
				return ""
			var out := ("[b]%s[/b]" % _text(p.skill_name())) if _rich else p.skill_name()
			var seg := p.segment()
			if seg != null:
				var seg_text := "(第%d段)" % seg.value()
				out += _colored(seg_text, "summary") if _rich else seg_text
			return out
		RocoEdgeCombatLogDisplayConciseAction.SWITCH:
			var p := action.switch_payload()
			if p == null:
				return ""
			var reason := p.reason().kind()
			var from_raw := p.from_pet()
			var to_raw := p.to_pet()
			var arrow := _colored("->", "summary") if _rich else "->"
			var to_part := ("[b]%s[/b]" % _text(to_raw)) if _rich else to_raw
			if reason == RocoEdgeCombatReadLogSwitchReason.DEFEATED:
				var prefix := _colored("死亡换宠", "damage") if _rich else "死亡换宠"
				return "%s %s %s" % [prefix, arrow, to_part]
			if not from_raw.is_empty():
				var from_part := _text(from_raw) if _rich else from_raw
				return "%s %s %s" % [from_part, arrow, to_part]
			return "换宠 %s %s" % [arrow, to_part]
	return ""


func _concise_hp_lines(
	side: int,
	changes: Array[RocoEdgeCombatLogDisplayConciseHpChange]
) -> PackedStringArray:
	var rows := PackedStringArray()
	var gauges: Array[RocoEdgeCombatLogDisplayConciseHpChangeGaugePayload] = []
	for change: RocoEdgeCombatLogDisplayConciseHpChange in changes:
		if change.kind() != RocoEdgeCombatLogDisplayConciseHpChange.GAUGE:
			continue
		var p := change.gauge_payload()
		if p != null:
			gauges.append(p)
	if gauges.is_empty():
		return rows
	var mine := side == RocoEdgeCombatReadSideKind.MY
	var role := "mine" if mine else "rival"
	var side_tag := "[我方]" if mine else "[敌方]"
	var show_pet_name := gauges.size() > 1

	for p: RocoEdgeCombatLogDisplayConciseHpChangeGaugePayload in gauges:
		var pet := p.pet_name()
		var prefix_plain := ("%s %s:" % [side_tag, pet]) if (show_pet_name and not pet.is_empty()) else ("%s:" % side_tag)
		var prefix := _colored(prefix_plain, role) if _rich else prefix_plain
		var expr := ""
		var start_opt := p.start_hp()
		if start_opt != null:
			var start_str := str(start_opt.value())
			expr += _colored(start_str, "neutral") if _rich else start_str
		for delta: RocoEdgeCombatLogDisplayConciseHpDelta in p.deltas():
			var amount := delta.amount()
			var delta_str := ("+%d" % amount) if amount > 0 else ("%d" % amount)
			if _rich:
				var delta_role := "heal" if amount > 0 else ("damage" if amount < 0 else "summary")
				var colored := _colored(delta_str, delta_role)
				# A sourced critical delta keeps its original semantic color (red for
				# damage, green for heal) while standing out via larger real-bold
				# digits, an underline, a crisp 1px dark edge, and a matching soft
				# translucent highlight tint.
				if delta.critical():
					var crit_bg := CRITICAL_HEAL_BG_COLOR if amount > 0 else (CRITICAL_DAMAGE_BG_COLOR if amount < 0 else CRITICAL_NEUTRAL_BG_COLOR)
					expr += "[bgcolor=%s][outline_size=%d][outline_color=%s][font_size=%d][font=%s][u][b]%s[/b][/u][/font][/font_size][/outline_color][/outline_size][/bgcolor]" % [
						crit_bg,
						CRITICAL_NUMBER_OUTLINE_SIZE,
						CRITICAL_NUMBER_OUTLINE_COLOR,
						CRITICAL_NUMBER_FONT_SIZE,
						CRITICAL_NUMBER_FONT,
						colored,
					]
				else:
					expr += colored
			else:
				expr += delta_str
		var end_str := str(p.end_hp())
		if _rich:
			expr += " %s [b]%s[/b]" % [_colored("=", "summary"), _colored(end_str, "neutral")]
			rows.append("[font_size=13]%s %s[/font_size]" % [prefix, expr])
		else:
			expr += " = %s" % end_str
			rows.append("%s %s" % [prefix, expr])
	return rows


func _concise_field_line(
	steps: Array[RocoEdgeCombatLogDisplayConciseFieldStep],
	show_empty: bool
) -> String:
	var items := PackedStringArray()
	for step: RocoEdgeCombatLogDisplayConciseFieldStep in steps:
		match step.kind():
			RocoEdgeCombatLogDisplayConciseFieldStep.ACTIVE:
				var p := step.active_payload()
				if p == null:
					continue
				var text := ("%s(%d)" % [p.name(), p.rounds_left()]) if p.rounds_left() > 0 else p.name()
				items.append(_colored(text, "field") if _rich else text)
			RocoEdgeCombatLogDisplayConciseFieldStep.CLEARED:
				items.append(_colored("清除", "summary") if _rich else "清除")
			RocoEdgeCombatLogDisplayConciseFieldStep.EXPIRED:
				items.append(_colored("自然结束", "summary") if _rich else "自然结束")
			RocoEdgeCombatLogDisplayConciseFieldStep.NONE:
				items.append(_colored("无天气环境", "summary") if _rich else "无天气环境")
	if items.is_empty():
		if not show_empty:
			return ""
		items.append(_colored("无天气环境", "summary") if _rich else "无天气环境")
	if _rich:
		var arrow := " %s " % _colored("->", "summary")
		return "[font_size=13]%s %s[/font_size]" % [_colored("[场地]:", "field"), arrow.join(items)]
	return "[场地]: %s" % " -> ".join(items)

func _colored(value: String, role: String) -> String:
	return "[color=#%s]%s[/color]" % [_palette.get_color(role, "CombatLog").to_html(false), _text(value)]

func _text(value: String) -> String:
	# Escape external names and diagnostics before adding authored formatting.
	return escape(value)

static func escape(value: String) -> String:
	return value.replace("[", "[lb]")
