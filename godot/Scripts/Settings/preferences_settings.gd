extends VBoxContainer
class_name RocoEdgePreferencesSettings

enum Category { DISPLAY, COMBAT, REPLAY, BACKGROUND, MUSIC, PET_MODELS, SHORTCUTS, CACHE }

signal close_requested
signal category_selected(category: int)
signal scope_selected(index: int)
signal placement_selected(index: int)
signal log_layout_selected(index: int)
signal cell_layout_selected(index: int)
signal appearance_selected(dark: bool)
signal auto_recovery_toggled(enabled: bool)
signal recovery_method_selected(index: int)

const TOGGLE_ON_TEXT := "已开启"
const TOGGLE_OFF_TEXT := "已关闭"

const CATEGORY_TITLES: Dictionary[int, String] = {
	Category.DISPLAY: "透视与界面",
	Category.COMBAT: "对战与恢复",
	Category.REPLAY: "录像与回放",
	Category.BACKGROUND: "对战背景",
	Category.MUSIC: "战斗音乐",
	Category.PET_MODELS: "宠物模型",
	Category.SHORTCUTS: "快捷键",
	Category.CACHE: "存储与缓存",
}

const CATEGORY_SUBTITLES: Dictionary[int, String] = {
	Category.DISPLAY: "自定义桌面端透视面板的显示区域、布局方式与亮暗配色",
	Category.COMBAT: "配置战后自动恢复策略、技能悬停说明来源与战斗静音",
	Category.REPLAY: "控制本机战斗录像回放时的技能模拟点击表现",
	Category.BACKGROUND: "导入自定义图片或选用游戏地图作为对战背景，并调整透明度与亮度",
	Category.MUSIC: "替换本地战斗背景音乐或切换战斗静音状态，实时生效",
	Category.PET_MODELS: "导入、启用或切换本机宠物模型包，优先使用真实战斗模型",
	Category.SHORTCUTS: "自定义透视面板、底栏切换与快捷工具栏的全局键盘快捷键",
	Category.CACHE: "查看本机资源缓存占用，并在非战斗期间手动清理",
}

var _input_blocked := false
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _syncing := false
var _music_available := false
var _recovery_disabled := true
var _recovery_method_disabled := true
var _category := Category.DISPLAY
var _cache_clearing := false
var _cache_confirming := false

@onready var _close_button: Button = $HeaderBar/Row/Close
@onready var _nav_display: Button = $Body/Sidebar/Nav/NavDisplay
@onready var _nav_combat: Button = $Body/Sidebar/Nav/NavCombat
@onready var _nav_replay: Button = $Body/Sidebar/Nav/NavReplay
@onready var _nav_background: Button = $Body/Sidebar/Nav/NavBackground
@onready var _nav_music: Button = $Body/Sidebar/Nav/NavMusic
@onready var _nav_pet_models: Button = $Body/Sidebar/Nav/NavPetModels
@onready var _nav_shortcuts: Button = $Body/Sidebar/Nav/NavShortcuts
@onready var _nav_cache: Button = $Body/Sidebar/Nav/NavCache
@onready var _page_title: Label = $Body/RightPane/Stack/PageHeader/Title
@onready var _page_subtitle: Label = $Body/RightPane/Stack/PageHeader/Subtitle
@onready var _prefs_scroll: ScrollContainer = $Body/RightPane/Stack/PageBody/PrefsScroll
@onready var _display_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage
@onready var _combat_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage
@onready var _replay_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage
@onready var _background_wrap: Control = $Body/RightPane/Stack/PageBody/BackgroundWrap
@onready var _background: RocoEdgeBackgroundSettings = $Body/RightPane/Stack/PageBody/BackgroundWrap/Background
@onready var _music_wrap: Control = $Body/RightPane/Stack/PageBody/MusicWrap
@onready var _music: RocoEdgeCombatMusicSettings = $Body/RightPane/Stack/PageBody/MusicWrap/Music
@onready var _pet_models_wrap: Control = $Body/RightPane/Stack/PageBody/PetModelsWrap
@onready var _pet_models: RocoEdgePetModelPackSettings = $Body/RightPane/Stack/PageBody/PetModelsWrap/PetModels
@onready var _shortcuts_wrap: Control = $Body/RightPane/Stack/PageBody/ShortcutsWrap
@onready var _shortcuts: RocoEdgeControlSettingsPanel = $Body/RightPane/Stack/PageBody/ShortcutsWrap/Shortcuts
@onready var _cache_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CachePage
@onready var _cache_usage: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CachePage/Body/UsageRow/Usage
@onready var _cache_clear: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CachePage/Body/UsageRow/Clear
@onready var _cache_status: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CachePage/Body/Status
@onready var _cache_confirm_timer: Timer = $CacheConfirmTimer

