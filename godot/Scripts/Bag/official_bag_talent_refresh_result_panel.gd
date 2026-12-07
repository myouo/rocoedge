extends Control
class_name RocoEdgeOfficialTalentRefreshResultPanel

## Runtime projection of the H5 SpiritBag_1600/RefreshTalentResultPanelUI prefab.
## Scenes/BagTalentRefreshResultPanel.tscn owns the artwork, the captions and both
## frames of every change arrow; this script only supplies the live values and
## decides which arrow of each pair is showing.

signal closed

const STAT_KEYS := ["pa", "pd", "ma", "md", "sp", "hp"]
# The archive names each stat's change arrow after its H5 node; the scene authors
# the frame it rests on under that name and the decrease frame beside it.
const ARROW_NODES := {
	"pa": "patChangeArrow", "pd": "pdtChangeArrow", "ma": "matChangeArrow",
	"md": "mdtChangeArrow", "sp": "sptChangeArrow", "hp": "hptChangeArrow",
}
const BUTTON_NODES := {"Confirm": "okButton", "Close": "closeBtn", "Help": "qBtn"}

var _labels: Dictionary[String, Label] = {}
var _panel_buttons: Dictionary[String, RocoEdgeOfficialTextureButton] = {}


func _ready() -> void:
	for binding: String in BUTTON_NODES:
		var button := get_node_or_null(BUTTON_NODES[binding]) as RocoEdgeOfficialTextureButton
		if button == null:
			continue
		_panel_buttons[binding] = button
		if binding == "Help":
			button.pressed.connect(_on_help_pressed)
		else:
			button.pressed.connect(_close)
	for child: Node in get_children():
		# The scene names every label after the binding the archive assigned it.
		if child is Label:
			_labels[str(child.name)] = child


func show_result(result: RocoEdgeTalentRefresh) -> void:
	if result == null:
		return
	_show_stats(result.new_stats(), result.old_talents(), result.new_talents())


## Applies one refresh's named values in the panel's display order. The host
## records keep the shared attribute names; this table is the only place that
## decides where each one sits on the authored panel.
func _show_stats(
	new_stats: RocoEdgeSpiritStats,
	old_talents: RocoEdgeSpiritTalents,
	new_talents: RocoEdgeSpiritTalents
) -> void:
	var stat_values := _stat_values(new_stats)
	var old_values := _talent_values(old_talents)
	var new_values := _talent_values(new_talents)
	for index in range(STAT_KEYS.size()):
		var binding: String = str(STAT_KEYS[index]).capitalize()
		_set_label(binding, str(stat_values[index]))
		_set_label(binding + "Old", str(old_values[index]))
		var delta := new_values[index] - old_values[index]
		_set_label(binding + "Change", str(delta))
		_set_label(binding + "New", str(new_values[index]))
		_set_arrow(STAT_KEYS[index], delta)

	visible = true


static func _stat_values(stats: RocoEdgeSpiritStats) -> PackedInt32Array:
	return PackedInt32Array([
		stats.attack(),
		stats.defense(),
		stats.magic_attack(),
		stats.magic_defense(),
		stats.speed(),
		stats.hp(),
	])


static func _talent_values(talents: RocoEdgeSpiritTalents) -> PackedInt32Array:
	return PackedInt32Array([
		talents.attack(),
		talents.defense(),
		talents.magic_attack(),
		talents.magic_defense(),
		talents.speed(),
		talents.hp(),
	])


func _set_label(binding: String, value: String) -> void:
	var label: Label = _labels.get(binding)
	if label != null:
		label.text = value


func _set_arrow(stat_key: String, delta: int) -> void:
	var name: String = ARROW_NODES.get(stat_key, "")
	if name.is_empty():
		return
	var up := get_node_or_null(name) as TextureRect
	var down := get_node_or_null(name + "Down") as TextureRect
	if up != null:
		up.visible = delta >= 0
	if down != null:
		down.visible = delta < 0


func _on_help_pressed() -> void:
	# qBtn is an authored H5 affordance. It intentionally consumes the click
	# here so it cannot fall through to the bag underneath the modal.
	if _panel_buttons.has("Help"):
		_panel_buttons["Help"].grab_focus()


func _close() -> void:
	visible = false
	closed.emit()
