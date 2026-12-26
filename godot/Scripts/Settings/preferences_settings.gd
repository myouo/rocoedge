extends VBoxContainer
class_name RocoEdgePreferencesSettings

enum Category { DISPLAY, WINDOW, PERFORMANCE, COMBAT, REPLAY, BATTLE_HUD, BACKGROUND, MUSIC, PET_MODELS, SHORTCUTS, CONFIG, CACHE }

signal close_requested
signal category_selected(category: int)
signal workspace_layout_selected(mode: int)
signal scope_selected(index: int)
signal placement_selected(index: int)
signal log_layout_selected(index: int)
signal cell_layout_selected(index: int)
signal appearance_selected(dark: bool)
signal color_scheme_selected(scheme: int)
signal auto_recovery_toggled(enabled: bool)
signal recovery_method_selected(index: int)
signal startup_window_selected(mode: int)
signal hud_interactive_edit_requested

const TOGGLE_ON_TEXT := "已开启"
const TOGGLE_OFF_TEXT := "已关闭"

const CATEGORY_TITLES: Dictionary[int, String] = {
	Category.DISPLAY: "透视与排版",
	Category.WINDOW: "窗口与标题栏",
	Category.PERFORMANCE: "画面与性能",
	Category.COMBAT: "对战与恢复",
	Category.REPLAY: "录像与回放",
	Category.BATTLE_HUD: "战斗 HUD",
	Category.BACKGROUND: "对战背景",
	Category.MUSIC: "战斗音乐",
	Category.PET_MODELS: "宠物模型",
	Category.SHORTCUTS: "快捷键",
	Category.CONFIG: "配置与分享",
	Category.CACHE: "存储与缓存",
}

const CATEGORY_SUBTITLES: Dictionary[int, String] = {
	Category.DISPLAY: "自定义透视面板的显示区域、布局方式、字体清晰度与亮暗配色",
	Category.WINDOW: "配置桌面端启动窗口尺寸、置顶、后台静音与标题栏显示信息",
	Category.PERFORMANCE: "调整画面帧率上限、垂直同步、图形 API、贴图格式与帧率浮层",
	Category.COMBAT: "配置战后自动恢复策略、技能悬停说明来源与战斗静音",
	Category.REPLAY: "控制本机战斗录像回放时的技能模拟点击表现",
	Category.BATTLE_HUD: "自定义战斗主画面中各 HUD 模块的位置偏移及图标、文字显示开关",
	Category.BACKGROUND: "导入自定义图片或选用游戏地图作为对战背景，并调整透明度与亮度",
	Category.MUSIC: "替换本地战斗背景音乐或切换战斗静音状态，实时生效",
	Category.PET_MODELS: "导入、启用或切换本机宠物模型包，优先使用真实战斗模型",
	Category.SHORTCUTS: "自定义透视面板、底栏切换与快捷工具栏的全局键盘快捷键",
	Category.CONFIG: "生成或导入紧凑 RE2 配置码（兼容大小写），或导出/导入 JSON 配置文件",
	Category.CACHE: "查看本机资源缓存占用，并在非战斗期间手动清理",
}

const DRAG_SCROLL_DEADZONE := 6.0

var _input_blocked := false
var _mobile := false
var _desktop_scope_hint := ""
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _syncing := false
var _tool_preferences_ready := false
var _tool_preferences_error := ""
var _preference_failure_message := ""
var _preference_failure_tooltip := ""
var _music_available := false
var _recovery_disabled := true
var _recovery_method_disabled := true
var _category := Category.DISPLAY
var _auto_aspect_tier := RocoEdgeMobileLayoutSolver.AspectTier.STANDARD_WIDE
var _cache_clearing := false
var _cache_confirming := false
var _drag_active := false
var _drag_moved := false
var _drag_origin_y := 0.0
var _drag_origin_scroll := 0
var _last_gaf_texture_format := 0
var _battle_hud: RocoEdgeBattleHudPreferences = null
var _pre_original_look_hud: RocoEdgeBattleHudPreferences = null
var _replay_timing: RocoEdgeReplayTimingPreferences = null
var _registered_mark_ids: PackedStringArray = PackedStringArray()
var _registered_mark_names: PackedStringArray = PackedStringArray()
var _visible_mark_ids: PackedStringArray = PackedStringArray()

