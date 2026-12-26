extends RefCounted
class_name RocoEdgeCombatLogDigest

## Unified battle digest for the desktop/mobile inspector column.
## Presents round headers, weather status/changes, deploys, skill uses (with
## chained-segment markers, protocol-certified critical hits, and misses),
## other actions, switches, faints, implicit settlements, and finish banners in
## one chronological transcript, alongside the permanent round navigation
## timeline. Consequence rows (HP changes, stat stages, status/immunity/form
## transitions) and status ticks are omitted to keep the digest concise.
##
## Dynamic pet portraits are emitted as balanced avatar tokens and bound to
## live `Texture2D` references shared with the inspector cells via
## `RichTextLabel.add_image` / `update_image` (no second disk/GPU projection).

const SKILL_FONT_SIZE := 13
const BODY_FONT_SIZE := 12
const SETTLEMENT_HEADER_FONT_SIZE := 12
const CONSEQUENCE_FONT_SIZE := 11
const HINT_FONT_SIZE := 11
const SIDE_UNKNOWN := -1
const AVATAR_ICON_PATH := "res://Assets/Official/PetPreview/icon.png"
const PET_FONT_PATH := "res://Assets/Official/Fonts/FZY4JW.ttf"
## Balanced inline-avatar sentinel replaced by `RichTextLabel.add_image(..., key)`
## in `desktop_combat_digest_view.gd`. Never collides with escaped server text.
const AVATAR_TOKEN_DELIM := "\u001e"
const AVATAR_TOKEN_PREFIX := "AVATAR:"


class Palette extends RefCounted:
	var block: String
	var border: String
	var divider: String
	var line: String
	var mine: String
	var rival: String
	var settlement: String
	var weather: String
	var heading: String
	var neutral: String
	var _res_exists_cache: Dictionary[String, bool] = {}

	func _init(theme: Theme) -> void:
		block = _pick(theme, "block", Color(0.92, 0.94, 0.965))
		border = _pick(theme, "border", Color(0.80, 0.85, 0.91))
		divider = _pick(theme, "divider", Color(0.42, 0.49, 0.59))
		line = _pick(theme, "timeline_line", Color(0.45, 0.52, 0.62))
		mine = _pick(theme, "mine", Color(0.078, 0.443, 0.968))
		rival = _pick(theme, "rival", Color(0.72, 0.35, 0.10))
		settlement = _pick(theme, "settlement", Color(0.48, 0.54, 0.62))
		weather = _pick(theme, "weather", Color(0.35, 0.45, 0.58))
		heading = _pick(theme, "heading", Color(0.10, 0.15, 0.22))
		neutral = _pick(theme, "neutral", Color(0.36, 0.43, 0.52))

	func res_exists(path: String) -> bool:
		if path.is_empty():
			return false
		if path.begins_with("res://"):
			if _res_exists_cache.has(path):
				return _res_exists_cache[path]
			var found := ResourceLoader.exists(path)
			_res_exists_cache[path] = found
			return found
		return false

	static func _pick(theme: Theme, name: String, fallback: Color) -> String:
		if theme != null and theme.has_color(name, "Digest"):
			return theme.get_color(name, "Digest").to_html(false)
		return fallback.to_html(false)


class FieldMark extends RefCounted:
	var status_text: String
	var asset_id: int

	func _init(field_status: String, asset: int) -> void:
		status_text = field_status
		asset_id = asset


class RoundFacts extends RefCounted:
	var round_number: int
	var label: String
	var my_faint := false
	var rival_faint := false
	## A successful skill whose description names 免疫异常 was used this round.
	var my_fangkong_cast := false
	var rival_fangkong_cast := false
	## The shared round projection observed immunity to every abnormal state.
	var my_all_abnormal_immunity := false
	var rival_all_abnormal_immunity := false
	var weather: FieldMark = null
	var weather_status_text: String
	var section: RocoEdgeCombatLogDisplaySection

	func _init(
		round_num: int,
		section_label: String,
		faint_my: bool,
		faint_rival: bool,
		fangkong_my: bool,
		fangkong_rival: bool,
		immunity_my: bool,
		immunity_rival: bool,
		round_weather: FieldMark,
		round_weather_status: String,
		source_section: RocoEdgeCombatLogDisplaySection
	) -> void:
		round_number = round_num
		label = section_label
		my_faint = faint_my
		rival_faint = faint_rival
		my_fangkong_cast = fangkong_my
		rival_fangkong_cast = fangkong_rival
		my_all_abnormal_immunity = immunity_my
		rival_all_abnormal_immunity = immunity_rival
		weather = round_weather
		weather_status_text = round_weather_status
		section = source_section


class DigestResult extends RefCounted:
	var text: String
	var round_paragraphs: Dictionary[int, int]

	func _init(content: String, paragraphs: Dictionary[int, int]) -> void:
		text = content
		round_paragraphs = paragraphs


## The renderer can replace a complete final block. The native paragraph count
## must still match before it removes any parsed items.
class TailRewrite extends RefCounted:
	var first: int
	var previous_count: int
	var suffix: String

	func _init(start: int, count: int, markup: String) -> void:
		first = start
		previous_count = count
		suffix = markup


class DigestUpdate extends RefCounted:
	var changed := false
	var text: String
	var timeline: String
	var round_paragraphs: Dictionary[int, int]
	## True when `text` is exactly the previously installed text plus
	## `appended_text`; the view may append instead of replacing the document.
	var append_only := false
	var appended_text: String
	## A separately balanced BBCode chunk for RichTextLabel.append_text.
	var appended_timeline: String
	var text_rewrite: TailRewrite
	var timeline_rewrite: TailRewrite


