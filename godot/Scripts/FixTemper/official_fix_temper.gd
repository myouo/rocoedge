extends Control
class_name RocoEdgeOfficialFixTemper

## The official FixTemper (改性格) window, projected from the archived prefabs.
##
## The scene owns every node and every piece of archived art. This script binds
## the typed host results and toggles `visible`, `text` and the authored state
## layers. It never creates, reparents or draws a node.
##
## The four server steps are the same ones the H5 client uses:
##   * `cmd=2` lists the species that currently **cannot** be amended;
##   * `cmd=0` lists the pets that can be;
##   * `cmd=1&type=0` performs a random amendment;
##   * `cmd=1&type=1&personality=N` performs a specified one.
## The wire crate calls the first list "eligible"; the client's own check is
## `!contains(id)`, so this window treats it as the restriction list.

signal dismissed
signal amended(spirit_id: int, catch_time: int, personality: int, personality_name: String)
## An amendment failed after the request may have reached the server. The bag
## re-reads once instead of the window replaying the mutation.
signal reload_requested

const BAN_PAGE_SIZE := 12
const INTRO_PAGE_COUNT := 6
const PERSONALITY_COUNT := 25


class PersonalitySlot:
	var root: Control
	var button: RocoEdgeOfficialTextureButton
	var selected_art: TextureRect
	var current_art: TextureRect


class CandidateSlot:
	var root: Control
	var hit: Button
	var icon: RocoEdgeOfficialRemoteImage
	var name_label: Label
	var level_label: Label
	var prs_label: Label
	var selected_art: TextureRect


class BanSlot:
	var root: Control
	var icon: RocoEdgeOfficialRemoteImage
	var name_label: Label


var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _catalog: RocoEdgeOfficialCatalog
var _spirit_id := 0
var _catch_time := 0
var _level := 0
var _personality := 1
var _selected_personality := -1
var _candidate_index := -1
var _candidates: Array[RocoEdgeAmendNatureCandidate] = []
var _restricted: RocoEdgeAmendNatureRestrictedSpiritIds = null
var _ban_page := 0
var _intro_page := 0
var _amend_pending := false
var _candidates_pending := false
var _vip_prompt_pending := false
var _awaiting_charge_url := false
var _qualification_retry_pending := false
var _qualification_waiting := false
var _candidates_intent_pending := false
var _last_account_identity := ""

var _cp_slots: Array[PersonalitySlot] = []
var _candidate_slots: Array[CandidateSlot] = []
var _ban_slots: Array[BanSlot] = []
var _intro_pages: Array[Control] = []

@onready var _full: Control = $Full
@onready var _alert: RocoEdgeOfficialCommonAlert = $Alert
@onready var _preview: RocoEdgeOfficialPetPreview = $Full/ctlSp/PetPreview
@onready var _introduce: Control = $Full/ctlIntroduce
@onready var _over: Control = $Full/ctlOver
@onready var _choose: Control = $Full/ctlChoose
@onready var _rand: Control = $Full/ctlRand
@onready var _cp: Control = $Full/ctlCP
@onready var _ban: Control = $Full/ctlBan

@onready var _rand_caption: Label = $Full/ctlRand/txtPer
@onready var _over_before: Label = $Full/ctlOver/txtPer
@onready var _over_after: Label = $Full/ctlOver/txtNext
@onready var _intro_caption: Label = $Full/ctlIntroduce/txtPage
@onready var _ban_caption: Label = $Full/ctlBan/txtPage
@onready var _intro_bg1: Control = $Full/ctlIntroduce/bg1
@onready var _intro_bg2: Control = $Full/ctlIntroduce/bg2

@onready var _rand_button: RocoEdgeOfficialTextureButton = $Full/ctlRand/btnRand
@onready var _choose_button: RocoEdgeOfficialTextureButton = $Full/ctlCP/btnCP
@onready var _choose_submit: RocoEdgeOfficialTextureButton = $Full/ctlChoose/btnSubmit_chooseSP
@onready var _ban_previous: RocoEdgeOfficialTextureButton = $Full/ctlBan/btnUp
@onready var _ban_next: RocoEdgeOfficialTextureButton = $Full/ctlBan/btnDown
@onready var _intro_previous: RocoEdgeOfficialTextureButton = $Full/ctlIntroduce/btnUp1
@onready var _intro_next: RocoEdgeOfficialTextureButton = $Full/ctlIntroduce/btnDown1


