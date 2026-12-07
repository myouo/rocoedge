extends RocoEdgeStageRectSource
class_name RocoEdgeDesktopCombatInspector

const DigestView = preload("res://Scripts/desktop_combat_digest_view.gd")
## The side column's compact digest is a delegated role; this entry owns only
## its authored panel's placement and visibility.
const DIGEST_VISIBLE := DigestView.DIGEST_VISIBLE

enum Scope { BOTH, OWN, RIVAL, OFF }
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
@export var light_preparation_theme: Theme
@export var dark_preparation_theme: Theme
@export var persistent_regions := false
## Desktop chrome adds the shortcut toolbar and hover-only details. Mobile chrome
## removes the toolbar row (its entries live in the floating window) and opens
## details by tap.
@export var inspector_presentation := RocoEdgeInspectorPlatform.Presentation.AUTO
var _dark_appearance := false
signal scope_changed(scope: int)
signal settings_visibility_changed(open: bool)
signal feedback_changed(message: String)
signal replay_seek_requested(position: int)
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
# snapshot exists; the own active cell paints that display state until then.
var _replay_skill_pp: Dictionary[int, int] = {}

var _scope := Scope.BOTH
var _resume_scope := Scope.BOTH
var _own_cells: Array[RocoEdgeCombatInspectorCell] = []
var _rival_cells: Array[RocoEdgeCombatInspectorCell] = []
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
var _digest_view := DigestView.new()
@onready var _layout: Control = $Layout
@onready var _digest_panel: Panel = $Layout/DigestPanel
@onready var _tooltip: RocoEdgeCombatInspectorTooltip = $Tooltip
@onready var _hover_delay: Timer = $HoverDelay
@onready var _hover_hide: Timer = $HoverHide
@onready var _preferences_settings: RocoEdgePreferencesSettings = $Layout/SettingsModal/Window
@onready var _shortcuts: RocoEdgeControlSettingsPanel = $Layout/SettingsModal/Window/Body/RightPane/Stack/PageBody/ShortcutsWrap/Shortcuts
@onready var _tools: RocoEdgeQuickActions = $Layout/InlineTools
# The settings directory is mounted on first open; its tool instance stays null until then.
@onready var _directory_slot: RocoEdgeViewSlot = $Layout/SettingsPanel/Content/Directory
var _directory_tools: RocoEdgeQuickActions = null
var _settings_scope: RocoEdgeDesktopDropdown = null
var _log_layout: RocoEdgeDesktopDropdown = null
var _cell_layout_selector: RocoEdgeDesktopDropdown = null
var _settings_placement: RocoEdgeDesktopDropdown = null
var _navigation_dialog: RocoEdgeSessionNavigationDialog = null
@onready var _background_settings: RocoEdgeBackgroundSettings = $Layout/SettingsModal/Window/Body/RightPane/Stack/PageBody/BackgroundWrap/Background
@onready var _music_settings: RocoEdgeCombatMusicSettings = $Layout/SettingsModal/Window/Body/RightPane/Stack/PageBody/MusicWrap/Music