## Incremental whole-battle digest. Each immutable book reports how many leading
## sections it shares with the previous one; only the changed tail is analyzed
## and formatted again. Portraits are patched in place via `update_image` so
## loading artwork never invalidates or rebuilds the transcript.
class DigestBuilder extends RefCounted:
	var _source: RocoEdgeCombatLogDisplayBook
	var _theme: Theme
	var _facts: Array[RocoEdgeCombatLogDigest.RoundFacts] = []
	var _blocks := PackedStringArray()
	var _block_lines := PackedInt32Array()
	var _timeline := ""
	var _text := ""
	var _round_paragraphs: Dictionary[int, int] = {}
	var _paragraph_cursor := 0
	var _failed := false
	var _ready := false

	func latest_round() -> int:
		for index: int in range(_facts.size() - 1, -1, -1):
			if _facts[index].section.round() != null: return _facts[index].round_number
		return -1

	func paragraph_count() -> int:
		return _paragraph_cursor if not _failed else -1

	func round_label(round_number: int) -> String:
		for fact in _facts:
			if fact.round_number == round_number and fact.section.round() != null: return fact.label
		return ""

	func reset() -> void:
		_source = null
		_theme = null
		_facts.clear()
		_blocks.clear()
		_block_lines.clear()
		_timeline = ""
		_text = ""
		_round_paragraphs.clear()
		_paragraph_cursor = 0
		_failed = false
		_ready = false

	## Returns an update only when the rendered content may have changed. The
	## same book object, or an unchanged prefix with the same theme, returns
	## `changed == false` so the owner keeps its existing labels and scroll.
	func update(book: RocoEdgeCombatLogDisplayBook, theme: Theme) -> DigestUpdate:
		var update_result := DigestUpdate.new()
		if book == null:
			reset()
			return update_result
		var rebuild_all := not _ready or theme != _theme
		if not rebuild_all and book == _source:
			return update_result
		var start := 0
		var previous_sections := 0
		var previous_facts := 0
		var previous_text := ""
		var previous_failed := false
		var new_failed := book.projection_status().failed_payload() != null
		if not rebuild_all and _source != null:
			previous_sections = int(_source.section_count())
			previous_facts = _facts.size()
			previous_text = _text
			previous_failed = _failed
			start = mini(int(_source.common_prefix_sections(book)), _facts.size())
			if start == _facts.size() and int(book.section_count()) == start and new_failed == _failed:
				_source = book
				return update_result
		# The transcript body is flat. Only rewrite its final complete block,
		# never a changed palette or failed projection.
		var rewrite := (start > 0 and start + 1 == previous_facts
				and previous_facts == previous_sections and book.section_count() == previous_sections
				and not previous_failed and not new_failed)
		var previous_lines := _paragraph_cursor
		var last_lines := _block_lines[start] if rewrite else 0
		_facts.resize(start)
		_blocks.resize(start)
		_block_lines.resize(start)
		var palette := RocoEdgeCombatLogDigest.Palette.new(theme)
		for fact in RocoEdgeCombatLogDigest.analyze_sections(book.sections_from(start)):
			_facts.append(fact)
			var block := RocoEdgeCombatLogDigest.build_block(fact, palette)
			_blocks.append(block)
			_block_lines.append(0 if block.is_empty() else block.count("\n") + 1)
		_source = book
		_theme = theme
		_ready = true
		var last_node_paragraph := start * (1 + RocoEdgeCombatLogDigest._connector_count(previous_facts))
		if (start > 0 and start == previous_facts and start < _facts.size()
				and RocoEdgeCombatLogDigest._connector_count(start) == RocoEdgeCombatLogDigest._connector_count(_facts.size())):
			var tail := RocoEdgeCombatLogDigest._timeline_lines(_facts, palette, start)
			_timeline = _timeline.trim_suffix("[/center]") + "\n" + tail + "[/center]"
			update_result.appended_timeline = "\n[center]" + tail + "[/center]"
		elif rewrite and _timeline.count("\n") == last_node_paragraph:
			var node := RocoEdgeCombatLogDigest._timeline_lines(_facts, palette, start, false)
			_timeline = _timeline.left(_timeline.rfind("\n") + 1) + node + "[/center]"
			update_result.timeline_rewrite = TailRewrite.new(last_node_paragraph, last_node_paragraph + 1, "[center]" + node + "[/center]")
		else:
			_timeline = RocoEdgeCombatLogDigest.build_timeline_facts(_facts, theme)
		var appended_blocks := PackedStringArray()
		if (
			not rebuild_all
			and previous_sections > 0
			and start == previous_sections
			and start == previous_facts
			and not previous_failed
			and not new_failed
		):
			for index in range(start, _blocks.size()):
				if not _blocks[index].is_empty():
					appended_blocks.append(_blocks[index])
		if not appended_blocks.is_empty():
			var separator := "\n\n" if not previous_text.is_empty() else ""
			var appended_text := separator + "\n\n".join(appended_blocks)
			_text = previous_text + appended_text
			_extend_round_paragraphs(start, not previous_text.is_empty())
			update_result.changed = true
			update_result.text = _text
			update_result.timeline = _timeline
			update_result.round_paragraphs = _round_paragraphs
			update_result.append_only = true
			update_result.appended_text = appended_text
			return update_result
		_build_text(book)
		if rewrite and last_lines > 0 and not _blocks[start].is_empty():
			update_result.text_rewrite = TailRewrite.new(previous_lines - last_lines, previous_lines, _blocks[start])
		update_result.changed = true
		update_result.text = _text
		update_result.timeline = _timeline
		update_result.round_paragraphs = _round_paragraphs
		return update_result

	func _build_text(book: RocoEdgeCombatLogDisplayBook) -> void:
		var pieces := PackedStringArray()
		for block in _blocks:
			if not block.is_empty(): pieces.append(block)
		var joined := "\n\n".join(pieces)
		_failed = book.projection_status().failed_payload() != null
		if _failed:
			var failure := RocoEdgeCombatLogDigest._failure_block()
			joined = failure if joined.is_empty() else joined + "\n\n" + failure
		_text = joined
		_round_paragraphs.clear()
		var paragraph := 0
		var seen := false
		for index in range(_facts.size()):
			var line_count := _block_lines[index]
			if line_count <= 0: continue
			if seen: paragraph += 1
			_round_paragraphs[_facts[index].round_number] = paragraph
			paragraph += line_count
			seen = true
		_paragraph_cursor = paragraph

	func _extend_round_paragraphs(start: int, seen_before: bool) -> void:
		var paragraph := _paragraph_cursor
		var seen := seen_before
		for index in range(start, _facts.size()):
			var line_count := _block_lines[index]
			if line_count <= 0: continue
			if seen: paragraph += 1
			_round_paragraphs[_facts[index].round_number] = paragraph
			paragraph += line_count
			seen = true
		_paragraph_cursor = paragraph