@onready var _scope: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/Body/ScopeRow/Control
@onready var _placement: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/Body/PlacementRow/Control
@onready var _log_layout_divider: HSeparator = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/Body/DividerLogLayout
@onready var _log_layout_row: HBoxContainer = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/Body/LogLayoutRow
@onready var _log_layout: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/Body/LogLayoutRow/Control
@onready var _cell_layout: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/Body/CellLayoutRow/Control
@onready var _appearance: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/Body/AppearanceRow/Control
@onready var _auto_recovery: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage/Body/AutoRecoveryRow/Control
@onready var _recovery_method: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage/Body/RecoveryMethodRow/Control
@onready var _community_descriptions: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage/Body/CommunityRow/Control
@onready var _skill_pp_bar: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/Body/PpBarRow/Control
@onready var _combat_music_mute: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage/Body/MusicMuteRow/Control
@onready var _replay_skill_click: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/ReplayClickRow/Control


func _ready() -> void:
	_close_button.pressed.connect(func() -> void: close_requested.emit())
	_nav_display.pressed.connect(_pick_category.bind(Category.DISPLAY))
	_nav_combat.pressed.connect(_pick_category.bind(Category.COMBAT))
	_nav_replay.pressed.connect(_pick_category.bind(Category.REPLAY))
	_nav_background.pressed.connect(_pick_category.bind(Category.BACKGROUND))
	_nav_music.pressed.connect(_pick_category.bind(Category.MUSIC))
	_nav_pet_models.pressed.connect(_pick_category.bind(Category.PET_MODELS))
	_nav_shortcuts.pressed.connect(_pick_category.bind(Category.SHORTCUTS))
	_nav_cache.pressed.connect(_pick_category.bind(Category.CACHE))
	_scope.item_selected.connect(func(index: int) -> void:
		if not _syncing and not _input_blocked: scope_selected.emit(index))
	_placement.item_selected.connect(func(index: int) -> void:
		if not _syncing and not _input_blocked: placement_selected.emit(index))
	_log_layout.item_selected.connect(func(index: int) -> void:
		if not _syncing and not _input_blocked: log_layout_selected.emit(index))
	_cell_layout.item_selected.connect(func(index: int) -> void:
		if not _syncing and not _input_blocked: cell_layout_selected.emit(index))
	_appearance.item_selected.connect(func(index: int) -> void:
		if not _syncing and not _input_blocked: appearance_selected.emit(index == 1))
	_auto_recovery.toggled.connect(func(enabled: bool) -> void:
		_paint_switch(_auto_recovery, enabled)
		if not _syncing and not _input_blocked: auto_recovery_toggled.emit(enabled))
	_recovery_method.item_selected.connect(func(index: int) -> void:
		if not _syncing and not _input_blocked: recovery_method_selected.emit(index))
	_community_descriptions.toggled.connect(_on_community_descriptions_toggled)
	_skill_pp_bar.toggled.connect(_on_skill_pp_bar_toggled)
	_combat_music_mute.toggled.connect(_on_combat_music_mute_toggled)
	_replay_skill_click.toggled.connect(_on_replay_skill_click_toggled)
	_cache_clear.pressed.connect(_on_cache_clear_pressed)
	_cache_confirm_timer.timeout.connect(_reset_cache_confirmation)
	_apply_tool_preferences()
	_apply_music_preference(null)
	_apply_disabled()
	select_category(Category.DISPLAY, false)


func close_button() -> Button:
	return _close_button


func page_title() -> Label:
	return _page_title


func nav_button(category: Category) -> Button:
	match category:
		Category.DISPLAY: return _nav_display
		Category.COMBAT: return _nav_combat
		Category.REPLAY: return _nav_replay
		Category.BACKGROUND: return _nav_background
		Category.MUSIC: return _nav_music
		Category.PET_MODELS: return _nav_pet_models
		Category.SHORTCUTS: return _nav_shortcuts
		Category.CACHE: return _nav_cache
	return _nav_display


