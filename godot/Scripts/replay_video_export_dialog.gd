extends Control
class_name RocoEdgeReplayVideoExportDialog

## Inspector-styled modal dialog and collapsible floating progress HUD for
## desktop replay-to-MP4 video export.

class ExportRequest:
	var output_path: String
	var resolution: int
	var fps: int
	var bitrate_tier: int
	var threads: int
	var include_inspector: bool
	var include_audio: bool
	var show_battle_marks: bool
	var show_inspector_marks: bool
	var replay_skill_click: bool
	var timing: RocoEdgeReplayTimingPreferences

	func _init(
		p_output_path: String,
		p_resolution: int,
		p_fps: int,
		p_bitrate_tier: int,
		p_threads: int,
		p_include_inspector: bool,
		p_include_audio: bool,
		p_show_battle_marks: bool,
		p_show_inspector_marks: bool,
		p_replay_skill_click: bool,
		p_timing: RocoEdgeReplayTimingPreferences
	) -> void:
		output_path = p_output_path
		resolution = p_resolution
		fps = p_fps
		bitrate_tier = p_bitrate_tier
		threads = p_threads
		include_inspector = p_include_inspector
		include_audio = p_include_audio
		show_battle_marks = p_show_battle_marks
		show_inspector_marks = p_show_inspector_marks
		replay_skill_click = p_replay_skill_click
		timing = p_timing


signal export_requested(request: ExportRequest)
signal cancel_export_requested

@export var light_theme: Theme
@export var dark_theme: Theme

@onready var _shade: ColorRect = $Shade
@onready var _card: PanelContainer = $Card
@onready var _path_edit: LineEdit = $Card/Root/Scroll/Form/OutputCard/Body/PathRow/PathEdit
@onready var _browse_btn: Button = $Card/Root/Scroll/Form/OutputCard/Body/PathRow/BrowseBtn
@onready var _resolution_option: RocoEdgeDesktopDropdown = $Card/Root/Scroll/Form/OutputCard/Body/ResolutionRow/Control
@onready var _fps_option: RocoEdgeDesktopDropdown = $Card/Root/Scroll/Form/OutputCard/Body/FpsRow/Control
@onready var _bitrate_option: RocoEdgeDesktopDropdown = $Card/Root/Scroll/Form/OutputCard/Body/BitrateRow/Control
@onready var _threads_slider: HSlider = $Card/Root/Scroll/Form/OutputCard/Body/ThreadsRow/Slider
@onready var _threads_value: Label = $Card/Root/Scroll/Form/OutputCard/Body/ThreadsRow/Value
@onready var _estimate_label: Label = $Card/Root/Scroll/Form/OutputCard/Body/EstimateLabel
@onready var _include_inspector: Button = $Card/Root/Scroll/Form/ContentCard/Body/IncludeInspectorRow/Control
@onready var _include_bgm: Button = $Card/Root/Scroll/Form/ContentCard/Body/IncludeBgmRow/Control
@onready var _show_battle_marks: Button = $Card/Root/Scroll/Form/ContentCard/Body/BattleMarksRow/Control
@onready var _show_inspector_marks: Button = $Card/Root/Scroll/Form/ContentCard/Body/InspectorMarksRow/Control
@onready var _enable_click: Button = $Card/Root/Scroll/Form/ClickCard/Body/EnableClickRow/Control
@onready var _pet_mode: RocoEdgeDesktopDropdown = $Card/Root/Scroll/Form/ClickCard/Body/PetModeRow/Control
@onready var _pet_fixed_row: Control = $Card/Root/Scroll/Form/ClickCard/Body/PetFixedRow
@onready var _pet_fixed: HSlider = $Card/Root/Scroll/Form/ClickCard/Body/PetFixedRow/Slider
@onready var _pet_fixed_value: Label = $Card/Root/Scroll/Form/ClickCard/Body/PetFixedRow/Value
@onready var _pet_range_row: Control = $Card/Root/Scroll/Form/ClickCard/Body/PetRangeRow
@onready var _pet_min: HSlider = $Card/Root/Scroll/Form/ClickCard/Body/PetRangeRow/MinSlider
@onready var _pet_max: HSlider = $Card/Root/Scroll/Form/ClickCard/Body/PetRangeRow/MaxSlider
@onready var _pet_range_value: Label = $Card/Root/Scroll/Form/ClickCard/Body/PetRangeRow/Value
@onready var _skill_mode: RocoEdgeDesktopDropdown = $Card/Root/Scroll/Form/ClickCard/Body/SkillModeRow/Control
@onready var _skill_fixed_row: Control = $Card/Root/Scroll/Form/ClickCard/Body/SkillFixedRow
@onready var _skill_fixed: HSlider = $Card/Root/Scroll/Form/ClickCard/Body/SkillFixedRow/Slider
@onready var _skill_fixed_value: Label = $Card/Root/Scroll/Form/ClickCard/Body/SkillFixedRow/Value
@onready var _skill_range_row: Control = $Card/Root/Scroll/Form/ClickCard/Body/SkillRangeRow
@onready var _skill_min: HSlider = $Card/Root/Scroll/Form/ClickCard/Body/SkillRangeRow/MinSlider
@onready var _skill_max: HSlider = $Card/Root/Scroll/Form/ClickCard/Body/SkillRangeRow/MaxSlider
@onready var _skill_range_value: Label = $Card/Root/Scroll/Form/ClickCard/Body/SkillRangeRow/Value
@onready var _status_label: Label = $Card/Root/StatusLabel
@onready var _start_btn: Button = $Card/Root/Footer/StartBtn
@onready var _cancel_btn: Button = $Card/Root/Footer/CancelBtn
@onready var _close_btn: Button = $Card/Root/Header/CloseBtn
@onready var _progress_banner: PanelContainer = $ProgressBanner
@onready var _progress_banner_text: Label = $ProgressBanner/VBox/TopRow/Text
@onready var _progress_bar: ProgressBar = $ProgressBanner/VBox/Bar
@onready var _floating_pill: PanelContainer = $FloatingPill
@onready var _floating_pill_text: Label = $FloatingPill/Row/Text
@onready var _save_dialog: FileDialog = $SaveDialog

