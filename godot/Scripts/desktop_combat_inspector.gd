extends RocoEdgeStageRectSource
class_name RocoEdgeDesktopCombatInspector

const DigestView = preload("res://Scripts/desktop_combat_digest_view.gd")
const HealerView = preload("res://Scripts/combat_inspector_healer_view.gd")
## The side column's compact digest is a delegated role; this entry owns only
## its authored panel's placement and visibility.
const DIGEST_VISIBLE := DigestView.DIGEST_VISIBLE

enum Scope { BOTH, OWN, RIVAL, OFF }
enum CompanionTab { TOOLS = 0, DETAIL = 1 }
## The settings panel's authored pages. The menu node names are the scene boundary.
enum SettingsPage { DIRECTORY, STATE, SHORTCUTS, BATTLE_BACKGROUND, BATTLE_MUSIC, BATTLE_PREPARATION, PREFERENCES }
const SETTINGS_MENU_NODES: Dictionary[int, String] = {
	SettingsPage.DIRECTORY: "Directory",
	SettingsPage.STATE: "State",
	SettingsPage.BATTLE_PREPARATION: "BattlePreparation",
	SettingsPage.SHORTCUTS: "Shortcuts",
	SettingsPage.BATTLE_BACKGROUND: "BattleBackground",
	SettingsPage.BATTLE_MUSIC: "BattleMusic",
	SettingsPage.PREFERENCES: "Preferences",
}
@export var light_inspector_theme: Theme
@export var dark_inspector_theme: Theme
@export var light_color_scheme_themes: Array[Theme] = []
@export var dark_color_scheme_themes: Array[Theme] = []
@export var light_preparation_theme: Theme
@export var dark_preparation_theme: Theme

signal hud_interactive_edit_requested
@export var persistent_regions := false
## Desktop chrome adds the shortcut toolbar and hover-only details. Mobile chrome
## removes the toolbar row (its entries live in the floating window) and opens
## details by tap.
@export var inspector_presentation := RocoEdgeInspectorPlatform.Presentation.AUTO
var _dark_appearance := false
var _color_scheme := 0
signal scope_changed(scope: int)
signal settings_visibility_changed(open: bool)
signal feedback_changed(message: String)
signal replay_seek_requested(position: int)
signal mobile_tools_requested(module: int)
## The window-level appearance of the desktop workspace, not just this control:
## the owner paints its backdrop from this instead of leaving a light sheet
## behind the themed roster, toolbar and settings pages.


## One panel's authored destination and the source rectangle it tracks.
class GeometryBinding:
	var target_path: String
	var source_path: String

	func _init(target: String, source: String) -> void:
		target_path = target
		source_path = source


var _settings_open := false
var _settings_page := SettingsPage.DIRECTORY
enum ReturnPage { INSPECTION, DIRECTORY, STATE, BATTLE_PREPARATION }
var _settings_return := ReturnPage.INSPECTION
var _directory_return := ReturnPage.INSPECTION
var _footer_own := false
var _own_snapshot: RocoEdgeCombatInspectorSnapshot
var _rival_snapshot: RocoEdgeCombatInspectorSnapshot
var _footer_bound_snapshot: RocoEdgeCombatInspectorSnapshot
# Replay's simulated click commits PP in the stage before the next recorded
# snapshot exists; only the own active pet that committed them paints that
# display state until then.
var _replay_skill_pp: Dictionary[int, int] = {}
var _replay_skill_pp_owner_position := 0
var _replay_skill_pp_owner_spirit_id := 0

var _scope := Scope.BOTH
var _resume_scope := Scope.BOTH
var _own_cells: Array[RocoEdgeCombatInspectorCell] = []
var _rival_cells: Array[RocoEdgeCombatInspectorCell] = []
var _own_healers: Array[HealerView] = []
var _rival_healers: Array[HealerView] = []
var _tip_title := ""
var _tip_body := ""
var _tip_anchor := Rect2()
var _tip_safe := Rect2()
var _tip_cell: RocoEdgeCombatInspectorCell
var _tip_source: Control
var _tip_spirit_id := 0
var _tip_kind := 0
var _tip_pet: RocoEdgeCombatInspectorPet = null
# The last delivered pointer motion, in global canvas coordinates. Tooltips
# open beside this point; the engine mouse query is not usable in headless
# fixtures, while the delivered motion is the same source as hover-region checks.
var _pointer_global := Vector2.ZERO
var _pointer_seen := false
# A hover lives around its source control and panel, not the whole 284x240 card.
# The halo absorbs hand tremor; the grown intersection joins control and panel
# so travel between them never crosses a gap.
const HOVER_HALO := 24.0
const HOVER_CORRIDOR := 16.0
# The device-local 社区技能解析 switch; only this tooltip consumes it.
var _community_descriptions := false
var _community := RocoEdgeCombatInspectorCommunity.new()
var _diagnostics := RocoEdgeCombatDiagnostics.new()
var _has_snapshot := false
var _snapshots_applied := false
var _own_roster_dirty := true
var _footer_roster_dirty := true
var _clearing_interaction := false
var _input_blocked := false
var _roster_details_enabled := true
var _right := true
var _fitted_size := Vector2(-1, -1)
var _fitted_bounds: Control
var _fitted_menu_bounds: Control
var _fitted_mobile := false
var _mobile_profile: RocoEdgeMobileLayoutProfile = RocoEdgeMobileLayoutProfile.default_profile()
var _mobile_solution: RocoEdgeMobileLayoutSolver.Solution = null
var _desktop_solution: RocoEdgeMobileLayoutSolver.Solution = null
var _mobile_metrics: RocoEdgeMobileLayoutProfile.Metrics = null
var _mobile_safe_local := Rect2()
var _workspace_layout := RocoEdgeMobileLayoutSolver.LayoutMode.AUTO
var _fitted_workspace_layout := RocoEdgeMobileLayoutSolver.LayoutMode.AUTO
var _digest_drawer_open := false
var _fitted_digest_drawer := false
var _fitted_mobile_sig := ""
var _fitted_desktop_solved_sig := ""
var _companion_tab := CompanionTab.TOOLS
var _has_docked_detail := false
var _docked_title := ""
var _docked_body := ""
var _docked_anchor := Rect2()
var _docked_cell: RocoEdgeCombatInspectorCell
var _docked_source: Control
var _docked_kind := 0
var _docked_index := 0
var _docked_pet: RocoEdgeCombatInspectorPet = null
# The authored concise timeline strip fits the desktop digest slot. Mobile's
# shorter slot needs a runtime height; switching chrome restores this value.
var _authored_timeline_height := 0.0
var _catalog: RocoEdgeOfficialCatalog
var _preferences_binding := RocoEdgeHostBinding.new()
var _hover_binding := RocoEdgeHostBinding.new()
var _runtime_binding := RocoEdgeHostBinding.new()
var _runtime_host: Variant = null
var _restoring_layout := false
var _log_first := false
var _fitted_log_first := false
var _cell_layout := RocoEdgeCombatInspectorCell.CellLayout.SINGLE_COLUMN
var _skill_pp_bar := false
var _inspector_marks_visible := true
var _inspector_hidden_mark_ids: PackedStringArray = PackedStringArray()
var _skill_font_weight := RocoEdgeCombatInspectorCell.SkillFontWeight.MEDIUM
var _text_scale := RocoEdgeCombatInspectorCell.TextScale.STANDARD
var _crisp_pixel_text := true
var _startup_window := RocoEdgeWindowSizing.StartupMode.AUTO
var _startup_window_applied := false
var _digest_view := DigestView.new()
@onready var _layout: Control = $Layout
@onready var _digest_panel: Panel = $Layout/DigestPanel
var _digest_design_rect := Rect2()
var _digest_drawer_mode := false
@onready var _companion_panel: Panel = $Layout/CompanionPanel
@onready var _companion_detail: RocoEdgeCombatInspectorTooltip = $Layout/CompanionPanel/DetailPage/DetailView
@onready var _tooltip: RocoEdgeCombatInspectorTooltip = $Tooltip
@onready var _hover_delay: Timer = $HoverDelay
@onready var _hover_hide: Timer = $HoverHide
# The preferences window is mounted on first open; its heavy settings subtree
# (and nested FileDialogs) stay off the boot path until the user opens Settings.
@onready var _preferences_slot: RocoEdgeViewSlot = $Layout/SettingsModal/WindowSlot
var _preferences_settings: RocoEdgePreferencesSettings = null
var _shortcuts: RocoEdgeControlSettingsPanel = null
@onready var _tools: RocoEdgeQuickActions = $Layout/InlineTools
# The settings directory is mounted on first open; its tool instance stays null until then.
@onready var _directory_slot: RocoEdgeViewSlot = $Layout/SettingsPanel/Content/Directory
var _directory_tools: RocoEdgeQuickActions = null
var _settings_scope: RocoEdgeDesktopDropdown = null
var _log_layout: RocoEdgeDesktopDropdown = null
var _cell_layout_selector: RocoEdgeDesktopDropdown = null
var _settings_placement: RocoEdgeDesktopDropdown = null
var _navigation_dialog: RocoEdgeSessionNavigationDialog = null
var _background_settings: RocoEdgeBackgroundSettings = null
var _music_settings: RocoEdgeCombatMusicSettings = null


func _ready() -> void:
	_authored_timeline_height = ($Layout/DigestPanel/TimelineScroll as Control).size.y
	_hover_binding.connect_to(get_window(), &"mouse_exited", _dismiss_hover)
	_hover_binding.connect_to(get_window(), &"focus_exited", _dismiss_hover)
	if get_viewport() != null:
		_hover_binding.connect_to(get_viewport(), &"size_changed", _sync_pixel_rendering)
	for index in range(6):
		var own := get_node("Layout/OwnPanel/Roster/Pet%d" % index) as RocoEdgeCombatInspectorCell
		var rival := get_node("Layout/RivalPanel/Roster/Pet%d" % index) as RocoEdgeCombatInspectorCell
		_own_cells.append(own)
		_rival_cells.append(rival)
		for cell: RocoEdgeCombatInspectorCell in [own, rival]:
			var side_healers := _own_healers if cell == own else _rival_healers
			var healer_index := side_healers.size()
			side_healers.append(cell.healer_view())
			cell.mouse_entered.connect(HealerView.set_cell_hovered.bind(side_healers, healer_index, true))
			cell.mouse_exited.connect(HealerView.set_cell_hovered.bind(side_healers, healer_index, false))
			cell.tooltip_requested.connect(_request_tooltip.bind(cell))
			cell.detail_clicked.connect(_dock_clicked_detail.bind(cell))
			cell.tooltip_hidden.connect(_leave_tooltip)
			cell.portrait_loaded.connect(_digest_view.on_cell_portrait_loaded)
			cell.set_cell_layout(_cell_layout)
			cell.set_skill_pp_bar(_skill_pp_bar)
			cell.set_marks_visible(_inspector_marks_visible)
			cell.set_mark_display_preferences(_inspector_hidden_mark_ids)
			cell.set_display_clarity(_skill_font_weight, _text_scale, _crisp_pixel_text)
	_hover_delay.timeout.connect(_show_delayed_tooltip)
	_hover_hide.timeout.connect(_close_hover_tooltip)
	_community.changed.connect(_on_community_changed)
	_community.invalidated.connect(_on_community_invalidated)
	_tooltip.mouse_entered.connect(_hover_hide.stop)
	_tooltip.mouse_exited.connect(_check_hover_region)
	$Layout/OwnPanel/Collapse.pressed.connect(_collapse)
	_digest_panel.visible = DIGEST_VISIBLE
	_digest_view.attach(self, _own_cells, _rival_cells)
	_digest_view.replay_seek_requested.connect(replay_seek_requested.emit)
	$Layout/SettingsButton.pressed.connect(toggle_settings)
	$Layout/SettingsPanel/Close.pressed.connect(_back_from_settings)
	$Layout/SettingsShield.gui_input.connect(_on_settings_shield)
	$Layout/DigestDrawerToggle.pressed.connect(toggle_digest_drawer)
	$Layout/QuickBar/DigestDrawer.pressed.connect(toggle_digest_drawer)
	$Layout/DigestPanel/Header/CloseDrawer.pressed.connect(close_digest_drawer)
	$Layout/DigestDrawerShield.gui_input.connect(_on_digest_drawer_shield)
	$Layout/QuickBar/RecoverAll.pressed.connect(_activate_quick_button.bind(_tools._view.recover_all))
	$Layout/QuickBar/StoreAll.pressed.connect(_activate_quick_button.bind(_tools._view.store_all))
	$Layout/QuickBar/SwitchServer.pressed.connect(_activate_quick_button.bind(_tools._view.switch_server))
	$Layout/QuickBar/Relogin.pressed.connect(_activate_quick_button.bind(_tools._view.relogin))
	$Layout/QuickBar/AutoRecovery.toggled.connect(_quick_recovery)
	$Layout/QuickBar/PrepareState.pressed.connect(open_settings_page.bind(SettingsPage.STATE))
	$Layout/QuickBar/Appearance.pressed.connect(_toggle_appearance)
	$Layout/QuickBar/PrepareBattle.pressed.connect(open_settings_page.bind(SettingsPage.BATTLE_PREPARATION))
	$Layout/QuickBar/More.pressed.connect(_toggle_directory)
	$Layout/QuickBar/Inspect.pressed.connect(_return_to_inspection)
	$Layout/MobileFooter/Both.pressed.connect(select_scope.bind(Scope.BOTH))
	$Layout/MobileFooter/Swap.pressed.connect(cycle_footer)
	$Layout/MobileFooter/Hide.pressed.connect(toggle_inspector)
	$Layout/CompanionPanel/ToolsBody/ScopeRow/Both.pressed.connect(select_scope.bind(Scope.BOTH))
	$Layout/CompanionPanel/ToolsBody/ScopeRow/Own.pressed.connect(select_scope.bind(Scope.OWN))
	$Layout/CompanionPanel/ToolsBody/ScopeRow/Rival.pressed.connect(select_scope.bind(Scope.RIVAL))
	$Layout/CompanionPanel/ToolsBody/ScopeRow/Hide.pressed.connect(toggle_inspector)
	$Layout/CompanionPanel/Header/ToolsTab.pressed.connect(set_companion_tab.bind(CompanionTab.TOOLS))
	$Layout/CompanionPanel/Header/DetailTab.pressed.connect(set_companion_tab.bind(CompanionTab.DETAIL))
	$Layout/CompanionPanel/ToolsBody/AutoRecovery.toggled.connect(_quick_recovery)
	$Layout/CompanionPanel/ToolsBody/CoreGrid/RecoverAll.pressed.connect(_activate_quick_button.bind(_tools._view.recover_all))
	$Layout/CompanionPanel/ToolsBody/CoreGrid/StoreAll.pressed.connect(_activate_quick_button.bind(_tools._view.store_all))
	$Layout/CompanionPanel/ToolsBody/CoreGrid/PrepareState.pressed.connect(_on_companion_prepare_state)
	$Layout/CompanionPanel/ToolsBody/CoreGrid/PrepareBattle.pressed.connect(_on_companion_prepare_battle)
	$Layout/CompanionPanel/ToolsBody/FooterRow/MapTools.pressed.connect(_on_companion_map_tools)
	$Layout/CompanionPanel/ToolsBody/FooterRow/Appearance.pressed.connect(_toggle_appearance)
	$Layout/CompanionPanel/ToolsBody/FooterRow/Settings.pressed.connect(open_settings_page.bind(SettingsPage.PREFERENCES))
	_sync_companion_tab()
	_wire_tools(_tools, true)
	visibility_changed.connect(_on_visibility_changed)
	resized.connect(_fit)
	# The inspector owns both inline QuickActions instances; the composition root
	# injects its wider priority list afterwards without rebinding the host.
	var defaults: Array[Control] = []
	for tools: RocoEdgeQuickActions in _quick_tools():
		tools.set_input_context(defaults, _shortcuts)
	_sync_scope()
	_fit()
	_apply_appearance()


