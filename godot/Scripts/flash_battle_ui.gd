extends RocoEdgeCombatInputSurface
class_name RocoEdgeFlashBattleUi

## Presentation-only Flash battle HUD. The owning stage supplies typed read-view
## values and routes every interaction through its existing handlers.

signal control_pressed(binding: String)
signal skill_pressed(slot: int)
signal skill_hovered(slot: int, hovered: bool)
signal skill_scrolled(event: InputEvent, slot: int)
signal skill_pressed_state(slot: int, pressed: bool)
signal log_seek_requested(position: int)
signal round_progress(round_number: int, presentation_serial: int, phase: int)

const Document = preload("res://Scripts/combat_log_document.gd")
const FlashLog = preload("res://Scripts/flash_battle_log.gd")
const BuffRows = preload("res://Scripts/combat_buff_rows.gd")
const CONTROL_BINDINGS: Array[String] = ["Skills", "Capture", "Items", "Pets", "Escape"]
const CONTROL_NODES: Dictionary[String, String] = {
	"Skills": "ControlAttack",
	"Capture": "ControlCatch",
	"Items": "ControlItem",
	"Pets": "ControlPet",
	"Escape": "ControlEscape",
}
const EQUIPMENT_SLOT_NAMES: Array[String] = ["武器", "防具", "饰品"]
const LOG_EMPTY_TEXT := "等待战斗日志"
const HP_FILL_BASE_X := -87.3
const HP_FILL_Y := 4.48665
const HP_FILL_VISUAL_HEIGHT := 20.5 * 0.7108154
const HP_MAIN_TX: Array[int] = [
    -160, -234, -308, -382, -456, -530, -604, -678, -752, -825,
    -899, -973, -1047, -1121, -1195, -1269, -1343, -1417, -1491, -1565,
    -1639, -1713, -1787, -1861, -1935, -2008, -2082, -2156, -2230, -2304,
    -2378, -2452, -2526, -2600, -2674, -2748, -2822, -2896, -2970, -3044,
    -3118, -3191, -3265, -3339, -3413, -3487, -3561, -3635, -3709, -3783,
    -3857, -3931, -4005, -4079, -4153, -4227, -4301, -4375, -4449, -4522,
    -4596, -4670, -4744, -4818, -4892, -4966, -5040, -5114, -5188, -5262,
    -5336, -5410, -5484, -5558, -5632, -5705, -5779, -5853, -5927, -6001,
    -6075, -6149, -6223, -6297, -6371, -6445, -6519, -6593, -6667, -6741,
    -6815, -6888, -6962, -7036, -7110, -7184, -7258, -7332, -7406, -7480,
]
const HP_HEAL_TX: Array[int] = [
    -180, -254, -328, -401, -475, -549, -622, -696, -770, -844,
    -917, -991, -1065, -1139, -1212, -1286, -1360, -1434, -1507, -1581,
    -1655, -1729, -1802, -1876, -1950, -2023, -2097, -2171, -2245, -2318,
    -2392, -2466, -2540, -2613, -2687, -2761, -2834, -2908, -2982, -3056,
    -3129, -3203, -3277, -3351, -3424, -3498, -3572, -3646, -3719, -3793,
    -3867, -3941, -4014, -4088, -4162, -4236, -4309, -4383, -4457, -4531,
    -4604, -4678, -4752, -4825, -4899, -4973, -5047, -5120, -5194, -5268,
    -5342, -5415, -5489, -5563, -5637, -5710, -5784, -5858, -5931, -6005,
    -6079, -6153, -6226, -6300, -6374, -6448, -6521, -6595, -6669, -6743,
    -6816, -6890, -6964, -7038, -7111, -7185, -7259, -7333, -7406, -7480,
]
const PP_FILL_WIDTH := 68.0
const PP_FILL_HEIGHT := 8.5
const PROMPT_WIDTH := 332.0
const PROMPT_HEIGHT := 54.0
const PROMPT_MAX_FONT_SIZE := 50
const PROMPT_MIN_FONT_SIZE := 12
const CAPTURE_FRAME_COUNT := 100
const CAPTURE_COLUMNS := 10
const INTIMACY_PROGRESS_FRAMES := 100
const INTIMACY_PROGRESS_COLUMNS := 10
const CAPTURE_ZERO_TOOLTIP := "捕获概率0%"
const CAPTURE_UNKNOWN_TOOLTIP := "捕获概率未知"
const BUFF_ICON_COUNT := 20
const LEVEL_WHITE := Color(1.0, 1.0, 1.0, 1.0)
const LEVEL_FAVORABLE := Color(0.39607844, 0.70980394, 0.003921569, 1.0)
const LEVEL_UNFAVORABLE := Color(1.0, 0.44313725, 0.44313725, 1.0)
const LEVEL_DANGER := Color(1.0, 0.0, 0.0, 1.0)
const HOVER_DELAY_SECONDS := 0.15
const EQUIP_TIP_X_MY: Array[float] = [72.1, 99.1, 126.1]
const EQUIP_TIP_X_RIVAL: Array[float] = [771.5, 744.5, 717.5]
const EQUIP_TIP_Y_MY := 77.7
const EQUIP_TIP_Y_RIVAL := 76.1
const GUARDIAN_TIP_POSITION_MY := Vector2(154.9, 74.35)
const GUARDIAN_TIP_POSITION_RIVAL := Vector2(686.3, 72.75)
const BLOODLINE_TIP_POSITION_MY := Vector2(173.05, 75.55)
const BLOODLINE_TIP_POSITION_RIVAL := Vector2(650.15, 73.95)
const BLOODLINE_TIP_WIDTH := 132.19
const BLOODLINE_TIP_BASE_HEIGHT := 55.3
const BLOODLINE_DESCRIPTION_X := 5.55
const BLOODLINE_DESCRIPTION_Y := 30.95
const BLOODLINE_DESCRIPTION_WIDTH := 119.0
const BLOODLINE_DESCRIPTION_PADDING := 4.0
const WEATHER_TIP_BG_X := -1.3
const WEATHER_TIP_BG_Y := -1.0
const WEATHER_TIP_BG_WIDTH := 166.0
const WEATHER_TIP_BG_HEIGHT := 86.0
const WEATHER_TIP_BG_RAW_WIDTH := 101.0
const WEATHER_TIP_BG_RAW_HEIGHT := 194.0

enum HoverKind {
	NONE,
	PROPERTY,
	EQUIPMENT,
	GUARDIAN,
	BLOODLINE,
	WEATHER,
	BUFF,
	INTIMACY,
	CAPTURE,
}


class BallEntry extends RefCounted:
	var root: Control
	var null_art: TextureRect
	var empty: TextureRect
	var ready: TextureRect
	var active: TextureRect

	func _init(
		p_root: Control,
		p_null_art: TextureRect,
		p_empty: TextureRect,
		p_ready: TextureRect,
		p_active: TextureRect
	) -> void:
		root = p_root
		null_art = p_null_art
		empty = p_empty
		ready = p_ready
		active = p_active


class LineupCellEntry extends RefCounted:
	var root: Control
	var background: TextureRect
	var icon: RocoEdgeOfficialRemoteImage
	var skills: Array[Label]
	var gray_material: ShaderMaterial
	var frame := 0
	var icon_asset_id := 0
	var gray := false

	func _init(
		p_root: Control,
		p_background: TextureRect,
		p_icon: RocoEdgeOfficialRemoteImage,
		p_skills: Array[Label],
		p_gray_material: ShaderMaterial
	) -> void:
		root = p_root
		background = p_background
		icon = p_icon
		skills = p_skills
		gray_material = p_gray_material


class SideEntry extends RefCounted:
	var is_my: bool
	var portrait: RocoEdgeOfficialRemoteImage
	var hp_fill: TextureRect
	var hp_trail: TextureRect
	var hp_heal: TextureRect
	var hp_fill_motion: RocoEdgeAnimatedValue
	var hp_overlay_motion: RocoEdgeAnimatedValue
	var hp_actor_key := ""
	var hp_target_ratio := -1.0
	var hp_last_frame := 1
	var hp_motion_overlay := 0
	var property_orbs: Array[TextureRect]
	var property_icons: Array[RocoEdgeOfficialRemoteImage]
	var equipment_row: Control
	var equipment_slots: Array[Control]
	var equipment_placeholders: Array[TextureRect]
	var equipment_icons: Array[RocoEdgeOfficialRemoteImage]
	var bloodline_icon: RocoEdgeOfficialRemoteImage
	var balls: Array[BallEntry]
	var level_label: Label
	var level_art: TextureRect
	var name_label: Label
	var hp_text: Label
	var intimacy: Control
	var intimacy_frames: Array[TextureRect]
	var intimacy_progress: TextureRect
	var intimacy_progress_atlas: AtlasTexture
	var intimacy_progress_cell: Vector2
	var intimacy_text: Label
	var lineup_panel: Control
	var lineup_cells: Array[LineupCellEntry] = []
	var buffs: Array[TextureRect] = []
	var lineup_hovered := false
	var current_side: RocoEdgeCombatReadView.ReadSide = null
	var current_spirit: RocoEdgeCombatReadView.Spirit = null
	var property_ids: Array[int] = []
	var buff_hover_texts: Array[String] = []
	var intimacy_hover_text := ""
	var buff_rows: Array[RocoEdgeCombatReadView.BuffRow] = []
	var buffs_initialized := false
	var buffs_withdrawn := false

	func _init(
		p_is_my: bool,
		p_portrait: RocoEdgeOfficialRemoteImage,
		p_hp_fill: TextureRect,
		p_hp_trail: TextureRect,
		p_hp_heal: TextureRect,
		p_hp_fill_motion: RocoEdgeAnimatedValue,
		p_hp_overlay_motion: RocoEdgeAnimatedValue,
		p_property_orbs: Array[TextureRect],
		p_property_icons: Array[RocoEdgeOfficialRemoteImage],
		p_equipment_row: Control,
		p_equipment_slots: Array[Control],
		p_equipment_placeholders: Array[TextureRect],
		p_equipment_icons: Array[RocoEdgeOfficialRemoteImage],
		p_bloodline_icon: RocoEdgeOfficialRemoteImage,
		p_balls: Array[BallEntry],
		p_level_label: Label,
		p_level_art: TextureRect,
		p_name_label: Label,
		p_hp_text: Label,
		p_intimacy: Control,
		p_intimacy_frames: Array[TextureRect],
		p_intimacy_progress: TextureRect,
		p_intimacy_progress_atlas: AtlasTexture,
		p_intimacy_progress_cell: Vector2,
		p_intimacy_text: Label
	) -> void:
		is_my = p_is_my
		portrait = p_portrait
		hp_fill = p_hp_fill
		hp_trail = p_hp_trail
		hp_heal = p_hp_heal
		hp_fill_motion = p_hp_fill_motion
		hp_overlay_motion = p_hp_overlay_motion
		property_orbs = p_property_orbs
		property_icons = p_property_icons
		equipment_row = p_equipment_row
		equipment_slots = p_equipment_slots
		equipment_placeholders = p_equipment_placeholders
		equipment_icons = p_equipment_icons
		bloodline_icon = p_bloodline_icon
		balls = p_balls
		level_label = p_level_label
		level_art = p_level_art
		name_label = p_name_label
		hp_text = p_hp_text
		intimacy = p_intimacy
		intimacy_frames = p_intimacy_frames
		intimacy_progress = p_intimacy_progress
		intimacy_progress_atlas = p_intimacy_progress_atlas
		intimacy_progress_cell = p_intimacy_progress_cell
		intimacy_text = p_intimacy_text