func _ready() -> void:
	_build_slots()
	_full.visible = false
	visible = false
	_preview.configure_placement(RocoEdgeOfficialPetPreview.Placement.FIX_TEMPER)
	_preview.load_failed.connect(func(message: String) -> void:
		if visible:
			_alert.open_message("", message, false))
	_alert.confirmed.connect(_on_alert_confirmed)
	_alert.cancelled.connect(_on_alert_cancelled)
	(_full.get_node("btnToBan") as BaseButton).pressed.connect(_show_ban)
	(_full.get_node("btnToCS") as BaseButton).pressed.connect(_request_candidates)
	(_full.get_node("btnToRand") as BaseButton).pressed.connect(_show_rand)
	(_full.get_node("btnToCP") as BaseButton).pressed.connect(_show_cp)
	(_full.get_node("btnShowIntroduce") as BaseButton).pressed.connect(_show_introduce)
	var close_paths: Array[String] = ["btnClose"]
	for path: String in close_paths:
		var close := _full.get_node_or_null(path) as BaseButton
		if close != null:
			close.pressed.connect(_close_top)
	(_rand.get_node("btnClose") as BaseButton).pressed.connect(_close_top)
	(_over.get_node("btnClose") as BaseButton).pressed.connect(_close_top)
	(_introduce.get_node("btnClose") as BaseButton).pressed.connect(_close_top)
	(_cp.get_node("btnClose") as BaseButton).pressed.connect(_close_top)
	(_ban.get_node("btnClose") as BaseButton).pressed.connect(_close_top)
	(_choose.get_node("btnClose_chooseSP") as BaseButton).pressed.connect(func() -> void: _choose.visible = false)
	_rand_button.pressed.connect(_submit_random)
	_choose_button.pressed.connect(_submit_personality)
	_choose_submit.pressed.connect(_submit_candidate)
	_ban_previous.pressed.connect(func() -> void: _turn_ban(-1))
	_ban_next.pressed.connect(func() -> void: _turn_ban(1))
	_intro_previous.pressed.connect(func() -> void: _turn_intro(-1))
	_intro_next.pressed.connect(func() -> void: _turn_intro(1))
	_sync_buttons()


func _build_slots() -> void:
	for index in range(PERSONALITY_COUNT):
		var root := _cp.get_node("ctlIcn%d" % index) as Control
		var slot := PersonalitySlot.new()
		slot.root = root
		slot.button = root.get_node("btnCho") as RocoEdgeOfficialTextureButton
		slot.selected_art = root.get_node("img_temper2") as TextureRect
		slot.current_art = root.get_node("img_temper3") as TextureRect
		slot.button.pressed.connect(_select_personality.bind(index))
		_cp_slots.append(slot)
	for index in range(6):
		var root := _choose.get_node("ctlSp%d" % index) as Control
		var slot := CandidateSlot.new()
		slot.root = root
		slot.hit = root.get_node("Hit") as Button
		slot.icon = root.get_node("container/Icon") as RocoEdgeOfficialRemoteImage
		slot.name_label = root.get_node("txtName") as Label
		slot.level_label = root.get_node("txtLevel") as Label
		slot.prs_label = root.get_node("txtPRS") as Label
		slot.selected_art = root.get_node("ctlSelected") as TextureRect
		slot.hit.pressed.connect(_select_candidate.bind(index))
		_candidate_slots.append(slot)
	for index in range(BAN_PAGE_SIZE):
		var root := _ban.get_node("p%d" % index) as Control
		var slot := BanSlot.new()
		slot.root = root
		slot.icon = root.get_node("ctn/Icon") as RocoEdgeOfficialRemoteImage
		slot.name_label = root.get_node("txtName") as Label
		_ban_slots.append(slot)
	for index in range(1, INTRO_PAGE_COUNT + 1):
		_intro_pages.append(_introduce.get_node("node%d" % index) as Control)