var _estimated_duration_sec := 60.0
var _exporting := false
var _collapsed := false
var _ffmpeg_ok := false


func _ready() -> void:
	_threads_slider.max_value = float(maxi(1, RocoEdgeReplayVideoExporter.max_threads()))
	_threads_slider.set_value_no_signal(float(RocoEdgeReplayVideoExporter.default_threads()))
	_browse_btn.pressed.connect(_on_browse)
	_save_dialog.file_selected.connect(_on_file_selected)
	_resolution_option.item_selected.connect(func(_idx: int) -> void: _refresh_estimate())
	_fps_option.item_selected.connect(func(_idx: int) -> void: _refresh_estimate())
	_bitrate_option.item_selected.connect(func(_idx: int) -> void: _refresh_estimate())
	_threads_slider.value_changed.connect(func(_v: float) -> void: _refresh_estimate())
	for toggle: Button in _all_toggles():
		toggle.toggled.connect(_on_toggle_changed.bind(toggle))
	_pet_mode.item_selected.connect(func(_idx: int) -> void: _refresh_timing_rows())
	_skill_mode.item_selected.connect(func(_idx: int) -> void: _refresh_timing_rows())
	for slider: HSlider in [_pet_fixed, _pet_min, _pet_max, _skill_fixed, _skill_min, _skill_max]:
		slider.value_changed.connect(func(_v: float) -> void: _refresh_timing_rows())
	_start_btn.pressed.connect(_on_start_pressed)
	_cancel_btn.pressed.connect(_on_cancel_pressed)
	_close_btn.pressed.connect(_on_cancel_pressed)
	($ProgressBanner/VBox/TopRow/CollapseBtn as Button).pressed.connect(_set_collapsed.bind(true))
	($ProgressBanner/VBox/TopRow/StopBtn as Button).pressed.connect(_on_cancel_pressed)
	($FloatingPill/Row/ExpandBtn as Button).pressed.connect(_set_collapsed.bind(false))
	($FloatingPill/Row/StopBtn as Button).pressed.connect(_on_cancel_pressed)
	visible = false