static func avatar_key(side: int, position: int, pet_name: String) -> String:
	var side_prefix := ""
	if side == RocoEdgeCombatReadSideKind.MY:
		side_prefix = "my"
	elif side == RocoEdgeCombatReadSideKind.RIVAL:
		side_prefix = "rival"
	else:
		return ""
	if position > 0:
		return "%s:%d" % [side_prefix, position]
	var clean := pet_name.strip_edges()
	if not clean.is_empty():
		return "%s:name:%s" % [side_prefix, clean]
	return "%s:default" % side_prefix


static func _avatar_token(side: int, position: int, pet_name: String) -> String:
	var key := avatar_key(side, position, pet_name)
	if key.is_empty():
		return ""
	return "%s%s%s%s" % [
		AVATAR_TOKEN_DELIM,
		AVATAR_TOKEN_PREFIX,
		key,
		AVATAR_TOKEN_DELIM,
	]


## Remove inline avatar tokens when callers inspect plain markup text.
static func strip_avatar_tokens(markup: String) -> String:
	if not markup.contains(AVATAR_TOKEN_DELIM):
		return markup
	var segments := markup.split(AVATAR_TOKEN_DELIM)
	var out := PackedStringArray()
	for index in range(0, segments.size(), 2):
		out.append(segments[index])
	return "".join(out)


static func analyze_rounds(book: RocoEdgeCombatLogDisplayBook) -> Array[RoundFacts]:
	if book == null:
		return []
	return analyze_sections(book.sections())


## Analyze an already-projected section list. Each section carries the shared
## active-field projection with its remaining-round countdown already applied,
## so an incremental consumer can re-analyze only the appended tail.
static func analyze_sections(
	sections: Array[RocoEdgeCombatLogDisplaySection]
) -> Array[RoundFacts]:
	var result: Array[RoundFacts] = []
	for section in sections:
		var round_num := section.round().value() if section.round() != null else 0
		var active_weather: FieldMark = null
		var weather_status := String(section.weather_status_text())
		var shared_field := section.active_field()
		if shared_field != null:
			var asset_id := 0
			if shared_field.asset_id() != null:
				asset_id = int(shared_field.asset_id().value())
			active_weather = FieldMark.new(String(shared_field.status_text()), asset_id)
		var my_faint := false
		var rival_faint := false
		var my_fangkong := false
		var rival_fangkong := false
		var my_all_abnormal_immunity := section.my_all_abnormal_immunity()
		var rival_all_abnormal_immunity := section.rival_all_abnormal_immunity()

		for highlight in section.highlights():
			if highlight.kind() == RocoEdgeCombatLogDisplayHighlight.EVENT:
				var value := highlight.event_payload()
				if value != null and value.event_kind().kind() == RocoEdgeCombatLogDisplayEventKind.FAINT:
					var side := value.side()
					if side != null:
						if side.kind() == RocoEdgeCombatReadSideKind.MY: my_faint = true
						elif side.kind() == RocoEdgeCombatReadSideKind.RIVAL: rival_faint = true

		for entry in section.entries():
			if entry.channel().kind() == RocoEdgeCombatLogDisplayChannel.DIAGNOSTIC:
				continue
			var event_kind := _event_kind(entry)
			var is_death := event_kind == RocoEdgeCombatLogDisplayEventKind.FAINT
			var death_side := -1
			var action_side := -1

			var src := entry.source().kind()
			if src == RocoEdgeCombatReadLogSource.MY:
				action_side = RocoEdgeCombatReadSideKind.MY
			elif src == RocoEdgeCombatReadLogSource.RIVAL:
				action_side = RocoEdgeCombatReadSideKind.RIVAL

			for part in entry.parts():
				match part.kind():
					RocoEdgeCombatLogDisplayPart.PET:
						var pet_side := part.pet_payload().side().kind()
						death_side = pet_side
						if action_side < 0:
							action_side = pet_side
					RocoEdgeCombatLogDisplayPart.SKILL_USE:
						var skill_use := part.skill_use_payload()
						action_side = skill_use.actor().side().kind()
						if skill_use.abnormal_immunity_cast():
							if action_side == RocoEdgeCombatReadSideKind.MY: my_fangkong = true
							elif action_side == RocoEdgeCombatReadSideKind.RIVAL: rival_fangkong = true

			if is_death:
				var side := death_side if death_side >= 0 else action_side
				if side == RocoEdgeCombatReadSideKind.MY: my_faint = true
				elif side == RocoEdgeCombatReadSideKind.RIVAL: rival_faint = true
			if event_kind == RocoEdgeCombatLogDisplayEventKind.DEFEATED_SWITCH:
				var side := death_side if death_side >= 0 else action_side
				if side == RocoEdgeCombatReadSideKind.MY: my_faint = true
				elif side == RocoEdgeCombatReadSideKind.RIVAL: rival_faint = true

		var facts := RoundFacts.new(
			round_num,
			section.label(),
			my_faint,
			rival_faint,
			my_fangkong,
			rival_fangkong,
			my_all_abnormal_immunity,
			rival_all_abnormal_immunity,
			active_weather,
			weather_status,
			section
		)
		result.append(facts)
	return result