func scope_selector() -> RocoEdgeDesktopDropdown:
	return _scope


func placement_selector() -> RocoEdgeDesktopDropdown:
	return _placement


func log_layout_selector() -> RocoEdgeDesktopDropdown:
	return _log_layout


func cell_layout_selector() -> RocoEdgeDesktopDropdown:
	return _cell_layout


func appearance_selector() -> RocoEdgeDesktopDropdown:
	return _appearance


func auto_recovery_toggle() -> Button:
	return _auto_recovery


func recovery_method_selector() -> RocoEdgeDesktopDropdown:
	return _recovery_method


func community_descriptions_toggle() -> Button:
	return _community_descriptions


func skill_pp_bar_toggle() -> Button:
	return _skill_pp_bar


func combat_music_mute_toggle() -> Button:
	return _combat_music_mute


func replay_skill_click_toggle() -> Button:
	return _replay_skill_click


func cache_clear_button() -> Button:
	return _cache_clear


func cache_usage_label() -> Label:
	return _cache_usage


func cache_status_label() -> Label:
	return _cache_status


func select_category(category: Category, emit_change := true) -> void:
	close_popups()
	_category = category
	for item: Category in [Category.DISPLAY, Category.COMBAT, Category.REPLAY, Category.BACKGROUND, Category.MUSIC, Category.PET_MODELS, Category.SHORTCUTS, Category.CACHE]:
		nav_button(item).set_pressed_no_signal(item == category)
	_page_title.text = CATEGORY_TITLES[category]
	_page_subtitle.text = CATEGORY_SUBTITLES[category]
	var prefs_visible := category in [Category.DISPLAY, Category.COMBAT, Category.REPLAY, Category.CACHE]
	_prefs_scroll.visible = prefs_visible
	_display_page.visible = category == Category.DISPLAY
	_combat_page.visible = category == Category.COMBAT
	_replay_page.visible = category == Category.REPLAY
	_cache_page.visible = category == Category.CACHE
	_background_wrap.visible = category == Category.BACKGROUND
	_music_wrap.visible = category == Category.MUSIC
	_pet_models_wrap.visible = category == Category.PET_MODELS
	_shortcuts_wrap.visible = category == Category.SHORTCUTS
	if prefs_visible:
		_prefs_scroll.scroll_vertical = 0
	if category == Category.BACKGROUND:
		_background.open(RocoEdgeBackgroundSettings.Target.BATTLE)
	else:
		_background.close()
	if category == Category.MUSIC:
		_music.open()
	else:
		_music.close()
	if category == Category.PET_MODELS:
		_pet_models.open()
	else:
		_pet_models.close()
	if category == Category.CACHE:
		_refresh_cache_state()
	else:
		_reset_cache_confirmation()
	if emit_change:
		category_selected.emit(category)


func _pick_category(category: Category) -> void:
	if _input_blocked or _shortcuts.is_capturing():
		nav_button(_category).set_pressed_no_signal(true)
		nav_button(category).set_pressed_no_signal(category == _category)
		return
	select_category(category, true)


func bind(host: Variant) -> void:
	_binding.disconnect_all()
	_host = host
	_music_available = host != null and host.has_method("combat_music_preference")
	if host != null:
		if host.has_method("tool_preferences") and host.has_signal("tool_preferences_changed"):
			_binding.connect_to(host, &"tool_preferences_changed", _apply_tool_preferences)
		if _music_available and host.has_signal("combat_music_preference_changed"):
			_binding.connect_to(host, &"combat_music_preference_changed", _apply_music_preference)
		if host.has_signal("asset_cache_cleared"):
			_binding.connect_to(host, &"asset_cache_cleared", _on_asset_cache_cleared)
		if host.has_signal("combat_state_changed"):
			_binding.connect_to(host, &"combat_state_changed", _on_cache_admission_hint)
		if host.has_signal("asset_request_slot_available"):
			_binding.connect_to(host, &"asset_request_slot_available", _on_cache_admission_hint)
	_cache_clearing = false
	_reset_cache_confirmation()
	if _category == Category.CACHE:
		_refresh_cache_state()
	else:
		_refresh_cache_button()
	_pet_models.bind(host)
	_apply_tool_preferences()
	_apply_music_preference(_host.combat_music_preference() if _music_available else null)
	_apply_disabled()


