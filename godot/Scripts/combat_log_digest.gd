extends RefCounted
class_name RocoEdgeCombatLogDigest

## Formatted compact battle digest for the desktop inspector column.
## Supports two viewing modes:
## - CONCISE: Flat linear arrangement of moves, switches, deaths, calculations and implicit settlements.
## - FULL: 2-column layout (mine on left, rival on right) with pet avatars and arrow flows.
## Also generates a permanent round navigation timeline with death nodes (blue for mine, orange for rival),
## abnormal prevention (防控) usage rounds, and round weather.

enum Mode { CONCISE, FULL }

const BODY_FONT_SIZE := 15
const SKILL_FONT_SIZE := 18
const SETTLEMENT_FONT_SIZE := 14
const AVATAR_ICON_PATH := "res://Assets/Official/PetPreview/icon.png"
const PET_FONT_PATH := "res://Assets/Official/Fonts/FZY4JW.ttf"
## Official transparent combat artwork shared with the inspector cells and the
## concise digest. Consequence rows use these instead of arbitrary emoji.
const ICON_ROOT := "res://Assets/Official/CombatInspectorIcons/"
const ABILITY_ICON_FILES: Dictionary[String, String] = {
	"物攻": "00032", "物防": "00033", "魔攻": "00034", "魔防": "00035",
	"速度": "00036", "命中": "00038", "闪避": "00037", "暴击": "00007",
}
const STATE_ICON_FILES: Dictionary[String, String] = {
	"睡眠": "00018", "麻醉": "00019", "麻痹": "00019", "烧伤": "00020",
	"冰冻": "00021", "中毒": "00022", "剧毒": "00023", "混乱": "00025",
	"恐惧": "00026", "寄生": "00027", "诅咒": "00028", "迷惑": "00029",
	"恶梦": "00030", "束缚": "00024",
}

## Known official fixtures for specific pets used in tests and showcase runs.
const KNOWN_PET_ICONS: Dictionary[String, String] = {
	"迪莫": "res://Assets/Official/PetPreview/14.png",
	"安麦伦": "res://Tests/Fixtures/CombatInspector/portrait-3226.png",
}


class Palette extends RefCounted:
	var block: String
	var border: String
	var divider: String
	var line: String
	var mine: String
	var rival: String
	var card_bg: String
	var card_border: String
	var banner_bg: String
	var settlement: String
	var weather: String
	var heading: String
	var _res_exists_cache: Dictionary[String, bool] = {}
	var _file_exists_cache: Dictionary[String, bool] = {}

	func _init(theme: Theme) -> void:
		block = _pick(theme, "block", Color(0.92, 0.94, 0.965))
		border = _pick(theme, "border", Color(0.80, 0.85, 0.91))
		divider = _pick(theme, "divider", Color(0.42, 0.49, 0.59))
		line = _pick(theme, "timeline_line", Color(0.45, 0.52, 0.62))
		mine = _pick(theme, "mine", Color(0.078, 0.443, 0.968))
		rival = _pick(theme, "rival", Color(0.72, 0.35, 0.10))
		card_bg = _pick(theme, "card_bg", Color(1.0, 1.0, 1.0))
		card_border = _pick(theme, "card_border", Color(0.60, 0.66, 0.74))
		banner_bg = _pick(theme, "banner_bg", Color(0.95, 0.96, 0.98))
		settlement = _pick(theme, "settlement", Color(0.48, 0.54, 0.62))
		weather = _pick(theme, "weather", Color(0.35, 0.45, 0.58))
		heading = _pick(theme, "heading", Color(0.10, 0.15, 0.22))

	func res_exists(path: String) -> bool:
		if path.is_empty():
			return false
		if path.begins_with("res://"):
			if _res_exists_cache.has(path):
				return _res_exists_cache[path]
			var found := ResourceLoader.exists(path)
			_res_exists_cache[path] = found
			return found
		return ResourceLoader.exists(path)

	func file_exists(path: String) -> bool:
		if path.is_empty():
			return false
		if _file_exists_cache.has(path):
			return _file_exists_cache[path]
		var found := FileAccess.file_exists(path)
		_file_exists_cache[path] = found
		return found

	static func _pick(theme: Theme, name: String, fallback: Color) -> String:
		if theme != null and theme.has_color(name, "Digest"):
			return theme.get_color(name, "Digest").to_html(false)
		return fallback.to_html(false)


class FieldMark extends RefCounted:
	var name: String
	var text: String
	var asset_id: int
	var initial_rounds: int
	var cast_round: int

	func _init(field_name: String, full_text: String, asset: int, rounds: int = 0, at_round: int = 0) -> void:
		name = field_name
		text = full_text
		asset_id = asset
		initial_rounds = rounds
		cast_round = at_round


class SkillLine extends RefCounted:
	var entry: RocoEdgeCombatLogDisplayEntry
	var missed := false

	func _init(value: RocoEdgeCombatLogDisplayEntry) -> void:
		entry = value


class EntryTarget extends RefCounted:
	var name: String
	var side: int

	func _init(value_name: String, value_side: int) -> void:
		name = value_name
		side = value_side


## One consequence branch inside an action card. Each branch keeps its own
## observed target and gauge so a multi-target effect is not flattened into
## one aggregate amount.
class FullConsequence extends RefCounted:
	enum Kind { DAMAGE, HEAL, STAT, STATUS, SETTLEMENT }

	var kind: int
	var target_name: String
	var target_side: int
	var text: String
	var amount: int
	var critical: bool
	var relation: String
	var gauge: String

	func _init(
		value_kind: int,
		value_target: String,
		value_target_side: int,
		value_text: String,
		value_amount: int = 0,
		value_critical: bool = false,
		value_relation: String = "",
		value_gauge: String = ""
	) -> void:
		kind = value_kind
		target_name = value_target
		target_side = value_target_side
		text = value_text
		amount = value_amount
		critical = value_critical
		relation = value_relation
		gauge = value_gauge


## Ordered timeline item shared by action cards and centered banners, so a
## switch or death keeps its observed position instead of being collected
## after every action in the round.
class FullRoundItem extends RefCounted:
	pass


class FullBanner extends FullRoundItem:
	enum Kind { DEPLOY, SWITCH, DEATH, SETTLEMENT }

	var kind: int
	var side: int
	var pet_name: String
	var from_pet: String
	var to_pet: String
	var text: String
	var emphasis: bool

	func _init(
		value_kind: int,
		value_side: int = -1,
		value_pet_name: String = "",
		value_from: String = "",
		value_to: String = "",
		value_text: String = "",
		value_emphasis: bool = true
	) -> void:
		kind = value_kind
		side = value_side
		pet_name = value_pet_name
		from_pet = value_from
		to_pet = value_to
		text = value_text
		emphasis = value_emphasis

	static func deploy(value_side: int, value_pet_name: String) -> FullBanner:
		return FullBanner.new(Kind.DEPLOY, value_side, value_pet_name)

	static func switch(value_side: int, value_from: String, value_to: String) -> FullBanner:
		return FullBanner.new(Kind.SWITCH, value_side, "", value_from, value_to)

	static func death(value_side: int, value_pet_name: String) -> FullBanner:
		return FullBanner.new(Kind.DEATH, value_side, value_pet_name)

	static func settlement(value_text: String) -> FullBanner:
		return FullBanner.new(Kind.SETTLEMENT, -1, "", "", "", value_text, false)

	func plain_text() -> String:
		var prefix := "[我方]" if side == RocoEdgeCombatReadSideKind.MY else "[敌方]"
		match kind:
			Kind.DEPLOY:
				return "%s 派出 %s" % [prefix, pet_name]
			Kind.SWITCH:
				if from_pet.is_empty():
					return "%s 换宠：%s" % [prefix, to_pet]
				return "%s 换宠：%s ➔ %s" % [prefix, from_pet, to_pet]
			Kind.DEATH:
				return "%s %s 倒下了" % [prefix, pet_name]
			Kind.SETTLEMENT:
				return "〔结算〕 %s" % text
		return text