func _toggle_appearance() -> void:
	set_dark_appearance(not _dark_appearance)

func set_dark_appearance(dark: bool) -> void:
	if _dark_appearance == dark: return
	_dark_appearance = dark
	if is_node_ready(): _apply_appearance()
	appearance_changed.emit(dark)
	_remember_appearance()


func set_color_scheme(scheme: int) -> void:
	var normalized := clampi(scheme, 0, maxi(0, maxi(light_color_scheme_themes.size(), dark_color_scheme_themes.size()) - 1))
	if _color_scheme == normalized: return
	_color_scheme = normalized
	if is_node_ready(): _apply_appearance()
	_remember_appearance()


func _remember_appearance() -> void:
	if not _restoring_layout and _runtime_host != null and _runtime_host.has_method("remember_tool_appearance"):
		_runtime_host.remember_tool_appearance(_dark_appearance, _color_scheme)


func dark_appearance() -> bool:
	return _dark_appearance


func _active_inspector_theme() -> Theme:
	var table: Array[Theme] = dark_color_scheme_themes if _dark_appearance else light_color_scheme_themes
	if _color_scheme >= 0 and _color_scheme < table.size() and table[_color_scheme] != null:
		return table[_color_scheme]
	return dark_inspector_theme if _dark_appearance else light_inspector_theme

func _apply_appearance() -> void:
	_dismiss_hover()
	var inspector_theme := _active_inspector_theme()
	var preparation_theme := dark_preparation_theme if _dark_appearance else light_preparation_theme
	theme = inspector_theme
	$Layout/QuickBar.theme = inspector_theme
	_tooltip.theme = inspector_theme
	_companion_detail.theme = inspector_theme
	for cell: RocoEdgeCombatInspectorCell in _own_cells+_rival_cells: cell.apply_appearance(inspector_theme)
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.set_appearance(inspector_theme,preparation_theme,_dark_appearance)
	var appearance_label := "切为亮色" if _dark_appearance else "切为深色"
	$Layout/QuickBar/Appearance.text = appearance_label
	$Layout/CompanionPanel/ToolsBody/FooterRow/Appearance.text = "亮色" if _dark_appearance else "深色"
	if _preferences_settings != null:
		_preferences_settings.sync_display(_scope, _right, _log_first, _cell_layout, _dark_appearance, DIGEST_VISIBLE, _color_scheme)
	_digest_view.render()


func _quick_tools() -> Array[RocoEdgeQuickActions]:
	var tools: Array[RocoEdgeQuickActions] = [_tools]
	if _directory_tools != null:
		tools.append(_directory_tools)
	return tools


## Mount the settings directory on first open. Its buttons, appearance, catalog,
## navigation and host binding are applied here so the startup path only wires
## the always-present inline tools.
func _ensure_directory() -> bool:
	if _directory_tools != null:
		return true
	if _directory_slot == null:
		push_error("Desktop inspector has no settings directory slot")
		return false
	_directory_slot.ensure_mounted(_prepare_directory)
	_directory_tools = _directory_slot.view() as RocoEdgeQuickActions
	if _directory_tools == null:
		push_error("Desktop settings directory failed to mount")
		return false
	_directory_tools.state_presets_requested.connect(_open_state_presets)
	_wire_tools(_directory_tools, false)
	_directory_tools.set_input_context([], _shortcuts)
	_directory_tools.set_appearance(
		_active_inspector_theme(),
		dark_preparation_theme if _dark_appearance else light_preparation_theme,
		_dark_appearance)
	if _catalog != null:
		_directory_tools.set_catalog(_catalog)
	if _navigation_dialog != null:
		_directory_tools.set_navigation_dialog(_navigation_dialog)
	if _runtime_host != null:
		_directory_tools.bind(RocoEdgeQuickActionsPorts.of(_runtime_host))
	_directory_tools.set_input_blocked(_input_blocked)
	return true


func _prepare_directory(node: Node) -> void:
	# The slot owns page visibility; the mounted directory must stay visible
	# inside it or the settings menu would remain hidden after a show.
	var control := node as Control
	if control != null:
		control.visible = true


## Mount the preferences modal window on first open. Its wiring, host binding,
## input gate and display state are synchronized here so startup never pays for
## hundreds of hidden Chinese text labels and FileDialogs.
func _ensure_preferences_settings() -> bool:
	if _preferences_settings != null:
		return true
	if _preferences_slot == null:
		push_error("Desktop inspector has no preferences window slot")
		return false
	_preferences_slot.ensure_mounted(_prepare_preferences_window)
	_preferences_settings = _preferences_slot.view() as RocoEdgePreferencesSettings
	if _preferences_settings == null:
		push_error("Desktop preferences window failed to mount")
		return false
	_shortcuts = _preferences_settings.get_node("Body/RightPane/Stack/PageBody/ShortcutsWrap/Shortcuts") as RocoEdgeControlSettingsPanel
	_background_settings = _preferences_settings.get_node("Body/RightPane/Stack/PageBody/BackgroundWrap/Background") as RocoEdgeBackgroundSettings
	_music_settings = _preferences_settings.get_node("Body/RightPane/Stack/PageBody/MusicWrap/Music") as RocoEdgeCombatMusicSettings
	_settings_scope = _preferences_settings.scope_selector()
	_settings_placement = _preferences_settings.placement_selector()
	_log_layout = _preferences_settings.log_layout_selector()
	_cell_layout_selector = _preferences_settings.cell_layout_selector()
	_preferences_settings.close_requested.connect(_back_from_settings)
	_preferences_settings.category_selected.connect(func(category: int) -> void:
		if category == RocoEdgePreferencesSettings.Category.BACKGROUND: _settings_page = SettingsPage.BATTLE_BACKGROUND
		elif category == RocoEdgePreferencesSettings.Category.MUSIC: _settings_page = SettingsPage.BATTLE_MUSIC
		elif category == RocoEdgePreferencesSettings.Category.SHORTCUTS: _settings_page = SettingsPage.SHORTCUTS
		else: _settings_page = SettingsPage.PREFERENCES)
	_preferences_settings.workspace_layout_selected.connect(set_workspace_layout)
	_preferences_settings.scope_selected.connect(select_scope)
	_preferences_settings.placement_selected.connect(_set_placement)
	_preferences_settings.log_layout_selected.connect(_set_log_layout)
	_preferences_settings.cell_layout_selected.connect(set_cell_layout)
	_preferences_settings.appearance_selected.connect(set_dark_appearance)
	_preferences_settings.color_scheme_selected.connect(set_color_scheme)
	_preferences_settings.hud_interactive_edit_requested.connect(func() -> void:
		if hud_interactive_edit_requested.get_connections().is_empty(): _inline_feedback("请先进入战斗或回放，再在画面中拖拽调整 HUD"); return
		close_settings(); hud_interactive_edit_requested.emit())
	_preferences_settings.startup_window_selected.connect(_apply_startup_window_mode)
	_preferences_settings.auto_recovery_toggled.connect(_quick_recovery)
	_preferences_settings.recovery_method_selected.connect(func(index: int) -> void:
		if _input_blocked or _tools._view.recovery_method.disabled: return
		_tools._view.recovery_method.select(index)
		_tools._view.recovery_method.item_selected.emit(index)
		_refresh_inline_actions())
	_background_settings.back_requested.connect(_back_from_settings)
	_background_settings.feedback_changed.connect(_inline_feedback)
	_music_settings.back_requested.connect(_back_from_settings)
	_music_settings.feedback_changed.connect(_inline_feedback)
	_shortcuts.feedback_changed.connect(_inline_feedback)
	_tools.set_secondary_capture_panel(_shortcuts)
	if _directory_tools != null:
		_directory_tools.set_input_context([], _shortcuts)
	if _runtime_host != null:
		_shortcuts.bind(_runtime_host)
		_background_settings.bind(_runtime_host)
		_music_settings.bind(_runtime_host)
		_preferences_settings.bind(_runtime_host)
	_shortcuts.set_input_blocked(_input_blocked)
	_background_settings.set_input_blocked(_input_blocked)
	_music_settings.set_input_blocked(_input_blocked)
	_preferences_settings.set_input_blocked(_input_blocked)
	var mobile := is_mobile_chrome()
	var active_sol := active_layout_solution()
	var drawer_mode := active_sol != null and active_sol.digest_mode == RocoEdgeMobileLayoutSolver.DigestMode.DRAWER
	_preferences_settings.set_mobile(mobile)
	_preferences_settings.sync_display(_scope, _right, _log_first, _cell_layout, _dark_appearance, DIGEST_VISIBLE and not drawer_mode, _color_scheme)
	_preferences_settings.sync_workspace_layout(_workspace_layout, _auto_resolved_aspect_tier())
	_refresh_inline_actions()
	return true


func _prepare_preferences_window(node: Node) -> void:
	var control := node as Control
	if control != null:
		control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		control.grow_horizontal = Control.GROW_DIRECTION_BOTH
		control.grow_vertical = Control.GROW_DIRECTION_BOTH


func _wire_tools(tools: RocoEdgeQuickActions, primary: bool) -> void:
	var actions: Control = tools.get_node("Menu/Content/Scroll/Actions")
	actions.get_node("BattleBackground").pressed.connect(open_settings_page.bind(SettingsPage.BATTLE_BACKGROUND))
	actions.get_node("BattleMusic").pressed.connect(open_settings_page.bind(SettingsPage.BATTLE_MUSIC))
	actions.get_node("Shortcuts").pressed.connect(open_settings_page.bind(SettingsPage.SHORTCUTS))
	var preferences_button := actions.get_node_or_null("Preferences") as Button
	if preferences_button != null: preferences_button.pressed.connect(open_settings_page.bind(SettingsPage.PREFERENCES))
	actions.get_node("Display/Scope").item_selected.connect(select_scope)
	actions.get_node("Display/Placement").item_selected.connect(_set_placement)
	actions.get_node("Display/CellLayout").item_selected.connect(set_cell_layout)
	tools.appearance_requested.connect(_toggle_appearance)
	tools.presentation_changed.connect(_refresh_inline_actions)
	tools.feedback_changed.connect(_inline_feedback)
	tools.runtime_logs_requested.connect(_close_modal_settings_only if primary else _tools.runtime_logs_requested.emit)
	# The directory owns the authored entry; re-emit it through the dashboard
	# the composition root observes, exactly like the log entry.
	tools.local_replay_requested.connect(_close_modal_settings_only if primary else _tools.local_replay_requested.emit)
	tools.close_requested.connect(close_settings)
	tools.open_requested.connect(_open_directory)


func bind(runtime_host: Variant) -> void:
	if _runtime_host != runtime_host:
		close_settings()
		_on_community_invalidated()
	# Portrait resolution follows the host, so a rebind invalidates its cache.
	_digest_view.bind_host(runtime_host)
	_footer_bound_snapshot = null
	_snapshots_applied = false
	_replay_skill_pp.clear()
	_replay_skill_pp_owner_position = 0
	_replay_skill_pp_owner_spirit_id = 0
	_own_roster_dirty = true
	_footer_roster_dirty = true
	_preferences_binding.disconnect_all()
	_runtime_binding.disconnect_all()
	_runtime_host = runtime_host
	_community.bind(runtime_host)
	_diagnostics.bind(runtime_host, "desktop_inspector")
	if _shortcuts != null: _shortcuts.bind(runtime_host)
	# Each tool gets its own adapter: a port is single-bind, and the two windows
	# observe the same host independently.
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.bind(RocoEdgeQuickActionsPorts.of(runtime_host))
	if _background_settings != null: _background_settings.bind(runtime_host)
	if _music_settings != null: _music_settings.bind(runtime_host)
	if _preferences_settings != null: _preferences_settings.bind(runtime_host)
	for cell in _own_cells + _rival_cells: cell.bind(runtime_host)
	_tooltip.bind(runtime_host)
	_companion_detail.bind(runtime_host)
	if runtime_host == null: clear_interaction()
	else:
		if runtime_host.has_method("tool_preferences"):
			_preferences_binding.connect_to(runtime_host, &"tool_preferences_changed", _restore_layout)
			_restore_layout()
		# A released slot wakes hidden-side portrait requests waiting on the
		# shared `prepare_asset_image` lane.
		if runtime_host.has_signal("asset_request_slot_available"):
			_runtime_binding.connect_to(runtime_host, &"asset_request_slot_available", _digest_view.on_asset_request_slot_available)


func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.set_catalog(catalog)


func set_navigation_dialog(dialog: RocoEdgeSessionNavigationDialog) -> void:
	_navigation_dialog = dialog
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.set_navigation_dialog(dialog)


func set_input_blocked(blocked: bool) -> void:
	if _input_blocked == blocked: return
	_input_blocked = blocked
	if blocked:
		clear_interaction()
	else:
		# Clear any hover state recorded while blocked so pointer motion resumes hover immediately.
		clear_interaction(false)
	$Layout/OwnPanel/Collapse.disabled = blocked
	for button: Node in $Layout/CompanionPanel/ToolsBody/ScopeRow.get_children():
		(button as Button).disabled = blocked
	for button: Node in $Layout/MobileFooter.get_children():
		(button as Button).disabled = blocked
	if _shortcuts != null: _shortcuts.set_input_blocked(blocked)
	$Layout/SettingsButton.disabled = blocked
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.set_input_blocked(blocked)
	if _background_settings != null: _background_settings.set_input_blocked(blocked)
	if _music_settings != null: _music_settings.set_input_blocked(blocked)
	if _preferences_settings != null: _preferences_settings.set_input_blocked(blocked)
	_refresh_inline_actions()
	if blocked: close_settings()


func fit(available: Vector2) -> void:
	# The resized signal performs the fit. Repeating it here emits a second
	# workspace/stage layout pass for the same resize.
	if not size.is_equal_approx(available): size = available


func set_presentation(value: int) -> void:
	if inspector_presentation == value: return
	inspector_presentation = value
	if not is_node_ready(): return
	_digest_drawer_open = false
	clear_interaction(false)
	_sync_scope()
	_fit()
	_sync_docked_detail_after_layout()


func set_mobile_layout_profile(profile: RocoEdgeMobileLayoutProfile) -> void:
	var next := profile if profile != null else RocoEdgeMobileLayoutProfile.default_profile()
	if _mobile_profile.equals(next): return
	_mobile_profile = next
	if not is_node_ready(): return
	clear_interaction(false)
	_sync_scope()
	_fit()
	_sync_docked_detail_after_layout()


func mobile_solution() -> RocoEdgeMobileLayoutSolver.Solution:
	return _mobile_solution


