extends RefCounted
class_name RocoEdgeBagParadiseCultivationRules


## The Paradise cultivation page's vocabulary and arithmetic, without a node or a host.
## The panel owns requests; this file owns the keys the host speaks, the labels the
## window shows, and the adapters into the shared native policy contract.
##
## Stats are listed in the page's own order (精力/攻击/魔攻/防御/魔抗), which is not the
## order the wire carries them in. The host DTO names each field, so the order here only
## decides the five rows' sequence, never a positional index.

const TARGETS := [RocoEdgeParadiseTarget.CLOSE, RocoEdgeParadiseTarget.NEVER_LEAVE,
	RocoEdgeParadiseTarget.INSEPARABLE, RocoEdgeParadiseTarget.SOULMATE, RocoEdgeParadiseTarget.FRIENDLY]
const MODES := [
	RocoEdgeParadiseMode.STOCK_FIRST, RocoEdgeParadiseMode.CROP_FIRST,
	RocoEdgeParadiseMode.RECOMMENDED,
]
const STAT_KEYS := ["hp", "physical_attack", "magic_attack", "physical_defense", "magic_defense"]
const STAT_LABELS := ["精力", "攻击", "魔攻", "防御", "魔抗"]
const SECTION_LABELS := {"food": "饮食", "health": "健康", "activity": "活力"}
const DEFAULT_TARGET := RocoEdgeParadiseTarget.CLOSE
const DEFAULT_MODE := RocoEdgeParadiseMode.STOCK_FIRST


## A completed relationship resolved by the server, kept as the native relationship
## kind rather than a display key. Named kinds carry no wire code; `code` exists only
## because the native payload carries one for Unknown, which never becomes a state here.
class Relationship:
	var kind: int
	var code: int

	func _init(value_kind := RocoEdgeParadiseRelationship.UNKNOWN, wire_code := -1) -> void:
		kind = value_kind
		code = wire_code

class IntimacyState:
	var closeness: int
	## Null is a genuine absence: partial cultivation or an Unknown kind names no
	## completed relationship.
	var relationship: Relationship
	var is_full: bool

	func _init(value := 0, resolved: Relationship = null, full := false) -> void:
		closeness = value
		relationship = resolved
		is_full = full


## The five cultivation stats, named. The page rows are in the same order, but only this
## record knows which slot is which; the panel reads and writes the fields by name.
class StatGoal:
	var hp: int
	var physical_attack: int
	var magic_attack: int
	var physical_defense: int
	var magic_defense: int

	func _init(
		hp_value := 0,
		attack_value := 0,
		magic_attack_value := 0,
		defense_value := 0,
		magic_defense_value := 0
	) -> void:
		hp = hp_value
		physical_attack = attack_value
		magic_attack = magic_attack_value
		physical_defense = defense_value
		magic_defense = magic_defense_value

	## The page's five fields, in row order. A different width is rejected instead of
	## becoming an all-zero goal, so a malformed page can never be submitted as valid.
	static func from_values(values: PackedInt32Array) -> StatGoal:
		if values.size() != STAT_KEYS.size():
			return null
		return StatGoal.new(values[0], values[1], values[2], values[3], values[4])

	func values() -> PackedInt32Array:
		return PackedInt32Array([
			hp, physical_attack, magic_attack, physical_defense, magic_defense,
		])

	func duplicate() -> StatGoal:
		return StatGoal.new(hp, physical_attack, magic_attack, physical_defense, magic_defense)


## `IN_PROGRESS` is the only kind that carries a partial closeness. The five named
## kinds all mean a completed relationship, and anything else is treated as none.
static func intimacy_state(kind: int, value: int) -> IntimacyState:
	if kind == RocoEdgeSpirit.IN_PROGRESS:
		return IntimacyState.new(maxi(value, 0), null, value >= 100)
	var resolved := relationship_from_spirit(kind)
	if resolved == null:
		return IntimacyState.new(0, null, false)
	return IntimacyState.new(100, resolved, true)


## The completed relationship a named spirit intimacy stands for. `IN_PROGRESS` carries
## its closeness separately and `UNKNOWN` names no completed relationship.
static func relationship_from_spirit(kind: int) -> Relationship:
	match kind:
		RocoEdgeSpirit.CLOSE:
			return Relationship.new(RocoEdgeParadiseRelationship.CLOSE)
		RocoEdgeSpirit.NEVER_LEAVE:
			return Relationship.new(RocoEdgeParadiseRelationship.NEVER_LEAVE)
		RocoEdgeSpirit.INSEPARABLE:
			return Relationship.new(RocoEdgeParadiseRelationship.INSEPARABLE)
		RocoEdgeSpirit.SOULMATE:
			return Relationship.new(RocoEdgeParadiseRelationship.SOULMATE)
		RocoEdgeSpirit.FRIENDLY:
			return Relationship.new(RocoEdgeParadiseRelationship.FRIENDLY)
	return null


## Project the page's intimacy state into the shared relationship decision. The
## policy itself and every rejection message live in the native shared contract.
static func relationship_decision(
	intimacy: IntimacyState,
	target: int,
	forget: bool,
	partial: bool,
	target_achieved: bool
) -> RocoEdgeParadiseCultivationDecision:
	var current_kind := RocoEdgeParadiseRelationship.UNKNOWN
	var closeness := 0
	if intimacy != null:
		closeness = intimacy.closeness
		if intimacy.relationship != null:
			current_kind = intimacy.relationship.kind
	return RocoEdgeParadisePolicy.relationship_decision(
		current_kind, closeness, target, forget, partial, target_achieved)


