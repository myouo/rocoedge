extends RocoEdgeRecordingPanelPort
class_name RocoEdgeRecordingPanel

const PAGE_SIZE := 5
# Retain the native enum values; removing visible tabs must not renumber Other.
const FILTER_VALUES: Array[int] = [0, 1, 2, 3, 4, 8]
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _stage_binding := RocoEdgeHostBinding.new()
## The workspace owns the main layout's presentation transform; the replay
## dialog follows its size instead of fitting the whole window.
var _layout_binding := RocoEdgeHostBinding.new()
var _stage_view: RocoEdgeCombatStagePort
## Device-local library mode. It lists every account on this machine and plays
## without an authenticated session; the account library keeps its old path.
var _local := false
var _local_account := -1
var _local_accounts: Array[RocoEdgeLocalReplayAccount] = []
var _local_source := RocoEdgeLocalReplayDataSource.LIVE
var _local_snapshot_seconds := 0
var _page := 0
var _total := 0
var _filter := 0
var _entries: Array[RocoEdgeRecording] = []
var _selected_recording := -1
var _enabled := true
var _pending := false
var _preference_pending := false
var _waiting_for_close := false
var _direct_open := false
var _direct_local_import_open := false
## A stage session is expected or playing. It gates late frame replies so a
## retired replay cannot re-open the reader after the library is shown again.
var _reader_active := false
var _token := 0
var _index := 0
var _owner_epoch := -1
var _replay_client: RocoEdgeReplayClient
var _failed_movie := false
var _count := 0
var _playing := false
var _view_generation := 0
var _picker_generation := -1
var _picker_epoch := -1
var _upload_pending := false
var _export_id := ""
## Owning account of `_export_id`; -1 outside a selection.
var _export_owner := -1
var _status_detail := ""
var _export_error_detail := ""
var _export_document: RocoEdgeRecordingExport
var _export_format := RecordingExportFormat.ROE
var _feedback_id := ""
var _controls_requested := true
var _result_open := false
var _scrubbing := false
var _scrub_token := 0
var _scrub_resume := false
enum EntryPointer { NONE, MOUSE, TOUCH }
enum RecordingExportFormat { ROE, JSON_GZIP, MCD }
var _entry_pointer := EntryPointer.NONE
var _entry_touch := -1
var _entry_start := Vector2.ZERO
var _entry_origin := Vector2.ZERO
var _entry_dragged := false
var _entry_moved := false
var _entry_ratio := Vector2.ZERO
var _entry_clear_queued := false
var _entry_expanded := false

class ReplayIntent extends RefCounted:
	var id: String
	var epoch: int
	var generation: int
	func _init(recording_id: String, owner_epoch: int, view_generation: int) -> void:
		id = recording_id
		epoch = owner_epoch
		generation = view_generation

var _replay_intent: ReplayIntent

@onready var _library: Control = $Window/Library
@onready var _reader: Control = $Reader
@onready var _video_export_dialog: RocoEdgeReplayVideoExportDialog = $VideoExportDialog
@onready var _video_capture_timer: Timer = $VideoCaptureTimer
var _video_exporter: RocoEdgeReplayVideoExporter = null
var _video_export_active := false
var _video_export_pending_request: RocoEdgeReplayVideoExportDialog.ExportRequest = null
var _video_export_started_msec := 0
var _active_recording_id := ""
var _active_recording_owner := -1
var _active_recording_local := false
var _status: Label:
	get: return $Reader/Toolbar/StatusPanel/Status if _reader.visible else $Window/Status

func _ready() -> void:
	$Window/Close.pressed.connect(close)
	$Window/Library/Enabled.pressed.connect(_toggle_recording)
	$Window/Library/Refresh.pressed.connect(_load)
	$Window/Library/Import.pressed.connect(_choose_import)
	$ImportDialog.file_selected.connect(_import)
	$ExportDialog.file_selected.connect(_export_selected)
	$ExportDialog.canceled.connect(_export_picker_cancelled)
	$ExportOptions/Panel/Close.pressed.connect(_cancel_export)
	$ExportOptions/Panel/Cancel.pressed.connect(_cancel_export)
	$ExportOptions/Panel/Confirm.pressed.connect(_start_export)
	for index in range(3):
		get_node("ExportOptions/Panel/Format%d" % index).pressed.connect(_export_format_selected.bind(index))
	$UploadResult/Panel/Close.pressed.connect($UploadResult.hide)
	$UploadResult/Panel/Copy.pressed.connect(_copy_feedback)
	$Window/Library/Export.pressed.connect(func() -> void: _choose_export(_selected_recording))
	$Window/Library/Upload.pressed.connect(func() -> void: _upload_recording(_selected_recording))
	$Window/Library/Previous.pressed.connect(func() -> void: _page = maxi(0, _page - 1); _load())
	$Window/Library/Next.pressed.connect(func() -> void: _page += 1; _load())
	for index in range(FILTER_VALUES.size()):
		get_node("Window/Library/Filter%d" % index).pressed.connect(_select_filter.bind(index))
	for index in range(PAGE_SIZE):
		get_node("Window/Library/Row%d/Replay" % index).pressed.connect(_open_recording.bind(index))
		get_node("Window/Library/Row%d/Select" % index).pressed.connect(_select_recording.bind(index))
	($Window/Library/LocalAccount as OptionButton).item_selected.connect(_select_local_account)
	$Reader/Toolbar/Close.pressed.connect(_leave_replay)
	$Reader/Toolbar/Previous.pressed.connect(func() -> void: _seek(_index - 1))
	$Reader/Toolbar/Next.pressed.connect(func() -> void: _seek(_index + 1))
	$Reader/Toolbar/PreviousRound.pressed.connect(_seek_round.bind(false))
	$Reader/Toolbar/NextRound.pressed.connect(_seek_round.bind(true))
	$Reader/Toolbar/Mirror.toggled.connect(_toggle_mirror)
	$Reader/Toolbar/ExportVideo.pressed.connect(_open_video_export_dialog)
	$Reader/Toolbar/Hide.pressed.connect(_set_controls_visible.bind(false))
	_video_export_dialog.export_requested.connect(_start_video_export)
	_video_export_dialog.cancel_export_requested.connect(_cancel_video_export)
	_video_capture_timer.timeout.connect(_on_video_capture_tick)
	$Reader/ShowControls.pressed.connect(_expand_from_entry)
	$Reader/ShowControls.gui_input.connect(_entry_input)
	$Reader/Toolbar.gui_input.connect(_entry_input.bind(true))
	$Reader/Toolbar/Play.pressed.connect(_toggle_play)
	$Reader/Toolbar/Position.drag_started.connect(_begin_scrub)
	$Reader/Toolbar/Position.drag_ended.connect(_end_scrub)
	$Reader/Toolbar/Position.value_changed.connect(_position_changed)
	_layout_binding.connect_to(get_viewport(), &"size_changed", _fit_canvas)
	var parent := get_parent_control()
	if parent != null:
		_layout_binding.connect_to(parent, &"resized", _fit_canvas)
	_fit_canvas()
	_refresh_controls()
	RocoEdgeTextSampling.enable_window_popups(self)