func active_layout_solution() -> RocoEdgeMobileLayoutSolver.Solution:
	return _mobile_solution if is_mobile_chrome() else _desktop_solution


func workspace_layout() -> int:
	return _workspace_layout


func set_workspace_layout(value: int) -> void:
	var target := RocoEdgeMobileLayoutSolver.clamp_layout_mode(value)
	if _workspace_layout == target:
		return
	if is_mobile_chrome() and _settings_open and not _inline_settings() and not _restoring_layout:
		_settings_return = ReturnPage.INSPECTION
		$Layout/SettingsPanel.hide()
	_workspace_layout = target
	if target != RocoEdgeMobileLayoutSolver.LayoutMode.COMPACT_TALL:
		_digest_drawer_open = false
	clear_interaction(false)
	if is_node_ready():
		_sync_scope()
		_fit()
		_sync_docked_detail_after_layout()
	_remember_workspace_layout()


func _remember_workspace_layout() -> void:
	if not _restoring_layout and _runtime_host != null and _runtime_host.has_method("remember_tool_workspace_layout"):
		_runtime_host.remember_tool_workspace_layout(_workspace_layout)


func _uses_desktop_solver() -> bool:
	return (not is_mobile_chrome()) and _workspace_layout in [
		RocoEdgeMobileLayoutSolver.LayoutMode.ULTRA_WIDE,
		RocoEdgeMobileLayoutSolver.LayoutMode.COMPACT_TALL,
		RocoEdgeMobileLayoutSolver.LayoutMode.THREE_COLUMN,
	]


func _is_three_column_layout() -> bool:
	var sol := active_layout_solution()
	return (sol != null and sol.aspect_tier == RocoEdgeMobileLayoutSolver.AspectTier.THREE_COLUMN) or _workspace_layout == RocoEdgeMobileLayoutSolver.LayoutMode.THREE_COLUMN


func _auto_resolved_aspect_tier() -> int:
	if not is_mobile_chrome():
		return RocoEdgeMobileLayoutSolver.AspectTier.STANDARD_WIDE
	if _mobile_metrics != null and _mobile_metrics.safe_rect_px.size.y > 0.0:
		return RocoEdgeMobileLayoutSolver.classify_aspect(_mobile_metrics.safe_rect_px.size.x / _mobile_metrics.safe_rect_px.size.y)
	if size.y > 0.0:
		return RocoEdgeMobileLayoutSolver.classify_aspect(size.x / size.y)
	return RocoEdgeMobileLayoutSolver.AspectTier.STANDARD_WIDE


func mobile_floating_entry_visible() -> bool:
	if not is_mobile_chrome():
		return false
	if _mobile_solution == null:
		_resolve_mobile_solution()
	return _mobile_solution.show_floating_entry if _mobile_solution != null else true


func digest_drawer_is_open() -> bool:
	return _digest_drawer_open


func toggle_digest_drawer() -> void:
	if _input_blocked:
		return
	var sol := active_layout_solution()
	if sol == null:
		if is_mobile_chrome():
			_resolve_mobile_solution()
		elif _uses_desktop_solver():
			_resolve_desktop_solution()
		sol = active_layout_solution()
	if sol == null or sol.digest_mode != RocoEdgeMobileLayoutSolver.DigestMode.DRAWER:
		return
	set_digest_drawer_open(not _digest_drawer_open)


func close_digest_drawer() -> void:
	set_digest_drawer_open(false)


func set_digest_drawer_open(open: bool) -> void:
	if open and _scope == Scope.OFF: return
	if _digest_drawer_open == open:
		return
	_digest_drawer_open = open
	if open:
		clear_interaction(false)
	_sync_scope()
	_fit()
	settings_visibility_changed.emit(settings_blocks_input())


func _mobile_uses_toolbar() -> bool:
	if not is_mobile_chrome():
		return false
	if _mobile_solution == null and size.x > 0.0 and size.y > 0.0:
		_resolve_mobile_solution()
	return _mobile_solution != null and _mobile_solution.show_toolbar


func _viewport_stretch_vec2() -> Vector2:
	if not is_inside_tree():
		return Vector2.ONE
	var vp := get_viewport()
	if vp == null:
		return Vector2.ONE
	var s := vp.get_stretch_transform().get_scale().abs()
	return s if s.x > 0.05 and s.y > 0.05 else Vector2.ONE


func _resolve_mobile_solution() -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		_mobile_metrics = null
		_mobile_solution = null
		_mobile_safe_local = Rect2()
		return
	var stretch := _viewport_stretch_vec2()
	var global_rect := get_global_transform_with_canvas() * Rect2(Vector2.ZERO, size)
	var window_pixels := Rect2(global_rect.position * stretch, global_rect.size * stretch)
	_mobile_metrics = _mobile_profile.resolve_metrics(window_pixels)
	var safe_global := Rect2(_mobile_metrics.safe_rect_px.position / stretch, _mobile_metrics.safe_rect_px.size / stretch)
	_mobile_safe_local = Rect2(safe_global.position - global_rect.position, safe_global.size)
	var own_vis := _scope in [Scope.BOTH, Scope.OWN]
	var three_col := _workspace_layout == RocoEdgeMobileLayoutSolver.LayoutMode.THREE_COLUMN
	var rival_vis := (_scope in [Scope.BOTH, Scope.RIVAL]) if three_col else (_scope in [Scope.BOTH, Scope.RIVAL] or _uses_footer_space())
	_mobile_solution = RocoEdgeMobileLayoutSolver.solve(
		_mobile_metrics.safe_rect_px,
		_mobile_metrics.density,
		_mobile_metrics.short_side_dp,
		own_vis,
		rival_vis,
		_right,
		_log_first,
		_workspace_layout,
		false
	)
	if _mobile_solution.digest_mode != RocoEdgeMobileLayoutSolver.DigestMode.DRAWER:
		_digest_drawer_open = false


func _resolve_desktop_solution() -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		_desktop_solution = null
		return
	var stretch := _viewport_stretch_vec2()
	var global_rect := get_global_transform_with_canvas() * Rect2(Vector2.ZERO, size)
	var window_pixels := Rect2(global_rect.position * stretch, global_rect.size * stretch)
	var own_vis := _scope in [Scope.BOTH, Scope.OWN]
	var three_col := _workspace_layout == RocoEdgeMobileLayoutSolver.LayoutMode.THREE_COLUMN
	var rival_vis := (_scope in [Scope.BOTH, Scope.RIVAL]) if three_col else (_scope in [Scope.BOTH, Scope.RIVAL] or _uses_footer_space())
	_desktop_solution = RocoEdgeMobileLayoutSolver.solve(
		window_pixels,
		1.0,
		1080.0,
		own_vis,
		rival_vis,
		_right,
		_log_first,
		_workspace_layout,
		true
	)
	if _desktop_solution.digest_mode != RocoEdgeMobileLayoutSolver.DigestMode.DRAWER:
		_digest_drawer_open = false


func _apply_own_grid(columns: int, native_size: Vector2, v_separation: int) -> void:
	var own_panel := $Layout/OwnPanel as Control
	var own_roster := $Layout/OwnPanel/Roster as GridContainer
	var own_error := $Layout/OwnPanel/Error as Control
	own_panel.size = native_size
	if own_roster.columns != columns:
		own_roster.columns = columns
	own_roster.add_theme_constant_override("v_separation", v_separation)
	own_roster.size = native_size - Vector2(12.0, 12.0)
	own_error.size = Vector2(maxf(0.0, native_size.x - 16.0), maxf(0.0, native_size.y - 12.0))


func _apply_rival_grid(columns: int, native_size: Vector2, v_separation: int) -> void:
	var rival_panel := $Layout/RivalPanel as Control
	var rival_roster := $Layout/RivalPanel/Roster as GridContainer
	var rival_error := $Layout/RivalPanel/Error as Control
	rival_panel.size = native_size
	if rival_roster.columns != columns:
		rival_roster.columns = columns
	rival_roster.add_theme_constant_override("v_separation", v_separation)
	rival_roster.size = native_size - Vector2(12.0, 12.0)
	rival_error.size = Vector2(maxf(0.0, native_size.x - 16.0), maxf(0.0, native_size.y - 12.0))


func is_mobile_chrome() -> bool:
	return not RocoEdgeInspectorPlatform.uses_desktop(inspector_presentation)


func _geometry() -> Control:
	var root: Control = $Geometry/Mobile if is_mobile_chrome() else $Geometry
	if _uses_footer_space():
		return root.get_node("Both" if _scope in [Scope.BOTH, Scope.OWN] else "Footer") as Control
	return root.get_node(["Both", "Own", "Footer", "Off"][_scope]) as Control


func _fit() -> void:
	if _layout == null or size.x <= 0 or size.y <= 0: return
	var mobile := is_mobile_chrome()
	if mobile:
		_fit_mobile()
		return
	if _uses_desktop_solver():
		_fit_desktop_solved()
		return
	var geometry := _geometry()
	var bounds := geometry.get_node("Right" if _right else "Left") as Control
	var menu_bounds := bounds.get_node("Menus/" + SETTINGS_MENU_NODES[_settings_page]) as Control
	if size.is_equal_approx(_fitted_size) and bounds == _fitted_bounds and menu_bounds == _fitted_menu_bounds and _log_first == _fitted_log_first and mobile == _fitted_mobile and _workspace_layout == _fitted_workspace_layout and _desktop_solution == null:
		_fit_settings_modal()
		return
	_fitted_size = size
	_fitted_bounds = bounds
	_fitted_menu_bounds = menu_bounds
	_fitted_log_first = _log_first
	_fitted_mobile = false
	_fitted_workspace_layout = _workspace_layout
	_fitted_mobile_sig = ""
	_fitted_desktop_solved_sig = ""
	_mobile_solution = null
	_desktop_solution = null
	_mobile_metrics = null
	_mobile_safe_local = Rect2(Vector2.ZERO, size)
	_digest_drawer_open = false
	_fitted_digest_drawer = false
	clear_interaction(false)
	_apply_own_grid(2, Vector2(RocoEdgeMobileLayoutSolver.OWN_2X3_W, RocoEdgeMobileLayoutSolver.OWN_2X3_H), int(RocoEdgeMobileLayoutSolver.OWN_V_GAP))
	_apply_rival_grid(6, Vector2(RocoEdgeMobileLayoutSolver.MAIN_W, RocoEdgeMobileLayoutSolver.FOOTER_H), 0)
	($Layout/SettingsPanel as Control).z_index = 0
	_digest_panel.z_index = 0
	$Layout/DigestDrawerShield.hide()
	$Layout/DigestDrawerToggle.hide()
	$Layout/DigestPanel/Header/CloseDrawer.hide()
	_companion_panel.hide()
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.set_click_details(false)
	_tooltip.set_mobile_dp_scale(0.0)
	var bindings: Array[GeometryBinding] = [
		GeometryBinding.new("StageBounds", "Stage"),
		GeometryBinding.new("SettingsButton", "Corner"),
		GeometryBinding.new("InlineTools", "InlineTools"),
		GeometryBinding.new("SettingsPanel", "Menus/Directory"),
		GeometryBinding.new("QuickBar", "Toolbar"),
	]
	for binding: GeometryBinding in bindings:
		var target := _layout.get_node(binding.target_path) as Control
		var source := bounds.get_node(binding.source_path) as Control
		target.position = source.position
		target.size = source.size
	var rival_slot := bounds.get_node("Rival") as Control
	$Layout/RivalPanel.position = rival_slot.position
	$Layout/RivalPanel.scale = Vector2.ONE * rival_slot.size.x / $Layout/RivalPanel.size.x if rival_slot.size.x > 0 and $Layout/RivalPanel.size.x > 0 else Vector2.ONE
	_fit_toolbar()
	# The side column owns two authored slots: our roster and the compact digest.
	# The persisted order selects which slot is above the other; the settings
	# entry stays at the column's bottom.
	var side_visible := _scope in [Scope.BOTH, Scope.OWN]
	var own_slot: Control = null
	var log_slot: Control = null
	if side_visible:
		if DIGEST_VISIBLE:
			own_slot = bounds.get_node("OwnSwapped" if _log_first else "Own") as Control
			log_slot = bounds.get_node("LogSwapped" if _log_first else "Log") as Control
		else:
			own_slot = bounds.get_node("Own") as Control
	else:
		own_slot = bounds.get_node("Own") as Control
	$Layout/OwnPanel.position = own_slot.position
	$Layout/OwnPanel.scale = Vector2.ONE * own_slot.size.x / $Layout/OwnPanel.size.x if own_slot.size.x > 0 else Vector2.ONE
	if log_slot != null:
		_digest_design_rect = Rect2(log_slot.position, log_slot.size)
		_digest_drawer_mode = false
		_digest_panel.scale = Vector2.ONE
		_digest_panel.position = log_slot.position
		_digest_panel.size = log_slot.size
	else:
		_digest_design_rect = Rect2()
		_digest_drawer_mode = false
	($Layout/DigestPanel/TimelineScroll as Control).size.y = minf(
		_authored_timeline_height, maxf(0.0, _digest_panel.size.y - 46.0))
	_digest_panel.visible = DIGEST_VISIBLE and side_visible
	var design_size := geometry.size
	_layout.size = design_size
	var factor := minf(size.x / design_size.x, size.y / design_size.y)
	factor = maxf(factor, 0.001)
	_layout.scale = Vector2.ONE * factor
	_layout.position = (size - design_size * factor) / 2.0
	var full_local_origin := -_layout.position / factor
	var full_local_size := size / factor
	($Layout/SettingsShield as Control).position = full_local_origin
	($Layout/SettingsShield as Control).size = full_local_size
	_fit_digest_panel()
	_fit_settings_modal()
	_sync_pixel_rendering()
	_sync_docked_detail_after_layout()
	layout_changed.emit()


func _fit_desktop_solved() -> void:
	_resolve_desktop_solution()
	if _desktop_solution == null:
		return
	var sol := _desktop_solution
	var sig := "%s|%d|%d|%d|%s|%s|%s|%s|%s" % [
		size, _workspace_layout, _scope, _settings_page, _uses_footer_space(), _right, _log_first, _digest_drawer_open, sol.design_size,
	]
	if sig == _fitted_desktop_solved_sig and not _fitted_mobile and _digest_drawer_open == _fitted_digest_drawer:
		_fit_settings_modal()
		return
	_fitted_size = size
	_fitted_bounds = null
	_fitted_menu_bounds = null
	_fitted_log_first = _log_first
	_fitted_mobile = false
	_fitted_workspace_layout = _workspace_layout
	_fitted_digest_drawer = _digest_drawer_open
	_fitted_mobile_sig = ""
	_fitted_desktop_solved_sig = sig
	_mobile_solution = null
	_mobile_metrics = null
	_mobile_safe_local = Rect2(Vector2.ZERO, size)
	clear_interaction(false)
	_tooltip.set_mobile_dp_scale(0.0)
	_apply_solved_layout(sol, Rect2(Vector2.ZERO, size), false)
	_fit_settings_modal()
	_sync_pixel_rendering()
	layout_changed.emit()