func _ready() -> void:
	_authored_timeline_height = ($Layout/DigestPanel/TimelineScroll as Control).size.y
	_hover_binding.connect_to(get_window(), &"mouse_exited", _dismiss_hover)
	_hover_binding.connect_to(get_window(), &"focus_exited", _dismiss_hover)
	for index in range(6):
		var own := get_node("Layout/OwnPanel/Roster/Pet%d" % index) as RocoEdgeCombatInspectorCell
		var rival := get_node("Layout/RivalPanel/Roster/Pet%d" % index) as RocoEdgeCombatInspectorCell
		_own_cells.append(own)
		_rival_cells.append(rival)
		for cell: RocoEdgeCombatInspectorCell in [own, rival]:
			cell.tooltip_requested.connect(_request_tooltip.bind(cell))
			cell.tooltip_hidden.connect(_leave_tooltip)
			cell.set_cell_layout(_cell_layout)
			cell.set_skill_pp_bar(_skill_pp_bar)
	_hover_delay.timeout.connect(_show_delayed_tooltip)
	_hover_hide.timeout.connect(_close_hover_tooltip)
	_community.changed.connect(_on_community_changed)
	_tooltip.mouse_entered.connect(_hover_hide.stop)
	_tooltip.mouse_exited.connect(_check_hover_region)
	$Layout/OwnPanel/Collapse.pressed.connect(_collapse)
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
	_preferences_settings.scope_selected.connect(set_scope)
	_preferences_settings.placement_selected.connect(_set_placement)
	_preferences_settings.log_layout_selected.connect(_set_log_layout)
	_preferences_settings.cell_layout_selected.connect(set_cell_layout)
	_preferences_settings.appearance_selected.connect(set_dark_appearance)
	_preferences_settings.auto_recovery_toggled.connect(_quick_recovery)
	_preferences_settings.recovery_method_selected.connect(func(index: int) -> void:
		if _input_blocked or _tools._view.recovery_method.disabled: return
		_tools._view.recovery_method.select(index)
		_tools._view.recovery_method.item_selected.emit(index)
		_refresh_inline_actions())
	_digest_panel.visible = DIGEST_VISIBLE
	_digest_view.attach(self)
	_digest_view.replay_seek_requested.connect(replay_seek_requested.emit)
	$Layout/SettingsButton.pressed.connect(toggle_settings)
	$Layout/SettingsPanel/Close.pressed.connect(_back_from_settings)
	$Layout/SettingsShield.gui_input.connect(_on_settings_shield)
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
	_wire_tools(_tools, true)
	_background_settings.back_requested.connect(_back_from_settings)
	_background_settings.feedback_changed.connect(_inline_feedback)
	_music_settings.back_requested.connect(_back_from_settings)
	_music_settings.feedback_changed.connect(_inline_feedback)
	_shortcuts.feedback_changed.connect(_inline_feedback)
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


func _remember_appearance() -> void:
	if not _restoring_layout and _runtime_host != null and _runtime_host.has_method("remember_tool_appearance"):
		_runtime_host.remember_tool_appearance(_dark_appearance)


func dark_appearance() -> bool:
	return _dark_appearance

func _apply_appearance() -> void:
	_dismiss_hover()
	var inspector_theme := dark_inspector_theme if _dark_appearance else light_inspector_theme
	var preparation_theme := dark_preparation_theme if _dark_appearance else light_preparation_theme
	theme = inspector_theme
	$Layout/QuickBar.theme = inspector_theme
	_tooltip.theme = inspector_theme
	for cell: RocoEdgeCombatInspectorCell in _own_cells+_rival_cells: cell.apply_appearance(inspector_theme)
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.set_appearance(inspector_theme,preparation_theme,_dark_appearance)
	$Layout/QuickBar/Appearance.text = "切为亮色" if _dark_appearance else "切为深色"
	_preferences_settings.sync_display(_scope, _right, _log_first, _cell_layout, _dark_appearance, DIGEST_VISIBLE)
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
		dark_inspector_theme if _dark_appearance else light_inspector_theme,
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


func _wire_tools(tools: RocoEdgeQuickActions, primary: bool) -> void:
	var actions: Control = tools.get_node("Menu/Content/Scroll/Actions")
	actions.get_node("BattleBackground").pressed.connect(open_settings_page.bind(SettingsPage.BATTLE_BACKGROUND))
	actions.get_node("BattleMusic").pressed.connect(open_settings_page.bind(SettingsPage.BATTLE_MUSIC))
	actions.get_node("Shortcuts").pressed.connect(open_settings_page.bind(SettingsPage.SHORTCUTS))
	var preferences_button := actions.get_node_or_null("Preferences") as Button
	if preferences_button != null: preferences_button.pressed.connect(open_settings_page.bind(SettingsPage.PREFERENCES))
	actions.get_node("Display/Scope").item_selected.connect(set_scope)
	actions.get_node("Display/Placement").item_selected.connect(_set_placement)
	actions.get_node("Display/CellLayout").item_selected.connect(set_cell_layout)
	tools.appearance_requested.connect(_toggle_appearance)
	tools.presentation_changed.connect(_refresh_inline_actions)
	tools.feedback_changed.connect(_inline_feedback)
	tools.runtime_logs_requested.connect(close_settings if primary else _tools.runtime_logs_requested.emit)
	# The directory owns the authored entry; re-emit it through the dashboard
	# the composition root observes, exactly like the log entry.
	tools.local_replay_requested.connect(close_settings if primary else _tools.local_replay_requested.emit)
	tools.close_requested.connect(close_settings)
	tools.open_requested.connect(_open_directory)