func bind(host: Variant, replay_client: RocoEdgeReplayClient) -> void:
	if _host == host and _replay_client == replay_client: return
	close()
	_binding.disconnect_all()
	_host = host
	_replay_client = replay_client
	RocoEdgeRecordingRowLineup.bind_rows($Window/Library, _host)
	_binding.connect_to(_replay_client, &"movie_completed", _on_movie_completed)
	_binding.connect_to(_replay_client, &"movie_failed", _on_movie_failed)
	_binding.connect_to(_replay_client, &"movie_recovered", _on_movie_recovered)
	_binding.connect_to(_replay_client, &"frame_ready", _on_frame)
	_binding.connect_to(_replay_client, &"upload_result_available", _on_upload_result)
	if _host != null:
		_binding.connect_to(_host, &"recording_page_ready", _on_page)
		_binding.connect_to(_host, &"local_replay_library_ready", _on_local_library)
		_binding.connect_to(_host, &"recording_imported", _on_imported)
		_binding.connect_to(_host, &"recording_exported", _on_exported)
		_binding.connect_to(_host, &"recording_stage_cleared", _on_stage_cleared)
		_binding.connect_to(_host, &"recording_closed", _on_closed)
		_binding.connect_to(_host, &"recording_failed", _on_host_failure)
		_binding.connect_to(_host, &"account_state_changed", _account_changed)
		if _host.has_signal("system_state_changed"):
			_binding.connect_to(_host, &"system_state_changed", _refresh_controls)

func bind_stage_view(stage: RocoEdgeCombatStagePort) -> void:
	_stage_binding.disconnect_all()
	_stage_view = stage
	if stage != null:
		_stage_binding.connect_to(stage, &"view_layout_changed", _fit_canvas)
		_stage_binding.connect_to(stage, &"result_dismissed", _on_replay_result_dismissed)
		_stage_binding.connect_to(stage, &"replay_seek_requested", _seek)
	if is_node_ready(): _fit_canvas()

func open(direct := false) -> void:
	if visible: return
	_local = false
	_local_account = -1
	_direct_open = direct
	_reader_active = direct
	_view_generation += 1
	visible = true
	_library.visible = not direct
	_reader.visible = direct
	_set_controls_visible(true)
	$Window.visible = not direct
	$Shade.visible = not direct
	_owner_epoch = _host.presentation_epoch() if _host != null else -1
	_upload_pending = _host.recording_upload_busy() if _host != null and _host.has_method("recording_upload_busy") else false
	_pending = false
	_page = 0
	_entries.clear()
	# A fresh panel session starts the reader at the battle's first cue.
	_index = 0
	_count = 0
	_token = 0
	$Window/Account.text = "UIN  %s" % _host.account_uin() if _host != null and _host.has_method("account_uin") else ""
	if not direct: $Window/Close.grab_focus()
	_waiting_for_close = _host != null and _host.recording_busy()
	# Read the account's current viewer choices before admitting replay entry.
	# Offline hosts can still use the record's options or standard defaults.
	if _host != null and _host.has_method("system_query_settings") and _host.account_session_online() and not _host.system_busy():
		_host.system_query_settings()
	if not _waiting_for_close and not direct: _load()
	if direct:
		_status.text = "正在打开回放…"
	else:
		_show_upload_result()
	_refresh_controls()

## Device-wide library mode: every account partition in local storage, played
## without an authenticated session. The account library keeps its old entry.
func open_local() -> void:
	if visible: return
	if not RocoEdgeHostBinding.require_host(_host, self, "open_local"): return
	_local = true
	_local_account = -1
	_local_accounts.clear()
	_local_source = RocoEdgeLocalReplayDataSource.LIVE
	_local_snapshot_seconds = 0
	_direct_open = false
	_reader_active = false
	_view_generation += 1
	visible = true
	_library.visible = true
	_reader.visible = false
	_set_controls_visible(true)
	$Window.visible = true
	$Shade.visible = true
	_owner_epoch = -1
	_upload_pending = false
	_pending = false
	_page = 0
	_entries.clear()
	_index = 0
	_count = 0
	_token = 0
	$Window/Account.text = "本机录像 · 无需登录"
	$Window/Close.grab_focus()
	_waiting_for_close = _host.recording_busy()
	if _waiting_for_close:
		_pending = true
		_status.text = "正在关闭上一场回放…"
		_refresh_controls()
	else:
		_load_local()

func is_open() -> bool:
	return visible and ($Window.visible or $ExportOptions.visible or $UploadResult.visible)


## Any visible panel surface keeps the view engaged. A direct replay shows only
## the reader (`is_open()` is false), but the pending stage open still owns it;
## reclaiming the panel there would close the replay it just requested.
func is_engaged() -> bool:
	return visible

func back() -> bool:
	if not visible: return false
	if $UploadResult.visible:
		$UploadResult.hide()
	elif $ExportOptions.visible:
		_cancel_export()
	elif _stage_view != null and _stage_view.replay_result_visible():
		return false
	elif _reader.visible:
		_leave_replay()
	else:
		close()
	return true

## Leaving a replay returns to the page it was entered from. A replay started
## from a library row (account or device-local) reopens that same library page;
## a direct ladder/series entry never showed a library, so it closes the panel.
func _leave_replay() -> void:
	if not visible: return
	if _direct_open:
		close()
		return
	_restore_library()

func _show_library() -> void:
	_cancel_scrub()
	_cancel_entry_pointer()
	_replay_intent = null
	_reader_active = false
	_playing = false
	_failed_movie = false
	_result_open = false
	_token = 0
	_index = 0
	_count = 0
	_pending = false
	_waiting_for_close = false
	$Reader.hide()
	$Window.show()
	$Shade.show()
	_library.show()
	_set_controls_visible(true)

func _on_stage_cleared() -> void:
	# Session retirement cancels the old generation; this signal admits no work.
	if not visible or not _local or not (_pending or _reader_active): return
	_show_library()
	_view_generation += 1
	_picker_generation = -1
	$ImportDialog.hide()
	_cancel_export()
	_status.text = "会话已切换，请刷新本机录像列表。"
	_status_detail = _status.text
	_refresh_controls()

func _restore_library() -> void:
	_show_library()
	# Retire the replay before reading the library again: the host owns the
	# stage until its close settles, and a request made while it is busy is
	# refused. The page, filter and local-account choice stay as the user left
	# them, so a close reply reloads that exact page.
	if _host != null:
		_host.recording_close()
		_waiting_for_close = _host.recording_busy()
	else:
		_waiting_for_close = false
	if _waiting_for_close:
		_pending = true
	elif _host != null:
		_load()
	_show_upload_result()
	_refresh_controls()

