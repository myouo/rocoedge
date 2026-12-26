extends RocoEdgeOfficialWindow
class_name RocoEdgeOfficialMail

## The 邮件 window is scene-owned. This script only wakes the nodes the scene authored --
## which page of the list is showing, which mail the detail side is open on, which rows are
## ticked in the delete mode -- and every value it writes comes from the host. It never
## constructs, reparents or frees a node, so the authored tree is the whole tree at every
## moment.
##
## The window is a fixed shape because the client's is: `UICtrlList` is built with a page size
## of eight and pages rather than scrolls, and the attachment grid is twelve authored cells.
## That is why nothing here ever needs a node the scene does not already carry.

## A line the window has no field for: a refusal the host reported inside a successful claim
## reply ("背包已满"), or the client's own "已经全部领取完". The shell owns the surface that
## shows it, because the alert it uses outranks every overlay on the canvas.
signal notice_requested(message: String)

## "No mail" as a mail id. Zero is not this window's to spend: `roco-adf-wire` carries a mail id
## as the number the server sent, and the only place it treats one as absent is the fallback that
## catches a reply whose own id came back zero -- a case it exists because the client saw. `MailWin`
## opens and claims the row it is given whatever that row's id is, so the window's own "nothing
## here" has to be a number no mail can carry.
const NO_MAIL := -1

## The row's drawings live in the presenter with the rest of the list; these aliases keep the
## authored names reachable from the window.
const ROW_IDLE := RocoEdgeMailPresenter.ROW_IDLE
const ROW_OPEN := RocoEdgeMailPresenter.ROW_OPEN
const CHECK := RocoEdgeMailPresenter.CHECK
const CHECK_ON := RocoEdgeMailPresenter.CHECK_ON
const MARKS := RocoEdgeMailPresenter.MARKS

var _view: RocoEdgeMailSceneBindings
var _presenter: RocoEdgeMailPresenter

## The window's own typed seam. Everything it asks or listens for goes through this port; the
## adapter behind it is the only GDScript that reads the extension's native mail records.
var _port: RocoEdgeMailPort = null

var _items: Array[RocoEdgeMailRecords.Summary] = []
var _attachments: Array[RocoEdgeMailRecords.Attachment] = []
var _count := 0
var _page := 0
var _page_count := 0
## The mail the panel is showing, as an id the server's own list carries one of, or NO_MAIL.
var _open_id := NO_MAIL
## The mail the newest detail request was for. A press that lands while a reply is still in
## flight moves this rather than the panel, and the reply then asks again for what was wanted.
var _wanted_id := NO_MAIL
## The mail the request that is out right now was sent for, or NO_MAIL when none is. A reply speaks
## only for the request that carried it: the mail it names may not be the one it was asked about,
## and when it names none the host answers for the mail the request did. So this -- and not the
## reply's own word -- is what says which mail the reply is about and whether a press is still
## unanswered behind it.
var _asked_id := NO_MAIL
## The row the open mail sat on when it left the list without being asked to -- the last of its
## attachments taken, or the mail deleted. `MailWin` opens what slid into that slot on the list
## that follows, so this is the next mail, the one above it when it was the last row, and the
## empty page when it was the only one. Without the index every one of those cases reopens the
## top of the list instead, which reads as the window forgetting where the player was.
var _vacated_index := -1
var _chosen: Dictionary[int, bool] = {}
var _choose := false


func _ready() -> void:
	_view = RocoEdgeMailSceneBindings.bind(self)
	_presenter = RocoEdgeMailPresenter.new(_view)
	for index in range(_view.rows.size()):
		var hit := _view.rows[index].hit
		if hit != null:
			hit.pressed.connect(_press_row.bind(index))
	for index in range(_view.slots.size()):
		var hit := _view.slots[index].hit
		if hit != null:
			hit.pressed.connect(_claim_slot.bind(index))
	_view.toolbar.close.pressed.connect(_dismiss)
	_view.toolbar.multi_toggle.pressed.connect(_enter_choose)
	_view.toolbar.confirm.pressed.connect(_confirm_delete)
	_view.toolbar.cancel.pressed.connect(_leave_choose)
	_view.toolbar.choose_all_hit.pressed.connect(_toggle_choose_all)
	_view.detail.claim_all.pressed.connect(_claim_all)
	_view.detail.delete.pressed.connect(_delete_open)
	_view.pager.previous.pressed.connect(_turn.bind(-1))
	_view.pager.next.pressed.connect(_turn.bind(1))
	_reset()