class FullActionCard extends FullRoundItem:
	var side_kind: int
	var actor_name: String
	var skill_name: String
	var missed := false
	var target_name := ""
	var target_side := -1
	var consequences: Array[FullConsequence] = []

	func _init(side: int, actor: String, skill: String) -> void:
		side_kind = side
		actor_name = actor
		skill_name = skill

	## Keep the first opposing target for the card's flow header; a self-target
	## consequence is only used when no opposing target was observed.
	func note_target(value_name: String, value_side: int) -> void:
		if value_name.is_empty():
			return
		if target_name.is_empty() or (value_side != side_kind and target_side == side_kind):
			target_name = value_name
			target_side = value_side

	func add_consequence(value: FullConsequence) -> void:
		consequences.append(value)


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
		section = source_section


class DigestResult extends RefCounted:
	var text: String
	var round_paragraphs: Dictionary[int, int]

	func _init(content: String, paragraphs: Dictionary[int, int]) -> void:
		text = content
		round_paragraphs = paragraphs


class DigestUpdate extends RefCounted:
	var changed := false
	var text: String
	var timeline: String
	var round_paragraphs: Dictionary[int, int]


## One selected round projected for the scene-owned bubble list. The items are
## already ordered; the view no longer carries a textual first/second-hand tag.
class FullRoundView extends RefCounted:
	var round_number: int
	var label: String
	var weather: FieldMark
	var items: Array[FullRoundItem]
	var next_round: int
	var next_label: String

	func _init(
		value_round: int,
		value_label: String,
		value_weather: FieldMark,
		value_items: Array[FullRoundItem],
		value_next_round: int,
		value_next_label: String
	) -> void:
		round_number = value_round
		label = value_label
		weather = value_weather
		items = value_items
		next_round = value_next_round
		next_label = value_next_label


## Incremental fact/timeline cache for the scene-owned full-info view. It
## analyzes only appended sections and builds no BBCode blocks; the selected
## round is collected on demand.
class RoundViewBuilder extends RefCounted:
	var _source: RocoEdgeCombatLogDisplayBook
	var _theme: Theme
	var _facts: Array[RocoEdgeCombatLogDigest.RoundFacts] = []
	var _timeline := ""
	var _failed := false
	var _ready := false

	func reset() -> void:
		_source = null
		_theme = null
		_facts.clear()
		_timeline = ""
		_failed = false
		_ready = false

	func update(book: RocoEdgeCombatLogDisplayBook, theme: Theme) -> bool:
		if book == null:
			reset()
			return false
		var rebuild_all := not _ready or theme != _theme
		if not rebuild_all and book == _source:
			return false
		var start := 0
		if not rebuild_all and _source != null:
			start = mini(int(_source.common_prefix_sections(book)), _facts.size())
			var failed := book.projection_status().failed_payload() != null
			if start == _facts.size() and int(book.section_count()) == start and failed == _failed:
				_source = book
				return false
		_facts.resize(start)
		var carry: RocoEdgeCombatLogDigest.FieldMark = _facts[start - 1].weather if start > 0 else null
		for fact in RocoEdgeCombatLogDigest.analyze_sections(book.sections_from(start), carry):
			_facts.append(fact)
		_source = book
		_theme = theme
		_failed = book.projection_status().failed_payload() != null
		_ready = true
		_timeline = RocoEdgeCombatLogDigest.build_timeline_facts(_facts, theme)
		return true

	func timeline() -> String:
		return _timeline

	func facts() -> Array[RocoEdgeCombatLogDigest.RoundFacts]:
		return _facts

	func latest_round() -> int:
		if _facts.is_empty():
			return -1
		return _facts[_facts.size() - 1].round_number

	func round_index(round_number: int) -> int:
		for index in range(_facts.size()):
			if _facts[index].round_number == round_number:
				return index
		return -1

	func has_round(round_number: int) -> bool:
		for fact in _facts:
			if fact.round_number == round_number:
				return true
		return false

	func view(round_number: int) -> FullRoundView:
		for index in range(_facts.size()):
			var fact := _facts[index]
			if fact.round_number != round_number:
				continue
			var next_round := -1
			var next_label := ""
			if index + 1 < _facts.size():
				next_round = _facts[index + 1].round_number
				next_label = _facts[index + 1].label
			return FullRoundView.new(
				fact.round_number,
				fact.label,
				fact.weather,
				RocoEdgeCombatLogDigest.collect_full_round(fact),
				next_round,
				next_label
			)
		return null


## Incremental whole-battle digest. Each immutable book reports how many leading
## sections it shares with the previous one; only the changed tail is analyzed
## and formatted again. The block list stays parallel to the facts so a truncated
## tail can be dropped without renumbering cached rounds.
class DigestBuilder extends RefCounted:
	var _source: RocoEdgeCombatLogDisplayBook
	var _theme: Theme
	var _mode := -1
	var _pet_icons: Dictionary[String, String] = {}
	var _facts: Array[RocoEdgeCombatLogDigest.RoundFacts] = []
	var _blocks := PackedStringArray()
	var _block_lines := PackedInt32Array()
	var _timeline := ""
	var _text := ""
	var _round_paragraphs: Dictionary[int, int] = {}
	var _failed := false
	var _ready := false

	func reset() -> void:
		_source = null
		_theme = null
		_mode = -1
		_pet_icons.clear()
		_facts.clear()
		_blocks.clear()
		_block_lines.clear()
		_timeline = ""
		_text = ""
		_round_paragraphs.clear()
		_failed = false
		_ready = false

	## Returns an update only when the rendered content may have changed. The
	## same book object, or an unchanged prefix with identical settings, returns
	## `changed == false` so the owner keeps its existing labels and scroll.
	func update(
		book: RocoEdgeCombatLogDisplayBook,
		theme: Theme,
		mode: int,
		pet_icons: Dictionary[String, String]
	) -> DigestUpdate:
		var update_result := DigestUpdate.new()
		if book == null:
			reset()
			return update_result
		var rebuild_all := not _ready or mode != _mode or theme != _theme or pet_icons != _pet_icons
		if not rebuild_all and book == _source:
			return update_result
		var start := 0
		if not rebuild_all and _source != null:
			start = mini(int(_source.common_prefix_sections(book)), _facts.size())
			var failed := book.projection_status().failed_payload() != null
			if start == _facts.size() and int(book.section_count()) == start and failed == _failed:
				# The new object carries the same content; keep the rendered text.
				_source = book
				return update_result
		_facts.resize(start)
		_blocks.resize(start)
		_block_lines.resize(start)
		var carry: RocoEdgeCombatLogDigest.FieldMark = _facts[start - 1].weather if start > 0 else null
		var palette := RocoEdgeCombatLogDigest.Palette.new(theme)
		for fact in RocoEdgeCombatLogDigest.analyze_sections(book.sections_from(start), carry):
			_facts.append(fact)
			var block := RocoEdgeCombatLogDigest.build_block(fact, palette, mode, pet_icons)
			_blocks.append(block)
			_block_lines.append(0 if block.is_empty() else block.count("\n") + 1)
		_source = book
		_theme = theme
		_mode = mode
		_pet_icons = pet_icons.duplicate()
		_ready = true
		_timeline = RocoEdgeCombatLogDigest.build_timeline_facts(_facts, theme)
		_build_text(book)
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
			if seen: paragraph += 2
			_round_paragraphs[_facts[index].round_number] = paragraph
			paragraph += line_count
			seen = true


static func analyze_rounds(book: RocoEdgeCombatLogDisplayBook) -> Array[RoundFacts]:
	if book == null:
		return []
	return analyze_sections(book.sections(), null)


