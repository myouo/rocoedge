extends RefCounted
class_name RocoEdgeCombatResultRequests

## The live result panel's request receipts. The panel can emit a button
## request at any time; this object re-reads the client's current prompt,
## matches the exact ticket content, and keeps at most one in-flight request
## so a stale receipt cannot release a newer attempt.

var _panel: RocoEdgeCombatResultPanel
var _client: RocoEdgeCombatClient
var _request_ticket: RocoEdgeRequestTicket
var _request_step_ticket: RocoEdgeCombatResultStepTicket
var _prompt_ticket: RocoEdgeCombatResultStepTicket


func bind(client: RocoEdgeCombatClient, panel: RocoEdgeCombatResultPanel) -> void:
	_client = client
	_panel = panel


func unbind() -> void:
	_clear_pending()
	_prompt_ticket = null
	if _panel != null:
		_panel.clear_live_prompt()
	_client = null
	_panel = null


func present(
	prompt: RocoEdgeCombatResultPrompt,
	mode: RocoEdgeCombatResultPresentation,
	view: RocoEdgeCombatReadView
) -> bool:
	if prompt == null or _panel == null:
		return false
	var ticket := prompt.ticket()
	if _prompt_ticket == null or not _prompt_ticket.same_content(ticket):
		_clear_pending()
	_prompt_ticket = ticket
	return _panel.show_prompt(prompt, mode, view)


func clear_live() -> void:
	_clear_pending()
	_prompt_ticket = null
	if _panel != null:
		_panel.clear_live_prompt()


func request_user(ticket: RocoEdgeCombatResultStepTicket) -> void:
	_start(ticket, "user")


func request_skill(
	ticket: RocoEdgeCombatResultStepTicket,
	choice: RocoEdgeCombatResultSkillChoice
) -> void:
	_start(ticket, "skill", choice)


func apply_confirmation(
	request_ticket: RocoEdgeRequestTicket,
	ticket: RocoEdgeCombatResultStepTicket,
	confirmation: RocoEdgeCombatResultConfirmation
) -> void:
	if not _matches(request_ticket, ticket):
		return
	_request_ticket = null
	_request_step_ticket = null
	if _panel != null:
		_panel.apply_step_confirmation(ticket, confirmation)


func apply_failure(
	request_ticket: RocoEdgeRequestTicket,
	ticket: RocoEdgeCombatResultStepTicket,
	failure: RocoEdgeCombatResultStepFailure
) -> void:
	if not _matches(request_ticket, ticket):
		return
	_request_ticket = null
	_request_step_ticket = null
	if _panel != null:
		_panel.apply_step_failure(ticket, failure)


func _start(
	ticket: RocoEdgeCombatResultStepTicket,
	request_kind: String,
	choice: RocoEdgeCombatResultSkillChoice = null
) -> void:
	if ticket == null or _client == null or _panel == null:
		return
	var current_prompt := _client.result_prompt()
	if current_prompt == null or not ticket.same_content(current_prompt.ticket()):
		return
	if _request_ticket != null:
		return
	var request_ticket: RocoEdgeRequestTicket
	match request_kind:
		"user": request_ticket = _client.confirm_user_prompt(ticket)
		"skill": request_ticket = _client.choose_result_skill(ticket, choice)
		_: return
	if request_ticket == null:
		_panel.apply_request_failed(ticket, "结算请求未能提交，请重试。")
		return
	_request_ticket = request_ticket
	_request_step_ticket = ticket
	_panel.set_request_pending(ticket, true)


func _clear_pending() -> void:
	if _panel != null and _request_ticket != null and _request_step_ticket != null:
		_panel.set_request_pending(_request_step_ticket, false)
	_request_ticket = null
	_request_step_ticket = null


func _matches(
	request_ticket: RocoEdgeRequestTicket,
	ticket: RocoEdgeCombatResultStepTicket
) -> bool:
	return (
		request_ticket != null
		and ticket != null
		and _request_ticket != null
		and _request_step_ticket != null
		and request_ticket.request_id() == _request_ticket.request_id()
		and ticket.same_content(_request_step_ticket)
	)
