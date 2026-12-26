extends RefCounted

## Shared Flash/H5 combat buff icon mapping and row projection.
## The native read-view records own the values and localized labels; this
## helper only chooses the official icon handle and row ordering.

# H5 CombatImage.buffIdToIconId and SCombatResultState.baseBuffArr.
const BUFF_ICONS := {
	"sleep": preload("res://Assets/Official/CombatIcons/ICON_101.png"),
	"paralysis": preload("res://Assets/Official/CombatIcons/ICON_102.png"),
	"burn": preload("res://Assets/Official/CombatIcons/ICON_103.png"),
	"frozen": preload("res://Assets/Official/CombatIcons/ICON_104.png"),
	"poison": preload("res://Assets/Official/CombatIcons/ICON_105.png"),
	"toxic": preload("res://Assets/Official/CombatIcons/ICON_106.png"),
	"confusion": preload("res://Assets/Official/CombatIcons/ICON_107.png"),
	"fear": preload("res://Assets/Official/CombatIcons/ICON_108.png"),
	"leech_seed": preload("res://Assets/Official/CombatIcons/ICON_109.png"),
	"curse": preload("res://Assets/Official/CombatIcons/ICON_110.png"),
	"bewilder": preload("res://Assets/Official/CombatIcons/ICON_111.png"),
	"nightmare": preload("res://Assets/Official/CombatIcons/ICON_112.png"),
	"bind": preload("res://Assets/Official/CombatIcons/ICON_113.png"),
	"pa": preload("res://Assets/Official/CombatIcons/ICON_199.png"),
	"pd": preload("res://Assets/Official/CombatIcons/ICON_198.png"),
	"ma": preload("res://Assets/Official/CombatIcons/ICON_197.png"),
	"md": preload("res://Assets/Official/CombatIcons/ICON_196.png"),
	"ve": preload("res://Assets/Official/CombatIcons/ICON_195.png"),
	"sp": preload("res://Assets/Official/CombatIcons/ICON_194.png"),
	"dp": preload("res://Assets/Official/CombatIcons/ICON_193.png"),
	"crit": preload("res://Assets/Official/CombatIcons/ICON_192.png"),
	"shield": preload("res://Assets/Official/CombatIcons/ICON_114.png"),
	"recovery_down": preload("res://Assets/Official/CombatIcons/ICON_115.png"),
	"locked": preload("res://Assets/Official/CombatIcons/ICON_116.png"),
	"immunity": preload("res://Assets/Official/CombatIcons/ICON_117.png"),
	"negative_immunity": preload("res://Assets/Official/CombatIcons/ICON_118.png"),
	"pp_cost": preload("res://Assets/Official/CombatIcons/ICON_119.png"),
	"expel_immunity": preload("res://Assets/Official/CombatIcons/ICON_120.png"),
	"recovery_up": preload("res://Assets/Official/CombatIcons/ICON_121.png"),
}


static func abnormal_effects(
	active: RocoEdgeCombatReadView.ActiveSpirit
) -> Array[RocoEdgeCombatReadView.BuffRow]:
	var effects: Array[RocoEdgeCombatReadView.BuffRow] = []
	if active == null:
		return effects
	# The shared read snapshot retains the server's recorded states after defeat so the
	# inspector can show them. The live HUD does not draw status icons on a departed
	# actor; playback's own inventory also suppresses additions applied by a lethal hit.
	if active.current_hp <= 0:
		return effects
	for state: RocoEdgeCombatReadView.AbnormalState in active.abnormal_states:
		var state_name := state.name.strip_edges()
		var icon := abnormal_icon(state.kind)
		if not state_name.is_empty() and not icon.is_empty():
			effects.append(RocoEdgeCombatReadView.BuffRow.new(state_name, icon, state_name))
	return effects