class SkillCardEntry extends RefCounted:
	var slot: int
	var visual: Control
	var empty_bg: TextureRect
	var normal_bg: TextureRect
	var pressed_bg: TextureRect
	var highlight_bg: TextureRect
	var pp_track: TextureRect
	var pp_fill: Control
	var pp_potion: TextureRect
	var power_caption: Label
	var name_label: Label
	var power_label: Label
	var speed_label: Label
	var pp_label: Label
	var damage_physical: TextureRect
	var damage_magic: TextureRect
	var property_icon: RocoEdgeOfficialRemoteImage
	var hit: Button
	var gray_material: ShaderMaterial
	var present := false
	var enabled := false
	var depleted := false
	var highlighted := false
	var pressed := false
	var simulating_click := false

	func _init(
		p_slot: int,
		p_visual: Control,
		p_empty_bg: TextureRect,
		p_normal_bg: TextureRect,
		p_pressed_bg: TextureRect,
		p_highlight_bg: TextureRect,
		p_pp_track: TextureRect,
		p_pp_fill: Control,
		p_pp_potion: TextureRect,
		p_power_caption: Label,
		p_name_label: Label,
		p_power_label: Label,
		p_speed_label: Label,
		p_pp_label: Label,
		p_damage_physical: TextureRect,
		p_damage_magic: TextureRect,
		p_property_icon: RocoEdgeOfficialRemoteImage,
		p_hit: Button,
		p_gray_material: ShaderMaterial
	) -> void:
		slot = p_slot
		visual = p_visual
		empty_bg = p_empty_bg
		normal_bg = p_normal_bg
		pressed_bg = p_pressed_bg
		highlight_bg = p_highlight_bg
		pp_track = p_pp_track
		pp_fill = p_pp_fill
		pp_potion = p_pp_potion
		power_caption = p_power_caption
		name_label = p_name_label
		power_label = p_power_label
		speed_label = p_speed_label
		pp_label = p_pp_label
		damage_physical = p_damage_physical
		damage_magic = p_damage_magic
		property_icon = p_property_icon
		hit = p_hit
		gray_material = p_gray_material


class ControlEntry extends RefCounted:
	var binding: String
	var button: Button
	var visual: Control
	var normal: TextureRect
	var hover: TextureRect
	var pressed_art: TextureRect
	var active_art: TextureRect
	var gray_material: ShaderMaterial
	var enabled := false
	var permission := true
	var selected := false
	var hovered := false
	var pressed := false

	func _init(
		p_binding: String,
		p_button: Button,
		p_visual: Control,
		p_normal: TextureRect,
		p_hover: TextureRect,
		p_pressed_art: TextureRect,
		p_active_art: TextureRect,
		p_gray_material: ShaderMaterial
	) -> void:
		binding = p_binding
		button = p_button
		visual = p_visual
		normal = p_normal
		hover = p_hover
		pressed_art = p_pressed_art
		active_art = p_active_art
		gray_material = p_gray_material


class EquipTipNodes extends RefCounted:
	var root: Control
	var title: Label
	var body: Label

	func _init(p_root: Control, p_title: Label, p_body: Label) -> void:
		root = p_root
		title = p_title
		body = p_body


class GuardianTipNodes extends RefCounted:
	var root: Control
	var title: Label
	var rows: Array[Label]

	func _init(p_root: Control, p_title: Label, p_rows: Array[Label]) -> void:
		root = p_root
		title = p_title
		rows = p_rows


class BloodlineTipNodes extends RefCounted:
	var root: Control
	var background: TextureRect
	var title: Label
	var description: Label

	func _init(
		p_root: Control, p_background: TextureRect, p_title: Label, p_description: Label
	) -> void:
		root = p_root
		background = p_background
		title = p_title
		description = p_description


# dynamic: stage supplies its duck-typed runtime host seam for asset loading.
var _host: Variant = null
var _deferred_ui: RocoEdgeDeferredUiImages = null
@export var log_palette: Theme
@export var prompt_fallback_font: Font

@onready var _medallion: Control = $Design/Medallion
@onready var _vs: TextureRect = $Design/Medallion/Vs
@onready var _weather_ring: Control = $Design/Medallion/WeatherRing
@onready var _weather_slots: Node2D = $Design/Medallion/WeatherAnimation
@onready var _weather_fallback: Label = $Design/Medallion/WeatherFallback
@onready var _prompt_label: Label = $Design/PromptLabel
@onready var _expanded_log: Control = $Design/ExpandedLog
@onready var _expanded_text: RichTextLabel = $Design/ExpandedLog/LogText
@onready var _expanded_scroll: TextureRect = $Design/ExpandedLog/ScrollArt
@onready var _compact_log: RichTextLabel = $Design/CompactLog
@onready var _compact_scroll: TextureRect = $Design/CompactScroll
@onready var _skill_grid: Control = $Design/Dock/SkillGrid
@onready var _log_toggle: Button = $Design/LogToggle
@onready var _log_up: TextureRect = $Design/LogToggle/Up
@onready var _log_down: TextureRect = $Design/LogToggle/Down
@onready var _capture_star: Control = $Design/CaptureStar
@onready var _capture_fill: TextureRect = $Design/CaptureStar/Fill
@onready var _capture_preview: TextureRect = $Design/CaptureStar/Preview
@onready var _weather_hover: Control = $Design/WeatherHover
@onready var _weather_tip: Control = $Design/WeatherTip
@onready var _weather_tip_bg: TextureRect = $Design/WeatherTip/Background
@onready var _weather_tip_title: Label = $Design/WeatherTip/Title
@onready var _weather_tip_description: Label = $Design/WeatherTip/Description
@onready var _property_tips_slot: RocoEdgeViewSlot = $Design/PropertyTipsSlot
@onready var _hover_delay: Timer = $HoverDelay
@onready var _round_transition: Timer = $RoundTransition
@onready var _hover_bubble: RocoEdgeTooltipBubble = $HoverBubble

var _capture_fill_atlas: AtlasTexture
var _capture_preview_atlas: AtlasTexture
var _capture_fill_cell := Vector2.ZERO
var _capture_preview_cell := Vector2.ZERO
var _capture_base_initialized := false
var _capture_base_present := false
var _capture_base_tooltip := 0
var _capture_base_visual := 0
var _capture_tooltip_text := CAPTURE_ZERO_TOOLTIP
var _equip_tips_my: EquipTipNodes
var _equip_tips_rival: EquipTipNodes
var _guardian_tips_my: GuardianTipNodes
var _guardian_tips_rival: GuardianTipNodes
var _bloodline_tips_my: BloodlineTipNodes
var _bloodline_tips_rival: BloodlineTipNodes
var _mounted_property_tips: RocoEdgeCombatPropertyTips = null
var _hover_kind: int = HoverKind.NONE
var _hover_is_my := false
var _hover_index := 0
var _hover_anchor: Control = null
var _pending_kind: int = HoverKind.NONE
var _pending_is_my := false
var _pending_index := 0
var _pending_source: Control = null
var _my_entry: SideEntry
var _rival_entry: SideEntry
var _skills: Array[SkillCardEntry] = []
var _controls: Dictionary[String, ControlEntry] = {}
var _digits: Array[TextureRect] = []
var _weather_rings: Array[TextureRect] = []
var _weather_player: RocoEdgeOfficialWeatherAnimation = null
var _shown_weather_asset := 0
var _lineup_cell_textures: Array[Texture2D] = []
var _roster_details_enabled := true
var _weather_active := false
var _weather_name := ""
var _weather_description := ""
var _weather_remaining := 0
var _round_number := 0
var _round_serial := -1
var _round_transition_complete := false
var _status_text := ""
var _phase_text := ""
var _countdown_remaining := 0
var _my_level := 0
var _rival_level := 0
var _book: RocoEdgeCombatLogDisplayBook = null
var _preview_cache: RocoEdgeCombatLogDocument.PreviewCache = Document.PreviewCache.new()
var _expanded_log_cache: FlashLog = FlashLog.new()
var _replay_frame: RocoEdgeReplayStageView = null
var _log_populated := false
var _log_expanded := false
var _prompt_mdf_font: Font
var _prompt_mdf_material: Material
var _prompt_fallback_warned := false


func _ready() -> void:
	_my_entry = _build_side(true)
	_rival_entry = _build_side(false)
	for slot in range(4):
		_skills.append(_build_skill(slot))
	for binding: String in CONTROL_BINDINGS:
		_controls[binding] = _build_control(binding)
	for digit in range(1, 11):
		_digits.append(get_node("Design/Medallion/Digit%d" % digit) as TextureRect)
	for frame in range(1, 9):
		_weather_rings.append(get_node("Design/Medallion/WeatherRing/Ring%d" % frame) as TextureRect)
	_prompt_label.mouse_filter = Control.MOUSE_FILTER_STOP
	_prompt_mdf_font = _prompt_label.get_theme_font("font")
	_prompt_mdf_material = _prompt_label.material
	if RocoEdgeDeviceProfile.is_low_ram_mobile():
		var prompt_shader := _prompt_mdf_material as ShaderMaterial
		if prompt_shader != null:
			prompt_shader.set_shader_parameter("source_glow_max_radius", 2)
	_capture_fill_atlas = _capture_fill.texture as AtlasTexture
	_capture_preview_atlas = _capture_preview.texture as AtlasTexture
	if _capture_fill_atlas != null:
		_capture_fill_cell = _capture_fill_atlas.region.size
	if _capture_preview_atlas != null:
		_capture_preview_cell = _capture_preview_atlas.region.size
	_build_hover_nodes()
	_medallion.tooltip_text = ""
	_capture_star.tooltip_text = ""
	_hover_delay.timeout.connect(_on_hover_delay_timeout)
	_round_transition.timeout.connect(_on_round_transition_timeout)
	_property_tips_slot.unmounting.connect(_on_property_tips_unmounting)
	_capture_star.mouse_entered.connect(_on_capture_hover.bind(true))
	_capture_star.mouse_exited.connect(_on_capture_hover.bind(false))
	_capture_star.gui_input.connect(_on_hover_motion.bind(HoverKind.CAPTURE, false, 0, _on_capture_hover.bind(true)))
	_weather_hover.mouse_entered.connect(_on_weather_hover.bind(true))
	_weather_hover.mouse_exited.connect(_on_weather_hover.bind(false))
	_weather_hover.gui_input.connect(_on_hover_motion.bind(HoverKind.WEATHER, false, 0, _on_weather_hover.bind(true)))
	_log_toggle.pressed.connect(_toggle_log)
	_expanded_text.meta_clicked.connect(_on_log_meta_clicked)
	_compact_log.meta_clicked.connect(_on_log_meta_clicked)
	for label: Label in find_children("*", "Label", true, false):
		label.visibility_changed.connect(_refresh_text_oversampling.bind(label))
	for text: RichTextLabel in find_children("*", "RichTextLabel", true, false):
		text.visibility_changed.connect(_refresh_text_oversampling.bind(text))
	for frame in range(1, 6):
		var art := get_node("Design/LineupFrames/Frame%d" % frame) as TextureRect
		_lineup_cell_textures.append(art.texture)
	clear()
	_refresh_visible_text_sampling()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and is_node_ready():
		if is_visible_in_tree():
			_refresh_visible_text_sampling()
		else:
			_hide_hover()


func _refresh_visible_text_sampling() -> void:
	for label: Label in find_children("*", "Label", true, false):
		if label.is_visible_in_tree():
			_refresh_text_oversampling(label)
	for text: RichTextLabel in find_children("*", "RichTextLabel", true, false):
		if text.is_visible_in_tree():
			_refresh_text_oversampling(text)


func _refresh_text_oversampling(control: Control) -> void:
	if control == null or not control.is_visible_in_tree():
		return
	if control.oversampling_with_scale == CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED:
		return
	control.oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_DISABLED
	control.oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED


func _entry_for(my_side: bool) -> SideEntry:
	return _my_entry if my_side else _rival_entry


static func property_tip_position(my_side: bool, index: int) -> Vector2:
	var origin_x := 0.0
	if my_side:
		origin_x = 232.5 if index == 0 else 258.5
	else:
		origin_x = 728.5 if index == 0 else 702.5
	return Vector2(origin_x - 156.55, 164.5 - 137.0)


static func weather_tip_description_height(text: String) -> float:
	var lines := int(ceil(float(text.length()) / 12.0))
	return float(lines * 16)


static func weather_tip_background_height(text: String) -> float:
	return 22.0 + weather_tip_description_height(text)


static func bloodline_description_height(description: Label) -> float:
	if description == null:
		return BLOODLINE_DESCRIPTION_PADDING
	return ceilf(description.get_minimum_size().y) + BLOODLINE_DESCRIPTION_PADDING


func retire_hover() -> void:
	_hide_hover()
	for entry: SideEntry in [_my_entry, _rival_entry]:
		if entry != null:
			entry.lineup_hovered = false
			_refresh_lineup_visibility(entry)


func _on_hover_motion(event: InputEvent, kind: int, is_my: bool, index: int, enter_callback: Callable) -> void:
	if not (event is InputEventMouseMotion) or (event as InputEventMouseMotion).button_mask != 0:
		return
	if _hover_kind == kind and _hover_is_my == is_my and _hover_index == index:
		return
	if _pending_kind == kind and _pending_is_my == is_my and _pending_index == index:
		return
	enter_callback.call()


func _on_ball_motion(event: InputEvent, my_side: bool) -> void:
	if not (event is InputEventMouseMotion) or (event as InputEventMouseMotion).button_mask != 0:
		return
	var entry: SideEntry = _my_entry if my_side else _rival_entry
	if entry != null and not entry.lineup_hovered:
		_on_ball_hover(my_side, true)