func _fit_mobile() -> void:
	_resolve_mobile_solution()
	if _mobile_solution == null or _mobile_metrics == null:
		return
	var sol := _mobile_solution
	var metrics := _mobile_metrics
	var sig := "%s|%s|%d|%d|%d|%s|%s|%s|%s|%s|%s" % [
		size, _mobile_safe_local, _workspace_layout, _scope, _settings_page, _uses_footer_space(), _right, _log_first, _digest_drawer_open,
		metrics.density, sol.design_size,
	]
	if sig == _fitted_mobile_sig and _fitted_mobile and _digest_drawer_open == _fitted_digest_drawer:
		_fit_settings_modal()
		return
	_fitted_size = size
	_fitted_bounds = null
	_fitted_menu_bounds = null
	_fitted_log_first = _log_first
	_fitted_mobile = true
	_fitted_workspace_layout = _workspace_layout
	_fitted_digest_drawer = _digest_drawer_open
	_fitted_mobile_sig = sig
	_fitted_desktop_solved_sig = ""
	_desktop_solution = null
	clear_interaction(false)
	_apply_solved_layout(sol, _mobile_safe_local, true)
	_fit_settings_modal()

	# Tap tooltips render at a comfortable physical dp scale without swelling
	# into a billboard on high-density phones. The tooltip scene is authored at
	# desktop 16px body / 440px max width (~1.45x mobile dp), so scale by 0.68x
	# dp_to_canvas and cap cleanly against the safe canvas bounds.
	var stretch := _viewport_stretch_vec2()
	var dp_to_canvas := metrics.density / stretch.x
	var max_tip_scale := minf(
		(_mobile_safe_local.size.x * 0.38) / RocoEdgeCombatInspectorTooltip.DESKTOP_MAX_WIDTH,
		(_mobile_safe_local.size.y * 0.65) / 360.0
	)
	var tooltip_scale := clampf(dp_to_canvas * 0.68, 0.95, maxf(0.95, max_tip_scale))
	_tooltip.set_mobile_dp_scale(tooltip_scale)
	_sync_pixel_rendering()
	layout_changed.emit()


func _apply_solved_layout(sol: RocoEdgeMobileLayoutSolver.Solution, safe_local: Rect2, mobile: bool) -> void:
	var own_vis := _scope in [Scope.BOTH, Scope.OWN]
	var footer_active := _uses_footer_space()
	var three_col := sol.aspect_tier == RocoEdgeMobileLayoutSolver.AspectTier.THREE_COLUMN
	var rival_vis := (_scope in [Scope.BOTH, Scope.RIVAL]) if three_col else (_scope in [Scope.BOTH, Scope.RIVAL] or footer_active)
	var any_roster := own_vis or (_scope == Scope.RIVAL)
	var has_toolbar_row := sol.show_toolbar and rival_vis

	var stage_bounds := $Layout/StageBounds as Control
	stage_bounds.position = sol.stage_rect.position
	stage_bounds.size = sol.stage_rect.size
	($Layout/InlineTools as Control).position = Vector2.ZERO
	($Layout/InlineTools as Control).size = Vector2.ZERO
	var settings_btn := $Layout/SettingsButton as Control
	if mobile:
		settings_btn.position = Vector2.ZERO
		settings_btn.size = Vector2.ZERO
	else:
		settings_btn.position = sol.settings_button_rect.position
		settings_btn.size = sol.settings_button_rect.size

	_apply_rival_grid(sol.rival_columns, sol.rival_native_size, sol.rival_v_separation)
	var rival_panel := $Layout/RivalPanel as Control
	var rival_scale := 1.0
	if sol.rival_rect.size.x > 0.0 and sol.rival_rect.size.y > 0.0 and sol.rival_native_size.x > 0.0 and sol.rival_native_size.y > 0.0:
		rival_scale = minf(sol.rival_rect.size.x / sol.rival_native_size.x, sol.rival_rect.size.y / sol.rival_native_size.y)
	rival_panel.scale = Vector2.ONE * rival_scale
	rival_panel.position = Vector2(
		sol.rival_rect.position.x + maxf(0.0, sol.rival_rect.size.x - sol.rival_native_size.x * rival_scale) * 0.5,
		sol.rival_rect.position.y
	)

	var settings_panel := $Layout/SettingsPanel as Control
	settings_panel.z_index = 25 if three_col else 0
	settings_panel.position = sol.settings_panel_rect.position
	settings_panel.size = sol.settings_panel_rect.size

	if sol.show_toolbar:
		var quick_bar := $Layout/QuickBar as Control
		quick_bar.position = sol.toolbar_rect.position
		quick_bar.size = sol.toolbar_rect.size
		_fit_toolbar()
		$Layout/QuickBar/DigestDrawer.visible = DIGEST_VISIBLE and sol.digest_mode == RocoEdgeMobileLayoutSolver.DigestMode.DRAWER and _scope != Scope.OFF
		$Layout/QuickBar/DigestDrawer.set_pressed_no_signal(_digest_drawer_open)

	_apply_own_grid(sol.own_columns, sol.own_native_size, sol.own_v_separation)
	var own_panel := $Layout/OwnPanel as Control
	var own_scale := 1.0
	if own_vis and sol.own_rect.size.x > 0.0 and sol.own_rect.size.y > 0.0 and sol.own_native_size.x > 0.0 and sol.own_native_size.y > 0.0:
		own_scale = minf(sol.own_rect.size.x / sol.own_native_size.x, sol.own_rect.size.y / sol.own_native_size.y)
	own_panel.scale = Vector2.ONE * own_scale
	own_panel.position = Vector2(
		sol.own_rect.position.x + maxf(0.0, sol.own_rect.size.x - sol.own_native_size.x * own_scale) * 0.5,
		sol.own_rect.position.y
	)

	var drawer_mode := sol.digest_mode == RocoEdgeMobileLayoutSolver.DigestMode.DRAWER
	_digest_drawer_mode = drawer_mode
	if drawer_mode:
		_digest_panel.z_index = 21
		_digest_design_rect = sol.drawer_rect
		_digest_panel.scale = Vector2.ONE
		_digest_panel.position = sol.drawer_rect.position
		_digest_panel.size = sol.drawer_rect.size
		_digest_panel.visible = DIGEST_VISIBLE and _digest_drawer_open
		$Layout/DigestDrawerShield.visible = DIGEST_VISIBLE and _digest_drawer_open
		$Layout/DigestPanel/Header/CloseDrawer.visible = true
		var toggle_btn := $Layout/DigestDrawerToggle as Button
		toggle_btn.position = sol.drawer_toggle_rect.position
		toggle_btn.size = sol.drawer_toggle_rect.size
		toggle_btn.visible = DIGEST_VISIBLE and not has_toolbar_row and _scope != Scope.OFF
		toggle_btn.set_pressed_no_signal(_digest_drawer_open)
	else:
		_digest_panel.z_index = 0
		_digest_design_rect = sol.log_rect
		_digest_panel.scale = Vector2.ONE
		_digest_panel.position = sol.log_rect.position
		_digest_panel.size = sol.log_rect.size
		_digest_panel.visible = DIGEST_VISIBLE and (any_roster if three_col else own_vis)
		$Layout/DigestDrawerShield.visible = false
		$Layout/DigestDrawerToggle.visible = false
		$Layout/DigestPanel/Header/CloseDrawer.visible = false
	var show_companion := sol.show_companion and (any_roster if three_col else own_vis) and sol.companion_rect.has_area()
	_companion_panel.visible = show_companion
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.set_click_details((not mobile) and show_companion)
	if show_companion:
		_companion_panel.position = sol.companion_rect.position
		_companion_panel.size = sol.companion_rect.size
		_sync_companion_tab()

	($Layout/DigestPanel/TimelineScroll as Control).size.y = minf(
		maxf(_authored_timeline_height, _digest_panel.size.y - 46.0) if drawer_mode else _authored_timeline_height,
		maxf(0.0, _digest_panel.size.y - 46.0)
	)

	var design_size := sol.design_size
	var factor := minf(safe_local.size.x / design_size.x, safe_local.size.y / design_size.y)
	factor = maxf(factor, 0.001)
	_layout.size = design_size
	_layout.scale = Vector2.ONE * factor
	_layout.position = safe_local.position + (safe_local.size - design_size * factor) / 2.0

	# Backdrops span the full physical viewport even when safe-area insets apply.
	var full_local_origin := -_layout.position / factor
	var full_local_size := size / factor
	($Layout/SettingsShield as Control).position = full_local_origin
	($Layout/SettingsShield as Control).size = full_local_size
	($Layout/DigestDrawerShield as Control).position = full_local_origin
	($Layout/DigestDrawerShield as Control).size = full_local_size
	_sync_scope_toolbar_visibility(sol, rival_vis, footer_active)
	_fit_digest_panel()
	_sync_docked_detail_after_layout()


## Renders SettingsModal at crisp native physical pixels on desktop (1:1 at
## 720p-1080p, integer/half-step HiDPI above) and independent physical dp on
## mobile, decoupled from `_layout.scale` and snapped to exact physical pixels.
## Renders DigestPanel's inner text surfaces (`Header`, `TimelineText`, `Scroll/Text`)
## at crisp native physical pixels (1:1 at 720p-1080p, 1.5x/2.0x HiDPI above),
## decoupled from `_layout.scale` and snapped to exact physical pixels while keeping
## `DigestPanel` itself at authored design geometry.
func _fit_digest_panel() -> void:
	if _layout == null or _digest_panel == null or not _digest_design_rect.has_area():
		return
	var header := $Layout/DigestPanel/Header as Control
	var timeline_scroll := $Layout/DigestPanel/TimelineScroll as Control
	var digest_scroll := $Layout/DigestPanel/Scroll as Control
	var digest_text := $Layout/DigestPanel/Scroll/Text as RichTextLabel
	var timeline_text := $Layout/DigestPanel/TimelineScroll/TimelineText as RichTextLabel
	var title_label := $Layout/DigestPanel/Header/Title as Label
	var jump_btn := $Layout/DigestPanel/Header/JumpLatest as Button
	var close_btn := $Layout/DigestPanel/Header/CloseDrawer as Button
	var text_mult := 1.0
	if _text_scale == RocoEdgeCombatInspectorCell.TextScale.COMPACT:
		text_mult = 0.9
	elif _text_scale == RocoEdgeCombatInspectorCell.TextScale.LARGE:
		text_mult = 1.1
	digest_text.add_theme_font_size_override("normal_font_size", roundi(12.0 * text_mult))
	timeline_text.add_theme_font_size_override("normal_font_size", roundi(10.0 * text_mult))
	title_label.add_theme_font_size_override("font_size", roundi(12.0 * text_mult))
	jump_btn.add_theme_font_size_override("font_size", roundi(11.0 * text_mult))
	close_btn.add_theme_font_size_override("font_size", roundi(11.0 * text_mult))
	var filter_mode := CanvasItem.TEXTURE_FILTER_NEAREST if _crisp_pixel_text else CanvasItem.TEXTURE_FILTER_PARENT_NODE
	for target: Control in [digest_text, timeline_text, title_label, jump_btn, close_btn]:
		target.texture_filter = filter_mode
	var factor := _layout.scale.x
	var reset_inner := func() -> void:
		for child: Control in [digest_text, timeline_text]:
			child.scale = Vector2.ONE
			child.set_anchors_preset(Control.PRESET_FULL_RECT)
			child.offset_left = 0.0
			child.offset_top = 0.0
			child.offset_right = 0.0
			child.offset_bottom = 0.0
		header.scale = Vector2.ONE
		header.anchor_left = 0.0
		header.anchor_top = 0.0
		header.anchor_right = 1.0
		header.anchor_bottom = 0.0
		header.offset_left = 8.0
		header.offset_top = 6.0
		header.offset_right = -8.0
		header.offset_bottom = 34.0
	if not _crisp_pixel_text or factor <= 0.0005 or size.x <= 0.0 or size.y <= 0.0:
		reset_inner.call()
		return
	var vp := get_viewport()
	var vp_xform: Transform2D = vp.get_final_transform() if vp != null else Transform2D.IDENTITY
	var stretch_vec := vp_xform.get_scale().abs()
	var stretch := stretch_vec.x if stretch_vec.x > 0.05 else 1.0
	var phys_xform := vp_xform * get_global_transform_with_canvas()
	var safe_phys_size := ((phys_xform * size) - (phys_xform * Vector2.ZERO)).abs()
	var phys_scale := 1.0
	var mobile := is_mobile_chrome()
	if mobile and _mobile_metrics != null:
		phys_scale = maxf(1.0, _mobile_metrics.density)
	elif safe_phys_size.x >= 3200.0 and safe_phys_size.y >= 1900.0:
		phys_scale = 2.0
	elif safe_phys_size.x >= 2200.0 and safe_phys_size.y >= 1350.0:
		phys_scale = 1.5
	var canvas_scale := phys_scale / stretch
	var inv_scale := canvas_scale / factor
	var digest_phys_w := _digest_panel.size.x * factor * stretch
	if digest_phys_w < 180.0 or _digest_panel.size.y * factor * stretch < 80.0:
		reset_inner.call()
		return
	if mobile and digest_phys_w / phys_scale < 220.0:
		phys_scale = maxf(1.0, digest_phys_w / 220.0)
		canvas_scale = phys_scale / stretch
		inv_scale = canvas_scale / factor
	var snap_child := func(parent: Control, child: Control, local_rect: Rect2) -> void:
		if local_rect.size.x <= 0.0 or local_rect.size.y <= 0.0:
			return
		var parent_phys := vp_xform * parent.get_global_transform_with_canvas()
		var p0 := (parent_phys * local_rect.position).round()
		var p1 := (parent_phys * local_rect.end).round()
		var phys_sz := (p1 - p0).max(Vector2(1.0, 1.0))
		child.anchor_left = 0.0
		child.anchor_top = 0.0
		child.anchor_right = 0.0
		child.anchor_bottom = 0.0
		child.oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
		child.scale = Vector2.ONE * inv_scale
		child.size = (phys_sz / phys_scale).round()
		child.position = parent_phys.affine_inverse() * p0
	var scroll_local := Rect2(Vector2.ZERO, digest_scroll.size)
	var timeline_local := Rect2(Vector2.ZERO, timeline_scroll.size)
	var header_local := Rect2(8.0, 6.0, maxf(0.0, _digest_panel.size.x - 16.0), 28.0)
	snap_child.call(digest_scroll, digest_text, scroll_local)
	snap_child.call(timeline_scroll, timeline_text, timeline_local)
	snap_child.call(_digest_panel, header, header_local)