func open(category: Category = Category.DISPLAY) -> void:
	visible = true
	_apply_tool_preferences()
	_apply_music_preference(_host.combat_music_preference() if _music_available and _host != null else null)
	_apply_disabled()
	_reset_cache_confirmation()
	_refresh_cache_button()
	select_category(category, false)


func close() -> void:
	close_popups()
	_background.close()
	_music.close()
	_pet_models.close()
	_reset_cache_confirmation()
	visible = false


func set_input_blocked(blocked: bool) -> void:
	_input_blocked = blocked
	if blocked:
		close_popups()
	_apply_disabled()


func sync_display(scope: int, right: bool, log_first: bool, cell_layout: int, dark: bool, digest_visible: bool) -> void:
	if not is_node_ready():
		return
	_syncing = true
	_scope.select(scope)
	_placement.select(1 if right else 0)
	_log_layout_divider.visible = digest_visible
	_log_layout_row.visible = digest_visible
	_log_layout.select(1 if log_first else 0)
	_cell_layout.select(cell_layout)
	_appearance.select(1 if dark else 0)
	_syncing = false


func sync_recovery(enabled: bool, recovery_disabled: bool, method_id: int, method_disabled: bool) -> void:
	_recovery_disabled = recovery_disabled
	_recovery_method_disabled = method_disabled
	if not is_node_ready():
		return
	_syncing = true
	_set_switch(_auto_recovery, enabled)
	if method_id > 0:
		var index := _recovery_method.get_item_index(method_id)
		if index >= 0:
			_recovery_method.select(index)
	_syncing = false
	_apply_disabled()


func has_open_popup() -> bool:
	if not is_node_ready():
		return false
	for selector: RocoEdgeDesktopDropdown in _selectors():
		if selector.is_menu_open():
			return true
	return false


func close_popups() -> void:
	if not is_node_ready():
		return
	for selector: RocoEdgeDesktopDropdown in _selectors():
		selector.close_menu()


func _selectors() -> Array[RocoEdgeDesktopDropdown]:
	return [_scope, _placement, _log_layout, _cell_layout, _appearance, _recovery_method]


func _apply_disabled() -> void:
	if not is_node_ready():
		return
	for selector: RocoEdgeDesktopDropdown in [_scope, _placement, _log_layout, _cell_layout, _appearance]:
		selector.disabled = _input_blocked
	_auto_recovery.disabled = _input_blocked or _recovery_disabled
	_recovery_method.disabled = _input_blocked or _recovery_method_disabled
	_community_descriptions.disabled = _input_blocked
	_skill_pp_bar.disabled = _input_blocked
	_replay_skill_click.disabled = _input_blocked
	_combat_music_mute.disabled = _input_blocked or not _music_available
	_pet_models.set_input_blocked(_input_blocked)
	_refresh_cache_button()
	for toggle: Button in [_auto_recovery, _community_descriptions, _skill_pp_bar, _replay_skill_click, _combat_music_mute]:
		toggle.modulate = Color(1, 1, 1, 0.48 if toggle.disabled else 1.0)


func _apply_tool_preferences() -> void:
	if not is_node_ready():
		return
	var choices: RocoEdgeToolChoices = null
	if _host != null and _host.has_method("tool_preferences"):
		var prefs: RocoEdgeToolPreferences = _host.tool_preferences()
		if prefs != null:
			choices = prefs.choices()
	_syncing = true
	_set_switch(_replay_skill_click, choices == null or choices.replay_skill_click())
	_set_switch(_community_descriptions, choices != null and choices.community_descriptions())
	_set_switch(_skill_pp_bar, choices != null and choices.skill_pp_bar())
	_syncing = false


func _apply_music_preference(preference: RocoEdgeCombatMusicPreference) -> void:
	if not is_node_ready():
		return
	var muted := preference != null and preference.muted()
	_syncing = true
	_set_switch(_combat_music_mute, muted)
	_syncing = false
	_combat_music_mute.disabled = _input_blocked or not _music_available
	_combat_music_mute.modulate = Color(1, 1, 1, 0.48 if _combat_music_mute.disabled else 1.0)


func _cache_host_ready() -> bool:
	return _host != null and _host.has_method("asset_cache_clear_allowed") and _host.asset_cache_clear_allowed()


func _refresh_cache_button() -> void:
	if not is_node_ready():
		return
	_cache_clear.disabled = _input_blocked or _cache_clearing or not _cache_host_ready()
	_cache_clear.modulate = Color(1, 1, 1, 0.48 if _cache_clear.disabled else 1.0)