## The native abnormal kind selects the official icon; the icon key is only a
## display handle for the shared texture table.
static func abnormal_icon(kind: RocoEdgeCombatHistoryAbnormalState) -> String:
	if kind == null:
		push_error("Combat abnormal state kind is missing")
		return ""
	match kind.kind():
		RocoEdgeCombatHistoryAbnormalState.SLEEP: return "sleep"
		RocoEdgeCombatHistoryAbnormalState.PARALYSIS: return "paralysis"
		RocoEdgeCombatHistoryAbnormalState.BURN: return "burn"
		RocoEdgeCombatHistoryAbnormalState.FROZEN: return "frozen"
		RocoEdgeCombatHistoryAbnormalState.POISON: return "poison"
		RocoEdgeCombatHistoryAbnormalState.TOXIC: return "toxic"
		RocoEdgeCombatHistoryAbnormalState.CONFUSION: return "confusion"
		RocoEdgeCombatHistoryAbnormalState.FEAR: return "fear"
		RocoEdgeCombatHistoryAbnormalState.LEECH_SEED: return "leech_seed"
		RocoEdgeCombatHistoryAbnormalState.CURSE: return "curse"
		RocoEdgeCombatHistoryAbnormalState.BEWILDER: return "bewilder"
		RocoEdgeCombatHistoryAbnormalState.NIGHTMARE: return "nightmare"
		RocoEdgeCombatHistoryAbnormalState.BIND: return "bind"
	push_error("Unknown combat abnormal state: %d" % kind.kind())
	return ""


static func property_stage_effects(
	active: RocoEdgeCombatReadView.ActiveSpirit,
	show_numeric_badges := false
) -> Array[RocoEdgeCombatReadView.BuffRow]:
	var effects: Array[RocoEdgeCombatReadView.BuffRow] = []
	if active == null or active.spirit == null:
		return effects
	var stages := active.spirit.property_stages
	if stages != null:
		_append_stage_effect(effects, "物攻", "pa", stages.pa, show_numeric_badges)
		_append_stage_effect(effects, "物防", "pd", stages.pd, show_numeric_badges)
		_append_stage_effect(effects, "魔攻", "ma", stages.ma, show_numeric_badges)
		_append_stage_effect(effects, "魔防", "md", stages.md, show_numeric_badges)
		_append_stage_effect(effects, "速度", "ve", stages.ve, show_numeric_badges)
		_append_stage_effect(effects, "命中", "sp", stages.sp, show_numeric_badges)
		_append_stage_effect(effects, "回避", "dp", stages.dp, show_numeric_badges)
		_append_stage_effect(effects, "暴击", "crit", stages.crit, show_numeric_badges)
	return effects


static func _append_stage_effect(
	effects: Array[RocoEdgeCombatReadView.BuffRow],
	label: String,
	icon: String,
	value: int,
	show_numeric_badges: bool
) -> void:
	if value == 0:
		return
	var badge_text := ""
	var badge_tone := RocoEdgeCombatReadView.BuffRow.BadgeTone.NONE
	if show_numeric_badges:
		badge_text = str(abs(value))
		badge_tone = (
			RocoEdgeCombatReadView.BuffRow.BadgeTone.POSITIVE
			if value > 0
			else RocoEdgeCombatReadView.BuffRow.BadgeTone.NEGATIVE
		)
	effects.append(RocoEdgeCombatReadView.BuffRow.new(
		"%s%s%d" % [label, "+" if value > 0 else "", value],
		icon,
		"宠物的%s值%s到%d级" % [label, "强化" if value > 0 else "削弱", value],
		badge_text,
		badge_tone
	))


