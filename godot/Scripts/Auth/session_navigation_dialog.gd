extends Control
class_name RocoEdgeSessionNavigationDialog

## Confirmation belongs to the presentation; the host owns session teardown.
## One pending choice is shared by the mobile menu and desktop toolbar.
signal failed(message: String)

enum Action { SWITCH_SERVER, RELOGIN }

class PendingNavigation extends RefCounted:
	var action: Action
	var account: int
	var room: int
	var epoch: int
	func _init(value: Action, owner: int, server: int, session_epoch: int) -> void:
		action = value
		account = owner
		room = server
		epoch = session_epoch

@onready var _canvas: Control = $Canvas
@onready var _confirmation: RocoEdgeOfficialCommonAlert = $Canvas/Confirmation
# The runtime host is the same duck-typed presentation seam used by the shell.
var _host: Variant = null
var _pending: PendingNavigation
var _binding := RocoEdgeHostBinding.new()
var _game_binding := RocoEdgeHostBinding.new()
# Login-safe battle port: naming the stage script here would compile the whole
# battle graph into the entry.
var _game_view: RocoEdgeCombatStagePort = null

func _ready() -> void:
	_confirmation.confirmed.connect(_confirm)
	_confirmation.cancelled.connect(close)
	resized.connect(_fit_canvas)
	_fit_canvas()

func bind(host: Variant) -> void:
	_binding.disconnect_all()
	close()
	_host = host
	if host != null:
		_binding.connect_to(host, &"account_state_changed", _on_account_changed)

func bind_game_view(stage: RocoEdgeCombatStagePort) -> void:
	_game_binding.disconnect_all()
	_game_view = stage
	if stage != null: _game_binding.connect_to(stage, &"view_layout_changed", _fit_canvas)
	_fit_canvas()

func request(action: Action, owner_host: Variant) -> bool:
	if _host == null or _host != owner_host: return false
	if _pending != null: return true
	if not has_live_battle(_host): return submit(_host, action)
	_pending = PendingNavigation.new(action, int(_host.account_uin()), int(_host.account_session_room()), int(_host.presentation_epoch()))
	var label := "换服" if action == Action.SWITCH_SERVER else "重登"
	visible = true
	_confirmation.open_message("确认%s" % label, "当前正在战斗，是否继续%s？" % label, true)
	(_confirmation.get_node("Okay") as BaseButton).grab_focus()
	return true

func close() -> void:
	_pending = null
	visible = false
	if _confirmation != null: _confirmation.close()


func back() -> bool:
	if not is_visible_in_tree():
		return false
	close()
	return true

func _confirm() -> void:
	var pending := _pending
	var current: bool = pending != null and _host != null and _host.account_session_online() \
		and int(_host.account_uin()) == pending.account and int(_host.account_session_room()) == pending.room \
		and int(_host.presentation_epoch()) == pending.epoch
	close()
	if not current: return
	if not submit(_host, pending.action):
		failed.emit("暂时无法切换服务器，请稍后重试。" if pending.action == Action.SWITCH_SERVER else "暂时无法返回登录界面，请稍后重试。")

func _on_account_changed() -> void:
	if _pending == null: return
	if _host == null or not _host.account_session_online() \
		or int(_host.account_uin()) != _pending.account or int(_host.account_session_room()) != _pending.room \
		or int(_host.presentation_epoch()) != _pending.epoch:
		close()

func _fit_canvas() -> void:
	if is_instance_valid(_game_view) and _game_view.is_node_ready():
		var transform: Transform2D = get_global_transform_with_canvas().affine_inverse() * _game_view.game_view_transform()
		_canvas.position = transform.origin
		_canvas.scale = Vector2(transform.x.length(), transform.y.length())
	else:
		RocoEdgeDesignCanvas.fit(_canvas, size)

func _exit_tree() -> void:
	bind(null)
	_game_binding.disconnect_all()
	_game_view = null

static func has_live_battle(host: Variant) -> bool:
	if host == null or not host.account_session_online(): return false
	# Only the host's online combat projection is authoritative. A replay's
	# stage, inspector, playback phase or an automation busy flag is not a fight.
	var snapshot: RocoEdgeCombatReadSnapshot = host.combat_snapshot()
	return snapshot != null and RocoEdgeCombatClient.phase_is_active(snapshot.status().phase().kind())

static func submit(host: Variant, action: Action) -> bool:
	if host == null: return false
	match action:
		Action.SWITCH_SERVER: return host.destroy_session()
		Action.RELOGIN: return host.clear_auth_session()
	return false