func close() -> void:
	if not is_node_ready(): return
	if _video_export_active:
		_video_export_active = false
		_video_capture_timer.stop()
		if _video_exporter != null:
			_video_exporter.cancel()
	_video_export_pending_request = null
	_video_export_dialog.hide()
	_cancel_scrub()
	_cancel_entry_pointer()
	_replay_intent = null
	_view_generation += 1
	_picker_generation = -1
	_picker_epoch = -1
	_playing = false
	$ImportDialog.hide()
	$ExportDialog.hide()
	_export_id = ""
	_export_owner = -1
	_export_document = null
	$ExportOptions.hide()
	$UploadResult.hide()
	_feedback_id = ""
	_upload_pending = false
	_local = false  # close() emits recording_stage_cleared synchronously.
	_direct_local_import_open = false
	if _host != null and visible: _host.recording_close()
	visible = false
	_result_open = false
	_pending = false
	_preference_pending = false
	_waiting_for_close = false
	_direct_open = false
	_reader_active = false
	_token = 0
	_entries.clear()
	RocoEdgeRecordingRowLineup.clear_rows($Window/Library)
	_local_account = -1
	_local_accounts.clear()
	_local_source = RocoEdgeLocalReplayDataSource.LIVE
	_local_snapshot_seconds = 0
	$Window/Library/LocalAccount.visible = false
	$Window/Library/Upload.visible = true

func _account_changed() -> void:
	# A device-local replay and its library do not belong to the signed-in
	# account; logging out or switching accounts must not close them.
	if _local: return
	if visible and (_host == null or not _host.account_authenticated() or _host.presentation_epoch() != _owner_epoch): close()

func _load() -> void:
	if not visible: return
	if _local:
		_load_local()
		return
	if not RocoEdgeHostBinding.require_host(_host, self, "_load"): return
	if _host.has_method("system_error") and not _host.system_error().is_empty() and _host.account_session_online() and not _host.system_busy():
		_host.system_query_settings()
	if _host.recording_list(_page, _filter):
		_pending = true
		_status.text = "正在读取录制库…"
	else: _status.text = "读取请求未能提交，请点击刷新重试。"
	_refresh_controls()

func _select_filter(index: int) -> void:
	_filter = FILTER_VALUES[index]
	_page = 0
	_load()

func _toggle_recording() -> void:
	if _host != null and _host.recording_set_enabled(not _enabled):
		_pending = true
		_preference_pending = true
		_status.text = "正在保存录制设置…"
	else: _status.text = "设置请求未能提交，请稍后重试。"
	_refresh_controls()

func _load_local() -> void:
	if not visible or _host == null: return
	if _host.replay_local_library(_local_account, _page, _filter):
		_pending = true
		_status.text = "正在扫描本机录像…"
	else:
		_status.text = "读取本机录像失败，请点击刷新重试。"
	_refresh_controls()

func _on_page(page: RocoEdgeRecordingPage) -> void:
	if not visible or _local: return
	_pending = false
	_enabled = page.enabled()
	if _preference_pending:
		_preference_pending = false
		_load()
		return
	_apply_page(page.entries(), page.page(), page.total(), page.last_error())

func _on_local_library(library: RocoEdgeLocalReplayLibrary) -> void:
	if not visible or not _local: return
	_pending = false
	_local_accounts = library.accounts()
	_local_source = library.data_source()
	_local_snapshot_seconds = library.snapshot_captured_at_seconds()
	_sync_local_accounts()
	var page := library.page()
	_apply_page(page.entries(), page.page(), page.total(), page.last_error())

func _apply_page(entries: Array[RocoEdgeRecording], page_index: int, total: int, last_error: String) -> void:
	_page = page_index
	_total = total
	var selected_id := _entries[_selected_recording].id() if _selected_recording >= 0 and _selected_recording < _entries.size() else ""
	_entries = entries
	_selected_recording = -1
	for index: int in range(_entries.size()):
		if _entries[index].id() == selected_id: _selected_recording = index
	if _selected_recording < 0 and not _entries.is_empty(): _selected_recording = 0
	for index in range(PAGE_SIZE):
		var row := get_node("Window/Library/Row%d" % index) as Control
		row.visible = index < _entries.size()
		if not row.visible: continue
		var entry: RocoEdgeRecording = _entries[index]
		row.get_node("Kind").text = entry.battle_type_name()
		var stamp := Time.get_datetime_string_from_unix_time(entry.started_at_seconds() + int(Time.get_time_zone_from_system().bias) * 60).replace("T", " ")
		row.get_node("Date").text = stamp.substr(5, 11)
		# Only the device-wide view names the owning account; the per-account view
		# leaves the field hidden instead of repeating its own name on every row.
		var account := row.get_node("Account") as Label
		account.visible = _local
		account.text = _account_caption(entry.owner()) if _local else ""
		row.get_node("Players").text = "%s  对战  %s" % [entry.my_name(), entry.rival_name()]
		row.get_node("Rounds").text = "%d 回合" % entry.rounds()
		RocoEdgeRecordingRowLineup.paint_row(row, entry.own_spirit_ids(), entry.rival_spirit_ids(), _host)
	$Window/Library/Empty.visible = _entries.is_empty()
	$Window/Library/Page.text = "%d / %d" % [_page + 1, maxi(1, ceili(float(_total) / PAGE_SIZE))]
	if _local:
		$Window/Library/Count.text = "共 %d 场 · %s" % [_total, _local_source_caption()]
	else:
		$Window/Library/Count.text = "共 %d 场回放" % _total
	_status.text = last_error
	_status_detail = last_error
	_refresh_controls()

func _account_caption(owner: int) -> String:
	for account in _local_accounts:
		if account.owner() == owner: return account.display_name()
	return "UIN %d" % owner

func _local_source_caption() -> String:
	match _local_source:
		RocoEdgeLocalReplayDataSource.SNAPSHOT:
			var stamp := Time.get_datetime_string_from_unix_time(_local_snapshot_seconds + int(Time.get_time_zone_from_system().bias) * 60).replace("T", " ")
			return "资料快照 %s" % stamp.substr(0, 10)
		RocoEdgeLocalReplayDataSource.UNAVAILABLE:
			return "资料未就绪"
		_:
			return "资料在线"

func _sync_local_accounts() -> void:
	var choice := $Window/Library/LocalAccount as OptionButton
	choice.clear()
	var total := 0
	for account in _local_accounts: total += account.recording_count()
	choice.add_item("全部账号（%d 场）" % total)
	choice.set_item_metadata(0, -1)
	var selected := 0
	var resolved := -1
	for account in _local_accounts:
		choice.add_item("%s · UIN %d" % [account.display_name(), account.owner()])
		choice.set_item_metadata(choice.item_count - 1, account.owner())
		if account.owner() == _local_account:
			selected = choice.item_count - 1
			resolved = account.owner()
	_local_account = resolved
	choice.select(selected)

func _select_local_account(index: int) -> void:
	if not _local or index < 0: return
	var choice := $Window/Library/LocalAccount as OptionButton
	if index >= choice.item_count: return
	var owner := int(choice.get_item_metadata(index))
	if owner == _local_account: return
	_local_account = owner
	_page = 0
	_load_local()

func _select_recording(index: int) -> void:
	if _pending or index < 0 or index >= _entries.size(): return
	_selected_recording = index
	_refresh_controls()

func _choose_import() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_choose_import"): return
	if _pending or not is_visible_in_tree(): return
	_picker_generation = _view_generation
	_picker_epoch = -1 if _local else _host.presentation_epoch()
	$ImportDialog.popup_centered_clamped(Vector2i(900,560), 0.9)

