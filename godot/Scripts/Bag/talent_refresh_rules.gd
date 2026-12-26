extends RefCounted
class_name RocoEdgeBagTalentRefreshRules


## The talent-refresh page's form records and thin wrappers over the shared
## rules. Item presets, defaults, limits, weight steps, stop margin and the
## expected-value thresholds are owned by the native/shared layer; this file
## only keeps the page's stat labels, UI stop-rule modes and editable rows.

const STAT_LABELS_UI := ["精力", "攻击", "防御", "魔攻", "魔抗", "速度"]

## The page's two stop rules.
enum Algorithm { RANGE, EXPECTED_VALUE }


class TalentRange:
	var current: int
	var minimum: int
	var maximum: int

	func _init(value: int, low: int, high: int) -> void:
		current = value
		minimum = low
		maximum = high


class TalentPreference:
	var direction: int
	var weight: int

	func _init(preferred_direction: int, preferred_weight: int) -> void:
		direction = preferred_direction
		weight = preferred_weight


static func item_presets() -> Array[RocoEdgeTalentRefreshPreset]:
	var presets: Array[RocoEdgeTalentRefreshPreset] = []
	for preset: RocoEdgeTalentRefreshPreset in RocoEdgeTalentRefreshRules.presets():
		presets.append(preset)
	return presets


## Returns null for an unknown item kind; callers must not guess a preset.
static func item_preset(key: int) -> RocoEdgeTalentRefreshPreset:
	for preset: RocoEdgeTalentRefreshPreset in item_presets():
		if int(preset.kind) == key:
			return preset
	return null


static func default_max_attempts() -> int:
	return RocoEdgeTalentRefreshRules.default_max_attempts()


static func max_attempts_limit() -> int:
	return RocoEdgeTalentRefreshRules.max_attempts_limit()


static func default_stop_margin() -> int:
	return RocoEdgeTalentRefreshRules.default_stop_margin()


static func stop_margin_cap() -> int:
	return RocoEdgeTalentRefreshRules.stop_margin_cap()


static func attempts_valid(value: int) -> bool:
	return RocoEdgeTalentRefreshRules.attempts_valid(value)


static func default_attempts_for_stock(stock: int) -> RocoEdgeTalentRefreshIntResult:
	return RocoEdgeTalentRefreshRules.default_attempts_for_stock(stock)


static func weight_steps() -> PackedInt32Array:
	return RocoEdgeTalentRefreshRules.weight_steps()


static func current_talents(pet: RocoEdgeSpirit) -> PackedInt32Array:
	if pet == null:
		return PackedInt32Array()
	return page_talents(pet.talents())


## The page's display order. The host record keeps the shared names; only this
## table decides where each row sits on the RocoAI panel.
static func page_talents(talents: RocoEdgeSpiritTalents) -> PackedInt32Array:
	return PackedInt32Array([
		talents.hp(),
		talents.attack(),
		talents.defense(),
		talents.magic_attack(),
		talents.magic_defense(),
		talents.speed(),
	])


## Start the range rows at the item's whole window, with the pet's real talents kept
## as `current`. The RocoAI page would clamp those current values into the window;
## keeping the real value is deliberate so a pet below an item's floor is not
## reported complete.
static func ranges_for(preset: RocoEdgeTalentRefreshPreset,
		current: PackedInt32Array) -> Array[TalentRange]:
	var ranges: Array[TalentRange] = []
	for index in range(6):
		var value := current[index] if index < current.size() else int(preset.minimum)
		ranges.append(TalentRange.new(value, int(preset.minimum), int(preset.maximum)))
	return ranges


static func default_preferences() -> Array[TalentPreference]:
	var preferences: Array[TalentPreference] = []
	var direction: int = RocoEdgeTalentRefreshRules.default_preference_direction()
	var weight: int = RocoEdgeTalentRefreshRules.default_preference_weight()
	for _index in range(6):
		preferences.append(TalentPreference.new(direction, weight))
	return preferences


## The columns the shared domain arithmetic consumes. The caller's rows are
## passed unchanged; a missing or extra row is rejected by the native rule.
static func _preference_directions(preferences: Array[TalentPreference]) -> PackedInt32Array:
	var directions := PackedInt32Array()
	for preference: TalentPreference in preferences:
		directions.append(preference.direction)
	return directions


static func _preference_weights(preferences: Array[TalentPreference]) -> PackedInt32Array:
	var weights := PackedInt32Array()
	for preference: TalentPreference in preferences:
		weights.append(preference.weight)
	return weights


static func utility(
	values: PackedInt32Array,
	preferences: Array[TalentPreference],
	minimum: int,
	maximum: int
) -> RocoEdgeTalentRefreshIntResult:
	return RocoEdgeTalentRefreshMath.new().utility(
		values,
		_preference_directions(preferences),
		_preference_weights(preferences),
		minimum,
		maximum
	)


## The stop margin the page calls `effectiveStopMargin`: the signed preference
## weights' average scales the raw margin, and the result is truncated to an int.
static func effective_margin(
	margin: int,
	preferences: Array[TalentPreference]
) -> RocoEdgeTalentRefreshIntResult:
	return RocoEdgeTalentRefreshMath.new().effective_margin(
		margin,
		_preference_directions(preferences),
		_preference_weights(preferences)
	)


## The expected utility a run with `max_attempts` refreshes must reach, by backward
## induction over the six independent talent distributions. `thresholds[remaining]`
## is the answer for a run with `remaining` refreshes left; thresholds[0] is 0.
static func expected_thresholds(
	max_attempts: int,
	minimum: int,
	maximum: int,
	preferences: Array[TalentPreference]
) -> RocoEdgeTalentRefreshThresholdResult:
	return RocoEdgeTalentRefreshMath.new().expected_thresholds(
		max_attempts,
		minimum,
		maximum,
		_preference_directions(preferences),
		_preference_weights(preferences)
	)


static func next_weight(weight: int) -> RocoEdgeTalentRefreshIntResult:
	return RocoEdgeTalentRefreshRules.next_weight(weight)
