extends RefCounted
class_name RocoEdgeMailPresenter


## The 邮件 drawing layer: it writes mail records into the nodes
## `RocoEdgeMailSceneBindings` collected. It reads no host, sends no request and keeps no window
## state; the window hands it the current page, the ticks and the open mail.

## The list header paints `0/40`; the 40 is the client's own hardcoded capacity, not something
## the config carries, and the counter is the badge rather than the number of rows on screen.
const CAPACITY := 40
## The grid is six cells wide; a seventh attachment opens the second authored row and slides
## 一键领取 down with it.
const SLOT_COLUMNS := 6
## `StringUtils.truncation` cuts a subject at nine characters and hangs the whole line on the
## row's tooltip once it does.
const SUBJECT_LIMIT := 9

## The row's two plates, the tick box's two states, and the four type marks the list can reach.
## The row's box and 全选's are one drawing under two names, so both ride this pair rather than
## a second copy of it. `MailBaseData.type` is `mailItemInfo`'s own derivation -- attach state
## first, read state second -- and it is exactly `visual_state + 1`, which is why frame five of
## the mark symbol is art this list never asks for.
const ROW_IDLE := preload("res://Assets/Official/Mail/row.png")
const ROW_OPEN := preload("res://Assets/Official/Mail/row-selected.png")
const CHECK := preload("res://Assets/Official/Mail/check.png")
const CHECK_ON := preload("res://Assets/Official/Mail/check-on.png")
const MARKS := [
	preload("res://Assets/Official/Mail/type-1.png"),
	preload("res://Assets/Official/Mail/type-2.png"),
	preload("res://Assets/Official/Mail/type-3.png"),
	preload("res://Assets/Official/Mail/type-4.png"),
]

## `AttachItemType`, which is what `UICtrlAttachListItem.setIcon` switches on to decide where a
## slot's picture comes from and what its count line says.
const ATTACH_MONEY := 0
const ATTACH_DIAMOND := 1
const ATTACH_PROPS := 2
const ATTACH_FURNITURE := 3
const ATTACH_SPIRITS := 4
const ATTACH_EXP := 5
const ATTACH_SPIRITEQUIP := 6
const ATTACH_AVATAR := 7

## `setAttachData` slides 一键领取 with the grid's depth: the button sits 70.3 below the grid's
## origin for one row and 120.3 for two, and the grid's own origin puts those at 256.656 and
## 306.656 in the detail content's space -- the places the scene draws the button at, which are
## the export's `<use>` rects pulled back by its own bounds (see the generator's `button_node`).
## The scene authors the two-row place.
const CLAIM_ALL_ONE_ROW := 256.656
const CLAIM_ALL_TWO_ROWS := 306.656

var _view: RocoEdgeMailSceneBindings


func _init(view: RocoEdgeMailSceneBindings) -> void:
	_view = view


func render_list(items: Array[RocoEdgeMailRecords.Summary], count: int, page: int,
		page_count: int, marked_id: int, chosen: Dictionary[int, bool], choose: bool,
		all_chosen: bool) -> void:
	var begin := page * _view.rows.size()
	for index in range(_view.rows.size()):
		_render_row(_view.rows[index], _summary_at(items, begin + index), marked_id, chosen, choose)
	_view.pager.count.text = "%d/%d" % [count, CAPACITY]
	_view.pager.page.text = "%d/%d" % [page + 1, page_count]
	_view.pager.show_arrows(page > 0, page + 1 < page_count)
	# An empty inbox is the client's own state swap rather than an empty list: `MailWin` hides
	# the detail content and puts the 哎哟~ art where it was, which is why the art sits inside
	# the detail panel's plate and not over the list.
	var empty := items.is_empty()
	_view.pager.empty.visible = empty
	_view.detail.node.visible = not empty
	_render_toolbar(choose, all_chosen)