func _import(path: String) -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_import"): return
	if not is_visible_in_tree() or _picker_generation != _view_generation: return
	if not _local and _picker_epoch != _host.presentation_epoch(): return
	_picker_generation = -1
	var filename := str($ImportDialog.current_file).uri_decode().get_file()
	if filename.is_empty(): filename = path.uri_decode().get_file()
	var accepted := false
	if _local:
		# When no local account is selected (`<= 0`), pass `0` so the backend
		# derives the owner from the recording's own UIN.
		accepted = _host.replay_local_import(maxi(0, _local_account), path, filename)
	else:
		accepted = _host.recording_import(path, filename)
	if accepted:
		_pending = true
		_status.text = "正在导入回放…"
	else:
		# A refused import produces no `recording_failed`: the file dialog has already closed and
		# the status line would keep the text of whatever happened before, so the refusal is what
		# the player reads here -- same as the rejected open below.
		_status.text = "导入请求未能提交，请稍后重试。"
	_refresh_controls()

func _on_imported(recording: RocoEdgeRecording) -> void:
	_pending = false
	if not visible or _host == null: return
	if _local:
		_local_account = recording.owner()
		if _direct_local_import_open:
			_direct_local_import_open = false
			_open_recording_id(recording.id(), int(recording.owner()))
			return
		_load_local()
		_status.text = "导入成功。"
		return
	if _host.recording_stage_open(recording.id()):
		_pending = true
		_playing = true
		_reader_active = true
		# An imported replay also starts at its recorded battle's first cue.
		_index = 0
		_count = 0
		_token = 0
		_replay_client.set_paused(false)
		_status.text = "导入成功，正在打开回放…"
	else: _status.text = _replay_entry_error("回放已保存，请刷新录制库后重试。")
	_refresh_controls()

func _open_recording(index: int) -> void:
	if index < 0 or index >= _entries.size(): return
	if _system_settings_busy(): return
	_replay_intent = null
	_selected_recording = index
	_refresh_controls()
	_open_recording_id(_entries[index].id(), int(_entries[index].owner()))

func open_local_file(path: String) -> void:
	var cleaned := path.strip_edges()
	if cleaned.is_empty():
		return
	if visible:
		close()
	if not RocoEdgeHostBinding.require_host(_host, self, "open_local_file"):
		return
	_local = true
	_local_account = -1
	_local_accounts.clear()
	_local_source = RocoEdgeLocalReplayDataSource.LIVE
	_local_snapshot_seconds = 0
	_direct_open = true
	_direct_local_import_open = true
	_reader_active = true
	_view_generation += 1
	visible = true
	_library.hide()
	$Window.hide()
	$Shade.hide()
	_reader.show()
	_set_controls_visible(true)
	_owner_epoch = -1
	_upload_pending = false
	_pending = false
	_page = 0
	_entries.clear()
	_index = 0
	_count = 0
	_token = 0
	_waiting_for_close = false
	var filename := cleaned.get_file()
	if filename.is_empty():
		filename = "replay.roe"
	if _host.replay_local_import(0, cleaned, filename):
		_pending = true
		_status.text = "正在导入并打开回放…"
	else:
		_direct_local_import_open = false
		_status.text = _replay_entry_error("无法导入回放文件，请稍后重试。")
	_refresh_controls()


func open_recording(id: String) -> void:
	if visible and _local: close()
	open(true)
	_direct_open = true
	_reader_active = true
	_library.hide()
	$Window.hide()
	$Shade.hide()
	_reader.show()
	_replay_intent = ReplayIntent.new(id, _owner_epoch, _view_generation)
	_try_open_requested_recording()

func _try_open_requested_recording() -> void:
	if _replay_intent == null or _pending or _waiting_for_close or _system_settings_busy(): return
	if not visible or _host == null or _replay_intent.epoch != _host.presentation_epoch() or _replay_intent.generation != _view_generation:
		_replay_intent = null
		return
	if _host.has_method("system_error") and not _host.system_error().is_empty():
		_status.text = _replay_entry_error("读取战斗模式失败，请刷新后重试。")
		return
	var id := _replay_intent.id
	_replay_intent = null
	_open_recording_id(id)

func _open_recording_id(id: String, explicit_owner: int = -1) -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_open_recording"): return
	var accepted := false
	if _local:
		var owner: int = explicit_owner if explicit_owner > 0 else _selected_owner(id)
		accepted = owner > 0 and _host.replay_local_stage_open(owner, id)
	else:
		accepted = _host.recording_stage_open(id)
	if accepted:
		_active_recording_id = id
		_active_recording_owner = (explicit_owner if explicit_owner > 0 else _selected_owner(id)) if _local else -1
		_active_recording_local = _local
		_pending = true
		_playing = true
		_reader_active = true
		# The previous session's position must not leak into this open; the host
		# opens every replay at the recorded battle's first cue.
		_index = 0
		_count = 0
		_token = 0
		_replay_client.set_paused(false)
		_status.text = "正在打开回放…"
	else: _status.text = _replay_entry_error("回放请求未能提交，请稍后重试。")
	_refresh_controls()

func _selected_owner(id: String = "") -> int:
	if not id.is_empty():
		for entry: RocoEdgeRecording in _entries:
			if entry.id() == id: return int(entry.owner())
	if _selected_recording >= 0 and _selected_recording < _entries.size():
		return int(_entries[_selected_recording].owner())
	return _local_account if _local_account > 0 else -1

func _replay_entry_error(fallback: String) -> String:
	if _host != null and _host.has_method("system_error") and not _host.system_error().is_empty():
		return "读取战斗模式失败，请刷新录制库重试：" + _host.system_error()
	return fallback

func _on_frame(frame: RocoEdgeReplayStageView) -> void:
	# A summary frame may only drive the reader while a stage session owns it.
	# After returning to the library, a reply from the retired replay must not
	# resurrect the reader over the page the user is browsing.
	if not visible or not (_reader_active or _reader.visible): return
	var new_session := frame.token() != _token
	if new_session and frame.position() != 0:
		# A newly opened replay always starts at the recorded battle's first cue.
		# Redirect a host that restored a later position before the reader shows
		# that frame as the session start.
		_token = frame.token()
		_index = 0
		_playing = true
		_replay_client.set_paused(false)
		_pending = _replay_client.seek(0)
		if not _pending:
			_on_failure("未能切换到录像开头，请重试。")
			return
		_refresh_controls()
		return
	if _scrubbing and frame.token() != _scrub_token: _cancel_scrub()
	_pending = false
	_failed_movie = false
	_token = frame.token()
	_index = frame.position()
	_count = frame.count()
	_library.visible = false
	$Window.hide()
	$Shade.hide()
	_reader.show()
	_result_open = _stage_view != null and _stage_view.replay_result_visible()
	_apply_controls_visibility()
	$Reader/Toolbar/Position.max_value = maxi(1, _count - 1)
	if not _scrubbing: $Reader/Toolbar/Position.set_value_no_signal(_index)
	$Reader/Toolbar/Frame.text = "结束" if frame.completed() else "入场" if frame.round() == 0 else "第 %d 回合" % frame.round()
	_status.text = ""
	_status_detail = ""
	if frame.completed(): _playing = false
	_refresh_controls()