static func build_timeline(book: RocoEdgeCombatLogDisplayBook, theme: Theme) -> String:
	if book == null:
		return ""
	return build_timeline_facts(analyze_rounds(book), theme)


static func build_timeline_facts(round_facts: Array[RoundFacts], theme: Theme) -> String:
	if round_facts.is_empty():
		return ""
	return "[center]%s[/center]" % _timeline_lines(round_facts, Palette.new(theme), 0)


static func _connector_count(round_count: int) -> int:
	return 2 if round_count <= 6 else 1


static func _timeline_lines(facts: Array[RoundFacts], palette: Palette, start: int, include_first_connector := true) -> String:
	var lines := PackedStringArray()
	var connectors_between := _connector_count(facts.size())
	for i: int in range(start, facts.size()):
		if i > 0 and (i > start or include_first_connector):
			var my_line := facts[i - 1].my_all_abnormal_immunity
			var rival_line := facts[i - 1].rival_all_abnormal_immunity
			for _c in range(connectors_between):
				if my_line and rival_line:
					lines.append("[font_size=9][color=#%s]┃[/color][color=#%s]┃[/color][/font_size]" % [
						palette.mine, palette.rival
					])
				elif my_line:
					lines.append("[font_size=9][color=#%s]┃[/color][/font_size]" % palette.mine)
				elif rival_line:
					lines.append("[font_size=9][color=#%s]┃[/color][/font_size]" % palette.rival)
				else:
					lines.append("[font_size=9][color=#%s]┃[/color][/font_size]" % palette.line)

		var fact := facts[i]
		var tip := "第 %d 回合" % fact.round_number
		if fact.round_number == 0:
			tip = "开局"
		if fact.my_faint: tip += " · 我方阵亡"
		if fact.rival_faint: tip += " · 敌方阵亡"
		if fact.my_fangkong_cast: tip += " · 我方防控"
		if fact.rival_fangkong_cast: tip += " · 敌方防控"
		if fact.my_all_abnormal_immunity: tip += " · 我方免疫全部异常"
		if fact.rival_all_abnormal_immunity: tip += " · 敌方免疫全部异常"
		tip += " · 天气: " + fact.weather_status_text
		var safe_hint := _escape(tip).replace("\"", "＂")

		var markers := PackedStringArray()
		if fact.my_faint:
			markers.append("[img=12x12]res://Assets/UI/CombatInspector/Desktop/skull_my.png[/img]")
		elif fact.my_fangkong_cast:
			markers.append("[font_size=10][color=#%s]●[/color][/font_size]" % palette.mine)
		if fact.rival_faint:
			markers.append("[img=12x12]res://Assets/UI/CombatInspector/Desktop/skull_rival.png[/img]")
		elif fact.rival_fangkong_cast:
			markers.append("[font_size=10][color=#%s]●[/color][/font_size]" % palette.rival)
		var node_str := "".join(markers)
		if node_str.is_empty():
			node_str = "[font_size=8][color=#%s]●[/color][/font_size]" % palette.settlement

		var node_link := "[hint=\"%s\"][url=round:%d]%s[/url][/hint]" % [safe_hint, fact.round_number, node_str]
		lines.append(node_link)

	return "\n".join(lines)


static func build(book: RocoEdgeCombatLogDisplayBook, theme: Theme) -> String:
	return build_result(book, theme).text


static func build_result(book: RocoEdgeCombatLogDisplayBook, theme: Theme) -> DigestResult:
	if book == null:
		return DigestResult.new("", {})
	var palette := Palette.new(theme)
	var round_facts := analyze_rounds(book)
	var blocks := PackedStringArray()
	var paragraphs: Dictionary[int, int] = {}
	var current_paragraph := 0

	for fact in round_facts:
		var block_text := build_block(fact, palette)
		if not block_text.is_empty():
			if not blocks.is_empty():
				current_paragraph += 1
			paragraphs[fact.round_number] = current_paragraph
			blocks.append(block_text)
			current_paragraph += block_text.count("\n") + 1

	if book.projection_status().failed_payload() != null:
		blocks.append(_failure_block())
	return DigestResult.new("\n\n".join(blocks), paragraphs)


class _ImplicitInfo extends RefCounted:
	var side: int
	var position: int
	var pet_name: String
	var skill_label: String

	func _init(p_side: int, p_position: int, p_pet_name: String, p_skill_label: String) -> void:
		side = p_side
		position = p_position
		pet_name = p_pet_name
		skill_label = p_skill_label


