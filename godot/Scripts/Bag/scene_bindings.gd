extends RefCounted
class_name RocoEdgeOfficialBagSceneBindings


## 背包窗口的场景投影：下面按面板把 `OfficialBagCanvas` 里已有的节点聚成记录，
## 根脚本只持有这一份引用。这里不创建、不挂载、不重排节点；`prepare_*` 只做
## 生成器已经声明过的基础配置（纹理、拉伸、层级），信号仍由根脚本连接。
const ROSTER_SLOT_COUNT := 6
const TAB_FRAME_PREFIX := "tab_frame_"


## The three lines the archive prints on a roster slot. Their authored `binding` metadata names
## them; a caller writes the line it means instead of a string key that can miss.
class SlotLabels:
	var name: Label
	var level: Label
	var hp: Label


class Slot:
	var button: RocoEdgeOfficialTextureButton
	var hp: TextureProgressBar
	var labels: SlotLabels
	var icon: RocoEdgeOfficialRemoteImage
	var index: int

	func _init(
		slot_button: RocoEdgeOfficialTextureButton,
		slot_hp: TextureProgressBar,
		slot_labels: SlotLabels,
		slot_icon: RocoEdgeOfficialRemoteImage,
		slot_index: int
	) -> void:
		button = slot_button
		hp = slot_hp
		labels = slot_labels
		icon = slot_icon
		index = slot_index


class TabDecoration:
	var node: Control
	var tab: String

	func _init(source: Control, tab_name: String) -> void:
		node = source
		tab = tab_name


class Cell:
	var path: String
	var button: RocoEdgeOfficialTextureButton
	var icon: RocoEdgeOfficialRemoteImage
	var count: Label
	var owner_frame: Panel
	var owner_icon: RocoEdgeOfficialRemoteImage
	## The transparent hit layer the equipment grid draws over this cell, when it has one.
	var hit: Button

	func _init(
		source_path: String,
		cell_button: RocoEdgeOfficialTextureButton,
		cell_icon: RocoEdgeOfficialRemoteImage,
		cell_count: Label,
		cell_owner_frame: Panel,
		cell_owner_icon: RocoEdgeOfficialRemoteImage
	) -> void:
		path = source_path
		button = cell_button
		icon = cell_icon
		count = cell_count
		owner_frame = cell_owner_frame
		owner_icon = cell_owner_icon

	static func from_button(source_path: String, source_button: RocoEdgeOfficialTextureButton) -> Cell:
		var content := source_button.content
		return Cell.new(
			source_path,
			source_button,
			content.get_node("Icon") as RocoEdgeOfficialRemoteImage,
			content.get_node("Count") as Label,
			content.get_node("EquipmentOwnerFrame") as Panel,
			content.get_node("EquipmentOwnerFrame/EquipmentOwnerIcon") as RocoEdgeOfficialRemoteImage
		)


class WornCell:
	var button: RocoEdgeOfficialTextureButton
	var icon: RocoEdgeOfficialRemoteImage
	var slot: int
	var equipment: RocoEdgePetEquipment

	func _init(
		cell_button: RocoEdgeOfficialTextureButton,
		cell_icon: RocoEdgeOfficialRemoteImage,
		slot_index: int
	) -> void:
		button = cell_button
		icon = cell_icon
		slot = slot_index

	static func from_button(source_button: RocoEdgeOfficialTextureButton, slot_index: int) -> WornCell:
		return WornCell.new(
			source_button,
			source_button.content.get_node("WornEquipmentIcon") as RocoEdgeOfficialRemoteImage,
			slot_index
		)


class DragPreview:
	var root: Control
	var icon: RocoEdgeOfficialRemoteImage
	var name: Label
	var level: Label

	func _init(
		source_root: Control,
		source_icon: RocoEdgeOfficialRemoteImage,
		source_name: Label,
		source_level: Label
	) -> void:
		root = source_root
		icon = source_icon
		name = source_name
		level = source_level

	static func from_root(source_root: Control) -> DragPreview:
		return DragPreview.new(
			source_root,
			source_root.get_node("PetIcon") as RocoEdgeOfficialRemoteImage,
			source_root.get_node("PetName") as Label,
			source_root.get_node("PetLevel") as Label
		)


