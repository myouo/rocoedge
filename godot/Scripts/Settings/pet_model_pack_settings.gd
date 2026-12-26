extends ScrollContainer
class_name RocoEdgePetModelPackSettings

## Local pet-model packs: enable, import, select, remove.
##
## Manifest validation, path safety, hashing and staged commits belong to the
## shared `PetModelPackService` behind the native host. This view only presents
## its typed status, starts bounded import jobs and observes their progress.

const TOGGLE_ON_TEXT := "已开启"
const TOGGLE_OFF_TEXT := "已关闭"

var _input_blocked := false
var _available := false
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _generation := 0
var _picker_generation := -1
var _syncing := false
var _importing := false
var _cancel_requested := false
var _selected_pack := ""
var _busy_prompt := ""
var _status_model: RocoEdgePetModelPackStatus = null

@onready var _current: Label = $Content/Current
@onready var _status: Label = $Content/Status
@onready var _enable: Button = $Content/EnableRow/Control
@onready var _list: ItemList = $Content/PackList
@onready var _list_hint: Label = $Content/ListHint
@onready var _import_folder: Button = $Content/Actions/ImportFolder
@onready var _import_zip: Button = $Content/Actions/ImportZip
@onready var _activate: Button = $Content/Actions/Activate
@onready var _remove: Button = $Content/Actions/Remove
@onready var _progress_row: HBoxContainer = $Content/ProgressRow
@onready var _progress: Label = $Content/ProgressRow/Label
@onready var _cancel: Button = $Content/ProgressRow/Cancel
@onready var _progress_timer: Timer = $ProgressTimer
@onready var _folder_picker: FileDialog = $FolderPicker
@onready var _zip_picker: FileDialog = $ZipPicker


func _ready() -> void:
	_enable.toggled.connect(_on_enable_toggled)
	_list.item_selected.connect(_on_pack_selected)
	_import_folder.pressed.connect(_pick_folder)
	_import_zip.pressed.connect(_pick_zip)
	_activate.pressed.connect(_activate_selected)
	_remove.pressed.connect(_remove_selected)
	_cancel.pressed.connect(_cancel_import)
	_folder_picker.dir_selected.connect(_folder_selected)
	_zip_picker.file_selected.connect(_zip_selected)
	_folder_picker.canceled.connect(_picker_cancelled)
	_zip_picker.canceled.connect(_picker_cancelled)
	_progress_timer.timeout.connect(_poll_progress)
	_progress_row.visible = false
	_apply_available()


func bind(host: Variant) -> void:
	_generation += 1
	_binding.disconnect_all()
	_host = host
	_available = host != null and host.has_method("pet_model_pack_status")
	if _available and host.has_signal("pet_model_pack_changed"):
		_binding.connect_to(host, &"pet_model_pack_changed", _on_pack_changed)
	if _available and host.has_signal("pet_model_pack_failed"):
		_binding.connect_to(host, &"pet_model_pack_failed", _on_pack_failed)
	if _available and host.has_signal("pet_model_pack_import_finished"):
		_binding.connect_to(host, &"pet_model_pack_import_finished", _on_import_finished)
	_importing = false
	_progress_row.visible = false
	_progress_timer.stop()
	_apply_available()
	_refresh()


func open() -> void:
	visible = true
	if _importing and _progress_timer.is_stopped():
		_progress_timer.start()
	_apply_available()
	_refresh()


func close() -> void:
	_generation += 1
	_picker_generation = -1
	_folder_picker.hide()
	_zip_picker.hide()
	_progress_timer.stop()
	visible = false


func set_input_blocked(blocked: bool) -> void:
	_input_blocked = blocked
	if blocked:
		_folder_picker.hide()
		_zip_picker.hide()
	_apply_enabled_state()


func is_importing() -> bool:
	return _importing


func enable_toggle() -> Button:
	return _enable


func pack_list() -> ItemList:
	return _list


func status_label() -> Label:
	return _status


func _apply_available() -> void:
	_enable.disabled = _input_blocked or not _available
	_list_hint.text = "" if _available else "宠物模型包服务尚未就绪。"
	_list_hint.visible = _list_hint.text != ""
	_apply_enabled_state()


func _refresh() -> void:
	if not is_node_ready():
		return
	var status: RocoEdgePetModelPackStatus = null
	if _available and _host != null:
		status = _host.pet_model_pack_status()
	_apply_status(status)


