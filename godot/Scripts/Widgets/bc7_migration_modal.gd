extends ColorRect
class_name RocoEdgeBc7MigrationModal

const LIGHT_THEME: Theme = preload("res://Themes/CombatInspectorDesktop.tres")
const DARK_THEME: Theme = preload("res://Themes/CombatInspectorDesktopDark.tres")
const LIGHT_SCRIM := Color(0.08, 0.12, 0.18, 0.36)
const DARK_SCRIM := Color(0.03, 0.05, 0.09, 0.56)

@onready var _poll_timer: Timer = $PollTimer
@onready var _status: Label = $Center/Card/Body/Status
@onready var _bar: ProgressBar = $Center/Card/Body/Bar
@onready var _bg_btn: Button = $Center/Card/Body/Actions/BackgroundBtn
@onready var _cancel_btn: Button = $Center/Card/Body/Actions/CancelBtn

var _host: Variant = null


func _ready() -> void:
	_poll_timer.timeout.connect(_on_poll_tick)
	_bg_btn.pressed.connect(close_without_cancel)
	_cancel_btn.pressed.connect(_on_cancel_pressed)
	visible = false


func set_dark_appearance(dark: bool) -> void:
	theme = DARK_THEME if dark else LIGHT_THEME
	color = DARK_SCRIM if dark else LIGHT_SCRIM


func _sync_appearance_from_host(host: Variant) -> void:
	if host == null or not host.has_method("tool_preferences"):
		return
	var prefs: RocoEdgeToolPreferences = host.tool_preferences()
	var choices: RocoEdgeToolChoices = prefs.choices() if prefs != null else null
	if choices != null:
		set_dark_appearance(choices.dark_appearance())


func begin_if_needed(host: Variant) -> bool:
	_host = host
	_sync_appearance_from_host(host)
	if host == null or not host.has_method("start_gaf_bc7_migration"):
		return false
	var total := int(host.start_gaf_bc7_migration())
	if total <= 0:
		close_without_cancel()
		return false
	_bar.max_value = float(total)
	_bar.value = 0.0
	_status.text = "正在将本地动画与特效缓存全量转换为 BC7，请稍等（优先背包与特效，0 / %d）…" % total
	visible = true
	_poll_timer.start()
	return true


func close_without_cancel() -> void:
	if is_node_ready():
		_poll_timer.stop()
	visible = false


func _on_poll_tick() -> void:
	if _host == null or not _host.has_method("gaf_bc7_migration_progress"):
		close_without_cancel()
		return
	var progress: PackedInt32Array = _host.gaf_bc7_migration_progress()
	if progress.size() < 3:
		close_without_cancel()
		return
	var active := progress[0] != 0
	var done := progress[1]
	var total := maxi(1, progress[2])
	_bar.max_value = float(total)
	_bar.value = float(clampi(done, 0, total))
	_status.text = "正在将本地动画与特效缓存全量转换为 BC7，请稍等（优先背包与特效，%d / %d）…" % [mini(done, total), total]
	if not active or done >= total:
		close_without_cancel()


func _on_cancel_pressed() -> void:
	if _host != null and _host.has_method("cancel_gaf_bc7_migration"):
		_host.cancel_gaf_bc7_migration()
	close_without_cancel()


func _exit_tree() -> void:
	if _poll_timer != null:
		_poll_timer.stop()
	_host = null