## Build the native goal record the shared validator and host request consume.
static func native_stat_goal(goal: StatGoal) -> RocoEdgeParadiseStatGoal:
	var native := RocoEdgeParadiseStatGoal.new()
	native.hp = goal.hp
	native.physical_attack = goal.physical_attack
	native.magic_attack = goal.magic_attack
	native.physical_defense = goal.physical_defense
	native.magic_defense = goal.magic_defense
	return native


## Validate a page goal through the shared typed policy projection.
static func stat_goal_validation(goal: StatGoal) -> RocoEdgeParadiseStatGoalValidation:
	return native_stat_goal(goal).validation()


## Full cultivation delegates all rounds and replacement to the shared backend.
## Only an explicitly partial cultivation stops after one round.
static func run_mode(partial: bool) -> int:
	return RocoEdgeParadiseRunMode.SINGLE if partial else RocoEdgeParadiseRunMode.UNTIL_TARGET


## The host command spells each run mode as a snake_case key; the page keeps the enum.
static func run_mode_key(value: int) -> String:
	match value:
		RocoEdgeParadiseRunMode.SINGLE: return "single"
		RocoEdgeParadiseRunMode.SINGLE_AFTER_REPLACING: return "single_after_replacing"
		RocoEdgeParadiseRunMode.UNTIL_TARGET: return "until_target"
	push_error("Unknown Paradise run mode: %d" % value)
	return ""

## Partial cultivation only spends what is already owned, whatever the purchase box says.
static func material_supply(partial: bool, allow_purchase: bool) -> String:
	return "purchase_missing" if allow_purchase and not partial else "owned_only"


static func is_target(value: int) -> bool:
	return TARGETS.has(value)


static func is_mode(value: int) -> bool:
	return MODES.has(value)


static func target_label(value: int) -> String:
	match value:
		RocoEdgeParadiseTarget.CLOSE: return "亲密"
		RocoEdgeParadiseTarget.NEVER_LEAVE: return "不弃"
		RocoEdgeParadiseTarget.INSEPARABLE: return "形影"
		RocoEdgeParadiseTarget.SOULMATE: return "灵犀"
		RocoEdgeParadiseTarget.FRIENDLY: return "友好"
	push_error("Unknown Paradise target: %d" % value)
	return ""


static func mode_label(value: int) -> String:
	match value:
		RocoEdgeParadiseMode.STOCK_FIRST: return "存货优先"
		RocoEdgeParadiseMode.CROP_FIRST: return "农作物优先"
		RocoEdgeParadiseMode.RECOMMENDED: return "标准方案"
	push_error("Unknown Paradise mode: %d" % value)
	return ""


## The host command spells each mode as a snake_case key; the page keeps the enum.
static func mode_key(value: int) -> String:
	match value:
		RocoEdgeParadiseMode.STOCK_FIRST: return "stock_first"
		RocoEdgeParadiseMode.CROP_FIRST: return "crop_first"
		RocoEdgeParadiseMode.RECOMMENDED: return "recommended"
	push_error("Unknown Paradise mode: %d" % value)
	return ""


## The display word for a typed relationship. The wire code only distinguishes an
## Unknown relationship; a named relationship has no code of its own.
static func relationship_text(kind: int, code := -1) -> String:
	match kind:
		RocoEdgeParadiseRelationship.CLOSE: return "亲密"
		RocoEdgeParadiseRelationship.NEVER_LEAVE: return "不弃"
		RocoEdgeParadiseRelationship.INSEPARABLE: return "形影"
		RocoEdgeParadiseRelationship.SOULMATE: return "灵犀"
		RocoEdgeParadiseRelationship.FRIENDLY: return "友好"
		RocoEdgeParadiseRelationship.UNKNOWN:
			return "未知关系 #%d" % code if code >= 0 else "未知关系"
	push_error("Unknown Paradise relationship: %d" % kind)
	return ""


## A completed relationship means closeness 100; an Unknown or out-of-range kind
## names no known relationship, so the header keeps its previous value instead of
## inventing one.
static func relationship_intimacy(kind: int) -> IntimacyState:
	match kind:
		RocoEdgeParadiseRelationship.CLOSE:
			return IntimacyState.new(100, Relationship.new(RocoEdgeParadiseRelationship.CLOSE), true)
		RocoEdgeParadiseRelationship.NEVER_LEAVE:
			return IntimacyState.new(100, Relationship.new(RocoEdgeParadiseRelationship.NEVER_LEAVE), true)
		RocoEdgeParadiseRelationship.INSEPARABLE:
			return IntimacyState.new(100, Relationship.new(RocoEdgeParadiseRelationship.INSEPARABLE), true)
		RocoEdgeParadiseRelationship.SOULMATE:
			return IntimacyState.new(100, Relationship.new(RocoEdgeParadiseRelationship.SOULMATE), true)
		RocoEdgeParadiseRelationship.FRIENDLY:
			return IntimacyState.new(100, Relationship.new(RocoEdgeParadiseRelationship.FRIENDLY), true)
	return IntimacyState.new(0, null, false)


static func section_label(key: String) -> String:
	return SECTION_LABELS.get(key, key)


static func interaction_label(kind: int) -> String:
	match kind:
		RocoEdgeParadiseInteraction.REST: return "休息"
		RocoEdgeParadiseInteraction.EXERCISE: return "锻炼"
		RocoEdgeParadiseInteraction.PRAISE: return "称赞"
		RocoEdgeParadiseInteraction.TRAVEL: return "旅行"
	push_error("Unknown Paradise interaction: %d" % kind)
	return ""