func _begin_scrub() -> void:
	if _replay_client == null or _token == 0 or not _reader.visible: return
	_scrubbing = true
	_scrub_token = _token
	_scrub_resume = _playing
	_playing = false
	_replay_client.set_paused(true)
	_refresh_controls()

func _position_changed(value: float) -> void:
	var target := int(value)
	if not _scrubbing:
		_seek(target)
		return
	$Reader/Toolbar/Frame.text = _scrub_round_label(target)


func _scrub_round_label(target: int) -> String:
	if target <= 0:
		return "入场"
	var frame: RocoEdgeReplayStageView = _replay_client.snapshot() if _replay_client != null else null
	if frame != null:
		var matched_round: int = frame.round_at_position(target)
		if matched_round == 0:
			return "入场"
		if matched_round > 0:
			return "第 %d 回合" % matched_round
	return "第 %d 步" % target

func _end_scrub(changed: bool) -> void:
	if not _scrubbing: return
	var position := int($Reader/Toolbar/Position.value)
	var current := _scrub_token == _token and _reader.is_visible_in_tree()
	var resume := _scrub_resume
	_cancel_scrub()
	if not current: return
	if changed and position != _index:
		_seek(position)
	else:
		_playing = resume
		_replay_client.set_paused(not resume)
		if resume and _replay_client.can_advance(): _on_movie_completed()
		_refresh_controls()

func _cancel_scrub() -> void:
	_scrubbing = false
	_scrub_token = 0
	_scrub_resume = false

func _seek(position: int) -> void:
	if _replay_client == null or position < 0 or position >= _count: return
	_playing = false
	_replay_client.set_paused(true)
	if _replay_client.seek(position): _pending = _replay_client.seek_pending()
	else: _status.text = "跳转请求未能提交，请重试。"
	_refresh_controls()

func _seek_round(forward: bool) -> void:
	if _replay_client == null: return
	var frame := _replay_client.snapshot()
	if frame == null: return
	var position: RocoEdgeReplayRoundTarget = frame.next_round() if forward else frame.previous_round()
	if position != null: _seek(position.position())

func _toggle_mirror(enabled: bool) -> void:
	if _replay_client == null or _token == 0: return
	if _replay_client.set_mirrored(enabled):
		_pending = _replay_client.seek_pending()
	else:
		_status.text = "镜像切换请求未能提交，请重试。"
	_refresh_controls()

func _set_controls_visible(value: bool) -> void:
	if value != _controls_requested: _cancel_entry_pointer()
	_controls_requested = value
	_apply_controls_visibility()
	var focus := get_viewport().gui_get_focus_owner()
	if focus != null and _reader.is_ancestor_of(focus): focus.release_focus()

func _apply_controls_visibility() -> void:
	if _result_open: _cancel_entry_pointer()
	$Reader/Toolbar.visible = _controls_requested and not _result_open
	$Reader/ShowControls.visible = not _controls_requested and not _result_open

func _expand_from_entry() -> void:
	if not _entry_dragged: _set_controls_visible(true)

func _entry_input(event: InputEvent, expanded := false) -> void:
	var entry: Control = $Reader/Toolbar if expanded else $Reader/ShowControls
	if not entry.is_visible_in_tree(): return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.device == InputEvent.DEVICE_ID_EMULATION: return
		if event.pressed:
			_begin_entry_pointer(EntryPointer.MOUSE, -1, event.position, expanded)
		elif _entry_pointer == EntryPointer.MOUSE:
			_end_entry_pointer()
	elif event is InputEventMouseMotion and _entry_pointer == EntryPointer.MOUSE:
		_move_entry_pointer(event.position)
	elif event is InputEventScreenTouch:
		if event.pressed:
			_begin_entry_pointer(EntryPointer.TOUCH, event.index, event.position, expanded)
		elif _entry_pointer == EntryPointer.TOUCH and event.index == _entry_touch:
			if event.canceled: _entry_dragged = true
			_end_entry_pointer()
	elif event is InputEventScreenDrag and _entry_pointer == EntryPointer.TOUCH and event.index == _entry_touch:
		_move_entry_pointer(event.position)

func _entry_point(point: Vector2) -> Vector2:
	var surface: Control = $Reader/Toolbar if _entry_expanded else $Reader/ShowControls
	return _reader.get_global_transform_with_canvas().affine_inverse() * (surface.get_global_transform_with_canvas() * point)

func _begin_entry_pointer(kind: EntryPointer, index: int, point: Vector2, expanded := false) -> void:
	if _entry_pointer != EntryPointer.NONE: return
	_entry_expanded = expanded
	_entry_pointer = kind
	_entry_touch = index
	_entry_start = _entry_point(point)
	_entry_origin = $Reader/Toolbar.position if expanded else $Reader/ShowControls.position
	_entry_dragged = false

func _move_entry_pointer(point: Vector2) -> void:
	var delta := _entry_point(point) - _entry_start
	if not _entry_dragged and _reader.get_global_transform_with_canvas().basis_xform(delta).length() < 6.0: return
	_entry_dragged = true
	_entry_moved = true
	var surface: Control = $Reader/Toolbar if _entry_expanded else $Reader/ShowControls
	var travel: Vector2 = (_reader.size - surface.size - Vector2(16,16)).max(Vector2.ZERO)
	var offset: Vector2 = (_entry_origin + delta - Vector2(8,8)).clamp(Vector2.ZERO, travel)
	surface.position = Vector2(8,8) + offset
	var entry: Control = $Reader/ShowControls
	if _entry_expanded:
		entry.position = surface.position + Vector2(surface.size.x - entry.size.x, 0)
	var entry_travel := (_reader.size - entry.size - Vector2(16,16)).max(Vector2.ZERO)
	var entry_offset := entry.position - Vector2(8,8)
	_entry_ratio = Vector2(entry_offset.x / entry_travel.x if entry_travel.x > 0 else 0.0, entry_offset.y / entry_travel.y if entry_travel.y > 0 else 0.0)
	_fit_entry()

func _end_entry_pointer() -> void:
	_entry_pointer = EntryPointer.NONE
	_entry_touch = -1
	# BaseButton emits pressed during this release. Retain the drag guard for
	# that event, then let keyboard activation and the next click work normally.
	if not _entry_clear_queued:
		_entry_clear_queued = true
		call_deferred("_clear_entry_drag_guard")

func _clear_entry_drag_guard() -> void:
	_entry_clear_queued = false
	if _entry_pointer == EntryPointer.NONE: _entry_dragged = false

func _cancel_entry_pointer() -> void:
	_entry_pointer = EntryPointer.NONE
	_entry_touch = -1
	_entry_dragged = false

func _fit_entry() -> void:
	if not _entry_moved: return
	var entry: Control = $Reader/ShowControls
	var toolbar: Control = $Reader/Toolbar
	var travel := (_reader.size - entry.size - Vector2(16,16)).max(Vector2.ZERO)
	entry.position = Vector2(8,8) + travel * _entry_ratio
	# The expanded bar follows the handle while staying inside the same stage.
	var bar_travel := (_reader.size - toolbar.size - Vector2(16,16)).max(Vector2.ZERO)
	toolbar.position = (entry.position - Vector2(toolbar.size.x - entry.size.x,0)).clamp(Vector2(8,8), Vector2(8,8) + bar_travel)

