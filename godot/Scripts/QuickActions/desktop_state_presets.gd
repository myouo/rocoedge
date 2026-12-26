extends Control
class_name RocoEdgeDesktopStatePresets

signal modal_changed
signal appearance_requested
signal feedback_changed(message: String)
signal run_state_changed
enum LoadState { COLD, LOADING, READY, FAILED }
enum Request { NONE, READ, SAVE, DELETE, EXECUTE, SETTINGS }
const PAGE_SIZE := 4
var _dialog_viewport := Rect2()
var _dialog_scale := Vector2.ONE
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _layout_binding := RocoEdgeHostBinding.new()
var _library: RocoEdgePreparationLibrary
var _presets: Array[RocoEdgeStatePreset] = []
var _selected_id := ""
var _page := 0
var _load_state := LoadState.COLD
var _request := Request.NONE
var _read_waiting := false
var _read_waiting_reload := false
var _account_identity := 0
var _failure_serial := 0
var _delete_library: RocoEdgePreparationLibrary
var _delete_preset: RocoEdgeStatePreset
var _battle_preparation: RocoEdgeDesktopBattlePreparation
var _automatic_page := 0
var _automatic_selection := ""
var _automatic_enabled := false
var _automatic_dirty := false
var _catalog: RocoEdgeOfficialCatalog
var _pets: Array[RocoEdgeQuickPet] = []
## Last name-anchor judgment sourced from a real roster. A quick-action refresh
## can report no roster while its new snapshot is in flight; that is not proof
## that every anchored pet exists, so keep this judgment until a roster returns.
var _name_issues_cache: Dictionary[String, String] = {}
@onready var _editor: RocoEdgeDesktopStatePresetEditor = %Editor

func _ready() -> void:
	for i: int in range(PAGE_SIZE): (get_node("%%Preset%d" % i) as RocoEdgeMobileQuickChoice).activated.connect(_select.bind(i))
	%Previous.pressed.connect(_turn.bind(-1))
	%Next.pressed.connect(_turn.bind(1))
	%New.pressed.connect(_edit.bind(true))
	%Edit.pressed.connect(_edit.bind(false))
	%Delete.pressed.connect(_request_delete)
	$DeleteConfirmation/Frame/Actions/Confirm.pressed.connect(_delete)
	$DeleteConfirmation/Frame/Actions/Cancel.pressed.connect(_close_delete)
	_layout_binding.connect_to(get_viewport(),&"size_changed",_fit_dialogs)
	if has_node("%Run"):
		%Run.pressed.connect(_run)
	%Retry.pressed.connect(_read.bind(true))
	_editor.modal_changed.connect(modal_changed.emit)
	_editor.appearance_requested.connect(appearance_requested.emit)
	_editor.save_requested.connect(_save)
	_editor.reload_requested.connect(_read.bind(true))
	visibility_changed.connect(func() -> void:
		if visible: _ensure_read()
		else: close_dialogs())

func set_mobile_metrics(viewport: Rect2, scale: Vector2) -> void:
	_dialog_viewport = viewport
	_dialog_scale = scale
	_editor.set_mobile_metrics(viewport,scale)
	if $DeleteConfirmation.visible: _fit_dialogs()

func _close_delete() -> void:
	var was_visible: bool = $DeleteConfirmation.visible
	$DeleteConfirmation.hide()
	if was_visible: modal_changed.emit()

func set_appearance(value: Theme, dark: bool) -> void:
	theme = value
	_editor.set_appearance(value,dark)
	$DeleteConfirmation/Frame.theme = value
	$DeleteConfirmation/Backdrop.theme = value

func set_battle_preparation(view: RocoEdgeDesktopBattlePreparation) -> void:
	if _battle_preparation != null and is_instance_valid(_battle_preparation):
		_disconnect_battle_preparation(_battle_preparation)
	_battle_preparation = view
	if view == null:
		return
	_connect_view_signal(view, &"preset_selected", _choose_automatic_preset)
	_connect_view_signal(view, &"page_changed", _turn_automatic_page)
	_connect_view_signal(view, &"mode_changed", _set_automatic_mode)
	_connect_view_signal(view, &"apply_requested", _apply_automatic)
	_connect_view_signal(view, &"read_requested", _on_automatic_read_requested)


