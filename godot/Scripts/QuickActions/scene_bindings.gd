extends RefCounted
class_name RocoEdgeQuickActionsSceneBindings


## 快捷操作浮层的场景投影：入口、主面板、遮罩、七个选择器与后台设置面板。
## `selectors` 在构建时按原顺序收集；仪表盘专属的 `Scope`/`Placement` 与 PpPet 由根脚本
## 在 `_ready` 里追加，因为它们只存在于 DesktopTools 场景。
## `item_count` 只是选择器在归档场景里的容量，窗口会立刻把它压回 1，所以在这里
## 单独留一份只读快照。
var mobile: Control
var entry: Button
var entry_logo: TextureRect
var menu: PanelContainer
var shield: Control
var close: Button
var title: Label
var hint: Label
var scroll: ScrollContainer
var actions: Control
var section_layouts: Control
var status: Label

## Actions 容器里的固定按钮和标签。仪表盘独有的控件（Scope/Placement、StoreAll、
## RecoverAll、HpRequirement、PpPet、MapSearch）在浮层场景里为 null；基础场景独有的
## CancelMaintenance 亦然，调用方按需判空。
var runtime_logs: Button
var battle_background: Button
var battle_music: Button
var combat_music_mute: Button
## Shared offline local-replay entry on both desktop More and mobile More.
var local_replay: Button
## Replay playback is persisted on the More page; absent in the floating menu.
var replay_skill_click: CheckBox
## Community skill text is persisted on the More page too; absent in the floating menu.
var community_descriptions: CheckBox
var theatre: Button
var map_title: Label
var map_row: Control
var map_go: Button
var session_actions: HBoxContainer
var switch_server: Button
var relogin: Button
var pet_title: Label
var hp_second_pet_label: Label
var hp_route: Label
var hp_requirement: Label
var pp_row: Control
var maintenance_route: Label
var maintenance_actions: Control
var maintenance_hint: Label
var presets: Control
var hp_button: Button
var pp_button: Button
var cancel_maintenance: Button
var store_all: Button
var recover_all: Button

## 一个分区要显示的动作控件。`Status` 故意不在这里：反馈行在任何分区都保持可见。
var section_groups: Array[SectionGroup] = []

var recovery: CheckBox
var recovery_method: OptionButton
var pet_choice: OptionButton
var hp_mode: OptionButton
var hp_second_choice: OptionButton
var hp_potion_choice: OptionButton
var hp_potion_capacity := 0
var skill_choice: OptionButton
var target_pp: SpinBox
var scene_choice: OptionButton
var scene_capacity := 0
var selectors: Array[OptionButton] = []
var scene_id: SpinBox
var scene_name: Label
var background_settings: RocoEdgeBackgroundSettings
var music_settings: RocoEdgeCombatMusicSettings
var pp_pet_choice: OptionButton
var map_search: LineEdit
var display_scope: OptionButton
var display_placement: OptionButton


class SectionGroup:
	var section: int
	var controls: Array[Control] = []

	func _init(group_section: int, group_controls: Array[Control]) -> void:
		section = group_section
		controls = group_controls