class Roster:
	var container: Control
	var slots: Array[Slot] = []
	var following_mark: Control
	var tab_decorations: Array[TabDecoration] = []
	var tab_frames: Dictionary[String, Texture2D] = {}
	var tab_background: TextureRect
	var action_buttons: Dictionary[String, RocoEdgeOfficialTextureButton] = {}
	var drag_preview: DragPreview

	## 名册按钮、右侧动作按钮、跟随标记和页签装饰都带 `source_index`/`binding`，
	## 按归档顺序收集；这里的配置与原来的 `_build_sprite`/`_build_slot` 逐项一致。
	func prepare_authored(artwork: Control, details_layer: Control) -> void:
		slots.clear()
		action_buttons.clear()
		tab_decorations.clear()
		tab_frames.clear()
		following_mark = null
		tab_background = null
		for node in RocoEdgeOfficialBagSceneBindings.authored_nodes(artwork, "source_index"):
			prepare_sprite(node as Control)
		for node in RocoEdgeOfficialBagSceneBindings.authored_nodes(details_layer, "binding"):
			node.z_index = 20
		for node in RocoEdgeOfficialBagSceneBindings.authored_nodes(container, "selected_frame"):
			var button := node as RocoEdgeOfficialTextureButton
			_prepare_slot(button, int(node.get_meta("source_index", slots.size())))
		_collect_tab_frames()

	func prepare_sprite(node: Control) -> void:
		var binding := str(node.get_meta("binding", ""))
		if not binding.is_empty():
			var button := node as RocoEdgeOfficialTextureButton
			button.ignore_texture_size = true
			button.stretch_mode = TextureButton.STRETCH_SCALE
			button.set_meta("bag_action", binding)
			action_buttons[binding] = button
		else:
			var image := node as TextureRect
			image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			image.stretch_mode = TextureRect.STRETCH_SCALE
			image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if binding != "AutoRecover" and (node is TextureButton or node.name in ["mcTitle", "img_titleBG"]):
			node.z_index = 20
		if bool(node.get_meta("following_mark", false)):
			following_mark = node
			following_mark.z_index = 30
			following_mark.visible = false
		if node.name == "bgMC" and node is TextureRect:
			tab_background = node
		if node.has_meta("tab"):
			tab_decorations.append(TabDecoration.new(node, str(node.get_meta("tab"))))

	func _prepare_slot(button: RocoEdgeOfficialTextureButton, index: int) -> void:
		button.selected_texture = button.get_meta("selected_frame", null) as Texture2D
		button.ignore_texture_size = true
		button.stretch_mode = TextureButton.STRETCH_SCALE
		button.z_index = 20
		button.dim_when_disabled = false
		# 装饰、血条和文字已经在按钮 content 的本地坐标里，这里不再重算归档偏移。
		var content := button.content
		var labels := SlotLabels.new()
		for child in content.get_children():
			match str(child.get_meta("binding", "")):
				"Name": labels.name = child as Label
				"Level": labels.level = child as Label
				"Hp": labels.hp = child as Label
		var icon := content.get_node("PetIcon") as RocoEdgeOfficialRemoteImage
		slots.append(Slot.new(
			button,
			content.get_node("Slot%dHpBar" % index) as TextureProgressBar,
			labels,
			icon,
			index
		))

	func _collect_tab_frames() -> void:
		# bgMC carries one tab_frame_<tab> entry per archived tab frame.
		tab_frames.clear()
		if tab_background == null:
			return
		for key in tab_background.get_meta_list():
			var name_text := str(key)
			if name_text.begins_with(RocoEdgeOfficialBagSceneBindings.TAB_FRAME_PREFIX):
				tab_frames[name_text.trim_prefix(RocoEdgeOfficialBagSceneBindings.TAB_FRAME_PREFIX)] = tab_background.get_meta(key)


