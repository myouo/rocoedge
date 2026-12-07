extends RefCounted
class_name RocoEdgeMailRecords


## The records the 邮件 window draws, and the one place a reply is copied into them. The
## conversion stays duck-typed because both sides reach it: the host adapter hands over the
## native DTO and a check hands over a stand-in with the same accessors. The window itself
## only ever sees the records below.


## One mail entry in the list.
class Summary:
	extends RefCounted
	var mail_id: int
	var subject: String
	var sender: String
	var send_time: int
	var expire_time: int
	var visual_state: int
	var unread: bool
	var has_attachments: bool

	func _init(
		id: int, mail_subject: String, mail_sender: String, sent: int, expires: int,
		state: int, is_unread: bool, carries_attachments: bool
	) -> void:
		mail_id = id
		subject = mail_subject
		sender = mail_sender
		send_time = sent
		expire_time = expires
		visual_state = state
		unread = is_unread
		has_attachments = carries_attachments

	static func from_reply(value: Variant) -> Summary: # dynamic: duck-typed inbox reply row.
		return Summary.new(
			int(value.mail_id()),
			str(value.subject()),
			str(value.sender()),
			int(value.send_time()),
			int(value.expire_time()),
			int(value.visual_state()),
			bool(value.unread()),
			bool(value.has_attachments()),
		)


## One 附件槽 in the detail page, copied off the reply at the seam for the same reason.
class Attachment:
	extends RefCounted
	var attach_id: int
	var attach_type: int
	var icon_id: int
	var count: int
	var claim_state: int

	func _init(id: int, type: int, icon: int, stack: int, state: int) -> void:
		attach_id = id
		attach_type = type
		icon_id = icon
		count = stack
		claim_state = state

	## `setStatus`: only the still-yours state is a button.
	func claimable() -> bool:
		return claim_state == RocoEdgeMailAttachment.CLAIMABLE

	static func from_reply(value: Variant) -> Attachment: # dynamic: duck-typed detail attachment.
		return Attachment.new(
			int(value.attach_id()),
			int(value.attach_type()),
			int(value.icon_id()),
			int(value.count()),
			int(value.claim_state()),
		)

	static func rows(values: Variant) -> Array[Attachment]: # dynamic: duck-typed attachment list.
		var result: Array[Attachment] = []
		for value: Variant in values:
			result.append(from_reply(value))
		return result


## The whole 收件箱 in one delivery. `count` is the header's badge, which is the host's own
## count rather than the rows the list happens to carry.
class Inbox:
	extends RefCounted
	var items: Array[Summary] = []
	var count: int

	static func from_reply(value: Variant) -> Inbox: # dynamic: duck-typed inbox reply.
		var record := Inbox.new()
		for row: Variant in value.items():
			record.items.append(Summary.from_reply(row))
		record.count = int(value.mail_count())
		return record


## One mail's page. `summary` is null when the mail was already gone by the time the request
## reached the server; `has_detail` says whether the body came with it, because the window
## treats a reply carrying neither as the same gone mail.
class Detail:
	extends RefCounted
	var mail_id: int
	var summary: Summary = null
	var content := ""
	var attachments: Array[Attachment] = []
	var has_detail := false

	static func from_reply(value: Variant) -> Detail: # dynamic: duck-typed detail reply.
		var record := Detail.new()
		record.mail_id = int(value.mail_id())
		var summary_value: Variant = value.summary()
		var detail_value: Variant = value.detail()
		if summary_value != null:
			record.summary = Summary.from_reply(summary_value)
		if detail_value != null:
			record.content = str(detail_value.content())
			record.attachments = Attachment.rows(detail_value.attachments())
			record.has_detail = true
		return record


## One claim reply, already folded the way the host folds it: the batch's first refusal in
## `failure_message`, and the mail as it now stands when the reply carries it.
class Claim:
	extends RefCounted
	var mail_id: int
	var deleted := false
	var failure_message := ""
	var summary: Summary = null
	var content := ""
	var attachments: Array[Attachment] = []
	var has_detail := false

	static func from_reply(value: Variant) -> Claim: # dynamic: duck-typed claim reply.
		var record := Claim.new()
		record.mail_id = int(value.mail_id())
		record.deleted = bool(value.deleted())
		record.failure_message = str(value.failure_message())
		var summary_value: Variant = value.summary()
		var detail_value: Variant = value.detail()
		if summary_value != null:
			record.summary = Summary.from_reply(summary_value)
		if detail_value != null:
			record.content = str(detail_value.content())
			record.attachments = Attachment.rows(detail_value.attachments())
			record.has_detail = true
		return record


## The mails the server confirmed gone, so the window retires exactly those rows.
class Deleted:
	extends RefCounted
	var mail_ids := PackedInt32Array()

	static func from_reply(value: Variant) -> Deleted: # dynamic: duck-typed delete reply.
		var record := Deleted.new()
		record.mail_ids = value.mail_ids()
		return record
