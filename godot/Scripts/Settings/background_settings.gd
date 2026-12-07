extends ScrollContainer
class_name RocoEdgeBackgroundSettings

signal back_requested
signal feedback_changed(message: String)

enum Target { BATTLE }
@export var embedded := false
var _input_blocked := false
var _available := false
var _target: Target = Target.BATTLE

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _generation := 0
var _picker_generation := -1
var _picking := false
var _opacity_dragging := false
var _brightness_dragging := false
var _signature := ""
var _default_texture: Texture2D
var _image_choice: RocoEdgeBackground
@onready var _image_apply: Button = $Content/Actions/Apply
@onready var _image_name: Label = $Content/ImageName
@onready var _preview: RocoEdgeOfficialRemoteImage = $Content/Preview
@onready var _current: Label = $Content/Current
@onready var _status: Label = $Content/Status
@onready var _picker: FileDialog = $ImagePicker
@onready var _source: Control = $Content/Source
@onready var _scene_id: SpinBox = $Content/MapRow/Id
@onready var _import: Button = $Content/Actions/Import
@onready var _opacity_slider: HSlider = $Content/OpacityRow/Slider
@onready var _opacity_value: Label = $Content/OpacityRow/Value
@onready var _brightness_slider: HSlider = $Content/BrightnessRow/Slider
@onready var _brightness_value: Label = $Content/BrightnessRow/Value

func _ready() -> void:
	_default_texture = _preview.texture
	$Content/Back.visible = not embedded
	$Content/Back.pressed.connect(func() -> void: back_requested.emit())
	_import.pressed.connect(_pick_image)
	_image_apply.pressed.connect(_apply_image)
	$Content/MapRow/Apply.pressed.connect(_apply_scene)
	$Content/Actions/Reset.pressed.connect(_reset)
	_opacity_slider.drag_started.connect(_opacity_drag_started)
	_opacity_slider.drag_ended.connect(_opacity_drag_ended)
	_opacity_slider.value_changed.connect(_opacity_changed)
	_brightness_slider.drag_started.connect(_brightness_drag_started)
	_brightness_slider.drag_ended.connect(_brightness_drag_ended)
	_brightness_slider.value_changed.connect(_brightness_changed)
	_picker.file_selected.connect(_file_selected)
	_picker.canceled.connect(_picker_cancelled)
	_preview.load_failed.connect(_preview_failed)
	_import.disabled = OS.has_feature("web") or ((OS.has_feature("android") or OS.has_feature("ios")) and not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE))
	if _import.disabled:
		$Content/ImportHint.text = "当前平台未提供系统文件选择器，可使用指定地图背景。"

func bind(host: Variant) -> void:
	_generation += 1
	_binding.disconnect_all()
	_host = host
	_image_choice = null
	_image_name.text = "未导入图片"
	_available = host != null and host.has_method("battle_background")
	_signature = ""
	_preview.bind(host)
	if host != null and host.has_method("battle_background"):
		_binding.connect_to(host, &"battle_background_changed", _battle_changed)
		_binding.connect_to(host, &"battle_background_failed", _battle_failed)
		_apply(_snapshot())
	if not _available: _current.text = "背景未获取"
	set_input_blocked(_input_blocked)

func open(target: Target = Target.BATTLE) -> void:
	_generation += 1
	_target = target
	_signature = ""
	_picker.title = "选择对战背景图片"
	visible = true
	if _host != null and _host.has_method("battle_background"): _apply(_snapshot())
	if not embedded: $Content/Back.grab_focus()

func close() -> void:
	_generation += 1
	visible = false
	if _source is RocoEdgeDesktopDropdown: (_source as RocoEdgeDesktopDropdown).close_menu()
	elif _source is OptionButton: (_source as OptionButton).get_popup().hide()
	_picker.hide()
	_picking = false
	if _opacity_dragging:
		_opacity_dragging = false
		if _available and _host != null:
			_host.set_battle_background_opacity(clampi(int(roundf(_opacity_slider.value)), 0, 100))
	if _brightness_dragging:
		_brightness_dragging = false
		if _available and _host != null:
			_host.set_battle_background_brightness(clampi(int(roundf(_brightness_slider.value)), 0, 100))
	if is_instance_valid(_scene_id):
		var input := _scene_id.get_line_edit()
		if is_instance_valid(input) and input.is_inside_tree(): input.release_focus()

