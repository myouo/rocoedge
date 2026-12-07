extends RocoEdgeOfficialRemoteImage
class_name RocoEdgeBackgroundSurface

signal background_state_changed(has_custom_surface: bool, opacity: float, mask_opacity: float)

const DEFAULT_MASK_OPACITY := 200.0 / 255.0

enum Surface { BATTLE }
@export var surface: Surface = Surface.BATTLE
var _preferences_binding := RocoEdgeHostBinding.new()
var _preference_signature := ""
var _custom_loaded := false
## A persisted custom preference hides the default backdrop immediately, before
## its texture finishes loading; `_custom_loaded` still means "ready to show".
var _custom_wanted := false
var _opacity := 1.0
var _mask_opacity := DEFAULT_MASK_OPACITY

func _ready() -> void:
	super._ready()
	load_finished.connect(_on_load_finished)
	load_failed.connect(_on_load_failed)

func _on_load_finished() -> void:
	visible = true
	_custom_loaded = texture != null
	if not _custom_loaded:
		_custom_wanted = false
	background_state_changed.emit(has_custom_surface(), _opacity, _mask_opacity)

func _on_load_failed(_message: String) -> void:
	visible = false
	_custom_loaded = false
	_custom_wanted = false
	_preference_signature = ""
	background_state_changed.emit(false, _opacity, _mask_opacity)

func has_custom_surface() -> bool:
	return _custom_loaded and visible and texture != null

## A custom preference exists even while its texture is still loading or after
## a failed attempt; the stage uses this to stop painting the default backdrop.
func wants_custom_surface() -> bool:
	return _custom_wanted

func background_opacity() -> float:
	return _opacity

func background_mask_opacity() -> float:
	return _mask_opacity

func bind(runtime_host: Variant) -> void:
	_preferences_binding.disconnect_all()
	_preference_signature = ""
	_custom_loaded = false
	_custom_wanted = false
	super.bind(runtime_host)
	if runtime_host == null:
		_opacity = 1.0
		_mask_opacity = DEFAULT_MASK_OPACITY
		modulate.a = 1.0
		background_state_changed.emit(false, 1.0, DEFAULT_MASK_OPACITY)
		return
	match surface:
		Surface.BATTLE:
			if runtime_host.has_signal("battle_background_changed"):
				_preferences_binding.connect_to(runtime_host, &"battle_background_changed", _changed)
				_apply_preference(runtime_host.battle_background())

func _changed(background: RocoEdgeBackground) -> void:
	_apply_preference(background)

func _apply_preference(background: RocoEdgeBackground) -> void:
	_opacity = clampf(float(background.opacity()), 0.0, 1.0)
	_mask_opacity = clampf(float(background.mask_opacity()), 0.0, 1.0)
	modulate.a = _opacity
	var signature := background.signature()
	if signature == _preference_signature:
		background_state_changed.emit(has_custom_surface(), _opacity, _mask_opacity)
		return
	_preference_signature = signature
	_custom_loaded = false
	_custom_wanted = background.kind() == RocoEdgeBackground.IMAGE or background.kind() == RocoEdgeBackground.SCENE
	visible = true
	match background.kind():
		RocoEdgeBackground.IMAGE:
			load_imported_path(background.image_path())
		RocoEdgeBackground.SCENE:
			show_local(null)
			load_key(background.scene_key())
		_:
			show_local(null)
	background_state_changed.emit(has_custom_surface(), _opacity, _mask_opacity)

func _exit_tree() -> void:
	_preferences_binding.disconnect_all()
	super._exit_tree()
