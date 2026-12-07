extends RefCounted
class_name RocoEdgeOfficialBagPagePresenter


## 名册、详情页、页签可见性和已穿戴装备的投影。根脚本仍旧决定「什么时候渲染、
## 选中谁」，这里只把快照写到场景节点上；宿主快照和装备描述通过 `Callable` 注入。
var _view: RocoEdgeOfficialBagSceneBindings
var _catalog: Callable
var _equipment_snapshot: Callable
var _equipment_description: Callable


func _init(
	view: RocoEdgeOfficialBagSceneBindings,
	catalog: Callable,
	equipment_snapshot: Callable,
	equipment_description: Callable
) -> void:
	_view = view
	_catalog = catalog
	_equipment_snapshot = equipment_snapshot
	_equipment_description = equipment_description


func render_roster(bag_snapshot: Array[RocoEdgeSpirit], selected: int) -> void:
	var catalog: RocoEdgeOfficialCatalog = _catalog.call()
	for index in range(RocoEdgeOfficialBagSceneBindings.ROSTER_SLOT_COUNT):
		var slot: RocoEdgeOfficialBagSceneBindings.Slot = _view.roster.slots[index]
		var spirit: RocoEdgeSpirit = bag_snapshot[index] if index < bag_snapshot.size() else null
		RocoEdgeOfficialTextureButton.set_disabled_state(slot.button, spirit == null)
		slot.button.selected = index == selected and spirit != null
		slot.labels.name.text = catalog.pet_name(spirit.id()) if spirit != null else ""
		slot.labels.level.text = "Lv.%d" % spirit.level() if spirit != null else ""
		slot.labels.hp.text = "%d / %d" % [spirit.hp(), spirit.max_hp()] if spirit != null else ""
		slot.hp.value = clampf(float(spirit.hp()) / maxf(1.0, float(spirit.max_hp())), 0, 1) if spirit != null else 0
		if spirit != null:
			slot.icon.load_key(RocoEdgeResourceKey.spirit_icon(spirit.skin_id() if spirit.skin_id() > 0 else spirit.id()))
		else:
			slot.icon.show_local(null)


func render_following(spirit: RocoEdgeSpirit) -> void:
	if _view.roster.following_mark != null:
		_view.roster.following_mark.visible = spirit != null and spirit.following()


func render_actions(selected_spirit: RocoEdgeSpirit, blocking_busy: bool) -> void:
	for action: String in _view.roster.action_buttons:
		if action in ["Details", "Info", "Items", "Equipment", "Appearance", "Close"]:
			continue
		var button: RocoEdgeOfficialTextureButton = _view.roster.action_buttons[action]
		RocoEdgeOfficialTextureButton.set_disabled_state(button, blocking_busy or (selected_spirit == null and action not in ["Storage", "AutoRecover"]) or (action == "SetFirst" and selected_spirit != null and selected_spirit.bag_index() == 1))


func render_details(spirit: RocoEdgeSpirit) -> void:
	var fields := _view.details.fields
	var catalog: RocoEdgeOfficialCatalog = _catalog.call()
	var available := spirit != null
	var definition: RocoEdgeCatalogPet = catalog.pet(spirit.id()) if available else RocoEdgeCatalogPet.empty()
	var pet_details := definition.details
	fields.name.text = catalog.pet_name(spirit.id()) if available else ""
	fields.id.text = str(spirit.id()) if available else ""
	fields.sex.text = RocoEdgeOfficialBagRules.sex_label(int(spirit.sex())) if available else ""
	fields.birthday.text = RocoEdgeOfficialBagRules.caught_date(spirit.caught_time()) if available else ""
	fields.group.text = pet_details.group
	fields.evolution.text = pet_details.evolution
	fields.height.text = pet_details.height
	fields.weight.text = pet_details.weight
	fields.hobby.text = pet_details.hobby
	if available:
		var base := pet_details.base_stats
		var z_stats := spirit.z_stats()
		fields.base_hp.text = str(int(base.hp)) if base.present else str(spirit.base_hp())
		fields.base_attack.text = str(int(base.attack)) if base.present else str(z_stats.attack())
		fields.base_defense.text = str(int(base.defense)) if base.present else str(z_stats.defense())
		fields.base_magic_attack.text = str(int(base.magic_attack)) if base.present else str(z_stats.magic_attack())
		fields.base_magic_defense.text = str(int(base.magic_defense)) if base.present else str(z_stats.magic_defense())
		fields.base_speed.text = str(int(base.speed)) if base.present else str(z_stats.speed())
	else:
		for field: Label in [fields.base_hp, fields.base_attack, fields.base_defense, fields.base_magic_attack, fields.base_magic_defense, fields.base_speed]:
			field.text = ""
	if fields.description != null:
		fields.description.text = pet_details.description


