extends RefCounted
class_name RocoEdgeBagBloodlineSceneBindings


## 血脉徽章、说明气泡与三选一觉醒面板的场景投影。节点全由
## `Scenes/BagBloodlinePanel.tscn` 提供，这里只按原路径收集引用；
## 材料行在 `bind` 时按归档场景的既有子节点顺序快照一次。
var badge: RocoEdgeOfficialTextureButton
var badge_icon: RocoEdgeOfficialRemoteImage
var tooltip: PanelContainer
var tooltip_close: Timer:
	get: return tooltip.get_parent().get_node("TooltipCloseDelay") as Timer
var tooltip_text: Label
var chooser: Control
var blocker: ColorRect
var background: Control
var description: Label
var status: Label
var materials: VBoxContainer:
	get: return materials_title.get_parent() as VBoxContainer
var materials_title: Label
var materials_scroll: ScrollContainer
var materials_list: HFlowContainer
var material_rows: Array[MaterialRow] = []
var previous: RocoEdgeOfficialTextureButton
var next: RocoEdgeOfficialTextureButton
var close: RocoEdgeOfficialTextureButton
var confirmation: ConfirmationDialog
var options: Array[Option] = []
var material_hover: RocoEdgeOfficialItemTooltip


## One 三选一 slot: the icon, name, button and selection wash the archive authors together.
## They were four arrays indexed in step; a slot that loses one node now loses only that node.
class Option:
	var icon: RocoEdgeOfficialRemoteImage
	var name: Label
	var button: RocoEdgeOfficialTextureButton
	var selection: Panel

	func _init(source_icon: RocoEdgeOfficialRemoteImage, source_name: Label, source_button: RocoEdgeOfficialTextureButton, source_selection: Panel) -> void:
		icon = source_icon
		name = source_name
		button = source_button
		selection = source_selection


class MaterialRow:
	var root: Control
	var icon: RocoEdgeOfficialRemoteImage
	var name: Label
	var count: Label

	func _init(source_root: Control, source_icon: RocoEdgeOfficialRemoteImage, source_name: Label, source_count: Label) -> void:
		root = source_root
		icon = source_icon
		name = source_name
		count = source_count


func _init(
	source_badge: RocoEdgeOfficialTextureButton,
	source_badge_icon: RocoEdgeOfficialRemoteImage,
	source_tooltip: PanelContainer,
	source_tooltip_text: Label,
	source_chooser: Control,
	source_blocker: ColorRect,
	source_description: Label,
	source_status: Label,
	source_materials_title: Label,
	source_materials_scroll: ScrollContainer,
	source_materials_list: HFlowContainer,
	source_previous: RocoEdgeOfficialTextureButton,
	source_next: RocoEdgeOfficialTextureButton,
	source_close: RocoEdgeOfficialTextureButton,
	source_confirmation: ConfirmationDialog,
	source_material_hover: RocoEdgeOfficialItemTooltip,
	source_background: Control,
	source_options: Array[Option],
	source_rows: Array[MaterialRow]) -> void:
	badge = source_badge
	badge_icon = source_badge_icon
	tooltip = source_tooltip
	tooltip_text = source_tooltip_text
	chooser = source_chooser
	blocker = source_blocker
	description = source_description
	status = source_status
	materials_title = source_materials_title
	materials_scroll = source_materials_scroll
	materials_list = source_materials_list
	previous = source_previous
	next = source_next
	close = source_close
	confirmation = source_confirmation
	material_hover = source_material_hover
	background = source_background
	options = source_options
	material_rows = source_rows


static func bind(root: Control) -> RocoEdgeBagBloodlineSceneBindings:
	var options: Array[Option] = []
	var rows: Array[MaterialRow] = []
	var list := root.get_node("BloodlineChooser/BloodlineDetails/Materials/BloodlineMaterialsScroll/BloodlineMaterialsList") as HFlowContainer
	for index in range(3):
		options.append(Option.new(
			root.get_node("BloodlineChooser/BloodlineOptionIcon%d" % index) as RocoEdgeOfficialRemoteImage,
			root.get_node("BloodlineChooser/BloodlineOptionName%d" % index) as Label,
			root.get_node("BloodlineChooser/BloodlineOptionButton%d" % index) as RocoEdgeOfficialTextureButton,
			root.get_node("BloodlineChooser/BloodlineOptionSelection%d" % index) as Panel))
	for row in list.get_children():
		rows.append(MaterialRow.new(row as Control,
			row.get_node("MaterialIcon") as RocoEdgeOfficialRemoteImage,
			row.get_node("MaterialName") as Label,
			row.get_node("MaterialCount") as Label))
	return RocoEdgeBagBloodlineSceneBindings.new(
		root.get_node("BloodlineBadge") as RocoEdgeOfficialTextureButton,
		root.get_node("BloodlineBadge/ButtonContent/BloodlineIcon") as RocoEdgeOfficialRemoteImage,
		root.get_node("BloodlineTooltip") as PanelContainer,
		root.get_node("BloodlineTooltip/Padding/Scroll/BloodlineTooltipText") as Label,
		root.get_node("BloodlineChooser") as Control,
		root.get_node("BloodlineChooser/BloodlineChooserBlocker") as ColorRect,
		root.get_node("BloodlineChooser/BloodlineDetails/DescriptionScroll/BloodlineChoiceDescription") as Label,
		root.get_node("BloodlineChooser/BloodlineChoiceStatus") as Label,
		root.get_node("BloodlineChooser/BloodlineDetails/Materials/BloodlineMaterialsTitle") as Label,
		root.get_node("BloodlineChooser/BloodlineDetails/Materials/BloodlineMaterialsScroll") as ScrollContainer,
		root.get_node("BloodlineChooser/BloodlineDetails/Materials/BloodlineMaterialsScroll/BloodlineMaterialsList") as HFlowContainer,
		root.get_node("BloodlineChooser/btnUp") as RocoEdgeOfficialTextureButton,
		root.get_node("BloodlineChooser/btnDown") as RocoEdgeOfficialTextureButton,
		root.get_node("BloodlineChooser/btnClose") as RocoEdgeOfficialTextureButton,
		root.get_node("BloodlineAwakeningConfirmation") as ConfirmationDialog,
		root.get_node("BloodlineChooser/MaterialTooltip") as RocoEdgeOfficialItemTooltip,
		root.get_node("BloodlineChooser/img_bg") as Control,
		options, rows)
