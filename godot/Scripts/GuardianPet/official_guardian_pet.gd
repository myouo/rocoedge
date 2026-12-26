extends RocoEdgeOfficialWindow
class_name RocoEdgeOfficialGuardianPet

## The 守护兽 window: the bag's 守护兽 button opens `ResMainUI` from
## `GuardianPetPluginLib.swf`. It is one status read and five commands -- the follow checkbox, the
## daily gift, feeding, levelling and the appearance change.
##
## What the host answers is one snapshot: level, the five bonus fields, the experience pair, the
## panacea count, the follow flag, the gift flag and the skin list. The window resets to the
## client's unanswered picture on every entry and asks again, because the client's `open()` does
## exactly that -- `queryInfo()` and then `data = null` -- rather than keeping the last reply on
## screen.
##
## The commands are the client's own doors into `MainUILogic`: `mcChkFollow` toggles
## `setFollowState()`, `btnOpenGetGift` sends `getDailyGift()`, `btnOneKey` opens the multi-feed
## dialog while the bar has room and the level-up prompt once it is full, and `mcLvTree` opens the
## appearance chooser. Follow is drawn optimistically the way `CtlCheckBox` flips itself before the
## request goes out; the host re-reads the status afterwards, so a refusal puts back what the
## server actually kept. The gift's receipt is the item count and a feed's is the consumed/added
## pair, both announced the way the reference client announces them.
##
## The appearance chooser is authored by the generator, not built here: the official chooser lives
## in a second SWF (`ResVipAvatarUI`), and this port draws its cards from the reply's skin list with
## the H5 preview art. Feeding and levelling use the archive's own dialogs; their numbers and the
## experience gate are the reference client's.
##
## The scene is projected by `RocoEdgeGuardianPetSceneBindings` and drawn by
## `RocoEdgeGuardianPetPresenter`. What stays here is the host seam: the read, the commands and the
## alert.

const TITLE := "守护兽"

## The guard sentence that only describes a missing snapshot; eligibility, stock and experience
## checks and their prompts come from the shared guardian-pet rules on the status DTO.
const NO_STATUS := "还没有读到守护兽的状态，请稍后再试。"
const INVALID_OFFER := "守护兽状态无效，请重新打开窗口。"

## The 属性加成 plate's hover text, verbatim from the official window.
const PROP_TIPS_TEXT := "能力加成在战斗中生效！"

var _view: RocoEdgeGuardianPetSceneBindings
var _presenter: RocoEdgeGuardianPetPresenter
## The last snapshot the host answered, and which receipt a change signal belongs to.
var _status: RefCounted = null
var _claiming := false
var _feeding := false
var _upgrading := false
var _feed_default := ""


func _ready() -> void:
	_view = RocoEdgeGuardianPetSceneBindings.bind(self)
	_presenter = RocoEdgeGuardianPetPresenter.new(_view)
	if _view.close != null:
		_view.close.pressed.connect(_dismiss)
	if _view.follow != null:
		_view.follow.gui_input.connect(_on_follow_input)
	if _view.gift_button != null:
		_view.gift_button.pressed.connect(_press_gift)
	if _view.feed_button != null:
		_view.feed_button.pressed.connect(_press_feed)
	if _view.onekey_confirm != null:
		_view.onekey_confirm.pressed.connect(_press_onekey_confirm)
	if _view.onekey_cancel != null:
		_view.onekey_cancel.pressed.connect(_close_dialogs)
	if _view.onekey_input != null:
		_view.onekey_input.text_submitted.connect(_on_count_submitted)
	if _view.levelup_confirm != null:
		_view.levelup_confirm.pressed.connect(_press_levelup_confirm)
	if _view.levelup_cancel != null:
		_view.levelup_cancel.pressed.connect(_close_dialogs)
	if _view.level_tree != null:
		_view.level_tree.gui_input.connect(_on_level_tree_input)
	if _view.appearance_close != null:
		_view.appearance_close.pressed.connect(_close_appearance)
	for index in range(_view.skin_buttons.size()):
		var button := _view.skin_buttons[index]
		if button != null:
			button.pressed.connect(_press_skin.bind(index))
	_tip(RocoEdgeGuardianPetSceneBindings.PROP_TIPS, PROP_TIPS_TEXT)