func render_tab(tab: RocoEdgeOfficialBagRules.Tab) -> void:
	var artwork_name := RocoEdgeOfficialBagRules.tab_artwork_name(tab)
	if _view.roster.tab_background != null and _view.roster.tab_frames.has(artwork_name):
		_view.roster.tab_background.texture = _view.roster.tab_frames[artwork_name]
	for entry: RocoEdgeOfficialBagSceneBindings.TabDecoration in _view.roster.tab_decorations:
		entry.node.visible = entry.tab == artwork_name
	var details_visible := tab == RocoEdgeOfficialBagRules.Tab.DETAILS
	for field: Control in _view.details.fields.authored:
		if field != _view.details.fields.name:
			field.visible = details_visible
	_view.panels.attributes.set_table_visible(tab == RocoEdgeOfficialBagRules.Tab.INFO)
	_view.panels.skill_cards.visible = tab == RocoEdgeOfficialBagRules.Tab.INFO
	_view.panels.compact_stats.visible = tab != RocoEdgeOfficialBagRules.Tab.INFO
	_view.panels.skin_panel.visible = tab == RocoEdgeOfficialBagRules.Tab.APPEARANCE if _view.panels.skin_panel != null else false
	for path: String in _view.inventory.nodes:
		var node := _view.inventory.nodes[path] as Control
		if str(path).begins_with("quantity/") or str(path).begins_with("equipmentMenu/"):
			continue
		node.visible = (str(path).begins_with("itemShellUI/") and tab == RocoEdgeOfficialBagRules.Tab.ITEMS) or (str(path).begins_with("currentEquipUI/") and tab == RocoEdgeOfficialBagRules.Tab.EQUIPMENT)
	for cell: RocoEdgeOfficialBagSceneBindings.WornCell in _view.inventory.worn_cells:
		cell.button.visible = true
	# These authored hit controls sit above the equipment art, so they must
	# follow the tab even while the hidden inventory skips data rebinding.
	for cell: RocoEdgeOfficialBagSceneBindings.Cell in _view.inventory.equipment_cells:
		if cell.hit != null:
			cell.hit.visible = tab == RocoEdgeOfficialBagRules.Tab.EQUIPMENT
	# The quick-equip action and its parameter row are authored over the equipment
	# grid without archive paths, so they are not in the projected nodes above and
	# follow the tab here. The action stays bound to the page; the bag closes the
	# expanded row because only it knows whether the mode is active.
	var quick_equip := _view.inventory.quick_equip
	quick_equip.toggle.visible = tab == RocoEdgeOfficialBagRules.Tab.EQUIPMENT
	if tab != RocoEdgeOfficialBagRules.Tab.EQUIPMENT:
		quick_equip.bar.visible = false


func render_worn_equipment(spirit: RocoEdgeSpirit) -> void:
	var catalog: RocoEdgeOfficialCatalog = _catalog.call()
	for cell: RocoEdgeOfficialBagSceneBindings.WornCell in _view.inventory.worn_cells:
		var worn: RocoEdgePetEquipment
		if spirit != null:
			for equipment: RocoEdgePetEquipment in _equipment_snapshot.call():
				if equipment.slot() == int(cell.slot) and RocoEdgeOfficialBagRules.equipment_owned_by(equipment, spirit):
					worn = equipment
					break
		RocoEdgeOfficialTextureButton.set_disabled_state(cell.button, worn == null)
		cell.equipment = worn
		if worn != null:
			cell.icon.load_key(RocoEdgeResourceKey.equipment_image(worn.slot(), worn.definition_id()))
			var definition := catalog.equipment(worn.slot(), worn.definition_id())
			var name := (
				definition.name if definition.found
				else "装备 #%d（官方资料未就绪）" % worn.definition_id()
			)
			_view.details.equipment_tooltip.set_item(cell.button, name, str(_equipment_description.call(worn)))
		else:
			cell.icon.show_local(null)
			_view.details.equipment_tooltip.set_item(cell.button, "", "")