## The port is the whole binding: this window reads no catalog, because every string it paints
## arrives on the mail record itself and every attachment icon resolves through a resource key
## on the port's asset surface. Null is the host-less mode the home entry still opens on.
func bind(port: RocoEdgeMailPort) -> void:
	if _port == port:
		return
	if _port != null:
		_port.inbox_ready.disconnect(_on_inbox_ready)
		_port.detail_ready.disconnect(_on_detail_ready)
		_port.detail_failed.disconnect(_on_detail_failed)
		_port.claimed.disconnect(_on_claimed)
		_port.deleted.disconnect(_on_deleted)
		_port.detach()
	_port = port
	var assets: Object = port.assets() if port != null else null
	for slot in _view.slots:
		slot.icon.bind(assets)
	if port != null:
		port.inbox_ready.connect(_on_inbox_ready)
		port.detail_ready.connect(_on_detail_ready)
		port.detail_failed.connect(_on_detail_failed)
		port.claimed.connect(_on_claimed)
		port.deleted.connect(_on_deleted)
	_reset()


## Open the window on whatever it was last showing. The 收件箱 is re-read on the way in, the way
## the client re-queries it when the plugin is raised, and the reply is what repaints the list
## and re-opens the mail the detail side was on.
func open() -> void:
	visible = true
	_render_list()
	_request_inbox()


## Re-read the inbox without changing what the window is showing. The server's
## `mail_received` push is the caller: the list is replaced only when the new reply lands,
## so a refused request leaves the old inbox in place. The caller owns the alert, because
## the push's own count and a refused read belong on one line rather than two notices.
func refresh_inbox() -> bool:
	if _port == null:
		return false
	if _port.inbox_pending():
		# The reply already on its way is this refresh; it will repaint the list.
		return true
	return _port.request_inbox()


## Everything the window is showing comes off one host, so binding another (or none) drops all
## of it: the list, the open mail, the ticks and the grid. A window with no host still opens --
## the home entry has to reach it -- and simply stays on its empty state.
func _reset() -> void:
	_items = []
	_attachments = []
	_count = 0
	_page = 0
	_page_count = 0
	_open_id = NO_MAIL
	_wanted_id = NO_MAIL
	_asked_id = NO_MAIL
	_vacated_index = -1
	_chosen.clear()
	_choose = false
	_render_list()
	_render_detail_idle()


# --- the list --------------------------------------------------------------

func _render_list() -> void:
	_page_count = maxi(1, int(ceil(float(_items.size()) / maxi(_view.rows.size(), 1))))
	_page = clampi(_page, 0, _page_count - 1)
	_presenter.render_list(
		_items, _count, _page, _page_count, _marked_id(), _chosen, _choose, _all_chosen()
	)


## The mail the list marks as open: the one the panel is showing, or the one the last press asked
## for while that request is still on the way. This is what puts the plate's move on the press
## rather than on the round trip the reply takes.
func _marked_id() -> int:
	if _wanted_id != NO_MAIL and _wanted_id != _open_id:
		return _wanted_id
	return _open_id


func _item_at(index: int) -> RocoEdgeMailRecords.Summary:
	if index < 0 or index >= _items.size():
		return null
	return _items[index]


## Where a mail sits on the list the window is showing, or -1 for one it is not. The retire paths
## read this while the row is still drawn, because it is the index the reply then walks to.
func _index_of(mail_id: int) -> int:
	for index in range(_items.size()):
		if _items[index].mail_id == mail_id:
			return index
	return -1


## Walks the panel off a mail that left the list without being asked to -- the last of its
## attachments taken, or the mail deleted. Its slot is remembered for the list that follows, and
## the panel stops naming it. A mail that was never on the list is -1 and retires to the top.
func _retire(mail_id: int) -> void:
	_vacated_index = _index_of(mail_id)
	_open_id = NO_MAIL
	_wanted_id = NO_MAIL


## The item indices the current page is showing. The ticks live on the mail's own id, so a page
## turn carries them and 全选 is only ever about the page in front of you.
func _page_items() -> Array[int]:
	var stride := _view.rows.size()
	var begin := _page * stride
	var indices: Array[int] = []
	for index in range(begin, mini(begin + stride, _items.size())):
		indices.append(index)
	return indices