func _apply_status(status: RocoEdgePetModelPackStatus) -> void:
	if not is_node_ready():
		return
	_status_model = status
	_syncing = true
	_set_switch(_enable, status != null and status.enabled())
	_syncing = false
	_rebuild_list(status)
	var parts: PackedStringArray = []
	if status != null:
		if status.active_pack() != null:
			parts.append("当前：%s" % status.active_pack().pack_id())
		elif status.enabled():
			parts.append("当前：未选择模型包")
		if status.active_error() != null:
			parts.append("上次选择的模型包不可用：%s" % status.active_error().message())
		for rejected: RocoEdgePetModelPackRejected in status.rejected():
			parts.append("%s：%s" % [rejected.root(), rejected.message()])
	_current.text = "；".join(parts) if not parts.is_empty() else "当前：官方模型"
	if _busy_prompt.is_empty():
		_status.visible = false
	_apply_enabled_state()


func _rebuild_list(status: RocoEdgePetModelPackStatus) -> void:
	_list.clear()
	var active_id := ""
	if status != null and status.active_pack() != null:
		active_id = status.active_pack().pack_id()
	if status != null:
		for pack: RocoEdgePetModelPackSummary in status.packs():
			var kind := "内置导入" if pack.managed() else "外部目录"
			var suffix := "（当前）" if pack.pack_id() == active_id else ""
			_list.add_item("%s · %d 个模型 · %s%s" % [pack.pack_id(), pack.entry_count(), kind, suffix])
			_list.set_item_metadata(_list.item_count - 1, pack.pack_id())
			_list.set_item_tooltip(_list.item_count - 1, pack.root())
	var selected := -1
	for index: int in range(_list.item_count):
		if str(_list.get_item_metadata(index)) == _selected_pack:
			selected = index
			break
	if selected < 0 and _list.item_count > 0:
		for index: int in range(_list.item_count):
			if str(_list.get_item_metadata(index)) == active_id:
				selected = index
				break
	if selected < 0 and _list.item_count > 0:
		selected = 0
	if selected >= 0:
		_list.select(selected)
		_selected_pack = str(_list.get_item_metadata(selected))
	else:
		_selected_pack = ""
	_list_hint.text = "尚未安装本地模型包。导入后可在战斗中优先使用真实模型。" if _list.item_count == 0 else ""
	_list_hint.visible = _list_hint.text != ""


func _apply_enabled_state() -> void:
	if not is_node_ready():
		return
	var ready := _available and not _input_blocked
	var importing := _importing
	_enable.disabled = not ready or importing
	_import_folder.disabled = not ready or importing
	_import_zip.disabled = not ready or importing
	var active_id := ""
	if _status_model != null and _status_model.active_pack() != null:
		active_id = _status_model.active_pack().pack_id()
	_activate.disabled = not ready or importing or _selected_pack.is_empty() or _selected_pack == active_id
	_remove.disabled = not ready or importing or _selected_pack.is_empty()
	_cancel.disabled = not importing
	for button: Button in [_import_folder, _import_zip, _activate, _remove, _cancel]:
		button.modulate = Color(1, 1, 1, 0.48 if button.disabled else 1.0)


func _on_enable_toggled(enabled: bool) -> void:
	_paint_switch(_enable, enabled)
	if _syncing or _input_blocked or not _available or _host == null:
		return
	var outcome: int = int(_host.set_pet_model_packs_enabled(enabled))
	if outcome != RocoEdgeRuntimeHost.PET_MODEL_PACK_OUTCOME_ACCEPTED:
		_refresh()


func _on_pack_selected(index: int) -> void:
	_selected_pack = str(_list.get_item_metadata(index))
	_apply_enabled_state()


func is_picking() -> bool:
	return is_node_ready() and (_folder_picker.visible or _zip_picker.visible)


func _native_file_dialog_available() -> bool:
	if not (OS.has_feature("android") or OS.has_feature("ios")):
		return true
	return DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE)


func _pick_folder() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_pick_folder"):
		return
	if not _available or _input_blocked or _importing:
		return
	if not _native_file_dialog_available():
		_set_prompt("当前设备暂不支持系统文件夹选择器。")
		return
	_picker_generation = _generation
	_set_prompt("请在系统选择器中选择模型包文件夹并授权访问。")
	_folder_picker.popup_centered_clamped(Vector2i(760, 460), 0.9)


func _pick_zip() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_pick_zip"):
		return
	if not _available or _input_blocked or _importing:
		return
	if not _native_file_dialog_available():
		_set_prompt("当前设备暂不支持系统文件选择器。")
		return
	_picker_generation = _generation
	_set_prompt("请在系统选择器中选择模型包 ZIP。")
	_zip_picker.popup_centered_clamped(Vector2i(760, 460), 0.9)