func _all_toggles() -> Array[Button]:
	return [_include_inspector, _include_bgm, _show_battle_marks, _show_inspector_marks, _enable_click]


func _paint_toggle(button: Button, enabled: bool) -> void:
	button.set_pressed_no_signal(enabled)
	button.text = "已开启" if enabled else "已关闭"


func _on_toggle_changed(enabled: bool, button: Button) -> void:
	button.text = "已开启" if enabled else "已关闭"
	if button == _include_inspector:
		_refresh_estimate()


func _selected_fps() -> int:
	return 60 if _fps_option.selected == 1 else 30


func open_for_replay(
	default_name: String,
	estimated_duration_sec: float,
	choices: RocoEdgeToolChoices
) -> void:
	_estimated_duration_sec = maxf(8.0, estimated_duration_sec)
	_exporting = false
	_collapsed = false
	var dark := choices != null and choices.dark_appearance()
	var active_theme := dark_theme if dark and dark_theme != null else light_theme
	if active_theme != null:
		theme = active_theme
	var desktop_dir := OS.get_system_dir(OS.SYSTEM_DIR_DESKTOP)
	if desktop_dir.is_empty():
		desktop_dir = OS.get_user_data_dir()
	var safe_name := default_name.strip_edges().replace("/", "_").replace("\\", "_")
	if safe_name.is_empty():
		safe_name = "rocoedge_replay"
	if _path_edit.text.strip_edges().is_empty():
		_path_edit.text = desktop_dir.path_join("%s.mp4" % safe_name)
	var hud := choices.battle_hud() if choices != null else RocoEdgeBattleHudPreferences.defaults()
	var timing := choices.replay_timing() if choices != null else RocoEdgeReplayTimingPreferences.defaults()
	_paint_toggle(_show_battle_marks, hud.show_battle_marks())
	_paint_toggle(_show_inspector_marks, hud.show_inspector_marks())
	_paint_toggle(_enable_click, choices.replay_skill_click() if choices != null else true)
	_paint_toggle(_include_inspector, _include_inspector.button_pressed)
	_paint_toggle(_include_bgm, _include_bgm.button_pressed)
	_pet_mode.select(timing.pet_switch_mode())
	_pet_fixed.set_value_no_signal(float(timing.pet_switch_fixed_ms()))
	_pet_min.set_value_no_signal(float(timing.pet_switch_min_ms()))
	_pet_max.set_value_no_signal(float(timing.pet_switch_max_ms()))
	_skill_mode.select(timing.post_skill_mode())
	_skill_fixed.set_value_no_signal(float(timing.post_skill_fixed_ms()))
	_skill_min.set_value_no_signal(float(timing.post_skill_min_ms()))
	_skill_max.set_value_no_signal(float(timing.post_skill_max_ms()))
	_refresh_timing_rows()
	_refresh_estimate()
	var supported := RocoEdgeReplayVideoExporter.is_desktop_supported()
	_ffmpeg_ok = supported and RocoEdgeReplayVideoExporter.is_ffmpeg_available()
	if not supported:
		_status_label.text = "当前移动端平台暂不支持视频导出，请在桌面端（Windows / macOS / Linux）使用。"
	elif not _ffmpeg_ok:
		_status_label.text = "未在系统 PATH 中检测到 ffmpeg，请先安装 ffmpeg 后重试。"
	else:
		_status_label.text = ""
	_start_btn.disabled = not _ffmpeg_ok
	_shade.visible = true
	_card.visible = true
	_progress_banner.visible = false
	_floating_pill.visible = false
	visible = true