func _all_chosen() -> bool:
	var indices := _page_items()
	if indices.is_empty():
		return false
	for index: int in indices:
		if not _chosen.has(_items[index].mail_id):
			return false
	return true


func _turn(step: int) -> void:
	var wanted := _page + step
	if wanted < 0 or wanted >= _page_count:
		return
	_page = wanted
	_render_list()


# --- the delete mode -------------------------------------------------------

## `MailWin.initMailList` leaves `deletBtn` on frame 1, so the mode starts off and 多选删除 is
## what the toolbar shows. Entering it is the client's frame 2: the rows grow their boxes, 全选
## rides the pager's line and the two buttons replace the one.
func _enter_choose() -> void:
	if _choose:
		return
	_choose = true
	_render_list()


func _leave_choose() -> void:
	if not _choose:
		return
	_choose = false
	_chosen.clear()
	_render_list()


## `onMailItemSelect` does both things at once: the press opens the mail, and while the mode is
## on it also flips that row's tick.
func _press_row(row: int) -> void:
	var summary := _item_at(_page * _view.rows.size() + row)
	if summary == null:
		return
	var mail_id := summary.mail_id
	if _choose:
		if _chosen.has(mail_id):
			_chosen.erase(mail_id)
		else:
			_chosen[mail_id] = true
	# The request comes first because the repaint below reads the id it carries: the client's own
	# press moves the plate in the same frame, and a click that only lands once the round trip
	# returns reads as a click that did not land at all.
	_request_detail(mail_id)
	_render_list()


func _toggle_choose_all() -> void:
	if not _choose:
		return
	var clearing := _all_chosen()
	for index: int in _page_items():
		var mail_id := _items[index].mail_id
		if clearing:
			_chosen.erase(mail_id)
		else:
			_chosen[mail_id] = true
	_render_list()


func _confirm_delete() -> void:
	if not _choose or _chosen.is_empty():
		return
	if not RocoEdgeHostBinding.require_host(_port, self, "_confirm_delete"):
		return
	if _port.delete_pending():
		return
	# The ids are sorted so the request reads the same however the dictionary happened to
	# iterate; the reply names what actually went, which is what the rows retire on.
	var ids := PackedInt32Array()
	for mail_id: int in _chosen.keys():
		ids.append(int(mail_id))
	ids.sort()
	# The refusal `_request_inbox` reports, for the same reason: no ready session answers nothing
	# at all, so a delete that never went out has to say so rather than leave the rows standing.
	var admission: RocoEdgeRequestAdmission = _port.delete_mail(ids)
	if admission == null or not admission.is_accepted():
		_report_refusal(admission)


# --- the detail side -------------------------------------------------------

## `SysMailContent.reset()`: every field blank and both actions gone, which is what the panel
## shows while no mail is open and what the empty inbox leaves behind it.
func _render_detail_idle() -> void:
	_presenter.render_detail_idle()


## One mail's page. `summary` and `detail` are the pair the host sends together, because the
## request itself is what marks the mail read: the row's mark and the badge both move with the
## same reply that carries the body.
##
## `mail_id` is the host's own attribution of that pair and not the id inside the reply, because
## the two are not always the same mail: a reply whose serial number came back zero names none, and
## the host answers for the mail it was asked about -- which is what the H5 client reads off
## `response.mailId` and keys its own detail cache by. Reading the payload instead leaves the panel
## on id zero, and every claim and delete off it then has nothing to name.
func _render_detail(
	summary: RocoEdgeMailRecords.Summary, content: String,
	attachments: Array[RocoEdgeMailRecords.Attachment], mail_id: int
) -> void:
	_open_id = mail_id
	# The authored grid is the whole of what the window can draw, tick or hand back, so a longer
	# list is cut here, once, rather than at each of those three readers -- a claim sent for a slot
	# past the twelfth is one the player can neither see nor click.
	_attachments = []
	for index in mini(attachments.size(), _view.slots.size()):
		_attachments.append(attachments[index])
	_presenter.render_detail(summary, content, _attachments)


func _claimable_ids() -> PackedInt32Array:
	var ids := PackedInt32Array()
	for attach in _attachments:
		if attach.claimable():
			ids.append(attach.attach_id)
	return ids


func _claim_slot(index: int) -> void:
	if index < 0 or index >= _attachments.size():
		return
	var attach := _attachments[index]
	if not attach.claimable():
		return
	_claim(attach.attach_id)