func bind(runtime_host: Variant, catalog: RocoEdgeOfficialCatalog) -> void:
	if _host == runtime_host and _catalog == catalog:
		return
	_binding.disconnect_all()
	_host = runtime_host
	_catalog = catalog
	_preview.bind(runtime_host, catalog)
	for slot: CandidateSlot in _candidate_slots:
		slot.icon.bind(runtime_host)
	for slot: BanSlot in _ban_slots:
		slot.icon.bind(runtime_host)
	_qualification_retry_pending = false
	_qualification_waiting = false
	_candidates_intent_pending = false
	_last_account_identity = _account_identity()
	if _host == null:
		return
	_binding.connect_to(_host, &"fix_temper_restricted_ready", _on_restricted_ready)
	_binding.connect_to(_host, &"fix_temper_candidates_ready", _on_candidates_ready)
	_binding.connect_to(_host, &"fix_temper_amended", _on_amended)
	_binding.connect_to(_host, &"pet_command_failed", _on_command_failed)
	_binding.connect_to(_host, &"session_command_failed", _on_command_failed)
	_binding.connect_to(_host, &"shop_recharge_url_ready", _on_charge_url_ready)
	_binding.connect_to(_host, &"account_state_changed", _on_account_state_changed, CONNECT_DEFERRED)


func _on_account_state_changed() -> void:
	if _host == null:
		on_session_disconnected()
		return
	var identity := _account_identity()
	if identity != _last_account_identity:
		_last_account_identity = identity
		on_session_disconnected()
		close()
		return
	if _host.has_method("account_session_online") and not bool(_host.account_session_online()):
		on_session_disconnected()
		return
	_refresh_qualification_prompt()


func _account_identity() -> String:
	if _host == null:
		return ""
	if not _host.has_method("account_uin") or not _host.has_method("account_session_room") or not _host.has_method("account_session_online"):
		return ""
	return "%d:%d:%d" % [int(_host.account_uin()), int(_host.account_session_room()), int(_host.account_session_online())]


func on_session_disconnected() -> void:
	_amend_pending = false
	_candidates_pending = false
	_vip_prompt_pending = false
	_awaiting_charge_url = false
	_qualification_retry_pending = false
	_qualification_waiting = false
	_candidates_intent_pending = false
	_sync_buttons()


func back() -> bool:
	if _alert != null and _alert.back():
		return true
	var views: Array[Control] = [_cp, _rand, _over, _introduce, _ban, _choose]
	for view: Control in views:
		if view != null and view.visible:
			view.visible = false
			return true
	return false


## Open on one bag pet.  `prs` is the one-based personality id the bag already
## holds; the list query below still refreshes the restriction list.
func open(pet: RocoEdgeSpirit) -> void:
	if pet == null:
		return
	_open_identity(int(pet.id()), int(pet.caught_time()), int(pet.level()), int(pet.temper()))


## The bag supplies a spirit, but the window itself only needs its four facts.
## Keeping that projection separate lets a host-less showcase open the same
## authored state without inventing a second pet record.
func _open_identity(spirit_id: int, catch_time: int, level: int, personality: int) -> void:
	_last_account_identity = _account_identity()
	_spirit_id = spirit_id
	_catch_time = catch_time
	_level = level
	_personality = maxi(1, personality)
	_selected_personality = -1
	_candidate_index = -1
	_candidates.clear()
	_ban_page = 0
	_intro_page = 0
	_amend_pending = false
	_candidates_pending = false
	_vip_prompt_pending = false
	_awaiting_charge_url = false
	_qualification_retry_pending = false
	_qualification_waiting = false
	_candidates_intent_pending = false
	_restricted = _host.fix_temper_restricted_snapshot() if _host != null else null
	_hide_subviews()
	visible = true
	_full.visible = true
	_alert.close()
	_render_restricted()
	_load_preview()
	_sync_buttons()
	if _host != null and not bool(_host.fix_temper_restricted_known()):
		_request_restricted()


func _exit_tree() -> void:
	_binding.disconnect_all()
	_preview.bind(null, _catalog)
	for slot: CandidateSlot in _candidate_slots:
		slot.icon.bind(null)
	for slot: BanSlot in _ban_slots:
		slot.icon.bind(null)
	_awaiting_charge_url = false
	_host = null


