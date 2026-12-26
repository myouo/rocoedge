extends RefCounted
class_name RocoEdgeCombatRolePreviews

## The stage's role portrait/rating requests. A live or replay source identifies
## a (my uin, rival uin) key; each key starts at most one own preview, one rival
## preview and one rival rating request, and every receipt is checked against
## the current replay frame before it reaches the loading, result or HUD views.

class RolePreviewRequest:
	var uin: int
	var ticket: Variant  # dynamic: duck-typed host ticket object.
	var replay_token: int
	func _init(request_uin: int, request_ticket: Variant, token: int) -> void:
		uin = request_uin
		ticket = request_ticket
		replay_token = token

var _host: Variant = null
var _client: RocoEdgeCombatClient
var _replay_client: RocoEdgeReplayClient
var _loading: RocoEdgeCombatLoading
var _result_panel: RocoEdgeCombatResultPanel
var _original_hud: RocoEdgeCombatHudDetails
var _role_preview_key := ""
var _own_role_preview_request: RolePreviewRequest
var _rival_role_preview_request: RolePreviewRequest
var _rival_rating_request: RolePreviewRequest


func bind(
	host: Variant,
	client: RocoEdgeCombatClient,
	replay_client: RocoEdgeReplayClient,
	loading: RocoEdgeCombatLoading,
	result_panel: RocoEdgeCombatResultPanel,
	original_hud: RocoEdgeCombatHudDetails
) -> void:
	_host = host
	_client = client
	_replay_client = replay_client
	_loading = loading
	_result_panel = result_panel
	_original_hud = original_hud


func release() -> void:
	clear()
	_host = null
	_client = null
	_replay_client = null
	_loading = null
	_result_panel = null
	_original_hud = null


## Forget the current key and every in-flight receipt. The view widgets are
## cleared by the caller because the same reset also runs after they unbind.
func clear() -> void:
	_clear_requests()
	_role_preview_key = ""


func sync_live(view: RocoEdgeCombatReadView, phase: int, last_phase: int) -> void:
	if _host == null or not _host.has_method("query_role_preview"): return
	if phase in [RocoEdgeCombatPhase.IDLE, RocoEdgeCombatPhase.ABORTED]:
		clear()
		_clear_views()
		return
	if phase in [RocoEdgeCombatPhase.WAITING_START_REPLY, RocoEdgeCombatPhase.WAITING_FRONTEND_READY] and last_phase in [-1, RocoEdgeCombatPhase.IDLE, RocoEdgeCombatPhase.FINISHED, RocoEdgeCombatPhase.ABORTED]:
		clear()
		_clear_views()
	var current := _client.snapshot()
	var rival_is_player := current != null and current.known_player_opponent()
	var my_uin := view.my_side.uin if view != null and view.my_side != null else 0
	var rival_uin := view.rival_side.uin if view != null and view.rival_side != null else 0
	if my_uin <= 0: return
	if not rival_is_player: rival_uin = 0
	_load_pair(my_uin, rival_uin, "%d:%d" % [my_uin, rival_uin])


func sync_replay(frame: RocoEdgeReplayStageView) -> void:
	if frame == null or _host == null or not _host.has_method("query_role_preview"): return
	var mirrored := frame.mirrored()
	var my_is_player := frame.known_player_opponent() if mirrored else true
	var rival_is_player := true if mirrored else frame.known_player_opponent()
	var my_uin := frame.own_side().uin() if my_is_player else 0
	var rival_uin := frame.rival_side().uin() if rival_is_player else 0
	_load_pair(my_uin, rival_uin, "replay:%d:%d:%d:%d" % [frame.token(), my_uin, rival_uin, 1 if mirrored else 0])


func on_ready(request_id: int, own: bool, uin: int, detail: RocoEdgeRoleDetail) -> void:
	var request := _request(own)
	if not _request_is_current(request) or request.ticket.request_id() != request_id or request.uin != uin: return
	_set_request(own, null)
	_loading.show_role_preview(own, detail)
	_result_panel.show_role_preview(own, detail)
	_original_hud.show_role_preview(own, detail)