## A write the host did not take: `null` is the host-less base port, anything else
## carries the host's own reason, which is more useful than "not sent".
func _report_refusal(admission: RocoEdgeRequestAdmission) -> void:
	notice_requested.emit(admission.refusal_text() if admission != null else NOT_SENT_NOTE)


func _claim(attach_id: int) -> void:
	if not RocoEdgeHostBinding.require_host(_port, self, "_claim"):
		return
	if _open_id == NO_MAIL or _port.claim_pending():
		return
	var admission: RocoEdgeRequestAdmission = _port.claim_attachment(_open_id, attach_id)
	if admission == null or not admission.is_accepted():
		_report_refusal(admission)


func _claim_all() -> void:
	if not RocoEdgeHostBinding.require_host(_port, self, "_claim_all"):
		return
	if _open_id == NO_MAIL or _port.claim_pending():
		return
	var ids := _claimable_ids()
	if ids.is_empty():
		# `openAllAttaches` says so rather than sending a request with nothing in it.
		notice_requested.emit("你的附件已经全部领取完！")
		return
	var admission: RocoEdgeRequestAdmission = _port.claim_attachments(_open_id, ids)
	if admission == null or not admission.is_accepted():
		_report_refusal(admission)


func _delete_open() -> void:
	if not RocoEdgeHostBinding.require_host(_port, self, "_delete_open"):
		return
	if _open_id == NO_MAIL or _port.delete_pending():
		return
	var admission: RocoEdgeRequestAdmission = _port.delete_mail(PackedInt32Array([_open_id]))
	if admission == null or not admission.is_accepted():
		_report_refusal(admission)


# --- requests and replies --------------------------------------------------
#
# One request per command is in flight at a time, and the port is what says so: `*_pending()` is
# the host's own ledger of the requests it has not answered yet. A copy of that ledger here would
# outlive the case it matters in -- the host retires a request whose view is gone and answers it
# with nothing at all, so a flag of this window's would stay set while the host's was already
# clear, and every later claim, delete or refresh of the session would return before it was sent.

## The `false` here is the host's other refusal, the one the pending test above cannot see: no ready
## session. It never resolves on its own and it comes with no reply and no failure signal, so the
## window stays on the list it already has -- which is why the line goes up to the shell's alert
## rather than being dropped, the same one a claim's own refusal takes.
func _request_inbox() -> void:
	if _port == null or _port.inbox_pending():
		return
	if not _port.request_inbox():
		notice_requested.emit(NOT_SENT_NOTE)


## One detail request in flight at a time. A press that arrives while one is out moves the
## wanted id and the reply asks again, so a burst of clicks cannot leave the panel showing the
## mail before the last one.
func _request_detail(mail_id: int) -> void:
	if mail_id == NO_MAIL:
		return
	_wanted_id = mail_id
	_flush_detail_request()


func _flush_detail_request() -> void:
	if _port == null or _wanted_id == NO_MAIL or _port.detail_pending():
		return
	if not _port.request_detail(_wanted_id):
		notice_requested.emit(NOT_SENT_NOTE)
		return
	_asked_id = _wanted_id


func _on_inbox_ready(inbox: RocoEdgeMailRecords.Inbox) -> void:
	if inbox == null:
		return
	_items = inbox.items
	_count = inbox.count
	if _items.is_empty():
		_open_id = NO_MAIL
		_wanted_id = NO_MAIL
		# A slot from before this list is spent: the next mail to arrive opens on its own account
		# rather than on a row that no longer exists.
		_vacated_index = -1
		_render_list()
		_render_detail_idle()
		return
	# `MailWin` opens the list's first mail as soon as the list lands, so the detail side is
	# never blank while there is something to read. A mail it was already showing keeps its
	# place instead, because re-opening the first one after every claim would move the page out
	# from under the attachment the player just took.
	var wanted := _open_id if _index_of(_open_id) >= 0 else NO_MAIL
	if wanted == NO_MAIL:
		# The mail the panel was on is not in this list any more. `MailWin` opens whatever slid
		# into the slot it held, which is the next mail -- and the one above it when it was the
		# last row, because that index is clamped to the list that is left. A mail that retired
		# anywhere else was never on the list to begin with and the top is the only answer; a
		# stale id must not answer as the open mail either way.
		_open_id = NO_MAIL
		var fallback := clampi(_vacated_index, 0, _items.size() - 1)
		_vacated_index = -1
		wanted = _items[fallback].mail_id
	# The request comes before the repaint, because the repaint reads the id it carries: that is
	# what puts the row's mark on the list's own reply rather than one round trip after it.
	_request_detail(wanted)
	_render_list()


