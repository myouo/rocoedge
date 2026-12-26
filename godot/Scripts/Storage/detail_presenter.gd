extends RefCounted
class_name RocoEdgeOfficialStorageDetailPresenter


## Renders the selected storage row's identity card. The presenter owns the detail view
## record and the talent tooltip; it reads catalog data and the host's detail/equipment
## snapshots through callables, so the root keeps the only host seam.
# The archive's frame order: in-progress first, then the five relationships. An
# Unknown relationship keeps the in-progress frame but names no bonus.
const INTIMACY_FRAMES := {
	RocoEdgeSpirit.IN_PROGRESS: 0, RocoEdgeSpirit.FRIENDLY: 1, RocoEdgeSpirit.CLOSE: 2,
	RocoEdgeSpirit.INSEPARABLE: 3, RocoEdgeSpirit.SOULMATE: 4, RocoEdgeSpirit.NEVER_LEAVE: 5,
}
var _view: RocoEdgeOfficialStorageSceneBindings.Detail
var _catalog: Callable
var _detail_for: Callable
var _equipment_snapshot: Callable


func _init(
	view: RocoEdgeOfficialStorageSceneBindings.Detail,
	catalog: Callable,
	detail_for: Callable,
	equipment_snapshot: Callable
) -> void:
	_view = view
	_catalog = catalog
	_detail_for = detail_for
	_equipment_snapshot = equipment_snapshot


func render_identity(spirit: RocoEdgeOfficialStorageRoster.Row) -> void:
	if spirit == null:
		clear()
		return
	var catalog: RocoEdgeOfficialCatalog = _catalog.call()
	var sex := int(spirit.sex)
	var sex_art := 1 if sex == RocoEdgeSpiritSex.MALE else 2 if sex == RocoEdgeSpiritSex.FEMALE else 0
	if sex_art == 0:
		push_error("Unknown spirit sex %d" % sex)
	show_state(_view.sex_artwork, sex_art)
	_view.sex_artwork.visible = sex_art > 0
	var definition := catalog.pet(spirit.identity.id)
	var elements: Array[int] = definition.elements
	for index in range(_view.properties.size()):
		var badge := _view.properties[index]
		var element := elements[index] if index < elements.size() else 0
		badge.node.visible = element > 0 and show_state(badge.node, element - 1)
	show_state(_view.evolution_artwork, 1 if definition.details.evolution.is_empty() else 0)
	var detail: RocoEdgeSpirit = _detail_for.call(spirit)
	if detail != null:
		show_state(_view.nature_artwork, detail.temper())
		var kind := int(detail.intimacy_kind())
		var closeness := int(detail.intimacy_value())
		_view.nature_artwork.tooltip_text = "性格：%s" % catalog.temperament(detail.temper())
		show_state(_view.intimacy_artwork, intimacy_frame(kind))
		_view.intimacy_value.text = str(closeness) if kind == RocoEdgeSpirit.IN_PROGRESS else ""
		_view.intimacy_artwork.tooltip_text = intimacy_tooltip(
			str(detail.intimacy_bonus_text()), kind, closeness)
	elif spirit is RocoEdgeOfficialStorageRoster.CloudSpiritRow:
		var cloud := spirit as RocoEdgeOfficialStorageRoster.CloudSpiritRow
		var temperament := cloud.temperament
		show_state(_view.nature_artwork, temperament)
		_view.nature_artwork.tooltip_text = "性格：%s" % catalog.temperament(temperament)
		show_state(_view.intimacy_artwork, 0)
		_view.intimacy_value.text = ""
	else:
		show_state(_view.nature_artwork, -1)
		_view.nature_artwork.tooltip_text = ""
		show_state(_view.intimacy_artwork, 0)
		_view.intimacy_value.text = ""
	render_equipment(spirit)
	if spirit is RocoEdgeOfficialStorageRoster.SpiritRow:
		_render_talent(spirit as RocoEdgeOfficialStorageRoster.SpiritRow, catalog)
	else:
		_clear_talent()
	if _view.talent_tooltip.visible: position_tooltip.call_deferred()


func _render_talent(spirit: RocoEdgeOfficialStorageRoster.SpiritRow, catalog: RocoEdgeOfficialCatalog) -> void:
	var talent_type := spirit.talent_type
	var talent_level := spirit.talent_level
	# H5 SpiritInformationBar.setTalent hides this slot for both "no bloodline" (0)
	# and the cancelled-bloodline sentinel (200); talentDes has no 200 entry, so it
	# is not a talent to name or draw.
	var has_bloodline := talent_type > 0 and talent_type != 200
	var awakened := has_bloodline and talent_level > 0
	_view.talent_artwork.visible = has_bloodline
	# H5 SpiritInformationBar.setTalent: dormant bloodlines use icon 201.
	# Only a negative talent level is grayscale; the image remains fully opaque.
	(_view.talent_artwork.material as ShaderMaterial).set_shader_parameter("desaturated", talent_level < 0)
	if has_bloodline:
		var icon_id := talent_type if talent_level > 0 else 201
		_view.talent_artwork.load_key(RocoEdgeResourceKey.bloodline_image(icon_id, true))
	else:
		_view.talent_artwork.show_local(null)
		_view.talent_tooltip.visible = false
	_view.talent_name.visible = awakened
	_view.talent_description.visible = awakened
	_view.talent_name.text = ""
	_view.talent_text.text = ""
	if awakened:
		var trait_definition: RocoEdgeCatalogTrait = catalog.bloodline(talent_type)
		var trait_name := trait_definition.name if not trait_definition.name.is_empty() else "血脉 %d" % talent_type
		_view.talent_name.text = "血脉天赋：%s" % trait_name
		_view.talent_text.text = trait_definition.description
	_view.talent_state.text = activation_text(talent_type, talent_level)
	_view.talent_description.scroll_vertical = 0
	_view.talent_artwork.tooltip_text = ""