## Analyze an already-projected section list. `initial_weather` is the field
## mark still active before the first section, so an incremental consumer can
## re-analyze only the appended tail instead of walking the whole battle.
static func analyze_sections(
	sections: Array[RocoEdgeCombatLogDisplaySection],
	initial_weather: FieldMark
) -> Array[RoundFacts]:
	var result: Array[RoundFacts] = []
	var active_weather: FieldMark = initial_weather
	for section in sections:
		var round_num := section.round().value() if section.round() != null else 0
		# Expire weather if rounds ran out before this round
		if active_weather != null and active_weather.initial_rounds > 0 and round_num > 0 and active_weather.cast_round > 0:
			if round_num >= active_weather.cast_round + active_weather.initial_rounds:
				active_weather = null
		var my_faint := false
		var rival_faint := false
		var my_fangkong := false
		var rival_fangkong := false
		var my_all_abnormal_immunity := section.my_all_abnormal_immunity()
		var rival_all_abnormal_immunity := section.rival_all_abnormal_immunity()

		# Check highlights
		for highlight in section.highlights():
			if highlight.kind() == RocoEdgeCombatLogDisplayHighlight.EVENT:
				var value := highlight.event_payload()
				if value != null and value.event_kind().kind() == RocoEdgeCombatLogDisplayEventKind.FAINT:
					var side := value.side()
					if side != null:
						if side.kind() == RocoEdgeCombatReadSideKind.MY: my_faint = true
						elif side.kind() == RocoEdgeCombatReadSideKind.RIVAL: rival_faint = true

		# Check entries
		for entry in section.entries():
			if entry.channel().kind() == RocoEdgeCombatLogDisplayChannel.DIAGNOSTIC:
				continue
			var mark := _field_mark(entry)
			if mark != null:
				if mark.asset_id == 21 or mark.name == "锁定" or "锁" in mark.name or "锁" in mark.text:
					active_weather = FieldMark.new("锁天气环境", mark.text, 21, mark.initial_rounds, round_num)
				elif mark.asset_id > 0:
					active_weather = FieldMark.new(mark.name, mark.text, mark.asset_id, mark.initial_rounds, round_num)
				elif entry.text().contains("清除"):
					active_weather = null
			elif entry.text().contains("清除") and ("天气" in entry.text() or "环境" in entry.text()):
				active_weather = null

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
	var facts := round_facts
	var palette := Palette.new(theme)
	var round_count := facts.size()
	var lines := PackedStringArray()

	# Dynamic range: adjust vertical connector line spacing according to round density,
	# but always keep a continuous line between points.
	var connectors_between: int = 2 if round_count <= 6 else 1

	for i in range(round_count):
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
		var w_text := _weather_status_text(fact.weather, fact.round_number, false)
		tip += " · 天气: " + w_text
		var safe_hint := _escape(tip).replace("\"", "＂")

		# A death owns its side's glyph. Otherwise a successful prevention skill
		# becomes a larger side-colored dot, and both sides sit side by side.
		var markers := PackedStringArray()
		if fact.my_faint:
			markers.append("[img=16x16]res://Assets/UI/CombatInspector/Desktop/skull_my.png[/img]")
		elif fact.my_fangkong_cast:
			markers.append("[font_size=14][color=#%s]●[/color][/font_size]" % palette.mine)
		if fact.rival_faint:
			markers.append("[img=16x16]res://Assets/UI/CombatInspector/Desktop/skull_rival.png[/img]")
		elif fact.rival_fangkong_cast:
			markers.append("[font_size=14][color=#%s]●[/color][/font_size]" % palette.rival)
		var node_str := "".join(markers)
		if node_str.is_empty():
			node_str = "[font_size=11][color=#%s]●[/color][/font_size]" % palette.settlement

		var node_link := "[hint=\"%s\"][url=round:%d]%s[/url][/hint]" % [safe_hint, fact.round_number, node_str]
		lines.append(node_link)

		if i < round_count - 1:
			# A side immune to every abnormal state colors its connector. Two
			# immune sides keep two parallel bars instead of merging colors.
			var my_line := fact.my_all_abnormal_immunity
			var rival_line := fact.rival_all_abnormal_immunity
			for _c in range(connectors_between):
				if my_line and rival_line:
					lines.append("[font_size=12][color=#%s]┃[/color][color=#%s]┃[/color][/font_size]" % [
						palette.mine, palette.rival
					])
				elif my_line:
					lines.append("[font_size=12][color=#%s]┃[/color][/font_size]" % palette.mine)
				elif rival_line:
					lines.append("[font_size=12][color=#%s]┃[/color][/font_size]" % palette.rival)
				else:
					lines.append("[font_size=12][color=#%s]┃[/color][/font_size]" % palette.line)

	return "[center]%s[/center]" % ["\n".join(lines)]


static func build(book: RocoEdgeCombatLogDisplayBook, theme: Theme, mode: int = Mode.CONCISE, pet_icons: Dictionary[String, String] = {}) -> String:
	return build_result(book, theme, mode, pet_icons).text


static func build_result(book: RocoEdgeCombatLogDisplayBook, theme: Theme, mode: int = Mode.CONCISE, pet_icons: Dictionary[String, String] = {}) -> DigestResult:
	if book == null:
		return DigestResult.new("", {})
	var palette := Palette.new(theme)
	var round_facts := analyze_rounds(book)
	var blocks := PackedStringArray()
	var paragraphs: Dictionary[int, int] = {}
	var current_paragraph := 0

	for fact in round_facts:
		var block_text := build_block(fact, palette, mode, pet_icons)
		if not block_text.is_empty():
			if not blocks.is_empty():
				current_paragraph += 2
			paragraphs[fact.round_number] = current_paragraph
			blocks.append(block_text)
			current_paragraph += block_text.count("\n") + 1

	if book.projection_status().failed_payload() != null:
		blocks.append(_failure_block())
	return DigestResult.new("\n\n".join(blocks), paragraphs)


static func build_block(fact: RoundFacts, palette: Palette, mode: int, pet_icons: Dictionary[String, String]) -> String:
	if mode == Mode.CONCISE:
		return _build_concise_round(fact, palette, pet_icons)
	return _build_full_round(fact, palette, pet_icons)


## The scene-owned bubble binds this text below its component header and skill
## rows. The branches keep the shared tree glyphs and inline semantic colors.
static func build_consequence_text(card: FullActionCard, palette: Palette, mine: bool) -> String:
	return "\n".join(_consequence_lines(card, palette, mine))


static func ability_icon_path(text: String) -> String:
	for name: String in ABILITY_ICON_FILES:
		if text.begins_with(name):
			return ICON_ROOT + ABILITY_ICON_FILES[name] + ".png"
	return ""


static func state_icon_path(text: String) -> String:
	for name: String in STATE_ICON_FILES:
		if text.contains(name):
			return ICON_ROOT + STATE_ICON_FILES[name] + ".png"
	return ""


static func _res_exists(path: String, palette: Palette = null) -> bool:
	if palette != null:
		return palette.res_exists(path)
	return not path.is_empty() and ResourceLoader.exists(path)


static func icon_tag(path: String, icon_size: int = 16, palette: Palette = null) -> String:
	if path.is_empty() or not _res_exists(path, palette):
		return ""
	return "[img=%dx%d]%s[/img] " % [icon_size, icon_size, path]


static func avatar_path(pet_icons: Dictionary[String, String], pet_name: String, side: int) -> String:
	var path := _resolve_avatar_path(pet_icons, pet_name, side)
	if not path.is_empty():
		return path
	return AVATAR_ICON_PATH if ResourceLoader.exists(AVATAR_ICON_PATH) else ""


static func weather_text(weather: FieldMark, current_round: int) -> String:
	return _weather_status_text(weather, current_round, false)


static func weather_icon_path(weather: FieldMark) -> String:
	if weather == null or weather.asset_id <= 0:
		return ""
	var path := _icon_path(weather.asset_id)
	return path if ResourceLoader.exists(path) else ""


static func banner_color(banner: FullBanner, palette: Palette) -> String:
	if banner.kind == FullBanner.Kind.SETTLEMENT:
		return palette.settlement
	return side_color(banner.side, palette)


static func side_color(side: int, palette: Palette) -> String:
	return palette.mine if side == RocoEdgeCombatReadSideKind.MY else palette.rival


