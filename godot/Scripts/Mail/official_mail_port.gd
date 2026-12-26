extends RefCounted
class_name RocoEdgeMailPort

## The 邮件 window's whole host contract. A reply arrives already normalised into the records
## the window draws; a claim or delete returns the host's typed admission, so the window can
## say why it was refused.
##
## The window reads no host of its own: the production adapter is the only GDScript that sees
## the extension's native mail records, and a check binds its own stand-in to the same port.

signal inbox_ready(inbox: RocoEdgeMailRecords.Inbox)
signal detail_ready(result: RocoEdgeMailRecords.Detail)
signal detail_failed()
signal claimed(outcome: RocoEdgeMailRecords.Claim)
signal deleted(deleted: RocoEdgeMailRecords.Deleted)


## The asset surface the attachment icons bind to. Null is the host-less mode: the slots park
## holding their keys and draw nothing until a port answers with somewhere to request from.
func assets() -> Object:
	return null


## Drop the adapter's own connections to the host. The window calls this before it lets go of
## the port, because the host would otherwise keep the adapter alive through its signals.
func detach() -> void:
	pass


func inbox_pending() -> bool:
	return false


func request_inbox() -> bool:
	return false


func detail_pending() -> bool:
	return false


func request_detail(_mail_id: int) -> bool:
	return false


func claim_pending() -> bool:
	return false


func claim_attachment(_mail_id: int, _attach_id: int) -> RocoEdgeRequestAdmission:
	return null


func claim_attachments(_mail_id: int, _attach_ids: PackedInt32Array) -> RocoEdgeRequestAdmission:
	return null


func delete_pending() -> bool:
	return false


func delete_mail(_mail_ids: PackedInt32Array) -> RocoEdgeRequestAdmission:
	return null