static func bind(root: Control) -> RocoEdgeQuickActionsSceneBindings:
	var view := RocoEdgeQuickActionsSceneBindings.new()
	view.mobile = root.get_node_or_null("Menu/Content/Mobile") as Control
	view.entry = root.get_node("Entry") as Button
	view.entry_logo = root.get_node_or_null("Entry/Logo") as TextureRect
	view.menu = root.get_node("Menu") as PanelContainer
	view.shield = root.get_node("Shield") as Control
	view.close = root.get_node_or_null("Menu/Content/Header/Close") as Button
	view.title = root.get_node_or_null("Menu/Content/Header/Title") as Label
	view.hint = root.get_node_or_null("Menu/Content/Hint") as Label
	view.scroll = root.get_node("Menu/Content/Scroll") as ScrollContainer
	view.actions = root.get_node("Menu/Content/Scroll/Actions") as Control
	view.section_layouts = root.get_node_or_null("SectionLayouts") as Control
	view.status = root.get_node("Menu/Content/Scroll/Actions/Status") as Label
	view.runtime_logs = root.get_node("Menu/Content/Scroll/Actions/RuntimeLogs") as Button
	view.battle_background = root.get_node("Menu/Content/Scroll/Actions/BattleBackground") as Button
	view.battle_music = root.get_node_or_null("Menu/Content/Scroll/Actions/BattleMusic") as Button
	view.combat_music_mute = root.get_node_or_null("Menu/Content/Scroll/Actions/CombatMusicMute") as Button
	view.local_replay = root.get_node_or_null("Menu/Content/Scroll/Actions/LocalReplay") as Button
	view.replay_skill_click = root.get_node_or_null("Menu/Content/Scroll/Actions/ReplaySkillClick") as CheckBox
	view.community_descriptions = root.get_node_or_null("Menu/Content/Scroll/Actions/CommunityDescriptions") as CheckBox
	view.theatre = root.get_node("Menu/Content/Scroll/Actions/Theatre") as Button
	view.map_title = root.get_node("Menu/Content/Scroll/Actions/MapTitle") as Label
	view.map_row = root.get_node("Menu/Content/Scroll/Actions/MapRow") as Control
	view.map_go = root.get_node("Menu/Content/Scroll/Actions/MapRow/Go") as Button
	view.session_actions = root.get_node("Menu/Content/Scroll/Actions/SessionActions") as HBoxContainer
	view.switch_server = root.get_node("Menu/Content/Scroll/Actions/SessionActions/SwitchServer") as Button
	view.relogin = root.get_node("Menu/Content/Scroll/Actions/SessionActions/Relogin") as Button
	view.pet_title = root.get_node("Menu/Content/Scroll/Actions/PetTitle") as Label
	view.hp_second_pet_label = root.get_node("Menu/Content/Scroll/Actions/HpSecondPetLabel") as Label
	view.hp_route = root.get_node("Menu/Content/Scroll/Actions/HpRoute") as Label
	view.pp_row = root.get_node("Menu/Content/Scroll/Actions/PpRow") as Control
	view.maintenance_route = root.get_node("Menu/Content/Scroll/Actions/MaintenanceRoute") as Label
	view.maintenance_actions = root.get_node("Menu/Content/Scroll/Actions/MaintenanceActions") as Control
	view.maintenance_hint = root.get_node("Menu/Content/Scroll/Actions/MaintenanceHint") as Label
	view.presets = root.get_node("Menu/Content/Scroll/Actions/StatePresets") as Control
	view.hp_button = root.get_node("Menu/Content/Scroll/Actions/MaintenanceActions/Hp") as Button
	view.pp_button = root.get_node("Menu/Content/Scroll/Actions/MaintenanceActions/Pp") as Button
	view.cancel_maintenance = root.get_node_or_null("Menu/Content/Scroll/Actions/CancelMaintenance") as Button
	view.store_all = root.get_node_or_null("Menu/Content/Scroll/Actions/StoreAll") as Button
	view.recover_all = root.get_node_or_null("Menu/Content/Scroll/Actions/RecoverAll") as Button
	view.hp_requirement = root.get_node_or_null("Menu/Content/Scroll/Actions/HpRequirement") as Label
	view.recovery = root.get_node("Menu/Content/Scroll/Actions/AutoRecovery") as CheckBox
	view.recovery_method = root.get_node("Menu/Content/Scroll/Actions/RecoveryMethod") as OptionButton
	view.pet_choice = root.get_node("Menu/Content/Scroll/Actions/Pet") as OptionButton
	view.hp_mode = root.get_node("Menu/Content/Scroll/Actions/HpMode") as OptionButton
	view.hp_second_choice = root.get_node("Menu/Content/Scroll/Actions/HpSecondPet") as OptionButton
	view.hp_potion_choice = root.get_node("Menu/Content/Scroll/Actions/HpPotion") as OptionButton
	view.hp_potion_capacity = view.hp_potion_choice.item_count
	view.skill_choice = root.get_node("Menu/Content/Scroll/Actions/Skill") as OptionButton
	view.target_pp = root.get_node("Menu/Content/Scroll/Actions/PpRow/Target") as SpinBox
	view.scene_choice = root.get_node("Menu/Content/Scroll/Actions/MapChoices") as OptionButton
	view.scene_capacity = view.scene_choice.item_count
	view.selectors = [
		view.pet_choice,
		view.skill_choice,
		view.recovery_method,
		view.scene_choice,
		view.hp_potion_choice,
		view.hp_mode,
		view.hp_second_choice,
	]
	view.scene_id = root.get_node("Menu/Content/Scroll/Actions/MapRow/Id") as SpinBox
	view.scene_name = root.get_node("Menu/Content/Scroll/Actions/MapName") as Label
	view.background_settings = root.get_node("Menu/Content/BackgroundSettings") as RocoEdgeBackgroundSettings
	view.music_settings = root.get_node_or_null("Menu/Content/MusicSettings") as RocoEdgeCombatMusicSettings
	view.pp_pet_choice = root.get_node_or_null("Menu/Content/Scroll/Actions/PpPet") as OptionButton
	view.map_search = root.get_node_or_null("Menu/Content/Scroll/Actions/MapSearch") as LineEdit
	view.display_scope = root.get_node_or_null("Menu/Content/Scroll/Actions/Display/Scope") as OptionButton
	view.display_placement = root.get_node_or_null("Menu/Content/Scroll/Actions/Display/Placement") as OptionButton
	return view
