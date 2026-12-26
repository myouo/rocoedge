extends RocoEdgeOfficialWindow
class_name RocoEdgeOfficialSpiritBook

## The 图鉴 window is scene-owned. This script is the coordinator: it wakes the nodes the
## scene authored -- which book is open, which page of it, which species the right page is
## showing -- and every value it writes comes from the host: the book's own page, the player's
## marks on the species, and the species' record. It never constructs, reparents or frees a
## node, so the authored tree is the whole tree at every moment.
##
## The scene's nodes are projected once by `RocoEdgeSpiritBookSceneBindings`, the family walk
## and field geometry live in `RocoEdgeSpiritBookChain`, and the drawing lives in
## `RocoEdgeSpiritBookPresenter`. What stays here is the host seam: the page query, the mark
## query, the definition cache and the window's own open/page/selection state.

## A line the window has no field for: the marks read the host would not take. The shell owns the
## surface that shows it, because the alert it uses outranks every overlay on the canvas.
signal notice_requested(message: String)
signal storage_requested

## The rail's four books, in rail order, keyed by the ids the client's own book table uses:
## the page query, the player's marks and the 拥有种类 line are all keyed by them. Each book
## owns a title, a selected-tab banner and a tab label; opening one toggles `visible` on all
## three rather than rewriting the tree. The page plate and the close button belong to the
## window rather than to a book -- the four frames' pages are identical -- so neither is a
## slot here.
##
## `suffix` is the art frame's number and is not the id. 近期新宠 is `SpiritBooks.xml`'s
## `id="1"` -- the plugin's own `showBook|1` -- drawn on `cls://BookBG3`; reading that 3 as the
## book's id asks the host for a book the config does not have, and the page comes back empty.
##
## `tab` is the bound rail entry, paired here at bind time: the book's identity and the node
## that opens it travel together, so no caller walks a book list and a tab list in step.
class BookTab:
	var id: int
	var suffix: String
	var tab: RocoEdgeSpiritBookSceneBindings.Tab

	func _init(book_id: int, book_suffix: String) -> void:
		id = book_id
		suffix = book_suffix


## The rail belongs to the window instance: process-lifetime state would outlive every book the
## shell builds, and the lifecycle audit forbids `static var`.
var _books: Array[BookTab] = _authored_books()


static func _authored_books() -> Array[BookTab]:
	return [
		BookTab.new(1, "03"),
		BookTab.new(10, "10"),
		BookTab.new(11, "11"),
		BookTab.new(12, "12"),
	]

## One page is the grid the book draws, and the host pages the book by it.
const PAGE_SIZE := RocoEdgeSpiritBookSceneBindings.CARD_ROWS \
	* RocoEdgeSpiritBookSceneBindings.CARD_COLUMNS

## The client greys a skin by the player's own skin list, which the host's 图鉴 reply does not
## carry, so skin entries are drawn at full colour: greying every one of them would claim the
## player owns no skins at all. Which ids are skins is the key class's answer, not a range here.

var _view: RocoEdgeSpiritBookSceneBindings
var _presenter: RocoEdgeSpiritBookPresenter

var _catalog: RocoEdgeOfficialCatalog
var _book := 0
var _page := 0
var _page_count := 0
## The page's typed entry records, projected straight from the host payload.
var _entries: Array[RocoEdgeSpiritBookEntry] = []
var _selected: RocoEdgeSpiritBookEntry = null
## The host payloads are duck-typed by the checks, which model them as RefCounted.
var _ownership: RefCounted = null
var _marks_failed := false
var _definitions: Dictionary[int, RefCounted] = {}
var _port: RocoEdgeSpiritBookPort = null


func _ready() -> void:
	_view = RocoEdgeSpiritBookSceneBindings.bind(self, _suffixes())
	_presenter = RocoEdgeSpiritBookPresenter.new(_view, _lookups())
	_bind_books()
	# The portrait cannot place a spirit without the catalog; the binding below supplies it.
	if _view.portrait != null:
		_view.portrait.configure_placement(RocoEdgeOfficialPetPreview.Placement.SPIRIT_BOOK)
	_view.close.pressed.connect(_dismiss)
	if _view.detail_storage != null:
		_view.detail_storage.pressed.connect(_open_storage)
	for index in range(_view.cards.size()):
		var hit := _view.cards[index].hit
		if hit != null:
			hit.pressed.connect(_select_card.bind(index))
	_view.pager.previous.pressed.connect(_turn.bind(-1))
	_view.pager.next.pressed.connect(_turn.bind(1))
	_show_tabs(0)
	_render_cards()
	_render_detail()


## Pair each authored book with the rail entry bound for it. This is the one place the book
## table and the scene's tab order are walked together.
func _open_storage() -> void:
	_dismiss()
	storage_requested.emit()


func _bind_books() -> void:
	for index in range(mini(_books.size(), _view.tabs.size())):
		var book := _books[index]
		book.tab = _view.tabs[index]
		if book.tab.hit != null:
			book.tab.hit.pressed.connect(show_book.bind(index))


