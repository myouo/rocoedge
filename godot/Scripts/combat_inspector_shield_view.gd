extends RefCounted
class_name RocoEdgeCombatInspectorShieldView

## Static-node presenter for the active pet's shield badge beside the HP bar.
## Keeps the HP bar full-width (`378px`) when no shield is present, and reserves
## a theme-matched `106px` badge on the right (`288..394`) only when `shield > 0`.

const HP_LEFT := 16.0
const HP_FULL_WIDTH := 378.0
const HP_COMPACT_WIDTH := 266.0

var _hp_bar: ProgressBar = null
var _panel: Panel = null
var _icon: TextureRect = null
var _value_label: Label = null
var _ref_rect := Rect2()
var _ref_font := 28
var _value := 0


func attach(cell: Control) -> void:
	_hp_bar = cell.get_node_or_null("Content/Hp") as ProgressBar
	_panel = cell.get_node_or_null("Content/Shield") as Panel
	if _panel != null:
		_icon = _panel.get_node_or_null("Icon") as TextureRect
		_value_label = _panel.get_node_or_null("Value") as Label
		if _value_label != null:
			_ref_rect = _value_label.get_rect()
			_ref_font = _value_label.get_theme_font_size("font_size")


func shield_control() -> Control:
	return _panel


func value_label() -> Label:
	return _value_label


func ref_rect() -> Rect2:
	return _ref_rect


func ref_font() -> int:
	return _ref_font


func has_shield() -> bool:
	return _value > 0


func hp_ref_rect(full_rect: Rect2) -> Rect2:
	if _value <= 0:
		return full_rect
	return Rect2(full_rect.position, Vector2(HP_COMPACT_WIDTH, full_rect.size.y))


func apply_slot(slot: RocoEdgeCombatInspectorSlot, fainted: bool, theme_owner: Control) -> bool:
	var next_value := 0
	if slot != null and not fainted:
		next_value = maxi(0, int(slot.shield_value()))
	if next_value == _value:
		return false
	_value = next_value
	_sync_nodes(theme_owner)
	return true


func apply_theme(theme_owner: Control) -> void:
	if _icon == null or theme_owner == null:
		return
	_icon.modulate = theme_owner.get_theme_color("font_color", "InspectorShieldValue")


func clear(theme_owner: Control) -> bool:
	var changed := _value != 0
	_value = 0
	_sync_nodes(theme_owner)
	return changed


func tooltip_payload() -> PackedStringArray:
	if _value <= 0:
		return PackedStringArray()
	return PackedStringArray([
		"当前护盾",
		"剩余护盾值：%d\n护盾仅作用于当前场上宠物，换宠或击破后清零。" % _value,
	])


func _sync_nodes(theme_owner: Control) -> void:
	var shown := _value > 0
	if _hp_bar != null:
		_hp_bar.offset_right = HP_LEFT + (HP_COMPACT_WIDTH if shown else HP_FULL_WIDTH)
	if _panel != null:
		_panel.visible = shown
	if _value_label != null:
		_value_label.text = str(_value) if shown else ""
	apply_theme(theme_owner)