## The host carries the whole window; there is nothing to read from a catalogue. Every guardian
## operation ends on one change signal, and every refusal on the shared pet failure signal.
func bind(runtime_host: Variant) -> void:
	if _host == runtime_host:
		return
	_binding.disconnect_all()
	_host = runtime_host
	if _view.avatar != null:
		_view.avatar.bind(runtime_host)
	for preview: RocoEdgeOfficialRemoteImage in _view.skin_previews:
		if preview != null:
			preview.bind(runtime_host)
	if _host != null:
		_binding.connect_to(_host, &"guardian_pet_changed", _on_changed)
		_binding.connect_to(_host, &"pet_command_failed", _on_command_failed)
		_binding.connect_to(_host, &"account_state_changed", _on_account_state_changed)
	_reset()


func _on_account_state_changed() -> void:
	if _host == null or (_host.has_method("account_session_online") and not bool(_host.account_session_online())):
		on_session_disconnected()


func on_session_disconnected() -> void:
	_claiming = false
	_feeding = false
	_upgrading = false


func back() -> bool:
	var alert := get_node_or_null("Alert") as RocoEdgeOfficialCommonAlert
	if alert != null and alert.back():
		return true
	if _view != null and ((_view.onekey != null and _view.onekey.visible) or (_view.levelup != null and _view.levelup.visible)):
		_close_dialogs()
		return true
	if _view != null and _view.appearance != null and _view.appearance.visible:
		_close_appearance()
		return true
	return false


## Open on the unanswered picture and read. The client sends the query before it clears the last
## data; the two orders are the same once the window is on screen.
func open() -> void:
	visible = true
	($Alert as RocoEdgeOfficialCommonAlert).close()
	_reset()
	_request()


func close() -> void:
	_close_dialogs()
	if _view != null and _view.appearance != null:
		_view.appearance.visible = false
	super.close()


## The client's null-data picture plus the constructor's cleared fields; see the presenter.
func _reset() -> void:
	_status = null
	_claiming = false
	_feeding = false
	_upgrading = false
	_feed_default = ""
	_presenter.reset()


func _request() -> void:
	if RocoEdgeHostBinding.require_host(_host, self, "_request"):
		if not _host.guardian_pet_query():
			_tell(NOT_SENT_NOTE)


## The follow box: `mcChkFollow` is a plain clip, so the click arrives as input rather than as a
## button's `pressed`. `accept_event` keeps it from also reaching the window behind it.
func _on_follow_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click == null or click.button_index != MOUSE_BUTTON_LEFT or not click.pressed:
		return
	_view.follow.accept_event()
	_press_follow()


## `uiLogic.setFollowState()`, with `CtlCheckBox`'s own flip first. The host serialises its
## guardian operations, so a press while one is running is dropped before anything is sent; the
## frame then has nothing to put back because it was not flipped.
func _press_follow() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_press_follow"):
		return
	if _host.guardian_pet_busy():
		return
	var current := false
	if _status != null:
		current = _status.following()
	var following := not current
	_show_follow(following)
	if not _host.guardian_pet_set_following(following):
		_show_follow(current)
		_tell(NOT_SENT_NOTE)


func _show_follow(following: bool) -> void:
	_view.show_frame(_view.follow, RocoEdgeGuardianPetSceneBindings.FOLLOW_ON
		if following else RocoEdgeGuardianPetSceneBindings.FOLLOW_OFF)


## `btnOpenGetGift`. The button only exists on the 领取 frame, but the scene is a persistent overlay
## and a stale frame can survive a failed read, so `_dailyGiftGot`'s refusal is repeated here.
func _press_gift() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_press_gift"):
		return
	if _host.guardian_pet_busy():
		return
	if _status != null:
		var check: RefCounted = _status.validate_daily_gift()
		if not bool(check.accepted()):
			_tell(String(check.message()))
			return
	_claiming = true
	if not _host.guardian_pet_claim_daily_gift():
		_claiming = false
		_tell(NOT_SENT_NOTE)