func _fit_settings_modal() -> void:
	if _layout == null or size.x <= 0.0 or size.y <= 0.0:
		return
	var factor := _layout.scale.x
	if factor <= 0.0005:
		return
	var vp := get_viewport()
	var vp_xform: Transform2D = vp.get_final_transform() if vp != null else Transform2D.IDENTITY
	var stretch_vec := vp_xform.get_scale().abs()
	var stretch := stretch_vec.x if stretch_vec.x > 0.05 else 1.0
	var phys_xform := vp_xform * get_global_transform_with_canvas()
	var mobile := is_mobile_chrome()
	var safe_local := _mobile_safe_local if (mobile and _mobile_safe_local.has_area()) else Rect2(Vector2.ZERO, size)
	if vp != null and not mobile:
		var vp_vis := vp.get_visible_rect()
		if vp_vis.has_area():
			var inv_global := get_global_transform_with_canvas().affine_inverse()
			var vis_local := Rect2(inv_global * vp_vis.position, (inv_global * vp_vis.end) - (inv_global * vp_vis.position)).abs()
			var clipped := safe_local.intersection(vis_local)
			if clipped.size.x >= 64.0 and clipped.size.y >= 64.0:
				safe_local = clipped
	var safe_phys_origin := phys_xform * safe_local.position
	var safe_phys_end := phys_xform * safe_local.end
	var safe_phys_size := (safe_phys_end - safe_phys_origin).abs()
	if safe_phys_size.x < 64.0 or safe_phys_size.y < 64.0:
		return
	var modal_logical := Vector2.ZERO
	var phys_scale := 1.0
	if mobile and _mobile_metrics != null:
		var density := maxf(0.5, _mobile_metrics.density)
		var safe_w_dp := safe_phys_size.x / density
		var safe_h_dp := safe_phys_size.y / density
		modal_logical = Vector2(
			clampf(safe_w_dp * 0.90, 880.0, 1080.0),
			clampf(safe_h_dp * 0.90, 680.0, 780.0)
		).round()
		phys_scale = minf(
			density,
			minf((safe_phys_size.x * 0.92) / modal_logical.x, (safe_phys_size.y * 0.92) / modal_logical.y)
		)
	else:
		if safe_phys_size.x >= 3200.0 and safe_phys_size.y >= 1900.0:
			phys_scale = 2.0
		elif safe_phys_size.x >= 2200.0 and safe_phys_size.y >= 1350.0:
			phys_scale = 1.5
		else:
			phys_scale = 1.0
		var avail_w := (safe_phys_size.x / phys_scale) * 0.90
		var avail_h := (safe_phys_size.y / phys_scale) * 0.90
		modal_logical = Vector2(
			clampf(avail_w, 920.0, 1180.0),
			clampf(avail_h, 620.0, 840.0)
		).round()
		var max_fit_scale := minf(
			(safe_phys_size.x * 0.94) / modal_logical.x,
			(safe_phys_size.y * 0.94) / modal_logical.y
		)
		if phys_scale > max_fit_scale:
			phys_scale = maxf(0.25, max_fit_scale)
	var modal := $Layout/SettingsModal as Control
	modal.oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
	modal.clip_contents = true
	modal.size = modal_logical
	var canvas_scale := phys_scale / stretch
	modal.scale = Vector2.ONE * (canvas_scale / factor)
	var modal_phys_size := modal_logical * phys_scale
	var modal_phys_pos := (safe_phys_origin + (safe_phys_size - modal_phys_size) * 0.5).round()
	var modal_canvas_pos := phys_xform.affine_inverse() * modal_phys_pos
	modal.position = (modal_canvas_pos - _layout.position) / factor


func _sync_scope_toolbar_visibility(sol: RocoEdgeMobileLayoutSolver.Solution, rival_vis: bool, footer_active: bool) -> void:
	if sol == null:
		return
	var three_col := sol.aspect_tier == RocoEdgeMobileLayoutSolver.AspectTier.THREE_COLUMN
	var any_roster := _scope in [Scope.BOTH, Scope.OWN, Scope.RIVAL]
	var toolbar_shown := sol.show_toolbar and (rival_vis or footer_active)
	var companion_shown := sol.show_companion and (any_roster if three_col else (_scope in [Scope.BOTH, Scope.OWN])) and sol.companion_rect.has_area()
	$Layout/QuickBar.visible = toolbar_shown
	_sync_mobile_scope_actions()
	_tools.set_inline_visible(toolbar_shown or companion_shown)
	if _directory_tools != null:
		_directory_tools.set_inline_visible((toolbar_shown or (three_col and not is_mobile_chrome())) and footer_active)


func _viewport_stretch() -> float:
	if not is_inside_tree(): return 1.0
	var vp := get_viewport()
	if vp == null: return 1.0
	var s := vp.get_final_transform().get_scale().x
	return s if s > 0.05 else 1.0


var _pixel_sync_queued := false


func _sync_pixel_rendering() -> void:
	if not is_node_ready(): return
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.sync_pixel_text()
	_tooltip.set_pixel_stretch(_viewport_stretch())
	_fit_digest_panel()
	_fit_settings_modal()
	if not _pixel_sync_queued:
		_pixel_sync_queued = true
		call_deferred("_sync_pixel_rendering_deferred")


func _sync_pixel_rendering_deferred() -> void:
	_pixel_sync_queued = false
	if not is_node_ready() or not is_inside_tree(): return
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.sync_pixel_text()
	_fit_digest_panel()


func stage_rect() -> Rect2:
	return $Layout/StageBounds.get_global_rect()


func show_snapshots(own: RocoEdgeCombatInspectorSnapshot, rival: RocoEdgeCombatInspectorSnapshot) -> void:
	if not _apply_snapshots(own, rival):
		return
	_digest_view.set_snapshots(own, rival)
	_digest_view.render_if_active()


## Snapshot and log arrive from the same read. Apply both before one digest
## render instead of rebuilding the transcript once for the roster and again for
## the log; a roster-only change still re-resolves its portraits exactly once.
func show_combat_state(
	own: RocoEdgeCombatInspectorSnapshot,
	rival: RocoEdgeCombatInspectorSnapshot,
	book: RocoEdgeCombatLogDisplayBook
) -> void:
	if _apply_snapshots(own, rival):
		_digest_view.show_frame(own, rival, book)
	else:
		_digest_view.show_combat_log(book)


## Applies the inspector-owned snapshot state. Returns false when the same
## immutable sources are already installed (HP/PP media receipts allocate new
## snapshots only when the read actually changed).
func _apply_snapshots(own: RocoEdgeCombatInspectorSnapshot, rival: RocoEdgeCombatInspectorSnapshot) -> bool:
	if _snapshots_applied and own == _own_snapshot and rival == _rival_snapshot: return false
	# Layout changes only expose the already-bound roster. New immutable sources
	# invalidate the panel that consumes them, including a hidden footer source.
	if own != _own_snapshot:
		_own_roster_dirty = true
		if _footer_own: _footer_roster_dirty = true
	if rival != _rival_snapshot and not _footer_own:
		_footer_roster_dirty = true
	var has_snapshot := own != null or rival != null
	if has_snapshot != _has_snapshot:
		_own_roster_dirty = true
		_footer_roster_dirty = true
	_snapshots_applied = true
	_own_snapshot = own
	_rival_snapshot = rival
	_has_snapshot = has_snapshot
	_diagnostics.roster(own, true)
	_diagnostics.roster(rival, false)
	# Hidden panels retain the latest immutable source, not freshly bound controls.
	_refresh_visible_rosters()
	return true


func _refresh_visible_rosters() -> void:
	if not is_visible_in_tree(): return
	if _scope in [Scope.BOTH, Scope.OWN] and _own_roster_dirty:
		_bind_roster(_own_snapshot, _own_cells, $Layout/OwnPanel, true)
		_own_roster_dirty = false
	if _scope in [Scope.BOTH, Scope.RIVAL]: _bind_footer()


func _bind_roster(snapshot: RocoEdgeCombatInspectorSnapshot, cells: Array[RocoEdgeCombatInspectorCell], panel: Control, own_source: bool) -> void:
	var failed := snapshot != null and snapshot.state() == RocoEdgeCombatInspectorSnapshot.FAILED
	panel.get_node("Error").visible = failed
	panel.get_node("Error").text = snapshot.error_message() if failed else ""
	panel.get_node("Roster").visible = not failed and (_has_snapshot or persistent_regions)
	var slots: Array[RocoEdgeCombatInspectorSlot] = []
	if snapshot != null:
		slots.assign(snapshot.slots())
	var active_index := -1
	for index: int in range(slots.size()):
		if slots[index].is_active():
			active_index = index
			break
	for index in range(cells.size()):
		var slot := slots[index] if index < slots.size() else null
		if cells[index] == _docked_cell and _has_docked_detail:
			var previous := cells[index].current_pet()
			var next := slot.pet() if slot != null else null
			if previous == null or next == null or previous.spirit_id() != next.spirit_id() or not previous.same_section(next, RocoEdgeCombatInspectorPet.IDENTITY):
				_clear_docked_detail()
				clear_interaction(false)
		cells[index].set_own_side(own_source)
		cells[index].show_slot(slot)
		var overrides: Dictionary[int, int] = {}
		var active_pet: RocoEdgeCombatInspectorPet = slot.pet() if slot != null else null
		if (
			own_source
			and index == active_index
			and active_pet != null
			and slot.position() == _replay_skill_pp_owner_position
			and active_pet.spirit_id() == _replay_skill_pp_owner_spirit_id
		):
			overrides = _replay_skill_pp
		cells[index].show_replay_skill_pp(overrides)
		if cells[index] == _docked_cell and _has_docked_detail:
			_refresh_docked_detail_from_cell()
	HealerView.sync_roster_emphasis(_own_healers if own_source else _rival_healers)


func clear() -> void:
	clear_interaction()
	close_digest_drawer()
	_clear_docked_detail()
	_replay_skill_pp.clear()
	_replay_skill_pp_owner_position = 0
	_replay_skill_pp_owner_spirit_id = 0
	show_snapshots(null, null)
	_footer_bound_snapshot = null
	_digest_view.clear()
	# Teardown releases the outgoing pet bindings even in a hidden scope.
	for cell in _own_cells + _rival_cells: cell.clear()


## The compact log outside the game canvas reads the same typed display book as
## the in-game log; the delegated digest role owns its own presentation.
func show_combat_log(book: RocoEdgeCombatLogDisplayBook) -> void:
	_digest_view.show_combat_log(book)


func set_replay_frame(frame: RocoEdgeReplayStageView) -> void:
	_digest_view.set_replay_frame(frame)


## Replay-only: the stage already committed these PP values for its simulated
## click on the identified own active pet, so only that cell paints them.
func set_replay_skill_pp(
	overrides: Dictionary[int, int], owner_position: int, owner_spirit_id: int
) -> void:
	var copy: Dictionary[int, int] = {}
	copy.assign(overrides)
	_replay_skill_pp = copy
	_replay_skill_pp_owner_position = owner_position
	_replay_skill_pp_owner_spirit_id = owner_spirit_id
	_own_roster_dirty = true
	_footer_roster_dirty = true
	_refresh_visible_rosters()


func is_replay() -> bool:
	return _digest_view.is_replay()


func log_first() -> bool:
	return _log_first


## The More directory's order choice. Both slots are authored; this only selects
## which one is above the other and is remembered through the host preference.
func _set_log_layout(value: int) -> void:
	if not DIGEST_VISIBLE: return
	var first := value == 1
	if _log_first == first: return
	_log_first = first
	if _log_layout != null: _log_layout.select(1 if first else 0)
	clear_interaction(false)
	_fit()
	_remember_log_layout()


func _remember_log_layout() -> void:
	if not _restoring_layout and _runtime_host != null and _runtime_host.has_method("remember_tool_log_layout"):
		_runtime_host.remember_tool_log_layout(_log_first)


func cell_layout() -> RocoEdgeCombatInspectorCell.CellLayout:
	return _cell_layout


func set_cell_layout(value: int) -> void:
	var target := (
		RocoEdgeCombatInspectorCell.CellLayout.SINGLE_COLUMN
		if value == RocoEdgeCombatInspectorCell.CellLayout.SINGLE_COLUMN
		else RocoEdgeCombatInspectorCell.CellLayout.TWO_COLUMN
	)
	if _cell_layout == target: return
	_cell_layout = target
	clear_interaction(false)
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.set_cell_layout(_cell_layout)
	if _cell_layout_selector != null: _cell_layout_selector.select(_cell_layout)
	for tools: RocoEdgeQuickActions in _quick_tools():
		(tools.get_node("Menu/Content/Scroll/Actions/Display/CellLayout") as OptionButton).select(_cell_layout)
	_remember_cell_layout()


func _remember_cell_layout() -> void:
	if not _restoring_layout and _runtime_host != null and _runtime_host.has_method("remember_tool_cell_layout"):
		_runtime_host.remember_tool_cell_layout(_cell_layout)


func skill_pp_bar() -> bool:
	return _skill_pp_bar


func set_skill_pp_bar(enabled: bool) -> void:
	if _skill_pp_bar == enabled: return
	_skill_pp_bar = enabled
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.set_skill_pp_bar(_skill_pp_bar)


func inspector_marks_visible() -> bool:
	return _inspector_marks_visible


func set_inspector_marks_visible(enabled: bool) -> void:
	if _inspector_marks_visible == enabled: return
	_inspector_marks_visible = enabled
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.set_marks_visible(_inspector_marks_visible)


func set_inspector_mark_display_preferences(hidden_ids: PackedStringArray) -> void:
	_inspector_hidden_mark_ids = hidden_ids
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.set_mark_display_preferences(_inspector_hidden_mark_ids)


func skill_font_weight() -> int:
	return _skill_font_weight


func text_scale() -> int:
	return _text_scale


func crisp_pixel_text() -> bool:
	return _crisp_pixel_text


func startup_window() -> int:
	return _startup_window


func set_display_clarity(weight: int, scale_choice: int, crisp: bool, window_mode: int) -> void:
	_skill_font_weight = clampi(weight, RocoEdgeCombatInspectorCell.SkillFontWeight.REGULAR, RocoEdgeCombatInspectorCell.SkillFontWeight.BOLD)
	_text_scale = clampi(scale_choice, RocoEdgeCombatInspectorCell.TextScale.COMPACT, RocoEdgeCombatInspectorCell.TextScale.LARGE)
	_crisp_pixel_text = crisp
	_startup_window = clampi(window_mode, RocoEdgeWindowSizing.StartupMode.AUTO, RocoEdgeWindowSizing.StartupMode.MAXIMIZED)
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.set_display_clarity(_skill_font_weight, _text_scale, _crisp_pixel_text)
	if is_node_ready():
		_tooltip.set_crisp_pixel_enabled(_crisp_pixel_text)
		_fit_digest_panel()


func _apply_startup_window_mode(mode: int) -> void:
	_startup_window = clampi(mode, RocoEdgeWindowSizing.StartupMode.AUTO, RocoEdgeWindowSizing.StartupMode.MAXIMIZED)
	_startup_window_applied = true
	if is_inside_tree():
		RocoEdgeWindowSizing.apply_desktop_preference(get_window(), _startup_window)


## Explicitly picking the rival side differs from restoring a hidden footer:
## restore remembers the last viewed side, while a selection must show its label.
func select_scope(value: int) -> void:
	if _input_blocked: return
	if is_mobile_chrome() and value == Scope.RIVAL and _footer_own:
		if _scope == Scope.RIVAL:
			if _settings_open and not _inline_settings():
				_settings_return = ReturnPage.INSPECTION
				_sync_scope()
				_fit()
			cycle_footer()
			return
		_footer_own = false
		_footer_roster_dirty = true
	if value == _scope:
		_sync_mobile_scope_actions()
		return
	set_scope(value)