static func _failure_block() -> String:
	return "[font_size=%d][i]日志读取中断，仅显示已读取部分[/i][/font_size]" % SETTLEMENT_FONT_SIZE


## Concise mode: Flat sequence of moves, deaths, weather, switches, and implicit settlements with centered divider headers.
static func _build_concise_round(fact: RoundFacts, palette: Palette, pet_icons: Dictionary[String, String]) -> String:
	var rows := PackedStringArray()
	var skills: Array[SkillLine] = []
	var last_skill_row := -1

	for entry in fact.section.entries():
		if entry.channel().kind() == RocoEdgeCombatLogDisplayChannel.DIAGNOSTIC:
			continue
		var category := entry.category().kind()
		var mark := _field_mark(entry)

		if mark != null and mark.asset_id > 0:
			continue

		if _is_switch_entry(entry):
			rows.append(_switch_line(entry, palette, pet_icons))
			continue

		if _is_death_entry(entry):
			rows.append(_death_line(entry, palette, pet_icons))
			continue

		if category == RocoEdgeCombatLogDisplayCategory.PROPERTY_CHANGE:
			continue
		if category == RocoEdgeCombatLogDisplayCategory.HP_CHANGE or _has_hp_expression(entry) or not entry.metrics().is_empty():
			continue

		if category == RocoEdgeCombatLogDisplayCategory.SETTLEMENT:
			rows.append(_settlement_line(entry, palette))
			continue

		if category == RocoEdgeCombatLogDisplayCategory.ACTION and _has_skill_use(entry):
			var line := SkillLine.new(entry)
			skills.append(line)
			rows.append(_concise_skill_line(line, palette, pet_icons))
			last_skill_row = rows.size() - 1
		elif _is_miss(entry) and not skills.is_empty():
			skills[skills.size() - 1].missed = true
			if last_skill_row >= 0 and last_skill_row < rows.size():
				rows[last_skill_row] += " [color=#%s]〈未命中〉[/color]" % palette.settlement

	var divider := "[color=#%s]────────[/color]" % palette.divider
	var header := "[center]%s [url=round:%d][color=#%s][b]%s[/b][/color][/url] %s[/center]" % [
		divider, fact.round_number, palette.heading, _escape(fact.label), divider
	]
	var weather_status := _weather_status_text(fact.weather, fact.round_number, true)
	var weather_line := "[center][font_size=%d][color=#%s]%s[/color][/font_size][/center]" % [
		BODY_FONT_SIZE, palette.weather, weather_status
	]

	var body := "\n".join(rows) if not rows.is_empty() else "[font_size=%d][color=#%s]无行动[/color][/font_size]" % [SETTLEMENT_FONT_SIZE, palette.settlement]
	return "%s\n%s\n\n%s" % [header, weather_line, body]


## Collect one round's ordered cards and banners as typed data. The BBCode
## projection and the scene-owned bubble view both consume this single analysis.
static func collect_full_round(fact: RoundFacts) -> Array[FullRoundItem]:
	var items: Array[FullRoundItem] = []

	var current_mine_card: FullActionCard = null
	var current_rival_card: FullActionCard = null
	var last_acting_card: FullActionCard = null

	for entry in fact.section.entries():
		if entry.channel().kind() == RocoEdgeCombatLogDisplayChannel.DIAGNOSTIC:
			continue
		var category := entry.category().kind()
		var mark := _field_mark(entry)
		# Field environment changes are displayed in the round header bar
		if entry.text().begins_with("〔场地〕") or mark != null:
			continue

		if _is_deploy_entry(entry):
			items.append(FullBanner.deploy(_entry_side(entry), _extract_deploy_pet_name(entry)))
			continue

		if _is_death_entry(entry):
			items.append(FullBanner.death(_entry_side(entry), _extract_death_pet_name(entry)))
			continue

		if _is_switch_entry(entry):
			var pets := _extract_switch_pets(entry)
			items.append(FullBanner.switch(_entry_side(entry), pets[0], pets[1]))
			continue

		if category == RocoEdgeCombatLogDisplayCategory.ACTION and _has_skill_use(entry):
			var line := SkillLine.new(entry)
			var skill_side := _skill_side(line)
			var actor := ""
			var s_name := ""
			for part in entry.parts():
				if part.kind() == RocoEdgeCombatLogDisplayPart.SKILL_USE:
					var p := part.skill_use_payload()
					actor = p.actor().name()
					s_name = p.skill_name()
					break
			var card := FullActionCard.new(skill_side, actor, s_name)
			items.append(card)
			if skill_side == RocoEdgeCombatReadSideKind.MY:
				current_mine_card = card
			else:
				current_rival_card = card
			last_acting_card = card
			continue

		if _is_miss(entry):
			if last_acting_card != null:
				last_acting_card.missed = true
				var miss_target := _entry_target(entry)
				last_acting_card.note_target(miss_target.name, miss_target.side)
			continue

		var side := _entry_side(entry)
		var target_card := last_acting_card
		if target_card == null:
			target_card = current_mine_card if side == RocoEdgeCombatReadSideKind.MY else current_rival_card

		# Property changes also carry a positive metric, so the shared category
		# must decide before the HP branch. Their metric tone is not an HP amount.
		if category == RocoEdgeCombatLogDisplayCategory.PROPERTY_CHANGE:
			_record_property_change(target_card, entry)
			continue

		# A settlement is its own event group, not the previous action's
		# consequence. Keep it with the most recent card of its sourced actor;
		# when that actor has no card in this round, give it a standalone banner
		# instead of attaching it to the opponent's action.
		if category == RocoEdgeCombatLogDisplayCategory.SETTLEMENT:
			var settlement_card := current_mine_card if side == RocoEdgeCombatReadSideKind.MY else current_rival_card
			if settlement_card != null:
				_record_settlement(settlement_card, entry)
			else:
				items.append(FullBanner.settlement(_settlement_text(entry)))
			continue

		# Damage or calculation
		if category == RocoEdgeCombatLogDisplayCategory.HP_CHANGE or _has_hp_expression(entry):
			_record_hp_change(target_card, entry)
			continue

		# Other events (immunity, abnormal state, etc.)
		var event_kind := _event_kind(entry)
		if event_kind == RocoEdgeCombatLogDisplayEventKind.IMMUNITY \
			or event_kind == RocoEdgeCombatLogDisplayEventKind.STATUS_APPLIED \
			or event_kind == RocoEdgeCombatLogDisplayEventKind.STATUS_TRIGGERED \
			or event_kind == RocoEdgeCombatLogDisplayEventKind.STATUS_ENDED:
			_record_status(target_card, entry, event_kind)
			continue

	return items


## Full-info mode follows the approved battle-report structure: a round bar
## with a timeline node, alternating left/right action cards, an actor -> target
## flow, tree-branch consequences, and full-width death/switch banners.
static func _build_full_round(fact: RoundFacts, palette: Palette, pet_icons: Dictionary[String, String]) -> String:
	var items := collect_full_round(fact)
	var blocks := PackedStringArray()
	blocks.append(_render_round_header(fact, palette))
	for item in items:
		if item is FullActionCard:
			blocks.append(_render_full_action(item as FullActionCard, palette, pet_icons))
		elif item is FullBanner:
			blocks.append(_render_full_banner(item as FullBanner, palette, pet_icons))

	if items.is_empty():
		blocks.append("[table=1][cell expand=1 bg=#%s border=#%s padding=6,6,6,6][center][font_size=12][color=#%s]本回合无行动[/color][/font_size][/center][/cell][/table]" % [
			palette.block, palette.border, palette.settlement
		])

	return "\n".join(blocks)


static func _render_round_header(fact: RoundFacts, palette: Palette) -> String:
	var title := "[font_size=14][color=#%s]◉  [url=round:%d][b]%s[/b][/url][/color][/font_size]" % [
		palette.heading, fact.round_number, _escape(fact.label)
	]
	var weather := _weather_banner(fact.weather, fact.round_number, palette)
	return "[table=2][cell expand=7 bg=#%s border=#%s padding=7,5,7,6]%s[/cell][cell expand=4 bg=#%s border=#%s padding=7,5,6,7][right]%s[/right][/cell][/table]" % [
		palette.block, palette.border, title, palette.block, palette.border, weather
	]