func close() -> void:
	if not visible:
		return
	visible = false
	_full.visible = false
	_vip_prompt_pending = false
	_awaiting_charge_url = false
	_qualification_retry_pending = false
	_qualification_waiting = false
	_candidates_intent_pending = false
	_hide_subviews()
	_alert.close()
	_preview.show_pet(0)
	_preview.visible = false
	dismissed.emit()


func _hide_subviews() -> void:
	_introduce.visible = false
	_over.visible = false
	_choose.visible = false
	_rand.visible = false
	_cp.visible = false
	_ban.visible = false


func _close_top() -> void:
	var views: Array[Control] = [_cp, _rand, _over, _introduce, _ban, _choose]
	for view: Control in views:
		if view.visible:
			view.visible = false
			return
	close()


# --- the main actions -------------------------------------------------------

func _show_ban() -> void:
	_hide_subviews()
	_ban.visible = true
	_ban_page = 0
	_render_ban()


func _show_rand() -> void:
	if _spirit_id <= 0:
		_alert.open_message("", "请先放入宠物！", false)
		return
	_hide_subviews()
	_rand.visible = true
	_rand_caption.text = _temperament_name(_personality)
	_sync_buttons()


func _show_cp() -> void:
	if _spirit_id <= 0:
		_alert.open_message("", "请先放入宠物！", false)
		return
	_hide_subviews()
	for index in range(PERSONALITY_COUNT):
		_set_personality_state(index, 1)
	if _personality >= 1 and _personality <= PERSONALITY_COUNT:
		_set_personality_state(_personality - 1, 3)
	_selected_personality = -1
	_cp.visible = true
	_sync_buttons()


func _show_introduce() -> void:
	_hide_subviews()
	_introduce.visible = true
	_intro_page = 0
	_render_introduce()


func _request_candidates() -> void:
	if not _require_vip():
		return
	if _host == null or _candidates_pending or _amend_pending:
		return
	if bool(_host.pending_operation(RocoEdgeRequestOperation.FIX_TEMPER_CANDIDATES)):
		return
	_candidates_pending = bool(_host.fix_temper_query_candidates())
	if not _candidates_pending:
		_alert.open_message("", "宠物名单请求未能发出，请检查连接后重试。", false)
	_sync_buttons()


# --- random / specified amendment ------------------------------------------

func _submit_random() -> void:
	if _amend_pending or _spirit_id <= 0:
		return
	_amend_pending = bool(_host != null and _host.fix_temper_random(_spirit_id, _catch_time))
	if not _amend_pending:
		_alert.open_message("", "修改请求未能发出，请检查连接后重试。", false)
	_sync_buttons()


func _submit_personality() -> void:
	if _amend_pending or _spirit_id <= 0:
		return
	if _selected_personality < 0:
		_alert.open_message("", "请先选择一种性格！", false)
		return
	_amend_pending = bool(_host != null and _host.fix_temper_choose(
		_spirit_id, _catch_time, _selected_personality + 1))
	if not _amend_pending:
		_alert.open_message("", "修改请求未能发出，请检查连接后重试。", false)
	_sync_buttons()


func _select_personality(index: int) -> void:
	if index < 0 or index >= PERSONALITY_COUNT or _amend_pending:
		return
	if index == _personality - 1:
		return
	if _selected_personality >= 0 and _selected_personality != index:
		_set_personality_state(_selected_personality, 1)
	_selected_personality = index
	_set_personality_state(index, 2)
	_sync_buttons()


func _set_personality_state(index: int, state: int) -> void:
	if index < 0 or index >= _cp_slots.size():
		return
	var slot := _cp_slots[index]
	slot.selected_art.visible = state == 2
	slot.current_art.visible = state == 3


# --- candidate list ---------------------------------------------------------

func _on_candidates_ready(_id: int, candidates: RocoEdgeAmendNatureCandidates) -> void:
	_candidates_pending = false
	_candidates.clear()
	for candidate: RocoEdgeAmendNatureCandidate in candidates.items():
		_candidates.append(candidate)
	_candidate_index = -1
	if visible:
		_hide_subviews()
		_choose.visible = true
		_render_candidates()
	_sync_buttons()


