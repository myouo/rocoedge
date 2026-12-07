extends TextureRect
class_name RocoEdgeCombatMarkIcon

## Only the composition a slot actually displays is instantiated. The authored
## slot used to carry every mark's artwork at once (six prefabs per icon, which
## multiplied across both inspectors' rosters); the mapping is the scene paths
## the old children used.
const COMPOSITION_SCENES: Dictionary[String, String] = {
	"hefu.spirit": "res://Scenes/CombatMarks/HefuSpirit.tscn",
	"fire_king.ruin": "res://Scenes/CombatMarks/FireKingRuin.tscn",
	"fire_king.power": "res://Scenes/CombatMarks/FireKingPower.tscn",
	"x-fate.calculation": "res://Scenes/CombatMarks/XFateCalculation.tscn",
	"yuxie-empress.firepower": "res://Scenes/CombatMarks/YuxieEmpressFirepower.tscn",
	"yuxie-empress.attributes": "res://Scenes/CombatMarks/YuxieEmpressAttributes.tscn",
}

var mark: RocoEdgeCombatReadMark
## The mark whose composition is mounted, so a repaint of the same mark reuses
## it and a different mark replaces it.
var _composition_mark := ""


func composition() -> RocoEdgeCombatMarkComposition:
	var slot := _composition_slot()
	if slot == null or not slot.is_mounted():
		return null
	return slot.view() as RocoEdgeCombatMarkComposition


func _composition_slot() -> RocoEdgeViewSlot:
	return get_node_or_null("CompositionSlot") as RocoEdgeViewSlot


func _ensure_composition(mark_id: String, path: String) -> RocoEdgeCombatMarkComposition:
	var slot := _composition_slot()
	if slot == null:
		push_error("Combat mark icon is missing its composition slot")
		return null
	if _composition_mark != mark_id or not slot.is_mounted():
		slot.unmount()
		slot.scene_path = path
		slot.ensure_mounted()
		_composition_mark = mark_id
	return slot.view() as RocoEdgeCombatMarkComposition


func _release_composition() -> void:
	var slot := _composition_slot()
	if slot != null and slot.is_mounted():
		slot.unmount()
	_composition_mark = ""


func clear_value() -> void:
	mark = null
	texture = null
	tooltip_text = ""
	var current := composition()
	if current != null:
		current.clear_value()
	for child: Node in get_children():
		if child is Label:
			var amount := child as Label
			amount.text = ""
			amount.hide()
	hide()


func show_placeholder(mark_id: String, value: int) -> bool:
	clear_value()
	_release_composition()
	var placeholder := RocoEdgeCombatMarkPlaceholder.texture(mark_id)
	if placeholder == null:
		push_error("Missing combat mark placeholder: %s" % mark_id)
		return false
	var amount := get_node_or_null("Amount") as Label
	if amount == null:
		push_error("Combat mark icon is missing its Amount label")
		return false
	texture = placeholder
	var icon_pixels := maxf(custom_minimum_size.x, custom_minimum_size.y)
	if icon_pixels <= 0.0:
		icon_pixels = 24.0
	amount.text = RocoEdgeCombatMarkPlaceholder.amount_text(mark_id, value)
	amount.add_theme_font_size_override("font_size", int(clampf(icon_pixels * 0.46, 10.0, 32.0)))
	amount.add_theme_constant_override("outline_size", int(clampf(icon_pixels * 0.08, 2.0, 6.0)))
	amount.show()
	tooltip_text = "%s · %s" % [RocoEdgeCombatMarkPlaceholder.label(mark_id), amount.text]
	show()
	return true


func show_value(mark_id: String, value: int) -> bool:
	clear_value()
	var path := str(COMPOSITION_SCENES.get(mark_id, ""))
	if path.is_empty():
		_release_composition()
		texture = RocoEdgeCombatMarkArt.texture(mark_id, value)
		if texture == null:
			return false
		show()
		return true
	var composed := _ensure_composition(mark_id, path)
	if composed == null:
		return false
	texture = RocoEdgeCombatMarkArt.composed_base(mark_id)
	if texture == null or not composed.show_value(value):
		clear_value()
		return false
	show()
	return true