@onready var _close_button: Button = $HeaderBar/Row/Close
@onready var _nav_display: Button = $Body/Sidebar/Nav/NavDisplay
@onready var _nav_window: Button = $Body/Sidebar/Nav/NavWindow
@onready var _nav_performance: Button = $Body/Sidebar/Nav/NavPerformance
@onready var _nav_combat: Button = $Body/Sidebar/Nav/NavCombat
@onready var _nav_replay: Button = $Body/Sidebar/Nav/NavReplay
@onready var _nav_battle_hud: Button = $Body/Sidebar/Nav/NavBattleHud
@onready var _nav_background: Button = $Body/Sidebar/Nav/NavBackground
@onready var _nav_music: Button = $Body/Sidebar/Nav/NavMusic
@onready var _nav_pet_models: Button = $Body/Sidebar/Nav/NavPetModels
@onready var _modules_group: Label = $Body/Sidebar/Nav/ModulesGroup
@onready var _nav_shortcuts: Button = $Body/Sidebar/Nav/NavShortcuts
@onready var _nav_config: Button = $Body/Sidebar/Nav/NavConfig
@onready var _nav_cache: Button = $Body/Sidebar/Nav/NavCache
@onready var _page_title: Label = $Body/RightPane/Stack/PageHeader/Title
@onready var _page_subtitle: Label = $Body/RightPane/Stack/PageHeader/Subtitle
@onready var _prefs_notice: HBoxContainer = $Body/RightPane/Stack/PrefsNotice
@onready var _prefs_notice_text: Label = $Body/RightPane/Stack/PrefsNotice/Text
@onready var _prefs_notice_retry: Button = $Body/RightPane/Stack/PrefsNotice/Retry
@onready var _prefs_scroll: ScrollContainer = $Body/RightPane/Stack/PageBody/PrefsScroll
@onready var _display_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage
@onready var _window_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage
@onready var _performance_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage
@onready var _combat_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage
@onready var _replay_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage
@onready var _pet_switch_mode: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchModeRow/Control
@onready var _pet_switch_fixed_row: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchFixedRow
@onready var _pet_switch_fixed: HSlider = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchFixedRow/Slider
@onready var _pet_switch_fixed_value: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchFixedRow/Value
@onready var _pet_switch_min_row: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchMinRow
@onready var _pet_switch_min: HSlider = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchMinRow/Slider
@onready var _pet_switch_min_value: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchMinRow/Value
@onready var _pet_switch_max_row: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchMaxRow
@onready var _pet_switch_max: HSlider = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchMaxRow/Slider
@onready var _pet_switch_max_value: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PetSwitchMaxRow/Value
@onready var _post_skill_mode: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillModeRow/Control
@onready var _post_skill_fixed_row: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillFixedRow
@onready var _post_skill_fixed: HSlider = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillFixedRow/Slider
@onready var _post_skill_fixed_value: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillFixedRow/Value
@onready var _post_skill_min_row: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillMinRow
@onready var _post_skill_min: HSlider = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillMinRow/Slider
@onready var _post_skill_min_value: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillMinRow/Value
@onready var _post_skill_max_row: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillMaxRow
@onready var _post_skill_max: HSlider = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillMaxRow/Slider
@onready var _post_skill_max_value: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/PostSkillMaxRow/Value
@onready var _battle_hud_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage
@onready var _hud_group: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudPositionCard/Body/HudGroupRow/Control
@onready var _hud_offset_x: HSlider = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudPositionCard/Body/HudOffsetXRow/Slider
@onready var _hud_offset_x_value: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudPositionCard/Body/HudOffsetXRow/Value
@onready var _hud_offset_y: HSlider = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudPositionCard/Body/HudOffsetYRow/Slider
@onready var _hud_offset_y_value: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudPositionCard/Body/HudOffsetYRow/Value
@onready var _hud_edit_interactive: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudPositionCard/Body/HudResetRow/EditInteractive
@onready var _hud_reset_group: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudPositionCard/Body/HudResetRow/ResetGroup
@onready var _hud_reset_all: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudPositionCard/Body/HudResetRow/ResetAll
@onready var _hud_show_avatars: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudAvatarsRow/Control
@onready var _hud_show_names: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudNamesRow/Control
@onready var _hud_show_ratings: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudRatingsRow/Control
@onready var _hud_show_capture_stars: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudStarsRow/Control
@onready var _hud_show_intimacy: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudIntimacyRow/Control
@onready var _hud_show_equipment: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudEquipmentRow/Control
@onready var _hud_show_summary: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudSummaryRow/Control
@onready var _hud_show_buffs: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudBuffsRow/Control
@onready var _hud_show_weather: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudWeatherRow/Control
@onready var _hud_show_battle_marks: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudBattleMarksRow/Control
@onready var _hud_show_inspector_marks: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudVisibilityCard/Body/HudInspectorMarksRow/Control
@onready var _hud_show_skill_control: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudSkillControlRow/Control
@onready var _hud_show_guard_countdown: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudGuardCountdownRow/Control
@onready var _hud_show_stage_badges: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudStageBadgesRow/Control
@onready var _hud_show_shield_bubble: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudShieldBubbleRow/Control
@onready var _hud_mark_filter_hint: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudMarkFilterRow/Info/Hint
@onready var _hud_toggle_mark_panel: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudMarkFilterRow/ToggleMarkPanel
@onready var _hud_show_all_marks: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudMarkFilterRow/ShowAllMarks
@onready var _hud_mark_filter_drawer: VBoxContainer = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudMarkFilterDrawer
@onready var _hud_mark_search: LineEdit = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudMarkFilterDrawer/FilterBar/MarkSearch
@onready var _hud_mark_only_hidden: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudMarkFilterDrawer/FilterBar/OnlyHidden
@onready var _hud_mark_list: ItemList = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudMarkFilterDrawer/MarkList
@onready var _hud_restore_original: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudOriginalLookRow/RestoreOriginal
@onready var _hud_restore_previous: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/BattleHudPage/HudEnhancementsCard/Body/HudOriginalLookRow/RestorePrevious
@onready var _background_wrap: Control = $Body/RightPane/Stack/PageBody/BackgroundWrap
@onready var _background: RocoEdgeBackgroundSettings = $Body/RightPane/Stack/PageBody/BackgroundWrap/Background
@onready var _music_wrap: Control = $Body/RightPane/Stack/PageBody/MusicWrap
@onready var _music: RocoEdgeCombatMusicSettings = $Body/RightPane/Stack/PageBody/MusicWrap/Music
@onready var _pet_models_wrap: Control = $Body/RightPane/Stack/PageBody/PetModelsWrap
@onready var _pet_models: RocoEdgePetModelPackSettings = $Body/RightPane/Stack/PageBody/PetModelsWrap/PetModels
@onready var _shortcuts_wrap: Control = $Body/RightPane/Stack/PageBody/ShortcutsWrap
@onready var _shortcuts: RocoEdgeControlSettingsPanel = $Body/RightPane/Stack/PageBody/ShortcutsWrap/Shortcuts
@onready var _prefs_scrollbar: RocoEdgeDesktopScrollbar = $Body/RightPane/Stack/PageBody/PrefsScrollbar
@onready var _config_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ConfigPage
@onready var _config_code_input: LineEdit = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ConfigPage/ConfigCodeCard/Body/CodeInput
@onready var _config_copy_code: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ConfigPage/ConfigCodeCard/Body/ConfigCodeRow/CopyCode
@onready var _config_paste_code: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ConfigPage/ConfigCodeCard/Body/ConfigCodeRow/PasteCode
@onready var _config_import_code: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ConfigPage/ConfigCodeCard/Body/ConfigCodeRow/ImportCode
@onready var _config_status: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ConfigPage/ConfigCodeCard/Body/ConfigStatus
@onready var _config_export_file: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ConfigPage/ConfigFileCard/Body/ConfigFileRow/ExportFile
@onready var _config_import_file: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ConfigPage/ConfigFileCard/Body/ConfigFileRow/ImportFile
@onready var _cache_page: Control = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CachePage
@onready var _cache_usage: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CachePage/Body/UsageRow/Usage
@onready var _cache_clear: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CachePage/Body/UsageRow/Clear
@onready var _cache_status: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CachePage/Body/Status
@onready var _config_export_dialog: FileDialog = $ConfigExportDialog
@onready var _config_import_dialog: FileDialog = $ConfigImportDialog
@onready var _cache_confirm_timer: Timer = $CacheConfirmTimer
@onready var _bc7_migration_modal: RocoEdgeBc7MigrationModal = $Bc7MigrationModal

@onready var _layout_card_auto: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/WorkspaceLayoutSection/Cards/CardAuto
@onready var _layout_card_standard: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/WorkspaceLayoutSection/Cards/CardStandard
@onready var _layout_card_ultra_wide: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/WorkspaceLayoutSection/Cards/CardUltraWide
@onready var _layout_card_compact: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/WorkspaceLayoutSection/Cards/CardCompact
@onready var _layout_card_three_column: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/WorkspaceLayoutSection/Cards/CardThreeColumn
@onready var _scope_hint: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/ScopeRow/Info/Hint
@onready var _scope: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/ScopeRow/Control
@onready var _placement: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/PlacementRow/Control
@onready var _log_layout_divider: HSeparator = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/DividerLogLayout
@onready var _log_layout_row: HBoxContainer = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/LogLayoutRow
@onready var _log_layout: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/LogLayoutRow/Control
@onready var _cell_layout: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/CellLayoutRow/Control
@onready var _appearance: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/AppearanceRow/Control
@onready var _color_scheme: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/ColorSchemeRow/Control
@onready var _flash_battle_style: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage/Body/FlashBattleStyleRow/Control
@onready var _auto_recovery: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage/Body/AutoRecoveryRow/Control
@onready var _recovery_method: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage/Body/RecoveryMethodRow/Control
@onready var _community_descriptions: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage/Body/CommunityRow/Control
@onready var _skill_pp_bar: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/LayoutCard/Body/PpBarRow/Control
@onready var _skill_font_weight: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/ClarityCard/Body/SkillFontWeightRow/Control
@onready var _text_scale: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/ClarityCard/Body/TextScaleRow/Control
@onready var _crisp_pixel_text: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/DisplayPage/ClarityCard/Body/CrispTextRow/Control
@onready var _startup_window: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/WindowCard/Body/StartupWindowRow/Control
@onready var _always_on_top: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/WindowCard/Body/AlwaysOnTopRow/Control
@onready var _mute_in_background: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/WindowCard/Body/MuteInBackgroundRow/Control
@onready var _title_show_nickname: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/TitleBarCard/Body/TitleNicknameRow/Control
@onready var _title_show_uin: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/TitleBarCard/Body/TitleUinRow/Control
@onready var _title_show_vip: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/TitleBarCard/Body/TitleVipRow/Control
@onready var _title_show_server: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/TitleBarCard/Body/TitleServerRow/Control
@onready var _title_show_scene: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/TitleBarCard/Body/TitleSceneRow/Control
@onready var _title_show_online_time: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/TitleBarCard/Body/TitleOnlineTimeRow/Control
@onready var _title_show_owl_time: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/WindowPage/TitleBarCard/Body/TitleOwlTimeRow/Control
@onready var _frame_rate_cap: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage/PerformanceCard/Body/FrameRateCapRow/Control
@onready var _vsync_mode: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage/PerformanceCard/Body/VsyncModeRow/Control
@onready var _render_driver_divider: HSeparator = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage/PerformanceCard/Body/DividerRenderDriver
@onready var _render_driver_row: HBoxContainer = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage/PerformanceCard/Body/RenderDriverRow
@onready var _render_driver_hint: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage/PerformanceCard/Body/RenderDriverRow/Info/Hint
@onready var _render_driver: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage/PerformanceCard/Body/RenderDriverRow/Control
@onready var _gaf_texture_format_hint: Label = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage/PerformanceCard/Body/GafTextureFormatRow/Info/Hint
@onready var _gaf_texture_format: RocoEdgeDesktopDropdown = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage/PerformanceCard/Body/GafTextureFormatRow/Control
@onready var _show_fps_overlay: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/PerformancePage/PerformanceCard/Body/ShowFpsOverlayRow/Control
@onready var _combat_music_mute: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/CombatPage/Body/MusicMuteRow/Control
@onready var _replay_skill_click: Button = $Body/RightPane/Stack/PageBody/PrefsScroll/PrefsPages/ReplayPage/Body/ReplayClickRow/Control