func show_export_progress(ratio: float, detail_text: String) -> void:
	_exporting = true
	visible = true
	_shade.visible = false
	_card.visible = false
	_progress_banner.visible = not _collapsed
	_floating_pill.visible = _collapsed
	var pct := int(roundf(clampf(ratio, 0.0, 1.0) * 100.0))
	_progress_bar.value = float(pct)
	_progress_banner_text.text = detail_text
	_floating_pill_text.text = "导出 %d%%" % pct


func set_export_finished(_success: bool, message: String) -> void:
	_exporting = false
	_collapsed = false
	_progress_banner.visible = false
	_floating_pill.visible = false
	_shade.visible = true
	_card.visible = true
	_status_label.text = message
	_start_btn.disabled = not _ffmpeg_ok
	visible = true


func _set_collapsed(collapsed: bool) -> void:
	_collapsed = collapsed
	if _exporting:
		_progress_banner.visible = not _collapsed
		_floating_pill.visible = _collapsed


func _refresh_timing_rows() -> void:
	var pet_random := _pet_mode.selected > 0
	_pet_fixed_row.visible = not pet_random
	_pet_range_row.visible = pet_random
	var pet_min := int(roundf(_pet_min.value))
	var pet_max := maxi(pet_min, int(roundf(_pet_max.value)))
	_pet_fixed_value.text = "%d ms" % int(roundf(_pet_fixed.value))
	_pet_range_value.text = "%d~%d ms" % [pet_min, pet_max]
	var skill_random := _skill_mode.selected > 0
	_skill_fixed_row.visible = not skill_random
	_skill_range_row.visible = skill_random
	var skill_min := int(roundf(_skill_min.value))
	var skill_max := maxi(skill_min, int(roundf(_skill_max.value)))
	_skill_fixed_value.text = "%d ms" % int(roundf(_skill_fixed.value))
	_skill_range_value.text = "%d~%d ms" % [skill_min, skill_max]


func _refresh_estimate() -> void:
	var threads := int(roundf(_threads_slider.value))
	_threads_value.text = "%d 线程" % threads
	var est := RocoEdgeReplayVideoExporter.estimate_export(
		_estimated_duration_sec,
		maxi(0, _resolution_option.selected),
		_selected_fps(),
		maxi(0, _bitrate_option.selected),
		_include_inspector.button_pressed,
		threads,
	)
	_estimate_label.text = est.summary()


func _on_browse() -> void:
	var current := _path_edit.text.strip_edges()
	if not current.is_empty():
		_save_dialog.current_path = current
	_save_dialog.popup_centered()


func _on_file_selected(path: String) -> void:
	var final_path := path if path.to_lower().ends_with(".mp4") else path + ".mp4"
	_path_edit.text = final_path


func _on_start_pressed() -> void:
	if _exporting or not _ffmpeg_ok:
		return
	var path := _path_edit.text.strip_edges()
	if path.is_empty():
		_status_label.text = "请先指定输出文件路径。"
		return
	var pet_min := int(roundf(_pet_min.value))
	var pet_max := maxi(pet_min, int(roundf(_pet_max.value)))
	var skill_min := int(roundf(_skill_min.value))
	var skill_max := maxi(skill_min, int(roundf(_skill_max.value)))
	var timing := RocoEdgeReplayTimingPreferences.defaults().with_pet_switch(
		maxi(0, _pet_mode.selected),
		int(roundf(_pet_fixed.value)),
		pet_min,
		pet_max,
	).with_post_skill(
		maxi(0, _skill_mode.selected),
		int(roundf(_skill_fixed.value)),
		skill_min,
		skill_max,
	)
	var req := ExportRequest.new(
		path,
		maxi(0, _resolution_option.selected),
		_selected_fps(),
		maxi(0, _bitrate_option.selected),
		int(roundf(_threads_slider.value)),
		_include_inspector.button_pressed,
		_include_bgm.button_pressed,
		_show_battle_marks.button_pressed,
		_show_inspector_marks.button_pressed,
		_enable_click.button_pressed,
		timing,
	)
	export_requested.emit(req)


func _on_cancel_pressed() -> void:
	if _exporting:
		cancel_export_requested.emit()
	else:
		visible = false