static func build_block(fact: RoundFacts, palette: Palette) -> String:
	var entries: Array[RocoEdgeCombatLogDisplayEntry] = []
	for raw_entry: RocoEdgeCombatLogDisplayEntry in fact.section.entries():
		if raw_entry.channel().kind() != RocoEdgeCombatLogDisplayChannel.DIAGNOSTIC:
			entries.append(raw_entry)

	var rows := PackedStringArray()
	var last_skill_row := -1
	var last_actor_side := SIDE_UNKNOWN
	var last_actor_name := ""
	var index := 0

	while index < entries.size():
		var entry := entries[index]
		var event_kind := _event_kind(entry)
		var category := entry.category().kind()
		var attachment := entry.attachment()
		var is_resumed := attachment.kind() == RocoEdgeCombatLogDisplayAttachment.RESUMED

		if event_kind == RocoEdgeCombatLogDisplayEventKind.DEPLOY:
			last_skill_row = -1
			rows.append(_deploy_line(entry, palette))
			var deploy_side := _first_pet_side(entry)
			if deploy_side >= 0:
				last_actor_side = deploy_side
				last_actor_name = _extract_deploy_pet_name(entry)
			index += 1
			continue

		if event_kind == RocoEdgeCombatLogDisplayEventKind.SWITCH or event_kind == RocoEdgeCombatLogDisplayEventKind.DEFEATED_SWITCH:
			last_skill_row = -1
			rows.append(_switch_line(entry, palette))
			var switch_side := _entry_side(entry)
			if switch_side >= 0:
				last_actor_side = switch_side
				var switch_pets := _extract_switch_pets(entry)
				last_actor_name = switch_pets[1]
			index += 1
			continue

		if event_kind == RocoEdgeCombatLogDisplayEventKind.FAINT:
			last_skill_row = -1
			if _entry_side(entry) >= 0:
				last_actor_side = SIDE_UNKNOWN
				last_actor_name = ""
			rows.append(_death_line(entry, palette))
			index += 1
			continue

		if event_kind == RocoEdgeCombatLogDisplayEventKind.BATTLE_FINISHED:
			last_skill_row = -1
			if _entry_side(entry) >= 0:
				last_actor_side = SIDE_UNKNOWN
				last_actor_name = ""
			rows.append(_finish_line(entry, palette))
			index += 1
			continue

		if _is_implicit_settlement(entry):
			last_skill_row = -1
			var first_info := _parse_implicit_settlement(entry)
			var labels := PackedStringArray()
			if not first_info.skill_label.is_empty():
				labels.append(first_info.skill_label)
			var next_index := index + 1
			while next_index < entries.size():
				var candidate := entries[next_index]
				if _is_skipped_entry(candidate):
					next_index += 1
					continue
				if not _is_implicit_settlement(candidate):
					break
				var next_info := _parse_implicit_settlement(candidate)
				if next_info.side != first_info.side or next_info.pet_name != first_info.pet_name:
					break
				if not next_info.skill_label.is_empty():
					labels.append(next_info.skill_label)
				next_index += 1
			var joined_labels := " · ".join(labels)
			var matches_previous_actor := (
				first_info.side >= 0
				and first_info.side == last_actor_side
				and not first_info.pet_name.is_empty()
				and first_info.pet_name == last_actor_name
			)
			if matches_previous_actor:
				rows.append(_implicit_settlement_compact_row(joined_labels, palette))
			else:
				rows.append(_implicit_settlement_header(first_info, joined_labels, palette))
				if first_info.side >= 0:
					last_actor_side = first_info.side
					last_actor_name = first_info.pet_name
			index = next_index
			continue

		if event_kind == RocoEdgeCombatLogDisplayEventKind.WEATHER:
			last_skill_row = -1
			if _entry_side(entry) >= 0:
				last_actor_side = SIDE_UNKNOWN
				last_actor_name = ""
			rows.append(_weather_event_line(entry, palette))
			index += 1
			continue

		if category == RocoEdgeCombatLogDisplayCategory.ACTION and _has_skill_use(entry):
			rows.append(_skill_line(entry, palette))
			last_skill_row = rows.size() - 1
			var skill_side := _skill_actor_side(entry)
			if skill_side >= 0:
				last_actor_side = skill_side
				last_actor_name = _skill_actor_name(entry)
			index += 1
			continue

		if event_kind == RocoEdgeCombatLogDisplayEventKind.MISS:
			if last_skill_row >= 0 and last_skill_row < rows.size() and not is_resumed:
				rows[last_skill_row] += " [font_size=%d][color=#%s]〈未命中〉[/color][/font_size]" % [
					CONSEQUENCE_FONT_SIZE, palette.settlement
				]
			index += 1
			continue

		if category == RocoEdgeCombatLogDisplayCategory.ACTION:
			last_skill_row = -1
			rows.append(_other_action_line(entry, palette))
			var action_side := _first_pet_side(entry)
			if action_side >= 0:
				last_actor_side = action_side
				last_actor_name = _first_pet_name(entry)
			index += 1
			continue

		index += 1

	var divider := "[color=#%s]────────[/color]" % palette.divider
	var header := "[center]%s [url=round:%d][color=#%s][b]%s[/b][/color][/url] %s[/center]" % [
		divider, fact.round_number, palette.heading, _escape(fact.label), divider
	]
	var lines := PackedStringArray([header])
	if fact.round_number > 0 or fact.weather != null:
		var weather_line := "[center]%s[/center]" % _weather_banner(fact.weather, fact.weather_status_text, palette)
		lines.append(weather_line)
	for row: String in rows:
		lines.append(row)
	return "\n".join(lines)


static func _res_exists(path: String, palette: Palette = null) -> bool:
	if palette != null:
		return palette.res_exists(path)
	return not path.is_empty() and path.begins_with("res://") and ResourceLoader.exists(path)


static func icon_tag(path: String, icon_size: int = 15, palette: Palette = null) -> String:
	if path.is_empty() or not _res_exists(path, palette):
		return ""
	return "[img=%dx%d]%s[/img]" % [icon_size, icon_size, path]


static func weather_text(weather: FieldMark) -> String:
	return weather.status_text if weather != null else ""


static func weather_icon_path(weather: FieldMark) -> String:
	if weather == null or weather.asset_id <= 0:
		return ""
	var path := _icon_path(weather.asset_id)
	return path if ResourceLoader.exists(path) else ""


static func side_color(side: int, palette: Palette) -> String:
	if side == RocoEdgeCombatReadSideKind.MY:
		return palette.mine
	if side == RocoEdgeCombatReadSideKind.RIVAL:
		return palette.rival
	return palette.neutral


static func side_tag(side: int) -> String:
	if side == RocoEdgeCombatReadSideKind.MY:
		return "[我方]"
	if side == RocoEdgeCombatReadSideKind.RIVAL:
		return "[敌方]"
	return "[系统]"


static func _failure_block() -> String:
	return "[font_size=%d][i]日志读取中断，仅显示已读取部分[/i][/font_size]" % CONSEQUENCE_FONT_SIZE