func _suffixes() -> PackedStringArray:
	var suffixes := PackedStringArray()
	for book in _books:
		suffixes.append(book.suffix)
	return suffixes


## The four reads the presenter makes into this window's records: the raw mark, the family
## mark, the definition cache and the skin test.
func _lookups() -> RocoEdgeSpiritBookPresenter.Lookup:
	var lookup := RocoEdgeSpiritBookPresenter.Lookup.new()
	lookup.state = _state
	lookup.icon_state = _icon_state
	lookup.definition = _definition
	lookup.is_skin = _skin
	return lookup


## Both inputs are part of the binding, the way the pet preview's are: the portrait cannot
## place a spirit without the catalog, and binding "no port" to a host-less run is how it
## gets one. Everything the window is showing is dropped with the old port, because none of
## it belongs to the new one.
func bind(port: RocoEdgeSpiritBookPort, catalog: RocoEdgeOfficialCatalog) -> void:
	if _port == port and _catalog == catalog:
		return
	if _port != null:
		_port.spirit_book_states_ready.disconnect(_on_marks_ready)
		_port.spirit_book_states_failed.disconnect(_on_marks_failed)
		_port.role_detail_ready.disconnect(_on_role_detail_ready)
		_port.detach()
	_port = port
	_catalog = catalog
	_ownership = null
	_marks_failed = false
	_definitions.clear()
	_entries = []
	_selected = null
	var assets: Object = _port.assets() if _port != null else null
	for card in _view.cards:
		card.icon.bind(assets)
	for badge in _view.properties:
		badge.bind(assets)
	if _view.portrait != null:
		_view.portrait.bind(assets, catalog)
	if _port != null:
		_port.spirit_book_states_ready.connect(_on_marks_ready)
		_port.spirit_book_states_failed.connect(_on_marks_failed)
		_port.role_detail_ready.connect(_on_role_detail_ready)
	_render_cards()
	_render_detail()


## Open the window on the book it was last showing. The 小主人 line is re-read on the way in
## because the player can have changed while the window was closed.
##
## A window with no host still opens: the home entry has to reach it, and an unanswered book
## leaves the grid empty rather than the window refusing to appear. `_load_page` is where the
## missing host is reported.
func open() -> void:
	visible = true
	_render_owner()
	_request_marks()
	show_book(_book)


## Open one of the four books at its own first page. The pager is asked again on the way in:
## the client re-reads the book's list when a book is opened, and a page is a small reply. A
## book the host cannot answer for yet is left empty rather than stale, and the next open asks
## again -- `spirit_book_page` answers "not loaded" while a session is still coming up.
func show_book(book: int) -> void:
	var next := clampi(book, 0, _books.size() - 1)
	if next != _book or _port == null:
		# A page kept across an UNAVAILABLE reply belongs to the book that asked for it.
		# Switching books has no such page yet, and a host-less window shows no page at
		# all, so drop the old cards rather than leave them under the new title.
		_book = next
		_entries.clear()
		_selected = null
		_page = 0
		_page_count = 0
		show_page()
		_render_cards()
		_render_detail()
	_show_tabs(_book)
	# 拥有种类 is the opened book's own line, so it moves with the rail rather than only when the
	# window is opened: the mark reply carries every book's counts at once.
	_render_owner()
	_load_page(0)


func _show_tabs(chosen: int) -> void:
	_presenter.show_tabs(chosen)


func _load_page(page: int) -> void:
	if not RocoEdgeHostBinding.require_host(_port, self, "_load_page"):
		return
	var asked := 0 if page <= 0 else mini(page, maxi(_page_count - 1, 0))
	var result: RefCounted = _port.spirit_book_page(_books[_book].id, asked, PAGE_SIZE)
	match int(result.status()):
		RocoEdgeSpiritBookPage.MISSING:
			# The book has no such page: that is the host's settled "not owned" answer.
			_entries = []
			_page = 0
			_page_count = 0
			_selected = null
			show_page()
			_render_cards()
			_render_detail()
			return
		RocoEdgeSpiritBookPage.UNAVAILABLE:
			# The query failed, so this is not evidence about ownership. Keep the page
			# the player was reading and say which refusal arrived instead of painting
			# an empty book as if the species had gone missing.
			notice_requested.emit(_unavailable_page_message(result))
			return
		RocoEdgeSpiritBookPage.FOUND:
			pass
	_entries.clear()
	for entry: RocoEdgeSpiritBookEntry in result.entries():
		_entries.append(entry)
	_page = int(result.page_index())
	_page_count = int(result.page_count())
	show_page()
	_render_cards()
	# The client drops its selection with the page (`_detailId = 0` in `render()`), which
	# leaves the detail side blank until a card is pressed. This scene has no blank detail to
	# show, so the page's own first entry is selected instead: the page then reads the same
	# before and after a press, and a press still moves the detail side.
	_select_card(0)