static func _render_full_action(card: FullActionCard, palette: Palette, pet_icons: Dictionary[String, String]) -> String:
	var content := _render_card_content(card, palette, pet_icons)
	var bubble := "[table=1][cell expand=1 bg=#%s border=#%s padding=12,10,12,12]%s[/cell][/table]" % [
		palette.card_bg, palette.card_border, content
	]
	if card.side_kind == RocoEdgeCombatReadSideKind.MY:
		return bubble
	return "[right]%s[/right]" % bubble


static func _render_full_banner(banner: FullBanner, palette: Palette, pet_icons: Dictionary[String, String]) -> String:
	var text := _banner_markup(banner, palette, pet_icons)
	if not banner.emphasis:
		return "[center][table=1][cell expand=1 bg=#%s border=#%s padding=4,4,4,4][font_size=12][color=#%s]%s[/color][/font_size][/cell][/table][/center]" % [
			palette.block, palette.border, palette.settlement, text
		]
	return "[center][table=1][cell expand=1 bg=#%s border=#%s padding=6,5,6,5][font_size=13][color=#%s][b]%s[/b][/color][/font_size][/cell][/table][/center]" % [
		palette.banner_bg, palette.heading, palette.heading, text
	]


static func _banner_markup(banner: FullBanner, palette: Palette, pet_icons: Dictionary[String, String]) -> String:
	if banner.kind == FullBanner.Kind.SETTLEMENT:
		return "〔结算〕 %s" % _escape(banner.text)
	var color := palette.mine if banner.side == RocoEdgeCombatReadSideKind.MY else palette.rival
	var prefix := "[我方]" if banner.side == RocoEdgeCombatReadSideKind.MY else "[敌方]"
	match banner.kind:
		FullBanner.Kind.DEPLOY:
			var avatar := _avatar_tag(pet_icons, banner.pet_name, banner.side, 18, palette)
			return "[color=#%s]%s 派出 %s%s[/color]" % [color, prefix, avatar, _pet_name_tag(banner.pet_name, palette)]
		FullBanner.Kind.DEATH:
			var skull := "res://Assets/UI/CombatInspector/Desktop/skull_rival.png"
			if banner.side == RocoEdgeCombatReadSideKind.MY:
				skull = "res://Assets/UI/CombatInspector/Desktop/skull_my.png"
			var icon := icon_tag(skull, 16, palette)
			if banner.pet_name.is_empty():
				return "%s[color=#%s]%s 倒下了[/color]" % [icon, color, prefix]
			var avatar := _avatar_tag(pet_icons, banner.pet_name, banner.side, 18, palette)
			return "%s[color=#%s]%s %s%s 倒下了[/color]" % [icon, color, prefix, avatar, _pet_name_tag(banner.pet_name, palette)]
		FullBanner.Kind.SWITCH:
			if banner.to_pet.is_empty():
				return "[color=#%s]%s 换宠[/color]" % [color, prefix]
			var to_avatar := _avatar_tag(pet_icons, banner.to_pet, banner.side, 18, palette)
			var to_tag := _pet_name_tag(banner.to_pet, palette)
			if banner.from_pet.is_empty():
				return "[color=#%s]%s 换宠: %s%s[/color]" % [color, prefix, to_avatar, to_tag]
			var from_avatar := _avatar_tag(pet_icons, banner.from_pet, banner.side, 18, palette)
			var from_tag := _pet_name_tag(banner.from_pet, palette)
			return "[color=#%s]%s 换宠: %s%s [color=#%s]➔[/color] %s%s[/color]" % [
				color, prefix, from_avatar, from_tag, palette.line, to_avatar, to_tag
			]
	return _escape(banner.plain_text())


static func _settlement_text(entry: RocoEdgeCombatLogDisplayEntry) -> String:
	return entry.text().trim_prefix("〔隐式结算〕").trim_prefix("〔结算〕").strip_edges()


static func _target_flow(card: FullActionCard, palette: Palette, pet_icons: Dictionary[String, String], mirror: bool) -> String:
	if card.target_name.is_empty() or card.target_name == card.actor_name:
		return ""
	var color := palette.mine if card.target_side == RocoEdgeCombatReadSideKind.MY else palette.rival
	var avatar := _avatar_tag(pet_icons, card.target_name, card.target_side, 20, palette)
	var pet_tag := "[font_size=12][color=#%s][b]%s[/b][/color][/font_size]" % [color, _pet_name_tag(card.target_name, palette)]
	if mirror:
		return "%s%s [color=#%s]⬅[/color]" % [avatar, pet_tag, palette.line]
	return "[color=#%s]➔[/color] %s%s" % [palette.line, avatar, pet_tag]


static func _consequence_lines(card: FullActionCard, palette: Palette, mine: bool) -> Array[String]:
	var lines: Array[String] = []
	var count := card.consequences.size()
	for index in range(count):
		var consequence := card.consequences[index]
		var body := _consequence_text(card, consequence, palette, mine)
		if body.is_empty():
			continue
		var last := index == count - 1
		var glyph := ("└─" if last else "├─") if mine else ("─┘" if last else "─┤")
		if mine:
			lines.append("[font_size=12][color=#%s]%s[/color] %s[/font_size]" % [palette.line, glyph, body])
		else:
			lines.append("[font_size=12]%s [color=#%s]%s[/color][/font_size]" % [body, palette.line, glyph])
	return lines


static func _consequence_text(card: FullActionCard, consequence: FullConsequence, palette: Palette, mine: bool) -> String:
	var target := ""
	if not consequence.target_name.is_empty():
		var target_color := side_color(consequence.target_side, palette)
		target = "[color=#%s]%s[/color]" % [target_color, _pet_name_tag(consequence.target_name)]
	var icon_prefix := ""
	var icon_suffix := ""
	var body := ""
	match consequence.kind:
		FullConsequence.Kind.DAMAGE:
			var crit := "暴击！" if consequence.critical else ""
			var directed := ("对 %s " % target) if not target.is_empty() else ""
			var relation := ("  [b]〔%s〕[/b]" % consequence.relation) if not consequence.relation.is_empty() else ""
			var gauge := ("  [color=#%s]%s[/color]" % [palette.settlement, _escape(consequence.gauge)]) if not consequence.gauge.is_empty() else ""
			if consequence.critical:
				var icon := icon_tag(ICON_ROOT + "00007.png")
				if mine:
					icon_prefix = icon
				else:
					icon_suffix = icon
			body = "%s[b][color=#%s]%s%s造成 %d 伤害[/color][/b]%s%s%s" % [
				icon_prefix, palette.heading, crit, directed, consequence.amount, relation, gauge, icon_suffix
			]
		FullConsequence.Kind.HEAL:
			var directed := ("对 %s " % target) if not target.is_empty() and consequence.target_name != card.actor_name else ""
			body = "[b][color=#%s]%s回复 %d HP[/color][/b]" % [palette.heading, directed, consequence.amount]
		FullConsequence.Kind.STAT:
			var icon := icon_tag(ability_icon_path(consequence.text))
			if mine:
				icon_prefix = icon
			else:
				icon_suffix = icon
			var directed := ("%s " % target) if not target.is_empty() and consequence.target_name != card.actor_name else ""
			body = "%s%s[color=#%s]%s[/color]%s" % [icon_prefix, directed, palette.heading, _escape(consequence.text), icon_suffix]
		FullConsequence.Kind.STATUS:
			var icon := icon_tag(state_icon_path(consequence.text))
			if mine:
				icon_prefix = icon
			else:
				icon_suffix = icon
			var directed := ("%s " % target) if not target.is_empty() and consequence.target_name != card.actor_name else ""
			body = "%s%s[color=#%s]%s[/color]%s" % [icon_prefix, directed, palette.heading, _escape(consequence.text), icon_suffix]
		FullConsequence.Kind.SETTLEMENT:
			body = "[color=#%s]〔结算〕 %s[/color]" % [palette.settlement, _escape(consequence.text)]
	return body