func on_failed(request_id: int, operation: int, _error: RocoEdgeRuntimeError) -> void:
	if operation not in [RocoEdgeRequestOperation.ROLE_PREVIEW_MY, RocoEdgeRequestOperation.ROLE_PREVIEW_RIVAL]: return
	var own := operation == RocoEdgeRequestOperation.ROLE_PREVIEW_MY
	var request := _request(own)
	if _request_is_current(request) and request.ticket.request_id() == request_id:
		_set_request(own, null)
		_loading.show_role_unavailable(own, "角色形象加载失败")
		_result_panel.show_role_unavailable(own, "角色形象加载失败")
		_original_hud.show_role_unavailable(own, "角色形象加载失败")


func on_rating_ready(request_id: int, own: bool, uin: int, rating: RocoEdgeObservedPlayerRating) -> void:
	if own: return
	var request := _rival_rating_request
	if not _request_is_current(request) or request.ticket.request_id() != request_id or request.uin != uin: return
	_rival_rating_request = null
	_loading.show_player_rating(false, rating, false)
	_original_hud.show_player_rating(false, rating, false)


func _load_pair(my_uin: int, rival_uin: int, key: String) -> void:
	if key == _role_preview_key: return
	_role_preview_key = key
	_clear_requests()
	_clear_views()
	for own: bool in [true, false]:
		var uin := my_uin if own else rival_uin
		if uin <= 0: continue
		if _replay_client != null:
			var frame := _replay_client.snapshot()
			var appearance := frame.recorded_appearance(own) if frame != null else null
			if appearance != null:
				_loading.show_recorded_role(own, appearance)
				_result_panel.show_recorded_role(own, appearance)
				_original_hud.show_recorded_role(own, appearance)
				continue
		if _host.has_method("cached_role_preview"):
			var cached: RocoEdgeRoleDetail = _host.cached_role_preview(uin)
			if cached != null:
				_loading.show_role_preview(own, cached)
				_result_panel.show_role_preview(own, cached)
				_original_hud.show_role_preview(own, cached)
				continue
		if _replay_client != null and _host.has_method("account_session_online") and not _host.account_session_online():
			var message := "录制未保存角色形象"
			_loading.show_role_unavailable(own, message)
			_result_panel.show_role_unavailable(own, message)
			_original_hud.show_role_unavailable(own, message)
			continue
		_loading.show_role_unavailable(own, "正在加载角色形象…")
		_result_panel.show_role_unavailable(own, "正在加载角色形象…")
		var ticket: Variant = _host.query_role_preview(own, uin) # Duck-typed host seam.
		if ticket != null:
			var replay_token := -1
			if _replay_client != null:
				var frame := _replay_client.snapshot()
				if frame != null: replay_token = frame.token()
			_set_request(own, RolePreviewRequest.new(uin, ticket, replay_token))
		else:
			_loading.show_role_unavailable(own, "角色形象暂时不可用")
			_result_panel.show_role_unavailable(own, "角色形象暂时不可用")
	if rival_uin > 0 and _host != null and _host.has_method("query_player_rating"):
		var rating_ticket: Variant = _host.query_player_rating(false, rival_uin, 0) # Duck-typed host seam.
		if rating_ticket != null:
			var rating_replay_token := -1
			if _replay_client != null:
				var frame := _replay_client.snapshot()
				if frame != null: rating_replay_token = frame.token()
			_rival_rating_request = RolePreviewRequest.new(rival_uin, rating_ticket, rating_replay_token)


func _clear_requests() -> void:
	_own_role_preview_request = null
	_rival_role_preview_request = null
	_rival_rating_request = null


func _request(own: bool) -> RolePreviewRequest:
	return _own_role_preview_request if own else _rival_role_preview_request


func _set_request(own: bool, request: RolePreviewRequest) -> void:
	if own:
		_own_role_preview_request = request
	else:
		_rival_role_preview_request = request


func _request_is_current(request: RolePreviewRequest) -> bool:
	if request == null: return false
	if _replay_client == null: return request.replay_token < 0
	var frame := _replay_client.snapshot()
	return frame != null and request.replay_token == frame.token()


func _clear_views() -> void:
	_loading.clear_role_previews()
	_result_panel.clear_role_previews()
	_original_hud.clear_role_previews()