## The identity card's value fields, one named field apiece. `authored` also carries their
## captions, which the tab switch hides and shows with them; a reply only writes the named ones.
class DetailFields:
	var name: Label
	var id: Label
	var sex: Label
	var birthday: Label
	var group: Label
	var evolution: Label
	var height: Label
	var weight: Label
	var hobby: Label
	var base_hp: Label
	var base_attack: Label
	var base_defense: Label
	var base_magic_attack: Label
	var base_magic_defense: Label
	var base_speed: Label
	var description: RichTextLabel
	var authored: Array[Control] = []


class Details:
	var layer: Control
	var item_hover: RocoEdgeOfficialItemTooltip
	var equipment_tooltip: RocoEdgeOfficialItemTooltip
	var status: Label
	var fields := DetailFields.new()

	func prepare_authored() -> void:
		var fields := self.fields
		fields.authored.clear()
		for node in RocoEdgeOfficialBagSceneBindings.authored_nodes(layer, "binding"):
			node.z_index = 20
			var control := node as Control
			fields.authored.append(control)
			match str(node.get_meta("binding", "")):
				"Name": fields.name = control as Label
				"Id": fields.id = control as Label
				"Sex": fields.sex = control as Label
				"Birthday": fields.birthday = control as Label
				"Group": fields.group = control as Label
				"Evolution": fields.evolution = control as Label
				"Height": fields.height = control as Label
				"Weight": fields.weight = control as Label
				"Hobby": fields.hobby = control as Label
				"BaseHp": fields.base_hp = control as Label
				"BaseAttack": fields.base_attack = control as Label
				"BaseDefense": fields.base_defense = control as Label
				"BaseMagicAttack": fields.base_magic_attack = control as Label
				"BaseMagicDefense": fields.base_magic_defense = control as Label
				"BaseSpeed": fields.base_speed = control as Label
				"Description": fields.description = control as RichTextLabel


class Panels:
	var attributes: RocoEdgeBagAttributesPanel
	var compact_stats: RocoEdgeBagCompactStatsPanel
	var skill_cards: RocoEdgeBagSkillCards
	var bloodline: RocoEdgeBagBloodlinePanel
	var training_slot: RocoEdgeViewSlot
	var training: RocoEdgeBagTrainingPanel = null
	var talent_assistant_slot: RocoEdgeViewSlot
	var talent_assistant: RocoEdgeBagTalentRefreshAssistantPanel = null
	var paradise_slot: RocoEdgeViewSlot
	var paradise: RocoEdgeBagParadiseCultivationPanel = null
	var intimacy_allocation_slot: RocoEdgeViewSlot
	var intimacy_allocation: RocoEdgeBagIntimacyAllocationPanel = null
	var skill_stone_slot: RocoEdgeViewSlot
	var skill_stone: RocoEdgeBagSkillStonePanel = null
	var skill_chooser: RocoEdgeBagSkillChooser
	var skin_panel: RocoEdgeBagAppearancePanel
	var preview: RocoEdgeOfficialPetPreview
	var equipment_storage_slot: RocoEdgeViewSlot
	var equipment_storage: RocoEdgeBagEquipmentStoragePanel = null
	var talent_refresh: RocoEdgeOfficialTalentRefreshResultPanel
	var auto_recovery: RocoEdgeOfficialTextureButton
	var auto_recovery_tip: RocoEdgeOfficialItemTooltip
	var guardian_slot: RocoEdgeViewSlot
	var guardian: RocoEdgeOfficialGuardianPet = null
	var fix_temper_slot: RocoEdgeViewSlot
	var fix_temper: RocoEdgeOfficialFixTemper = null
	var rebirth_layout: AnimationPlayer


