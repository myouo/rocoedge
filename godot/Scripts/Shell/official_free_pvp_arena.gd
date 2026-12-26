extends Control
class_name RocoEdgeOfficialFreePvpArena

signal challenge_requested(uin: int, nickname: String)
signal refresh_requested
signal snapshot_requested
signal back_requested

const PAGE_SIZE := 6
var _players: Array[RocoEdgeFreePvpPlayer] = []
var _page := 0
var _busy := false
var _polling_enabled := false
@onready var _presence_timer: Timer = $PresenceRefreshTimer

func _ready() -> void:
	$Back.pressed.connect(func() -> void: back_requested.emit())
	$Refresh.pressed.connect(func() -> void: refresh_requested.emit())
	_presence_timer.timeout.connect(func() -> void: snapshot_requested.emit())
	visibility_changed.connect(_sync_polling)
	$Previous.pressed.connect(func() -> void: _set_page(_page - 1))
	$Next.pressed.connect(func() -> void: _set_page(_page + 1))
	for index in range(PAGE_SIZE):
		var row := get_node("PlayerRow%d" % index)
		row.get_node("Pk").pressed.connect(_challenge_row.bind(index))
	_render()
	_sync_polling()

func set_polling(enabled: bool) -> void:
	_polling_enabled = enabled
	_sync_polling()

func _sync_polling() -> void:
	if not is_node_ready():
		return
	if _polling_enabled and is_visible_in_tree():
		if _presence_timer.is_stopped():
			_presence_timer.start()
	elif not _presence_timer.is_stopped():
		_presence_timer.stop()

func _exit_tree() -> void:
	_polling_enabled = false
	if is_instance_valid(_presence_timer) and not _presence_timer.is_stopped():
		_presence_timer.stop()

func show_waiting() -> void:
	$Status.text = "正在进入绿野擂台…"
	_players.clear()
	_page = 0
	_render()

func show_players(room_id: int, players: Array[RocoEdgeFreePvpPlayer]) -> void:
	_players = players
	_page = mini(_page, maxi(0, (players.size() - 1) / PAGE_SIZE))
	$Status.text = "房间 %d · 当前场景玩家：%d" % [room_id, players.size()] if not players.is_empty() else "房间 %d · 暂无其他玩家，正在同步" % room_id
	_render()

func show_error(message: String) -> void:
	$Status.text = message

func set_busy(busy: bool) -> void:
	_busy = busy
	_render()

func _set_page(page: int) -> void:
	_page = clampi(page, 0, maxi(0, (_players.size() - 1) / PAGE_SIZE))
	_render()

func _challenge_row(index: int) -> void:
	var position := _page * PAGE_SIZE + index
	if _busy or position >= _players.size():
		return
	var player := _players[position]
	if not player.in_combat():
		challenge_requested.emit(player.uin(), player.nickname())

func _render() -> void:
	var page_count := maxi(1, ceili(float(_players.size()) / PAGE_SIZE))
	$Page.text = "%d / %d" % [_page + 1, page_count]
	RocoEdgeOfficialTextureButton.set_disabled_state($Previous, _page == 0)
	RocoEdgeOfficialTextureButton.set_disabled_state($Next, _page + 1 >= page_count)
	RocoEdgeOfficialTextureButton.set_disabled_state($Refresh, _busy)
	for index in range(PAGE_SIZE):
		var row: Control = get_node("PlayerRow%d" % index)
		var position := _page * PAGE_SIZE + index
		row.visible = position < _players.size()
		if not row.visible:
			continue
		var player := _players[position]
		row.get_node("Name").text = "%s  Lv.%d" % [player.nickname(), player.level()]
		row.get_node("Name").tooltip_text = row.get_node("Name").text
		var in_combat := player.in_combat()
		row.get_node("PkStatus").text = "PK 状态：战斗中" if in_combat else "PK 状态：未在战斗"
		var button: Button = row.get_node("Pk")
		RocoEdgeOfficialTextureButton.set_disabled_state(button, _busy or in_combat)
		button.text = "战斗中" if in_combat else "PK"