func bind(runtime_host: Variant) -> void:
	if _runtime_host != runtime_host: close_settings()
	# Portrait resolution follows the host, so a rebind invalidates its cache.
	_digest_view.bind_host(runtime_host)
	_footer_bound_snapshot = null
	_snapshots_applied = false
	_replay_skill_pp.clear()
	_own_roster_dirty = true
	_footer_roster_dirty = true
	_preferences_binding.disconnect_all()
	_runtime_binding.disconnect_all()
	_runtime_host = runtime_host
	_community.bind(runtime_host)
	_diagnostics.bind(runtime_host, "desktop_inspector")
	_shortcuts.bind(runtime_host)
	# Each tool gets its own adapter: a port is single-bind, and the two windows
	# observe the same host independently.
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.bind(RocoEdgeQuickActionsPorts.of(runtime_host))
	_background_settings.bind(runtime_host)
	_music_settings.bind(runtime_host)
	_preferences_settings.bind(runtime_host)
	for cell in _own_cells + _rival_cells: cell.bind(runtime_host)
	_tooltip.bind(runtime_host)
	if runtime_host == null: clear_interaction()
	else:
		if runtime_host.has_method("tool_preferences"):
			_preferences_binding.connect_to(runtime_host, &"tool_preferences_changed", _restore_layout)
			_restore_layout()
		_runtime_binding.connect_to(runtime_host, &"asset_cached", _digest_view.on_asset_cached)
		if runtime_host.has_signal("asset_cache_failed"):
			_runtime_binding.connect_to(runtime_host, &"asset_cache_failed", _digest_view.on_asset_cache_failed)
		# A released slot is the digest's cue to admit portraits that were
		# waiting on the host's bounded image lane.
		if runtime_host.has_signal("asset_request_slot_available"):
			_runtime_binding.connect_to(runtime_host, &"asset_request_slot_available", _digest_view.on_asset_request_slot_available)
		# Optional: older hosts only ever register icons synchronously.
		if runtime_host.has_signal("asset_texture_ready"):
			_runtime_binding.connect_to(runtime_host, &"asset_texture_ready", _digest_view.on_asset_texture_ready)


func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.set_catalog(catalog)


func set_navigation_dialog(dialog: RocoEdgeSessionNavigationDialog) -> void:
	_navigation_dialog = dialog
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.set_navigation_dialog(dialog)