## A cloud row has no bloodline fields at all; clearing them is the truthful projection,
## not a zero-valued normal row.
func _clear_talent() -> void:
	_view.talent_artwork.show_local(null)
	_view.talent_artwork.visible = false
	_view.talent_tooltip.visible = false
	_view.talent_name.visible = false
	_view.talent_description.visible = false
	_view.talent_name.text = ""
	_view.talent_text.text = ""
	_view.talent_state.text = ""
	_view.talent_artwork.tooltip_text = ""


func render_equipment(spirit: RocoEdgeOfficialStorageRoster.Row) -> void:
	var icons := _view.equipment_artwork
	for index in range(icons.size()):
		var equipped: RocoEdgePetEquipment = null
		if spirit != null:
			var snapshot: Array[RocoEdgePetEquipment] = _equipment_snapshot.call()
			for candidate: RocoEdgePetEquipment in snapshot:
				var owner: RocoEdgeSpiritIdentity = candidate.owner()
				if candidate.slot() == index and owner != null and owner.spirit_id() == spirit.identity.id and owner.caught_time() == spirit.identity.caught_time:
					equipped = candidate
					break
		if equipped != null:
			icons[index].load_key(RocoEdgeResourceKey.equipment_image(equipped.slot(), equipped.definition_id()))
			icons[index].tooltip_text = "装备 #%d" % equipped.definition_id()
		else:
			icons[index].show_local(null)
			icons[index].tooltip_text = ""


func clear() -> void:
	for badge in _view.properties: badge.node.visible = false
	for icon in _view.equipment_artwork: icon.show_local(null)
	_view.sex_artwork.visible = false
	show_state(_view.nature_artwork, -1)
	show_state(_view.intimacy_artwork, -1)
	show_state(_view.evolution_artwork, -1)
	_view.intimacy_value.text = ""
	_view.talent_artwork.show_local(null)
	_view.talent_artwork.visible = false
	_view.talent_artwork.modulate = Color.WHITE
	_view.talent_artwork.tooltip_text = ""
	_view.talent_text.text = ""
	_view.talent_tooltip.visible = false


func show_tooltip() -> void:
	_view.talent_exit.stop()
	_view.talent_tooltip.visible = _view.talent_artwork.visible
	if _view.talent_tooltip.visible: position_tooltip()


func hide_tooltip_outside() -> void:
	if Rect2(Vector2.ZERO, _view.talent_hit.size).has_point(_view.talent_hit.get_local_mouse_position()): return
	if Rect2(Vector2.ZERO, _view.talent_tooltip.size).has_point(_view.talent_tooltip.get_local_mouse_position()): return
	_view.talent_tooltip.hide()


func position_tooltip() -> void:
	if not _view.talent_tooltip.visible: return
	# Native font layout determines wrapping; the state owns its own reserved row.
	var description_height := clampf(_view.talent_text.get_minimum_size().y, 20, 590)
	_view.talent_description.custom_minimum_size.y = description_height
	var content := _view.talent_tooltip.get_node("Content") as VBoxContainer
	var height := content.get_combined_minimum_size().y + 20
	_view.talent_tooltip.size = Vector2(254, height)
	_view.talent_tooltip.position = Vector2(_view.talent_artwork.get_parent().position.x - 256, clampf(_view.talent_artwork.get_parent().position.y, 16, 900 - height - 16))


static func activation_text(talent_type: int, talent_level: int) -> String:
	if talent_type <= 0 or talent_type == 200:
		return ""
	return "已觉醒" if talent_level > 0 else "尚未觉醒"


## The archive frame a kind shows; a relationship the archive does not paint keeps the
## in-progress frame.
static func intimacy_frame(kind: int) -> int:
	return INTIMACY_FRAMES.get(kind, INTIMACY_FRAMES[RocoEdgeSpirit.IN_PROGRESS])


## A partial intimacy states its closeness; a completed relationship names its bonus and
## an Unknown one names nothing.
static func intimacy_tooltip(bonus_text: String, kind: int, value: int) -> String:
	if not bonus_text.is_empty():
		return bonus_text
	if kind == RocoEdgeSpirit.IN_PROGRESS:
		return "亲密度 %s" % str(value)
	return ""


static func show_state(slot: Control, index: int) -> bool:
	return RocoEdgeOfficialStorageSceneBindings.Detail.show_state(slot, index)