static func _skill_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette) -> String:
	var skill_use: RocoEdgeCombatLogDisplayPartSkillUsePayload = null
	var suffix := ""
	for part: RocoEdgeCombatLogDisplayPart in entry.parts():
		match part.kind():
			RocoEdgeCombatLogDisplayPart.SKILL_USE:
				skill_use = part.skill_use_payload()
			RocoEdgeCombatLogDisplayPart.TEXT:
				suffix += part.text_payload().text()
	if skill_use == null:
		return _other_action_line(entry, palette)
	var actor := skill_use.actor()
	var actor_name := actor.name()
	var side_kind := actor.side().kind()
	var color := side_color(side_kind, palette)
	var prefix := side_tag(side_kind)
	var avatar := _avatar_token(side_kind, int(actor.position()), actor_name)
	var pet_tag := _pet_name_tag(actor_name, palette)
	var seg := skill_use.segment()
	var seg_text := "(第%d段)" % int(seg.value()) if seg != null and int(seg.value()) > 1 else ""
	var hits_bbcode := ""
	var clean_suffix := suffix.strip_edges()
	if not clean_suffix.is_empty():
		hits_bbcode = "[font_size=%d][color=#%s]%s[/color][/font_size]" % [
			CONSEQUENCE_FONT_SIZE, palette.settlement, _escape(clean_suffix)
		]
	var crit_bbcode := ""
	if skill_use.critical():
		crit_bbcode = "[font_size=%d][color=#%s], 暴击了![/color][/font_size]" % [
			SKILL_FONT_SIZE, color
		]
	return "[font_size=%d][color=#%s]%s [/color][/font_size]%s[font_size=%d][color=#%s] %s [b]「%s」[/b]%s[/color][/font_size]%s%s" % [
		SKILL_FONT_SIZE, color, prefix,
		avatar,
		SKILL_FONT_SIZE, color, pet_tag, _escape(skill_use.skill_name()), seg_text,
		hits_bbcode, crit_bbcode,
	]


static func _parse_implicit_settlement(entry: RocoEdgeCombatLogDisplayEntry) -> _ImplicitInfo:
	var pet_name := ""
	var pet_side := _entry_side(entry)
	var pet_pos := 0
	for part: RocoEdgeCombatLogDisplayPart in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
			var payload := part.pet_payload()
			pet_name = payload.text()
			pet_side = payload.side().kind()
			pet_pos = int(payload.position())
			break
	var label := ""
	var detail := entry.detail()
	if detail != null and detail.kind() == RocoEdgeCombatLogDisplayEntryDetail.IMPLICIT_SETTLEMENT:
		var payload := detail.implicit_settlement_payload()
		var compact_label := payload.compact_label()
		if compact_label != null:
			label = String(compact_label.value())
	return _ImplicitInfo.new(pet_side, pet_pos, pet_name, label)


static func _implicit_settlement_header(
	info: _ImplicitInfo,
	joined_labels: String,
	palette: Palette
) -> String:
	var color := side_color(info.side, palette)
	var prefix := side_tag(info.side)
	var avatar := _avatar_token(info.side, info.position, info.pet_name)
	var pet_tag := _pet_name_tag(info.pet_name, palette)
	var detail_bbcode := ""
	if not joined_labels.is_empty():
		detail_bbcode = " [color=#%s]%s[/color]" % [palette.neutral, _escape(joined_labels)]
	return "[font_size=%d][color=#%s]%s [/color][/font_size]%s[font_size=%d][color=#%s] %s[/color] [color=#%s]〔隐式结算〕[/color]%s[/font_size]" % [
		SETTLEMENT_HEADER_FONT_SIZE, color, prefix,
		avatar,
		SETTLEMENT_HEADER_FONT_SIZE, color, pet_tag, palette.settlement, detail_bbcode,
	]


static func _implicit_settlement_compact_row(joined_labels: String, palette: Palette) -> String:
	var detail_bbcode := ""
	if not joined_labels.is_empty():
		detail_bbcode = " [color=#%s]%s[/color]" % [palette.neutral, _escape(joined_labels)]
	return _indent_row("[color=#%s]〔隐式结算〕[/color]%s" % [palette.settlement, detail_bbcode], palette)


static func _deploy_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette) -> String:
	var side := _entry_side(entry)
	var pos := 0
	var pet_name := ""
	var detail := entry.detail()
	if detail != null and detail.kind() == RocoEdgeCombatLogDisplayEntryDetail.DEPLOY:
		var spirit := detail.deploy_payload().spirit()
		side = spirit.side().kind()
		pos = int(spirit.position())
		pet_name = spirit.name()
	else:
		for part in entry.parts():
			if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
				var payload := part.pet_payload()
				side = payload.side().kind()
				pos = int(payload.position())
				pet_name = payload.text()
				break
	var color := side_color(side, palette)
	var prefix := side_tag(side)
	var avatar := _avatar_token(side, pos, pet_name)
	var pet_tag := _pet_name_tag(pet_name, palette)
	return "[font_size=%d][color=#%s]%s 派出 [/color][/font_size]%s[font_size=%d][color=#%s] %s[/color][/font_size]" % [
		BODY_FONT_SIZE, color, prefix,
		avatar,
		BODY_FONT_SIZE, color, pet_tag,
	]


static func _death_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette) -> String:
	var pet_name := ""
	var side := _entry_side(entry)
	var pos := 0
	var detail := entry.detail()
	if detail != null and detail.kind() == RocoEdgeCombatLogDisplayEntryDetail.FAINT:
		var target := detail.faint_payload().target()
		pet_name = target.name()
		side = target.side().kind()
		pos = int(target.position())
	else:
		for part in entry.parts():
			if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
				var payload := part.pet_payload()
				pet_name = payload.text()
				side = payload.side().kind()
				pos = int(payload.position())
				break
	var color := side_color(side, palette)
	var prefix := side_tag(side)
	if not pet_name.is_empty():
		var avatar := _avatar_token(side, pos, pet_name)
		var pet_tag := _pet_name_tag(pet_name, palette)
		return "[font_size=%d][color=#%s]%s [/color][/font_size]%s[font_size=%d][color=#%s] %s [b]倒下了[/b][/color][/font_size]" % [
			BODY_FONT_SIZE, color, prefix,
			avatar,
			BODY_FONT_SIZE, color, pet_tag,
		]
	return "[font_size=%d][color=#%s]%s [b]倒下了[/b][/color][/font_size]" % [
		BODY_FONT_SIZE, color, prefix
	]