func set_input_blocked(blocked: bool) -> void:
	if _input_blocked == blocked: return
	_input_blocked = blocked
	if blocked: clear_interaction()
	$Layout/OwnPanel/Collapse.disabled = blocked
	_shortcuts.set_input_blocked(blocked)
	$Layout/SettingsButton.disabled = blocked
	for tools: RocoEdgeQuickActions in _quick_tools(): tools.set_input_blocked(blocked)
	_background_settings.set_input_blocked(blocked)
	_music_settings.set_input_blocked(blocked)
	_preferences_settings.set_input_blocked(blocked)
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
	clear_interaction(false)
	_sync_scope()
	_fit()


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
	var geometry := _geometry()
	var bounds := geometry.get_node("Right" if _right else "Left") as Control
	var menu_bounds := bounds.get_node("Menus/" + SETTINGS_MENU_NODES[_settings_page]) as Control
	if size.is_equal_approx(_fitted_size) and bounds == _fitted_bounds and menu_bounds == _fitted_menu_bounds and _log_first == _fitted_log_first and mobile == _fitted_mobile: return
	_fitted_size = size
	_fitted_bounds = bounds
	_fitted_menu_bounds = menu_bounds
	_fitted_log_first = _log_first
	_fitted_mobile = mobile
	clear_interaction(false)
	var bindings: Array[GeometryBinding] = [
		GeometryBinding.new("StageBounds", "Stage"),
		GeometryBinding.new("SettingsButton", "Corner"),
		GeometryBinding.new("InlineTools", "InlineTools"),
		GeometryBinding.new("SettingsPanel", "Menus/Directory"),
		GeometryBinding.new("SettingsModal", "Menus/Preferences"),
	]
	# The phone tree has no toolbar marker: its entries live in the floating
	# quick-actions window, so no authored rect is bound or fitted.
	if not mobile: bindings.append(GeometryBinding.new("QuickBar", "Toolbar"))
	for binding: GeometryBinding in bindings:
		var target := _layout.get_node(binding.target_path) as Control
		var source := bounds.get_node(binding.source_path) as Control
		target.position = source.position
		target.size = source.size
	var rival_slot := bounds.get_node("Rival") as Control
	$Layout/RivalPanel.position = rival_slot.position
	$Layout/RivalPanel.scale = Vector2.ONE * rival_slot.size.x / $Layout/RivalPanel.size.x if rival_slot.size.x > 0 and $Layout/RivalPanel.size.x > 0 else Vector2.ONE
	if not mobile: _fit_toolbar()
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
		_digest_panel.position = log_slot.position
		_digest_panel.size = log_slot.size
	# The authored concise strip fits the desktop slot. Mobile's shorter slot
	# needs the same inset computed at runtime; desktop restores the authored
	# rectangle so its captures stay byte-identical.
	($Layout/DigestPanel/TimelineScroll as Control).size.y = (
		maxf(0, _digest_panel.size.y - 46) if mobile else _authored_timeline_height)
	_digest_panel.visible = DIGEST_VISIBLE and side_visible
	var design_size := geometry.size
	_layout.size = design_size
	$Layout/SettingsShield.size = design_size
	var factor := minf(size.x / design_size.x, size.y / design_size.y)
	_layout.scale = Vector2.ONE * factor
	_layout.position = (size - design_size * factor) / 2.0
	layout_changed.emit()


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
		cells[index].show_slot(slots[index] if index < slots.size() else null)
		var overrides: Dictionary[int, int] = {}
		if own_source and index == active_index: overrides = _replay_skill_pp
		cells[index].show_replay_skill_pp(overrides)


func clear() -> void:
	clear_interaction()
	_replay_skill_pp.clear()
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
## click, so our active cell paints them until the next recorded snapshot.
func set_replay_skill_pp(overrides: Dictionary[int, int]) -> void:
	var copy: Dictionary[int, int] = {}
	copy.assign(overrides)
	_replay_skill_pp = copy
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


func set_scope(value: int) -> void:
	if value < Scope.BOTH or value > Scope.OFF: return
	if value == _scope: return
	_scope = value as Scope
	if _scope != Scope.OFF: _resume_scope = _scope
	clear_interaction(false)
	_refresh_visible_rosters()
	_sync_scope()
	_fit()
	scope_changed.emit(_scope)
	_remember_layout()


func _sync_scope() -> void:
	var mobile := is_mobile_chrome()
	for cell: RocoEdgeCombatInspectorCell in _own_cells + _rival_cells: cell.set_touch_details(mobile)
	var own_visible := _scope in [Scope.BOTH, Scope.OWN]
	var footer_active := _uses_footer_space()
	$Layout/OwnPanel.visible = own_visible
	$Layout/OwnPanel/Roster.visible = (_has_snapshot or persistent_regions) and own_visible and not $Layout/OwnPanel/Error.visible
	$Layout/RivalPanel.visible = _scope in [Scope.BOTH, Scope.RIVAL] and not footer_active
	$Layout/RivalPanel/Roster.visible = (_has_snapshot or persistent_regions) and not $Layout/RivalPanel/Error.visible
	$Layout/InlineTools.hide()
	# Phone chrome keeps only the perspective panels and standalone settings modal:
	# toolbar, inline tools, and corner settings button never appear on mobile.
	$Layout/QuickBar.visible = not mobile and (_scope in [Scope.BOTH, Scope.RIVAL] or footer_active)
	_tools.set_inline_visible($Layout/QuickBar.visible)
	if _directory_tools != null: _directory_tools.set_inline_visible(not mobile and footer_active)
	_refresh_inline_actions()
	$Layout/SettingsButton.visible = not mobile and _scope in [Scope.OWN, Scope.OFF] and not _settings_open
	$Layout/SettingsButton.text = "设置与工具" if own_visible else ""
	_digest_panel.visible = DIGEST_VISIBLE and _scope in [Scope.BOTH, Scope.OWN]
	_preferences_settings.sync_display(_scope, _right, _log_first, _cell_layout, _dark_appearance, DIGEST_VISIBLE)
	if _directory_tools != null:
		(_directory_tools.get_node("Menu/Content/Scroll/Actions/Display/Scope") as OptionButton).select(_scope)
		(_directory_tools.get_node("Menu/Content/Scroll/Actions/Display/CellLayout") as OptionButton).select(_cell_layout)