## `btnOneKey`. A full bar can only become the level-up prompt; a bar with room opens the
## multi-feed dialog prefilled from the shared feed limit. Whether the player actually owns a pill
## is a guard here and again on the server, because the count is typed into a free-text field.
func _press_feed() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_press_feed"):
		return
	if _host.guardian_pet_busy():
		return
	if _status == null:
		_tell(NO_STATUS)
		return
	var offer: RefCounted = _status.feed_offer()
	match int(offer.kind()):
		RocoEdgeGuardianPetStatus.LEVEL_UP:
			_open_levelup()
		RocoEdgeGuardianPetStatus.FEED:
			var limit: RefCounted = offer.feed_limit()
			if limit == null:
				_reject_offer("feed offer is missing its shared limit")
				return
			_open_onekey(int(limit.max_count()))
		RocoEdgeGuardianPetStatus.NO_PANACEA:
			var input: RefCounted = _status.validate_feed_input("")
			_tell(String(input.message()))
		_:
			_reject_offer("unknown feed offer %d" % int(offer.kind()))


func _reject_offer(detail: String) -> void:
	push_warning("guardian_pet: " + detail)
	_tell(INVALID_OFFER)


func _open_onekey(max_count: int) -> void:
	if max_count <= 0:
		push_warning("guardian_pet: feed offer max_count is %d" % max_count)
		var rejected: RefCounted = _status.validate_feed_input("1")
		_tell(String(rejected.message()))
		return
	_view.levelup.visible = false
	_view.onekey.visible = true
	_feed_default = str(max_count)
	_view.onekey_input.text = _feed_default
	_apply_feed_hint(max_count)
	_view.onekey_input.grab_focus()


func _apply_feed_hint(max_count: int) -> void:
	if max_count <= 0:
		_view.onekey_input.placeholder_text = ""
		_view.onekey_input.tooltip_text = ""
		return
	_view.onekey_input.placeholder_text = "1-%d" % max_count
	_view.onekey_input.tooltip_text = "一次可使用 1 到 %d 个灵兽丹。" % max_count


## Keep an already-open feed dialog aligned with a refreshed status: the hint follows the new
## shared limit, and an untouched default follows it too. A count the player edited is preserved
## and checked by the shared validator on confirm.
func _sync_feed_dialog() -> void:
	if _view == null or not _view.onekey.visible or _status == null:
		return
	var offer: RefCounted = _status.feed_offer()
	if int(offer.kind()) != RocoEdgeGuardianPetStatus.FEED:
		_apply_feed_hint(0)
		return
	var limit: RefCounted = offer.feed_limit()
	if limit == null:
		_apply_feed_hint(0)
		return
	var max_count := int(limit.max_count())
	_apply_feed_hint(max_count)
	if max_count > 0 and _view.onekey_input.text == _feed_default:
		_feed_default = str(max_count)
		_view.onekey_input.text = _feed_default


func _open_levelup() -> void:
	_view.onekey.visible = false
	_view.levelup.visible = true


func _close_dialogs() -> void:
	if _view == null:
		return
	_view.onekey.visible = false
	_view.levelup.visible = false
	_feed_default = ""


func _on_count_submitted(_text: String) -> void:
	_press_onekey_confirm()


func _press_onekey_confirm() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_press_onekey_confirm"):
		return
	if _host.guardian_pet_busy():
		return
	if _status == null:
		_tell(NO_STATUS)
		return
	var input: RefCounted = _status.validate_feed_input(_view.onekey_input.text)
	if not bool(input.accepted()):
		_tell(String(input.message()))
		return
	_feeding = true
	if not _host.guardian_pet_feed(int(input.count())):
		_feeding = false
		_tell(NOT_SENT_NOTE)