static func _switch_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette) -> String:
	var side := _entry_side(entry)
	var from_pet := ""
	var to_pet := ""
	var detail := entry.detail()
	if detail != null and detail.kind() == RocoEdgeCombatLogDisplayEntryDetail.SWITCH:
		var payload := detail.switch_payload()
		from_pet = payload.from().name()
		to_pet = payload.to().name()
		side = payload.from().side().kind()
	var color := side_color(side, palette)
	var text_content := entry.text()
	var prefix := side_tag(side)
	var is_death_switch := _event_kind(entry) == RocoEdgeCombatLogDisplayEventKind.DEFEATED_SWITCH
	var action_name := "死亡换宠:" if is_death_switch else "换宠:"

	if not from_pet.is_empty() and not to_pet.is_empty():
		var avatar_from := _avatar_token(side, 0, from_pet)
		var avatar_to := _avatar_token(side, 0, to_pet)
		var from_tag := _pet_name_tag(from_pet, palette)
		var to_tag := _pet_name_tag(to_pet, palette)
		return "[font_size=%d][color=#%s]%s %s [/color][/font_size]%s[font_size=%d][color=#%s] %s → [/color][/font_size]%s[font_size=%d][color=#%s] %s[/color][/font_size]" % [
			BODY_FONT_SIZE, color, prefix, action_name,
			avatar_from,
			BODY_FONT_SIZE, color, from_tag,
			avatar_to,
			BODY_FONT_SIZE, color, to_tag,
		]
	elif not to_pet.is_empty():
		var avatar_to := _avatar_token(side, 0, to_pet)
		var to_tag := _pet_name_tag(to_pet, palette)
		return "[font_size=%d][color=#%s]%s %s → [/color][/font_size]%s[font_size=%d][color=#%s] %s[/color][/font_size]" % [
			BODY_FONT_SIZE, color, prefix, action_name,
			avatar_to,
			BODY_FONT_SIZE, color, to_tag,
		]
	return "[font_size=%d][color=#%s]%s %s %s[/color][/font_size]" % [
		BODY_FONT_SIZE, color, prefix, action_name, _escape(text_content)
	]


static func _other_action_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette) -> String:
	var pet_name := ""
	var pet_side := _entry_side(entry)
	var pet_pos := 0
	var rest := ""
	for part in entry.parts():
		match part.kind():
			RocoEdgeCombatLogDisplayPart.PET:
				var payload := part.pet_payload()
				if pet_name.is_empty():
					pet_name = payload.text()
					pet_side = payload.side().kind()
					pet_pos = int(payload.position())
			RocoEdgeCombatLogDisplayPart.TEXT:
				rest += part.text_payload().text()
	var color := side_color(pet_side, palette)
	var prefix := side_tag(pet_side)
	if not pet_name.is_empty():
		var avatar := _avatar_token(pet_side, pet_pos, pet_name)
		var pet_tag := _pet_name_tag(pet_name, palette)
		return "[font_size=%d][color=#%s]%s [/color][/font_size]%s[font_size=%d][color=#%s] %s[/color][color=#%s]%s[/color][/font_size]" % [
			BODY_FONT_SIZE, color, prefix,
			avatar,
			BODY_FONT_SIZE, color, pet_tag, palette.heading, _escape(rest),
		]
	return "[font_size=%d][color=#%s]%s[/color][/font_size]" % [
		BODY_FONT_SIZE, color, _escape(entry.text())
	]


static func _finish_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette) -> String:
	return "[center][font_size=%d][color=#%s][b]── %s ──[/b][/color][/font_size][/center]" % [
		BODY_FONT_SIZE, palette.heading, _escape(entry.text())
	]


static func _weather_event_line(
	entry: RocoEdgeCombatLogDisplayEntry,
	palette: Palette
) -> String:
	var detail := entry.detail()
	if detail != null and detail.kind() == RocoEdgeCombatLogDisplayEntryDetail.WEATHER_EXPIRED:
		var expired := detail.weather_expired_payload()
		var expired_pieces := PackedStringArray()
		expired_pieces.append("[color=#%s]〔场地〕[/color] " % palette.settlement)
		if expired != null:
			var expired_asset := expired.asset_id()
			var expired_asset_id := int(expired_asset.value()) if expired_asset != null else 0
			if expired_asset_id > 0:
				var expired_icon := icon_tag(_icon_path(expired_asset_id), 15, palette)
				if not expired_icon.is_empty():
					expired_pieces.append(expired_icon + " ")
			expired_pieces.append("[color=#%s]%s[/color]" % [palette.weather, _escape(expired.name())])
			expired_pieces.append("[color=#%s] 自然结束[/color]" % palette.neutral)
		else:
			expired_pieces.append("[color=#%s]天气/环境自然结束[/color]" % palette.neutral)
		return "[font_size=%d]%s[/font_size]" % [CONSEQUENCE_FONT_SIZE, "".join(expired_pieces)]
	if detail == null or detail.kind() != RocoEdgeCombatLogDisplayEntryDetail.WEATHER:
		return "[font_size=%d][color=#%s]%s[/color][/font_size]" % [
			CONSEQUENCE_FONT_SIZE, palette.weather, _escape(entry.text())
		]
	var payload := detail.weather_payload()
	var weather: RocoEdgeCombatLogDisplayWeather = payload.weather()
	if not payload.cleared() and weather == null:
		return "[font_size=%d][color=#%s]%s[/color][/font_size]" % [
			CONSEQUENCE_FONT_SIZE, palette.weather, _escape(entry.text())
		]
	var pieces := PackedStringArray()
	pieces.append("[color=#%s]〔场地〕[/color] " % palette.settlement)
	if payload.cleared():
		pieces.append("[color=#%s]清除天气/环境[/color]" % palette.weather)
	else:
		var asset := weather.asset_id()
		var asset_id := int(asset.value()) if asset != null else 0
		if asset_id > 0:
			var icon := icon_tag(_icon_path(asset_id), 15, palette)
			if not icon.is_empty():
				pieces.append(icon + " ")
		pieces.append("[color=#%s]%s[/color]" % [palette.weather, _escape(weather.name())])
		var rounds_left := int(weather.rounds_left())
		if rounds_left > 0:
			pieces.append("[color=#%s](%d回合)[/color]" % [palette.neutral, rounds_left])
	return "[font_size=%d]%s[/font_size]" % [CONSEQUENCE_FONT_SIZE, "".join(pieces)]


