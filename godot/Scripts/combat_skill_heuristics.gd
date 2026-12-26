extends RefCounted
class_name RocoEdgeCombatSkillHeuristics

## Live clause-level skill analyzer & guard-round countdown tracker.
## Reads live official skill descriptions at runtime (no Rust recompilation
## required when new pets or skills are released).

const ABNORMAL_KEYWORDS: Dictionary[String, String] = {
	"剧毒": "toxic",
	"中毒": "poison",
	"沉睡": "sleep",
	"睡眠": "sleep",
	"麻醉": "paralysis",
	"麻痹": "paralysis",
	"烧伤": "burn",
	"冰冻": "frozen",
	"混乱": "confusion",
	"恐惧": "fear",
	"寄生": "leech_seed",
	"诅咒": "curse",
	"迷惑": "bewilder",
	"噩梦": "nightmare",
	"束缚": "bind",
}

const IMMUNITY_PHRASES: PackedStringArray = [
	"免疫异常",
	"免疫所有异常",
	"免疫负面",
	"异常状态免疫",
	"异常免疫",
	"防控",
	"抵抗异常",
	"不受异常",
]

const NON_HOSTILE_TRIGGERS: PackedStringArray = [
	"解除",
	"清除",
	"净化",
	"免疫",
	"抵抗",
	"不受",
	"自身",
	"己方",
	"处于",
	"携带",
	"若对方",
	"若对手",
	"若敌方",
	"若目标",
	"对手处于",
	"敌方处于",
]

const HOSTILE_OVERRIDE_PHRASES: PackedStringArray = [
	"令对手",
	"使对手",
	"令敌方",
	"使敌方",
	"使对方",
	"令对方",
	"对敌方施加",
	"施加",
	"附带",
]

const CN_DIGITS: Dictionary[String, int] = {
	"一": 1,
	"二": 2,
	"两": 2,
	"三": 3,
	"四": 4,
	"五": 5,
	"六": 6,
	"七": 7,
	"八": 8,
	"九": 9,
}


class SkillControlSummary:
	var has_immunity: bool
	var abnormals: PackedStringArray
	var guard_rounds: int
	var any_rounds: int

	func _init(
		p_has_immunity: bool,
		p_abnormals: PackedStringArray,
		p_guard_rounds: int,
		p_any_rounds: int
	) -> void:
		has_immunity = p_has_immunity
		abnormals = p_abnormals
		guard_rounds = p_guard_rounds
		any_rounds = p_any_rounds


static func classify_skill(description: String, description2: String = "") -> SkillControlSummary:
	var combined := description.strip_edges()
	var extra := description2.strip_edges()
	if not extra.is_empty() and extra != combined:
		combined = "%s。%s" % [combined, extra] if not combined.is_empty() else extra
	if combined.is_empty():
		return SkillControlSummary.new(false, PackedStringArray(), 0, 0)

	var has_immunity := false
	var guard_rounds := 0
	var any_rounds := 0
	var abnormals := PackedStringArray()
	var seen_abnormals: Dictionary[String, bool] = {}

	var clauses := _split_clauses(combined)
	for clause: String in clauses:
		var rounds := _extract_round_count(clause)
		if rounds > 0 and any_rounds == 0:
			any_rounds = rounds
		var is_immunity_clause := _contains_any(clause, IMMUNITY_PHRASES)
		if is_immunity_clause:
			has_immunity = true
			if rounds > 0 and guard_rounds == 0:
				guard_rounds = rounds
			continue
		var has_non_hostile := _contains_any(clause, NON_HOSTILE_TRIGGERS)
		var has_hostile_override := _contains_any(clause, HOSTILE_OVERRIDE_PHRASES)
		if has_non_hostile and not has_hostile_override:
			continue
		for keyword: String in ABNORMAL_KEYWORDS.keys():
			var icon_key: String = ABNORMAL_KEYWORDS[keyword]
			if clause.find(keyword) != -1 and not seen_abnormals.has(icon_key):
				seen_abnormals[icon_key] = true
				abnormals.append(icon_key)

	if has_immunity and guard_rounds == 0:
		guard_rounds = any_rounds

	return SkillControlSummary.new(has_immunity, abnormals, guard_rounds, any_rounds)