func _picker_cancelled() -> void:
	if not _busy_prompt.is_empty():
		_busy_prompt = ""
		_status.visible = false


func _folder_selected(path: String) -> void:
	_begin_import(path, RocoEdgeRuntimeHost.PET_MODEL_PACK_IMPORT_FOLDER)


func _zip_selected(path: String) -> void:
	_begin_import(path, RocoEdgeRuntimeHost.PET_MODEL_PACK_IMPORT_ZIP)


func _begin_import(path: String, kind: int) -> void:
	if _picker_generation != _generation or _input_blocked or not _available or _host == null:
		return
	if path.is_empty() or not path.is_absolute_path():
		_set_prompt("请选择绝对路径的模型包。")
		return
	var outcome: int = int(_host.import_pet_model_pack(path, kind))
	if outcome != RocoEdgeRuntimeHost.PET_MODEL_PACK_OUTCOME_ACCEPTED:
		# Busy/failed is reported through the host's typed failure signal.
		_set_prompt("无法开始导入：请结束战斗或等待当前任务完成。")
		return
	_importing = true
	_cancel_requested = false
	_busy_prompt = ""
	_progress.text = "正在准备导入模型包…"
	_progress_row.visible = true
	_progress_timer.start()
	_apply_enabled_state()


func _poll_progress() -> void:
	if not _importing:
		_progress_timer.stop()
		return
	if _host == null or not _host.has_method("pet_model_pack_import_progress"):
		return
	var progress: RocoEdgePetModelPackProgress = _host.pet_model_pack_import_progress()
	if progress == null:
		return
	var label := progress_stage_label(int(progress.stage()))
	if progress.total() > 0:
		_progress.text = "%s（%d/%d）" % [label, progress.completed(), progress.total()]
	else:
		_progress.text = label


func progress_stage_label(stage: int) -> String:
	match stage:
		RocoEdgePetModelPackProgress.STAGE_EXTRACTING:
			return "正在解压模型包"
		RocoEdgePetModelPackProgress.STAGE_VERIFYING_MANIFEST:
			return "正在校验模型包清单"
		RocoEdgePetModelPackProgress.STAGE_VERIFYING_FILES:
			return "正在校验模型文件"
		RocoEdgePetModelPackProgress.STAGE_COMMITTING:
			return "正在安装模型包"
	push_warning("未知的宠物模型包导入阶段：%d" % stage)
	return "未知导入阶段（%d）" % stage


func _cancel_import() -> void:
	if _host != null and _available and _host.has_method("cancel_pet_model_pack_import"):
		_cancel_requested = true
		_host.cancel_pet_model_pack_import()


func _activate_selected() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_activate_selected"):
		return
	if not _available or _input_blocked or _importing or _selected_pack.is_empty() or _host == null:
		return
	var outcome: int = int(_host.set_active_pet_model_pack(_selected_pack))
	if outcome == RocoEdgeRuntimeHost.PET_MODEL_PACK_OUTCOME_ACCEPTED:
		_set_prompt("已切换到模型包 %s。" % _selected_pack)
	else:
		_refresh()


func _remove_selected() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_remove_selected"):
		return
	if not _available or _input_blocked or _importing or _selected_pack.is_empty() or _host == null:
		return
	var outcome: int = int(_host.remove_pet_model_pack(_selected_pack))
	if outcome == RocoEdgeRuntimeHost.PET_MODEL_PACK_OUTCOME_ACCEPTED:
		_selected_pack = ""
		_set_prompt("已移除模型包。")
	else:
		_refresh()


func _on_pack_changed(status: RocoEdgePetModelPackStatus) -> void:
	_apply_status(status)
	_apply_enabled_state()


func _on_pack_failed(error: RocoEdgeRuntimeError) -> void:
	var still_importing: bool = _importing and _host != null \
		and _host.has_method("pet_model_pack_import_progress") \
		and _host.pet_model_pack_import_progress() != null
	if not still_importing:
		_importing = false
		_cancel_requested = false
		_progress_timer.stop()
		_progress_row.visible = false
	_set_prompt(error.message())
	_refresh()


func _on_import_finished(success: bool) -> void:
	_importing = false
	_progress_timer.stop()
	_progress_row.visible = false
	var was_cancelled := _cancel_requested
	_cancel_requested = false
	if success:
		_set_prompt("模型包导入完成，已设为当前模型包。")
	elif was_cancelled:
		_busy_prompt = ""
		_status.visible = false
	_refresh()


func _set_prompt(message: String) -> void:
	_busy_prompt = message
	_status.text = message
	_status.visible = not message.is_empty()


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


func _exit_tree() -> void:
	_binding.disconnect_all()
