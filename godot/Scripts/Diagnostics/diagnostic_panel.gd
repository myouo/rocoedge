extends Control
class_name RocoEdgeDiagnosticPanel

enum Operation { IDLE, STATUS, COLLECTING, UPLOADING }
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _operation := Operation.IDLE
var _status: RocoEdgeDiagnosticStatus
var _report: RocoEdgeDiagnosticReport
var _report_id := ""
var _upload_after_collect := false
var _enhanced_remaining := 0
var _generation := -1
var _host_epoch := 0

@onready var _result: RichTextLabel = $Panel/Result
@onready var _description: TextEdit = $Panel/Description
@onready var _save: FileDialog = $SaveDialog
@onready var _open_folder: BaseButton = $Panel/OpenFolder

func _ready() -> void:
	$Panel/Export.pressed.connect(_collect.bind(false))
	$Panel/Upload.pressed.connect(_upload)
	$Panel/Enhanced.pressed.connect(_enhanced)
	$Panel/Copy.pressed.connect(_copy)
	$Panel/Cancel.pressed.connect(_cancel)
	_open_folder.visible = OS.get_name() == "Windows"
	_open_folder.pressed.connect(_open_current_path)
	$StatusTimer.timeout.connect(_tick)
	_save.file_selected.connect(_save_selected)
	_description.text_changed.connect(_description_changed)
	_refresh()

func bind(host: Variant) -> void:
	if _host == host: return
	close()
	_binding.disconnect_all()
	_host = host
	_status = null
	_report = null
	_report_id = ""
	if host != null and host.has_signal("diagnostic_status_ready"):
		_binding.connect_to(host, &"diagnostic_status_ready", _status_ready, CONNECT_DEFERRED)
		_binding.connect_to(host, &"diagnostic_report_ready", _report_ready, CONNECT_DEFERRED)
		_binding.connect_to(host, &"diagnostic_uploaded", _uploaded, CONNECT_DEFERRED)
		_binding.connect_to(host, &"diagnostic_failed", _failed, CONNECT_DEFERRED)
	_refresh()

func _exit_tree() -> void:
	close()
	_binding.disconnect_all()
	# Same reason as the recording panel: the guard in bind() compares against this field,
	# so a departing node that kept its host would swallow the coordinator's next bind --
	# which is the same host, and would arrive with nothing left to connect to.
	_host = null

func open() -> void:
	visible = true
	_host_epoch = int(_host.presentation_epoch()) if is_instance_valid(_host) and _host.has_method("presentation_epoch") else 0
	if _host != null and _host.has_method("diagnostic_status") and _host.diagnostic_status():
		_generation = _host.diagnostic_generation()
		_operation = Operation.STATUS
	$StatusTimer.start()
	_refresh()
	_description.grab_focus()

func close() -> void:
	_cancel()
	visible = false
	if is_node_ready():
		$StatusTimer.stop()
		_save.hide()
		if _description.is_inside_tree(): _description.release_focus()

func _collect(upload: bool) -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_collect"): return
	if _operation != Operation.IDLE: return
	_upload_after_collect = upload
	_report_id = ""
	if _host.diagnostic_export(_description.text):
		_generation = _host.diagnostic_generation()
		_operation = Operation.COLLECTING
		_result.text = "正在收集、脱敏和打包…"
	else:
		_result.text = "当前无法收集诊断信息，请稍后重试。"
	_refresh()

func _upload() -> void:
	if _report != null and _operation == Operation.IDLE:
		_begin_upload()
	else:
		_collect(true)

func _begin_upload() -> void:
	if _host != null and _report != null and _host.diagnostic_upload(_report.id()):
		_generation = _host.diagnostic_generation()
		_operation = Operation.UPLOADING
		_result.text = "正在上传并校验诊断包（%.2f MiB）…" % (_report.size() / 1048576.0)
	else:
		_result.text = "无法开始上传。本地诊断包已保留，可以重试。"
	_refresh()