func _on_property_hover(entry: SideEntry, index: int, hovered: bool) -> void:
	if entry == null:
		return
	if hovered:
		_request_hover(HoverKind.PROPERTY, entry.is_my, index, entry.property_icons[index], 0.0)
	else:
		_leave_hover(HoverKind.PROPERTY, entry.is_my, index)


static func _equipment_hover_kind(slot: int) -> int:
	if slot == 3:
		return HoverKind.GUARDIAN
	if slot == 4:
		return HoverKind.BLOODLINE
	return HoverKind.EQUIPMENT


func _on_equipment_hover(entry: SideEntry, slot: int, hovered: bool) -> void:
	if entry == null:
		return
	var kind := _equipment_hover_kind(slot)
	if hovered:
		_request_hover(kind, entry.is_my, slot, entry.equipment_slots[slot], 0.0)
	else:
		_leave_hover(kind, entry.is_my, slot)


func _on_intimacy_hover(entry: SideEntry, hovered: bool) -> void:
	if entry == null:
		return
	if hovered:
		_request_hover(
			HoverKind.INTIMACY, entry.is_my, 0, entry.intimacy, HOVER_DELAY_SECONDS
		)
	else:
		_leave_hover(HoverKind.INTIMACY, entry.is_my, 0)


func _on_buff_hover(entry: SideEntry, index: int, hovered: bool) -> void:
	if entry == null:
		return
	if hovered:
		_request_hover(
			HoverKind.BUFF, entry.is_my, index, entry.buffs[index], HOVER_DELAY_SECONDS
		)
	else:
		_leave_hover(HoverKind.BUFF, entry.is_my, index)


func _on_capture_hover(hovered: bool) -> void:
	if hovered:
		_request_hover(HoverKind.CAPTURE, false, 0, _capture_star, 0.0)
	else:
		_leave_hover(HoverKind.CAPTURE, false, 0)


func _on_weather_hover(hovered: bool) -> void:
	if hovered:
		_request_hover(HoverKind.WEATHER, false, 0, _weather_hover, 0.0)
	else:
		_leave_hover(HoverKind.WEATHER, false, 0)


func _can_show_hover() -> bool:
	return is_visible_in_tree() and _input_context().battle_controls()


static func _is_valid_hover_anchor(anchor: Control) -> bool:
	return (
		anchor != null and is_instance_valid(anchor)
		and anchor.is_inside_tree() and anchor.is_visible_in_tree()
	)


func _request_hover(
	kind: int, is_my: bool, index: int, anchor: Control, delay: float
) -> void:
	_hide_hover()
	if not _can_show_hover() or not _is_valid_hover_anchor(anchor):
		return
	if delay > 0.0:
		_pending_kind = kind
		_pending_is_my = is_my
		_pending_index = index
		_pending_source = anchor
		_hover_delay.start(delay)
		return
	_show_hover(kind, is_my, index, anchor)


func _leave_hover(kind: int, is_my: bool, index: int) -> void:
	var active_match := (
		_hover_kind == kind and _hover_is_my == is_my and _hover_index == index
	)
	var pending_match := (
		_pending_kind == kind and _pending_is_my == is_my and _pending_index == index
	)
	if active_match or pending_match:
		_hide_hover()


func _on_hover_delay_timeout() -> void:
	var kind := _pending_kind
	var is_my := _pending_is_my
	var index := _pending_index
	var anchor := _pending_source
	_pending_kind = HoverKind.NONE
	_pending_is_my = false
	_pending_index = 0
	_pending_source = null
	if kind == HoverKind.NONE:
		return
	if not _can_show_hover() or not _is_valid_hover_anchor(anchor):
		return
	_show_hover(kind, is_my, index, anchor)


func _show_hover(kind: int, is_my: bool, index: int, anchor: Control) -> void:
	_hide_hover()
	if not _can_show_hover() or not _is_valid_hover_anchor(anchor):
		return
	_hover_kind = kind
	_hover_is_my = is_my
	_hover_index = index
	_hover_anchor = anchor
	if not _display_hover(kind, is_my, index, anchor):
		_hide_hover()


func _hide_hover() -> void:
	if _hover_delay != null:
		_hover_delay.stop()
	_pending_kind = HoverKind.NONE
	_pending_is_my = false
	_pending_index = 0
	_pending_source = null
	_hover_kind = HoverKind.NONE
	_hover_is_my = false
	_hover_index = 0
	_hover_anchor = null
	if _equip_tips_my != null:
		_equip_tips_my.root.visible = false
	if _equip_tips_rival != null:
		_equip_tips_rival.root.visible = false
	if _guardian_tips_my != null:
		_guardian_tips_my.root.visible = false
	if _guardian_tips_rival != null:
		_guardian_tips_rival.root.visible = false
	if _bloodline_tips_my != null:
		_bloodline_tips_my.root.visible = false
	if _bloodline_tips_rival != null:
		_bloodline_tips_rival.root.visible = false
	if _weather_tip != null:
		_weather_tip.visible = false
	if _property_tips_slot != null:
		_property_tips_slot.visible = false
	if _mounted_property_tips != null and is_instance_valid(_mounted_property_tips):
		_mounted_property_tips.hide_property()
	if _hover_bubble != null:
		_hover_bubble.close()


func _refresh_active_hover_for_side(my_side: bool) -> void:
	if _hover_kind == HoverKind.NONE or _hover_is_my != my_side:
		return
	if not _can_show_hover() or not _is_valid_hover_anchor(_hover_anchor):
		_hide_hover()
		return
	if not _display_hover(_hover_kind, _hover_is_my, _hover_index, _hover_anchor):
		_hide_hover()


func _refresh_hover_if_kind(kind: int) -> void:
	if _hover_kind == kind:
		_refresh_active_hover_for_side(_hover_is_my)


func _refresh_hover_for_side_if_kind(kind: int, my_side: bool) -> void:
	if _hover_kind == kind and _hover_is_my == my_side:
		_refresh_active_hover_for_side(my_side)


func _cancel_hover_for_side(my_side: bool) -> void:
	var active_match := _hover_kind != HoverKind.NONE and _hover_is_my == my_side
	var pending_match := _pending_kind != HoverKind.NONE and _pending_is_my == my_side
	if active_match or pending_match:
		_hide_hover()


func _cancel_hover_kind_for_side(kind: int, my_side: bool) -> void:
	var active_match := _hover_kind == kind and _hover_is_my == my_side
	var pending_match := _pending_kind == kind and _pending_is_my == my_side
	if active_match or pending_match:
		_hide_hover()


func _ensure_property_tips() -> RocoEdgeCombatPropertyTips:
	if _property_tips_slot == null:
		return null
	if (
		_mounted_property_tips != null
		and is_instance_valid(_mounted_property_tips)
		and _property_tips_slot.is_mounted()
	):
		return _mounted_property_tips
	var mounted := _property_tips_slot.ensure_mounted() as RocoEdgeCombatPropertyTips
	if mounted == null:
		return null
	_mounted_property_tips = mounted
	if _deferred_ui != null:
		_deferred_ui.attach_subtree(mounted)
	return mounted


func _on_property_tips_unmounting(view: Node) -> void:
	if _deferred_ui != null and is_instance_valid(view):
		_deferred_ui.detach_subtree(view)
	if view == _mounted_property_tips:
		_mounted_property_tips = null
		if _hover_kind == HoverKind.PROPERTY:
			_hide_hover()


func _display_hover(kind: int, is_my: bool, index: int, anchor: Control) -> bool:
	match kind:
		HoverKind.PROPERTY:
			return _display_property_hover(is_my, index)
		HoverKind.EQUIPMENT:
			return _display_equipment_hover(is_my, index)
		HoverKind.GUARDIAN:
			return _display_guardian_hover(is_my)
		HoverKind.BLOODLINE:
			return _display_bloodline_hover(is_my)
		HoverKind.WEATHER:
			return _display_weather_hover(anchor)
		HoverKind.BUFF:
			return _display_buff_hover(is_my, index, anchor)
		HoverKind.INTIMACY:
			return _display_intimacy_hover(is_my, anchor)
		HoverKind.CAPTURE:
			return _display_capture_hover(anchor)
	return false


func _display_property_hover(is_my: bool, index: int) -> bool:
	var entry := _entry_for(is_my)
	if entry == null or index < 0 or index >= entry.property_ids.size():
		return false
	if index >= entry.property_icons.size():
		return false
	var property_id: int = entry.property_ids[index]
	var icon: RocoEdgeOfficialRemoteImage = entry.property_icons[index]
	if property_id <= 0 or not icon.visible or not icon.is_visible_in_tree():
		return false
	var mounted := _ensure_property_tips()
	if mounted == null:
		return false
	_property_tips_slot.position = property_tip_position(is_my, index)
	_property_tips_slot.visible = true
	if not mounted.show_property(property_id):
		_property_tips_slot.visible = false
		return false
	return true


func _equip_tip_for(is_my: bool) -> EquipTipNodes:
	return _equip_tips_my if is_my else _equip_tips_rival


func _guardian_tip_for(is_my: bool) -> GuardianTipNodes:
	return _guardian_tips_my if is_my else _guardian_tips_rival


func _bloodline_tip_for(is_my: bool) -> BloodlineTipNodes:
	return _bloodline_tips_my if is_my else _bloodline_tips_rival


static func _equipment_tip_title(
	equipment: RocoEdgeCombatReadView.Equipment, slot: int
) -> String:
	if equipment == null or equipment.equipment_id <= 0:
		return EQUIPMENT_SLOT_NAMES[slot]
	return equipment.name if not equipment.name.is_empty() else EQUIPMENT_SLOT_NAMES[slot]


static func _equipment_tip_body(equipment: RocoEdgeCombatReadView.Equipment) -> String:
	if equipment == null or equipment.equipment_id <= 0:
		return "无"
	if equipment.base_effect == null:
		return "装备效果不可用"
	var body := "%s：%d" % [equipment.base_effect.attr_name, equipment.base_effect.value]
	if equipment.special_effect != null and equipment.special_effect.value != 0:
		body += "
%s：%d" % [
			equipment.special_effect.attr_name, equipment.special_effect.value
		]
	return body


func _display_equipment_hover(is_my: bool, index: int) -> bool:
	if index < 0 or index >= EQUIPMENT_SLOT_NAMES.size():
		return false
	var entry := _entry_for(is_my)
	if entry == null or entry.current_spirit == null:
		return false
	var tip := _equip_tip_for(is_my)
	if tip == null:
		return false
	var slot_x: float = EQUIP_TIP_X_MY[index] if is_my else EQUIP_TIP_X_RIVAL[index]
	var slot_y := EQUIP_TIP_Y_MY if is_my else EQUIP_TIP_Y_RIVAL
	tip.root.position = Vector2(slot_x, slot_y)
	var equipments: Array[RocoEdgeCombatReadView.Equipment] = entry.current_spirit.equipments
	var equipment: RocoEdgeCombatReadView.Equipment = (
		equipments[index] if index < equipments.size() else null
	)
	tip.title.text = _equipment_tip_title(equipment, index)
	tip.body.text = _equipment_tip_body(equipment)
	tip.root.visible = true
	return true


func _display_guardian_hover(is_my: bool) -> bool:
	var entry := _entry_for(is_my)
	if entry == null or entry.current_spirit == null or entry.current_side == null:
		return false
	var tip := _guardian_tip_for(is_my)
	if tip == null:
		return false
	tip.root.position = (
		GUARDIAN_TIP_POSITION_MY if is_my else GUARDIAN_TIP_POSITION_RIVAL
	)
	tip.title.text = "守护兽"
	var guardian: RocoEdgeCombatReadView.GuardianStats = (
		entry.current_side.display.guardian_pet
		if entry.current_side.display != null else null
	)
	if guardian == null:
		var names: Array[String] = ["精力", "物攻", "魔攻", "物防", "魔防"]
		for index in range(tip.rows.size()):
			tip.rows[index].text = "%s：—" % names[index]
	else:
		tip.rows[0].text = "精力：%d" % guardian.energy
		tip.rows[1].text = "物攻：%d" % guardian.attack
		tip.rows[2].text = "魔攻：%d" % guardian.ma
		tip.rows[3].text = "物防：%d" % guardian.defend
		tip.rows[4].text = "魔防：%d" % guardian.md
	tip.root.visible = true
	return true


