extends Control
class_name RocoEdgeOfficialRolePreview

# Same clothing layers and preview bounds as the main-screen account figure.
@export var mirror := false
var _layers: Array[RocoEdgeOfficialRemoteImage] = []
enum RoleExpression { CURRENT, VICTORY, DEFEAT }
var _expression := RoleExpression.CURRENT
var _detail: RocoEdgeRoleDetail
var _recorded: RocoEdgeRecordedRoleAppearance

func _ready() -> void:
	_ensure_layers()
	clear()


func _ensure_layers() -> void:
	if not _layers.is_empty():
		return
	for index in range(32):
		var layer := get_node_or_null("Layer%d" % index) as RocoEdgeOfficialRemoteImage
		if layer == null:
			continue
		layer.flip_h = mirror
		_layers.append(layer)


func bind(host: Variant) -> void:
	_ensure_layers()
	for layer: RocoEdgeOfficialRemoteImage in _layers: layer.bind(host)
	if host == null: clear()

func clear() -> void:
	_detail = null
	_recorded = null
	_expression = RoleExpression.CURRENT
	_clear_layers()

func _clear_layers() -> void:
	for layer in _layers:
		layer.show_local(null)
		layer.hide()
	$Status.hide()

func show_detail(detail: RocoEdgeRoleDetail) -> void:
	_recorded = null
	_detail = detail
	_render_detail()

func show_recorded(appearance: RocoEdgeRecordedRoleAppearance) -> void:
	_detail = null
	_recorded = appearance
	_render_detail()

func set_result_expression(defeated: bool) -> void:
	_expression = RoleExpression.DEFEAT if defeated else RoleExpression.VICTORY
	if _detail != null or _recorded != null: _render_detail()

func _render_detail() -> void:
	if _detail == null and _recorded == null:
		_clear_layers()
		return
	var keys: Array[RocoEdgeResourceKey]
	if _recorded != null:
		keys = _recorded.preview_layers() if _expression == RoleExpression.CURRENT else _recorded.preview_layers_for_result(_expression == RoleExpression.DEFEAT)
	else:
		keys = _detail.preview_layers() if _expression == RoleExpression.CURRENT else _detail.preview_layers_for_result(_expression == RoleExpression.DEFEAT)
	if keys.is_empty():
		_show_status("暂无角色形象")
		return
	if keys.size() > _layers.size():
		_show_status("角色形象图层超出场景容量")
		push_error("Scene-authored role preview capacity exceeded")
		return
	$Status.hide()
	for index in range(keys.size()):
		_layers[index].show()
		_layers[index].load_key(keys[index])
	for index in range(keys.size(), _layers.size()):
		_layers[index].show_local(null)
		_layers[index].hide()

func show_unavailable(message: String) -> void:
	_detail = null
	_recorded = null
	_show_status(message)

func _show_status(message: String) -> void:
	_clear_layers()
	$Status.text = message
	$Status.show()