static func field_effects(
	display: RocoEdgeCombatReadView.SideDisplay,
	guard_rounds_left: int = -1,
	show_guard_countdown: bool = false
) -> Array[RocoEdgeCombatReadView.BuffRow]:
	var result: Array[RocoEdgeCombatReadView.BuffRow] = []
	if display == null:
		return result
	if display.shield_value > 0:
		result.append(RocoEdgeCombatReadView.BuffRow.new(
			"护盾值：%d" % display.shield_value,
			"shield",
			"护盾值：%d" % display.shield_value,
			"",
			RocoEdgeCombatReadView.BuffRow.BadgeTone.NONE,
			display.shield_value
		))
	if display.recovery_effect_percent > 0:
		result.append(RocoEdgeCombatReadView.BuffRow.new(
			"精力回复效果：%d%%" % display.recovery_effect_percent,
			"recovery_up" if display.recovery_effect_percent >= 100 else "recovery_down",
			"精力回复效果：%d%%" % display.recovery_effect_percent
		))
	var locked := display.locked_enhances
	if not locked.is_empty():
		var labels := PackedStringArray()
		var all_locked := locked.size() == RocoEdgeCombatHistoryLockedEnhance.COUNT
		var seen_kinds: Dictionary[int, bool] = {}
		for entry: RocoEdgeCombatReadView.LockedEnhance in locked:
			var entry_name := entry.name.strip_edges()
			if not entry.supported or entry_name.is_empty() or entry_name == RocoEdgeCombatReadView.LockedEnhance.UNSUPPORTED_NAME:
				entry_name = RocoEdgeCombatReadView.LockedEnhance.UNSUPPORTED_NAME
				all_locked = false
			var kind_value := entry.kind.kind() if entry.kind != null else -1
			if not entry.supported or kind_value < 0 or kind_value >= RocoEdgeCombatHistoryLockedEnhance.COUNT or seen_kinds.has(kind_value):
				all_locked = false
			if entry.kind != null:
				seen_kinds[kind_value] = true
			labels.append(entry_name)
		var label := "锁定强化" if all_locked else "锁定强化：" + "、".join(labels)
		result.append(RocoEdgeCombatReadView.BuffRow.new(label, "locked", label))
	for status: RocoEdgeCombatReadView.FieldStatus in display.field_statuses:
		var icon := field_status_icon(status.kind)
		if not icon.is_empty():
			result.append(RocoEdgeCombatReadView.BuffRow.new(status.name, icon, status.name))
	if show_guard_countdown and guard_rounds_left >= 0:
		for row: RocoEdgeCombatReadView.BuffRow in result:
			if row.icon == "immunity":
				if guard_rounds_left == 1:
					row.description = "%s（预计剩余 1 回合，本回合不补防控下回合将失效）" % row.description
				elif guard_rounds_left > 1:
					row.description = "%s（预计剩余 %d 回合）" % [row.description, guard_rounds_left]
				else:
					row.description = "%s（已超过基础估算回合，仍在生效中）" % row.description
	return result


## Shared Flash/H5 side buff row assembly: field protections precede abnormal
## states; property stages remain last. Respects playback aggregate-buff gates.
static func side_rows(
	active: RocoEdgeCombatReadView.ActiveSpirit,
	display: RocoEdgeCombatReadView.SideDisplay,
	hud_slot: RocoEdgeCombatPlaybackHudSlot,
	withdrawn: bool,
	show_buffs: bool = true,
	show_numeric_badges: bool = false,
	guard_rounds_left: int = -1,
	show_guard_countdown: bool = false
) -> Array[RocoEdgeCombatReadView.BuffRow]:
	var rows: Array[RocoEdgeCombatReadView.BuffRow] = []
	var present := not withdrawn
	var inventory: RocoEdgeCombatPlaybackAggregateBuffInventory = null
	if hud_slot != null:
		var bound: RocoEdgeCombatPlaybackHudSlotBoundPayload = hud_slot.bound_payload()
		present = bound != null and bound.buffs().kind() == RocoEdgeCombatPlaybackHudBuffs.VISIBLE
		if bound != null:
			inventory = bound.aggregate_buffs()
	var abnormal_visible := show_buffs and present
	var fields_visible := show_buffs and (inventory == null or inventory.fields())
	var stages_visible := show_buffs and (inventory == null or inventory.property_stages())
	if inventory == null:
		if abnormal_visible:
			rows.append_array(field_effects(display, guard_rounds_left, show_guard_countdown))
			rows.append_array(abnormal_effects(active))
			rows.append_array(property_stage_effects(active, show_numeric_badges))
	else:
		if fields_visible:
			rows.append_array(field_effects(display, guard_rounds_left, show_guard_countdown))
		if abnormal_visible:
			rows.append_array(abnormal_effects(active))
		if stages_visible:
			rows.append_array(property_stage_effects(active, show_numeric_badges))
	return rows


## The native field-status kind selects the official icon; the icon key is only a
## display handle for the shared texture table.
static func field_status_icon(kind: RocoEdgeCombatReadFieldStatusKind) -> String:
	if kind == null:
		push_error("Combat field status kind is missing")
		return ""
	match kind.kind():
		RocoEdgeCombatReadFieldStatusKind.ALL_ABNORMAL_IMMUNITY: return "immunity"
		RocoEdgeCombatReadFieldStatusKind.ABNORMAL_IMMUNITY: return "immunity"
		RocoEdgeCombatReadFieldStatusKind.NEGATIVE_ENHANCE_IMMUNITY: return "negative_immunity"
		RocoEdgeCombatReadFieldStatusKind.PP_DOUBLE_COST: return "pp_cost"
		RocoEdgeCombatReadFieldStatusKind.EXPEL_IMMUNITY: return "expel_immunity"
	push_error("Unknown combat field status: %d" % kind.kind())
	return ""