## The host's UNAVAILABLE reply carries a code and a server line. Both are the player's
## evidence; the checks' duck-typed page has neither, so read them only when present.
func _unavailable_page_message(result: RefCounted) -> String:
	var code := str(result.error_code()) if result.has_method("error_code") else ""
	var detail := str(result.error_message()) if result.has_method("error_message") else ""
	if detail.is_empty():
		return "图鉴读取失败%s，请稍后重试。" % ("（%s）" % code if not code.is_empty() else "")
	if code.is_empty():
		return "图鉴读取失败：%s" % detail
	return "图鉴读取失败（%s）：%s" % [code, detail]


func show_page() -> void:
	_presenter.render_page(_page, _page_count)


func _turn(step: int) -> void:
	var wanted := _page + step
	if wanted < 0 or (_page_count > 0 and wanted >= _page_count):
		return
	_load_page(wanted)


func _render_cards() -> void:
	_presenter.render_cards(_entries)


func _select_card(index: int) -> void:
	if index < 0 or index >= _entries.size():
		return
	_selected = _entries[index]
	_render_detail()


func _render_detail() -> void:
	_presenter.render_detail(_selected)


## The 小主人 and 拥有种类 lines, off the player's own record and the book's own counts. The
## 图鉴 mark reply carries the counts for every book at once, so the line can be written
## before the book it belongs to has been opened.
func _render_owner() -> void:
	var nickname := ""
	if _port != null and _port.account_role_detail_available():
		var detail: RefCounted = _port.account_role_detail()
		if detail != null:
			nickname = str(detail.nickname())
	if nickname.strip_edges().is_empty():
		nickname = "未知"
	_presenter.render_owner(nickname, _owned_line())


func _owned_line() -> String:
	if _ownership == null:
		return ""
	var count: RefCounted = _ownership.count_for(_books[_book].id)
	if count == null:
		return ""
	return "%d/%d" % [int(count.owned()), int(count.total())]


func _request_marks() -> void:
	if _port == null:
		return
	# `query_spirit_book_states` refuses a second request while one is in flight, and its own
	# pending flag is what it checks -- mirroring that count here would be a second copy of a
	# state the host already keeps, and the two could drift.
	if _port.spirit_book_states_pending():
		return
	# The other refusal the host has is the one with no reply behind it: no ready session. Every
	# page then keeps the marks `_state()` falls back to -- the species reads as the player's --
	# and no second request is coming, so the window says which number to distrust rather than
	# leaving every card owned for the rest of the session.
	_marks_failed = false
	if not bool(_port.query_spirit_book_states()):
		_marks_failed = true
		notice_requested.emit(NOT_SENT_NOTE)


func _on_marks_ready(ownership: RefCounted) -> void:
	_marks_failed = false
	_ownership = ownership
	_render_owner()
	_render_cards()
	_render_detail()


func _on_marks_failed(detail: String) -> void:
	_marks_failed = true
	var note := "图鉴拥有状态读取失败：%s，当前未显示已拥有标记，请重新打开图鉴重试。" % detail if not detail.is_empty() else "图鉴拥有状态读取失败，当前未显示已拥有标记，请重新打开图鉴重试。"
	notice_requested.emit(note)
	_render_owner()
	_render_cards()
	_render_detail()


func _on_role_detail_ready(_detail: RefCounted) -> void:
	_render_owner()


## The three-state mark the client paints a card by, and the one the chain's own step painter
## reads raw. `DataProxy.getIconState` is `isSingeUnknow`, then `isSingleNotGray`, then FIND,
## and the host folds it -- the "?" face is for a species *and* every form below it unseen,
## colour is for a family any form of which is or was the player's, and a species merely met is
## grey under its own name. The family walk needs the evolution table, which is the archive's.
func _icon_state(spirit_id: int) -> int:
	if _ownership == null:
		return RocoEdgeSpiritBookOwnership.STATE_FOUND if _marks_failed else RocoEdgeSpiritBookOwnership.STATE_CAUGHT
	return int(_ownership.family_state(spirit_id))


func _state(spirit_id: int) -> int:
	if _ownership == null:
		# Until the marks arrive every species reads as the player's, which is what the scene
		# was authored to show; if the query failed or could not be sent, show grey instead of
		# falsely claiming ownership for the whole book.
		return RocoEdgeSpiritBookOwnership.STATE_FOUND if _marks_failed else RocoEdgeSpiritBookOwnership.STATE_CAUGHT
	return int(_ownership.state(spirit_id))


func _skin(spirit_id: int) -> bool:
	return RocoEdgeResourceKey.is_skin_visual_id(spirit_id)


func _definition(spirit_id: int) -> RefCounted:
	if spirit_id <= 0 or _port == null:
		return null
	# "The host has not loaded its pet table yet" is not an answer about the species, so it is
	# the one reply that is not kept: the species' page would otherwise stay blank for the
	# rest of the session off a lookup that happened a moment too early.
	var cached: RefCounted = _definitions.get(spirit_id)
	if cached != null and int(cached.status()) != RocoEdgePetDefinition.UNAVAILABLE:
		return cached
	var definition: RefCounted = _port.pet_definition(spirit_id)
	if int(definition.status()) != RocoEdgePetDefinition.UNAVAILABLE:
		_definitions[spirit_id] = definition
	return definition


func _exit_tree() -> void:
	bind(null, _catalog)