func set_scope(value: int) -> void:
	if value < Scope.BOTH or value > Scope.OFF: return
	if value == _scope: return
	_scope = value as Scope
	if _scope != Scope.OFF:
		_resume_scope = _scope
	# Leaving the preferences modal should reveal the newly selected roster.
	# Unrelated preference changes still return to the originating tool page.
	if _settings_open and not _inline_settings() and (is_mobile_chrome() or _scope == Scope.OFF):
		_settings_return = ReturnPage.INSPECTION
		$Layout/SettingsPanel.hide()
	var dismiss_drawer := _scope == Scope.OFF and _digest_drawer_open
	if dismiss_drawer:
		_digest_drawer_open = false
	if _has_docked_detail:
		var source_side := Scope.OWN if _docked_cell in _own_cells else Scope.RIVAL
		if _scope != Scope.BOTH and _scope != source_side:
			_clear_docked_detail()
	clear_interaction(false)
	_refresh_visible_rosters()
	_sync_scope()
	_fit()
	_sync_docked_detail_after_layout()
	if dismiss_drawer:
		settings_visibility_changed.emit(settings_blocks_input())
	scope_changed.emit(_scope)
	_remember_layout()


func _sync_scope() -> void:
	var mobile := is_mobile_chrome()
	if mobile:
		_resolve_mobile_solution()
	elif _uses_desktop_solver():
		_resolve_desktop_solution()
	else:
		_desktop_solution = null
	var active_sol := active_layout_solution()
	var three_col := active_sol != null and active_sol.aspect_tier == RocoEdgeMobileLayoutSolver.AspectTier.THREE_COLUMN
	var own_visible := _scope in [Scope.BOTH, Scope.OWN]
	var any_roster := _scope in [Scope.BOTH, Scope.OWN, Scope.RIVAL]
	var footer_active := _uses_footer_space()
	var uses_toolbar := (not mobile and not three_col) or (mobile and _mobile_uses_toolbar())
	var has_toolbar_row := uses_toolbar and (_scope in [Scope.BOTH, Scope.RIVAL] or footer_active)
	var uses_companion := active_sol != null and active_sol.show_companion and (any_roster if three_col else own_visible) and active_sol.companion_rect.has_area()
	var drawer_mode := active_sol != null and active_sol.digest_mode == RocoEdgeMobileLayoutSolver.DigestMode.DRAWER
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells:
		cell.set_touch_details(mobile)
		cell.set_click_details((not mobile) and uses_companion)
	var settings_panel_visible := _inline_settings() or (_settings_open and _settings_return != ReturnPage.INSPECTION and not three_col)
	$Layout/SettingsPanel.visible = settings_panel_visible
	if _inline_settings():
		_sync_settings_panel_chrome(three_col)
	$Layout/OwnPanel.visible = own_visible
	$Layout/OwnPanel/Roster.visible = (_has_snapshot or persistent_regions) and own_visible and not $Layout/OwnPanel/Error.visible
	$Layout/RivalPanel.visible = _scope in [Scope.BOTH, Scope.RIVAL] and (three_col or not footer_active)
	$Layout/RivalPanel/Roster.visible = (_has_snapshot or persistent_regions) and not $Layout/RivalPanel/Error.visible
	$Layout/InlineTools.hide()
	$Layout/QuickBar.visible = has_toolbar_row
	_companion_panel.visible = uses_companion
	_tools.set_inline_visible($Layout/QuickBar.visible or uses_companion)
	if _directory_tools != null: _directory_tools.set_inline_visible((uses_toolbar or (three_col and not mobile)) and footer_active)
	_refresh_inline_actions()
	$Layout/SettingsButton.visible = not mobile and not _settings_open and (_scope == Scope.OFF if three_col else _scope in [Scope.OWN, Scope.OFF])
	$Layout/SettingsButton.text = "设置与工具" if (own_visible and not three_col) else ""
	if drawer_mode:
		_digest_panel.visible = DIGEST_VISIBLE and _digest_drawer_open
		$Layout/DigestDrawerShield.visible = DIGEST_VISIBLE and _digest_drawer_open
		$Layout/DigestDrawerToggle.visible = DIGEST_VISIBLE and not has_toolbar_row and _scope != Scope.OFF
		$Layout/DigestDrawerToggle.set_pressed_no_signal(_digest_drawer_open)
		$Layout/QuickBar/DigestDrawer.visible = DIGEST_VISIBLE and has_toolbar_row and _scope != Scope.OFF
		$Layout/QuickBar/DigestDrawer.set_pressed_no_signal(_digest_drawer_open)
	else:
		_digest_panel.visible = DIGEST_VISIBLE and (any_roster if three_col else own_visible)
		$Layout/DigestDrawerShield.visible = false
		$Layout/DigestDrawerToggle.visible = false
		$Layout/QuickBar/DigestDrawer.visible = false
	if _preferences_settings != null:
		_preferences_settings.set_mobile(mobile)
		_preferences_settings.sync_display(_scope, _right, _log_first, _cell_layout, _dark_appearance, DIGEST_VISIBLE and not drawer_mode, _color_scheme)
		_preferences_settings.sync_workspace_layout(_workspace_layout, _auto_resolved_aspect_tier())
	if _directory_tools != null:
		(_directory_tools.get_node("Menu/Content/Scroll/Actions/Display/Scope") as OptionButton).select(_scope)
		(_directory_tools.get_node("Menu/Content/Scroll/Actions/Display/CellLayout") as OptionButton).select(_cell_layout)
	_digest_view.refresh_avatar_bindings()

func _bind_footer() -> void:
	var own := _scope == Scope.RIVAL and _footer_own
	var snapshot := _own_snapshot if own else _rival_snapshot
	var panel_variation := &"InspectorRosterOwn" if own else &"InspectorRosterRival"
	var rival_panel := $Layout/RivalPanel as Panel
	if rival_panel.theme_type_variation != panel_variation:
		rival_panel.theme_type_variation = panel_variation
	_digest_view.set_cell_sides(
		RocoEdgeCombatReadSideKind.MY,
		RocoEdgeCombatReadSideKind.MY if own else RocoEdgeCombatReadSideKind.RIVAL
	)
	# Scope visibility is not a source change. Compare the actual footer source
	# across hidden intervals and own/rival role changes before binding cells.
	if snapshot != _footer_bound_snapshot: _footer_roster_dirty = true
	if _footer_roster_dirty:
		_bind_roster(snapshot, _rival_cells, $Layout/RivalPanel, own)
		_footer_bound_snapshot = snapshot
		_footer_roster_dirty = false

func cycle_footer() -> void:
	if _scope != Scope.RIVAL: return
	_footer_own = not _footer_own
	if _docked_cell in _rival_cells: _clear_docked_detail()
	_footer_roster_dirty = true
	clear_interaction(false)
	_bind_footer()
	_digest_view.refresh_avatar_bindings()
	_sync_mobile_scope_actions()

func _set_placement(value: int) -> void:
	if _right == (value == 1): return
	_right = value == 1
	clear_interaction(false)
	if _settings_placement != null: _settings_placement.select(1 if _right else 0)
	if _directory_tools != null: _directory_tools.get_node("Menu/Content/Scroll/Actions/Display/Placement").select(1 if _right else 0)
	_fit()
	_remember_layout()


func _collapse() -> void:
	set_scope(Scope.RIVAL if _scope in [Scope.BOTH, Scope.OWN] else Scope.BOTH)


func _request_tooltip(title: String, body: String, anchor: Rect2, cell: RocoEdgeCombatInspectorCell) -> void:
	if not _roster_details_enabled or _input_blocked or not is_visible_in_tree():
		if is_instance_valid(cell): cell.clear_interaction()
		return
	_tip_title = title
	_tip_body = body
	_tip_anchor = anchor
	_tip_cell = cell
	_tip_source = cell._hover_control
	_tip_kind = cell.hover_kind()
	_tip_pet = cell.current_pet()
	_tip_spirit_id = _tip_pet.spirit_id() if _tip_pet != null else 0
	_tip_safe = _safe_for(cell)
	_hover_hide.stop()
	# Touch details open on the tap itself; only desktop arms the hover delay.
	if is_mobile_chrome() or _tooltip.visible: _show_tooltip()
	elif _hover_delay.is_stopped(): _hover_delay.start()


func _safe_for(cell: RocoEdgeCombatInspectorCell) -> Rect2:
	if not (_own_cells.has(cell) or _rival_cells.has(cell)):
		return Rect2()
	if is_mobile_chrome() and _mobile_safe_local.has_area():
		return get_global_transform_with_canvas() * _mobile_safe_local
	return get_global_rect()


## The authored hover delay only opens while the pointer is still on the
## control; a pointer that already moved away must not reopen a stale panel.
func _show_delayed_tooltip() -> void:
	if _pointer_seen and not _tip_anchor.grow(HOVER_HALO).has_point(_pointer_global): return
	_show_tooltip()


func uses_docked_detail() -> bool:
	var sol := active_layout_solution()
	return sol != null and sol.show_companion and _companion_panel != null and _companion_panel.visible


func companion_tab() -> int:
	return _companion_tab


func set_companion_tab(tab: int) -> void:
	if tab != CompanionTab.TOOLS and tab != CompanionTab.DETAIL:
		return
	_companion_tab = tab as CompanionTab
	_sync_companion_tab()


func _sync_companion_tab() -> void:
	if not is_node_ready(): return
	var show_detail := _companion_tab == CompanionTab.DETAIL
	($Layout/CompanionPanel/Header/ToolsTab as Button).set_pressed_no_signal(not show_detail)
	($Layout/CompanionPanel/Header/DetailTab as Button).set_pressed_no_signal(show_detail)
	($Layout/CompanionPanel/ToolsBody as Control).visible = not show_detail
	($Layout/CompanionPanel/DetailPage as Control).visible = show_detail
	($Layout/CompanionPanel/DetailPage/EmptyHint as Control).visible = not _has_docked_detail
	_companion_detail.visible = _has_docked_detail


func _clear_docked_detail() -> void:
	_has_docked_detail = false
	_docked_title = ""
	_docked_body = ""
	_docked_anchor = Rect2()
	_docked_cell = null
	_docked_source = null
	_docked_kind = 0
	_docked_index = 0
	_docked_pet = null
	if is_node_ready():
		_companion_detail.close()
		_companion_tab = CompanionTab.TOOLS
		_sync_companion_tab()


func _request_mobile_tools(module: int) -> void:
	if _input_blocked: return
	mobile_tools_requested.emit(module)


func _on_companion_prepare_state() -> void:
	if is_mobile_chrome():
		_request_mobile_tools(RocoEdgeMobileQuickActions.Module.HP)
	else:
		open_settings_page(SettingsPage.STATE)


func _on_companion_prepare_battle() -> void:
	if is_mobile_chrome():
		_request_mobile_tools(RocoEdgeMobileQuickActions.Module.PREPARATION)
	else:
		open_settings_page(SettingsPage.BATTLE_PREPARATION)


func _on_companion_map_tools() -> void:
	if is_mobile_chrome():
		_request_mobile_tools(RocoEdgeMobileQuickActions.Module.MAP)
	else:
		open_settings_page(SettingsPage.DIRECTORY)


func _dock_clicked_detail(
	title: String,
	body: String,
	anchor: Rect2,
	kind: int,
	index: int,
	source: Control,
	cell: RocoEdgeCombatInspectorCell
) -> void:
	if not _roster_details_enabled or _input_blocked or not is_visible_in_tree() or not uses_docked_detail():
		return
	if _hover_delay != null: _hover_delay.stop()
	if _hover_hide != null: _hover_hide.stop()
	if _tooltip != null: _tooltip.close()
	_docked_title = title
	_docked_body = body
	_docked_anchor = anchor
	_docked_cell = cell
	_docked_source = source
	_docked_kind = kind
	_docked_index = index
	_docked_pet = cell.current_pet() if is_instance_valid(cell) else null
	_render_docked_detail()


func _refresh_docked_detail_from_cell() -> void:
	if not _has_docked_detail:
		return
	if not _roster_details_enabled or not is_visible_in_tree() or not uses_docked_detail():
		_clear_docked_detail()
		return
	var cell := _docked_cell
	var source := _docked_source
	if (not is_instance_valid(cell) or not is_instance_valid(source)
			or not cell.is_visible_in_tree() or not source.is_visible_in_tree()):
		_clear_docked_detail()
		return
	var pet := cell.current_pet()
	if pet == null:
		_clear_docked_detail()
		return
	var payload := cell.detail_payload(source, _docked_kind, _docked_index)
	if payload.size() < 2:
		_clear_docked_detail()
		return
	_docked_pet = pet
	_docked_title = payload[0]
	_docked_body = payload[1]
	_docked_anchor = source.get_global_rect()
	_render_docked_detail(false)


func _sync_docked_detail_after_layout() -> void:
	if _has_docked_detail:
		_refresh_docked_detail_from_cell()


func _render_docked_detail(switch_tab := true) -> void:
	if not _roster_details_enabled or not is_visible_in_tree() or not uses_docked_detail():
		return
	var inverse := get_global_transform().affine_inverse()
	var anchor := inverse * _docked_anchor
	var safe_local := inverse * (_safe_for(_docked_cell) if is_instance_valid(_docked_cell) else get_global_rect())
	_render_detail_into(
		_companion_detail,
		true,
		_docked_title,
		_docked_body,
		anchor,
		safe_local,
		_docked_kind,
		_docked_index,
		_docked_pet,
		_docked_cell,
		_docked_source,
		switch_tab
	)


func _show_tooltip() -> void:
	if not _roster_details_enabled or not is_visible_in_tree(): return
	var docked := is_mobile_chrome() and uses_docked_detail()
	if not docked and not _tip_safe.has_area(): return
	if docked:
		_tooltip.close()
		_docked_title = _tip_title
		_docked_body = _tip_body
		_docked_anchor = _tip_anchor
		_docked_cell = _tip_cell
		_docked_source = _tip_source
		_docked_kind = _tip_kind
		_docked_index = _tip_cell.hover_index() if is_instance_valid(_tip_cell) else 0
		_docked_pet = _tip_pet
		_render_docked_detail()
		return
	var inverse := get_global_transform().affine_inverse()
	var anchor := _hover_anchor(inverse)
	var safe_local := inverse * _tip_safe
	var index := _tip_cell.hover_index() if is_instance_valid(_tip_cell) else 0
	_render_detail_into(
		_tooltip,
		false,
		_tip_title,
		_tip_body,
		anchor,
		safe_local,
		_tip_kind,
		index,
		_tip_pet,
		_tip_cell,
		_tip_source
	)


func _render_detail_into(
	target: RocoEdgeCombatInspectorTooltip,
	docked: bool,
	title: String,
	raw_body: String,
	anchor: Rect2,
	safe_local: Rect2,
	kind: int,
	index: int,
	pet: RocoEdgeCombatInspectorPet,
	cell: RocoEdgeCombatInspectorCell,
	source: Control,
	switch_tab := true
) -> void:
	# A pet hover/click is exactly its six-stat table; every other target keeps details.
	if kind == RocoEdgeCombatInspectorCell.Hover.PET and pet != null:
		target.show_stats_only(_stat_extremes(pet), pet.panel_stats(), anchor, safe_local, anchor)
		if docked:
			_has_docked_detail = true
			if switch_tab: set_companion_tab(CompanionTab.DETAIL)
		return
	target.hide_stats()
	var body := raw_body
	# Only a skill target switches source, and only while the local switch is on;
	# every other tooltip keeps the official description.
	if _community_descriptions and kind == RocoEdgeCombatInspectorCell.Hover.SKILL and pet != null and is_instance_valid(cell):
		var resolved := _community.lookup(_runtime_host, pet.spirit_id(), cell.skill_at(index))
		if not resolved.text.is_empty() or not resolved.notice.is_empty():
			body = cell.skill_tooltip_body_for(index, resolved.text, resolved.notice)
	if kind == RocoEdgeCombatInspectorCell.Hover.MARK:
		var icon := source as RocoEdgeCombatMarkIcon
		var mark := icon.mark if icon != null else (cell.current_mark() if is_instance_valid(cell) else null)
		if mark != null:
			target.show_mark(title, body, mark, anchor, safe_local, anchor, _mark_source_pet(mark))
			if docked:
				_has_docked_detail = true
				if switch_tab: set_companion_tab(CompanionTab.DETAIL)
			return
	target.show_details(title, body, anchor, safe_local, anchor)
	if docked:
		_has_docked_detail = true
		if switch_tab: set_companion_tab(CompanionTab.DETAIL)