func _disconnect_battle_preparation(view: RocoEdgeDesktopBattlePreparation) -> void:
	_disconnect_view_signal(view, &"preset_selected", _choose_automatic_preset)
	_disconnect_view_signal(view, &"page_changed", _turn_automatic_page)
	_disconnect_view_signal(view, &"mode_changed", _set_automatic_mode)
	_disconnect_view_signal(view, &"apply_requested", _apply_automatic)
	_disconnect_view_signal(view, &"read_requested", _on_automatic_read_requested)


func _connect_view_signal(view: RocoEdgeDesktopBattlePreparation, signal_name: StringName, callback: Callable) -> void:
	if not view.is_connected(signal_name, callback):
		view.connect(signal_name, callback)

func _disconnect_view_signal(view: RocoEdgeDesktopBattlePreparation, signal_name: StringName, callback: Callable) -> void:
	if view.is_connected(signal_name, callback):
		view.disconnect(signal_name, callback)


func _on_automatic_read_requested() -> void:
	_read(true)

func _exit_tree() -> void:
	_layout_binding.disconnect_all()
	bind(null)
func bind(host: Variant) -> void:
	_binding.disconnect_all()
	_host = host
	reset_state()
	if host == null: return
	if not host.has_method("preparation_read"): return
	_account_identity = _current_account_identity()
	_binding.connect_to(host,&"preparation_changed",_on_changed)
	_binding.connect_to(host,&"preparation_saved",_on_saved)
	_binding.connect_to(host,&"preparation_failed",_on_failed)
	_binding.connect_to(host,&"quick_actions_changed",_resume_read)
	_binding.connect_to(host,&"account_state_changed",_on_account_changed)
	_ensure_read()

