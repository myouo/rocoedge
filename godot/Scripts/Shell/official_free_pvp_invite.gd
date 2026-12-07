extends Control
class_name RocoEdgeOfficialFreePvpInvite

signal answer_requested(invite: RocoEdgeFreePvpInvite, accept: bool)
var _invite: RocoEdgeFreePvpInvite
var _answer_ticket: RefCounted
var _busy := false
var _spirit_count := 0

func _ready() -> void:
	$Accept.pressed.connect(func() -> void: _answer(true))
	$Reject.pressed.connect(func() -> void: _answer(false))

func show_invite(invite: RocoEdgeFreePvpInvite) -> void:
	var updating_current := matches_invitation(invite.invitation_id())
	_invite = invite
	if not updating_current:
		_busy = false
		_answer_ticket = null
	tooltip_text = ""
	_spirit_count = invite.spirit_count()
	$Description.text = "%s 邀请您进行自由战斗（%d 只宠物）" % [invite.inviter_nickname(), _spirit_count] if invite.has_inviter_nickname() else "正在读取邀请者昵称…（%d 只宠物）" % _spirit_count
	_update_buttons()
	visible = true

func current_identity() -> String:
	return _invite.invitation_id() if _invite != null else ""

func matches_invitation(invitation_id: String) -> bool:
	return _invite != null and _invite.invitation_id() == invitation_id

func retain_answer(ticket: RefCounted) -> void:
	_answer_ticket = ticket

func matches_answer(request_id: int) -> bool:
	return _answer_ticket != null and _answer_ticket.request_id() == request_id

func show_name_unavailable() -> void:
	$Description.text = "有训练师邀请您进行自由战斗（%d 只宠物）\n昵称暂不可用，仍可接受或拒绝邀请。" % _spirit_count

func show_error(message: String) -> void:
	_busy = false
	$Description.text = message
	_update_buttons()

func close() -> void:
	visible = false
	_invite = null
	_answer_ticket = null
	_busy = false
	_update_buttons()


## Android back answers the invitation instead of merely hiding it: a hidden
## invitation would leave the host waiting on a reply the player never gave.
func back() -> bool:
	if not is_visible_in_tree():
		return false
	_answer(false)
	return true

func _answer(accept: bool) -> void:
	if _busy or _invite == null:
		return
	_busy = true
	_update_buttons()
	answer_requested.emit(_invite, accept)

func _update_buttons() -> void:
	RocoEdgeOfficialTextureButton.set_disabled_state($Accept, _busy)
	RocoEdgeOfficialTextureButton.set_disabled_state($Reject, _busy)