static func estimate_pet_guard_rounds(active: RocoEdgeCombatReadView.ActiveSpirit) -> int:
	if active == null or active.spirit == null:
		return 0
	var best_immunity_rounds := 0
	var best_immunity_speed := -999
	var best_fallback_rounds := 0
	var best_fallback_speed := -999
	for skill: RocoEdgeCombatReadView.Skill in active.spirit.skills:
		var summary := classify_skill(skill.description, skill.description2)
		if summary.has_immunity and summary.guard_rounds > 0:
			if skill.speed > best_immunity_speed:
				best_immunity_speed = skill.speed
				best_immunity_rounds = summary.guard_rounds
		elif summary.any_rounds > 0:
			if skill.speed > best_fallback_speed:
				best_fallback_speed = skill.speed
				best_fallback_rounds = summary.any_rounds
	if best_immunity_rounds > 0:
		return best_immunity_rounds
	return best_fallback_rounds


static func _split_clauses(text: String) -> PackedStringArray:
	var normalized := text
	for sep: String in ["。", "；", "，", ";", ",", "\n", "！", "!", "．"]:
		normalized = normalized.replace(sep, "|")
	var raw := normalized.split("|", false)
	var out := PackedStringArray()
	for part: String in raw:
		var trimmed := part.strip_edges()
		if not trimmed.is_empty():
			out.append(trimmed)
	return out


static func _contains_any(text: String, phrases: PackedStringArray) -> bool:
	for phrase: String in phrases:
		if text.find(phrase) != -1:
			return true
	return false


static func _extract_round_count(clause: String) -> int:
	var idx := clause.find("回合")
	while idx > 0:
		var ch := clause.substr(idx - 1, 1)
		if ch >= "1" and ch <= "9":
			return int(ch)
		if CN_DIGITS.has(ch):
			return int(CN_DIGITS[ch])
		idx = clause.find("回合", idx + 2)
	return 0


class GuardSideTracker:
	var _had_immunity := false
	var _remaining := -1
	var _last_round := 0
	var _active_spirit_id := 0

	func reset() -> void:
		_had_immunity = false
		_remaining = -1
		_last_round = 0
		_active_spirit_id = 0

	func remaining_rounds() -> int:
		return _remaining

	func observe(
		round_number: int,
		active: RocoEdgeCombatReadView.ActiveSpirit,
		display: RocoEdgeCombatReadView.SideDisplay
	) -> int:
		var has_immunity := _display_has_all_abnormal_immunity(display)
		var spirit_id := active.spirit.spirit_id if active != null and active.spirit != null else 0
		if not has_immunity:
			_had_immunity = false
			_remaining = -1
			_last_round = round_number
			_active_spirit_id = spirit_id
			return -1

		if not _had_immunity or (spirit_id != 0 and spirit_id != _active_spirit_id):
			_had_immunity = true
			_active_spirit_id = spirit_id
			_last_round = round_number
			var estimated := RocoEdgeCombatSkillHeuristics.estimate_pet_guard_rounds(active)
			_remaining = estimated if estimated > 0 else 0
			return _remaining

		if round_number > _last_round and _last_round > 0:
			var delta := round_number - _last_round
			_last_round = round_number
			if _remaining > 0:
				_remaining = maxi(0, _remaining - delta)
		elif round_number < _last_round:
			# Replay seek backwards: re-estimate cleanly instead of keeping stale future count.
			_last_round = round_number
			var estimated := RocoEdgeCombatSkillHeuristics.estimate_pet_guard_rounds(active)
			_remaining = estimated if estimated > 0 else 0
		return _remaining

	static func _display_has_all_abnormal_immunity(
		display: RocoEdgeCombatReadView.SideDisplay
	) -> bool:
		if display == null:
			return false
		for status: RocoEdgeCombatReadView.FieldStatus in display.field_statuses:
			if status.kind != null and status.kind.kind() == RocoEdgeCombatReadFieldStatusKind.ALL_ABNORMAL_IMMUNITY:
				return true
		return false