func _press_levelup_confirm() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_press_levelup_confirm"):
		return
	if _host.guardian_pet_busy():
		return
	if _status == null:
		_tell(NO_STATUS)
		return
	var check: RefCounted = _status.validate_upgrade()
	if not bool(check.accepted()):
		_tell(String(check.message()))
		return
	_upgrading = true
	if not _host.guardian_pet_upgrade():
		_upgrading = false
		_tell(NOT_SENT_NOTE)



## `mcLvTree` is the same shape of clip as the follow box.
func _on_level_tree_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click == null or click.button_index != MOUSE_BUTTON_LEFT or not click.pressed:
		return
	_view.level_tree.accept_event()
	_toggle_appearance()


func _toggle_appearance() -> void:
	if _status == null:
		_tell(NO_STATUS)
		return
	_view.appearance.visible = not _view.appearance.visible
	if _view.appearance.visible:
		_presenter.render_skins(_status.skins())


func _close_appearance() -> void:
	_view.appearance.visible = false


## A card is a toggle: the worn skin's card sends the unequip command and every other card sends
## equip. The reply's skin list is what redraws the labels, so nothing is flipped here.
func _press_skin(index: int) -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_press_skin"):
		return
	if _host.guardian_pet_busy():
		return
	if _status == null:
		_tell(NO_STATUS)
		return
	var skins: Array = _status.skins()  # dynamic: one record per skin, off the host seam
	if index < 0 or index >= skins.size():
		return
	var skin: RefCounted = skins[index]
	var sent: bool = (_host.guardian_pet_unequip_skin(int(skin.id()))
		if bool(skin.equipped()) else _host.guardian_pet_equip_skin(int(skin.id())))
	if not sent:
		_tell(NOT_SENT_NOTE)


## Every successful guardian operation -- the read, a follow toggle, a feed, an upgrade, a skin
## change and the gift -- lands here, and the snapshot is the projection of whatever the host now
## holds.
func _on_changed() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_on_changed"):
		return
	# The receipt belongs to this one change: an answer with no snapshot still ends the pending
	# operation, or the next unrelated change would announce a reward that never arrived.
	var claimed := _claiming
	var fed := _feeding
	var upgraded := _upgrading
	_claiming = false
	_feeding = false
	_upgrading = false
	_status = _host.guardian_pet_status_snapshot()
	if _status == null:
		return
	_presenter.render(_status)
	_sync_feed_dialog()
	if _view.appearance.visible:
		_presenter.render_skins(_status.skins())
	if fed or upgraded:
		_close_dialogs()
	if upgraded:
		_tell("升级成功：Lv.%d" % int(_status.level()))
	elif fed:
		var receipt: RefCounted = _host.guardian_pet_last_feed()
		if receipt != null:
			_tell("喂养成功：%d 次，+%d 经验"
				% [int(receipt.consumed_count()), int(receipt.added_experience())])
	if claimed:
		var reward: RefCounted = _host.guardian_pet_last_reward()
		if reward != null:
			_tell("领取成功！获得%d件道具。" % int(reward.count()))


## Every guardian command reports its own failure here, under its `guardian_` operation name. The
## client's failed-read branch closes the window; this one stays and says what happened, because
## the alert is the window's child and closing would take the line with it.
func _on_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not RocoEdgeRequestOperation.is_guardian(operation):
		return
	_claiming = false
	_feeding = false
	_upgrading = false
	# Follow was drawn optimistically and has no receipt to undo it, so put the server's own
	# answer back on the frame.
	if operation == RocoEdgeRequestOperation.GUARDIAN_FOLLOW:
		_show_follow(false if _status == null else _status.following())
	elif operation == RocoEdgeRequestOperation.GUARDIAN_SKIN and _view.appearance.visible and _status != null:
		_presenter.render_skins(_status.skins())
	_tell(message)


func _tell(message: String) -> void:
	($Alert as RocoEdgeOfficialCommonAlert).open_message(TITLE, message, false)


func _exit_tree() -> void:
	bind(null)