## One action row of the equipment menu: the hit layer that takes the press and the archive
## path the scene keys its artwork by. Three of them, each under its own name.
class EquipmentMenuAction:
	var path: String
	var hit: Button


class EquipmentMenuHits:
	var equip: EquipmentMenuAction
	var sell: EquipmentMenuAction
	var to_bag: EquipmentMenuAction

	func all() -> Array[EquipmentMenuAction]:
		return [equip, sell, to_bag]


class EquipmentFilters:
	var slots: Array[RocoEdgeOfficialTextureButton]
	var only_free: RocoEdgeOfficialTextureButton
	var quality: RocoEdgeOfficialTextureButton

	func _init(slot_buttons: Array[RocoEdgeOfficialTextureButton], free_button: RocoEdgeOfficialTextureButton, quality_button: RocoEdgeOfficialTextureButton) -> void:
		slots = slot_buttons
		only_free = free_button
		quality = quality_button

	static func bind(root: Control) -> EquipmentFilters:
		var slots: Array[RocoEdgeOfficialTextureButton] = []
		for index in range(4):
			slots.append(root.get_node("selectBtn%d" % index) as RocoEdgeOfficialTextureButton)
		return EquipmentFilters.new(slots, root.get_node("chooseBtn") as RocoEdgeOfficialTextureButton, root.get_node("selectBtn4") as RocoEdgeOfficialTextureButton)


## 快速装备：动作键、展开的参数行与三个下拉列表。都不在归档里，没有 source_path，
## 只能按名字绑定。
class QuickEquipControls:
	var toggle: RocoEdgeOfficialTextureButton
	var bar: Control
	var attack: RocoEdgeOfficialTextureButton
	var defense: RocoEdgeOfficialTextureButton
	var effect: RocoEdgeOfficialTextureButton
	var apply: RocoEdgeOfficialTextureButton
	var attack_menu: Control
	var defense_menu: Control
	var effect_menu: Control
	var attack_options: Array[TextureButton]
	var defense_options: Array[TextureButton]
	var effect_options: Array[TextureButton]

	func _init(
		toggle_button: RocoEdgeOfficialTextureButton,
		bar_control: Control,
		attack_button: RocoEdgeOfficialTextureButton,
		defense_button: RocoEdgeOfficialTextureButton,
		effect_button: RocoEdgeOfficialTextureButton,
		apply_button: RocoEdgeOfficialTextureButton,
		attack_list: Control,
		defense_list: Control,
		effect_list: Control
	) -> void:
		toggle = toggle_button
		bar = bar_control
		attack = attack_button
		defense = defense_button
		effect = effect_button
		apply = apply_button
		attack_menu = attack_list
		defense_menu = defense_list
		effect_menu = effect_list
		attack_options = _options(attack_list, "QuickEquipAttackOption", 2)
		defense_options = _options(defense_list, "QuickEquipDefenseOption", 2)
		effect_options = _options(effect_list, "QuickEquipEffectOption", 5)

	static func _options(menu: Control, prefix: String, count: int) -> Array[TextureButton]:
		var options: Array[TextureButton] = []
		for row in range(count):
			options.append(menu.get_node("%s%d" % [prefix, row]) as TextureButton)
		return options

	static func bind(root: Control) -> QuickEquipControls:
		var bar := root.get_node("EquipmentQuickEquipBar") as Control
		return QuickEquipControls.new(
			root.get_node("EquipmentQuickEquip") as RocoEdgeOfficialTextureButton,
			bar,
			bar.get_node("QuickEquipAttack") as RocoEdgeOfficialTextureButton,
			bar.get_node("QuickEquipDefense") as RocoEdgeOfficialTextureButton,
			bar.get_node("QuickEquipEffect") as RocoEdgeOfficialTextureButton,
			bar.get_node("QuickEquipApply") as RocoEdgeOfficialTextureButton,
			root.get_node("QuickEquipAttackMenu") as Control,
			root.get_node("QuickEquipDefenseMenu") as Control,
			root.get_node("QuickEquipEffectMenu") as Control
		)