static func _weather_banner(field: FieldMark, current_round: int, palette: Palette) -> String:
	var text := _weather_status_text(field, current_round, false)
	if field == null or field.asset_id <= 0:
		return "[font_size=12][color=#%s]%s[/color][/font_size]" % [palette.weather, _escape(text)]
	var path := _icon_path(field.asset_id)
	if not _res_exists(path, palette):
		return "[font_size=12][color=#%s]%s[/color][/font_size]" % [palette.weather, _escape(text)]
	var hint := _escape(text).replace("\"", "＂")
	return "[hint=\"%s\"][img=24x24]%s[/img] [font_size=12][color=#%s]%s[/color][/font_size][/hint]" % [
		hint, path, palette.weather, _escape(text)
	]


static func _icon_path(asset_id: int) -> String:
	return "res://Assets/Official/WeatherIcons/%d.png" % asset_id


static func _avatar_tag(
	pet_icons: Dictionary[String, String] = {},
	pet_name: String = "",
	side: int = -1,
	icon_size: int = 18,
	palette: Palette = null
) -> String:
	var path := _resolve_avatar_path(pet_icons, pet_name, side, palette)
	if not path.is_empty():
		return "[img=%dx%d]%s[/img] " % [icon_size, icon_size, path]
	if _res_exists(AVATAR_ICON_PATH, palette):
		return "[img=%dx%d]%s[/img] " % [icon_size, icon_size, AVATAR_ICON_PATH]
	return "● "


static func _pet_name_tag(name: String, palette: Palette = null) -> String:
	if name.is_empty():
		return ""
	if _res_exists(PET_FONT_PATH, palette):
		return "[font=%s]%s[/font]" % [PET_FONT_PATH, _escape(name)]
	return _escape(name)


static func _resolve_avatar_path(
	pet_icons: Dictionary[String, String],
	pet_name: String,
	side: int,
	palette: Palette = null
) -> String:
	var raw_name := pet_name.trim_prefix("[").trim_suffix("]").strip_edges()
	var clean_name := raw_name.trim_prefix("我方").trim_prefix("敌方").trim_prefix("对方").strip_edges()
	var side_key := "my" if side == RocoEdgeCombatReadSideKind.MY else ("rival" if side == RocoEdgeCombatReadSideKind.RIVAL else "")

	for name_candidate: String in [raw_name, clean_name]:
		if name_candidate.is_empty():
			continue
		if not side_key.is_empty():
			var side_scoped_key := "%s:%s" % [side_key, name_candidate]
			if pet_icons.has(side_scoped_key):
				var candidate: String = pet_icons[side_scoped_key]
				if _is_valid_image_path(candidate, palette):
					return candidate
		if pet_icons.has(name_candidate):
			var candidate: String = pet_icons[name_candidate]
			if _is_valid_image_path(candidate, palette):
				return candidate
		if KNOWN_PET_ICONS.has(name_candidate):
			var candidate: String = KNOWN_PET_ICONS[name_candidate]
			if _is_valid_image_path(candidate, palette):
				return candidate

	if not side_key.is_empty():
		var default_side_key := "%s:default" % side_key
		if pet_icons.has(default_side_key):
			var candidate: String = pet_icons[default_side_key]
			if _is_valid_image_path(candidate, palette):
				return candidate

	return ""


static func _is_valid_image_path(path: String, palette: Palette = null) -> bool:
	if path.is_empty():
		return false
	if path.begins_with("res://") or path.begins_with("user://"):
		return _res_exists(path, palette)
	# The host cache path is only drawable while its file exists. Godot's weak
	# resource cache can still report `has_cached` for a released texture, which
	# would make the RichTextLabel emit "No loader found" instead of falling back.
	if palette != null:
		return palette.file_exists(path)
	return FileAccess.file_exists(path)


static func _extract_death_pet_name(entry: RocoEdgeCombatLogDisplayEntry) -> String:
	for part in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
			var t := part.pet_payload().text().strip_edges()
			if not t.is_empty() and t != "我方" and t != "敌方" and t != "对方":
				return t
	var text_val := entry.text()
	var words := text_val.split(" ")
	for w in words:
		var s := w.strip_edges()
		if s.begins_with("[") and s.ends_with("]"):
			continue
		if s == "倒下了" or s == "倒下" or s == "死亡" or s == "阵亡":
			continue
		if not s.is_empty():
			return s
	return ""


static func _concise_skill_line(skill: SkillLine, palette: Palette, pet_icons: Dictionary[String, String]) -> String:
	for part in skill.entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.SKILL_USE:
			var value := part.skill_use_payload()
			var actor := value.actor()
			var actor_name := actor.name()
			var side_kind := actor.side().kind()
			var mine := side_kind == RocoEdgeCombatReadSideKind.MY
			var color := palette.mine if mine else palette.rival
			var prefix := "[我方]" if mine else "[敌方]"
			var miss := " [color=#%s]〈未命中〉[/color]" % palette.settlement if skill.missed else ""
			var avatar := _avatar_tag(pet_icons, actor_name, side_kind, 18, palette)
			var pet_tag := _pet_name_tag(actor_name, palette)
			return "[font_size=%d][color=#%s]%s %s%s [b]「%s」[/b][/color][/font_size]%s" % [
				SKILL_FONT_SIZE, color, prefix, avatar, pet_tag, _escape(value.skill_name()), miss
			]
	return _event_line(skill.entry, palette)


static func _render_card_content(card: FullActionCard, palette: Palette, pet_icons: Dictionary[String, String]) -> String:
	var mine := card.side_kind == RocoEdgeCombatReadSideKind.MY
	var color := palette.mine if mine else palette.rival
	var prefix := "[我方]" if mine else "[敌方]"
	var avatar := _avatar_tag(pet_icons, card.actor_name, card.side_kind, 24, palette)
	var actor_tag := "%s[font_size=13][color=#%s][b]%s %s[/b][/color][/font_size]" % [
		avatar, color, prefix, _pet_name_tag(card.actor_name, palette)
	]
	var flow := _target_flow(card, palette, pet_icons, not mine)
	var miss := " [color=#%s]〈未命中〉[/color]" % palette.settlement if card.missed else ""
	var skill_line := "[font_size=15][color=#%s]释放技能 [b]「%s」[/b][/color][/font_size]%s" % [
		color, _escape(card.skill_name), miss
	]
	var branches := _consequence_lines(card, palette, mine)

	var lines: Array[String] = []
	if mine:
		var header := actor_tag
		if not flow.is_empty():
			header += "  " + flow
		lines.append(header)
		lines.append(skill_line)
		lines.append_array(branches)
	else:
		var header := ""
		if not flow.is_empty():
			header += flow + "  "
		header += actor_tag
		lines.append("[right]%s[/right]" % header)
		lines.append("[right]%s[/right]" % skill_line)
		for branch in branches:
			lines.append("[right]%s[/right]" % branch)
	return "\n".join(lines)