func _bind_footer() -> void:
	var own := _scope == Scope.RIVAL and _footer_own
	var snapshot := _own_snapshot if own else _rival_snapshot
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
	_footer_roster_dirty = true
	clear_interaction(false)
	_bind_footer()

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
	if not _roster_details_enabled or _input_blocked or not is_visible_in_tree(): return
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
	return get_global_rect() if _own_cells.has(cell) or _rival_cells.has(cell) else Rect2()


## The authored hover delay only opens while the pointer is still on the
## control; a pointer that already moved away must not reopen a stale panel.
func _show_delayed_tooltip() -> void:
	if _pointer_seen and not _tip_anchor.grow(HOVER_HALO).has_point(_pointer_global): return
	_show_tooltip()


func _show_tooltip() -> void:
	if not _roster_details_enabled or not is_visible_in_tree() or not _tip_safe.has_area(): return
	var inverse := get_global_transform().affine_inverse()
	var anchor := _hover_anchor(inverse)
	# A pet hover is exactly its six-stat table; every other hover keeps details.
	if _tip_kind == RocoEdgeCombatInspectorCell.Hover.PET and _tip_pet != null:
		_tooltip.show_stats_only(_stat_extremes(_tip_pet), _tip_pet.panel_stats(), anchor, inverse * _tip_safe, anchor)
		return
	_tooltip.hide_stats()
	var body := _tip_body
	# Only a skill hover switches source, and only while the local switch is on;
	# every other tooltip keeps the official description.
	if _community_descriptions and _tip_kind == RocoEdgeCombatInspectorCell.Hover.SKILL and _tip_pet != null and is_instance_valid(_tip_cell):
		var resolved := _community.lookup(_runtime_host, _tip_pet.spirit_id(), _tip_cell.current_skill())
		if not resolved.text.is_empty() or not resolved.notice.is_empty():
			body = _tip_cell.skill_tooltip_body(resolved.text, resolved.notice)
	if _tip_kind == RocoEdgeCombatInspectorCell.Hover.MARK and is_instance_valid(_tip_cell):
		var mark := _tip_cell.current_mark()
		if mark != null:
			_tooltip.show_mark(_tip_title, body, mark, anchor, inverse * _tip_safe, anchor, _mark_source_pet(mark))
			return
	_tooltip.show_details(_tip_title, body, anchor, inverse * _tip_safe, anchor)


## Desktop hovers open beside the live pointer, not at the hovered control's
## cell edge. Without any delivered motion the panel falls back to the hovered
## control's own rect; the whole cell is never the anchor.
func _hover_anchor(inverse: Transform2D) -> Rect2:
	if not _pointer_seen: return inverse * _tip_anchor
	# A GUI enter can arrive before its motion sample updates the tracked point.
	# Only a pointer still on the control (or already inside the open panel, as
	# when community text settles) anchors the new panel; any other sample keeps
	# the control's own rect so the panel never pins itself to an unrelated spot.
	if _tip_anchor.grow(HOVER_HALO).has_point(_pointer_global): return inverse * Rect2(_pointer_global, Vector2.ONE)
	if _tooltip.visible and _tooltip.get_global_rect().has_point(_pointer_global): return inverse * Rect2(_pointer_global, Vector2.ONE)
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
	if not _tooltip.visible or _tip_kind != RocoEdgeCombatInspectorCell.Hover.SKILL or _tip_pet == null or _tip_pet.spirit_id() != pet_id: return
	_show_tooltip()


## The six-stat projection is a pure host query; an older host without the
## method reports unavailability instead of zero-filled rows.
func _stat_extremes(pet: RocoEdgeCombatInspectorPet) -> Variant: # dynamic: duck-typed runtime host seam.
	if not is_instance_valid(_runtime_host) or not _runtime_host.has_method("combat_inspector_stat_extremes"):
		return null
	return _runtime_host.combat_inspector_stat_extremes(pet.spirit_id(), pet.level())