func _ready() -> void:
	_close_button.pressed.connect(func() -> void: close_requested.emit())
	_prefs_notice_retry.pressed.connect(_on_retry_tool_preferences)
	_nav_display.pressed.connect(_pick_category.bind(Category.DISPLAY))
	_nav_window.pressed.connect(_pick_category.bind(Category.WINDOW))
	_nav_performance.pressed.connect(_pick_category.bind(Category.PERFORMANCE))
	_nav_combat.pressed.connect(_pick_category.bind(Category.COMBAT))
	_nav_replay.pressed.connect(_pick_category.bind(Category.REPLAY))
	_nav_battle_hud.pressed.connect(_pick_category.bind(Category.BATTLE_HUD))
	_nav_background.pressed.connect(_pick_category.bind(Category.BACKGROUND))
	_nav_music.pressed.connect(_pick_category.bind(Category.MUSIC))
	_nav_pet_models.pressed.connect(_pick_category.bind(Category.PET_MODELS))
	_nav_shortcuts.pressed.connect(_pick_category.bind(Category.SHORTCUTS))
	_nav_config.pressed.connect(_pick_category.bind(Category.CONFIG))
	_nav_cache.pressed.connect(_pick_category.bind(Category.CACHE))
	_layout_card_auto.pressed.connect(_on_workspace_layout_card_pressed.bind(RocoEdgeMobileLayoutSolver.LayoutMode.AUTO))
	_layout_card_standard.pressed.connect(_on_workspace_layout_card_pressed.bind(RocoEdgeMobileLayoutSolver.LayoutMode.STANDARD_WIDE))
	_layout_card_ultra_wide.pressed.connect(_on_workspace_layout_card_pressed.bind(RocoEdgeMobileLayoutSolver.LayoutMode.ULTRA_WIDE))
	_layout_card_compact.pressed.connect(_on_workspace_layout_card_pressed.bind(RocoEdgeMobileLayoutSolver.LayoutMode.COMPACT_TALL))
	_layout_card_three_column.pressed.connect(_on_workspace_layout_card_pressed.bind(RocoEdgeMobileLayoutSolver.LayoutMode.THREE_COLUMN))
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
	_color_scheme.item_selected.connect(func(index: int) -> void:
		if not _syncing and not _input_blocked: color_scheme_selected.emit(index))
	_auto_recovery.toggled.connect(func(enabled: bool) -> void:
		_paint_switch(_auto_recovery, enabled)
		if not _syncing and not _input_blocked: auto_recovery_toggled.emit(enabled))
	_recovery_method.item_selected.connect(func(index: int) -> void:
		if not _syncing and not _input_blocked: recovery_method_selected.emit(index))
	_flash_battle_style.toggled.connect(_on_flash_battle_style_toggled)
	_community_descriptions.toggled.connect(_on_community_descriptions_toggled)
	_skill_pp_bar.toggled.connect(_on_skill_pp_bar_toggled)
	_skill_font_weight.item_selected.connect(_on_display_clarity_changed)
	_text_scale.item_selected.connect(_on_display_clarity_changed)
	_crisp_pixel_text.toggled.connect(_on_crisp_pixel_text_toggled)
	_startup_window.item_selected.connect(_on_startup_window_selected)
	_frame_rate_cap.item_selected.connect(_on_display_performance_changed)
	_vsync_mode.item_selected.connect(_on_display_performance_changed)
	_render_driver.item_selected.connect(_on_display_performance_changed)
	_gaf_texture_format.item_selected.connect(_on_gaf_texture_format_selected)
	for toggle: Button in _performance_toggles():
		toggle.toggled.connect(_on_display_performance_toggled.bind(toggle))
	for toggle: Button in _title_bar_toggles():
		toggle.toggled.connect(_on_window_title_toggled.bind(toggle))
	_hud_group.item_selected.connect(_on_hud_group_selected)
	_hud_offset_x.value_changed.connect(_on_hud_offset_changed)
	_hud_offset_y.value_changed.connect(_on_hud_offset_changed)
	_hud_edit_interactive.pressed.connect(func() -> void: hud_interactive_edit_requested.emit())
	_hud_reset_group.pressed.connect(_on_hud_reset_group)
	_hud_reset_all.pressed.connect(_on_hud_reset_all)
	for toggle: Button in _battle_hud_toggles():
		toggle.toggled.connect(_on_battle_hud_toggled.bind(toggle))
	_hud_toggle_mark_panel.toggled.connect(_on_hud_mark_panel_toggled)
	_hud_show_all_marks.pressed.connect(_on_hud_show_all_marks)
	_hud_mark_search.text_changed.connect(_on_hud_mark_filter_changed)
	_hud_mark_only_hidden.toggled.connect(_on_hud_mark_only_hidden_toggled)
	_hud_mark_list.item_clicked.connect(_on_hud_mark_list_item_clicked)
	_hud_restore_original.pressed.connect(_on_hud_restore_original_look)
	_hud_restore_previous.pressed.connect(_on_hud_restore_previous_look)
	_config_code_input.text_submitted.connect(_on_config_code_submitted)
	_config_copy_code.pressed.connect(_on_copy_config_code)
	_config_paste_code.pressed.connect(_on_paste_config_code)
	_config_import_code.pressed.connect(_on_import_config_code)
	_config_export_file.pressed.connect(_on_export_config_file_pressed)
	_config_import_file.pressed.connect(_on_import_config_file_pressed)
	_config_export_dialog.file_selected.connect(_on_config_export_path_selected)
	_config_import_dialog.file_selected.connect(_on_config_import_path_selected)
	_pet_switch_mode.item_selected.connect(_on_replay_timing_mode_selected)
	_post_skill_mode.item_selected.connect(_on_replay_timing_mode_selected)
	for slider: HSlider in [_pet_switch_fixed, _pet_switch_min, _pet_switch_max, _post_skill_fixed, _post_skill_min, _post_skill_max]:
		slider.value_changed.connect(_on_replay_timing_slider_changed)
	_combat_music_mute.toggled.connect(_on_combat_music_mute_toggled)
	_replay_skill_click.toggled.connect(_on_replay_skill_click_toggled)
	_cache_clear.pressed.connect(_on_cache_clear_pressed)
	_cache_confirm_timer.timeout.connect(_reset_cache_confirmation)
	_prefs_scroll.gui_input.connect(_on_prefs_scroll_gui_input)
	_prefs_scroll.get_v_scroll_bar().value_changed.connect(_on_prefs_scroll_changed)
	_desktop_scope_hint = _scope_hint.text
	_apply_tool_preferences()
	_apply_music_preference(null)
	_apply_disabled()
	_apply_mobile_visibility()
	select_category(Category.DISPLAY, false)


func close_button() -> Button:
	return _close_button


func page_title() -> Label:
	return _page_title


func nav_button(category: Category) -> Button:
	match category:
		Category.DISPLAY: return _nav_display
		Category.WINDOW: return _nav_window
		Category.PERFORMANCE: return _nav_performance
		Category.COMBAT: return _nav_combat
		Category.REPLAY: return _nav_replay
		Category.BATTLE_HUD: return _nav_battle_hud
		Category.BACKGROUND: return _nav_background
		Category.MUSIC: return _nav_music
		Category.PET_MODELS: return _nav_pet_models
		Category.SHORTCUTS: return _nav_shortcuts
		Category.CONFIG: return _nav_config
		Category.CACHE: return _nav_cache
	return _nav_display