func configure(pets: Array[RocoEdgeQuickPet], potions: Array[RocoEdgeQuickHpPotion], catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog
	_pets.assign(pets)
	_editor.configure(pets,potions,catalog)

func reset_state() -> void:
	close_dialogs()
	if is_node_ready(): _editor.reset_state()
	_library = null
	_presets.clear()
	_pets.clear()
	_name_issues_cache.clear()
	_selected_id = ""
	_automatic_page = 0
	_automatic_selection = ""
	_automatic_enabled = false
	_automatic_dirty = false
	if _battle_preparation != null: _battle_preparation.show_status("")
	_page = 0
	_load_state = LoadState.COLD
	_request = Request.NONE
	_read_waiting = false
	_read_waiting_reload = false
	_account_identity = 0
	_delete_library = null
	_delete_preset = null
	if is_node_ready(): refresh()

func _selected() -> RocoEdgeStatePreset:
	for preset: RocoEdgeStatePreset in _presets:
		if preset.id() == _selected_id: return preset
	return null

func refresh() -> void:
	if not is_node_ready(): return
	_ensure_read()
	var issues := _name_issues()
	var pages := maxi(1,ceili(float(_presets.size())/PAGE_SIZE))
	_page = clampi(_page,0,pages-1)
	for i: int in range(PAGE_SIZE):
		var index := _page*PAGE_SIZE+i
		var button := get_node("%%Preset%d" % i) as RocoEdgeMobileQuickChoice
		button.visible = index < _presets.size()
		if index < _presets.size():
			var preset := _presets[index]
			# An unusable name anchor greys the entry but keeps it selectable so
			# the user can still edit it back to a slot or another pet.
			var library_id := _library.get_instance_id() if _library != null else 0
			button.show_choice(StringName("%s:%d" % [preset.id(),library_id]),preset.display_name(),"%d 条规则" % preset.rules().size(),preset.id() == _selected_id,not issues.has(preset.id()),true)
	(%Page as Label).text = "%d / %d" % [_page+1,pages]
	(%Previous as Button).disabled = _page == 0
	(%Next as Button).disabled = _page+1 >= pages
	var selected := _selected()
	var selected_issue: String = issues.get(_selected_id,"")
	var pending: bool = _host != null and (_host.quick_actions_pending() or _host.quick_actions_running())
	var online: bool = _host != null and _host.account_session_online()
	var ready := _library != null and _load_state == LoadState.READY
	(%New as Button).disabled = not ready or pending
	(%Edit as Button).disabled = not ready or selected == null or pending
	(%Delete as Button).disabled = not ready or selected == null or pending
	# Presets are local and shared by every account; only executing one needs
	# the current session's roster, and a pet name absent here cannot run.
	if has_node("%Run"):
		(%Run as Button).disabled = not can_run()
	%Retry.visible = true
	(%Retry as Button).text = ("重试" if _load_state == LoadState.FAILED else "重读") if _editor.touch_layout else ("重新读取预设" if _load_state == LoadState.FAILED else "刷新预设")
	(%Retry as Button).disabled = pending or _host == null
	%Title.text = selected.display_name() if selected != null else "正在读取预设…" if _load_state == LoadState.LOADING else "读取预设失败" if _load_state == LoadState.FAILED else "尚无预设"
	var lines: Array[String] = []
	if selected != null:
		for rule: RocoEdgeStateRule in selected.rules(): lines.append(RocoEdgeQuickActionsRules.rule_description(_catalog,rule).replace("\n"," · "))
	else: lines.append("")
	if not selected_issue.is_empty(): lines.append(selected_issue)
	%Summary.text = "\n".join(lines)
	if _battle_preparation != null:
		var automatic_pages := maxi(1,ceili(_presets.size()/4.0))
		_automatic_page = clampi(_automatic_page,0,automatic_pages-1)
		var saved := _library.automatic_preset_id() if _library != null else ""
		var wanted := _automatic_selection if _automatic_enabled else ""
		_battle_preparation.show_configuration(_presets,_automatic_page,_automatic_selection,_automatic_enabled,ready,pending,_automatic_dirty and wanted != saved,_catalog,issues)
	run_state_changed.emit()

func can_run() -> bool:
	var selected := _selected()
	var issues := _name_issues()
	var selected_issue: String = issues.get(_selected_id,"")
	var pending: bool = _host != null and (_host.quick_actions_pending() or _host.quick_actions_running())
	var online: bool = _host != null and _host.account_session_online()
	var ready := _library != null and _load_state == LoadState.READY
	return ready and selected != null and not pending and online and selected_issue.is_empty()

func run_issue() -> String:
	var issues := _name_issues()
	return issues.get(_selected_id,"")

func selected_preset() -> RocoEdgeStatePreset:
	return _selected()

func is_ready() -> bool:
	return _library != null and _load_state == LoadState.READY

func has_presets() -> bool:
	return not _presets.is_empty()

func run_selected() -> void:
	_run()


## Pet rules are name anchors shared across accounts, so they are checked
## against the current roster. Slot rules deliberately are not: their meaning
## is the slot, and an empty slot is reported when a plan actually resolves it.
func _name_issues() -> Dictionary[String, String]:
	var issues: Dictionary[String, String] = {}
	if _pets.is_empty():
		# The roster is unknown during a refresh, not proven empty. Reusing the
		# last sourced judgment keeps an inapplicable card grey instead of
		# briefly repainting it as available.
		return _name_issues_cache
	for preset: RocoEdgeStatePreset in _presets:
		var issue := _pet_name_issue(preset)
		if not issue.is_empty(): issues[preset.id()] = issue
	_name_issues_cache = issues
	return issues


func _pet_name_issue(preset: RocoEdgeStatePreset) -> String:
	if preset == null or _pets.is_empty(): return ""
	for rule: RocoEdgeStateRule in preset.rules():
		if not rule.is_pet_anchor(): continue
		var name := _catalog.pet_name(rule.anchor_spirit_id()) if _catalog != null else ""
		var issue := rule.pet_name_issue(_pets,name)
		if not issue.is_empty(): return issue
	return ""

func _ensure_read() -> void:
	if not (is_visible_in_tree() or (_battle_preparation != null and _battle_preparation.is_visible_in_tree())) or _host == null or not _host.has_method("preparation_read"): return
	if _load_state == LoadState.COLD: _read(false)


func _current_account_identity() -> int:
	if _host == null: return 0
	if _host.has_method("account_authenticated") and not bool(_host.account_authenticated()):
		return 0
	return int(_host.account_uin()) if _host.has_method("account_uin") else 0


## The library and its settings are one local document shared by every account,
## so an account transition keeps them. Only the unsaved editor draft is retired:
## its pet anchors belong to the outgoing roster. In-flight work is dropped and
## re-issued because the host may reject the previous account's reply.
func _on_account_changed() -> void:
	if _host != null and _host.has_method("account_uin") and _host.has_method("account_authenticated"):
		var identity := _current_account_identity()
		if identity == _account_identity:
			if not bool(_host.account_session_online()) and _request == Request.EXECUTE:
				_request = Request.NONE
			refresh()
			return
		_account_identity = identity
	reset_for_account_change()


## Keeps the shared library and its automatic reference while retiring the
## outgoing account's draft and any request whose reply may now be rejected.
func reset_for_account_change() -> void:
	close_dialogs()
	if is_node_ready(): _editor.reset_state()
	_request = Request.NONE
	_read_waiting = false
	_read_waiting_reload = false
	_automatic_dirty = false
	# The cached judgment belongs to the outgoing account's roster.
	_name_issues_cache.clear()
	# The shared document survives, but the outgoing account's roster, cached
	# failure and in-flight read do not. Always re-read so a failed read is
	# retried and the name-anchor check runs against the new account.
	_load_state = LoadState.COLD
	if _battle_preparation != null: _battle_preparation.show_status("")
	refresh()

func _resume_read() -> void:
	if not _read_waiting or _request != Request.NONE: return
	if not (is_visible_in_tree() or (_battle_preparation != null and _battle_preparation.is_visible_in_tree())): return
	_read(_read_waiting_reload)

func _read(reload: bool) -> void:
	if _host == null or _request != Request.NONE: return
	if _host.preparation_read(reload):
		_request = Request.READ
		_load_state = LoadState.LOADING
		_read_waiting = false
		_read_waiting_reload = false
		if _editor.visible: _editor.set_busy(true,"正在读取配置…")
	else:
		_read_waiting = true
		_read_waiting_reload = _read_waiting_reload or reload

func _on_changed() -> void:
	if _host == null: return
	_library = _host.preparation_snapshot()
	if _library != null:
		_presets.assign(_library.presets())
		_load_state = LoadState.READY
		if _selected() == null: _selected_id = _presets[0].id() if not _presets.is_empty() else ""
	if _library != null and (not _automatic_dirty or _request == Request.SETTINGS):
		_automatic_selection = _library.automatic_preset_id()
		_automatic_enabled = not _automatic_selection.is_empty()
		_automatic_dirty = false
		if _battle_preparation != null: _battle_preparation.show_status("")
	if _request == Request.READ and _editor.visible and _library != null: _editor.rebase_library(_library)
	_request = Request.NONE
	refresh()

func _on_saved(id: String) -> void:
	_selected_id = id
	_editor.set_busy(false)
	_editor.close_editor()
	feedback_changed.emit("压状态预设已保存")

func _on_failed(error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	_failure_serial += 1
	if _request == Request.READ: _load_state = LoadState.FAILED
	_request = Request.NONE
	_read_waiting = false
	if _editor.visible: _editor.show_failure(message)
	elif _battle_preparation != null and _battle_preparation.is_visible_in_tree(): _battle_preparation.show_status(message)
	else: feedback_changed.emit(message)
	refresh()

func _select(index: int) -> void:
	var position := _page*PAGE_SIZE+index
	if position >= _presets.size(): return
	_selected_id = _presets[position].id()
	refresh()
func _turn(delta: int) -> void:
	_page += delta
	refresh()
func _edit(create: bool) -> void:
	if _library != null: _editor.open_editor(_library,null if create else _selected())
func _save(library: RocoEdgePreparationLibrary, preset: RocoEdgeStatePreset, draft: RocoEdgeStatePresetDraft) -> void:
	if _host == null: return
	var failure_before := _failure_serial
	if _host.preparation_save(library,preset,draft):
		_request = Request.SAVE
		_editor.set_busy(true)
	elif _failure_serial == failure_before: _editor.show_failure("暂时无法提交，请等待当前操作结束后重试")
func _request_delete() -> void:
	_delete_library = _library
	_delete_preset = _selected()
	if _delete_preset == null: return
	$DeleteConfirmation/Frame/Body.text = "删除“%s”？\n若启用了该预设的自动执行，也会一并关闭。" % _delete_preset.display_name()
	_fit_dialogs()
	$DeleteConfirmation.show()
	modal_changed.emit()
	($DeleteConfirmation/Frame/Actions/Cancel as Button).grab_focus()
func _delete() -> void:
	var library := _delete_library
	var preset := _delete_preset
	_delete_library = null
	_delete_preset = null
	_close_delete()
	if _host != null and library != null and preset != null:
		var failure_before := _failure_serial
		if _host.preparation_delete(library,preset): _request = Request.DELETE
		elif _failure_serial == failure_before: feedback_changed.emit("暂时无法删除预设，请等待当前操作结束后重试")
## Execute the saved revision immediately; the application resolves the current roster.
func _run() -> void:
	var selected := _selected()
	if _host == null or _library == null or selected == null or not _host.account_session_online(): return
	var issue := _pet_name_issue(selected)
	if not issue.is_empty():
		feedback_changed.emit(issue)
		refresh()
		return
	var failure_before := _failure_serial
	if _host.preparation_run(_library,selected):
		_request = Request.EXECUTE
		refresh()
	elif _failure_serial == failure_before:
		feedback_changed.emit("暂时无法执行预设，请等待当前操作结束后重试")
func _choose_automatic_preset(index: int) -> void:
	var position := _automatic_page*4+index
	if position < 0 or position >= _presets.size(): return
	_automatic_selection = _presets[position].id()
	_automatic_dirty = true
	_battle_preparation.show_status("")
	refresh()
func _turn_automatic_page(delta: int) -> void:
	_automatic_page += delta
	refresh()
func _set_automatic_mode(enabled: bool) -> void:
	_automatic_enabled = enabled
	_automatic_dirty = true
	_battle_preparation.show_status("")
	refresh()
func _apply_automatic() -> void:
	if _host == null or _library == null or _request != Request.NONE: return
	var preset: RocoEdgeStatePreset
	if _automatic_enabled:
		for entry: RocoEdgeStatePreset in _presets:
			if entry.id() == _automatic_selection: preset = entry
		if preset == null:
			_battle_preparation.show_status("请选择要执行的预设")
			return
		var issue := _pet_name_issue(preset)
		if not issue.is_empty():
			_battle_preparation.show_status(issue)
			return
	var failure_before := _failure_serial
	if _host.preparation_set_automatic(_library,preset):
		_request = Request.SETTINGS
	elif _failure_serial == failure_before:
		_battle_preparation.show_status("暂时无法提交，请稍后重试")
	refresh()
func close_dialogs() -> void:
	if not is_node_ready(): return
	_editor.close_editor()
	_close_delete()
func dialog_is_open() -> bool:
	return _editor.visible or $DeleteConfirmation.visible

func _fit_dialogs() -> void:
	for name: String in ["DeleteConfirmation"]:
		var dialog := get_node(name) as CanvasLayer
		var design := dialog.get_node("DesignBounds") as Control
		var frame := dialog.get_node("Frame") as Control
		var viewport := _dialog_viewport if _dialog_viewport.has_area() else get_viewport().get_visible_rect()
		var factor := minf(1.0,minf(viewport.size.x*0.9/(design.size.x*_dialog_scale.x),viewport.size.y*0.9/(design.size.y*_dialog_scale.y)))
		frame.scale = _dialog_scale*factor
		frame.position = viewport.position+(viewport.size-design.size*frame.scale)/2.0
func _input(event: InputEvent) -> void:
	if not $DeleteConfirmation.visible: return
	if event.is_action_pressed("ui_cancel"):
		_close_delete()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and event.keycode == KEY_TAB:
		var actions := $DeleteConfirmation/Frame/Actions as Control
		var first := actions.get_child(0) as Control
		var second := actions.get_child(1) as Control
		if get_viewport().gui_get_focus_owner() == first: second.grab_focus()
		else: first.grab_focus()
		get_viewport().set_input_as_handled()