func _on_replay_result_dismissed() -> void:
	_result_open = false
	_apply_controls_visibility()

func _on_movie_completed() -> void:
	if _pending or _scrubbing: return
	if visible and _reader.visible and _playing:
		_pending = _replay_client.advance()
		if not _pending: _on_failure("播放下一段的请求未能提交，请重试。")
	_refresh_controls()

func _on_movie_failed(message: String) -> void:
	_failed_movie = true
	_on_failure(message)

func _on_movie_recovered(_message: String) -> void:
	# The shared owner certified a drawn endpoint; retain the user's play/pause
	# choice and the failed-media diagnostic while continuing the recorded timeline.
	_failed_movie = false
	_on_movie_completed()

func _toggle_play() -> void:
	if _replay_client == null: return
	var frame := _replay_client.snapshot()
	if frame == null: return
	if frame.completed() or _failed_movie:
		if _replay_client.seek(0 if frame.completed() else _index):
			_pending = true
			_playing = true
			_replay_client.set_paused(false)
	elif _playing:
		_playing = false
		_replay_client.set_paused(true)
	else:
		_playing = true
		_replay_client.set_paused(false)
		if _replay_client.can_advance(): _on_movie_completed()
	_refresh_controls()

func _fit_canvas() -> void:
	# The dialog lives in the workspace's main layout (Screens). Fit its
	# authored canvas to that layout instead of the window; the workspace
	# already letterboxes the layout itself. Fixtures that mount the panel
	# under a CanvasLayer keep the viewport-sized fallback.
	var parent := get_parent_control()
	var available := parent.size if parent != null else get_viewport().get_visible_rect().size
	RocoEdgeDesignCanvas.fit(self, available)
	if _stage_view != null and is_instance_valid(_stage_view) and _stage_view.is_node_ready():
		# The battle view owns the replay frame. The toolbar follows that exact
		# transform instead of fitting another independent full-window frame.
		var transform := get_global_transform_with_canvas().affine_inverse() * _stage_view.replay_view_transform()
		_reader.position = transform.origin
		_reader.scale = Vector2(transform.x.length(), transform.y.length())
	_fit_entry()

func _on_closed() -> void:
	if visible and _waiting_for_close:
		_waiting_for_close = false
		_pending = false
		if _direct_open: _try_open_requested_recording()
		elif _local: _load_local()
		else: _load()

func _on_host_failure(error: RocoEdgeRuntimeError) -> void:
	_on_failure(error.message())

func _on_failure(message: String) -> void:
	if not visible: return
	_cancel_scrub()
	_waiting_for_close = false
	_pending = false
	_direct_local_import_open = false
	if $ExportOptions.visible:
		$ExportOptions/Panel/Hint.text = message
		_export_error_detail = message
	_preference_pending = false
	_playing = false
	if _replay_client != null: _replay_client.set_paused(true)
	$Reader/Toolbar/Position.set_value_no_signal(_index)
	_status.text = message
	_status_detail = message
	if $ExportOptions.visible: _status.text = $ExportOptions/Panel/Hint.text
	if _reader.visible:
		_set_controls_visible(true)
	elif _reader_active:
		# Failed before the reader took over: keep the page, release receipts.
		_reader_active = false
		_show_upload_result()
	_refresh_controls()

func _system_settings_busy() -> bool:
	# The device-local library never reads the signed-in account's system choices.
	return not _local and _host != null and _host.has_method("system_busy") and _host.system_busy()

func _refresh_controls() -> void:
	if not is_node_ready(): return
	for index in range(3):
		var option := get_node("ExportOptions/Panel/Format%d" % index) as Button
		option.disabled = _pending
		option.set_pressed_no_signal(index == _export_format)
		option.get_node("Checked").visible = index == _export_format
		option.get_node("Unchecked").visible = index != _export_format
	$ExportOptions/Panel/Confirm.disabled = _pending or _export_id.is_empty()
	$ExportOptions/Panel/Confirm.text = "正在准备…" if _pending else "选择保存位置"
	var enabled_button := $Window/Library/Enabled as Button
	enabled_button.text = "本地录制：开启" if _enabled else "本地录制：关闭"
	enabled_button.set_pressed_no_signal(_enabled)
	# Device-local mode hides the capture preference and diagnostic upload, both of
	# which belong to the signed-in account. The account selector and import target
	# replace them.
	var local_choice := $Window/Library/LocalAccount as OptionButton
	local_choice.visible = _local
	$Window/Library/LocalAccountLabel.visible = _local
	local_choice.disabled = _pending
	$Window/Library/Enabled.visible = not _local
	$Window/Library/Upload.visible = not _local
	for name: String in ["Enabled","Import","Refresh"]: get_node("Window/Library/"+name).disabled = _pending or _system_settings_busy()
	if _local:
		$Window/Library/Import.disabled = _pending
		$Window/Library/Import.tooltip_text = (
			"导入到当前选择的本机账号"
			if _local_account > 0 else "导入回放（按录像内的账号归类）"
		)
	for index in range(FILTER_VALUES.size()):
		var button := get_node("Window/Library/Filter%d" % index) as BaseButton
		RocoEdgeOfficialTextureButton.set_disabled_state(button, _pending)
		button.set_pressed_no_signal(FILTER_VALUES[index] == _filter)
		button.theme_type_variation = &"RecordingCategorySelected" if FILTER_VALUES[index] == _filter else &"RecordingCategory"
		var mark := button.get_node_or_null("ButtonContent/Selected") as CanvasItem
		if mark != null: mark.visible = FILTER_VALUES[index] == _filter
	var local_playable := not _local or _local_source != RocoEdgeLocalReplayDataSource.UNAVAILABLE
	for index in range(PAGE_SIZE):
		get_node("Window/Library/Row%d/Replay" % index).disabled = _pending or _system_settings_busy() or not local_playable
		get_node("Window/Library/Row%d/Select" % index).disabled = _pending
		RocoEdgeRecordingRowLineup.paint_selection(get_node("Window/Library/Row%d" % index) as Control, index == _selected_recording)
	var selected := _entries[_selected_recording] if _selected_recording >= 0 and _selected_recording < _entries.size() else null
	$Window/Library/Selection.text = "%s  对战  %s" % [selected.my_name(), selected.rival_name()] if selected != null else "请选择一场回放"
	$Window/Library/Export.disabled = _pending or selected == null
	$Window/Library/Upload.disabled = _pending or _upload_pending or selected == null
	$Window/Library/Upload.text = "反馈编号" if selected != null and not selected.feedback_id().is_empty() else "诊断上传"

	RocoEdgeOfficialTextureButton.set_disabled_state($Window/Library/Previous, _pending or _page <= 0)
	RocoEdgeOfficialTextureButton.set_disabled_state($Window/Library/Next, _pending or (_page + 1) * PAGE_SIZE >= _total)
	$Reader/Toolbar/StatusPanel.visible = not $Reader/Toolbar/StatusPanel/Status.text.is_empty()
	$Reader/Toolbar/Position.editable = _token != 0 and _count > 1
	RocoEdgeOfficialTextureButton.set_disabled_state($Reader/Toolbar/Previous, _pending or _index <= 0)
	RocoEdgeOfficialTextureButton.set_disabled_state($Reader/Toolbar/Next, _pending or _index >= _count - 1)
	var frame := _replay_client.snapshot() if _replay_client != null else null
	RocoEdgeOfficialTextureButton.set_disabled_state($Reader/Toolbar/PreviousRound, _pending or frame == null or frame.previous_round() == null)
	RocoEdgeOfficialTextureButton.set_disabled_state($Reader/Toolbar/NextRound, _pending or frame == null or frame.next_round() == null)
	var mirror_button := $Reader/Toolbar/Mirror as Button
	mirror_button.set_pressed_no_signal(_replay_client.desired_mirrored() if _replay_client != null else false)
	RocoEdgeOfficialTextureButton.set_disabled_state(mirror_button, _token == 0 or frame == null)
	RocoEdgeOfficialTextureButton.set_disabled_state($Reader/Toolbar/Play, _pending and not _playing)
	$Reader/Toolbar/Play.text = "暂停" if _playing else "播放"
	_try_open_requested_recording()