func _refresh_cache_state() -> void:
	if not is_node_ready():
		return
	if _host != null and _host.has_method("asset_cache_usage_bytes"):
		var bytes := int(_host.asset_cache_usage_bytes())
		_cache_usage.text = "当前占用：%s" % (_format_cache_bytes(bytes) if bytes >= 0 else "未知")
	else:
		_cache_usage.text = "当前占用：未知"
	_refresh_cache_button()


func _on_cache_admission_hint() -> void:
	if _category == Category.CACHE:
		_refresh_cache_button()


func _on_cache_clear_pressed() -> void:
	if _input_blocked or _cache_clearing or not _cache_host_ready():
		return
	if not _cache_confirming:
		_cache_confirming = true
		_cache_clear.text = "再次点击确认清理"
		_cache_status.text = "清理时将保留当前宠物背包中的缓存，其余资源下次使用时重新下载。"
		_cache_status.visible = true
		_cache_confirm_timer.start()
		return
	_reset_cache_confirmation()
	if not _host.has_method("clear_asset_cache") or not _host.clear_asset_cache():
		_cache_status.text = "当前无法清理缓存：请结束战斗、等待资源加载完成后再试。"
		_cache_status.visible = true
		_refresh_cache_button()
		return
	_cache_clearing = true
	_cache_status.text = "正在清理缓存…"
	_cache_status.visible = true
	_refresh_cache_button()


func _on_asset_cache_cleared(_success: bool, message: String) -> void:
	_cache_clearing = false
	_cache_status.text = message
	_cache_status.visible = not message.is_empty()
	_reset_cache_confirmation()
	_refresh_cache_state()


func _reset_cache_confirmation() -> void:
	_cache_confirming = false
	if not is_node_ready():
		return
	_cache_confirm_timer.stop()
	if not _cache_clearing:
		_cache_clear.text = "清理缓存"


static func _format_cache_bytes(bytes: int) -> String:
	if bytes < 1024:
		return "%d B" % bytes
	if bytes < 1024 * 1024:
		return "%.1f KB" % (bytes / 1024.0)
	if bytes < 1024 * 1024 * 1024:
		return "%.1f MB" % (bytes / 1048576.0)
	return "%.2f GB" % (bytes / 1073741824.0)


static func _set_switch(button: Button, enabled: bool) -> void:
	button.set_pressed_no_signal(enabled)
	_paint_switch(button, enabled)


static func _paint_switch(button: Button, enabled: bool) -> void:
	var state := button.get_node_or_null("Layout/State") as Label
	if state != null:
		state.text = TOGGLE_ON_TEXT if enabled else TOGGLE_OFF_TEXT
	var off_track := button.get_node_or_null("Layout/Track/Off") as Control
	var on_track := button.get_node_or_null("Layout/Track/On") as Control
	if off_track != null:
		off_track.visible = not enabled
	if on_track != null:
		on_track.visible = enabled


func switch_state_text(button: Button) -> String:
	var state := button.get_node_or_null("Layout/State") as Label
	return state.text if state != null else ""


func _on_community_descriptions_toggled(enabled: bool) -> void:
	_paint_switch(_community_descriptions, enabled)
	if _syncing or _input_blocked or _host == null or not _host.has_method("remember_tool_community_descriptions"):
		return
	_host.remember_tool_community_descriptions(enabled)


func _on_skill_pp_bar_toggled(enabled: bool) -> void:
	_paint_switch(_skill_pp_bar, enabled)
	if _syncing or _input_blocked or _host == null or not _host.has_method("remember_tool_skill_pp_bar"):
		return
	_host.remember_tool_skill_pp_bar(enabled)


func _on_combat_music_mute_toggled(muted: bool) -> void:
	_paint_switch(_combat_music_mute, muted)
	if _syncing or _input_blocked or not _music_available or _host == null or not _host.has_method("set_combat_music_muted"):
		return
	_host.set_combat_music_muted(muted)


func _on_replay_skill_click_toggled(enabled: bool) -> void:
	_paint_switch(_replay_skill_click, enabled)
	if _syncing or _input_blocked or _host == null or not _host.has_method("remember_tool_replay_skill_click"):
		return
	_host.remember_tool_replay_skill_click(enabled)


func _exit_tree() -> void:
	_binding.disconnect_all()