func set_roster_details_enabled(enabled: bool) -> void:
	if _roster_details_enabled == enabled: return
	_roster_details_enabled = enabled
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
		_preferences_settings.close_popups()
		for tools: RocoEdgeQuickActions in _quick_tools():
			for selector: OptionButton in tools._view.selectors: selector.get_popup().hide()
			for name: String in ["Scope", "Placement", "CellLayout"]: tools.get_node("Menu/Content/Scroll/Actions/Display/"+name).get_popup().hide()


func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		_refresh_visible_rosters()
	else:
		clear_interaction()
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
	if not is_visible_in_tree() or _input_blocked or _shortcuts.is_capturing(): return
	if event is InputEventKey and (event.alt_pressed or event.ctrl_pressed or event.shift_pressed or event.meta_pressed): return
	if _preferences_settings.has_open_popup(): return
	for tools: RocoEdgeQuickActions in _quick_tools():
		for selector: OptionButton in tools._view.selectors:
			if selector.get_popup().visible: return
		for name: String in ["Scope", "Placement", "CellLayout"]:
			if tools.get_node("Menu/Content/Scroll/Actions/Display/"+name).get_popup().visible: return
	if (_background_settings._source is RocoEdgeDesktopDropdown and (_background_settings._source as RocoEdgeDesktopDropdown).is_menu_open()) or (_background_settings._source is OptionButton and (_background_settings._source as OptionButton).get_popup().visible): return
	if _background_settings.is_picking(): return
	if _music_settings.is_picking(): return
	if cancel and (_settings_open or _tooltip.visible):
		if _tooltip.visible: clear_interaction()
		else: _back_from_settings()
		get_viewport().set_input_as_handled()
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit: return
	if settings:
		toggle_settings()
		get_viewport().set_input_as_handled()
	elif toggle and not settings_blocks_input():
		toggle_inspector()
		get_viewport().set_input_as_handled()
	elif not _settings_open and _scope == Scope.RIVAL and cycle:
		cycle_footer()
		get_viewport().set_input_as_handled()

func settings_is_open() -> bool: return _settings_open

func tooltip_is_open() -> bool: return _tooltip != null and _tooltip.visible

func quick_actions() -> RocoEdgeQuickActions: return _tools

func settings_blocks_input() -> bool:
	return (_settings_open and not _inline_settings()) or (_directory_tools != null and _directory_tools._preparation != null and _directory_tools._preparation.blocks_input())


func _inline_settings() -> bool:
	return _settings_open and _settings_page in [SettingsPage.DIRECTORY, SettingsPage.STATE, SettingsPage.BATTLE_PREPARATION]


func _uses_footer_space() -> bool:
	return _inline_settings() or (_settings_open and _settings_return != ReturnPage.INSPECTION)