func is_picking() -> bool:
	return _picking

func _pick_image() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_pick_image"): return
	if not _available or _input_blocked or _picking or _import.disabled: return
	# Native selection grants access to this one document (Android SAF / desktop
	# user selection). The backend copies it before the transient grant expires.
	_picker_generation = _generation
	_picking = true
	_set_status("请在系统选择器中选择图片并授权访问。")
	_picker.popup_centered_clamped(Vector2i(760, 460), 0.9)

func _picker_cancelled() -> void:
	_picking = false
	if _picker_generation == _generation: _set_status("已取消选择")

func _file_selected(path: String) -> void:
	_picking = false
	if _picker_generation != _generation or _input_blocked or not _available or not is_visible_in_tree(): return
	_set_status("正在导入图片…")
	var image: RocoEdgeBackground = _host.prepare_battle_background_image(path)
	if image != null:
		_image_choice = image
		_image_name.text = path.get_file()
		_set_status("图片已导入，点击应用")
		set_input_blocked(_input_blocked)

func _apply_image() -> void:
	if _input_blocked or not _available or _image_choice == null: return
	_signature = ""
	_host.apply_battle_background_image(_image_choice)

func _apply_scene() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_apply_scene"): return
	if _input_blocked or not _available: return
	_signature = ""
	_set_status("正在设置地图背景…")
	_scene_id.apply()
	_host.set_battle_background_source(int(_scene_id.value), (_source as RocoEdgeDesktopDropdown).selected if _source is RocoEdgeDesktopDropdown else (_source as OptionButton).selected)

func _reset() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_reset"): return
	if _input_blocked or not _available: return
	_host.reset_battle_background()

func _opacity_drag_started() -> void:
	if _input_blocked or not _available: return
	_opacity_dragging = true

func _opacity_changed(value: float) -> void:
	var percent := clampi(int(roundf(value)), 0, 100)
	_sync_opacity_visual(percent)
	if _input_blocked or not _available or _host == null: return
	if _opacity_dragging:
		if _host.has_method("preview_battle_background_opacity"):
			_host.preview_battle_background_opacity(percent)
	else:
		_host.set_battle_background_opacity(percent)

func _opacity_drag_ended(value_changed: bool) -> void:
	var was_dragging := _opacity_dragging
	_opacity_dragging = false
	if not was_dragging or _input_blocked or not _available or _host == null: return
	if value_changed:
		_host.set_battle_background_opacity(clampi(int(roundf(_opacity_slider.value)), 0, 100))

func _sync_opacity_visual(percent: int) -> void:
	_opacity_value.text = "%d%%" % percent
	_preview.modulate.a = clampf(float(percent) / 100.0, 0.0, 1.0)

func _brightness_drag_started() -> void:
	if _input_blocked or not _available: return
	_brightness_dragging = true

func _brightness_changed(value: float) -> void:
	var percent := clampi(int(roundf(value)), 0, 100)
	_sync_brightness_visual(percent)
	if _input_blocked or not _available or _host == null: return
	if _brightness_dragging:
		if _host.has_method("preview_battle_background_brightness"):
			_host.preview_battle_background_brightness(percent)
	else:
		_host.set_battle_background_brightness(percent)

func _brightness_drag_ended(value_changed: bool) -> void:
	var was_dragging := _brightness_dragging
	_brightness_dragging = false
	if not was_dragging or _input_blocked or not _available or _host == null: return
	if value_changed:
		_host.set_battle_background_brightness(clampi(int(roundf(_brightness_slider.value)), 0, 100))

func _sync_brightness_visual(percent: int) -> void:
	_brightness_value.text = "%d%%" % percent
	var level := clampf(float(percent) / 100.0, 0.0, 1.0)
	_preview.self_modulate = Color(level, level, level, 1.0)