## Desktop hovers open beside the hovered control's own rect so the panel
## touches its source region without covering the hovered icon or badge.
func _hover_anchor(inverse: Transform2D) -> Rect2:
	return inverse * _tip_anchor


## The mark's typed owner is a battle-side roster position. The hover names
## that source only while the displayed snapshot still projects the slot;
## battle-wide marks and an unprojected source keep the row hidden.
func _mark_source_pet(mark: RocoEdgeCombatReadMark) -> RocoEdgeCombatInspectorPet:
	var source := mark.source()
	if source == null: return null
	var snapshot := _own_snapshot if source.side().kind() == RocoEdgeCombatReadSideKind.MY else _rival_snapshot
	if snapshot == null: return null
	for slot: RocoEdgeCombatInspectorSlot in snapshot.slots():
		if slot.position() == source.position(): return slot.pet()
	return null


## A settled lookup refreshes the open skill tooltip; a hover on another pet or
## another kind of cell is unrelated.
func _on_community_changed(pet_id: int) -> void:
	if _tooltip.visible and _tip_kind == RocoEdgeCombatInspectorCell.Hover.SKILL and _tip_pet != null and _tip_pet.spirit_id() == pet_id:
		_show_tooltip()
	if uses_docked_detail() and _has_docked_detail and _docked_kind == RocoEdgeCombatInspectorCell.Hover.SKILL and _docked_pet != null and _docked_pet.spirit_id() == pet_id:
		_render_docked_detail(false)


func _on_community_invalidated() -> void:
	if _tip_kind == RocoEdgeCombatInspectorCell.Hover.SKILL:
		clear_interaction(false)
	if _has_docked_detail: _clear_docked_detail()


## The six-stat projection is a pure host query; an older host without the
## method reports unavailability instead of zero-filled rows.
func _stat_extremes(pet: RocoEdgeCombatInspectorPet) -> Variant: # dynamic: duck-typed runtime host seam.
	if not is_instance_valid(_runtime_host) or not _runtime_host.has_method("combat_inspector_stat_extremes"):
		return null
	return _runtime_host.combat_inspector_stat_extremes(pet.spirit_id(), pet.level())


func set_roster_details_enabled(enabled: bool) -> void:
	if _roster_details_enabled == enabled: return
	_roster_details_enabled = enabled
	if not enabled: _clear_docked_detail()
	clear_interaction(false)


func _dismiss_hover() -> void:
	clear_interaction(false)


func _leave_tooltip() -> void:
	if _clearing_interaction or not is_inside_tree() or not _hover_hide.is_inside_tree(): return
	# A touch-opened panel is pinned until an explicit dismissal. Rebinding or
	# hiding its source must not leave a stale panel behind.
	if is_mobile_chrome():
		clear_interaction(false)
		return
	_hover_delay.stop()
	_schedule_hover_hide()


## Delivered motion is the primary pointer sample; the engine query is stale in
## headless fixtures and must only back an actual pointer-less fallback.
func _hover_point() -> Vector2:
	return _pointer_global if _pointer_seen else get_global_mouse_position()


func _check_hover_region(point := _hover_point()) -> void:
	if is_mobile_chrome(): return
	if not _tooltip.visible: return
	if _hover_region_contains(point): return
	# Outside the bounded region: close after the authored grace period instead
	# of on the first stray sample, so crossing to another hover control still
	# switches cleanly.
	_schedule_hover_hide()


func _schedule_hover_hide() -> void:
	if _clearing_interaction or not is_inside_tree() or not _hover_hide.is_inside_tree(): return
	if _hover_hide.is_stopped(): _hover_hide.start()


func _hover_region_contains(point: Vector2) -> bool:
	if not _tooltip.visible: return false
	if _tooltip.get_global_rect().has_point(point):
		_hover_hide.stop()
		return true
	var source := _hover_source_rect()
	if not source.has_area(): return false
	if source.grow(HOVER_HALO).has_point(point):
		_hover_hide.stop()
		return true
	return source.grow(HOVER_CORRIDOR).intersection(_tooltip.get_global_rect().grow(HOVER_CORRIDOR)).has_point(point)


func _hover_source_rect() -> Rect2:
	if is_instance_valid(_tip_source) and _tip_source.is_visible_in_tree():
		return _tip_source.get_global_rect()
	return _tip_anchor


func _close_hover_tooltip() -> void:
	if not is_instance_valid(_tip_source) or not _tip_source.is_visible_in_tree() or not is_instance_valid(_tip_cell) or _tip_cell._pet == null or _tip_cell._pet.spirit_id() != _tip_spirit_id:
		_dismiss_hover()
		return
	# The grace period elapsed; a pointer inside the panel already stopped it.
	if _hover_region_contains(_hover_point()): return
	clear_interaction(false)


func clear_interaction(close_menus := true) -> void:
	_clearing_interaction = true
	if _hover_delay != null: _hover_delay.stop()
	if _hover_hide != null: _hover_hide.stop()
	if _tooltip != null: _tooltip.close()
	_tip_cell = null
	_tip_source = null
	_tip_spirit_id = 0
	_tip_kind = 0
	_tip_pet = null
	for cell in _own_cells + _rival_cells: cell.clear_interaction()
	_clearing_interaction = false
	if close_menus and is_node_ready():
		if _preferences_settings != null: _preferences_settings.close_popups()
		for tools: RocoEdgeQuickActions in _quick_tools():
			for selector: OptionButton in tools._view.selectors: selector.get_popup().hide()
			for name: String in ["Scope", "Placement", "CellLayout"]: tools.get_node("Menu/Content/Scroll/Actions/Display/"+name).get_popup().hide()


func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		_refresh_visible_rosters()
		_digest_view.refresh_avatar_bindings()
	else:
		clear_interaction()
		close_digest_drawer()
		close_settings()


func _input(event: InputEvent) -> void:
	# Mouse motion has no shortcut meaning. Avoid traversing the tools' popup
	# tree for every raw pointer sample; native GUI hover continues independently.
	if event is InputEventMouseMotion:
		if not is_visible_in_tree(): return
		_pointer_global = get_canvas_transform().affine_inverse() * event.position
		_pointer_seen = true
		_check_hover_region(_pointer_global)
		return
	# Touch chrome pins details on tap. A tap outside the open panel and its
	# source card dismisses it and is consumed here, so it cannot also press an
	# underlying battle control.
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if not touch.pressed or not is_mobile_chrome() or _input_blocked or not _tooltip.visible: return
		var point := get_canvas_transform().affine_inverse() * touch.position
		if _tooltip.get_global_rect().has_point(point): return
		if is_instance_valid(_tip_cell) and _tip_cell.is_visible_in_tree() and _tip_cell.get_global_rect().has_point(point): return
		clear_interaction()
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey or event is InputEventAction): return
	if RocoEdgeTextContextMenu.is_open_in_window(get_window()): return
	var cancel := event.is_action_pressed("ui_cancel")
	var settings := event.is_action_pressed(RocoEdgeControlBindings.QUICK_ACTIONS_ACTION, false, true)
	var toggle := event.is_action_pressed(RocoEdgeControlBindings.INSPECTOR_TOGGLE_ACTION, false, true)
	var cycle := event.is_action_pressed(RocoEdgeControlBindings.INSPECTOR_ACTION, false, true)
	if not (cancel or settings or toggle or cycle): return
	if not is_visible_in_tree() or _input_blocked or _is_capturing_shortcut(): return
	if event is InputEventKey and (event.alt_pressed or event.ctrl_pressed or event.shift_pressed or event.meta_pressed): return
	if _has_open_control_popup(): return
	if cancel:
		if _tooltip.visible:
			clear_interaction()
			get_viewport().set_input_as_handled()
		elif _digest_drawer_open:
			close_digest_drawer()
			get_viewport().set_input_as_handled()
		elif _settings_open and not _inline_settings():
			_back_from_settings()
			get_viewport().set_input_as_handled()
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit: return
	if settings and not _has_open_preparation_dialog():
		toggle_settings()
		get_viewport().set_input_as_handled()
	elif toggle and not settings_blocks_input():
		toggle_inspector()
		get_viewport().set_input_as_handled()
	elif not _settings_open and _scope == Scope.RIVAL and cycle:
		cycle_footer()
		get_viewport().set_input_as_handled()


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"): return
	if not is_visible_in_tree() or _input_blocked or _is_capturing_shortcut(): return
	if not _inline_settings(): return
	if RocoEdgeTextContextMenu.is_open_in_window(get_window()): return
	if event is InputEventKey and (event.alt_pressed or event.ctrl_pressed or event.shift_pressed or event.meta_pressed): return
	if _has_open_control_popup(): return
	_back_from_settings()
	get_viewport().set_input_as_handled()


func _is_capturing_shortcut() -> bool:
	if _shortcuts != null and _shortcuts.is_capturing(): return true
	return _tools != null and _tools._input_gate != null and _tools._input_gate.is_capturing()


func _has_open_control_popup() -> bool:
	if _preferences_settings != null and _preferences_settings.has_open_popup(): return true
	for tools: RocoEdgeQuickActions in _quick_tools():
		for selector: OptionButton in tools._view.selectors:
			if selector.get_popup().visible: return true
		for name: String in ["Scope", "Placement", "CellLayout"]:
			if tools.get_node("Menu/Content/Scroll/Actions/Display/"+name).get_popup().visible: return true
	if _background_settings != null and ((_background_settings._source is RocoEdgeDesktopDropdown and (_background_settings._source as RocoEdgeDesktopDropdown).is_menu_open()) or (_background_settings._source is OptionButton and (_background_settings._source as OptionButton).get_popup().visible)): return true
	if _background_settings != null and _background_settings.is_picking(): return true
	if _music_settings != null and _music_settings.is_picking(): return true
	return false


func _has_open_preparation_dialog() -> bool:
	return _directory_tools != null and _directory_tools._preparation != null and _directory_tools._preparation.blocks_input()


func _close_modal_settings_only() -> void:
	if _settings_open and not _inline_settings():
		_back_from_settings()

func settings_is_open() -> bool: return _settings_open

func tooltip_is_open() -> bool: return _tooltip != null and _tooltip.visible

func quick_actions() -> RocoEdgeQuickActions: return _tools

func settings_blocks_input() -> bool:
	return _digest_drawer_open or (_settings_open and not _inline_settings()) or (_directory_tools != null and _directory_tools._preparation != null and _directory_tools._preparation.blocks_input())


func _inline_settings() -> bool:
	return _settings_open and _settings_page in [SettingsPage.DIRECTORY, SettingsPage.STATE, SettingsPage.BATTLE_PREPARATION]


func _uses_footer_space() -> bool:
	return _inline_settings() or (_settings_open and _settings_return != ReturnPage.INSPECTION and not _is_three_column_layout())


func _back_from_settings() -> void:
	if _settings_open and not _inline_settings():
		var destination := _settings_return
		_settings_return = ReturnPage.INSPECTION
		clear_interaction()
		_release_settings_focus()
		$Layout/SettingsModal.hide()
		$Layout/SettingsShield.hide()
		if _shortcuts != null:
			_shortcuts.set_input_blocked(true)
			_shortcuts.set_input_blocked(_input_blocked)
		if _preferences_settings != null:
			_preferences_settings.close()
		if destination == ReturnPage.INSPECTION or _is_three_column_layout():
			close_settings()
			return
		_settings_page = SettingsPage.DIRECTORY if destination == ReturnPage.DIRECTORY else (SettingsPage.STATE if destination == ReturnPage.STATE else SettingsPage.BATTLE_PREPARATION)
		_sync_scope()
		_fit()
		return
	if _settings_page == SettingsPage.DIRECTORY and _directory_return == ReturnPage.STATE: open_settings_page(SettingsPage.STATE)
	elif _settings_page == SettingsPage.DIRECTORY and _directory_return == ReturnPage.BATTLE_PREPARATION: open_settings_page(SettingsPage.BATTLE_PREPARATION)
	else: close_settings()


func toggle_settings() -> void:
	if _input_blocked: return
	if is_mobile_chrome() and not _mobile_uses_toolbar():
		if _settings_open: close_settings()
		else: open_settings_page(SettingsPage.PREFERENCES)
		return
	_toggle_directory()


func _toggle_directory() -> void:
	if _settings_open and _settings_page == SettingsPage.DIRECTORY:
		if _directory_return == ReturnPage.STATE: open_settings_page(SettingsPage.STATE)
		elif _directory_return == ReturnPage.BATTLE_PREPARATION: open_settings_page(SettingsPage.BATTLE_PREPARATION)
		else: close_settings()
	else:
		var destination := ReturnPage.STATE if _settings_open and _settings_page == SettingsPage.STATE else ReturnPage.BATTLE_PREPARATION if _settings_open and _settings_page == SettingsPage.BATTLE_PREPARATION else ReturnPage.INSPECTION
		open_settings_page(SettingsPage.DIRECTORY)
		_directory_return = destination


func _release_settings_focus() -> void:
	var focus := get_viewport().gui_get_focus_owner()
	if focus != null and ($Layout/SettingsPanel.is_ancestor_of(focus) or $Layout/SettingsModal.is_ancestor_of(focus)): focus.release_focus()


func close_settings() -> void:
	_directory_return = ReturnPage.INSPECTION
	_settings_return = ReturnPage.INSPECTION
	if not _settings_open: return
	_settings_open = false
	clear_interaction()
	_release_settings_focus()
	$Layout/SettingsPanel.hide()
	$Layout/SettingsModal.hide()
	$Layout/SettingsShield.hide()
	if _shortcuts != null:
		_shortcuts.set_input_blocked(true)
		_shortcuts.set_input_blocked(_input_blocked)
	if _preferences_settings != null:
		_preferences_settings.close()
	_tools.close(false)
	if _directory_tools != null:
		_directory_tools.close(false)
		_directory_tools.set_inline_visible(false)
	_sync_scope()
	_fit()
	settings_visibility_changed.emit(false)


func _open_directory() -> void:
	open_settings_page(SettingsPage.DIRECTORY)


func _open_state_presets() -> void:
	if open_settings_page(SettingsPage.STATE) and _directory_tools != null: _directory_tools.show_state_presets()