class Inventory:
	var container: Control
	var menu: Control
	var nodes: Dictionary[String, Node] = {}
	var item_cells: Array[Cell] = []
	var equipment_cells: Array[Cell] = []
	var worn_cells: Array[WornCell] = []
	var equipment_menu := EquipmentMenuHits.new()
	var equipment_filters: EquipmentFilters
	var quick_equip: QuickEquipControls

	## 归档节点的路径是生成器写在 `metadata/source_path` 上的；格子额外层重复格子的
	## 路径，所以同一路径首次出现的节点就是条目本身。顺序与原来的 `_index_inventory_nodes`
	## 相同（背包 → 物品弹窗 → 装备菜单）。
	func prepare_authored(dialog: Control) -> void:
		nodes.clear()
		for root: Control in [container, dialog, menu]:
			for node: Node in root.find_children("*", "", true, false):
				var path := str(node.get_meta("source_path", ""))
				if not path.is_empty() and not nodes.has(path):
					nodes[path] = node
		equipment_filters = EquipmentFilters.bind(container)
		quick_equip = QuickEquipControls.bind(container)
		item_cells = _cell_group("ItemCell")
		equipment_cells = _cell_group("EquipCell")
		worn_cells.clear()
		for slot in range(3):
			var button := container.get_node_or_null("WornEquipment%d" % slot) as RocoEdgeOfficialTextureButton
			if button != null:
				worn_cells.append(WornCell.from_button(button, slot))
		for index in range(equipment_cells.size()):
			equipment_cells[index].hit = container.get_node_or_null("EquipmentCellHit%d" % index) as Button
		equipment_menu.equip = _menu_action(0, "equipmentMenu/state/equipBtn/img_bg0")
		equipment_menu.sell = _menu_action(1, "equipmentMenu/state/sellBtn/img_bg2")
		equipment_menu.to_bag = _menu_action(2, "equipmentMenu/state/puttobagBtn/img_bg3")

	func _menu_action(row: int, path: String) -> EquipmentMenuAction:
		var action := EquipmentMenuAction.new()
		action.path = path
		action.hit = menu.get_node_or_null("EquipmentMenuHit%d" % row) as Button
		return action

	func _cell_group(prefix: String) -> Array[Cell]:
		"""The authored ItemCellN / EquipCellN buttons, in slot order, with their extra layers."""
		var authored: Dictionary[int, RocoEdgeOfficialTextureButton] = {}
		for child in container.get_children():
			var name_text := str(child.name)
			if not name_text.begins_with(prefix) or not child is RocoEdgeOfficialTextureButton:
				continue
			var slot := name_text.trim_prefix(prefix)
			if slot.is_valid_int():
				authored[int(slot)] = child as RocoEdgeOfficialTextureButton
		var cells: Array[Cell] = []
		for slot in range(authored.size()):
			if not authored.has(slot):
				break
			var button: RocoEdgeOfficialTextureButton = authored[slot]
			cells.append(Cell.from_button(str(button.get_meta("source_path", "")), button))
		return cells

	static func is_cell_path(path: String) -> bool:
		"""Whether an archive path names one of the two grid cells' own img_bg buttons."""
		return path.contains("/cellBg/cell") and path.ends_with("/img_bg")

	func node(path: String) -> Node:
		return nodes.get(path)

	func set_text(path: String, value: String) -> void:
		var label: Node = nodes.get(path)
		if label is Label:
			(label as Label).text = value
		elif label is RichTextLabel:
			(label as RichTextLabel).text = value


