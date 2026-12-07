extends RefCounted
class_name RocoEdgeBagTalentRefreshRules


## The talent-refresh page's arithmetic, without a node or a host. The assistant panel
## owns the batch; this file owns the item presets, the UI/host stat order, the range
## check and the expected-value threshold table the RocoAI page computes.

const STAT_LABELS_UI := ["精力", "攻击", "防御", "魔攻", "魔抗", "速度"]
const WEIGHT_STEPS := [8, 6, 4, 2, 1, 0]
const DEFAULT_MAX_ATTEMPTS := 99
const MAX_ATTEMPTS_LIMIT := 999
const DEFAULT_STOP_MARGIN := 8

## The two refresh items the page offers. The key is the page's own identity; the
## item id is the host boundary value.
enum ItemKey { GUOER, HAPPY }
## The page's two stop rules.
enum Algorithm { RANGE, EXPECTED_VALUE }


class ItemPreset:
	var key: int
	var label: String
	var item_id: int
	var minimum: int
	var maximum: int

	func _init(
		preset_key: int,
		preset_label: String,
		preset_item_id: int,
		preset_minimum: int,
		preset_maximum: int
	) -> void:
		key = preset_key
		label = preset_label
		item_id = preset_item_id
		minimum = preset_minimum
		maximum = preset_maximum


class TalentRange:
	var current: int
	var minimum: int
	var maximum: int

	func _init(value := 0, low := 0, high := 31) -> void:
		current = value
		minimum = low
		maximum = high


class TalentPreference:
	var direction: int
	var weight: int

	func _init(preferred_direction := 1, preferred_weight := 2) -> void:
		direction = -1 if preferred_direction < 0 else 1
		weight = preferred_weight


static func item_presets() -> Array[ItemPreset]:
	return [
		ItemPreset.new(ItemKey.GUOER, "果儿糖", 17367045, 0, 31),
		ItemPreset.new(ItemKey.HAPPY, "开心豆", 17367044, 10, 31),
	]


## Returns null for a key outside [`ItemKey`]; callers must not guess a preset.
static func item_preset(key: int) -> ItemPreset:
	for preset in item_presets():
		if preset.key == key:
			return preset
	return null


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
static func ranges_for(preset: ItemPreset, current: PackedInt32Array) -> Array[TalentRange]:
	var ranges: Array[TalentRange] = []
	for index in range(6):
		var value := current[index] if index < current.size() else preset.minimum
		ranges.append(TalentRange.new(value, preset.minimum, preset.maximum))
	return ranges


static func default_preferences() -> Array[TalentPreference]:
	var preferences: Array[TalentPreference] = []
	for _index in range(6):
		preferences.append(TalentPreference.new(1, 2))
	return preferences


static func in_range(values: PackedInt32Array, ranges: Array[TalentRange]) -> bool:
	if values.size() < ranges.size() or ranges.is_empty():
		return false
	for index in range(ranges.size()):
		if values[index] < ranges[index].minimum or values[index] > ranges[index].maximum:
			return false
	return true


## The columns the shared domain arithmetic consumes. A missing preference keeps the
## page's default direction and weight; the native rule still rejects unknown weights.
static func _preference_directions(preferences: Array[TalentPreference]) -> PackedInt32Array:
	var directions := PackedInt32Array()
	for index in range(6):
		var preference := preferences[index] if index < preferences.size() else TalentPreference.new()
		directions.append(preference.direction)
	return directions


static func _preference_weights(preferences: Array[TalentPreference]) -> PackedInt32Array:
	var weights := PackedInt32Array()
	for index in range(6):
		var preference := preferences[index] if index < preferences.size() else TalentPreference.new()
		weights.append(preference.weight)
	return weights


static func utility(
	values: PackedInt32Array,
	preferences: Array[TalentPreference],
	minimum: int,
	maximum: int
) -> int:
	return RocoEdgeTalentRefreshMath.new().utility(
		values,
		_preference_directions(preferences),
		_preference_weights(preferences),
		minimum,
		maximum
	)


## The stop margin the page calls `effectiveStopMargin`: the signed preference
## weights' average scales the raw margin, and the result is truncated to an int.
static func effective_margin(margin: int, preferences: Array[TalentPreference]) -> int:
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
) -> PackedInt64Array:
	max_attempts = clampi(max_attempts, 1, MAX_ATTEMPTS_LIMIT)
	if maximum < minimum:
		maximum = minimum
	return RocoEdgeTalentRefreshMath.new().expected_thresholds(
		max_attempts,
		minimum,
		maximum,
		_preference_directions(preferences),
		_preference_weights(preferences)
	)


static func next_weight(weight: int) -> int:
	var index := WEIGHT_STEPS.find(weight)
	return WEIGHT_STEPS[(index + 1) % WEIGHT_STEPS.size()] if index >= 0 else 2