func _report_ready(generation: int, report: RocoEdgeDiagnosticReport) -> void:
	if generation != _generation or not visible or _operation != Operation.COLLECTING: return
	_operation = Operation.IDLE
	_report = report
	_result.text = "已生成 %.2f MiB，%d 条记录。" % [report.size() / 1048576.0, report.record_count()]
	if _upload_after_collect:
		_begin_upload()
	else:
		_save.current_file = "diagnostic-%s.zip" % report.id()
		_save.popup_centered()
	_refresh()

func _save_selected(path: String) -> void:
	if _host != null and _report != null and _host.diagnostic_save(_report.id(), path):
		_result.text = "诊断包已保存：\n%s" % path

func _uploaded(generation: int, report_id: String) -> void:
	if generation != _generation or not visible or _operation != Operation.UPLOADING: return
	_operation = Operation.IDLE
	_report_id = report_id
	_result.text = "上传成功，请复制报告编号提供给维护人员：\n%s" % report_id
	_refresh()

func _failed(generation: int, error: RocoEdgeRuntimeError) -> void:
	if generation != _generation or not visible: return
	_operation = Operation.IDLE
	_result.text = error.message()
	_refresh()

func _status_ready(generation: int, status: RocoEdgeDiagnosticStatus) -> void:
	if generation != _generation or not visible or _operation != Operation.STATUS: return
	_operation = Operation.IDLE
	_status = status
	_enhanced_remaining = status.enhanced_remaining_seconds()
	if not status.storage_error().is_empty(): _result.text = "本地日志保存异常：%s" % status.storage_error()
	elif not status.upload_available(): _result.text = "上传服务暂未配置，可以导出本地诊断包。"
	_refresh()

func _enhanced() -> void:
	if _host != null and _operation == Operation.IDLE and _host.diagnostic_enhanced(_enhanced_remaining <= 0):
		_generation = _host.diagnostic_generation()
		_operation = Operation.STATUS
	_refresh()

func _tick() -> void:
	if is_instance_valid(_host) and _host.has_method("presentation_epoch") and int(_host.presentation_epoch()) != _host_epoch:
		_cancel()
		open()
		return
	_enhanced_remaining = maxi(0, _enhanced_remaining - 1)
	_refresh()

func _copy() -> void:
	if not _report_id.is_empty(): DisplayServer.clipboard_set(_report_id)

func _open_current_path() -> void:
	var target := OS.get_executable_path().get_base_dir()
	if target.is_empty():
		target = ProjectSettings.globalize_path("user://")
	if target.is_empty():
		_result.text = "无法解析程序当前路径。"
		return
	var err := OS.shell_open(target)
	if err == OK:
		_result.text = "已打开当前路径：\n%s" % target
	else:
		_result.text = "打开当前路径失败（错误码 %d）：\n%s" % [err, target]

func _cancel() -> void:
	if _host != null and _operation != Operation.IDLE and _host.has_method("diagnostic_cancel"):
		_host.diagnostic_cancel()
		if is_node_ready(): _result.text = "已取消。本地诊断包已保留。"
	_operation = Operation.IDLE
	_generation = -1
	_upload_after_collect = false
	if is_node_ready(): _refresh()

func _description_changed() -> void:
	if _description.text.length() > 2000: _description.text = _description.text.left(2000)
	# A changed description belongs to a fresh bundle, not a retry of an old one.
	_report = null
	_report_id = ""
	_refresh()

func _refresh() -> void:
	if not is_node_ready(): return
	var busy := _operation != Operation.IDLE
	var supported: bool = _host != null and _host.has_method("diagnostic_status")
	$Panel/Export.disabled = busy or not supported
	$Panel/Upload.disabled = busy or _status == null or not _status.upload_available()
	($Panel/Upload as RocoEdgeOfficialTextureButton).set_caption_text("上传诊断包" if _report != null else "生成并上传")
	$Panel/Enhanced.disabled = busy or not supported
	($Panel/Enhanced as RocoEdgeOfficialTextureButton).set_caption_text("停止详细诊断（%ds）" % _enhanced_remaining if _enhanced_remaining > 0 else "详细诊断（3分钟）")
	$Panel/Copy.disabled = busy or _report_id.is_empty()
	$Panel/Cancel.disabled = not busy
	$Panel/Copy.visible = not busy
	$Panel/Cancel.visible = busy
	_description.editable = not busy