class Dialogs:
	var inventory_dialog: Control
	var single_item_dialog: Control
	var single_item_icon: RocoEdgeOfficialRemoteImage
	var quantity_input: LineEdit
	var quantity_slider: HSlider
	var forget_item_confirmation: RocoEdgeOfficialCommonAlert
	var recovery_confirmation: RocoEdgeOfficialCommonAlert
	var dialog_icon: RocoEdgeOfficialRemoteImage
	var equipment_overlay: Control
	var equipment_menu: Control
	var quality_menu: Control
	var equipment_sale_confirmation: Control
	var equipment_sale_text: Label
	var equipment_sale_confirm: RocoEdgeOfficialTextureButton
	var equipment_sale_cancel: RocoEdgeOfficialTextureButton
	var equipment_sale_safe_code: LineEdit
	var equipment_sale_safe_code_label: Label


var canvas: Control
var artwork: Control
var details_layer: Control
var roster: Roster
var details: Details
var panels: Panels
var inventory: Inventory
var dialogs: Dialogs


static func bind(canvas_control: Control, rebirth_layout: AnimationPlayer) -> RocoEdgeOfficialBagSceneBindings:
	var view := RocoEdgeOfficialBagSceneBindings.new()
	view.canvas = canvas_control
	view.artwork = canvas_control.get_node("Artwork")
	view.details_layer = canvas_control.get_node("Details")
	view.roster = _bind_roster(canvas_control)
	view.details = _bind_details(canvas_control)
	view.panels = _bind_panels(canvas_control, rebirth_layout)
	view.inventory = _bind_inventory(canvas_control)
	view.dialogs = _bind_dialogs(canvas_control)
	return view


static func _bind_roster(canvas_control: Control) -> Roster:
	var record := Roster.new()
	record.container = canvas_control.get_node("PetRoster")
	var drag_node := canvas_control.get_node_or_null("PetDragPreview") as Control
	if drag_node != null:
		record.drag_preview = DragPreview.from_root(drag_node)
	return record


static func _bind_details(canvas_control: Control) -> Details:
	var record := Details.new()
	record.layer = canvas_control.get_node("Details")
	record.item_hover = canvas_control.get_node("ItemTooltip") as RocoEdgeOfficialItemTooltip
	record.equipment_tooltip = canvas_control.get_node("EquipmentTooltip") as RocoEdgeOfficialItemTooltip
	record.status = canvas_control.get_node("BagStatus") as Label
	return record


static func _bind_panels(canvas_control: Control, rebirth_layout: AnimationPlayer) -> Panels:
	var record := Panels.new()
	record.attributes = canvas_control.get_node("BagAttributesPanel") as RocoEdgeBagAttributesPanel
	record.compact_stats = canvas_control.get_node("BagCompactStatsPanel") as RocoEdgeBagCompactStatsPanel
	record.skill_cards = canvas_control.get_node("BagSkillCards") as RocoEdgeBagSkillCards
	record.bloodline = canvas_control.get_node("BagBloodlinePanel") as RocoEdgeBagBloodlinePanel
	record.training_slot = canvas_control.get_node("BagTrainingPanel") as RocoEdgeViewSlot
	record.talent_assistant_slot = canvas_control.get_node("TalentRefreshAssistantPanel") as RocoEdgeViewSlot
	record.intimacy_allocation_slot = canvas_control.get_node("BagIntimacyAllocationPanel") as RocoEdgeViewSlot
	record.paradise_slot = canvas_control.get_node("BagParadiseCultivationPanel") as RocoEdgeViewSlot
	record.skill_stone_slot = canvas_control.get_node("SkillStonePanel") as RocoEdgeViewSlot
	record.skill_chooser = canvas_control.get_node("BagSkillChooser") as RocoEdgeBagSkillChooser
	record.skin_panel = canvas_control.get_node("BagAppearancePanel") as RocoEdgeBagAppearancePanel
	record.preview = canvas_control.get_node("OwnedPetPreview") as RocoEdgeOfficialPetPreview
	record.equipment_storage_slot = canvas_control.get_node("EquipmentStoragePanel") as RocoEdgeViewSlot
	record.talent_refresh = canvas_control.get_node("TalentRefreshResultPanel") as RocoEdgeOfficialTalentRefreshResultPanel
	record.auto_recovery = canvas_control.get_node("Artwork/AutoRecovery") as RocoEdgeOfficialTextureButton
	record.auto_recovery_tip = canvas_control.get_node("AutoRecoveryTooltip") as RocoEdgeOfficialItemTooltip
	record.guardian_slot = canvas_control.get_node("GuardianPet") as RocoEdgeViewSlot
	record.fix_temper_slot = canvas_control.get_node("FixTemper") as RocoEdgeViewSlot
	record.rebirth_layout = rebirth_layout
	return record