func open_settings_page(page: int) -> bool:
	if _input_blocked or not SETTINGS_MENU_NODES.has(page): return false
	if _digest_drawer_open:
		_digest_drawer_open = false
	# Mobile never exposes keyboard shortcut settings. Phones without a toolbar
	# route all tool pages to the standalone SettingsModal; tablets with QuickBar
	# keep inline footer State/BattlePreparation/Directory pages.
	if is_mobile_chrome():
		if page == SettingsPage.SHORTCUTS:
			page = SettingsPage.PREFERENCES
		elif not _mobile_uses_toolbar() and page in [SettingsPage.DIRECTORY, SettingsPage.STATE, SettingsPage.BATTLE_PREPARATION]:
			page = SettingsPage.PREFERENCES
	var modal := page in [SettingsPage.SHORTCUTS, SettingsPage.BATTLE_BACKGROUND, SettingsPage.BATTLE_MUSIC, SettingsPage.PREFERENCES]
	if modal and not _ensure_preferences_settings(): return false
	if not modal and not _ensure_directory(): return false
	if modal:
		if _inline_settings():
			match _settings_page:
				SettingsPage.DIRECTORY: _settings_return = ReturnPage.DIRECTORY
				SettingsPage.STATE: _settings_return = ReturnPage.STATE
				SettingsPage.BATTLE_PREPARATION: _settings_return = ReturnPage.BATTLE_PREPARATION
		elif not _settings_open:
			_settings_return = ReturnPage.INSPECTION
	else:
		if page in [SettingsPage.STATE, SettingsPage.BATTLE_PREPARATION]: _directory_return = ReturnPage.INSPECTION
		_settings_return = ReturnPage.INSPECTION
	clear_interaction()
	_release_settings_focus()
	_settings_page = page
	_settings_open = true
	if modal:
		# Keep the underlying footer deck (e.g. More / State) intact instead of
		# snapping back to the perspective roster while the Settings Window is open,
		# except in ThreeColumn which has no persistent footer bar.
		$Layout/SettingsPanel.visible = _settings_return != ReturnPage.INSPECTION and not _is_three_column_layout()
		$Layout/SettingsShield.show()
		$Layout/SettingsModal.show()
		var category := RocoEdgePreferencesSettings.Category.BACKGROUND if page == SettingsPage.BATTLE_BACKGROUND else (RocoEdgePreferencesSettings.Category.MUSIC if page == SettingsPage.BATTLE_MUSIC else (RocoEdgePreferencesSettings.Category.SHORTCUTS if page == SettingsPage.SHORTCUTS else RocoEdgePreferencesSettings.Category.DISPLAY))
		_preferences_settings.open(category)
		_sync_scope()
		_fit()
		_preferences_settings.close_button().grab_focus()
		settings_visibility_changed.emit(true)
		return true
	$Layout/SettingsModal.hide()
	$Layout/SettingsShield.hide()
	if _preferences_settings != null: _preferences_settings.close()
	$Layout/SettingsPanel.show()
	$Layout/SettingsPanel/PopupBody.hide()
	_sync_settings_panel_chrome(_is_three_column_layout())
	$Layout/SettingsPanel/Content/Directory.show()
	_directory_tools.show()
	if _settings_page == SettingsPage.STATE: _directory_tools.show_state_preparation()
	elif _settings_page == SettingsPage.BATTLE_PREPARATION: _directory_tools.show_battle_preparation()
	else: _directory_tools.show_section(RocoEdgeQuickActions.Section.TOOLS)
	_sync_scope()
	_fit()
	settings_visibility_changed.emit(true)
	return true


func _sync_settings_panel_chrome(show_inline_header: bool) -> void:
	$Layout/SettingsPanel/Close.visible = show_inline_header
	$Layout/SettingsPanel/Title.visible = show_inline_header
	var content_layout := $Layout/SettingsPanel/ContentLayouts.get_node("Other" if show_inline_header else "State") as Control
	($Layout/SettingsPanel/Content as Control).offset_top = content_layout.offset_top
	for side: String in ["left","right","bottom"]:
		($Layout/SettingsPanel/Content as MarginContainer).add_theme_constant_override("margin_"+side, int(content_layout.get_meta("content_margin")))
	if _settings_page in [SettingsPage.STATE, SettingsPage.BATTLE_PREPARATION]:
		$Layout/SettingsPanel.add_theme_stylebox_override("panel", content_layout.get_meta("panel_style") as StyleBox)
	else:
		$Layout/SettingsPanel.remove_theme_stylebox_override("panel")


func _refresh_inline_actions() -> void:
	if not is_node_ready(): return
	for tools: RocoEdgeQuickActions in _quick_tools():
		var actions: Control = tools.get_node("Menu/Content/Scroll/Actions")
		for name: String in ["Shortcuts", "BattleBackground", "BattleMusic", "Display/Scope", "Display/Placement", "Display/CellLayout"]:
			actions.get_node(name).disabled = _input_blocked
		# The floating menu has no authored local-replay or preferences slot.
		for optional_name: String in ["LocalReplay", "Preferences"]:
			var optional_button := actions.get_node_or_null(optional_name) as Button
			if optional_button != null: optional_button.disabled = _input_blocked
	for name: String in ["Inspect", "PrepareState", "PrepareBattle", "More", "Appearance", "DigestDrawer"]:
		$Layout/QuickBar.get_node(name).disabled = _input_blocked
	$Layout/DigestDrawerToggle.disabled = _input_blocked
	_sync_quick_button($Layout/QuickBar/RecoverAll, _tools._view.recover_all)
	_sync_quick_button($Layout/QuickBar/StoreAll, _tools._view.store_all)
	_sync_quick_button($Layout/QuickBar/SwitchServer, _tools._view.switch_server)
	_sync_quick_button($Layout/QuickBar/Relogin, _tools._view.relogin)
	_sync_quick_button($Layout/QuickBar/AutoRecovery, _tools._view.recovery)
	$Layout/QuickBar/AutoRecovery.set_pressed_no_signal(_tools._view.recovery.button_pressed)
	$Layout/QuickBar/AutoRecovery.text = "战后恢复 · %s" % ("开启" if _tools._view.recovery.button_pressed else "关闭")
	var ccore := $Layout/CompanionPanel/ToolsBody/CoreGrid
	var cfooter := $Layout/CompanionPanel/ToolsBody/FooterRow
	for name: String in ["PrepareState", "PrepareBattle"]:
		(ccore.get_node(name) as BaseButton).disabled = _input_blocked
	for name: String in ["MapTools", "Appearance", "Settings"]:
		(cfooter.get_node(name) as BaseButton).disabled = _input_blocked
	_sync_quick_button(ccore.get_node("RecoverAll") as BaseButton, _tools._view.recover_all)
	_sync_quick_button(ccore.get_node("StoreAll") as BaseButton, _tools._view.store_all)
	var comp_auto := $Layout/CompanionPanel/ToolsBody/AutoRecovery as Button
	_sync_quick_button(comp_auto, _tools._view.recovery)
	comp_auto.set_pressed_no_signal(_tools._view.recovery.button_pressed)
	comp_auto.text = "战后自动恢复 · %s" % ("已开启" if _tools._view.recovery.button_pressed else "已关闭")
	if _preferences_settings != null:
		_preferences_settings.sync_recovery(_tools._view.recovery.button_pressed, _tools._view.recovery.disabled, _tools._view.recovery_method.get_selected_id(), _tools._view.recovery_method.disabled)
	var active_footer := _settings_page if _inline_settings() else (SettingsPage.DIRECTORY if _settings_open and _settings_return == ReturnPage.DIRECTORY else SettingsPage.STATE if _settings_open and _settings_return == ReturnPage.STATE else SettingsPage.BATTLE_PREPARATION if _settings_open and _settings_return == ReturnPage.BATTLE_PREPARATION else -1)
	$Layout/QuickBar/Inspect.set_pressed_no_signal(active_footer == -1)
	_sync_mobile_scope_actions()
	for name: String in ["PrepareState", "PrepareBattle", "More"]:
		var page := SettingsPage.STATE if name == "PrepareState" else SettingsPage.BATTLE_PREPARATION if name == "PrepareBattle" else SettingsPage.DIRECTORY
		$Layout/QuickBar.get_node(name).set_pressed_no_signal(active_footer == page)
	# Host rebinding can reveal an embedded controller; only its toolbar is visible.
	$Layout/InlineTools.hide()


func _sync_quick_button(button: BaseButton, source: BaseButton) -> void:
	button.disabled = _input_blocked or source.disabled
	button.tooltip_text = source.tooltip_text


func _activate_quick_button(source: BaseButton) -> void:
	if not _input_blocked and not source.disabled: source.pressed.emit()


func _quick_recovery(enabled: bool) -> void:
	if not _input_blocked and not _tools._view.recovery.disabled:
		_tools._view.recovery.button_pressed = enabled
	_refresh_inline_actions()


func _sync_mobile_scope_actions() -> void:
	var mobile := is_mobile_chrome()
	var footer_only := mobile and _scope == Scope.RIVAL and not _settings_open
	var swap_caption := "看敌方" if _footer_own else "看我方"
	$Layout/QuickBar/Inspect.text = swap_caption if footer_only else "透视"
	var strip := $Layout/MobileFooter as Control
	strip.visible = footer_only and _mobile_solution != null and not _mobile_solution.show_toolbar and _mobile_solution.toolbar_rect.has_area()
	if strip.visible:
		strip.position = _mobile_solution.toolbar_rect.position
		strip.size = _mobile_solution.toolbar_rect.size
		$Layout/MobileFooter/Swap.text = "切到敌方" if _footer_own else "切到我方"
	var row := $Layout/CompanionPanel/ToolsBody/ScopeRow as Control
	row.visible = mobile
	if not mobile: return
	$Layout/CompanionPanel/ToolsBody/ScopeRow/Both.set_pressed_no_signal(_scope == Scope.BOTH)
	$Layout/CompanionPanel/ToolsBody/ScopeRow/Own.set_pressed_no_signal(_scope == Scope.OWN)
	$Layout/CompanionPanel/ToolsBody/ScopeRow/Rival.set_pressed_no_signal(_scope == Scope.RIVAL)


func _return_to_inspection() -> void:
	if _input_blocked: return
	if is_mobile_chrome() and _scope == Scope.RIVAL and not _settings_open:
		cycle_footer()
		return
	close_settings()
	_refresh_inline_actions()


func _inline_feedback(message: String) -> void:
	if not message.is_empty(): feedback_changed.emit(message)


func _is_shield_press(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		return mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT
	if event is InputEventScreenTouch:
		return (event as InputEventScreenTouch).pressed
	return false


func _on_settings_shield(event: InputEvent) -> void:
	if _is_shield_press(event):
		_back_from_settings()
		get_viewport().set_input_as_handled()


func _on_digest_drawer_shield(event: InputEvent) -> void:
	if _is_shield_press(event):
		close_digest_drawer()
		get_viewport().set_input_as_handled()


func diagnose_layout(battle: Rect2) -> void:
	if not is_visible_in_tree() or not battle.has_area(): return
	var own: Rect2 = $Layout/OwnPanel.get_global_rect()
	var rival: Rect2 = $Layout/RivalPanel.get_global_rect()
	var safe := get_global_rect().grow(1.0)
	var issues: PackedStringArray = []
	if $Layout/OwnPanel.visible and battle.intersects(own): issues.append("own_over_stage")
	if $Layout/RivalPanel.visible and battle.intersects(rival): issues.append("rival_over_stage")
	if $Layout/OwnPanel.visible and not safe.encloses(own): issues.append("own_outside_view")
	if $Layout/RivalPanel.visible and not safe.encloses(rival): issues.append("rival_outside_view")
	if absf(battle.size.x / battle.size.y - 16.0 / 9.0) > 0.001: issues.append("stage_aspect")
	var problem := not issues.is_empty()
	var signature := ",".join(issues) if problem else "%s/%s/%d/%s" % [size, _layout.scale, _scope, _right]
	_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.LAYOUT, signature,
		RocoEdgeRuntimeLogLevel.WARN if problem else RocoEdgeRuntimeLogLevel.DEBUG,
		"layout_invalid" if problem else "layout_state",
		"viewport=%s scale=%s scope=%d right=%s stage=%s own=%s rival=%s issues=%s" % [size, _layout.scale, _scope, _right, battle, own, rival, issues])


func shortcut_settings() -> RocoEdgeControlSettingsPanel:
	return _shortcuts


func scope() -> Scope:
	return _scope


func _restore_layout() -> void:
	if _runtime_host == null: return
	var preferences: RocoEdgeToolPreferences = _runtime_host.tool_preferences()
	if preferences == null: return
	var choices: RocoEdgeToolChoices = preferences.choices()
	if choices == null: return
	_restoring_layout = true
	_resume_scope = choices.resume_scope()
	_log_first = choices.log_first()
	var community := choices.community_descriptions()
	if community != _community_descriptions:
		_community_descriptions = community
		if is_instance_valid(_tooltip) and _tooltip.visible: _show_tooltip()
		if uses_docked_detail() and _has_docked_detail and _docked_kind == RocoEdgeCombatInspectorCell.Hover.SKILL: _render_docked_detail(false)
	if _log_layout != null: _log_layout.select(1 if _log_first else 0)
	set_workspace_layout(choices.workspace_layout())
	set_scope(choices.scope())
	_set_placement(choices.placement())
	set_dark_appearance(choices.dark_appearance())
	set_color_scheme(choices.color_scheme())
	set_cell_layout(choices.cell_layout())
	set_skill_pp_bar(choices.skill_pp_bar())
	var battle_hud_prefs := choices.battle_hud()
	set_inspector_marks_visible(battle_hud_prefs.show_inspector_marks())
	set_inspector_mark_display_preferences(battle_hud_prefs.hidden_mark_ids())
	set_display_clarity(
		choices.skill_font_weight(),
		choices.text_scale(),
		choices.crisp_pixel_text(),
		choices.startup_window())
	if not _startup_window_applied:
		_startup_window_applied = true
		if _startup_window != RocoEdgeWindowSizing.StartupMode.AUTO and is_inside_tree():
			RocoEdgeWindowSizing.apply_desktop_preference(get_window(), _startup_window)
	_fit()
	_restoring_layout = false

func _remember_layout() -> void:
	if not _restoring_layout and _runtime_host != null and _runtime_host.has_method("remember_tool_display"):
		_runtime_host.remember_tool_display(_scope, 1 if _right else 0)

func _exit_tree() -> void:
	_runtime_binding.disconnect_all()
	_hover_binding.disconnect_all()
	_preferences_binding.disconnect_all()
	_digest_view.bind_host(null)
	_community.bind(null)


func toggle_inspector() -> void:
	if _input_blocked: return
	set_scope(_resume_scope if _scope == Scope.OFF else Scope.OFF)


func _fit_toolbar() -> void:
	var face := $Layout/ToolbarLayouts/Standard as Control
	var toolbar := $Layout/QuickBar as Control
	var factor := toolbar.size.x/face.size.x if face.size.x > 0 else 1.0
	toolbar.theme = theme
	for child: Node in face.get_children():
		var marker := child as Control
		var target := toolbar.get_node(NodePath(marker.name)) as Control
		target.position = marker.position*factor
		target.size = marker.size*factor
		target.visible = bool(marker.get_meta("shown"))
		if target is BaseButton:
			target.add_theme_font_size_override("font_size",roundi(float(face.get_meta("font_size"))*factor))