func _on_detail_ready(result: RocoEdgeMailRecords.Detail) -> void:
	# The request this answers, which is the only thing that says what the reply is about. It is
	# read before the reply is, and cleared with it, so a press that lands while this runs is
	# plainly a press the reply did not answer.
	var asked := _asked_id
	_asked_id = NO_MAIL
	if result == null:
		return
	# The badge is not re-read here even though the reply carries one: a detail reply's `mailCount`
	# is the one mail it is about, so `MailWin` never touches `txtCount` off it and neither does
	# this window. Only the 收件箱 reply moves the header, which is why every path that can drop a
	# mail off the list asks for the inbox again.
	if result.summary == null or not result.has_detail:
		# The mail was already gone when the request reached the server. The badge still
		# describes the inbox after it, so the list is asked again rather than left a mail stale
		# -- and the pane walks off the slot it was on, as it does for a mail this window
		# retired itself, rather than back to the top of the list. The slot is the asked mail's:
		# the panel may have moved on to another mail since that request went out.
		_retire(asked)
		_request_inbox()
		return
	_render_detail(result.summary, result.content, result.attachments, result.mail_id)
	_render_list()
	# Only a press that landed while this was in flight asks again, and `asked` is what says whether
	# one did: a reply that names another mail than the one it was asked about, or names none at all,
	# is still the answer to that request. Re-asking off the reply's own word instead turns such a
	# reply into a request every round trip for as long as the mail stays open, which is a window
	# that floods the server and never settles on a mail.
	if asked != NO_MAIL and _wanted_id != asked:
		_flush_detail_request()


func _on_detail_failed() -> void:
	var asked := _asked_id
	_asked_id = NO_MAIL
	if asked != NO_MAIL and _wanted_id != asked and _wanted_id != NO_MAIL:
		_flush_detail_request()
	else:
		_wanted_id = _open_id
	_render_list()


## One claim reply, and it is about the whole mail: the host forwards the shared runtime's
## typed per-attachment results and unknown-outcome failures without folding them. The line
## below follows the same policy as the Desktop client -- unknown-outcome failure first, then
## the first rejected attachment -- and `deleted` is the mail's own verdict.
func _on_claimed(outcome: RocoEdgeMailRecords.Claim) -> void:
	if outcome == null:
		return
	var failure := outcome.first_failure_message()
	if not failure.is_empty():
		notice_requested.emit(failure)
	if outcome.deleted:
		# `deleted` is the client's own verdict that the mail went with the last of its
		# attachments, so the row retires here instead of being read back one round trip later.
		# Where it sat is what the list that follows opens next, so that is read while it is still
		# here.
		_retire(_open_id)
		_request_inbox()
		return
	if outcome.summary != null and outcome.has_detail:
		_render_detail(outcome.summary, outcome.content, outcome.attachments, outcome.mail_id)
	else:
		# A claim reply carries no detail of its own, so the mail is read back rather than
		# repainted from the reply -- the same refresh the H5 panel does
		# after a claim, and the only thing that moves the cell's 已领取 flag, its button state and
		# 一键领取's own. Without it a claim that worked leaves the grid exactly as it was, which
		# reads as a click that did nothing.
		_request_detail(outcome.mail_id)
	_render_list()


func _on_deleted(deleted: RocoEdgeMailRecords.Deleted) -> void:
	if deleted == null:
		return
	# The reply names what actually went, so a mail that had already expired cannot be retired
	# off a request that mentioned it.
	for mail_id: int in deleted.mail_ids:
		_chosen.erase(int(mail_id))
		if int(mail_id) == _open_id:
			_retire(_open_id)
	# The mode is over: the button that confirmed it has done its job, and the toolbar goes back
	# to the frame the client opens on. Drawn on the reply rather than on the list that follows
	# it, because until the rows are repainted the window would still show the ticks and the
	# pair the mode owns while its own state says the mode is off.
	_choose = false
	_render_list()
	_request_inbox()


func _exit_tree() -> void:
	bind(null)
