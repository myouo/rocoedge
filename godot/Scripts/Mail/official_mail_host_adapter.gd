extends RocoEdgeMailPort
class_name RocoEdgeMailHostAdapter

## The production side of the mail port: the one place that reads `RocoEdgeRuntimeHost`'s typed
## mail signals and native records. Every reply is converted here, so the window and its
## fixtures work in GDScript records only.
##
## The connections go through `RocoEdgeHostBinding`, as every direct host seam does: the relay
## keeps the host epoch an emission was captured in, so a reply that lands after the account or
## view moved on is dropped instead of drawn. `detach` is what a rebind calls.

var _host: RocoEdgeRuntimeHost = null
var _binding := RocoEdgeHostBinding.new()


func _init(host: RocoEdgeRuntimeHost) -> void:
	_host = host
	_binding.connect_to(host, &"mail_inbox_ready", _on_inbox_ready)
	_binding.connect_to(host, &"mail_detail_ready", _on_detail_ready)
	_binding.connect_to(host, &"mail_claimed", _on_claimed)
	_binding.connect_to(host, &"mail_deleted", _on_deleted)
	_binding.connect_to(host, &"session_command_failed", _on_command_failed)


func detach() -> void:
	if _host == null:
		return
	_binding.disconnect_all()
	_host = null


func assets() -> Object:
	return _host


func inbox_pending() -> bool:
	return _host.mail_inbox_pending()


func request_inbox() -> bool:
	return _host.mail_request_inbox()


func detail_pending() -> bool:
	return _host.mail_detail_pending()


func request_detail(mail_id: int) -> bool:
	return _host.mail_request_detail(mail_id)


func claim_pending() -> bool:
	return _host.mail_claim_pending()


func claim_attachment(mail_id: int, attach_id: int) -> RocoEdgeRequestAdmission:
	return _host.mail_claim_attachment(mail_id, attach_id)


func claim_attachments(mail_id: int, attach_ids: PackedInt32Array) -> RocoEdgeRequestAdmission:
	return _host.mail_claim_attachments(mail_id, attach_ids)


func delete_pending() -> bool:
	return _host.mail_delete_pending()


func delete_mail(mail_ids: PackedInt32Array) -> RocoEdgeRequestAdmission:
	return _host.mail_delete(mail_ids)


# --- replies -----------------------------------------------------------------


func _on_inbox_ready(inbox: RocoEdgeMailInbox) -> void:
	inbox_ready.emit(RocoEdgeMailRecords.Inbox.from_reply(inbox))


func _on_detail_ready(result: RocoEdgeMailDetailResult) -> void:
	detail_ready.emit(RocoEdgeMailRecords.Detail.from_reply(result))


func _on_claimed(outcome: RocoEdgeMailClaimOutcome) -> void:
	claimed.emit(RocoEdgeMailRecords.Claim.from_reply(outcome))


func _on_deleted(record: RocoEdgeMailDelete) -> void:
	deleted.emit(RocoEdgeMailRecords.Deleted.from_reply(record))


func _on_command_failed(_id: int, operation: int, _error: RocoEdgeRuntimeError) -> void:
	if operation == RocoEdgeRequestOperation.MAIL_REQUEST_DETAIL:
		detail_failed.emit()