func _render_candidates() -> void:
	for index in range(_candidate_slots.size()):
		var slot := _candidate_slots[index]
		var candidate: RocoEdgeAmendNatureCandidate = _candidates[index] if index < _candidates.size() else null
		slot.root.visible = true
		slot.selected_art.visible = false
		slot.hit.disabled = candidate == null
		if candidate == null:
			slot.icon.visible = false
			slot.icon.show_local(null)
			slot.name_label.text = ""
			slot.level_label.text = ""
			slot.prs_label.text = ""
			continue
		slot.icon.visible = true
		slot.icon.load_spirit_icon(int(candidate.spirit_id()))
		slot.name_label.text = _pet_name(int(candidate.spirit_id()))
		slot.level_label.text = "LV:%d" % int(candidate.level())
		slot.prs_label.text = "性格：" + _temperament_name(int(candidate.personality()))


func _select_candidate(index: int) -> void:
	if index < 0 or index >= _candidates.size():
		return
	if _candidate_index >= 0 and _candidate_index < _candidate_slots.size():
		_candidate_slots[_candidate_index].selected_art.visible = false
	_candidate_index = index
	_candidate_slots[index].selected_art.visible = true
	_sync_buttons()


func _submit_candidate() -> void:
	if _candidate_index < 0 or _candidate_index >= _candidates.size():
		_alert.open_message("", "请选择一只宠物！", false)
		return
	var candidate := _candidates[_candidate_index]
	_spirit_id = int(candidate.spirit_id())
	_catch_time = int(candidate.catch_time())
	_level = int(candidate.level())
	_personality = maxi(1, int(candidate.personality()))
	_choose.visible = false
	_load_preview()
	_sync_buttons()


# --- restriction list -------------------------------------------------------

func _request_restricted() -> void:
	if _host == null:
		return
	if bool(_host.pending_operation(RocoEdgeRequestOperation.FIX_TEMPER_RESTRICTED)):
		return
	if not bool(_host.fix_temper_query_restricted()):
		_alert.open_message("", "不可修正名单暂时无法读取，请稍后重试。", false)


func _on_restricted_ready(_id: int, restricted: RocoEdgeAmendNatureRestrictedSpiritIds) -> void:
	_restricted = restricted
	_render_restricted()


func _render_restricted() -> void:
	if _ban.visible:
		_render_ban()