func _back_from_settings() -> void:
	if _settings_open and not _inline_settings():
		var destination := _settings_return
		_settings_return = ReturnPage.INSPECTION
		clear_interaction()
		_release_settings_focus()
		$Layout/SettingsModal.hide()
		$Layout/SettingsShield.hide()
		_preferences_settings.close()
		if destination == ReturnPage.INSPECTION:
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
	if is_mobile_chrome():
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
	_shortcuts.set_input_blocked(true)
	_shortcuts.set_input_blocked(_input_blocked)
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
	# Mobile never embeds settings or tools into the perspective region; any
	# request to open settings floats in the standalone SettingsModal window.
	if is_mobile_chrome() and page in [SettingsPage.DIRECTORY, SettingsPage.STATE, SettingsPage.BATTLE_PREPARATION]:
		page = SettingsPage.PREFERENCES
	var modal := page in [SettingsPage.SHORTCUTS, SettingsPage.BATTLE_BACKGROUND, SettingsPage.BATTLE_MUSIC, SettingsPage.PREFERENCES]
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
		# snapping back to the perspective roster while the Settings Window is open.
		$Layout/SettingsPanel.visible = _settings_return != ReturnPage.INSPECTION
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
	_preferences_settings.close()
	$Layout/SettingsPanel.show()
	$Layout/SettingsPanel/PopupBody.hide()
	$Layout/SettingsPanel/Close.hide()
	$Layout/SettingsPanel/Title.hide()
	var content_layout := $Layout/SettingsPanel/ContentLayouts.get_node("State") as Control
	($Layout/SettingsPanel/Content as Control).offset_top = content_layout.offset_top
	for side: String in ["left","right","bottom"]: ($Layout/SettingsPanel/Content as MarginContainer).add_theme_constant_override("margin_"+side, int(content_layout.get_meta("content_margin")))
	if page in [SettingsPage.STATE, SettingsPage.BATTLE_PREPARATION]: $Layout/SettingsPanel.add_theme_stylebox_override("panel",content_layout.get_meta("panel_style") as StyleBox)
	else: $Layout/SettingsPanel.remove_theme_stylebox_override("panel")
	$Layout/SettingsPanel/Content/Directory.show()
	if _settings_page == SettingsPage.STATE: _directory_tools.show_state_preparation()
	elif _settings_page == SettingsPage.BATTLE_PREPARATION: _directory_tools.show_battle_preparation()
	else: _directory_tools.show_section(RocoEdgeQuickActions.Section.TOOLS)
	_sync_scope()
	_fit()
	settings_visibility_changed.emit(true)
	return true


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
	for name: String in ["Inspect", "PrepareState", "PrepareBattle", "More", "Appearance"]:
		$Layout/QuickBar.get_node(name).disabled = _input_blocked
	_sync_quick_button($Layout/QuickBar/RecoverAll, _tools._view.recover_all)
	_sync_quick_button($Layout/QuickBar/StoreAll, _tools._view.store_all)
	_sync_quick_button($Layout/QuickBar/SwitchServer, _tools._view.switch_server)
	_sync_quick_button($Layout/QuickBar/Relogin, _tools._view.relogin)
	_sync_quick_button($Layout/QuickBar/AutoRecovery, _tools._view.recovery)
	$Layout/QuickBar/AutoRecovery.set_pressed_no_signal(_tools._view.recovery.button_pressed)
	$Layout/QuickBar/AutoRecovery.text = "战后恢复 · %s" % ("开启" if _tools._view.recovery.button_pressed else "关闭")
	_preferences_settings.sync_recovery(_tools._view.recovery.button_pressed, _tools._view.recovery.disabled, _tools._view.recovery_method.get_selected_id(), _tools._view.recovery_method.disabled)
	var active_footer := _settings_page if _inline_settings() else (SettingsPage.DIRECTORY if _settings_open and _settings_return == ReturnPage.DIRECTORY else SettingsPage.STATE if _settings_open and _settings_return == ReturnPage.STATE else SettingsPage.BATTLE_PREPARATION if _settings_open and _settings_return == ReturnPage.BATTLE_PREPARATION else -1)
	$Layout/QuickBar/Inspect.set_pressed_no_signal(active_footer == -1)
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


func _return_to_inspection() -> void:
	if _input_blocked: return
	close_settings()
	_refresh_inline_actions()


func _inline_feedback(message: String) -> void:
	if not message.is_empty(): feedback_changed.emit(message)


func _on_settings_shield(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_back_from_settings()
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
		RocoEdgeCombatDiagnostics.Level.WARN if problem else RocoEdgeCombatDiagnostics.Level.DEBUG,
		"layout_invalid" if problem else "layout_state",
		"viewport=%s scale=%s scope=%d right=%s stage=%s own=%s rival=%s issues=%s" % [size, _layout.scale, _scope, _right, battle, own, rival, issues])


func shortcut_settings() -> RocoEdgeControlSettingsPanel:
	return _shortcuts


func scope() -> Scope:
	return _scope


func _restore_layout() -> void:
	if _runtime_host == null: return
	var choices: RocoEdgeToolChoices = _runtime_host.tool_preferences().choices()
	if choices == null: return
	_restoring_layout = true
	_resume_scope = choices.resume_scope()
	_log_first = choices.log_first()
	var community := choices.community_descriptions()
	if community != _community_descriptions:
		_community_descriptions = community
		if is_instance_valid(_tooltip) and _tooltip.visible: _show_tooltip()
	if _log_layout != null: _log_layout.select(1 if _log_first else 0)
	set_scope(choices.scope())
	_set_placement(choices.placement())
	set_dark_appearance(choices.dark_appearance())
	set_cell_layout(choices.cell_layout())
	set_skill_pp_bar(choices.skill_pp_bar())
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