static func _bind_inventory(canvas_control: Control) -> Inventory:
	var record := Inventory.new()
	record.container = canvas_control.get_node("BagInventory")
	record.menu = canvas_control.get_node("BagDialogs/EquipmentMenuOverlay/EquipmentMenu")
	return record


static func _bind_dialogs(canvas_control: Control) -> Dialogs:
	var record := Dialogs.new()
	record.inventory_dialog = canvas_control.get_node("BagDialogs/InventoryDialog")
	record.single_item_dialog = canvas_control.get_node("BagDialogs/SingleItemDialog")
	record.single_item_icon = canvas_control.get_node("BagDialogs/SingleItemDialog/Icon") as RocoEdgeOfficialRemoteImage
	record.quantity_input = canvas_control.get_node("BagDialogs/InventoryDialog/UseQuantity") as LineEdit
	record.quantity_slider = canvas_control.get_node("BagDialogs/InventoryDialog/QuantitySlider") as HSlider
	record.forget_item_confirmation = canvas_control.get_node("BagDialogs/ForgetItemConfirmation") as RocoEdgeOfficialCommonAlert
	record.recovery_confirmation = canvas_control.get_node("BagDialogs/RecoveryConfirmation") as RocoEdgeOfficialCommonAlert
	record.dialog_icon = canvas_control.get_node("BagDialogs/InventoryDialog/DialogItemIcon") as RocoEdgeOfficialRemoteImage
	record.equipment_overlay = canvas_control.get_node("BagDialogs/EquipmentMenuOverlay")
	record.equipment_menu = canvas_control.get_node("BagDialogs/EquipmentMenuOverlay/EquipmentMenu")
	record.quality_menu = canvas_control.get_node("BagInventory/EquipmentQualityMenu")
	record.equipment_sale_confirmation = canvas_control.get_node("BagDialogs/EquipmentSaleConfirmation")
	record.equipment_sale_text = canvas_control.get_node("BagDialogs/EquipmentSaleConfirmation/EquipmentSaleText") as Label
	record.equipment_sale_confirm = canvas_control.get_node("BagDialogs/EquipmentSaleConfirmation/EquipmentSaleConfirm") as RocoEdgeOfficialTextureButton
	record.equipment_sale_cancel = canvas_control.get_node("BagDialogs/EquipmentSaleConfirmation/closeBtn") as RocoEdgeOfficialTextureButton
	record.equipment_sale_safe_code = canvas_control.get_node("BagDialogs/EquipmentSaleConfirmation/EquipmentSaleSafeCode") as LineEdit
	record.equipment_sale_safe_code_label = canvas_control.get_node("BagDialogs/EquipmentSaleConfirmation/EquipmentSaleSafeCodeLabel") as Label
	return record


## One layer's authored children, in the archive's own order. Every projected node carries
## metadata/source_index — the position the archive listed it at — so the script sorts on
## that instead of leaning on the scene tree's order or re-deriving the archive's names.
static func authored_nodes(parent: Node, key: String) -> Array[Node]:
	var nodes: Array[Node] = []
	for child in parent.get_children():
		if child.has_meta(key):
			nodes.append(child)
	nodes.sort_custom(func(left: Node, right: Node) -> bool:
		return int(left.get_meta("source_index", 0)) < int(right.get_meta("source_index", 0))
	)
	return nodes