static func _bloodline_tip_title(bloodline: RocoEdgeCombatReadView.Bloodline) -> String:
	var title := bloodline.name.strip_edges()
	if title.is_empty():
		title = "未知"
	return "血脉天赋：%s" % title


static func _bloodline_tip_description(
	bloodline: RocoEdgeCombatReadView.Bloodline
) -> String:
	if bloodline.has_description:
		return bloodline.description.replace("<br>", "
").replace("<br/>", "
")
	return "血脉效果资料暂不可用"


func _display_bloodline_hover(is_my: bool) -> bool:
	var entry := _entry_for(is_my)
	if entry == null or entry.current_spirit == null:
		return false
	var bloodline: RocoEdgeCombatReadView.Bloodline = entry.current_spirit.bloodline
	if bloodline == null or bloodline.id <= 0 or bloodline.raw_level <= 0:
		return false
	var tip := _bloodline_tip_for(is_my)
	if tip == null:
		return false
	tip.root.position = (
		BLOODLINE_TIP_POSITION_MY if is_my else BLOODLINE_TIP_POSITION_RIVAL
	)
	tip.title.text = _bloodline_tip_title(bloodline)
	tip.description.text = _bloodline_tip_description(bloodline)
	tip.description.position = Vector2(
		BLOODLINE_DESCRIPTION_X, BLOODLINE_DESCRIPTION_Y
	)
	tip.description.size = Vector2(BLOODLINE_DESCRIPTION_WIDTH, 0.0)
	var desc_height := bloodline_description_height(tip.description)
	tip.description.size = Vector2(BLOODLINE_DESCRIPTION_WIDTH, desc_height)
	tip.background.position = Vector2.ZERO
	tip.background.size = Vector2(
		BLOODLINE_TIP_WIDTH, BLOODLINE_TIP_BASE_HEIGHT + desc_height
	)
	tip.root.visible = true
	return true


func _set_weather_tip_background_height(height: float) -> void:
	var scale_x := height / WEATHER_TIP_BG_RAW_WIDTH
	var scale_y := WEATHER_TIP_BG_WIDTH / WEATHER_TIP_BG_RAW_HEIGHT
	_weather_tip_bg.scale = Vector2(scale_x, scale_y)
	_weather_tip_bg.position = Vector2(
		WEATHER_TIP_BG_X, WEATHER_TIP_BG_Y + height
	)


func _refresh_weather_tip() -> void:
	var title := _weather_name if not _weather_name.is_empty() else "天气"
	var base := _weather_description if not _weather_description.is_empty() else _weather_name
	var detail := "%s（剩余%d回合）" % [base, _weather_remaining]
	_weather_tip_title.text = title
	_weather_tip_description.text = detail
	_weather_tip_description.position = Vector2(7.0, 24.15)
	_weather_tip_description.size = Vector2(
		150.0, weather_tip_description_height(detail)
	)
	_set_weather_tip_background_height(weather_tip_background_height(detail))


func _display_weather_hover(anchor: Control) -> bool:
	if not _weather_active or anchor != _weather_hover or not _weather_hover.is_visible_in_tree():
		return false
	_refresh_weather_tip()
	_weather_tip.visible = true
	return true


func _display_buff_hover(is_my: bool, index: int, anchor: Control) -> bool:
	var entry := _entry_for(is_my)
	if entry == null or index < 0 or index >= entry.buff_hover_texts.size():
		return false
	var text := entry.buff_hover_texts[index]
	if text.is_empty() or not entry.buffs[index].visible:
		return false
	_show_bubble(anchor, text, true)
	return true


func _display_intimacy_hover(is_my: bool, anchor: Control) -> bool:
	var entry := _entry_for(is_my)
	if entry == null or entry.intimacy_hover_text.is_empty() or not entry.intimacy.visible:
		return false
	_show_bubble(anchor, entry.intimacy_hover_text, false)
	return true


func _display_capture_hover(anchor: Control) -> bool:
	if not _capture_star.visible or _capture_tooltip_text.is_empty():
		return false
	_show_bubble(anchor, _capture_tooltip_text, false)
	return true


func _show_bubble(anchor: Control, text: String, buff: bool) -> void:
	var markup := RocoEdgeTooltipBubble.escape(text)
	if buff:
		markup = "[color=#FF7A22]%s[/color]" % markup
	_hover_bubble.show_tip(
		anchor,
		markup,
		340.0,
		700.0,
		0.0,
		RocoEdgeTooltipBubble.Placement.ABOVE_CENTERED,
		80.0,
	)


func _exit_tree() -> void:
	if _hover_delay != null:
		_hover_delay.stop()
	if _hover_bubble != null:
		_hover_bubble.close()
	if _deferred_ui != null and _mounted_property_tips != null and is_instance_valid(_mounted_property_tips):
		_deferred_ui.detach_subtree(_mounted_property_tips)
	_mounted_property_tips = null
	_host = null
	_stop_weather_animation()


func _build_equip_tip(path: String) -> EquipTipNodes:
	return EquipTipNodes.new(
		get_node(path) as Control,
		get_node(path + "/Title") as Label,
		get_node(path + "/Body") as Label,
	)


func _build_guardian_tip(path: String) -> GuardianTipNodes:
	var rows: Array[Label] = []
	for row_name: String in ["Energy", "Attack", "MagicAttack", "Defend", "MagicDefend"]:
		rows.append(get_node("%s/%s" % [path, row_name]) as Label)
	return GuardianTipNodes.new(
		get_node(path) as Control,
		get_node(path + "/Title") as Label,
		rows,
	)


func _build_bloodline_tip(path: String) -> BloodlineTipNodes:
	return BloodlineTipNodes.new(
		get_node(path) as Control,
		get_node(path + "/Background") as TextureRect,
		get_node(path + "/Title") as Label,
		get_node(path + "/Description") as Label,
	)


func _build_hover_nodes() -> void:
	_equip_tips_my = _build_equip_tip("Design/EquipTips1")
	_equip_tips_rival = _build_equip_tip("Design/EquipTips2")
	_guardian_tips_my = _build_guardian_tip("Design/GuardianTips1")
	_guardian_tips_rival = _build_guardian_tip("Design/GuardianTips2")
	_bloodline_tips_my = _build_bloodline_tip("Design/BloodlineTip1")
	_bloodline_tips_rival = _build_bloodline_tip("Design/BloodlineTip2")


func _build_side(my_side: bool) -> SideEntry:
	var panel_path := "Design/MyPanel" if my_side else "Design/RivalPanel"
	var panel := get_node(panel_path) as Control
	var property_orbs: Array[TextureRect] = []
	for index in range(2):
		property_orbs.append(panel.get_node("PropertyOrb%d" % index) as TextureRect)
	var prefix := "My" if my_side else "Rival"
	var property_icons: Array[RocoEdgeOfficialRemoteImage] = []
	for index in range(2):
		var icon := get_node("Design/%sProperty%d" % [prefix, index]) as RocoEdgeOfficialRemoteImage
		icon.mouse_filter = Control.MOUSE_FILTER_STOP
		property_icons.append(icon)
	var row_name := "MyEquipment" if my_side else "RivalEquipment"
	var row := get_node("Design/" + row_name) as Control
	var slots: Array[Control] = []
	var placeholders: Array[TextureRect] = []
	for slot in range(5):
		slots.append(row.get_node("Slot%d" % slot) as Control)
		if slot < 4:
			placeholders.append(row.get_node("Slot%d/Placeholder" % slot) as TextureRect)
	var equipment_icons: Array[RocoEdgeOfficialRemoteImage] = []
	for slot in range(3):
		equipment_icons.append(row.get_node("Slot%d/Icon" % slot) as RocoEdgeOfficialRemoteImage)
	var bloodline_icon := row.get_node("Slot4/Icon") as RocoEdgeOfficialRemoteImage
	var balls_group := "MyBalls" if my_side else "RivalBalls"
	var balls: Array[BallEntry] = []
	for slot in range(6):
		var ball_base := "Design/%s/Ball%d" % [balls_group, slot]
		balls.append(BallEntry.new(
			get_node(ball_base) as Control,
			get_node(ball_base + "/Null") as TextureRect,
			get_node(ball_base + "/Empty") as TextureRect,
			get_node(ball_base + "/Ready") as TextureRect,
			get_node(ball_base + "/Active") as TextureRect
		))
	var side_index := 1 if my_side else 2
	var intimacy := get_node("Design/Intimacy%d" % side_index) as Control
	intimacy.mouse_filter = Control.MOUSE_FILTER_STOP
	var frames: Array[TextureRect] = []
	for frame in range(1, 7):
		frames.append(intimacy.get_node("Frame%d" % frame) as TextureRect)
	var progress := intimacy.get_node("Progress") as TextureRect
	var progress_atlas := progress.texture as AtlasTexture
	var progress_cell := (
		progress_atlas.region.size if progress_atlas != null else Vector2.ZERO
	)
	var entry := SideEntry.new(
		my_side,
		panel.get_node("AvatarClip/Portrait") as RocoEdgeOfficialRemoteImage,
		panel.get_node("HpClip/HpFill") as TextureRect,
		panel.get_node("HpClip/HpTrail") as TextureRect,
		panel.get_node("HpClip/HpHeal") as TextureRect,
		panel.get_node("HpFillMotion") as RocoEdgeAnimatedValue,
		panel.get_node("HpOverlayMotion") as RocoEdgeAnimatedValue,
		property_orbs,
		property_icons,
		row,
		slots,
		placeholders,
		equipment_icons,
		bloodline_icon,
		balls,
		get_node("Design/Level%d" % side_index) as Label,
		get_node("Design/LevelArt%d" % side_index) as TextureRect,
		get_node("Design/Name%d" % side_index) as Label,
		get_node("Design/HpText%d" % side_index) as Label,
		intimacy,
		frames,
		progress,
		progress_atlas,
		progress_cell,
		get_node("Design/IntimacyText%d" % side_index) as Label
	)
	for index in range(2):
		entry.property_ids.append(0)
	for index in range(2):
		entry.property_icons[index].mouse_entered.connect(
			_on_property_hover.bind(entry, index, true)
		)
		entry.property_icons[index].mouse_exited.connect(
			_on_property_hover.bind(entry, index, false)
		)
		entry.property_icons[index].gui_input.connect(
			_on_hover_motion.bind(HoverKind.PROPERTY, my_side, index, _on_property_hover.bind(entry, index, true))
		)
	for slot in range(5):
		entry.equipment_slots[slot].mouse_entered.connect(
			_on_equipment_hover.bind(entry, slot, true)
		)
		entry.equipment_slots[slot].mouse_exited.connect(
			_on_equipment_hover.bind(entry, slot, false)
		)
		entry.equipment_slots[slot].gui_input.connect(
			_on_hover_motion.bind(_equipment_hover_kind(slot), my_side, slot, _on_equipment_hover.bind(entry, slot, true))
		)
	entry.intimacy.mouse_entered.connect(_on_intimacy_hover.bind(entry, true))
	entry.intimacy.mouse_exited.connect(_on_intimacy_hover.bind(entry, false))
	entry.intimacy.gui_input.connect(
		_on_hover_motion.bind(HoverKind.INTIMACY, my_side, 0, _on_intimacy_hover.bind(entry, true))
	)
	entry.lineup_panel = get_node("Design/Lineup%d" % side_index) as Control
	entry.lineup_cells = _build_lineup(entry.lineup_panel)
	entry.hp_fill_motion.value_changed.connect(_on_hp_fill_value.bind(entry))
	entry.hp_overlay_motion.value_changed.connect(_on_hp_overlay_value.bind(entry))
	var buff_container := panel.get_node("BuffContainer") as Control
	for index in range(BUFF_ICON_COUNT):
		var buff := buff_container.get_node("Buff%d" % index) as TextureRect
		entry.buffs.append(buff)
		entry.buff_hover_texts.append("")
		buff.mouse_entered.connect(_on_buff_hover.bind(entry, index, true))
		buff.mouse_exited.connect(_on_buff_hover.bind(entry, index, false))
		buff.gui_input.connect(
			_on_hover_motion.bind(HoverKind.BUFF, my_side, index, _on_buff_hover.bind(entry, index, true))
		)
	for ball: BallEntry in balls:
		ball.root.mouse_entered.connect(_on_ball_hover.bind(my_side, true))
		ball.root.mouse_exited.connect(_on_ball_hover.bind(my_side, false))
		ball.root.gui_input.connect(_on_ball_motion.bind(my_side))
	return entry


func _build_lineup(panel: Control) -> Array[LineupCellEntry]:
	var cells: Array[LineupCellEntry] = []
	for slot in range(6):
		var cell_root := panel.get_node("Cell%d" % slot) as Control
		var skills: Array[Label] = []
		for index in range(4):
			skills.append(cell_root.get_node("Skill%d" % index) as Label)
		var icon := cell_root.get_node("IconClip/Icon") as RocoEdgeOfficialRemoteImage
		cells.append(LineupCellEntry.new(
			cell_root,
			cell_root.get_node("Background") as TextureRect,
			icon,
			skills,
			icon.material as ShaderMaterial
		))
	return cells


func _build_skill(slot: int) -> SkillCardEntry:
	var base := "Design/Dock/SkillGrid/SkillSlot%d" % slot
	var visual := get_node(base + "/Visual") as Control
	var entry := SkillCardEntry.new(
		slot,
		visual,
		visual.get_node("EmptyBg") as TextureRect,
		visual.get_node("NormalBg") as TextureRect,
		visual.get_node("PressedBg") as TextureRect,
		visual.get_node("HighlightBg") as TextureRect,
		visual.get_node("PpTrack") as TextureRect,
		visual.get_node("PpFill") as Control,
		visual.get_node("PpPotion") as TextureRect,
		visual.get_node("PowerCaption") as Label,
		visual.get_node("Name") as Label,
		visual.get_node("Power") as Label,
		visual.get_node("Speed") as Label,
		visual.get_node("PpText") as Label,
		visual.get_node("DamagePhysical") as TextureRect,
		visual.get_node("DamageMagic") as TextureRect,
		visual.get_node("PropertyIcon") as RocoEdgeOfficialRemoteImage,
		get_node(base + "/Hit") as Button,
		visual.material as ShaderMaterial
	)
	entry.hit.pressed.connect(_on_skill_pressed.bind(slot))
	entry.hit.mouse_entered.connect(_on_skill_hover.bind(slot, true))
	entry.hit.mouse_exited.connect(_on_skill_hover.bind(slot, false))
	entry.hit.gui_input.connect(_on_skill_input.bind(slot))
	entry.hit.button_down.connect(_on_skill_down.bind(slot, true))
	entry.hit.button_up.connect(_on_skill_down.bind(slot, false))
	return entry


func _build_control(binding: String) -> ControlEntry:
	var base := "Design/Dock/%s" % CONTROL_NODES[binding]
	var button := get_node(base) as Button
	var visual := get_node(base + "/Visual") as Control
	var entry := ControlEntry.new(
		binding,
		button,
		visual,
		visual.get_node("Normal") as TextureRect,
		visual.get_node("Hover") as TextureRect,
		visual.get_node("Pressed") as TextureRect,
		visual.get_node("Active") as TextureRect,
		visual.material as ShaderMaterial
	)
	button.pressed.connect(_on_control_pressed.bind(binding))
	button.mouse_entered.connect(_on_control_hover.bind(binding, true))
	button.mouse_exited.connect(_on_control_hover.bind(binding, false))
	button.button_down.connect(_on_control_down.bind(binding, true))
	button.button_up.connect(_on_control_down.bind(binding, false))
	return entry


func bind(host: Variant) -> void:  # dynamic: runtime host is a duck-typed stage seam.
	_host = host
	# dynamic: asset host signal check across the duck-typed seam.
	var asset_host: Variant = host if host != null and host.has_signal("asset_cached") else null
	for entry: SideEntry in [_my_entry, _rival_entry]:
		if entry == null:
			continue
		entry.portrait.bind(asset_host)
		for icon: RocoEdgeOfficialRemoteImage in entry.property_icons:
			icon.bind(asset_host)
		for icon: RocoEdgeOfficialRemoteImage in entry.equipment_icons:
			icon.bind(asset_host)
		entry.bloodline_icon.bind(asset_host)
		for cell: LineupCellEntry in entry.lineup_cells:
			cell.icon.bind(asset_host)
	for entry: SkillCardEntry in _skills:
		entry.property_icon.bind(asset_host)
	if host == null:
		clear()


func clear() -> void:
	_hide_hover()
	_replay_frame = null
	_round_number = 0
	_round_serial = -1
	_round_transition_complete = false
	if _round_transition != null:
		_round_transition.stop()
	_weather_active = false
	_weather_name = ""
	_weather_description = ""
	_weather_remaining = 0
	_clear_weather()
	_medallion.tooltip_text = ""
	_status_text = ""
	_phase_text = ""
	_countdown_remaining = 0
	_refresh_countdown()
	_refresh_prompt()
	_clear_log()
	_reset_capture()
	for entry: SideEntry in [_my_entry, _rival_entry]:
		if entry != null:
			entry.lineup_hovered = false
			entry.buffs_withdrawn = false
			_render_side(entry, null, null, "", false)
			_reset_buff_rows(entry, true)
	for entry: SkillCardEntry in _skills:
		_reset_skill(entry)
	for binding: String in CONTROL_BINDINGS:
		var control: ControlEntry = _controls[binding] as ControlEntry
		control.enabled = false
		control.permission = true
		control.selected = false
		control.hovered = false
		control.pressed = false
		_refresh_control(control)
	_my_level = 0
	_rival_level = 0
	_update_level_colors()


func _clear_log() -> void:
	_preview_cache.reset()
	_book = null
	_expanded_log_cache.reset()
	_log_populated = false
	_log_expanded = false
	_expanded_text.text = ""
	_compact_log.text = LOG_EMPTY_TEXT
	_apply_log_visibility()


func _clear_weather() -> void:
	_weather_ring.visible = false
	for ring: TextureRect in _weather_rings:
		ring.visible = false
	_stop_weather_animation()
	_weather_fallback.text = ""
	_weather_fallback.visible = false
	if _weather_hover != null:
		_weather_hover.visible = false
	if _weather_tip != null:
		_weather_tip.visible = false


func _stop_weather_animation() -> void:
	if _weather_player != null and is_instance_valid(_weather_player):
		_weather_player.stop()
		_weather_player.hide()
	_weather_player = null
	_shown_weather_asset = 0
	if _weather_slots != null and is_instance_valid(_weather_slots):
		_weather_slots.visible = false


func _reset_skill(entry: SkillCardEntry) -> void:
	entry.present = false
	entry.enabled = false
	entry.depleted = false
	entry.highlighted = false
	entry.pressed = false
	entry.simulating_click = false
	entry.name_label.text = ""
	entry.power_label.text = ""
	entry.speed_label.text = ""
	entry.pp_label.text = ""
	entry.pp_fill.size = Vector2(0.0, PP_FILL_HEIGHT)
	entry.property_icon.visible = false
	entry.property_icon.load_key(null)
	entry.gray_material.set_shader_parameter("grayscale", false)
	entry.hit.disabled = true
	entry.hit.mouse_default_cursor_shape = Control.CURSOR_ARROW
	_refresh_skill_visual(entry)


func show_side(
	side: RocoEdgeCombatReadView.ReadSide,
	my_side: bool,
	active: RocoEdgeCombatReadView.ActiveSpirit,
	display_name: String,
	show_capture_probability := true
) -> void:
	var entry: SideEntry = _my_entry if my_side else _rival_entry
	_render_side(entry, side, active, display_name, show_capture_probability)


func set_roster_details_enabled(enabled: bool) -> void:
	if _roster_details_enabled == enabled:
		return
	_roster_details_enabled = enabled
	for entry: SideEntry in [_my_entry, _rival_entry]:
		if entry == null:
			continue
		if not enabled:
			entry.lineup_hovered = false
		_refresh_lineup_visibility(entry)


func set_deferred_images(deferred: RocoEdgeDeferredUiImages) -> void:
	_deferred_ui = deferred
	if _deferred_ui == null:
		return
	for entry: SideEntry in [_my_entry, _rival_entry]:
		if entry == null:
			continue
		for cell: LineupCellEntry in entry.lineup_cells:
			if cell.background != null:
				_deferred_ui.sync_node_texture(cell.background, cell.background.texture)
	if _mounted_property_tips != null and is_instance_valid(_mounted_property_tips):
		_deferred_ui.attach_subtree(_mounted_property_tips)


func actor_entered(my_side: bool) -> void:
	var entry: SideEntry = _my_entry if my_side else _rival_entry
	if entry == null:
		return
	entry.buffs_withdrawn = false
	_reset_buff_rows(entry, false)


func actor_withdrawn(my_side: bool) -> void:
	var entry: SideEntry = _my_entry if my_side else _rival_entry
	if entry == null:
		return
	entry.buffs_withdrawn = true
	_reset_buff_rows(entry, false)


func show_buffs(
	my_active: RocoEdgeCombatReadView.ActiveSpirit,
	rival_active: RocoEdgeCombatReadView.ActiveSpirit,
	my_display: RocoEdgeCombatReadView.SideDisplay,
	rival_display: RocoEdgeCombatReadView.SideDisplay,
	hud: RocoEdgeCombatPlaybackHud = null
) -> void:
	_render_side_buffs(_my_entry, my_active, my_display, hud, true)
	_render_side_buffs(_rival_entry, rival_active, rival_display, hud, false)


func set_capture_rate_source(source: RocoEdgeCombatCaptureRateSource) -> void:
	var display: RocoEdgeCombatCaptureRateDisplay = (
		source.project_base() if source != null else null
	)
	if _capture_base_matches(display):
		return
	_capture_base_initialized = true
	_capture_base_present = display != null
	_capture_base_tooltip = display.tooltip_value() if display != null else 0
	_capture_base_visual = display.visual_percent() if display != null else 0
	_set_capture_preview_frame(0)
	if display == null:
		_set_capture_fill_frame(0)
		_set_capture_tooltip_text(CAPTURE_UNKNOWN_TOOLTIP)
		return
	_set_capture_fill_frame(display.visual_percent())
	_set_capture_tooltip_text("捕获概率%d%%" % display.tooltip_value())


func set_capture_rate_display(display: RocoEdgeCombatCaptureRateDisplay) -> void:
	if display == null:
		_set_capture_preview_frame(0)
		_set_capture_tooltip_text(CAPTURE_UNKNOWN_TOOLTIP)
		return
	_set_capture_preview_frame(display.visual_percent())
	_set_capture_tooltip_text("捕获概率%d%%" % display.tooltip_value())


func _capture_base_matches(display: RocoEdgeCombatCaptureRateDisplay) -> bool:
	if not _capture_base_initialized:
		return false
	if display == null:
		return not _capture_base_present
	if not _capture_base_present:
		return false
	return (
		display.tooltip_value() == _capture_base_tooltip
		and display.visual_percent() == _capture_base_visual
	)


func _reset_capture() -> void:
	_capture_base_initialized = false
	_capture_base_present = false
	_capture_base_tooltip = 0
	_capture_base_visual = 0
	_set_capture_fill_frame(0)
	_set_capture_preview_frame(0)
	_set_capture_tooltip_text(CAPTURE_ZERO_TOOLTIP)


func _set_capture_tooltip_text(value: String) -> void:
	_capture_tooltip_text = value
	_capture_star.tooltip_text = ""
	_refresh_hover_if_kind(HoverKind.CAPTURE)


func _set_capture_fill_frame(percent: int) -> void:
	_set_capture_atlas_frame(_capture_fill_atlas, _capture_fill_cell, percent)


func _set_capture_preview_frame(percent: int) -> void:
	_set_capture_atlas_frame(_capture_preview_atlas, _capture_preview_cell, percent)


static func _set_capture_atlas_frame(
	atlas: AtlasTexture, cell: Vector2, percent: int
) -> void:
	if atlas == null or cell.x <= 0.0 or cell.y <= 0.0:
		return
	var frame_index := clampi(percent - 1, 0, CAPTURE_FRAME_COUNT - 1)
	var column := frame_index % CAPTURE_COLUMNS
	var row := int(floor(float(frame_index) / float(CAPTURE_COLUMNS)))
	atlas.region = Rect2(float(column) * cell.x, float(row) * cell.y, cell.x, cell.y)


func _render_side(
	entry: SideEntry,
	side: RocoEdgeCombatReadView.ReadSide,
	active: RocoEdgeCombatReadView.ActiveSpirit,
	display_name: String,
	show_capture_probability := true
) -> void:
	var filled := side != null and active != null and active.spirit != null
	var spirit: RocoEdgeCombatReadView.Spirit = active.spirit if filled else null
	if entry.is_my:
		_my_level = spirit.level if spirit != null else 0
	else:
		_rival_level = spirit.level if spirit != null else 0
	if filled and spirit != null:
		var label_name := display_name.strip_edges()
		if label_name.is_empty():
			label_name = spirit.name.strip_edges()
		entry.name_label.text = label_name
		entry.level_label.text = str(spirit.level)
		entry.hp_text.text = "%d/%d" % [active.current_hp, spirit.max_hp]
		var max_hp := spirit.max_hp
		var ratio := clampf(float(active.current_hp) / float(max_hp), 0.0, 1.0) if max_hp > 0 else 0.0
		var actor_key := "%d:%d" % [active.position, spirit.spirit_id]
		_set_hp_state(entry, actor_key, ratio)
		_load_portrait(entry, spirit)
		entry.current_side = side
		entry.current_spirit = spirit
		_render_properties(entry, spirit)
		_render_equipment(entry, spirit)
		_render_intimacy(entry, spirit)
	else:
		entry.current_side = null
		entry.current_spirit = null
		entry.name_label.text = ""
		entry.level_label.text = ""
		entry.hp_text.text = ""
		_reset_hp(entry, 1, "", -1.0)
		entry.portrait.visible = false
		entry.portrait.load_key(null)
		entry.portrait.tooltip_text = ""
		_render_properties(entry, null)
		_render_equipment(entry, null)
		entry.intimacy_hover_text = ""
		entry.intimacy.visible = false
		entry.intimacy_text.visible = false
		entry.intimacy_text.text = ""
		entry.intimacy.tooltip_text = ""
		_show_intimacy_frame(entry, 1)
	_render_balls(entry, side, active, filled)
	_render_lineup(entry, side, active)
	if not entry.is_my:
		_capture_star.visible = filled and show_capture_probability
	_update_level_colors()
	if filled:
		_refresh_active_hover_for_side(entry.is_my)
	else:
		_cancel_hover_for_side(entry.is_my)


func _on_ball_hover(my_side: bool, hovered: bool) -> void:
	var entry: SideEntry = _my_entry if my_side else _rival_entry
	if entry == null:
		return
	if hovered and not _can_show_hover():
		entry.lineup_hovered = false
		_refresh_lineup_visibility(entry)
		return
	entry.lineup_hovered = hovered if _roster_details_enabled else false
	_refresh_lineup_visibility(entry)


func _refresh_lineup_visibility(entry: SideEntry) -> void:
	if entry.lineup_panel == null:
		return
	entry.lineup_panel.visible = entry.lineup_hovered and _roster_details_enabled


func _render_lineup(
	entry: SideEntry,
	side: RocoEdgeCombatReadView.ReadSide,
	active: RocoEdgeCombatReadView.ActiveSpirit
) -> void:
	if side == null or active == null or active.spirit == null:
		entry.lineup_hovered = false
	var spirits: Array[RocoEdgeCombatReadView.Spirit] = []
	if side != null:
		spirits = side.spirits
	var active_position := 0
	if active != null and active.spirit != null and active.current_hp > 0:
		active_position = active.position
	for slot in range(entry.lineup_cells.size()):
		var cell: LineupCellEntry = entry.lineup_cells[slot]
		var spirit: RocoEdgeCombatReadView.Spirit = (
			spirits[slot] if slot < spirits.size() else null
		)
		if spirit == null:
			_set_lineup_frame(cell, 3)
			_set_lineup_icon(cell, 0, false)
			_set_lineup_skills(cell, [], false)
			_set_lineup_gray(cell, false)
			continue
		var dead := spirit.current_hp <= 0
		var is_active := active_position == slot + 1 and spirit.current_hp > 0
		var icon_id := spirit.skin_id if spirit.skin_id > 0 else spirit.spirit_id
		if dead:
			_set_lineup_frame(cell, 5)
			_set_lineup_icon(cell, icon_id, false)
			_set_lineup_skills(cell, [], false)
			_set_lineup_gray(cell, true)
		elif is_active:
			_set_lineup_frame(cell, 1)
			_set_lineup_icon(cell, icon_id, true)
			_set_lineup_skills(cell, spirit.skills, true)
			_set_lineup_gray(cell, false)
		else:
			_set_lineup_frame(cell, 4)
			_set_lineup_icon(cell, icon_id, false)
			_set_lineup_skills(cell, [], false)
			_set_lineup_gray(cell, false)
	_refresh_lineup_visibility(entry)


func _set_lineup_frame(cell: LineupCellEntry, frame: int) -> void:
	if cell.frame == frame:
		return
	cell.frame = frame
	var index := frame - 1
	if index < 0 or index >= _lineup_cell_textures.size():
		return
	var texture: Texture2D = _lineup_cell_textures[index]
	if texture != null:
		cell.background.texture = texture
		if _deferred_ui != null:
			_deferred_ui.sync_node_texture(cell.background, texture)


func _set_lineup_icon(cell: LineupCellEntry, icon_id: int, shown: bool) -> void:
	if not shown or icon_id <= 0:
		if cell.icon_asset_id != 0:
			cell.icon.load_key(null)
			cell.icon_asset_id = 0
		cell.icon.visible = false
		return
	cell.icon.visible = true
	if cell.icon_asset_id != icon_id:
		cell.icon.load_key(RocoEdgeResourceKey.spirit_icon(icon_id))
		cell.icon_asset_id = icon_id


func _set_lineup_skills(
	cell: LineupCellEntry,
	skills: Array[RocoEdgeCombatReadView.Skill],
	shown: bool
) -> void:
	for index in range(cell.skills.size()):
		var label: Label = cell.skills[index]
		var visible := shown and index < skills.size()
		var text := ""
		if visible:
			var skill: RocoEdgeCombatReadView.Skill = skills[index]
			if skill != null:
				text = skill.name
		if label.text != text:
			label.text = text
		if label.visible != visible:
			label.visible = visible


func _set_lineup_gray(cell: LineupCellEntry, gray: bool) -> void:
	if cell.gray == gray:
		return
	cell.gray = gray
	if cell.gray_material != null:
		cell.gray_material.set_shader_parameter("grayscale", gray)


func _render_side_buffs(
	entry: SideEntry,
	active: RocoEdgeCombatReadView.ActiveSpirit,
	display: RocoEdgeCombatReadView.SideDisplay,
	hud: RocoEdgeCombatPlaybackHud,
	my_side: bool
) -> void:
	if entry == null:
		return
	var hud_slot: RocoEdgeCombatPlaybackHudSlot = (
		(hud.my() if my_side else hud.rival()) if hud != null else null
	)
	var rows := BuffRows.side_rows(active, display, hud_slot, entry.buffs_withdrawn)
	_render_buff_icons(entry, rows)


func _render_buff_icons(
	entry: SideEntry, rows: Array[RocoEdgeCombatReadView.BuffRow]
) -> void:
	if entry.buffs_initialized and _same_buff_rows(entry.buff_rows, rows):
		return
	entry.buffs_initialized = true
	entry.buff_rows.clear()
	entry.buff_rows.assign(rows)
	for index in range(entry.buff_hover_texts.size()):
		entry.buff_hover_texts[index] = ""
	for icon: TextureRect in entry.buffs:
		icon.visible = false
		icon.tooltip_text = ""
	var shown := 0
	for row: RocoEdgeCombatReadView.BuffRow in rows:
		if row.name.strip_edges().is_empty():
			continue
		var icon_key := row.icon
		if not BuffRows.BUFF_ICONS.has(icon_key):
			push_error("Unknown combat buff icon: %s" % icon_key)
			continue
		if shown >= entry.buffs.size():
			push_error("Flash buff capacity exceeded")
			break
		var badge: TextureRect = entry.buffs[shown]
		entry.buff_hover_texts[shown] = (
			row.description if not row.description.is_empty() else row.name
		)
		shown += 1
		badge.texture = BuffRows.BUFF_ICONS[icon_key]
		badge.tooltip_text = ""
		badge.visible = true
	_refresh_hover_for_side_if_kind(HoverKind.BUFF, entry.is_my)


static func _same_buff_rows(
	left: Array[RocoEdgeCombatReadView.BuffRow],
	right: Array[RocoEdgeCombatReadView.BuffRow]
) -> bool:
	if left.size() != right.size():
		return false
	for index in range(left.size()):
		if not left[index].same_content(right[index]):
			return false
	return true


func _reset_buff_rows(entry: SideEntry, unload: bool) -> void:
	entry.buffs_initialized = false
	entry.buff_rows.clear()
	for index in range(entry.buff_hover_texts.size()):
		entry.buff_hover_texts[index] = ""
	for icon: TextureRect in entry.buffs:
		icon.visible = false
		icon.tooltip_text = ""
		if unload:
			icon.texture = null
	_cancel_hover_kind_for_side(HoverKind.BUFF, entry.is_my)


func _load_portrait(entry: SideEntry, spirit: RocoEdgeCombatReadView.Spirit) -> void:
	var icon_id := spirit.skin_id if spirit.skin_id > 0 else spirit.spirit_id
	if icon_id <= 0:
		entry.portrait.visible = false
		entry.portrait.load_key(null)
		return
	entry.portrait.visible = true
	entry.portrait.load_key(RocoEdgeResourceKey.spirit_icon(icon_id))
	entry.portrait.tooltip_text = ""


func _render_properties(
	entry: SideEntry, spirit: RocoEdgeCombatReadView.Spirit
) -> void:
	var properties: Array[RocoEdgeCombatReadView.Property] = []
	if spirit != null:
		properties = spirit.properties
	for index in range(2):
		var orb: TextureRect = entry.property_orbs[index]
		var icon: RocoEdgeOfficialRemoteImage = entry.property_icons[index]
		var property: RocoEdgeCombatReadView.Property = (
			properties[index] if index < properties.size() else null
		)
		var property_id := property.id if property != null else 0
		entry.property_ids[index] = property_id
		var shown := property_id > 0
		orb.visible = shown
		icon.visible = shown
		icon.tooltip_text = ""
		if shown:
			icon.load_key(RocoEdgeResourceKey.property_icon(property_id))
		else:
			icon.load_key(null)


func _render_equipment(
	entry: SideEntry,
	spirit: RocoEdgeCombatReadView.Spirit
) -> void:
	var filled := spirit != null
	entry.equipment_row.visible = filled
	var equipments: Array[RocoEdgeCombatReadView.Equipment] = []
	if filled:
		equipments = spirit.equipments
	for slot in range(3):
		var slot_node: Control = entry.equipment_slots[slot]
		var placeholder: TextureRect = entry.equipment_placeholders[slot]
		var icon: RocoEdgeOfficialRemoteImage = entry.equipment_icons[slot]
		var equipment: RocoEdgeCombatReadView.Equipment = (
			equipments[slot] if slot < equipments.size() else null
		)
		var has_equipment := filled and equipment != null and equipment.equipment_id > 0
		placeholder.visible = not has_equipment
		icon.visible = filled and has_equipment
		slot_node.tooltip_text = ""
		if filled and has_equipment and equipment != null:
			icon.load_key(
				RocoEdgeResourceKey.equipment_icon(equipment.equipment_type, equipment.equipment_id)
			)
		else:
			icon.load_key(null)
	var guardian_placeholder: TextureRect = entry.equipment_placeholders[3]
	guardian_placeholder.visible = true
	entry.equipment_slots[3].tooltip_text = ""
	var bloodline_slot: Control = entry.equipment_slots[4]
	var bloodline: RocoEdgeCombatReadView.Bloodline = spirit.bloodline if spirit != null else null
	var has_bloodline := (
		bloodline != null and bloodline.id > 0 and bloodline.raw_level > 0
	)
	bloodline_slot.visible = has_bloodline
	entry.bloodline_icon.visible = has_bloodline
	if has_bloodline and bloodline != null:
		entry.bloodline_icon.load_key(RocoEdgeResourceKey.bloodline_icon(bloodline.id))
	else:
		entry.bloodline_icon.load_key(null)
	bloodline_slot.tooltip_text = ""


func _render_intimacy(
	entry: SideEntry, spirit: RocoEdgeCombatReadView.Spirit
) -> void:
	entry.intimacy.visible = true
	entry.intimacy_text.text = ""
	entry.intimacy_text.visible = false
	var frame := 1
	var progress_frame := 0
	var label := ""
	var intimacy := spirit.intimacy
	if intimacy is RocoEdgeCombatReadView.IntimacyProgress:
		# PlayerInfoUILogic.setSpiritInfo shows the numeric closeness only while
		# affiliation is zero; setIntimacy fills energyLine frame closeness.
		var progress := intimacy as RocoEdgeCombatReadView.IntimacyProgress
		label = str(clampi(progress.closeness, 0, 100))
		progress_frame = clampi(progress.closeness, 1, 100)
	elif intimacy is RocoEdgeCombatReadView.IntimacyUnknown:
		var unknown := intimacy as RocoEdgeCombatReadView.IntimacyUnknown
		var closeness := mini(unknown.closeness, 100)
		var affiliation := mini(unknown.affiliation, 5)
		if unknown.affiliation == 0:
			label = str(closeness)
		var combined := closeness + affiliation
		var full_frame := _intimacy_combined_frame(combined)
		if full_frame > 0:
			frame = full_frame
		else:
			progress_frame = clampi(combined, 1, 100)
	elif intimacy != null:
		frame = _intimacy_frame(intimacy.kind.kind())
	if intimacy != null:
		var bonus := intimacy.bonus_text.strip_edges()
		entry.intimacy_hover_text = bonus if not bonus.is_empty() else "亲密度"
	else:
		entry.intimacy_hover_text = ""
	entry.intimacy.tooltip_text = ""
	_show_intimacy_frame(entry, frame, progress_frame)
	if not label.is_empty():
		entry.intimacy_text.text = label
		entry.intimacy_text.visible = true
	_refresh_hover_for_side_if_kind(HoverKind.INTIMACY, entry.is_my)


func _show_intimacy_frame(entry: SideEntry, frame: int, progress_frame: int = 0) -> void:
	var wanted := clampi(frame, 1, entry.intimacy_frames.size())
	var show_progress := progress_frame > 0 and entry.intimacy_progress != null
	if entry.intimacy_progress != null:
		entry.intimacy_progress.visible = show_progress
		if show_progress:
			_set_intimacy_progress_frame(entry, progress_frame)
	for index in range(entry.intimacy_frames.size()):
		var art: TextureRect = entry.intimacy_frames[index]
		art.visible = not show_progress and index + 1 == wanted


func _set_intimacy_progress_frame(entry: SideEntry, frame: int) -> void:
	if entry.intimacy_progress_atlas == null or entry.intimacy_progress_cell.x <= 0.0:
		return
	var frame_index := clampi(frame, 1, INTIMACY_PROGRESS_FRAMES) - 1
	var column := frame_index % INTIMACY_PROGRESS_COLUMNS
	var row := int(floor(float(frame_index) / float(INTIMACY_PROGRESS_COLUMNS)))
	entry.intimacy_progress_atlas.region = Rect2(
		float(column) * entry.intimacy_progress_cell.x,
		float(row) * entry.intimacy_progress_cell.y,
		entry.intimacy_progress_cell.x,
		entry.intimacy_progress_cell.y
	)


func _render_balls(
	entry: SideEntry,
	side: RocoEdgeCombatReadView.ReadSide,
	active: RocoEdgeCombatReadView.ActiveSpirit,
	filled: bool
) -> void:
	var spirits: Array[RocoEdgeCombatReadView.Spirit] = []
	if side != null:
		spirits = side.spirits
	for slot in range(entry.balls.size()):
		var ball: BallEntry = entry.balls[slot]
		var spirit: RocoEdgeCombatReadView.Spirit = (
			spirits[slot] if slot < spirits.size() else null
		)
		var empty := spirit == null or spirit.current_hp <= 0
		var is_active := (
			filled and spirit != null and spirit.current_hp > 0
			and active != null and active.position == slot + 1
		)
		var null_state := spirit == null
		ball.null_art.visible = null_state
		ball.empty.visible = not null_state and empty
		ball.active.visible = not null_state and is_active
		ball.ready.visible = not null_state and not empty and not is_active
		ball.root.tooltip_text = ""


static func hp_layer_position(layer: int, frame: int) -> Vector2:
	var index := clampi(frame, 1, 100) - 1
	var main_tx: int = HP_MAIN_TX[index]
	var x := HP_FILL_BASE_X + float(main_tx + 160) * 0.05
	if layer == 1:
		x += 0.3
	elif layer == 2:
		x += 0.3 + float(HP_HEAL_TX[index] - main_tx) * 0.05
	return Vector2(x, HP_FILL_Y + HP_FILL_VISUAL_HEIGHT)


static func _apply_hp_frame(entry: SideEntry, layer: int, frame: int) -> void:
	var position := hp_layer_position(layer, frame)
	if layer == 0:
		entry.hp_fill.position = position
	elif layer == 1:
		entry.hp_trail.position = position
	else:
		entry.hp_heal.position = position


func _reset_hp(
	entry: SideEntry, frame: int, actor_key: String, target_ratio: float
) -> void:
	entry.hp_actor_key = actor_key
	entry.hp_target_ratio = target_ratio
	entry.hp_last_frame = frame
	entry.hp_motion_overlay = 0
	entry.hp_fill_motion.reset(float(frame))
	entry.hp_overlay_motion.reset(float(frame))
	for layer in range(3):
		_apply_hp_frame(entry, layer, frame)
	entry.hp_trail.visible = false
	entry.hp_heal.visible = false


func _set_hp_state(entry: SideEntry, actor_key: String, ratio: float) -> void:
	var clamped := clampf(ratio, 0.0, 1.0)
	var frame := clampi(int(100.0 - 100.0 * clamped), 1, 100)
	if entry.hp_actor_key != actor_key or entry.hp_target_ratio < 0.0:
		_reset_hp(entry, frame, actor_key, clamped)
		return
	if is_equal_approx(entry.hp_target_ratio, clamped):
		return
	var previous := entry.hp_last_frame
	entry.hp_target_ratio = clamped
	if frame == previous:
		entry.hp_last_frame = frame
		entry.hp_motion_overlay = 0
		entry.hp_fill_motion.reset(float(frame))
		entry.hp_overlay_motion.reset(float(frame))
		for layer in range(3):
			_apply_hp_frame(entry, layer, frame)
		entry.hp_trail.visible = false
		entry.hp_heal.visible = false
		return
	var duration := float(absi(frame - previous)) * 0.8 / 100.0 + 0.4
	entry.hp_motion_overlay = 0
	entry.hp_fill_motion.reset(float(previous))
	entry.hp_overlay_motion.reset(float(previous))
	entry.hp_last_frame = frame
	if frame > previous:
		entry.hp_heal.visible = false
		_apply_hp_frame(entry, 2, frame)
		entry.hp_motion_overlay = 1
		entry.hp_trail.visible = true
		_apply_hp_frame(entry, 1, previous)
		_apply_hp_frame(entry, 0, previous)
		entry.hp_fill_motion.animate(float(previous), float(frame), 0.2)
		entry.hp_overlay_motion.animate(float(previous), float(frame), duration)
	else:
		entry.hp_trail.visible = false
		_apply_hp_frame(entry, 1, frame)
		entry.hp_motion_overlay = 2
		entry.hp_heal.visible = true
		_apply_hp_frame(entry, 2, previous)
		_apply_hp_frame(entry, 0, previous)
		entry.hp_overlay_motion.animate(float(previous), float(frame), 0.2)
		entry.hp_fill_motion.animate(float(previous), float(frame), duration)


func _on_hp_fill_value(value: float, entry: SideEntry) -> void:
	if entry == null or entry.hp_fill == null:
		return
	_apply_hp_frame(entry, 0, int(value))


func _on_hp_overlay_value(value: float, entry: SideEntry) -> void:
	if entry == null or entry.hp_motion_overlay == 0:
		return
	_apply_hp_frame(entry, entry.hp_motion_overlay, int(value))


func _update_level_colors() -> void:
	if _my_entry != null:
		_my_entry.level_label.add_theme_color_override("font_color", LEVEL_WHITE)
	if _rival_entry == null:
		return
	var color := LEVEL_WHITE
	if _my_level > 0 and _rival_level > 0:
		var difference := _rival_level - _my_level
		if difference <= -5:
			color = LEVEL_FAVORABLE
		elif difference < 5:
			color = LEVEL_WHITE
		elif difference <= 10:
			color = LEVEL_UNFAVORABLE
		else:
			color = LEVEL_DANGER
	_rival_entry.level_label.add_theme_color_override("font_color", color)


static func _intimacy_frame(kind: int) -> int:
	match kind:
		RocoEdgeCombatHistoryIntimacy.FRIENDLY:
			return 2
		RocoEdgeCombatHistoryIntimacy.CLOSE:
			return 3
		RocoEdgeCombatHistoryIntimacy.INSEPARABLE:
			return 4
		RocoEdgeCombatHistoryIntimacy.SOULMATE:
			return 5
		RocoEdgeCombatHistoryIntimacy.NEVER_LEAVE:
			return 6
		_:
			return 1


static func _intimacy_combined_frame(value: int) -> int:
	match value:
		105:
			return 2
		101:
			return 3
		103:
			return 4
		104:
			return 5
		102:
			return 6
		_:
			return 0


func show_round(round_number: int, presentation_serial: int = -1) -> void:
	if round_number <= 0 or round_number >= 1000:
		var previous_round := _round_number
		var previous_serial := _round_serial
		_round_number = 0
		_round_serial = -1
		_round_transition_complete = false
		if _round_transition != null:
			_round_transition.stop()
		if previous_round > 0:
			round_progress.emit(
				previous_round,
				previous_serial,
				RocoEdgeCombatHudDetails.RoundProgress.RESET
			)
		return
	if _round_number == round_number and _round_serial == presentation_serial:
		return
	if _round_number > 0 and not _round_transition_complete and _round_transition != null and not _round_transition.is_stopped():
		show_round(0)
	_round_number = round_number
	_round_serial = presentation_serial
	_round_transition_complete = presentation_serial < 0
	if _round_transition != null:
		_round_transition.stop()
		if presentation_serial >= 0:
			_round_transition.start()


func round_transition_playing() -> bool:
	return _round_transition != null and not _round_transition.is_stopped()


func round_transition_finished_for(round_number: int, presentation_serial: int) -> bool:
	return _round_serial == presentation_serial and _round_number == round_number and _round_transition_complete


func reset_presentation_motion() -> void:
	show_round(0)


func _on_round_transition_timeout() -> void:
	var finished_round := _round_number
	var finished_serial := _round_serial
	_round_transition_complete = true
	round_progress.emit(
		finished_round,
		finished_serial,
		RocoEdgeCombatHudDetails.RoundProgress.TRANSITION_FINISHED
	)


func show_weather(weather: RocoEdgeCombatReadView.Weather) -> void:
	var active := (
		weather != null and weather.effect != null
		and weather.effect.kind() != RocoEdgeCombatHistoryFieldEffect.NONE
		and weather.remaining != null and weather.remaining.value > 0
	)
	if not active:
		_weather_active = false
		_weather_name = ""
		_weather_description = ""
		_weather_remaining = 0
		_clear_weather()
		if _hover_kind == HoverKind.WEATHER or _pending_kind == HoverKind.WEATHER:
			_hide_hover()
		return
	_weather_active = true
	_weather_name = weather.name
	_weather_description = weather.description
	_weather_remaining = weather.remaining.value
	_weather_ring.visible = true
	var ring_frame := clampi(_weather_remaining, 1, 8)
	for index in range(_weather_rings.size()):
		var ring: TextureRect = _weather_rings[index]
		ring.visible = index + 1 == ring_frame
	var requested_asset := 0
	if weather.asset_id > 0 and weather.asset_id not in [0, 21, 100]:
		requested_asset = weather.asset_id
	if _shown_weather_asset != requested_asset:
		_stop_weather_animation()
		if requested_asset > 0:
			var player := (
				_weather_slots.get_node_or_null("Weather%d" % requested_asset)
				as RocoEdgeOfficialWeatherAnimation
			)
			if player != null:
				_weather_slots.visible = true
				player.show()
				if player.play_loop("Normal"):
					_weather_player = player
				else:
					player.hide()
					_weather_slots.visible = false
			_shown_weather_asset = requested_asset
	if _weather_player != null and is_instance_valid(_weather_player):
		_weather_fallback.text = ""
		_weather_fallback.visible = false
	else:
		_weather_fallback.text = _weather_name if not _weather_name.is_empty() else "天气"
		_weather_fallback.visible = true
	_weather_hover.visible = true
	_refresh_weather_tip()
	_refresh_hover_if_kind(HoverKind.WEATHER)


func show_countdown(remaining: int, _elapsed_seconds: float = 0.0, _restart: bool = false) -> void:
	_countdown_remaining = maxi(0, remaining)
	_refresh_countdown()


func _refresh_countdown() -> void:
	var digit_index := clampi(_countdown_remaining, 1, 10) - 1
	var show_digit := _countdown_remaining > 0
	_vs.visible = not show_digit
	for index in range(_digits.size()):
		var digit: TextureRect = _digits[index]
		digit.visible = show_digit and index == digit_index


func set_status(value: String) -> void:
	_status_text = value
	_refresh_prompt()


func show_phase_text(value: String) -> void:
	_phase_text = value
	_refresh_prompt()


func _refresh_prompt() -> void:
	var value := _status_text if not _status_text.is_empty() else _phase_text
	if value.is_empty():
		_prompt_label.text = ""
		_prompt_label.tooltip_text = ""
		_prompt_label.visible = false
		_apply_mdf_prompt_style()
		return
	_prompt_label.text = value
	_prompt_label.tooltip_text = value
	_prompt_label.visible = true
	if _prompt_font_covers(_prompt_mdf_font, value):
		_apply_mdf_prompt_style()
		return
	var fallback := prompt_fallback_font
	if fallback == null or not _prompt_font_covers(fallback, value):
		if not _prompt_fallback_warned:
			_prompt_fallback_warned = true
			push_warning("Flash prompt fallback font is unavailable or incomplete")
		_apply_mdf_prompt_style()
		return
	_prompt_label.material = null
	_prompt_label.add_theme_font_override("font", fallback)
	_prompt_label.add_theme_constant_override("outline_size", 3)
	_prompt_label.add_theme_font_size_override("font_size", _prompt_font_size(value, fallback))


func _apply_mdf_prompt_style() -> void:
	_prompt_label.material = _prompt_mdf_material
	if _prompt_mdf_font != null:
		_prompt_label.add_theme_font_override("font", _prompt_mdf_font)
	_prompt_label.add_theme_constant_override("outline_size", 2)
	_prompt_label.add_theme_font_size_override("font_size", PROMPT_MAX_FONT_SIZE)


static func _prompt_font_covers(font: Font, value: String) -> bool:
	if font == null:
		return false
	for index in range(value.length()):
		var code := value.unicode_at(index)
		if code <= 32:
			continue
		if code >= 0xD800 and code <= 0xDFFF:
			return false
		if not font.has_char(code):
			return false
	return true


static func _prompt_font_size(value: String, font: Font) -> int:
	var size := PROMPT_MAX_FONT_SIZE
	while size > PROMPT_MIN_FONT_SIZE:
		var measured := font.get_multiline_string_size(
			value, HORIZONTAL_ALIGNMENT_CENTER, PROMPT_WIDTH, size
		)
		if measured.x <= PROMPT_WIDTH + 0.5 and measured.y <= PROMPT_HEIGHT + 0.5:
			break
		size -= 2
	return size


func set_log_book(book: RocoEdgeCombatLogDisplayBook) -> void:
	if book == null:
		_clear_log()
		return
	if _book == book:
		return
	if _book != null and _book.same_content(book):
		return
	_book = book
	var preview := _preview_cache.preview(book, log_palette)
	if not preview.populated():
		_clear_log()
		return
	_log_populated = true
	var compact_markup := (
		_compact_markup(preview.bbcode) if not preview.bbcode.is_empty() else LOG_EMPTY_TEXT
	)
	_compact_log.text = compact_markup
	if _log_expanded:
		_sync_expanded_markup()
	_apply_log_visibility()


func set_replay_frame(frame: RocoEdgeReplayStageView) -> void:
	var same_replay := (
		(_replay_frame == null and frame == null)
		or (
			_replay_frame != null and frame != null
			and _replay_frame.token() == frame.token()
		)
	)
	_replay_frame = frame
	if same_replay:
		return
	if _log_populated and _log_expanded:
		_sync_expanded_markup()


func is_log_expanded() -> bool:
	return _log_expanded


func _toggle_log() -> void:
	if not _log_populated:
		return
	_log_expanded = not _log_expanded
	if _log_expanded:
		_sync_expanded_markup()
	_apply_log_visibility()


func _sync_expanded_markup() -> void:
	if not _log_populated or _book == null:
		_expanded_text.text = ""
		return
	var markup := _expanded_log_cache.markup(_book, _replay_frame)
	_expanded_text.text = "[font_size=12]%s[/font_size]" % markup if not markup.is_empty() else ""


func _apply_log_visibility() -> void:
	var expanded := _log_populated and _log_expanded
	_expanded_log.visible = expanded
	_expanded_scroll.visible = expanded
	_compact_scroll.visible = not _log_expanded
	_log_up.visible = not _log_expanded
	_log_down.visible = _log_expanded
	_log_toggle.tooltip_text = "收起战斗日志" if _log_expanded else "展开战斗日志"


static func _compact_markup(source: String) -> String:
	# Convert the shared preview's 1600x900 H5 pixel sizes into the 960x560
	# Flash design stage (scale 900/560), preserving relative emphasis.
	var sizes: Array[Vector2i] = [
		Vector2i(20, 12),
		Vector2i(18, 11),
		Vector2i(16, 10),
		Vector2i(14, 9),
		Vector2i(13, 8),
		Vector2i(4, 2),
	]
	var text := source
	for size: Vector2i in sizes:
		text = text.replace(
			"[font_size=%d]" % size.x, "[font_size=%d]" % size.y
		)
	return text


# dynamic: RichTextLabel metadata is an external engine Variant boundary.
func _on_log_meta_clicked(meta: Variant) -> void:
	if _replay_frame == null or not (meta is String):
		return
	var value := str(meta)
	if not value.begins_with("round:"):
		return
	var round_value := value.trim_prefix("round:")
	if not round_value.is_valid_int():
		return
	var target := _replay_frame.round_target(int(round_value))
	if target != null:
		log_seek_requested.emit(target.position())


func show_skill(
	slot: int,
	present: bool,
	display_name: String,
	power_text: String,
	speed_text: String,
	property_id: int,
	pp_text: String,
	enabled: bool,
	depleted: bool,
	damage_type: int,
	pp_ratio: float
) -> void:
	if slot < 0 or slot >= _skills.size():
		return
	var entry := _skills[slot]
	entry.present = present
	entry.enabled = enabled
	entry.depleted = depleted
	if not present:
		entry.highlighted = false
		entry.pressed = false
		entry.simulating_click = false
		entry.name_label.text = ""
		entry.power_label.text = ""
		entry.speed_label.text = ""
		entry.pp_label.text = ""
		entry.pp_fill.size = Vector2(0.0, PP_FILL_HEIGHT)
		entry.property_icon.visible = false
		entry.property_icon.load_key(null)
		_refresh_skill_visual(entry)
		return
	entry.name_label.text = display_name
	entry.power_label.text = power_text if not power_text.is_empty() else "—"
	entry.speed_label.text = speed_text
	entry.pp_label.text = pp_text
	_apply_pp_fill(entry, pp_ratio)
	entry.damage_physical.visible = damage_type == 1
	entry.damage_magic.visible = damage_type == 2
	entry.property_icon.visible = property_id > 0
	entry.property_icon.load_key(
		RocoEdgeResourceKey.property_icon(property_id) if property_id > 0 else null
	)
	_refresh_skill_visual(entry)


func update_skill_pp(
	slot: int,
	pp_text: String,
	depleted: bool,
	simulating_click: bool,
	pp_ratio: float
) -> void:
	if slot < 0 or slot >= _skills.size():
		return
	var entry := _skills[slot]
	entry.pp_label.text = pp_text if entry.present else ""
	entry.depleted = depleted
	entry.simulating_click = simulating_click
	if entry.present:
		_apply_pp_fill(entry, pp_ratio)
	_refresh_skill_visual(entry)


func _apply_pp_fill(entry: SkillCardEntry, ratio: float) -> void:
	entry.pp_fill.size = Vector2(
		PP_FILL_WIDTH * clampf(ratio, 0.0, 1.0), PP_FILL_HEIGHT
	)


func set_skill_interaction(
	slot: int,
	highlighted: bool,
	pressed: bool,
	simulating_click: bool
) -> void:
	if slot < 0 or slot >= _skills.size():
		return
	var entry := _skills[slot]
	entry.highlighted = highlighted
	entry.pressed = pressed
	entry.simulating_click = simulating_click
	_refresh_skill_visual(entry)


func _refresh_skill_visual(entry: SkillCardEntry) -> void:
	var present := entry.present
	entry.empty_bg.visible = not present
	entry.normal_bg.visible = present and not entry.pressed and not entry.highlighted
	entry.pressed_bg.visible = present and entry.pressed
	entry.highlight_bg.visible = present and entry.highlighted and not entry.pressed
	var contents_visible := present
	entry.pp_track.visible = contents_visible
	entry.pp_fill.visible = contents_visible
	entry.pp_potion.visible = contents_visible
	entry.power_caption.visible = contents_visible
	entry.name_label.visible = contents_visible
	entry.power_label.visible = contents_visible
	entry.speed_label.visible = contents_visible
	entry.pp_label.visible = contents_visible
	if not present:
		entry.damage_physical.visible = false
		entry.damage_magic.visible = false
	entry.hit.disabled = not present or not entry.enabled
	entry.hit.mouse_default_cursor_shape = (
		Control.CURSOR_POINTING_HAND if present and entry.enabled else Control.CURSOR_ARROW
	)
	var gray := present and entry.depleted and not entry.simulating_click
	entry.gray_material.set_shader_parameter("grayscale", gray)


func set_skills_visible(shown: bool) -> void:
	_skill_grid.visible = shown
	if not shown:
		for entry: SkillCardEntry in _skills:
			entry.highlighted = false
			entry.pressed = false
			_refresh_skill_visual(entry)


func skill_anchor(slot: int) -> Control:
	if slot < 0 or slot >= _skills.size():
		return null
	return _skills[slot].hit


func _on_skill_pressed(slot: int) -> void:
	var entry := _skills[slot]
	if not entry.present or not entry.enabled:
		return
	skill_pressed.emit(slot)


func _on_skill_hover(slot: int, hovered: bool) -> void:
	skill_hovered.emit(slot, hovered)


func _on_skill_input(event: InputEvent, slot: int) -> void:
	skill_scrolled.emit(event, slot)


func _on_skill_down(slot: int, pressed: bool) -> void:
	skill_pressed_state.emit(slot, pressed)


func control_button(binding: String) -> Button:
	var entry: ControlEntry = _controls.get(binding) as ControlEntry
	return entry.button if entry != null else null


func set_control_enabled(binding: String, enabled: bool) -> void:
	var entry: ControlEntry = _controls.get(binding) as ControlEntry
	if entry == null:
		return
	entry.enabled = enabled
	if not enabled:
		entry.hovered = false
		entry.pressed = false
	_refresh_control(entry)


func set_control_permission(binding: String, allowed: bool) -> void:
	var entry: ControlEntry = _controls.get(binding) as ControlEntry
	if entry == null:
		return
	entry.permission = allowed
	if not allowed:
		entry.hovered = false
		entry.pressed = false
	_refresh_control(entry)


func set_control_selected(binding: String, selected: bool) -> void:
	var entry: ControlEntry = _controls.get(binding) as ControlEntry
	if entry == null:
		return
	entry.selected = selected
	_refresh_control(entry)


func _control_disabled(entry: ControlEntry) -> bool:
	return not entry.enabled or not entry.permission


func _refresh_control(entry: ControlEntry) -> void:
	var disabled := _control_disabled(entry)
	var selected_active := entry.selected and entry.binding != "Escape"
	var frame := 1
	if disabled:
		frame = 4 if selected_active else 1
	elif selected_active:
		frame = 4
	elif entry.pressed:
		frame = 3
	elif entry.hovered:
		frame = 2
	entry.normal.visible = frame == 1
	entry.hover.visible = frame == 2
	entry.pressed_art.visible = frame == 3
	entry.active_art.visible = frame == 4
	entry.button.disabled = disabled
	entry.button.mouse_default_cursor_shape = (
		Control.CURSOR_ARROW if disabled else Control.CURSOR_POINTING_HAND
	)
	entry.gray_material.set_shader_parameter("grayscale", disabled)


func _on_control_pressed(binding: String) -> void:
	var entry: ControlEntry = _controls.get(binding) as ControlEntry
	if entry == null or _control_disabled(entry):
		return
	control_pressed.emit(binding)


func _on_control_hover(binding: String, hovered: bool) -> void:
	var entry: ControlEntry = _controls.get(binding) as ControlEntry
	if entry == null:
		return
	if _control_disabled(entry):
		entry.hovered = false
		entry.pressed = false
		_refresh_control(entry)
		return
	entry.hovered = hovered
	if not hovered:
		entry.pressed = false
	_refresh_control(entry)


func _on_control_down(binding: String, pressed: bool) -> void:
	var entry: ControlEntry = _controls.get(binding) as ControlEntry
	if entry == null:
		return
	if _control_disabled(entry):
		entry.pressed = false
		_refresh_control(entry)
		return
	entry.pressed = pressed
	_refresh_control(entry)
