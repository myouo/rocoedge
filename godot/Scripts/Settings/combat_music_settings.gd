extends ScrollContainer
class_name RocoEdgeCombatMusicSettings

signal back_requested
signal feedback_changed(message: String)

@export var embedded := false
var _input_blocked := false
var _available := false
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _generation := 0
var _picker_generation := -1
var _picking := false
var _syncing_mute := false
var _signature := ""

@onready var _current: Label = $Content/Current
@onready var _status: Label = $Content/Status
@onready var _mute: CheckBox = $Content/Mute
@onready var _import: Button = $Content/Actions/Import
@onready var _reset: Button = $Content/Actions/Reset
@onready var _hint: Label = $Content/ImportHint
@onready var _picker: FileDialog = $AudioPicker


func _ready() -> void:
	$Content/Back.visible = not embedded
	$Content/Back.pressed.connect(func() -> void: back_requested.emit())
	_import.pressed.connect(_pick_audio)
	_reset.pressed.connect(_reset_music)
	_mute.toggled.connect(_mute_toggled)
	_picker.file_selected.connect(_file_selected)
	_picker.canceled.connect(_picker_cancelled)
	_import.disabled = _picker_unsupported()
	if _picker_unsupported():
		_hint.text = "当前平台未提供系统文件选择器，暂无法导入自定义音频。"


static func _picker_unsupported() -> bool:
	return OS.has_feature("web") or (
		(OS.has_feature("android") or OS.has_feature("ios"))
		and not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE)
	)


func bind(host: Variant) -> void:
	_generation += 1
	_binding.disconnect_all()
	_host = host
	_available = host != null and host.has_method("combat_music_preference")
	_signature = ""
	if _available:
		if host.has_signal("combat_music_preference_changed"):
			_binding.connect_to(host, &"combat_music_preference_changed", _changed)
		if host.has_signal("combat_music_preference_failed"):
			_binding.connect_to(host, &"combat_music_preference_failed", _on_host_failed)
		_apply(_snapshot())
	else:
		_current.text = "战斗音乐设置未获取"
		_syncing_mute = true
		_mute.set_pressed_no_signal(false)
		_syncing_mute = false
	set_input_blocked(_input_blocked)


func open() -> void:
	_generation += 1
	_signature = ""
	_picker.title = "选择战斗音乐音频"
	visible = true
	if _available and _host != null:
		_apply(_snapshot())
	if not embedded:
		$Content/Back.grab_focus()


func close() -> void:
	_generation += 1
	visible = false
	_picker.hide()
	_picking = false


func is_picking() -> bool:
	return _picking


func _pick_audio() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_pick_audio"):
		return
	if not _available or _input_blocked or _picking or _import.disabled:
		return
	_picker_generation = _generation
	_picking = true
	_set_status("请在系统选择器中选择音频文件（MP3 / OGG / WAV）。")
	_picker.popup_centered_clamped(Vector2i(760, 460), 0.9)


func _picker_cancelled() -> void:
	_picking = false
	if _picker_generation == _generation:
		_set_status("已取消选择")


func _file_selected(path: String) -> void:
	_picking = false
	if _picker_generation != _generation or _input_blocked or not _available or not is_visible_in_tree():
		return
	_signature = ""
	_set_status("正在导入战斗音乐…")
	if _host.import_combat_music(path):
		_set_status("已替换为：%s" % path.get_file())


func _reset_music() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_reset_music"):
		return
	if not _available or _input_blocked:
		return
	_signature = ""
	if _host.reset_combat_music():
		_set_status("已恢复官方战斗音乐")


func _mute_toggled(pressed: bool) -> void:
	if _syncing_mute:
		return
	if not RocoEdgeHostBinding.require_host(_host, self, "_mute_toggled"):
		return
	if not _available or _input_blocked:
		return
	_host.set_combat_music_muted(pressed)


func _snapshot() -> RocoEdgeCombatMusicPreference:
	return _host.combat_music_preference()


func _changed(preference: RocoEdgeCombatMusicPreference) -> void:
	_apply(preference)


func _apply(preference: RocoEdgeCombatMusicPreference) -> void:
	if preference == null:
		return
	_current.text = preference.description()
	_syncing_mute = true
	_mute.set_pressed_no_signal(preference.muted())
	_syncing_mute = false
	_reset.disabled = _input_blocked or not _available or preference.kind() != RocoEdgeCombatMusicPreference.CUSTOM
	var signature := preference.signature()
	if signature == _signature:
		return
	_signature = signature
	if preference.kind() == RocoEdgeCombatMusicPreference.FAILED:
		_failed(preference.description())


func _on_host_failed(error: RocoEdgeRuntimeError) -> void:
	_failed(error.message())


func _failed(message: String) -> void:
	_set_status(message)


func _set_status(message: String) -> void:
	_status.text = message
	_status.visible = not embedded and not message.is_empty()
	if not message.is_empty():
		feedback_changed.emit(message)


func _exit_tree() -> void:
	_generation += 1
	_binding.disconnect_all()


func set_input_blocked(blocked: bool) -> void:
	_input_blocked = blocked
	_import.disabled = blocked or not _available or _picker_unsupported()
	_mute.disabled = blocked or not _available
	var is_custom := _available and _host != null and _snapshot().kind() == RocoEdgeCombatMusicPreference.CUSTOM
	_reset.disabled = blocked or not _available or not is_custom
	if blocked:
		_generation += 1
		_picker.hide()
		_picking = false