## One row. A slot with no mail behind it is hidden rather than blanked, which is what
## `UICtrlMailListItem` does on its way out.
func _render_row(row: RocoEdgeMailSceneBindings.Row,
		summary: RocoEdgeMailRecords.Summary, marked_id: int,
		chosen: Dictionary[int, bool], choose: bool) -> void:
	if summary == null:
		row.node.visible = false
		return
	row.node.visible = true
	var mail_id := summary.mail_id
	var subject := summary.subject
	# The client's `gotoAndStop(2)` is the whole of its row highlight. Its `setSelect` also
	# repaints the field white for every row and yellow for the open one, and this window
	# leaves the subject at its authored ink instead: the plate the row draws is a light
	# blue, which is a surface neither of those two paints reads on. The mark follows a press
	# that is still in flight, which is `marked_id`.
	row.plate.texture = ROW_OPEN if mail_id == marked_id else ROW_IDLE
	row.subject.text = subject
	row.mark.texture = MARKS[clampi(summary.visual_state, 0, MARKS.size() - 1)]
	# The client's row hides the 新邮件 mark in its constructor and never raises it again, and
	# its own row art draws the mark. The one state the art is about is an unread mail, so that
	# is where this window raises it.
	row.new_flag.visible = summary.unread
	# The tick box and the type mark share a footprint, so the mode swaps which of the two is
	# drawn rather than sliding the row's contents right the way the client's frame 2 does.
	row.check.visible = choose
	row.check.texture = CHECK_ON if chosen.has(mail_id) else CHECK
	row.mark.visible = not choose
	# `setSubject` hangs the untruncated line on the row once the field has had to cut it.
	if row.hit != null:
		row.hit.tooltip_text = subject if subject.length() > SUBJECT_LIMIT else ""


func _render_toolbar(choose: bool, all_chosen: bool) -> void:
	_view.toolbar.multi_toggle.visible = not choose
	_view.toolbar.confirm.visible = choose
	_view.toolbar.cancel.visible = choose
	_view.toolbar.choose_all_box.visible = choose
	_view.toolbar.choose_all_label.visible = choose
	_view.toolbar.choose_all_hit.visible = choose
	_view.toolbar.choose_all_box.texture = CHECK_ON if all_chosen else CHECK


## `SysMailContent.reset()`: every field blank and both actions gone, which is what the panel
## shows while no mail is open and what the empty inbox leaves behind it.
func render_detail_idle() -> void:
	var fields: Array[Label] = [
		_view.detail.subject, _view.detail.time, _view.detail.expired, _view.detail.from,
	]
	for field in fields:
		field.text = ""
	_view.detail.area.text = ""
	for slot in _view.slots:
		_render_slot(slot, null)
	_view.detail.claim_all.visible = false
	_view.detail.delete.visible = false


## One mail's page. The root truncates the attachment list to the authored grid before calling
## here, once, so a claim cannot name a slot the player can neither see nor click.
func render_detail(summary: RocoEdgeMailRecords.Summary, content: String,
		attachments: Array[RocoEdgeMailRecords.Attachment]) -> void:
	_view.detail.subject.text = summary.subject
	_view.detail.time.text = _stamp(summary.send_time)
	# `TimeUtils.format` then a literal "0时": the client's own string, and the deadline it
	# names is midnight of the day it prints.
	_view.detail.expired.text = _stamp(summary.expire_time) + "0时"
	_view.detail.from.text = summary.sender
	_view.detail.area.text = RocoEdgeMailBodyRichtext.to_bbcode(content)
	for index in range(_view.slots.size()):
		_render_slot(_view.slots[index], _attachment_at(attachments, index))
	# `setAttachData` only shows the grid at all for a mail that carries attachments; a mail
	# whose body is the whole of it keeps the plate to itself.
	var grid := summary.has_attachments
	_view.detail.claim_all.visible = grid
	_view.detail.delete.visible = true
	if not grid:
		return
	_view.detail.claim_all.position.y = (
		CLAIM_ALL_TWO_ROWS if attachments.size() > SLOT_COLUMNS else CLAIM_ALL_ONE_ROW
	)
	# `checkAllAttachState` greys the button out rather than taking it away once every
	# attachment on the page has been taken.
	RocoEdgeOfficialTextureButton.set_disabled_state(
		_view.detail.claim_all, not _has_claimable(attachments)
	)