func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		if $UploadResult.visible: $UploadResult.hide()
		elif $ExportOptions.visible: _cancel_export()
		elif _reader.visible: _leave_replay()
		else: close()
		get_viewport().set_input_as_handled()

func unbind() -> void:
	# Parent exit runs after child exit. Both call this same idempotent cleanup;
	# binding a null host with a replay client would recreate two subscriptions.
	close()
	_binding.disconnect_all()
	_stage_binding.disconnect_all()
	_layout_binding.disconnect_all()
	_stage_view = null
	# The guard in bind() answers with the host it was handed last time, so a node that
	# leaves the tree has to forget it: the coordinator binds this same panel again on the
	# way back in, and a surviving host would make that call a no-op over the empty
	# binding the line above just left -- a panel that draws and never hears anything.
	_host = null
	_replay_client = null
	RocoEdgeRecordingRowLineup.bind_rows($Window/Library, null)

func _exit_tree() -> void:
	if _video_exporter != null:
		_video_exporter.cancel()
	unbind()

func _choose_export(index: int) -> void:
	if _pending or index < 0 or index >= _entries.size() or _host == null: return
	_export_id = _entries[index].id()
	_export_owner = int(_entries[index].owner())
	_export_document = null
	_picker_generation = _view_generation
	_picker_epoch = -1 if _local else _owner_epoch
	$ExportOptions/Panel/Recording.text = "%s  对战  %s" % [_entries[index].my_name(), _entries[index].rival_name()]
	$ExportOptions/Panel/Hint.text = ""
	_export_error_detail = ""
	_status.text = ""
	_status_detail = ""
	$ExportOptions.show()
	_refresh_controls()
	$ExportOptions/Panel/Confirm.grab_focus()

func _export_format_selected(format: int) -> void:
	if _pending or _export_id.is_empty() or not $ExportOptions.visible: return
	if format < RecordingExportFormat.ROE or format > RecordingExportFormat.MCD: return
	if _export_format != format: _export_document = null
	_export_format = format as RecordingExportFormat
	$ExportOptions/Panel/Hint.text = ""
	_export_error_detail = ""
	_refresh_controls()

func _start_export() -> void:
	if _pending or _host == null or _export_id.is_empty() or not $ExportOptions.visible: return
	if _export_document != null:
		_show_export_picker()
		return
	_pending = (
		_host.replay_local_export(_export_owner, _export_id, _export_format)
		if _local
		else _host.recording_export(_export_id, _export_format)
	)
	$ExportOptions/Panel/Hint.text = "正在准备导出…" if _pending else "导出请求未能提交，请重试。"
	_export_error_detail = $ExportOptions/Panel/Hint.text
	_refresh_controls()

func _on_exported(document: RocoEdgeRecordingExport) -> void:
	if _video_export_pending_request != null:
		var req := _video_export_pending_request
		_video_export_pending_request = null
		_launch_background_video_export(req, document)
		return
	if not visible: return
	_pending = false
	if _picker_generation != _view_generation or _picker_epoch != _owner_epoch:
		_refresh_controls()
		return
	_export_document = document
	_show_export_picker()

func _show_export_picker() -> void:
	if _export_document == null: return
	$ExportOptions.hide()
	# Use the actual export's extension and filename, including original MCD names.
	# A format is selected before the OS picker, independently of native filter support.
	var filter_text := "*.roe ; RocoEdge 回放"
	if _export_format == RecordingExportFormat.JSON_GZIP: filter_text = "*.json.gz ; 压缩 JSON"
	elif _export_format == RecordingExportFormat.MCD: filter_text = "*.mcd ; 明曦回放"
	$ExportDialog.filters = PackedStringArray([filter_text])
	$ExportDialog.current_file = _export_document.filename()
	$ExportDialog.popup_centered_clamped(Vector2i(900,560), 0.9)
	_status.text = "请选择导出文件的保存位置。"
	_refresh_controls()

func _export_selected(path: String) -> void:
	if not visible or _picker_generation != _view_generation or _picker_epoch != _owner_epoch: return
	if _host == null or _export_document == null: return
	_status.text = ""
	_status_detail = ""
	if not _host.recording_save(_export_document, path):
		# Native save publishes its error synchronously. Retain the prepared file
		# and selected format so the user can choose another writable destination.
		_export_error_detail = _status_detail
		$ExportOptions/Panel/Hint.text = "保存失败，请选择其他文件夹或文件名。\n" + _export_error_detail
		_status.text = $ExportOptions/Panel/Hint.text
		_status_detail = _export_error_detail
		$ExportOptions.show()
		_refresh_controls()
		$ExportOptions/Panel/Confirm.grab_focus()
		return
	_status.text = "已导出：%s" % path.get_file()
	_status_detail = path
	_export_document = null
	_export_id = ""
	_picker_generation = -1
	_refresh_controls()
	$Window/Library/Export.grab_focus()

func _export_picker_cancelled() -> void:
	if not visible or _picker_generation != _view_generation or _picker_epoch != _owner_epoch: return
	$ExportOptions/Panel/Hint.text = "已取消保存"
	_export_error_detail = ""
	_status.text = "尚未保存文件。"
	_status_detail = ""
	$ExportOptions.show()
	_refresh_controls()
	$ExportOptions/Panel/Confirm.grab_focus()

func _cancel_export() -> void:
	$ExportOptions.hide()
	$ExportDialog.hide()
	_export_document = null
	_export_id = ""
	_picker_generation = -1
	# An admitted export still owns its request until the terminal callback arrives.
	if not _pending:
		_status.text = "已取消导出。"
		if _library.is_visible_in_tree() and not $Window/Library/Export.disabled:
			$Window/Library/Export.grab_focus()