func workspace_layout_card(mode: int) -> Button:
	match RocoEdgeMobileLayoutSolver.clamp_layout_mode(mode):
		RocoEdgeMobileLayoutSolver.LayoutMode.STANDARD_WIDE:
			return _layout_card_standard
		RocoEdgeMobileLayoutSolver.LayoutMode.ULTRA_WIDE:
			return _layout_card_ultra_wide
		RocoEdgeMobileLayoutSolver.LayoutMode.COMPACT_TALL:
			return _layout_card_compact
		RocoEdgeMobileLayoutSolver.LayoutMode.THREE_COLUMN:
			return _layout_card_three_column
		_:
			return _layout_card_auto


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


func flash_battle_style_toggle() -> Button:
	return _flash_battle_style


func community_descriptions_toggle() -> Button:
	return _community_descriptions


func skill_pp_bar_toggle() -> Button:
	return _skill_pp_bar


func skill_font_weight_selector() -> RocoEdgeDesktopDropdown:
	return _skill_font_weight


func text_scale_selector() -> RocoEdgeDesktopDropdown:
	return _text_scale


func crisp_pixel_text_toggle() -> Button:
	return _crisp_pixel_text


func startup_window_selector() -> RocoEdgeDesktopDropdown:
	return _startup_window


func frame_rate_cap_selector() -> RocoEdgeDesktopDropdown:
	return _frame_rate_cap


func vsync_mode_selector() -> RocoEdgeDesktopDropdown:
	return _vsync_mode


func render_driver_selector() -> RocoEdgeDesktopDropdown:
	return _render_driver


func gaf_texture_format_selector() -> RocoEdgeDesktopDropdown:
	return _gaf_texture_format


func mute_in_background_toggle() -> Button:
	return _mute_in_background


func always_on_top_toggle() -> Button:
	return _always_on_top


func show_fps_overlay_toggle() -> Button:
	return _show_fps_overlay


func title_nickname_toggle() -> Button:
	return _title_show_nickname


func title_uin_toggle() -> Button:
	return _title_show_uin


func title_vip_toggle() -> Button:
	return _title_show_vip


func title_server_toggle() -> Button:
	return _title_show_server


func title_scene_toggle() -> Button:
	return _title_show_scene


func title_online_time_toggle() -> Button:
	return _title_show_online_time


func title_owl_time_toggle() -> Button:
	return _title_show_owl_time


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


func prefs_scrollbar() -> RocoEdgeDesktopScrollbar:
	return _prefs_scrollbar


func set_mobile(mobile: bool) -> void:
	if _mobile == mobile and is_node_ready():
		_apply_mobile_visibility()
		return
	_mobile = mobile
	if not is_node_ready():
		return
	_apply_mobile_visibility()
	if _mobile and _category in [Category.WINDOW, Category.PERFORMANCE, Category.SHORTCUTS]:
		if _category == Category.SHORTCUTS:
			_shortcuts.set_input_blocked(true)
			_shortcuts.set_input_blocked(_input_blocked)
		select_category(Category.DISPLAY, true)


func _apply_mobile_visibility() -> void:
	_nav_window.visible = not _mobile
	_nav_performance.visible = not _mobile
	_nav_shortcuts.visible = not _mobile
	_render_driver_divider.visible = not _mobile
	_render_driver_row.visible = not _mobile
	_refresh_render_driver_hint()
	_apply_disabled()
	_modules_group.text = "自定义" if _mobile else "自定义与控制"
	_scope_hint.text = "控制透视面板的显示区域" if _mobile else _desktop_scope_hint
	_close_button.tooltip_text = "关闭设置窗口" if _mobile else "关闭设置窗口 (Esc)"
	if _category == Category.DISPLAY:
		_page_subtitle.text = _display_subtitle()
	if _prefs_scrollbar != null:
		_prefs_scrollbar.sync.call_deferred()


func _display_subtitle() -> String:
	return CATEGORY_SUBTITLES[Category.DISPLAY]


func _refresh_render_driver_hint() -> void:
	var active := RocoEdgeDisplayPacing.active_graphics_api_label()
	if OS.get_name() == "Windows":
		_render_driver_hint.text = "当前生效：%s；可在 ANGLE（D3D11）与原生 OpenGL 间手动切换（重启生效），直播或分享屏幕掉帧时建议改用原生 OpenGL" % active
	else:
		_render_driver_hint.text = "当前生效：%s；当前平台仅内置单一兼容渲染后端，Windows 端支持在 ANGLE（D3D11）与原生 OpenGL 间手动切换" % active


func select_category(category: Category, emit_change := true) -> void:
	if _mobile and category in [Category.WINDOW, Category.PERFORMANCE, Category.SHORTCUTS]:
		category = Category.DISPLAY
	_reset_drag_scroll()
	close_popups()
	_category = category
	for item: Category in [Category.DISPLAY, Category.WINDOW, Category.PERFORMANCE, Category.COMBAT, Category.REPLAY, Category.BATTLE_HUD, Category.BACKGROUND, Category.MUSIC, Category.PET_MODELS, Category.SHORTCUTS, Category.CONFIG, Category.CACHE]:
		nav_button(item).set_pressed_no_signal(item == category)
	_page_title.text = CATEGORY_TITLES[category]
	_page_subtitle.text = _display_subtitle() if category == Category.DISPLAY else CATEGORY_SUBTITLES[category]
	var prefs_visible := category in [Category.DISPLAY, Category.WINDOW, Category.PERFORMANCE, Category.COMBAT, Category.REPLAY, Category.BATTLE_HUD, Category.CONFIG, Category.CACHE]
	_prefs_scroll.visible = prefs_visible
	_display_page.visible = category == Category.DISPLAY
	_window_page.visible = category == Category.WINDOW
	_performance_page.visible = category == Category.PERFORMANCE
	_combat_page.visible = category == Category.COMBAT
	_replay_page.visible = category == Category.REPLAY
	_battle_hud_page.visible = category == Category.BATTLE_HUD
	_config_page.visible = category == Category.CONFIG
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
	_attach_active_scrollbar(category)
	if emit_change:
		category_selected.emit(category)


func _attach_active_scrollbar(category: Category) -> void:
	if _prefs_scrollbar == null:
		return
	match category:
		Category.DISPLAY, Category.WINDOW, Category.PERFORMANCE, Category.COMBAT, Category.REPLAY, Category.BATTLE_HUD, Category.CONFIG, Category.CACHE:
			_prefs_scrollbar.attach(_prefs_scroll)
		Category.BACKGROUND:
			_prefs_scrollbar.attach(_background)
		Category.MUSIC:
			_prefs_scrollbar.attach(_music)
		Category.PET_MODELS:
			_prefs_scrollbar.attach(_pet_models)
		_:
			_prefs_scrollbar.attach(null)


func _pick_category(category: Category) -> void:
	if _mobile and category in [Category.WINDOW, Category.PERFORMANCE, Category.SHORTCUTS]:
		return
	if _input_blocked or _shortcuts.is_capturing():
		nav_button(_category).set_pressed_no_signal(true)
		nav_button(category).set_pressed_no_signal(category == _category)
		return
	select_category(category, true)


func bind(host: Variant) -> void:
	_binding.disconnect_all()
	_host = host
	_tool_preferences_ready = false
	_tool_preferences_error = ""
	_preference_failure_message = ""
	_preference_failure_tooltip = ""
	_music_available = host != null and host.has_method("combat_music_preference")
	if host != null:
		if host.has_method("tool_preferences") and host.has_signal("tool_preferences_changed"):
			_binding.connect_to(host, &"tool_preferences_changed", _on_tool_preferences_changed)
		if host.has_signal("quick_action_failed"):
			_binding.connect_to(host, &"quick_action_failed", _on_preferences_failed)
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
	_reset_drag_scroll()
	_bc7_migration_modal.close_without_cancel()
	close_popups()
	_background.close()
	_music.close()
	_pet_models.close()
	_reset_cache_confirmation()
	visible = false


func set_input_blocked(blocked: bool) -> void:
	_input_blocked = blocked
	if blocked:
		_reset_drag_scroll()
		close_popups()
	_apply_disabled()


func _reset_drag_scroll() -> void:
	_drag_active = false
	_drag_moved = false


func _on_prefs_scroll_changed(_value: float) -> void:
	close_popups()