static func _record_hp_change(card: FullActionCard, entry: RocoEdgeCombatLogDisplayEntry) -> void:
	if card == null:
		return
	var target := _entry_target(entry)
	card.note_target(target.name, target.side)
	var raw := entry.text()
	var critical := "暴击" in raw
	var relation := _damage_relation(raw)
	var damage := 0
	var heal := 0
	var gauge := ""
	var terms: Array[RocoEdgeCombatLogDisplayMetric] = []
	for metric: RocoEdgeCombatLogDisplayMetric in entry.metrics():
		terms.append(metric)
	if terms.is_empty():
		for part in entry.parts():
			if part.kind() != RocoEdgeCombatLogDisplayPart.HP_EXPRESSION:
				continue
			var payload := part.hp_expression_payload()
			if payload == null:
				continue
			for metric: RocoEdgeCombatLogDisplayMetric in payload.terms():
				terms.append(metric)
	# The reported amount and the observed gauge are separate evidence. Only
	# the typed DAMAGE/HEAL tones are amounts; NEUTRAL is the HP gauge and must
	# never be counted as healing or damage.
	for metric: RocoEdgeCombatLogDisplayMetric in terms:
		var tone := metric.tone().kind()
		var amount := _signed_int_at_start(metric.text())
		if tone == RocoEdgeCombatLogDisplayTone.DAMAGE:
			damage += absi(amount)
		elif tone == RocoEdgeCombatLogDisplayTone.HEAL:
			heal += absi(amount)
		elif tone == RocoEdgeCombatLogDisplayTone.NEUTRAL and gauge.is_empty():
			gauge = metric.text()
	if terms.is_empty():
		var reported := _reported_hp_delta(raw)
		if reported < 0:
			damage = absi(reported)
		elif reported > 0:
			heal = reported
	if damage > 0:
		card.add_consequence(FullConsequence.new(
			FullConsequence.Kind.DAMAGE, target.name, target.side, "", damage, critical, relation, gauge
		))
	if heal > 0:
		card.add_consequence(FullConsequence.new(
			FullConsequence.Kind.HEAL, target.name, target.side, "", heal
		))


static func _signed_int_at_start(text: String) -> int:
	var value := text.strip_edges()
	if value.is_empty():
		return 0
	var negative := value.begins_with("-")
	var index := 1 if (negative or value.begins_with("+")) else 0
	var digits := ""
	while index < value.length() and value[index].is_valid_int():
		digits += value[index]
		index += 1
	if digits.is_empty():
		return 0
	var number := digits.to_int()
	return -number if negative else number


## Legacy text fallback: only a signed number explicitly followed by HP is a
## reported amount. The gauge text (for example "500 → 350") is not one.
static func _reported_hp_delta(raw: String) -> int:
	for token in raw.split(" "):
		var word := token.strip_edges()
		if not word.ends_with("HP"):
			continue
		var amount := _signed_int_at_start(word)
		if amount != 0:
			return amount
	return 0


static func _damage_relation(raw: String) -> String:
	for label: String in ["双重克制", "强力抵抗", "克制", "抵抗"]:
		if raw.contains(label):
			return label
	return ""


static func _entry_target(entry: RocoEdgeCombatLogDisplayEntry) -> EntryTarget:
	for part in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
			var value := part.pet_payload()
			return EntryTarget.new(value.text(), value.side().kind())
	return EntryTarget.new("", -1)


static func _has_consequence(card: FullActionCard, kind: int, text: String) -> bool:
	for consequence in card.consequences:
		if consequence.kind == kind and consequence.text == text:
			return true
	return false


static func _record_property_change(card: FullActionCard, entry: RocoEdgeCombatLogDisplayEntry) -> void:
	if card == null:
		return
	var target := _entry_target(entry)
	card.note_target(target.name, target.side)
	var raw := entry.text()
	var colon_idx := maxi(raw.rfind("："), raw.rfind(":"))
	var clean := raw.substr(colon_idx + 1).strip_edges() if colon_idx >= 0 else raw.strip_edges()
	clean = clean.trim_prefix("〔属性〕").trim_prefix("[我方]").trim_prefix("[敌方]").strip_edges()
	if not clean.is_empty() and not _has_consequence(card, FullConsequence.Kind.STAT, clean):
		card.add_consequence(FullConsequence.new(FullConsequence.Kind.STAT, target.name, target.side, clean))


static func _record_status(card: FullActionCard, entry: RocoEdgeCombatLogDisplayEntry, event_kind: int) -> void:
	if card == null:
		return
	var target := _entry_target(entry)
	card.note_target(target.name, target.side)
	var raw := entry.text()
	var colon_idx := maxi(raw.rfind("："), raw.rfind(":"))
	var detail := raw.substr(colon_idx + 1).strip_edges() if colon_idx >= 0 else ""
	var text := ""
	if event_kind == RocoEdgeCombatLogDisplayEventKind.IMMUNITY:
		if detail.is_empty():
			detail = "免疫异常"
		text = "免疫: %s" % detail if not detail.begins_with("免疫") else detail
	else:
		if detail.is_empty():
			detail = "异常状态"
		text = "附加状态: %s" % detail if not detail.begins_with("附加状态") else detail
	if not text.is_empty() and not _has_consequence(card, FullConsequence.Kind.STATUS, text):
		card.add_consequence(FullConsequence.new(FullConsequence.Kind.STATUS, target.name, target.side, text))


static func _record_settlement(card: FullActionCard, entry: RocoEdgeCombatLogDisplayEntry) -> void:
	if card == null:
		return
	var target := _entry_target(entry)
	card.note_target(target.name, target.side)
	var raw := entry.text().trim_prefix("〔隐式结算〕").trim_prefix("〔结算〕").strip_edges()
	var colon_idx := maxi(raw.rfind("："), raw.rfind(":"))
	if colon_idx >= 0:
		raw = raw.substr(colon_idx + 1).strip_edges()
	if not raw.is_empty() and not _has_consequence(card, FullConsequence.Kind.SETTLEMENT, raw):
		card.add_consequence(FullConsequence.new(FullConsequence.Kind.SETTLEMENT, target.name, target.side, raw))


static func _death_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette, pet_icons: Dictionary[String, String]) -> String:
	var pet_name := _extract_death_pet_name(entry)
	var side := _entry_side(entry)
	var color := palette.mine if side == RocoEdgeCombatReadSideKind.MY else palette.rival
	var mine := side == RocoEdgeCombatReadSideKind.MY
	var prefix := "[我方]" if mine else "[敌方]"
	var avatar := _avatar_tag(pet_icons, pet_name, side, 18, palette)
	if not pet_name.is_empty():
		var pet_tag := _pet_name_tag(pet_name, palette)
		return "[font_size=%d][color=#%s]%s %s%s 倒下了[/color][/font_size]" % [
			SKILL_FONT_SIZE, color, prefix, avatar, pet_tag
		]
	return "[font_size=%d][color=#%s]%s 倒下了[/color][/font_size]" % [
		SKILL_FONT_SIZE, color, prefix
	]


static func _extract_switch_pets(entry: RocoEdgeCombatLogDisplayEntry) -> Array[String]:
	var text_content := entry.text()
	var from_pet := ""
	var to_pet := ""

	var arrow := ""
	for a: String in ["->", "➔", "→"]:
		if a in text_content:
			arrow = a
			break

	if not arrow.is_empty():
		var parts := text_content.split(arrow)
		if parts.size() >= 2:
			var left := parts[0].strip_edges()
			var right := parts[1].strip_edges()

			var r_open := left.rfind("[")
			var r_close := left.rfind("]")
			if r_open >= 0 and r_close > r_open:
				var candidate := left.substr(r_open + 1, r_close - r_open - 1).strip_edges()
				if candidate != "我方" and candidate != "敌方" and candidate != "对方":
					from_pet = candidate
			if from_pet.is_empty():
				var colon_idx := maxi(left.rfind("："), left.rfind(":"))
				if colon_idx >= 0:
					from_pet = left.substr(colon_idx + 1).strip_edges().trim_prefix("[").trim_suffix("]").strip_edges()
				else:
					var cleaned := left.trim_prefix("[我方]").trim_prefix("[敌方]").trim_prefix("[对方]").strip_edges()
					cleaned = cleaned.trim_prefix("死亡换宠").trim_prefix("换宠").strip_edges().trim_prefix("：").trim_prefix(":").strip_edges()
					from_pet = cleaned.trim_prefix("[").trim_suffix("]").strip_edges()

			var t_open := right.find("[")
			var t_close := right.rfind("]")
			if t_open >= 0 and t_close > t_open:
				to_pet = right.substr(t_open + 1, t_close - t_open - 1).strip_edges()
			else:
				to_pet = right.trim_prefix("[").trim_suffix("]").strip_edges()

	if from_pet.is_empty():
		for part in entry.parts():
			if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
				var t := part.pet_payload().text().strip_edges()
				if not t.is_empty() and t != "我方" and t != "敌方" and t != "对方":
					from_pet = t
					break

	return [from_pet, to_pet]