func _upload_recording(index: int) -> void:
	if _pending or _upload_pending or _host == null or index < 0 or index >= _entries.size(): return
	var previous := _entries[index].feedback_id()
	if not previous.is_empty():
		_show_upload_success(previous)
		$UploadResult/Panel/Copy.grab_focus()
		return
	_feedback_id = ""
	_upload_pending = _host.recording_upload(_entries[index].id())
	$UploadResult/Panel/Title.text = "诊断上传"
	$UploadResult/Panel/Message.text = "正在上传并校验这场回放…" if _upload_pending else "上传请求未能提交，请关闭后重试。"
	$UploadResult/Panel/Feedback.text = ""
	$UploadResult/Panel/Feedback.hide()
	$UploadResult/Panel/Copy.hide()
	$UploadResult.show()
	_refresh_controls()

func _copy_feedback() -> void:
	if _feedback_id.is_empty(): return
	DisplayServer.clipboard_set(_feedback_id)
	$UploadResult/Panel/Copy.text = "已复制"

func _on_upload_result() -> void:
	_show_upload_result(true)

func _show_upload_result(refresh_page := false) -> void:
	if not visible or _local or _reader_active or not _library.visible or _replay_client == null: return
	var result := _replay_client.take_upload_result(_owner_epoch)
	if result == null: return
	_upload_pending = false
	if result is RocoEdgeReplayClient.UploadSuccess:
		_show_upload_success(result.feedback_id)
		$UploadResult/Panel/Copy.grab_focus()
		if refresh_page and not _pending and not _waiting_for_close: _load()
	elif result is RocoEdgeReplayClient.UploadFailure:
		_show_upload_failure(result.error.message())
	if refresh_page: _refresh_controls()

func _show_upload_success(feedback_id: String) -> void:
	_feedback_id = feedback_id
	$UploadResult/Panel/Title.text = "诊断上传成功"
	$UploadResult/Panel/Message.text = "请将反馈编号提供给维护人员，便于定位问题。"
	$UploadResult/Panel/Feedback.text = feedback_id
	$UploadResult/Panel/Feedback.show()
	$UploadResult/Panel/Copy.text = "复制反馈编号"
	$UploadResult/Panel/Copy.show()
	$UploadResult.show()

func _show_upload_failure(message: String) -> void:
	$UploadResult/Panel/Title.text = "诊断上传失败"
	$UploadResult/Panel/Message.text = message
	$UploadResult/Panel/Feedback.hide()
	$UploadResult/Panel/Copy.hide()
	$UploadResult.show()


func _open_video_export_dialog() -> void:
	if _video_export_active or _video_export_pending_request != null or _replay_client == null or _token == 0:
		return
	var choices: RocoEdgeToolChoices = null
	if _host != null and _host.has_method("tool_preferences"):
		var prefs: RocoEdgeToolPreferences = _host.tool_preferences()
		if prefs != null:
			choices = prefs.choices()
	var default_name := "rocoedge_replay"
	if not _active_recording_id.is_empty():
		default_name = "replay_%s" % _active_recording_id
	var frame := _replay_client.snapshot()
	var total_rounds := 0
	if frame != null and _count > 0:
		total_rounds = maxi(0, frame.round_at_position(_count - 1))
	# Each combat round averages ~5.2s of animations + click pacing, plus ~5s for opening/ending.
	var est_sec := maxf(10.0, float(total_rounds) * 5.2 + 5.0) if total_rounds > 0 else maxf(10.0, float(maxi(1, _count)) * 1.4)
	_video_export_dialog.open_for_replay(default_name, est_sec, choices)


func _start_video_export(request: RocoEdgeReplayVideoExportDialog.ExportRequest) -> void:
	if _video_export_active or _video_export_pending_request != null or _host == null:
		return
	if _active_recording_id.is_empty():
		_video_export_dialog.set_export_finished(false, "当前回放缺少录像标识，请重新打开回放后再导出。")
		return
	_video_export_pending_request = request
	_video_export_dialog.show_export_progress(0.01, "正在准备回放导出数据包…")
	var accepted: bool = (
		_host.replay_local_export(_active_recording_owner, _active_recording_id, RecordingExportFormat.ROE)
		if _active_recording_local
		else _host.recording_export(_active_recording_id, RecordingExportFormat.ROE)
	)
	if not accepted:
		_video_export_pending_request = null
		_video_export_dialog.set_export_finished(false, "无法导出当前回放数据，请稍后重试。")


func _launch_background_video_export(
	request: RocoEdgeReplayVideoExportDialog.ExportRequest,
	document: RocoEdgeRecordingExport
) -> void:
	if document == null or _host == null:
		_video_export_dialog.set_export_finished(false, "导出回放数据失败。")
		return
	if _video_exporter == null:
		_video_exporter = RocoEdgeReplayVideoExporter.new()
	var job_dir := _video_exporter.prepare_job_dir()
	if job_dir.is_empty():
		_video_export_dialog.set_export_finished(false, "无法创建临时导出目录。")
		return
	var replay_file := job_dir.path_join("replay.roe")
	if not _host.recording_save(document, replay_file):
		_video_export_dialog.set_export_finished(false, "无法写入临时回放文件。")
		return
	var err := _video_exporter.start_background_export(
		job_dir,
		replay_file,
		request.output_path,
		request.resolution,
		request.fps,
		request.bitrate_tier,
		request.threads,
		request.include_inspector,
		request.include_audio,
		request.show_battle_marks,
		request.show_inspector_marks,
		request.replay_skill_click,
		request.timing,
	)
	if not err.is_empty():
		_video_export_dialog.set_export_finished(false, err)
		return
	_video_export_active = true
	_video_export_started_msec = Time.get_ticks_msec()
	_video_export_dialog.show_export_progress(0.02, "后台导出子进程已启动，正在初始化…（前台可正常操作）")
	_video_capture_timer.ignore_time_scale = true
	_video_capture_timer.wait_time = 0.25
	_video_capture_timer.start()


func _on_video_capture_tick() -> void:
	if not _video_export_active or _video_exporter == null:
		_video_capture_timer.stop()
		return
	var status := _video_exporter.poll_status()
	if status.finished():
		_video_export_active = false
		_video_capture_timer.stop()
		var elapsed_sec := maxi(1, int((Time.get_ticks_msec() - _video_export_started_msec) / 1000))
		if status.success():
			_video_export_dialog.set_export_finished(true, "%s（总耗时 %ds）" % [status.message(), elapsed_sec])
		else:
			_video_export_dialog.set_export_finished(false, status.error_message())
		return
	var elapsed_sec := maxi(0, int((Time.get_ticks_msec() - _video_export_started_msec) / 1000))
	var msg := status.message()
	if msg.is_empty():
		msg = "后台导出进行中…"
	_video_export_dialog.show_export_progress(status.ratio(), "%s · 已耗时 %ds" % [msg, elapsed_sec])


func _cancel_video_export() -> void:
	_video_export_pending_request = null
	if not _video_export_active:
		_video_export_dialog.visible = false
		return
	_video_export_active = false
	_video_capture_timer.stop()
	if _video_exporter != null:
		_video_exporter.cancel()
	_video_export_dialog.set_export_finished(false, "已取消后台视频导出。")