func _on_prefs_scroll_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_LEFT:
			if mouse.pressed:
				_drag_active = true
				_drag_moved = false
				_drag_origin_y = mouse.position.y
				_drag_origin_scroll = _prefs_scroll.scroll_vertical
				_prefs_scroll.accept_event()
			else:
				if _drag_moved:
					_prefs_scroll.accept_event()
				_reset_drag_scroll()
	elif event is InputEventMouseMotion and _drag_active:
		var motion := event as InputEventMouseMotion
		if (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_reset_drag_scroll()
			return
		var delta_y := motion.position.y - _drag_origin_y
		if not _drag_moved and absf(delta_y) < DRAG_SCROLL_DEADZONE:
			return
		_drag_moved = true
		close_popups()
		var bar := _prefs_scroll.get_v_scroll_bar()
		var max_scroll := maxi(0, roundi(bar.max_value - bar.page))
		_prefs_scroll.scroll_vertical = clampi(_drag_origin_scroll - roundi(delta_y), 0, max_scroll)
		_prefs_scroll.accept_event()


func sync_display(scope: int, right: bool, log_first: bool, cell_layout: int, dark: bool, digest_visible: bool, color_scheme: int = 0) -> void:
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
	_color_scheme.select(clampi(color_scheme, 0, maxi(0, _color_scheme.item_count - 1)))
	_bc7_migration_modal.set_dark_appearance(dark)
	_syncing = false


func sync_workspace_layout(mode: int, auto_tier: int = -1) -> void:
	if auto_tier >= 0:
		_auto_aspect_tier = auto_tier
	if not is_node_ready():
		return
	var selected := RocoEdgeMobileLayoutSolver.clamp_layout_mode(mode)
	var entries: Array[int] = [
		RocoEdgeMobileLayoutSolver.LayoutMode.AUTO,
		RocoEdgeMobileLayoutSolver.LayoutMode.STANDARD_WIDE,
		RocoEdgeMobileLayoutSolver.LayoutMode.ULTRA_WIDE,
		RocoEdgeMobileLayoutSolver.LayoutMode.COMPACT_TALL,
		RocoEdgeMobileLayoutSolver.LayoutMode.THREE_COLUMN,
	]
	for item: int in entries:
		var card := workspace_layout_card(item)
		var active := item == selected
		card.set_pressed_no_signal(active)
		var check := card.get_node_or_null("Pad/Col/TitleRow/Check") as Label
		if check != null:
			check.visible = active
	var auto_caption := _layout_card_auto.get_node_or_null("Pad/Col/Caption") as Label
	if auto_caption != null:
		match _auto_aspect_tier:
			RocoEdgeMobileLayoutSolver.AspectTier.ULTRA_WIDE:
				auto_caption.text = "当前：超宽 3×2"
			RocoEdgeMobileLayoutSolver.AspectTier.COMPACT_TALL:
				auto_caption.text = "当前：紧凑 1×6"
			_:
				auto_caption.text = "当前：标准 2×3"


func _on_workspace_layout_card_pressed(mode: int) -> void:
	if _syncing or _input_blocked or not _tool_preferences_ready:
		_apply_tool_preferences()
		return
	var target := RocoEdgeMobileLayoutSolver.clamp_layout_mode(mode)
	sync_workspace_layout(target)
	workspace_layout_selected.emit(target)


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
	if _pet_models.is_picking():
		return true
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
	return [_scope, _placement, _log_layout, _cell_layout, _appearance, _color_scheme, _skill_font_weight, _text_scale, _startup_window, _frame_rate_cap, _vsync_mode, _render_driver, _gaf_texture_format, _recovery_method, _hud_group]


func _battle_hud_toggles() -> Array[Button]:
	return [
		_hud_show_avatars,
		_hud_show_names,
		_hud_show_ratings,
		_hud_show_capture_stars,
		_hud_show_intimacy,
		_hud_show_equipment,
		_hud_show_summary,
		_hud_show_buffs,
		_hud_show_weather,
		_hud_show_battle_marks,
		_hud_show_inspector_marks,
		_hud_show_skill_control,
		_hud_show_guard_countdown,
		_hud_show_stage_badges,
		_hud_show_shield_bubble,
	]


func _performance_toggles() -> Array[Button]:
	return [
		_mute_in_background,
		_always_on_top,
		_show_fps_overlay,
	]


func _title_bar_toggles() -> Array[Button]:
	return [
		_title_show_nickname,
		_title_show_uin,
		_title_show_vip,
		_title_show_server,
		_title_show_scene,
		_title_show_online_time,
		_title_show_owl_time,
	]


func _apply_disabled() -> void:
	if not is_node_ready():
		return
	var tool_disabled := _input_blocked or not _tool_preferences_ready
	for card: Button in [_layout_card_auto, _layout_card_standard, _layout_card_ultra_wide, _layout_card_compact, _layout_card_three_column]:
		card.disabled = tool_disabled
		card.modulate = Color(1, 1, 1, 0.48 if tool_disabled else 1.0)
	for selector: RocoEdgeDesktopDropdown in [_scope, _placement, _log_layout, _cell_layout, _appearance, _color_scheme, _skill_font_weight, _text_scale, _startup_window, _frame_rate_cap, _vsync_mode, _gaf_texture_format]:
		selector.disabled = tool_disabled
	_render_driver.disabled = tool_disabled or OS.get_name() != "Windows"
	_auto_recovery.disabled = _input_blocked or _recovery_disabled
	_recovery_method.disabled = _input_blocked or _recovery_method_disabled
	_flash_battle_style.disabled = tool_disabled
	_community_descriptions.disabled = tool_disabled
	_skill_pp_bar.disabled = tool_disabled
	_crisp_pixel_text.disabled = tool_disabled
	for toggle: Button in _performance_toggles():
		toggle.disabled = tool_disabled
	for toggle: Button in _title_bar_toggles():
		toggle.disabled = tool_disabled
	for toggle: Button in _battle_hud_toggles():
		toggle.disabled = tool_disabled
	_hud_group.disabled = tool_disabled
	_hud_offset_x.editable = not tool_disabled
	_hud_offset_y.editable = not tool_disabled
	_hud_edit_interactive.disabled = tool_disabled
	_hud_reset_group.disabled = tool_disabled
	_hud_reset_all.disabled = tool_disabled
	_hud_mark_search.editable = not tool_disabled
	_hud_mark_only_hidden.disabled = tool_disabled
	_hud_toggle_mark_panel.disabled = tool_disabled
	_hud_restore_original.disabled = tool_disabled
	_config_code_input.editable = not tool_disabled
	_config_copy_code.disabled = tool_disabled
	_config_paste_code.disabled = tool_disabled
	_config_import_code.disabled = tool_disabled
	_config_export_file.disabled = tool_disabled
	_config_import_file.disabled = tool_disabled
	_replay_skill_click.disabled = tool_disabled
	_pet_switch_mode.disabled = tool_disabled
	_post_skill_mode.disabled = tool_disabled
	for slider: HSlider in [_pet_switch_fixed, _pet_switch_min, _pet_switch_max, _post_skill_fixed, _post_skill_min, _post_skill_max]:
		slider.editable = not tool_disabled
	_combat_music_mute.disabled = _input_blocked or not _music_available
	_pet_models.set_input_blocked(_input_blocked)
	_prefs_scrollbar.set_input_blocked(_input_blocked)
	_refresh_cache_button()
	var toggles: Array[Button] = [_auto_recovery, _flash_battle_style, _community_descriptions, _skill_pp_bar, _crisp_pixel_text, _replay_skill_click, _combat_music_mute]
	toggles.append_array(_performance_toggles())
	toggles.append_array(_title_bar_toggles())
	toggles.append_array(_battle_hud_toggles())
	for toggle: Button in toggles:
		toggle.modulate = Color(1, 1, 1, 0.48 if toggle.disabled else 1.0)
	var notice_message := _preference_failure_message
	if notice_message.is_empty() and not _tool_preferences_ready:
		notice_message = _tool_preferences_error
	_prefs_notice.visible = not notice_message.is_empty()
	_prefs_notice_text.text = notice_message
	_prefs_notice_text.tooltip_text = _preference_failure_tooltip if not _preference_failure_message.is_empty() else notice_message
	_prefs_notice_retry.visible = not _tool_preferences_ready and _host != null and _host.has_method("reload_tool_preferences")
	_prefs_notice_retry.disabled = _input_blocked


func _on_tool_preferences_changed() -> void:
	_preference_failure_message = ""
	_preference_failure_tooltip = ""
	_apply_tool_preferences()


func _on_preferences_failed(error: RocoEdgeRuntimeError) -> void:
	if error == null or error.code() != "tools.preference_failed":
		return
	var message := error.message()
	if message.is_empty():
		message = "工具偏好操作失败"
	if error.retryability() == RocoEdgeRuntimeError.RETRYABILITY_RETRYABLE:
		message += "（可重试）"
	_preference_failure_message = message
	var retryability := "可重试" if error.retryability() == RocoEdgeRuntimeError.RETRYABILITY_RETRYABLE else "不可自动重试"
	_preference_failure_tooltip = "错误：%s\n重试性：%s" % [error.code(), retryability]
	_apply_tool_preferences()


func _on_retry_tool_preferences() -> void:
	if _input_blocked or _host == null or not _host.has_method("reload_tool_preferences"):
		return
	if not _host.reload_tool_preferences():
		_apply_tool_preferences()


func _apply_tool_preferences() -> void:
	if not is_node_ready():
		return
	var choices: RocoEdgeToolChoices = null
	var load_error := ""
	if _host == null:
		load_error = "工具偏好尚未绑定宿主"
	elif not _host.has_method("tool_preferences"):
		load_error = "当前宿主不提供工具偏好"
	else:
		var prefs: RocoEdgeToolPreferences = _host.tool_preferences()
		if prefs == null:
			load_error = "工具偏好尚未初始化"
		else:
			choices = prefs.choices()
			if choices == null:
				load_error = prefs.error_message()
				if load_error.is_empty():
					load_error = "工具偏好读取失败"
	_tool_preferences_ready = choices != null
	_tool_preferences_error = load_error
	if choices == null:
		_apply_disabled()
		return
	_syncing = true
	sync_workspace_layout(choices.workspace_layout())
	_set_switch(_replay_skill_click, choices.replay_skill_click())
	_set_switch(_flash_battle_style, choices.flash_battle_style())
	_set_switch(_community_descriptions, choices.community_descriptions())
	_set_switch(_skill_pp_bar, choices.skill_pp_bar())
	_skill_font_weight.select(choices.skill_font_weight())
	_text_scale.select(choices.text_scale())
	_set_switch(_crisp_pixel_text, choices.crisp_pixel_text())
	_startup_window.select(choices.startup_window())
	_frame_rate_cap.select(choices.frame_rate_cap())
	_vsync_mode.select(choices.vsync_mode())
	_render_driver.select(choices.windows_render_driver())
	_bc7_migration_modal.set_dark_appearance(choices.dark_appearance())
	_refresh_gaf_texture_format_availability()
	var committed_gaf_format := choices.gaf_texture_format() if _is_bc7_supported() else 0
	_gaf_texture_format.select(committed_gaf_format)
	_last_gaf_texture_format = _gaf_texture_format.selected
	_set_switch(_mute_in_background, choices.mute_in_background())
	_set_switch(_always_on_top, choices.always_on_top())
	_set_switch(_show_fps_overlay, choices.show_fps_overlay())
	_set_switch(_title_show_nickname, choices.title_show_nickname())
	_set_switch(_title_show_uin, choices.title_show_uin())
	_set_switch(_title_show_vip, choices.title_show_vip())
	_set_switch(_title_show_server, choices.title_show_server())
	_set_switch(_title_show_scene, choices.title_show_scene())
	_set_switch(_title_show_online_time, choices.title_show_online_time())
	_set_switch(_title_show_owl_time, choices.title_show_owl_time())
	_battle_hud = choices.battle_hud()
	_sync_battle_hud_controls()
	_replay_timing = choices.replay_timing()
	_sync_replay_timing_controls()
	_syncing = false
	_apply_disabled()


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


func _on_flash_battle_style_toggled(enabled: bool) -> void:
	_paint_switch(_flash_battle_style, enabled)
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready or _host == null or not _host.has_method("remember_tool_flash_battle_style"):
		_apply_tool_preferences()
		return
	if not _host.remember_tool_flash_battle_style(enabled):
		_apply_tool_preferences()


func _on_community_descriptions_toggled(enabled: bool) -> void:
	_paint_switch(_community_descriptions, enabled)
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready or _host == null or not _host.has_method("remember_tool_community_descriptions"):
		_apply_tool_preferences()
		return
	if not _host.remember_tool_community_descriptions(enabled):
		_apply_tool_preferences()


func _on_skill_pp_bar_toggled(enabled: bool) -> void:
	_paint_switch(_skill_pp_bar, enabled)
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready or _host == null or not _host.has_method("remember_tool_skill_pp_bar"):
		_apply_tool_preferences()
		return
	if not _host.remember_tool_skill_pp_bar(enabled):
		_apply_tool_preferences()


func _persist_display_clarity() -> void:
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready or _host == null or not _host.has_method("remember_tool_display_clarity"):
		_apply_tool_preferences()
		return
	_host.remember_tool_display_clarity(
		maxi(0, _skill_font_weight.selected),
		maxi(0, _text_scale.selected),
		_crisp_pixel_text.button_pressed,
		maxi(0, _startup_window.selected))
	_apply_tool_preferences()


func _on_display_clarity_changed(_index: int) -> void:
	_persist_display_clarity()


func _on_crisp_pixel_text_toggled(enabled: bool) -> void:
	_paint_switch(_crisp_pixel_text, enabled)
	_persist_display_clarity()


func _on_startup_window_selected(index: int) -> void:
	_persist_display_clarity()
	if not _syncing and not _input_blocked and _tool_preferences_ready and _startup_window.selected == index:
		startup_window_selected.emit(index)


func _persist_display_performance() -> void:
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready or _host == null or not _host.has_method("remember_tool_display_performance"):
		_apply_tool_preferences()
		return
	_host.remember_tool_display_performance(
		maxi(0, _frame_rate_cap.selected),
		maxi(0, _vsync_mode.selected),
		maxi(0, _render_driver.selected),
		maxi(0, _gaf_texture_format.selected),
		_mute_in_background.button_pressed,
		_always_on_top.button_pressed,
		_show_fps_overlay.button_pressed)
	# This synchronous setter reports a write failure through quick_action_failed,
	# without a change signal. Restore the committed values before another edit
	# can resubmit the entire group, including a previously refused selection.
	_apply_tool_preferences()


func _is_bc7_supported() -> bool:
	if _host != null and _host.has_method("desktop_gaf_bc7_supported"):
		return bool(_host.desktop_gaf_bc7_supported())
	return OS.get_name() not in ["Android", "iOS", "Web"] and RenderingServer.has_os_feature("bptc")


func _refresh_gaf_texture_format_availability() -> void:
	if not is_node_ready():
		return
	if _is_bc7_supported():
		_gaf_texture_format.disabled_items = PackedInt32Array()
		_gaf_texture_format_hint.text = "桌面端默认启用 BC7 硬件压缩（可降低 75% 显存并加快加载）；若显卡不支持将自动回退 RGBA8，未命中缓存时自动无等待回退并后台转换"
	else:
		_gaf_texture_format.disabled_items = PackedInt32Array([1])
		_gaf_texture_format_hint.text = "当前显卡或渲染环境不支持硬件 BC7（BPTC），已自动回退并锁定为 RGBA8 无损格式"


func _on_gaf_texture_format_selected(index: int) -> void:
	var previous := _last_gaf_texture_format
	_persist_display_performance()
	if previous == 0 and index == 1 and _gaf_texture_format.selected == 1:
		_bc7_migration_modal.begin_if_needed(_host)


func _on_display_performance_changed(_index: int) -> void:
	_persist_display_performance()


func _on_display_performance_toggled(enabled: bool, button: Button) -> void:
	_paint_switch(button, enabled)
	_persist_display_performance()


func _on_window_title_toggled(enabled: bool, button: Button) -> void:
	_paint_switch(button, enabled)
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready or _host == null or not _host.has_method("remember_tool_window_title"):
		_apply_tool_preferences()
		return
	_host.remember_tool_window_title(
		_title_show_nickname.button_pressed,
		_title_show_uin.button_pressed,
		_title_show_vip.button_pressed,
		_title_show_server.button_pressed,
		_title_show_scene.button_pressed,
		_title_show_online_time.button_pressed,
		_title_show_owl_time.button_pressed)
	_apply_tool_preferences()


func _on_combat_music_mute_toggled(muted: bool) -> void:
	_paint_switch(_combat_music_mute, muted)
	if _syncing or _input_blocked or not _music_available or _host == null or not _host.has_method("set_combat_music_muted"):
		return
	if not _host.set_combat_music_muted(muted) and _host.has_method("combat_music_preference"):
		_apply_music_preference(_host.combat_music_preference())


func _on_replay_skill_click_toggled(enabled: bool) -> void:
	_paint_switch(_replay_skill_click, enabled)
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready or _host == null or not _host.has_method("remember_tool_replay_skill_click"):
		_apply_tool_preferences()
		return
	if not _host.remember_tool_replay_skill_click(enabled):
		_apply_tool_preferences()


func _current_battle_hud() -> RocoEdgeBattleHudPreferences:
	if _battle_hud != null:
		return _battle_hud
	return RocoEdgeBattleHudPreferences.defaults()


func _sync_battle_hud_controls() -> void:
	var hud := _current_battle_hud()
	_set_switch(_hud_show_avatars, hud.show_player_avatars())
	_set_switch(_hud_show_names, hud.show_player_names())
	_set_switch(_hud_show_ratings, hud.show_player_ratings())
	_set_switch(_hud_show_capture_stars, hud.show_capture_stars())
	_set_switch(_hud_show_intimacy, hud.show_intimacy())
	_set_switch(_hud_show_equipment, hud.show_equipment())
	_set_switch(_hud_show_summary, hud.show_combat_summary())
	_set_switch(_hud_show_buffs, hud.show_buffs())
	_set_switch(_hud_show_weather, hud.show_weather())
	_set_switch(_hud_show_battle_marks, hud.show_battle_marks())
	_set_switch(_hud_show_inspector_marks, hud.show_inspector_marks())
	_set_switch(_hud_show_skill_control, hud.show_skill_control_badges())
	_set_switch(_hud_show_guard_countdown, hud.show_guard_countdown())
	_set_switch(_hud_show_stage_badges, hud.show_stage_numeric_badges())
	_set_switch(_hud_show_shield_bubble, hud.show_shield_bubble())
	_hud_restore_previous.disabled = _pre_original_look_hud == null
	_refresh_registered_marks_picker(hud)
	_sync_battle_hud_offset_sliders()


func _sync_battle_hud_offset_sliders() -> void:
	var hud := _current_battle_hud()
	var group := maxi(0, _hud_group.selected)
	var delta := hud.offset(group)
	_hud_offset_x.set_value_no_signal(float(delta.x))
	_hud_offset_y.set_value_no_signal(float(delta.y))
	_hud_offset_x_value.text = "%d px" % delta.x
	_hud_offset_y_value.text = "%d px" % delta.y


func _commit_battle_hud(next_hud: RocoEdgeBattleHudPreferences) -> void:
	_battle_hud = next_hud
	if _host != null and _host.has_method("remember_tool_battle_hud"):
		_host.remember_tool_battle_hud(next_hud)


func _on_hud_group_selected(_index: int) -> void:
	_sync_battle_hud_offset_sliders()


func _on_hud_offset_changed(_value: float) -> void:
	var x := int(roundf(_hud_offset_x.value))
	var y := int(roundf(_hud_offset_y.value))
	_hud_offset_x_value.text = "%d px" % x
	_hud_offset_y_value.text = "%d px" % y
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready:
		_sync_battle_hud_offset_sliders()
		return
	var group := maxi(0, _hud_group.selected)
	_commit_battle_hud(_current_battle_hud().with_offset(group, x, y))


func _on_hud_reset_group() -> void:
	if _syncing or _input_blocked or not _tool_preferences_ready:
		return
	var group := maxi(0, _hud_group.selected)
	_commit_battle_hud(_current_battle_hud().with_offset(group, 0, 0))
	_sync_battle_hud_offset_sliders()


func _on_hud_reset_all() -> void:
	if _syncing or _input_blocked or not _tool_preferences_ready:
		return
	_commit_battle_hud(RocoEdgeBattleHudPreferences.defaults())
	_sync_battle_hud_controls()


func _on_battle_hud_toggled(enabled: bool, button: Button) -> void:
	_paint_switch(button, enabled)
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready:
		_apply_tool_preferences()
		return
	var next_hud := _current_battle_hud().with_visibility(
		_hud_show_avatars.button_pressed,
		_hud_show_names.button_pressed,
		_hud_show_ratings.button_pressed,
		_hud_show_capture_stars.button_pressed,
		_hud_show_intimacy.button_pressed,
		_hud_show_equipment.button_pressed,
		_hud_show_summary.button_pressed,
		_hud_show_buffs.button_pressed,
		_hud_show_weather.button_pressed,
	).with_marks(
		_hud_show_battle_marks.button_pressed,
		_hud_show_inspector_marks.button_pressed,
	).with_enhancements(
		_hud_show_skill_control.button_pressed,
		_hud_show_guard_countdown.button_pressed,
		_hud_show_stage_badges.button_pressed,
		_hud_show_shield_bubble.button_pressed,
	)
	_commit_battle_hud(next_hud)


func _refresh_registered_marks_picker(hud: RocoEdgeBattleHudPreferences) -> void:
	if _registered_mark_ids.is_empty() and _host != null and _host.has_method("registered_combat_marks"):
		var entries: Variant = _host.registered_combat_marks()
		if entries is Array:
			for item: Variant in entries:
				var info := item as RocoEdgeRegisteredMarkInfo
				if info != null:
					_registered_mark_ids.append(info.id())
					_registered_mark_names.append(info.name())
	var total_count := _registered_mark_ids.size()
	var hidden_count := hud.hidden_mark_ids().size()
	if hidden_count > 0:
		_hud_mark_filter_hint.text = "已隐藏 %d 个印记（共 %d 个）· 单击列表项直接切换" % [hidden_count, total_count]
	else:
		_hud_mark_filter_hint.text = "全部显示中（共 %d 个印记）· 展开后可搜索并单击切换" % total_count
	_hud_show_all_marks.disabled = hidden_count == 0
	var query := _hud_mark_search.text.strip_edges().to_lower()
	var only_hidden := _hud_mark_only_hidden.button_pressed
	_hud_mark_list.clear()
	_visible_mark_ids = PackedStringArray()
	for idx: int in range(total_count):
		var mark_id := _registered_mark_ids[idx]
		var mark_name := _registered_mark_names[idx]
		var is_hidden := hud.is_mark_hidden(mark_id)
		if only_hidden and not is_hidden:
			continue
		if not query.is_empty():
			if mark_name.to_lower().find(query) == -1 and mark_id.to_lower().find(query) == -1:
				continue
		var label_text := ("✕ %s" if is_hidden else "✓ %s") % mark_name
		var row := _hud_mark_list.add_item(label_text)
		_hud_mark_list.set_item_tooltip(row, "%s (%s)\n点击切换为%s" % [mark_name, mark_id, "显示" if is_hidden else "隐藏"])
		if is_hidden:
			_hud_mark_list.set_item_custom_fg_color(row, Color(0.84, 0.34, 0.34, 0.92))
		_visible_mark_ids.append(mark_id)


func _on_hud_mark_panel_toggled(expanded: bool) -> void:
	_hud_mark_filter_drawer.visible = expanded
	_hud_toggle_mark_panel.text = "收起列表" if expanded else "展开管理"
	if expanded:
		_refresh_registered_marks_picker(_current_battle_hud())


func _on_hud_mark_filter_changed(_query: String) -> void:
	_refresh_registered_marks_picker(_current_battle_hud())


func _on_hud_mark_only_hidden_toggled(_enabled: bool) -> void:
	_refresh_registered_marks_picker(_current_battle_hud())


func _on_hud_mark_list_item_clicked(index: int, _at_position: Vector2, mouse_button_index: int) -> void:
	if mouse_button_index != MOUSE_BUTTON_LEFT:
		return
	if _syncing or _input_blocked or not _tool_preferences_ready:
		return
	if index < 0 or index >= _visible_mark_ids.size():
		return
	var mark_id := _visible_mark_ids[index]
	var hud := _current_battle_hud()
	var next_hud := hud.with_mark_hidden(mark_id, not hud.is_mark_hidden(mark_id))
	_commit_battle_hud(next_hud)
	_refresh_registered_marks_picker(next_hud)


func _on_hud_show_all_marks() -> void:
	if _syncing or _input_blocked or not _tool_preferences_ready:
		return
	var next_hud := _current_battle_hud().with_hidden_mark_ids(PackedStringArray())
	_commit_battle_hud(next_hud)
	_refresh_registered_marks_picker(next_hud)


func _on_hud_restore_original_look() -> void:
	if _syncing or _input_blocked or not _tool_preferences_ready:
		return
	var current_hud := _current_battle_hud()
	var next_hud := current_hud.restore_original_game_look()
	if current_hud.show_battle_marks() or current_hud.show_skill_control_badges() or current_hud.show_guard_countdown() or current_hud.show_stage_numeric_badges() or current_hud.show_shield_bubble():
		_pre_original_look_hud = current_hud
	_commit_battle_hud(next_hud)
	_sync_battle_hud_controls()


func _on_hud_restore_previous_look() -> void:
	if _syncing or _input_blocked or not _tool_preferences_ready or _pre_original_look_hud == null:
		return
	var previous := _pre_original_look_hud
	_pre_original_look_hud = null
	_commit_battle_hud(previous)
	_sync_battle_hud_controls()


func _show_config_status(message: String) -> void:
	_config_status.text = message
	_config_status.visible = not message.is_empty()


func _on_config_code_submitted(_text: String) -> void:
	_on_import_config_code()


func _on_paste_config_code() -> void:
	if _input_blocked:
		return
	var clip := DisplayServer.clipboard_get().strip_edges()
	if clip.is_empty():
		_show_config_status("剪贴板为空，请先复制 RE2-... 配置码")
		return
	_config_code_input.text = clip
	_config_code_input.grab_focus()
	_config_code_input.caret_column = clip.length()
	_show_config_status("已从剪贴板粘贴（%d 字符），点击“导入配置码”或按回车即可生效" % clip.length())


func _on_copy_config_code() -> void:
	if _input_blocked or _host == null or not _host.has_method("export_preferences_code"):
		return
	var res: RocoEdgeConfigTransferResult = _host.export_preferences_code()
	if res == null or not res.ok():
		_show_config_status("生成配置码失败：%s" % (res.error_message() if res != null else "宿主未就绪"))
		return
	var code := res.payload()
	DisplayServer.clipboard_set(code)
	_config_code_input.text = code
	_show_config_status("已复制配置码到剪贴板（%d 字符）" % code.length())


func _on_import_config_code() -> void:
	if _input_blocked or _host == null or not _host.has_method("import_preferences_code"):
		return
	var code := _config_code_input.text.strip_edges()
	if code.is_empty():
		code = DisplayServer.clipboard_get().strip_edges()
		_config_code_input.text = code
	var res: RocoEdgeConfigTransferResult = _host.import_preferences_code(code)
	if res == null or not res.ok():
		_show_config_status("导入失败：%s" % (res.error_message() if res != null else "宿主未就绪"))
		return
	_show_config_status(res.payload())


func _on_export_config_file_pressed() -> void:
	if _input_blocked:
		return
	_config_export_dialog.current_file = "rocoedge-preferences.json"
	_config_export_dialog.popup_centered_clamped(Vector2i(820, 520), 0.9)


func _on_import_config_file_pressed() -> void:
	if _input_blocked:
		return
	_config_import_dialog.popup_centered_clamped(Vector2i(820, 520), 0.9)


func _on_config_export_path_selected(path: String) -> void:
	if _host == null or not _host.has_method("export_preferences_file"):
		return
	var res: RocoEdgeConfigTransferResult = _host.export_preferences_file(path)
	if res == null or not res.ok():
		_show_config_status("导出失败：%s" % (res.error_message() if res != null else "宿主未就绪"))
		return
	_show_config_status("已导出配置文件：%s" % path.get_file())


func _on_config_import_path_selected(path: String) -> void:
	if _host == null or not _host.has_method("import_preferences_file"):
		return
	var res: RocoEdgeConfigTransferResult = _host.import_preferences_file(path)
	if res == null or not res.ok():
		_show_config_status("导入失败：%s" % (res.error_message() if res != null else "宿主未就绪"))
		return
	_show_config_status(res.payload())


func _current_replay_timing() -> RocoEdgeReplayTimingPreferences:
	if _replay_timing != null:
		return _replay_timing
	return RocoEdgeReplayTimingPreferences.defaults()


func _sync_replay_timing_controls() -> void:
	var timing := _current_replay_timing()
	var pet_mode := timing.pet_switch_mode()
	var skill_mode := timing.post_skill_mode()
	_pet_switch_mode.select(pet_mode)
	_pet_switch_fixed.set_value_no_signal(float(timing.pet_switch_fixed_ms()))
	_pet_switch_min.set_value_no_signal(float(timing.pet_switch_min_ms()))
	_pet_switch_max.set_value_no_signal(float(timing.pet_switch_max_ms()))
	_post_skill_mode.select(skill_mode)
	_post_skill_fixed.set_value_no_signal(float(timing.post_skill_fixed_ms()))
	_post_skill_min.set_value_no_signal(float(timing.post_skill_min_ms()))
	_post_skill_max.set_value_no_signal(float(timing.post_skill_max_ms()))
	_refresh_replay_timing_labels_and_rows()


func _refresh_replay_timing_labels_and_rows() -> void:
	var pet_random := _pet_switch_mode.selected > 0
	_pet_switch_fixed_row.visible = not pet_random
	_pet_switch_min_row.visible = pet_random
	_pet_switch_max_row.visible = pet_random
	_pet_switch_fixed_value.text = "%d ms" % int(roundf(_pet_switch_fixed.value))
	_pet_switch_min_value.text = "%d ms" % int(roundf(_pet_switch_min.value))
	_pet_switch_max_value.text = "%d ms" % int(roundf(_pet_switch_max.value))
	var skill_random := _post_skill_mode.selected > 0
	_post_skill_fixed_row.visible = not skill_random
	_post_skill_min_row.visible = skill_random
	_post_skill_max_row.visible = skill_random
	_post_skill_fixed_value.text = "%d ms" % int(roundf(_post_skill_fixed.value))
	_post_skill_min_value.text = "%d ms" % int(roundf(_post_skill_min.value))
	_post_skill_max_value.text = "%d ms" % int(roundf(_post_skill_max.value))


func _commit_replay_timing_from_controls() -> void:
	var pet_min := int(roundf(_pet_switch_min.value))
	var pet_max := maxi(pet_min, int(roundf(_pet_switch_max.value)))
	var skill_min := int(roundf(_post_skill_min.value))
	var skill_max := maxi(skill_min, int(roundf(_post_skill_max.value)))
	var next_timing := _current_replay_timing().with_pet_switch(
		maxi(0, _pet_switch_mode.selected),
		int(roundf(_pet_switch_fixed.value)),
		pet_min,
		pet_max,
	).with_post_skill(
		maxi(0, _post_skill_mode.selected),
		int(roundf(_post_skill_fixed.value)),
		skill_min,
		skill_max,
	)
	_replay_timing = next_timing
	if _host != null and _host.has_method("remember_tool_replay_timing"):
		_host.remember_tool_replay_timing(next_timing)


func _on_replay_timing_mode_selected(_index: int) -> void:
	_refresh_replay_timing_labels_and_rows()
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready:
		_sync_replay_timing_controls()
		return
	_commit_replay_timing_from_controls()


func _on_replay_timing_slider_changed(_value: float) -> void:
	_refresh_replay_timing_labels_and_rows()
	if _syncing:
		return
	if _input_blocked or not _tool_preferences_ready:
		_sync_replay_timing_controls()
		return
	_commit_replay_timing_from_controls()


func _exit_tree() -> void:
	_binding.disconnect_all()