static func _indent_row(body: String, palette: Palette) -> String:
	return "  [font_size=%d][color=#%s]↳[/color] %s[/font_size]" % [
		CONSEQUENCE_FONT_SIZE, palette.settlement, body
	]


static func _weather_banner(field: FieldMark, status_text: String, palette: Palette) -> String:
	var text := status_text
	if field == null or field.asset_id <= 0:
		return "[font_size=%d][color=#%s]%s[/color][/font_size]" % [HINT_FONT_SIZE, palette.weather, _escape(text)]
	var path := _icon_path(field.asset_id)
	if not _res_exists(path, palette):
		return "[font_size=%d][color=#%s]%s[/color][/font_size]" % [HINT_FONT_SIZE, palette.weather, _escape(text)]
	var hint := _escape(text).replace("\"", "＂")
	return "[hint=\"%s\"][img=20x20]%s[/img] [font_size=%d][color=#%s]%s[/color][/font_size][/hint]" % [
		hint, path, HINT_FONT_SIZE, palette.weather, _escape(text)
	]


static func _icon_path(asset_id: int) -> String:
	return "res://Assets/Official/WeatherIcons/%d.png" % asset_id


static func _pet_name_tag(name: String, palette: Palette = null) -> String:
	if name.is_empty():
		return ""
	if _res_exists(PET_FONT_PATH, palette):
		return "[font=%s]%s[/font]" % [PET_FONT_PATH, _escape(name)]
	return _escape(name)


static func _extract_switch_pets(entry: RocoEdgeCombatLogDisplayEntry) -> Array[String]:
	var from_pet := ""
	var to_pet := ""
	var detail := entry.detail()
	if detail != null and detail.kind() == RocoEdgeCombatLogDisplayEntryDetail.SWITCH:
		var payload := detail.switch_payload()
		from_pet = payload.from().name()
		to_pet = payload.to().name()
	return [from_pet, to_pet]


static func _entry_side(entry: RocoEdgeCombatLogDisplayEntry) -> int:
	for part in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
			return part.pet_payload().side().kind()
		elif part.kind() == RocoEdgeCombatLogDisplayPart.SKILL_USE:
			return part.skill_use_payload().actor().side().kind()
	var src := entry.source().kind()
	if src == RocoEdgeCombatReadLogSource.MY:
		return RocoEdgeCombatReadSideKind.MY
	if src == RocoEdgeCombatReadLogSource.RIVAL:
		return RocoEdgeCombatReadSideKind.RIVAL
	return SIDE_UNKNOWN


static func _has_skill_use(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	for part: RocoEdgeCombatLogDisplayPart in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.SKILL_USE:
			return true
	return false


static func _skill_actor_side(entry: RocoEdgeCombatLogDisplayEntry) -> int:
	for part: RocoEdgeCombatLogDisplayPart in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.SKILL_USE:
			return part.skill_use_payload().actor().side().kind()
	return _entry_side(entry)


static func _skill_actor_name(entry: RocoEdgeCombatLogDisplayEntry) -> String:
	for part: RocoEdgeCombatLogDisplayPart in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.SKILL_USE:
			return part.skill_use_payload().actor().name()
	return ""


static func _first_pet_side(entry: RocoEdgeCombatLogDisplayEntry) -> int:
	for part: RocoEdgeCombatLogDisplayPart in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
			return part.pet_payload().side().kind()
	return _entry_side(entry)


static func _first_pet_name(entry: RocoEdgeCombatLogDisplayEntry) -> String:
	for part: RocoEdgeCombatLogDisplayPart in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
			var t := part.pet_payload().text().strip_edges()
			if not t.is_empty():
				return t
	return ""


static func _is_implicit_settlement(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	return _event_kind(entry) == RocoEdgeCombatLogDisplayEventKind.IMPLICIT_SETTLEMENT


static func _is_skipped_entry(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	var event_kind := _event_kind(entry)
	if (
		event_kind == RocoEdgeCombatLogDisplayEventKind.DEPLOY
		or event_kind == RocoEdgeCombatLogDisplayEventKind.SWITCH
		or event_kind == RocoEdgeCombatLogDisplayEventKind.DEFEATED_SWITCH
		or event_kind == RocoEdgeCombatLogDisplayEventKind.FAINT
		or event_kind == RocoEdgeCombatLogDisplayEventKind.BATTLE_FINISHED
		or event_kind == RocoEdgeCombatLogDisplayEventKind.IMPLICIT_SETTLEMENT
		or event_kind == RocoEdgeCombatLogDisplayEventKind.WEATHER
	):
		return false
	return entry.category().kind() != RocoEdgeCombatLogDisplayCategory.ACTION


static func _event_kind(entry: RocoEdgeCombatLogDisplayEntry) -> int:
	return entry.event_kind().kind()


static func _extract_deploy_pet_name(entry: RocoEdgeCombatLogDisplayEntry) -> String:
	var detail := entry.detail()
	if detail != null and detail.kind() == RocoEdgeCombatLogDisplayEntryDetail.DEPLOY:
		return detail.deploy_payload().spirit().name()
	return _first_pet_name(entry)


static func _escape(text: String) -> String:
	return text.replace(AVATAR_TOKEN_DELIM, "").replace("[", "[lb]")