func _render_slot(slot: RocoEdgeMailSceneBindings.Slot,
		attach: RocoEdgeMailRecords.Attachment) -> void:
	if attach == null:
		# The slot is being hidden, not re-targeted, so it hands back the asset request it
		# holds without forgetting which asset it is showing.
		slot.hide_slot()
		return
	slot.node.visible = true
	var attach_type := attach.attach_type
	# `icon_id` rather than `item_id`: a 装备 attachment packs an owned piece into its id, and the
	# host unpacks the definition the picture resolves through. The type sits above those bits.
	var equipment_type := (attach.item_id >> 20) & 7 if attach_type == ATTACH_SPIRITEQUIP else 0
	var keyed := _key_icon(slot.icon, attach_type, attach.icon_id, equipment_type)
	slot.icon.visible = keyed
	var count := attach.count
	if slot.num != null:
		match attach_type:
			ATTACH_AVATAR:
				# A 装扮's stack is its duration, which the client writes into the tooltip
				# instead, so the cell carries no number at all.
				slot.num.text = ""
			ATTACH_SPIRITS:
				slot.num.text = "%d级" % count
			_:
				slot.num.text = str(count)
	# `setStatus`: the 已领取 flag is every state that is not "still yours to take", and only
	# the claimable one is a button.
	var claimed := not attach.claimable()
	slot.got.visible = claimed
	RocoEdgeOfficialTextureButton.set_disabled_state(slot.hit, claimed)


## Where a slot's picture comes from. `UICtrlAttachListItem.setIcon` is a switch over the
## attachment's own type, so the scene authors a remote image and this says which key it wants;
## 家具 and 装扮 resolve through tables only the client carries, and their slots keep the plate
## and the count line. The type decides a loader, which is this window's own -- what `icon_id`
## hands over is the id that loader takes.
func _key_icon(icon: RocoEdgeOfficialRemoteImage, attach_type: int, icon_id: int,
		equipment_type: int) -> bool:
	match attach_type:
		ATTACH_SPIRITS:
			icon.load_spirit_icon(icon_id)
		ATTACH_SPIRITEQUIP:
			# The id is already the definition; the type was unpacked beside it.
			icon.load_equipment_icon(equipment_type, icon_id)
		ATTACH_MONEY, ATTACH_DIAMOND, ATTACH_PROPS, ATTACH_EXP:
			icon.load_key(RocoEdgeResourceKey.item_icon(icon_id))
		_:
			icon.show_local(null)
			return false
	return true


## `TimeUtils.format(ts, "yyyy年mm月dd日")` builds a Flash `Date`, so the field reads in the
## player's own zone; this port takes the system bias for that, the way the recording panel's
## stamps do. A stamp the server did not send is left blank rather than shown as 1970.
static func _stamp(timestamp: int) -> String:
	if timestamp <= 0:
		return ""
	var date := Time.get_datetime_dict_from_unix_time(
		timestamp + int(Time.get_time_zone_from_system().bias) * 60
	)
	return "%d年%d月%d日" % [int(date.year), int(date.month), int(date.day)]


static func _has_claimable(attachments: Array[RocoEdgeMailRecords.Attachment]) -> bool:
	for attach in attachments:
		if attach.claimable():
			return true
	return false


static func _summary_at(items: Array[RocoEdgeMailRecords.Summary],
		index: int) -> RocoEdgeMailRecords.Summary:
	if index < 0 or index >= items.size():
		return null
	return items[index]


static func _attachment_at(attachments: Array[RocoEdgeMailRecords.Attachment],
		index: int) -> RocoEdgeMailRecords.Attachment:
	if index < 0 or index >= attachments.size():
		return null
	return attachments[index]
