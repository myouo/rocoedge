extends Control
class_name RocoEdgeReplayVideoExportRunner

## Dedicated headless-free background subprocess scene launched with
## `--write-movie <out>.mp4 --fixed-fps <fps> -- --export-replay-job <job.json>`.
## Plays a local `.roe` replay deterministically and quits cleanly once complete.

@onready var _host: RocoEdgeRuntimeHost = $RuntimeHost
@onready var _replay: RocoEdgeReplayClient = $ReplayClient
@onready var _battle: RocoEdgeCombatStage = $OfficialBattle
@onready var _end_hold: Timer = $EndHoldTimer
@onready var _timeout_guard: Timer = $TimeoutGuard
@onready var _import_retry: Timer = $ImportRetryTimer

var _job: RocoEdgeVideoExportJobConfig = null
var _binding := RocoEdgeHostBinding.new()
var _log_route := RocoEdgeRuntimeLogRoute.new()
var _deferred_ui_images := RocoEdgeDeferredUiImages.new()
var _import_started := false
var _import_attempts := 0
var _armed := false
var _finishing := false
var _token := 0
var _count := 1


func _ready() -> void:
	_job = RocoEdgeReplayVideoExporter.current_subprocess_job()
	if _job == null:
		get_tree().quit(2)
		return
	AudioServer.set_bus_mute(0, not _job.include_audio())
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_end_hold.timeout.connect(_finish_and_quit)
	_timeout_guard.timeout.connect(_on_timeout)
	_import_retry.timeout.connect(_try_start_import)
	_timeout_guard.start()
	var data_dir := OS.get_environment("ROCOAI_DATA_DIR").strip_edges()
	if data_dir.is_empty():
		data_dir = ProjectSettings.globalize_path("user://runtime")
	DirAccess.make_dir_recursive_absolute(data_dir)
	_host.start(data_dir, _log_route)
	_deferred_ui_images.bind(self, _host)
	_deferred_ui_images.attach_subtree(_battle)
	_battle.attach_deferred_ui(_deferred_ui_images)
	_replay.bind(_host)
	_battle.bind_replay(_host, _replay)
	if not _job.include_inspector():
		_battle.set_video_export_fullscreen_stage(true)
	_battle.apply_video_export_overrides(
		_job.include_inspector(),
		_job.show_battle_marks(),
		_job.show_inspector_marks(),
		_job.replay_skill_click(),
		_job.timing(),
	)
	_binding.connect_to(_host, &"host_state_changed", _on_host_state_changed)
	_binding.connect_to(_host, &"recording_imported", _on_imported)
	_binding.connect_to(_host, &"recording_failed", _on_failed)
	_binding.connect_to(_replay, &"frame_ready", _on_frame)
	_binding.connect_to(_replay, &"movie_completed", _on_movie_completed)
	_binding.connect_to(_replay, &"movie_failed", _on_movie_failed)
	_job.report_progress(0.02, "正在初始化导出环境…")
	_import_retry.start()
	_try_start_import()


func _on_host_state_changed(_phase: int, detail: String) -> void:
	Engine.max_fps = 0
	if _host.phase() == RocoEdgeHostPhase.BOOTSTRAP_FAILED:
		_import_retry.stop()
		_fail_and_quit("后台宿主启动失败：%s" % detail)
		return
	if _host.phase() == RocoEdgeHostPhase.READY:
		_try_start_import()


func _try_start_import() -> void:
	if _import_started or _finishing or _job == null:
		_import_retry.stop()
		return
	if _host.phase() != RocoEdgeHostPhase.READY:
		return
	var replay_path := _job.replay_path()
	if _host.replay_local_import(0, replay_path, replay_path.get_file()):
		_import_started = true
		_import_retry.stop()
		_job.report_progress(0.04, "正在导入回放数据…")
		return
	_import_attempts += 1
	if _import_attempts >= 120:
		_import_retry.stop()
		_fail_and_quit("初始化超时：无法导入待导出的回放文件（phase=%d）" % int(_host.phase()))


func _on_imported(entry: RocoEdgeRecording) -> void:
	if entry == null:
		_fail_and_quit("导入回放结果为空")
		return
	_job.report_progress(0.05, "正在预热战斗素材…")
	if not _host.replay_local_stage_open(int(entry.owner()), entry.id()):
		_fail_and_quit("无法打开已导入的回放文件")


func _on_frame(frame: RocoEdgeReplayStageView) -> void:
	if frame == null or _finishing:
		return
	if _token == 0:
		_token = int(frame.token())
		_count = maxi(1, int(frame.count()))
		if int(frame.position()) != 0:
			_replay.set_paused(false)
			_replay.seek(0)
			return
	_count = maxi(1, int(frame.count()))
	if not _armed:
		_armed = true
		_job.arm_movie_writer()
	var pos := int(frame.position())
	var ratio := clampf(float(pos) / float(maxi(1, _count - 1)), 0.05, 0.99)
	_job.report_progress(
		ratio,
		"后台渲染中 · %d%% · 第 %d 回合 (%d/%d)" % [
			int(roundf(ratio * 100.0)),
			int(frame.round()),
			pos + 1,
			_count,
		]
	)
	if frame.completed():
		_finishing = true
		_job.report_progress(0.99, "正在封装 MP4 与音频…")
		_end_hold.start()


func _on_movie_completed() -> void:
	if _finishing or _token == 0:
		return
	var frame := _replay.snapshot()
	if frame != null and frame.completed():
		_finishing = true
		_job.report_progress(0.99, "正在封装 MP4 与音频…")
		_end_hold.start()
		return
	_replay.advance()


func _on_movie_failed(message: String) -> void:
	_fail_and_quit("回放渲染失败：%s" % message)


func _on_failed(error: RocoEdgeRuntimeError) -> void:
	var msg := error.message() if error != null else "未知回放错误"
	_fail_and_quit("回放加载失败：%s" % msg)


func _on_timeout() -> void:
	_fail_and_quit("后台导出超时")


func _finish_and_quit() -> void:
	_timeout_guard.stop()
	get_tree().quit(0)


func _fail_and_quit(message: String) -> void:
	_timeout_guard.stop()
	if _job != null:
		_job.report_failure(message)
	get_tree().quit(1)


func _process(_delta: float) -> void:
	_deferred_ui_images.advance_uploads()


func _exit_tree() -> void:
	_deferred_ui_images.detach_subtree(_battle)
	_binding.disconnect_all()
	if _host != null:
		_host.shutdown()