static func _switch_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette, pet_icons: Dictionary[String, String]) -> String:
	var side := _entry_side(entry)
	var color := palette.mine if side == RocoEdgeCombatReadSideKind.MY else palette.rival
	var text_content := entry.text()
	var mine := side == RocoEdgeCombatReadSideKind.MY
	var prefix := "[我方]" if mine else "[敌方]"
	var is_death_switch := _event_kind(entry) == RocoEdgeCombatLogDisplayEventKind.DEFEATED_SWITCH
	var action_name := "死亡换宠:" if is_death_switch else "换宠:"

	var pets := _extract_switch_pets(entry)
	var from_pet := pets[0]
	var to_pet := pets[1]

	if not from_pet.is_empty() and not to_pet.is_empty():
		var avatar_from := _avatar_tag(pet_icons, from_pet, side, 18, palette)
		var avatar_to := _avatar_tag(pet_icons, to_pet, side, 18, palette)
		var from_tag := _pet_name_tag(from_pet, palette)
		var to_tag := _pet_name_tag(to_pet, palette)
		return "[font_size=%d][color=#%s]%s %s %s%s -> %s%s[/color][/font_size]" % [
			SKILL_FONT_SIZE, color, prefix, action_name, avatar_from, from_tag, avatar_to, to_tag
		]
	elif not to_pet.is_empty():
		var avatar_to := _avatar_tag(pet_icons, to_pet, side, 18, palette)
		var to_tag := _pet_name_tag(to_pet, palette)
		return "[font_size=%d][color=#%s]%s %s -> %s%s[/color][/font_size]" % [
			SKILL_FONT_SIZE, color, prefix, action_name, avatar_to, to_tag
		]
	return "[font_size=%d][color=#%s]%s %s %s[/color][/font_size]" % [
		SKILL_FONT_SIZE, color, prefix, action_name, _escape(text_content)
	]


static func _settlement_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette) -> String:
	return "[font_size=%d][color=#%s]〔隐式结算〕 %s[/color][/font_size]" % [
		SETTLEMENT_FONT_SIZE, palette.settlement, _escape(entry.text())
	]


static func _event_line(entry: RocoEdgeCombatLogDisplayEntry, palette: Palette) -> String:
	var label := ""
	var pet := ""
	var pet_side := -1
	var rest := ""
	for part in entry.parts():
		match part.kind():
			RocoEdgeCombatLogDisplayPart.LABEL:
				if label.is_empty(): label = part.label_payload().text()
			RocoEdgeCombatLogDisplayPart.PET:
				if pet.is_empty():
					pet = part.pet_payload().text()
					pet_side = part.pet_payload().side().kind()
			RocoEdgeCombatLogDisplayPart.TEXT:
				rest += part.text_payload().text()
			RocoEdgeCombatLogDisplayPart.FIELD:
				rest += part.field_payload().text()
	var body := rest.strip_edges()
	var segment := PackedStringArray()
	var pet_color := palette.mine if pet_side == RocoEdgeCombatReadSideKind.MY else palette.rival
	if not pet.is_empty():
		segment.append("%s[color=#%s]%s[/color]" % [_avatar_tag({}, "", -1, 18, palette), pet_color, _pet_name_tag(pet, palette)])
	elif pet_side >= 0:
		segment.append("[color=#%s]%s[/color]" % [
			pet_color, "[我方]" if pet_side == RocoEdgeCombatReadSideKind.MY else "[敌方]"])
	if not label.is_empty():
		segment.append("[color=#%s]〔%s〕[/color]" % [palette.settlement, _escape(label)])
	if not body.is_empty():
		segment.append(_escape(body))
	return "[font_size=%d]%s[/font_size]" % [BODY_FONT_SIZE, " ".join(segment)]


static func _entry_side(entry: RocoEdgeCombatLogDisplayEntry) -> int:
	for part in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.PET:
			return part.pet_payload().side().kind()
		elif part.kind() == RocoEdgeCombatLogDisplayPart.SKILL_USE:
			return part.skill_use_payload().actor().side().kind()
	var src := entry.source().kind()
	if src == RocoEdgeCombatReadLogSource.RIVAL:
		return RocoEdgeCombatReadSideKind.RIVAL
	return RocoEdgeCombatReadSideKind.MY


static func _skill_side(skill: SkillLine) -> int:
	# Callers build a SkillLine only from an entry with a SKILL_USE part.
	for part in skill.entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.SKILL_USE:
			return part.skill_use_payload().actor().side().kind()
	return RocoEdgeCombatReadSideKind.MY


static func _field_mark(entry: RocoEdgeCombatLogDisplayEntry) -> FieldMark:
	for part: RocoEdgeCombatLogDisplayPart in entry.parts():
		if part.kind() != RocoEdgeCombatLogDisplayPart.FIELD:
			continue
		var value := part.field_payload()
		var number := value.asset_id()
		var asset: int = int(number.value()) if number != null else 0
		var field_name: String = value.text()
		var full: String = entry.text()
		var rounds: int = 0
		var p_start: int = full.find("(")
		if p_start >= 0:
			var p_end: int = full.find("回合)", p_start)
			if p_end > p_start:
				var num_str: String = full.substr(p_start + 1, p_end - (p_start + 1)).strip_edges()
				rounds = num_str.to_int()
		return FieldMark.new(field_name, full, asset, rounds)
	return null


static func _weather_status_text(weather: FieldMark, current_round: int, include_icon: bool) -> String:
	if weather == null:
		return "无天气环境"
	var rem: int = 0
	if weather.initial_rounds > 0 and current_round > 0 and weather.cast_round > 0:
		rem = weather.initial_rounds - (current_round - weather.cast_round)
		if rem < 0:
			rem = 0
	elif weather.initial_rounds > 0:
		rem = weather.initial_rounds

	var w_name: String = weather.name
	if weather.asset_id == 21 or "锁" in w_name:
		w_name = "锁天气环境"
		if rem > 0:
			return "%s (%d回合)" % [w_name, rem]
		return w_name

	var icon: String = ""
	if include_icon and weather.asset_id > 0 and ResourceLoader.exists(_icon_path(weather.asset_id)):
		icon = "[img=16x16]%s[/img] " % _icon_path(weather.asset_id)

	if rem > 0:
		return "%s%s (%d回合)" % [icon, w_name, rem]
	return "%s%s" % [icon, w_name]


static func _has_skill_use(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	for part in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.SKILL_USE:
			return true
	return false


static func _has_hp_expression(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	for part in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.HP_EXPRESSION:
			return true
	return false


static func _is_miss(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	for part in entry.parts():
		if part.kind() == RocoEdgeCombatLogDisplayPart.LABEL \
			and part.label_payload().text() == "未命中":
			return true
	return false


## The shared projection's typed class. Localized row text is display data and
## must not be parsed back into a category.
static func _event_kind(entry: RocoEdgeCombatLogDisplayEntry) -> int:
	return entry.event_kind().kind()


static func _is_death_entry(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	return _event_kind(entry) == RocoEdgeCombatLogDisplayEventKind.FAINT


static func _is_switch_entry(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	var kind := _event_kind(entry)
	return kind == RocoEdgeCombatLogDisplayEventKind.SWITCH \
		or kind == RocoEdgeCombatLogDisplayEventKind.DEFEATED_SWITCH


static func _is_deploy_entry(entry: RocoEdgeCombatLogDisplayEntry) -> bool:
	return _event_kind(entry) == RocoEdgeCombatLogDisplayEventKind.DEPLOY


static func _extract_deploy_pet_name(entry: RocoEdgeCombatLogDisplayEntry) -> String:
	var text := entry.text()
	var index := text.find("派出")
	if index >= 0:
		return text.substr(index + 2).strip_edges()
	return ""


static func _escape(value: String) -> String:
	return value.replace("[", "[lb]")