func _render_ban() -> void:
	var count := int(_restricted.count()) if _restricted != null else 0
	var pages := maxi(1, int((count + BAN_PAGE_SIZE - 1) / float(BAN_PAGE_SIZE)))
	_ban_page = clampi(_ban_page, 0, pages - 1)
	_ban_caption.text = "%d/%d" % [_ban_page + 1, pages]
	var ids: PackedInt32Array = _restricted.ids() if _restricted != null else PackedInt32Array()
	for index in range(BAN_PAGE_SIZE):
		var slot := _ban_slots[index]
		var slot_index := _ban_page * BAN_PAGE_SIZE + index
		if slot_index < ids.size():
			var spirit_id := int(ids[slot_index])
			slot.root.visible = true
			slot.icon.visible = true
			slot.icon.load_spirit_icon(spirit_id)
			slot.name_label.text = _pet_name(spirit_id)
		else:
			slot.root.visible = false
			slot.icon.show_local(null)
			slot.name_label.text = ""
	RocoEdgeOfficialTextureButton.set_disabled_state(_ban_previous, _ban_page <= 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(_ban_next, _ban_page >= pages - 1)


func _turn_ban(delta: int) -> void:
	_ban_page += delta
	_render_ban()


# --- rules pages ------------------------------------------------------------

func _render_introduce() -> void:
	_intro_page = clampi(_intro_page, 0, INTRO_PAGE_COUNT - 1)
	_intro_caption.text = "%d/%d" % [_intro_page + 1, INTRO_PAGE_COUNT]
	for index in range(_intro_pages.size()):
		_intro_pages[index].visible = index == _intro_page
	_intro_bg1.visible = _intro_page < INTRO_PAGE_COUNT - 1
	_intro_bg2.visible = _intro_page == INTRO_PAGE_COUNT - 1
	RocoEdgeOfficialTextureButton.set_disabled_state(_intro_previous, _intro_page <= 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(_intro_next, _intro_page >= INTRO_PAGE_COUNT - 1)


func _turn_intro(delta: int) -> void:
	_intro_page += delta
	_render_introduce()


# --- results and failures ---------------------------------------------------

func _on_amended(
	_id: int, spirit_id: int, catch_time: int, result: RocoEdgeAmendNatureResult
) -> void:
	_amend_pending = false
	var before := _personality
	_personality = int(result.personality())
	if visible:
		_rand.visible = false
		_cp.visible = false
		_over.visible = true
		_over_before.text = _temperament_name(before)
		_over_after.text = str(result.personality_name())
	if _host != null:
		_host.query_wallet_balances()
	# A reply that arrives after the window closed still settles a real
	# mutation, so the bag must reconcile it.
	amended.emit(spirit_id, catch_time, _personality, str(result.personality_name()))
	_sync_buttons()


func _on_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if operation == RocoEdgeRequestOperation.FIX_TEMPER_CANDIDATES:
		_candidates_pending = false
		_alert.open_message("", message, false)
	elif operation == RocoEdgeRequestOperation.FIX_TEMPER_AMEND:
		_amend_pending = false
		# The mutation may have committed; the bag re-reads instead of the window
		# offering a replay.
		_alert.open_message("", message, false)
		reload_requested.emit()
	elif operation == RocoEdgeRequestOperation.FIX_TEMPER_RESTRICTED:
		_alert.open_message("", message, false)
	elif operation == RocoEdgeRequestOperation.SHOP_VIP_RECHARGE_URL:
		_awaiting_charge_url = false
		_alert.open_message("", message, false)
	_sync_buttons()


func _sync_buttons() -> void:
	RocoEdgeOfficialTextureButton.set_disabled_state(
		_rand_button, _amend_pending or _spirit_id <= 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(
		_choose_button, _amend_pending or _selected_personality < 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(
		_choose_submit, _candidates_pending or _candidate_index < 0)


# --- VIP gate ---------------------------------------------------------------

func _require_vip() -> bool:
	if _host == null:
		_alert.open_message("", "尚未连接游戏服务器。", false)
		return false
	var qualification: RocoEdgeRoleQualification = _host.account_role_qualification()
	if qualification == null:
		push_warning("Runtime host did not return role qualification")
		_show_qualification_error("角色资格暂时无法读取，请重试。", true)
		return false
	match int(qualification.state()):
		RocoEdgeRoleQualification.AVAILABLE:
			var available: RocoEdgeRoleQualificationAvailable = qualification.available()
			if available == null:
				push_warning("Role qualification is available without its payload")
				_show_qualification_error("角色资格状态异常，请重试。", true)
				return false
			if bool(available.is_vip()):
				_qualification_waiting = false
				_qualification_retry_pending = false
				_candidates_intent_pending = false
				return true
			_qualification_retry_pending = false
			_qualification_waiting = false
			_candidates_intent_pending = false
			_vip_prompt_pending = true
			_alert.open_message("", "修正性格仅限VIP使用。\n是否前往开通VIP？", true)
			return false
		RocoEdgeRoleQualification.UNREAD:
			_begin_candidates_after_qualification()
			if not bool(_host.query_role_detail()):
				_show_qualification_error("角色资格读取未能发出，请检查连接后重试。", true)
				return false
			_show_qualification_loading()
			return false
		RocoEdgeRoleQualification.LOADING:
			_begin_candidates_after_qualification()
			_show_qualification_loading()
			return false
		RocoEdgeRoleQualification.UNAVAILABLE:
			_begin_candidates_after_qualification()
			_show_qualification_failure(qualification)
			return false
	push_warning("Unknown role qualification state: %d" % int(qualification.state()))
	_begin_candidates_after_qualification()
	_show_qualification_error("角色资格状态异常，请重试。", true)
	return false


func _begin_candidates_after_qualification() -> void:
	_qualification_waiting = true
	_candidates_intent_pending = true
	_vip_prompt_pending = false
	_qualification_retry_pending = false


func _show_qualification_loading() -> void:
	_alert.open_message("", "正在读取角色资格，请稍候…", false)


func _show_qualification_error(message: String, retryable: bool) -> void:
	_vip_prompt_pending = false
	_awaiting_charge_url = false
	_qualification_retry_pending = retryable
	_qualification_waiting = true
	_alert.open_message("", message, retryable)


func _show_qualification_failure(qualification: RocoEdgeRoleQualification) -> void:
	var message := "角色资格读取失败"
	var unavailable: RocoEdgeRoleQualificationUnavailable = qualification.unavailable()
	if unavailable == null:
		push_warning("Role qualification is unavailable without its failure")
	else:
		var detail := str(unavailable.message())
		if detail.is_empty():
			detail = str(unavailable.code())
		if not detail.is_empty():
			message += "：" + detail
	_show_qualification_error(message + "\n是否重试？", true)


func _refresh_qualification_prompt() -> void:
	if not visible or not _qualification_waiting or _host == null:
		return
	var qualification: RocoEdgeRoleQualification = _host.account_role_qualification()
	if qualification == null:
		push_warning("Runtime host did not return role qualification")
		_show_qualification_error("角色资格暂时无法读取，请重试。", true)
		return
	match int(qualification.state()):
		RocoEdgeRoleQualification.UNREAD, RocoEdgeRoleQualification.LOADING:
			_show_qualification_loading()
		RocoEdgeRoleQualification.AVAILABLE:
			var available: RocoEdgeRoleQualificationAvailable = qualification.available()
			if available == null:
				push_warning("Role qualification is available without its payload")
				_show_qualification_error("角色资格状态异常，请重试。", true)
				return
			if not bool(available.is_vip()):
				_qualification_waiting = false
				_candidates_intent_pending = false
				_qualification_retry_pending = false
				_vip_prompt_pending = true
				_alert.open_message("", "修正性格仅限VIP使用。\n是否前往开通VIP？", true)
				return
			var resume_candidates := _candidates_intent_pending
			_qualification_waiting = false
			_candidates_intent_pending = false
			_qualification_retry_pending = false
			_vip_prompt_pending = false
			_alert.close()
			if resume_candidates:
				_request_candidates()
		RocoEdgeRoleQualification.UNAVAILABLE:
			_show_qualification_failure(qualification)
		_:
			push_warning("Unknown role qualification state: %d" % int(qualification.state()))
			_show_qualification_error("角色资格状态异常，请重试。", true)


func _on_alert_cancelled() -> void:
	_vip_prompt_pending = false
	_awaiting_charge_url = false
	_qualification_retry_pending = false
	_qualification_waiting = false
	_candidates_intent_pending = false


func _on_alert_confirmed() -> void:
	if _qualification_retry_pending:
		_qualification_retry_pending = false
		if _host == null:
			_qualification_waiting = false
			_candidates_intent_pending = false
			return
		if not bool(_host.query_role_detail()):
			_show_qualification_error("角色资格读取未能发出，请检查连接后重试。", true)
			return
		_show_qualification_loading()
		return
	if not _vip_prompt_pending:
		return
	_vip_prompt_pending = false
	if _host == null:
		return
	if bool(_host.shop_recharge_pending()):
		return
	_awaiting_charge_url = bool(_host.shop_vip_recharge_url())
	if not _awaiting_charge_url:
		_alert.open_message("", "充值页面暂时无法打开，请稍后重试。", false)


func _on_charge_url_ready(url: String) -> void:
	if not _awaiting_charge_url:
		return
	_awaiting_charge_url = false
	if not visible or url.is_empty():
		return
	var failure := OS.shell_open(url)
	if failure != OK:
		push_error("Cannot open VIP page %s: %s" % [url, error_string(failure)])
		_alert.open_message("", "充值页面无法在系统中打开。", false)


# --- small helpers ----------------------------------------------------------

func _load_preview() -> void:
	_preview.visible = _spirit_id > 0
	if _spirit_id > 0:
		_preview.show_pet(_spirit_id)
	else:
		_preview.show_pet(0)


func _temperament_name(id: int) -> String:
	if _catalog == null:
		return ""
	return _catalog.temperament(id)


func _pet_name(id: int) -> String:
	if _catalog == null:
		return ""
	return _catalog.pet_name(id)