func _snapshot() -> RocoEdgeBackground:
	return _host.battle_background()

func _battle_changed(background: RocoEdgeBackground) -> void:
	if _target == Target.BATTLE: _changed(background)

func _battle_failed(error: RocoEdgeRuntimeError) -> void:
	if _target == Target.BATTLE: _failed(error.message())

func _changed(background: RocoEdgeBackground) -> void:
	_apply(background)

func _apply(background: RocoEdgeBackground) -> void:
	_current.text = background.description()
	var opacity_percent := clampi(int(background.opacity_percent()), 0, 100)
	if not _opacity_dragging:
		_opacity_slider.set_value_no_signal(float(opacity_percent))
	_sync_opacity_visual(opacity_percent)
	var brightness_percent := clampi(int(background.brightness_percent()), 0, 100)
	if not _brightness_dragging:
		_brightness_slider.set_value_no_signal(float(brightness_percent))
	_sync_brightness_visual(brightness_percent)
	var signature := background.signature()
	if signature == _signature: return
	_signature = signature
	_set_status("")
	match background.kind():
		RocoEdgeBackground.DEFAULT:
			_preview.show_local(_default_texture)
		RocoEdgeBackground.IMAGE:
			if _image_choice == null:
				_image_choice = background
				_image_name.text = "已导入图片"
			_image_apply.disabled = _input_blocked or not _available
			_preview.load_imported_path(background.image_path())
		RocoEdgeBackground.SCENE:
			var scene := background.scene_selection()
			if scene != null:
				_scene_id.set_value_no_signal(scene.scene_id())
				if _source is RocoEdgeDesktopDropdown: (_source as RocoEdgeDesktopDropdown).select(scene.source())
				elif _source is OptionButton: (_source as OptionButton).select(scene.source())
			_preview.show_local(null)
			_preview.load_key(background.scene_key())
		RocoEdgeBackground.FAILED:
			_preview.show_local(_default_texture)
			_failed(background.description())

func _failed(message: String) -> void:
	_set_status(message)

func _set_status(message: String) -> void:
	_status.text = message
	_status.visible = not embedded and not message.is_empty()
	if not message.is_empty(): feedback_changed.emit(message)

func _preview_failed(message: String) -> void:
	_signature = ""
	_preview.show_local(_default_texture)
	_failed(message)

func _exit_tree() -> void:
	_generation += 1
	_binding.disconnect_all()


func set_input_blocked(blocked: bool) -> void:
	_input_blocked = blocked
	_import.disabled = blocked or not _available or OS.has_feature("web") or ((OS.has_feature("android") or OS.has_feature("ios")) and not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE))
	_image_apply.disabled = blocked or not _available or _image_choice == null
	$Content/Actions/Reset.disabled = blocked or not _available
	$Content/MapRow/Apply.disabled = blocked or not _available
	_scene_id.editable = not blocked and _available
	if _source is RocoEdgeDesktopDropdown: (_source as RocoEdgeDesktopDropdown).disabled = blocked or not _available
	elif _source is OptionButton: (_source as OptionButton).disabled = blocked or not _available
	_opacity_slider.editable = not blocked and _available
	_brightness_slider.editable = not blocked and _available
	if blocked:
		if _source is RocoEdgeDesktopDropdown: (_source as RocoEdgeDesktopDropdown).close_menu()
		elif _source is OptionButton: (_source as OptionButton).get_popup().hide()
		_generation += 1
		_picker.hide()
		_picking = false
		var restore_snapshot := _opacity_dragging or _brightness_dragging
		_opacity_dragging = false
		_brightness_dragging = false
		if restore_snapshot and _available and _host != null:
			var snapshot := _snapshot()
			if _host.has_method("preview_battle_background_opacity"): _host.preview_battle_background_opacity(int(snapshot.opacity_percent()))
			if _host.has_method("preview_battle_background_brightness"): _host.preview_battle_background_brightness(int(snapshot.brightness_percent()))
			_apply(snapshot)
